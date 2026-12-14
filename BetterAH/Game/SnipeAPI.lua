-- Snipe API (issue #12): the only module that browses the auction house for targets and buys auctions.
-- Thin on purpose; the rules live in Core/Sniper.lua. Checked in game; specs use spec/fake_client.lua.
--
-- Browsing uses C_AuctionHouse.SendBrowseQuery, which answers with AUCTION_HOUSE_BROWSE_RESULTS_UPDATED
-- (GetBrowseResults; the cheapest come first) or AUCTION_HOUSE_BROWSE_FAILURE. A browse waits for the
-- throttled message system like a search. One item's auctions come from PostingAPI:search, so searches
-- share one queue. Buying uses PlaceBid with the buyout, which needs a hardware event (a click or a
-- mouse wheel turn) and answers with AUCTION_HOUSE_PURCHASE_COMPLETED or AUCTION_HOUSE_SHOW_ERROR.
local addonName, ns = ...
ns = ns or {}

local SnipeAPI = {}
SnipeAPI.__index = SnipeAPI

-- How long to wait for an answer (#279). Measured on Forever (ForeverForge's notes, and our own debug log):
-- a browse page is answered in well under a second and a buy in about 0.8 s, and the client lets the next
-- message out about 0.73 s after the last. A wait of 10 s held every check that long for an answer that was
-- never coming. TIMEOUT is for a buy (a late confirmation still counts), WAIT_TIMEOUT for a browse still
-- waiting its turn to be sent, PAGE_TIMEOUT for one sent browse page.
SnipeAPI.TIMEOUT = 4
SnipeAPI.WAIT_TIMEOUT = 10
SnipeAPI.PAGE_TIMEOUT = 3
-- Enum.AuctionHouseError.ItemNotFound, the code AUCTION_HOUSE_SHOW_ERROR carries when the auction is gone.
SnipeAPI.ITEM_NOT_FOUND = Enum and Enum.AuctionHouseError and Enum.AuctionHouseError.ItemNotFound or 4
-- The auction house answers a browse a page at a time (500 results here), cheapest first. A check reads
-- the first page and more only while the caller says it needs them (enough, see browse), up to this many.
-- A target's band holds 2,000 to 3,000 greens, and reading every page took 4 to 5 s a check (#279).
SnipeAPI.MAX_PAGES = 10
SnipeAPI.EVENTS = {
  "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
  "AUCTION_HOUSE_PURCHASE_COMPLETED",
  "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
}

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a = pcall(fn, ...)
  if ok then return a end
  return nil
end

function SnipeAPI.new(env, postingAPI)
  local self = setmetatable({ env = env, posting = postingAPI, late = {} }, SnipeAPI)
  self.events = env.CreateFrame("Frame")
  self.events:SetScript("OnEvent", function(_, event, ...) self:onEvent(event, ...) end)
  for _, e in ipairs(SnipeAPI.EVENTS) do pcall(self.events.RegisterEvent, self.events, e) end
  -- Browses so far, and per item key the count when its auctions were last read (#273). Any addon's
  -- browse counts, so SendBrowseQuery is hooked; hooksecurefunc runs after the call and leaves it untouched.
  -- The other calls that fill the browse results count too.
  self.browses, self.searched = 0, {}
  -- One query out at a time (#279): the auction house answers one at a time, and a search sent on top of a
  -- browse cost the browse its answer. Item searches wait while a browse is out, a browse waits for the
  -- search that is out, and each side starts the other's waiting query when it is done.
  if postingAPI then
    -- out: only a browse already sent counts (for a search about to be sent, PostingAPI:send). A browse
    -- still waiting its turn holds back the queue, but waits for the search that is already active.
    postingAPI.held = function(out)
      local job = self.browsing
      if out then return job ~= nil and job.sent == true end
      return job ~= nil
    end
    postingAPI.onIdle = function() self:resume() end
  end
  local ah, hook = env.C_AuctionHouse, env.hooksecurefunc
  if ah and type(hook) == "function" then
    local fills = { "SendBrowseQuery", "RequestMoreBrowseResults", "SearchForFavorites", "SearchForItemKeys" }
    for _, name in ipairs(fills) do
      if type(ah[name]) == "function" then
        local ok = pcall(hook, ah, name, function() self.browses = self.browses + 1 end)
        if name == "SendBrowseQuery" then self.hooked = ok end
      end
    end
  end
  return self
end

function SnipeAPI:open()
  return self.posting ~= nil and self.posting.open == true
end

-- Whether the auction house takes a query or a buy now: false while it is still answering the last one
-- (a check, or the last buy). onReady() is called when it is ready again (#101). A browse or item search of
-- this addon's still out counts as busy too: checks go on while a find waits (#267), and a buy sent before
-- their answer may get none (#96).
function SnipeAPI:ready()
  return self.browsing == nil and self.posting.active == nil and self.posting:ready()
end

local function after(self, fn)
  local timer = self.env.C_Timer
  if timer and timer.After then timer.After(SnipeAPI.TIMEOUT, fn) end
end

-- Whether this addon may send a query now: the auction house is open, the client's throttle is open, and
-- no item search is out or about to go. A search waiting for its item's details (an unsure entry) isn't:
-- it waits until the browse is done before it is sent (PostingAPI:send).
function SnipeAPI:pipeFree()
  local active = self.posting.active
  return self:open() and (active == nil or (active.waitingInfo and not active.sent)) and self.posting:ready()
end

-- Sends a waiting browse, or its next page, once the pipe is free (an item search just finished).
function SnipeAPI:resume()
  local job = self.browsing
  if not (job and self:pipeFree()) then return end
  if not job.sent then
    self:sendBrowse(job)
  elseif job.wantMore then
    self:requestMore(job)
  end
end

-- Sends a browse query (from Sniper.browseQuery). done(results) with the client's browse results, or
-- done(nil, why). One browse at a time. enough(results), optional: true once the results read so far hold
-- all the caller needs, so no more pages are asked for (#279).
-- maxPages: the most pages to read (MAX_PAGES when nil).
function SnipeAPI:browse(query, done, enough, maxPages)
  local ah = self.env.C_AuctionHouse
  if not self:open() then return done(nil, "the auction house is closed") end
  if self.browsing then return done(nil, "a browse is already running") end
  if not (ah and ah.SendBrowseQuery and ah.GetBrowseResults) then
    return done(nil, "C_AuctionHouse.SendBrowseQuery is missing")
  end
  local job = { query = query, done = done, pages = 0, enough = enough, maxPages = maxPages }
  self.browsing = job
  self:waitFor(job, SnipeAPI.WAIT_TIMEOUT)
  if self:pipeFree() then self:sendBrowse(job) end
end

-- A browse waiting its turn gets WAIT_TIMEOUT; each page sent gets PAGE_TIMEOUT. A page that never comes
-- ends the browse with the pages read so far.
function SnipeAPI:waitFor(job, seconds)
  local stamp = {}
  job.stamp = stamp
  local timer = self.env.C_Timer
  if not (timer and timer.After) then return end
  timer.After(seconds, function()
    if self.browsing ~= job or job.stamp ~= stamp then return end
    if job.results then return self:finishBrowse(job, job.results) end
    self:finishBrowse(job, nil, "no answer from the auction house")
  end)
end

-- After a page: ask for the next one while the auction house has more and the caller needs more, up to
-- MAX_PAGES. A search the player waits on (a find read again before its buy) also ends a check's paging, so
-- it goes next, and so does a search held back by this browse (PostingAPI:send), which would otherwise
-- wait on the paging while the paging waits on it (#279).
function SnipeAPI:more(job)
  local ah = self.env.C_AuctionHouse
  local full = try(ah.HasFullBrowseResults)
  local enough = job.enough and try(job.enough, job.results)
  if full ~= false or type(ah.RequestMoreBrowseResults) ~= "function"
    or job.pages >= (job.maxPages or SnipeAPI.MAX_PAGES)
    or enough or (job.enough and self.posting.urgent and self.posting:urgent())
    or (self.posting.active and self.posting.active.deferred) then
    return self:finishBrowse(job, job.results)
  end
  job.wantMore = true
  self:waitFor(job, SnipeAPI.WAIT_TIMEOUT)
  if self:pipeFree() then self:requestMore(job) end
end

function SnipeAPI:requestMore(job)
  job.wantMore, job.paging = false, true
  job.pages = job.pages + 1
  self:waitFor(job, SnipeAPI.PAGE_TIMEOUT)
  local ok = pcall(self.env.C_AuctionHouse.RequestMoreBrowseResults)
  if not ok then self:finishBrowse(job, job.results) end
end

function SnipeAPI:sendBrowse(job)
  job.sent = true
  self:waitFor(job, SnipeAPI.PAGE_TIMEOUT)
  if not self.hooked then self.browses = self.browses + 1 end
  local ok, err = pcall(self.env.C_AuctionHouse.SendBrowseQuery, job.query)
  if not ok then self:finishBrowse(job, nil, "browse failed: " .. tostring(err)) end
end

function SnipeAPI:finishBrowse(job, results, why)
  if self.browsing ~= job then return end
  self.browsing = nil
  -- The item searches that waited for this browse go now.
  if self.posting.kick then self.posting:kick() else self.posting:nextSearch() end
  -- pages: how many pages were read (for the debug log, #281). job.pages counts the requests for more, and a
  -- page asked for that never came (paging) wasn't read.
  local pages = results and (job.pages + 1 - (job.paging and 1 or 0)) or nil
  local ok, err = pcall(job.done, results, why, pages)
  if not ok and self.env.geterrorhandler then try(self.env.geterrorhandler(), err) end
end

local function keyText(key)
  return string.format("%s:%s:%s", tostring(key.itemID), tostring(key.itemLevel or 0), tostring(key.itemSuffix or 0))
end

-- One item's auctions, as PostingAPI.readListings gives them (with auctionID and link). first: ahead of the
-- searches waiting in the queue. The browse count is taken when the search is asked for: a browse sent
-- while it is out leaves the item stale (#273). unsure: the item may be a stackable (a commodity); the search
-- takes either kind of answer (vendor flipping, #493), and a commodity's listings come without auction IDs.
function SnipeAPI:auctions(itemKey, done, first, unsure)
  local at = self.browses
  self.posting:search({ item = "i:" .. itemKey.itemID, itemID = itemKey.itemID, itemKey = itemKey,
    commodity = unsure and true or nil, unsure = unsure and true or nil },
    function(listings, why)
      if listings then self.searched[keyText(itemKey)] = at end
      return done(listings, why)
    end, first)
end

-- Whether an item's auctions were read since the last browse. On Forever a browse drops the client's item
-- search results, and PlaceBid on an auction that isn't in them gets no answer (#273, from the debug log:
-- every buy right after its lookup went through, every buy after a later browse got none).
function SnipeAPI:fresh(itemKey)
  return self.searched[keyText(itemKey)] == self.browses
end

-- Buys an auction at its buyout. Must run inside a click or a mouse wheel turn (source names which, for
-- the log). done(true) once the auction house confirms, done(false, why, kind) otherwise. kind says what
-- became of the auction (#96):
--   "unsent"   PlaceBid was never sent, or the game blocked it: the auction is untouched, buy again.
--   "unknown"  sent, but no answer came: it may still be listed.
--   "gone"     the auction house couldn't find the auction (Enum.AuctionHouseError.ItemNotFound): it was
--              sold to someone else or taken down, and others from the same lookup may be gone too (#130).
--   "refused"  the auction house said no for another reason.
--   "closed"   the auction house closed.
-- One buy at a time. A confirmation that comes after the timeout calls done(true) again, so the spend
-- still counts.
function SnipeAPI:buy(auctionID, price, done, source)
  local ah = self.env.C_AuctionHouse
  if not self:open() then return done(false, "the auction house is closed", "closed") end
  if self.buying then return done(false, "still waiting for the last buy", "unsent") end
  if self.posting.pending then return done(false, "a post is still waiting for the auction house", "unsent") end
  -- A bid or commodity purchase from the Browse view is still waiting: one buy at a time.
  if self.posting.buying then return done(false, "still waiting for the last buy", "unsent") end
  if not (ah and ah.PlaceBid) then return done(false, "C_AuctionHouse.PlaceBid is missing", "unsent") end
  -- A query still waiting on the throttle would make the client queue or drop the buy, and the auction
  -- house would never answer it. Say so now; the buy can't wait for the throttle, it needs this click.
  if not self.posting:ready() then
    return done(false, "the auction house was still answering a check, so the buy wasn't sent", "unsent")
  end
  local job = { auctionID = auctionID, done = done, source = source }
  self.buying = job
  self.posting.buying = true -- its error event is ours, not a failed post
  after(self, function()
    if self.buying == job then
      self.late[auctionID] = job
      self:finishBuy(job, false, "no answer from the auction house", "unknown")
    end
  end)
  -- Called directly, in the click's own call stack, the way Blizzard's UI and TSM do: the game only lets
  -- an addon buy inside a hardware event. An error here is a real error; the timeout ends the buy.
  -- While placing is set, a block the game reports is this call's (the event fires inside it).
  self.placing = job
  ah.PlaceBid(auctionID, price)
  self.placing = nil
end

function SnipeAPI:finishBuy(job, ok, why, kind)
  if self.buying ~= job then return end
  self.buying = nil
  self.posting.buying = nil
  if self.placing == job then self.placing = nil end
  local fine, err = pcall(job.done, ok, why, kind)
  if not fine and self.env.geterrorhandler then try(self.env.geterrorhandler(), err) end
end

function SnipeAPI:onEvent(event, arg, arg2)
  local ah = self.env.C_AuctionHouse
  if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    -- The game stopped a call (arg: the tainted addon, arg2: the function). One that fires while PlaceBid
    -- runs, or that names PlaceBid, is the buy's: it ends at once with the blocked call named, and the
    -- auction is untouched. Any block naming this addon is handed to onBlocked, for the session log.
    local what = tostring(arg2 or "a protected call")
    local ours = arg == nil or arg == addonName
    local job = self.buying
    if job and ours and (self.placing == job or what:find("PlaceBid", 1, true)) then
      -- If the game let the buy through after all, its confirmation still counts.
      self.late[job.auctionID] = job
      local verb = event == "ADDON_ACTION_FORBIDDEN" and "forbids addons to call" or "blocked"
      self:finishBuy(job, false, string.format("the game %s %s%s", verb, what,
        job.source and (" from " .. job.source) or ""), "unsent")
    elseif ours and self.onBlocked then
      pcall(self.onBlocked, event, what)
    end
  elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
    local job = self.browsing
    -- Only the first answer: a later UPDATED during paging comes from another query (an item search).
    if job and job.sent and not job.paging and not job.results then
      -- A copy: later pages are added to it.
      job.results = {}
      for _, r in ipairs(try(ah.GetBrowseResults) or {}) do job.results[#job.results + 1] = r end
      self:more(job)
    end
  elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
    local job = self.browsing
    if job and job.paging then
      job.paging = false
      for _, r in ipairs(type(arg) == "table" and arg or {}) do job.results[#job.results + 1] = r end
      self:more(job)
    end
  elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
    if self.browsing then self:finishBrowse(self.browsing, nil, "the auction house couldn't browse") end
  elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    if self.onReady then
      local fine, err = pcall(self.onReady)
      if not fine and self.env.geterrorhandler then try(self.env.geterrorhandler(), err) end
    end
    self:resume()
  elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
    -- The client dropped a query, maybe this browse: send it again once, when the system is ready.
    local job = self.browsing
    if job and job.paging and not job.reasked then
      -- Maybe the request for the next page: ask for it again once, when the system is ready.
      job.paging, job.reasked = false, true
      job.pages = job.pages - 1
      job.wantMore = true
      if self:pipeFree() then self:requestMore(job) end
    elseif job and job.sent and not job.results and not job.resent then
      job.sent, job.resent = false, true
      if self:pipeFree() then self:sendBrowse(job) end
    end
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    local job = self.buying
    if job and (arg == nil or arg == job.auctionID) then
      self:finishBuy(job, true)
    elseif arg ~= nil and self.late[arg] then
      local late = self.late[arg]
      self.late[arg] = nil
      local fine, err = pcall(late.done, true)
      if not fine and self.env.geterrorhandler then try(self.env.geterrorhandler(), err) end
    end
  elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
    if self.buying then
      if arg == SnipeAPI.ITEM_NOT_FOUND then
        self:finishBuy(self.buying, false, "already gone (sold to someone else, or taken down)", "gone")
      else
        self:finishBuy(self.buying, false, "sold to someone else, or the auction house refused", "refused")
      end
    end
  elseif event == "AUCTION_HOUSE_CLOSED" then
    if self.browsing then self:finishBrowse(self.browsing, nil, "the auction house closed") end
    if self.buying then self:finishBuy(self.buying, false, "the auction house closed", "closed") end
  end
end

function SnipeAPI:money()
  return try(self.env.GetMoney)
end

-- A sound for a new find, if the client has one.
function SnipeAPI:alert()
  local kit = self.env.SOUNDKIT
  local id = kit and (kit.AUCTION_WINDOW_OPEN or kit.UI_BNET_TOAST)
  if id then try(self.env.PlaySound, id) end
end

SnipeAPI.NEEDED = { "SendBrowseQuery", "GetBrowseResults", "PlaceBid" }

function SnipeAPI.install(env, addon)
  local api = SnipeAPI.new(env, addon.postingAPI)
  addon.snipeAPI = api
  if addon.Probes then
    addon.Probes.suite():add("Snipe API", function()
      local ah = env.C_AuctionHouse or {}
      local missing = {}
      for _, name in ipairs(SnipeAPI.NEEDED) do
        if type(ah[name]) ~= "function" then missing[#missing + 1] = "C_AuctionHouse." .. name end
      end
      if #missing > 0 then return "fail", "missing: " .. table.concat(missing, ", ") end
      return "pass", "browse and buy are available"
    end)
  end
  return api
end

ns.SnipeAPI = SnipeAPI
if CreateFrame then SnipeAPI.install(_G, ns) end
return SnipeAPI
