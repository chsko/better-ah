-- The disenchant source of the snipe session (#12, #462): the ticked targets of Snipe's Targets tab. Each
-- check browses one target's band, then looks up the auctions of the browse results under its max price; what
-- can be bought goes to the session's one Next buy card (SnipeEngine). The rules live in Core/Sniper.lua, the
-- game calls in Game/SnipeAPI.lua. Its session (finds, what was bought, passed and missed) is saved in
-- BetterAHDB.disenchant.session and filed in its history when sniping stops.
local _, ns = ...
ns = ns or {}

local SnipeView = {}
SnipeView.__index = SnipeView
SnipeView.kind = "de"

SnipeView.HISTORY = 20 -- finished sessions kept
SnipeView.POINTER = "your pointer is on the next buy" -- the hold that lets a stale find be read again (#273)
SnipeView.READY = "the next buy is ready"
SnipeView.BUYING = "you're buying"
-- The holds that come from buying (#285): a check that went while the pointer rested on the card (a peek)
-- still looks up what it found when one of these starts during its browse.
SnipeView.SOFT = { [SnipeView.POINTER] = true, [SnipeView.READY] = true, [SnipeView.BUYING] = true }
SnipeView.WATCH = "de:watch" -- the rule key of the watch rounds over unticked targets (#270)

-- The sniping settings, saved in BetterAHDB.disenchant.snipe: spend cap and gold to keep (copper, 0 for
-- none) and the sound on a find. One set for every kind of snipe (#462).
SnipeView.MAX_BUY = 100000 -- 10g

function SnipeView.settings(addon)
  addon.disenchant = addon.disenchant or {}
  local s = addon.disenchant.snipe or {}
  addon.disenchant.snipe = s
  s.cap, s.keep = tonumber(s.cap) or 0, tonumber(s.keep) or 0
  -- The most one buy may cost (#511): 10g unless changed; 0 for no limit.
  s.maxBuy = tonumber(s.maxBuy) or SnipeView.MAX_BUY
  if s.sound == nil then s.sound = true end
  return s
end

-- One line of the session log.
function SnipeView.logLine(entry, env)
  local when = env and type(env.date) == "function" and env.date("%H:%M", entry.time) or ""
  local name = entry.name or "an item"
  if entry.kind == "bought" then
    return string.format("%s Bought %s for %s", when, name, ns.Money.format(entry.price or 0))
  elseif entry.kind == "passed" then
    return string.format("%s Passed %s", when, name)
  elseif entry.kind == "unsent" then
    return string.format("%s Not bought %s: %s. It's still next.", when, name, entry.note or "not sent")
  elseif entry.kind == "blocked" then
    return string.format("%s The game blocked %s", when, entry.note or "a call")
  end
  return string.format("%s Missed %s: %s", when, name, entry.note or "gone")
end

function SnipeView.new(dview)
  return setmetatable({ dview = dview, window = dview.window, env = dview.env, addon = dview.addon,
    listed = {} }, SnipeView)
end

-- Redraws the snipe view the window shows, and the status line.
function SnipeView:refresh()
  local engine = self.engine or self.window.snipeEngine
  if engine then return engine:refresh() end
  if self.window.model and self.window.model.view == "disenchant" then self.dview:render() end
end

-- The engine's log gets the session log's newest line.
function SnipeView:logged()
  local log = self.session and self.session.saved.log
  local top = log and log[1]
  if not (self.engine and top) or top == self.loggedTop then return end
  self.loggedTop = top
  local line = SnipeView.logLine(top, nil):gsub("^%s+", "")
  self.engine:say(line .. (line:find("%.$") and "" or "."))
end

function SnipeView:api()
  return self.addon.snipeAPI
end

function SnipeView:now()
  local api = self.addon.auctionAPI
  return api and api:now() or 0
end

function SnipeView:fineTime()
  local t = self.env.GetTime and self.env.GetTime()
  return tonumber(t) or self:now()
end

-- Keeps what a check of a target saw, cheapest per item, for Profit now on Targets (#246). Kept after
-- sniping stops: Targets uses it on this market while it is newer than the full scan and the target still
-- asks the same query.
function SnipeView:keepListed(target, results)
  local listed = {}
  for _, r in ipairs(results or {}) do
    local id = r.itemKey and r.itemKey.itemID
    if id and (r.minPrice or 0) > 0 then listed[#listed + 1] = { item = "i:" .. id, price = r.minPrice } end
  end
  self.listed[target] = { time = self:now(), market = self.window:market(),
    signature = ns.Targets.signature(target), listings = listed }
end

-- The unticked targets sniping also checks now and then, for Profit now on Targets (#270): those with item
-- types and a band row that the list's filters show (#386), as { target, row }. With every band a row, the
-- filters decide what is worth a browse: showing only ticked targets (or only weapons) leaves the rest out.
function SnipeView:watchable()
  local out = {}
  local list = self.dview:targets():list()
  for _, i in ipairs(ns.Targets.visible(list, self.dview:filter())) do
    local t = list[i]
    local row = self.dview:rowFor(t.band)
    if not t.enabled and row and next(ns.Targets.classes(t)) then out[#out + 1] = { target = t, row = row } end
  end
  return out
end

-- A watch round (#270): browses the next unticked target and keeps what it saw. No lookups, finds or buys.
-- done() when it ends.
function SnipeView:watchTick(run, list, done)
  self.watchIndex = (self.watchIndex or 0) % #list + 1
  local entry = list[self.watchIndex]
  local query = ns.Sniper.browseQuery(entry.target, entry.row.band)
  if not query then return done() end
  local stop, why = self:stopper(entry)
  self:api():browse(query, function(results, _, pages)
    if self.run ~= run then return end
    SnipeView.logStop(entry, why, results, pages)
    if results then self:keepListed(entry.target, results) end
    return done()
  end, stop)
end

-- The ticked targets that can run: with item types and a known band.
function SnipeView:runnable()
  local out = {}
  for _, t in ipairs(self.dview:targets():list()) do
    local row = self.dview:rowFor(t.band)
    if t.enabled and row and next(ns.Targets.classes(t)) then out[#out + 1] = { target = t, row = row } end
  end
  return out
end

-- The most to pay for a find under the targets as they are now, or nil when the target it came from no
-- longer runs (deleted, unticked, its band or item types changed) or its item is no longer wanted (#206).
-- runnable: the targets, when the caller already has them. "keep" (from prune only): the item is still loading,
-- so each find keeps its own max.
function SnipeView:currentMax(find, runnable)
  for _, e in ipairs(runnable or self:runnable()) do
    if e.target == find.source and e.row.band.min == find.band then
      local m, _, no = self:maxFor(e, find.itemID)
      if no == "loading" then return runnable and "keep" or find.max end
      return m
    end
  end
  return nil
end

-- Drops the finds the targets no longer want (#206), but never the one a buy waits on.
-- The targets and each item's max are worked out once per prune: hundreds of waiting finds made a prune per
-- find of every target's worth, which stuttered the game (#484).
function SnipeView:prune()
  if not self.session then return 0 end
  local runnable, maxes = self:runnable(), {}
  return self.session:keep(function(f)
    local key = tostring(f.source) .. ":" .. tostring(f.band) .. ":" .. tostring(f.itemID)
    local m = maxes[key]
    if m == nil then
      m = self:currentMax(f, runnable) or false
      maxes[key] = m
    end
    if m == "keep" then return f.max end
    return m or nil
  end, self.buying)
end

-- Files the saved session in the history (once), unless nothing happened in it (busy: a buy is still
-- waiting for its answer). The entry is the session table itself, so a buy the auction house confirms
-- after Stop still counts in it.
function SnipeView.file(db, now, busy)
  local s = db.session
  if not s or s.ended or (not busy and ((s.bought or 0) + #(s.log or {})) == 0) then return end
  s.ended = now
  db.history = db.history or {}
  table.insert(db.history, 1, s)
  while #db.history > SnipeView.HISTORY do table.remove(db.history) end
end



-- The most to pay for an item of a target, by the item's class (armor and weapons are worth different
-- amounts), and its worth. nil when it isn't one of the target's types, has no worth, or not even its
-- class is known yet.
-- The third value says why there is no max: "loading", "type" (not one of the target's types, or a known
-- quality that isn't green) or "worth" (no material prices for its class).
function SnipeView:maxFor(entry, itemID)
  local t, row = entry.target, entry.row
  local api = self.addon.auctionAPI
  local info = api and api:itemInfo("i:" .. itemID)
  if not (info and info.classID) then
    -- Not in the cache: ask for it (for the name and level), and judge it by its class meanwhile, which
    -- GetItemInfoInstant knows right away. The browse only asks for greens, so the quality is known.
    local load = self.env.C_Item and self.env.C_Item.RequestLoadItemDataByID
    self.requested = self.requested or {}
    if type(load) == "function" and not self.requested[itemID] then
      self.requested[itemID] = true
      pcall(load, itemID)
    end
    info = api and api:itemType("i:" .. itemID)
    if not (info and info.classID) then return nil, nil, "loading" end
  end
  local typeID = ns.Targets.typeOf(info)
  local quality = tonumber(info.quality)
  if not (typeID and t.types[typeID]) or (quality and quality ~= 2) then return nil, nil, "type" end
  local worth = row[ns.Targets.BY_ID[typeID].class].net
  if not worth then return nil, nil, "worth" end
  return ns.Targets.maxPrice(t, worth), worth
end

-- Adds an item's buys from a read of its auctions (listings) to the session as finds. from: what the
-- finds share, taken from the lookup's target ({ worth, max, target, level, source, band }). Returns true
-- when one is new.
function SnipeView:addFinds(session, itemKey, listings, from)
  local found = false
  for _, l in ipairs(ns.Sniper.buys(listings, from.max)) do
    local auctionAPI = self.addon.auctionAPI
    local itemName = l.link or (auctionAPI and auctionAPI:itemName("i:" .. itemKey.itemID))
    local find = { auctionID = l.auctionID, itemID = itemKey.itemID, itemKey = itemKey,
      link = l.link, count = l.count,
      name = itemName or ("item " .. itemKey.itemID),
      price = l.unit, worth = from.worth, max = from.max, target = from.target,
      level = from.level, source = from.source, band = from.band }
    -- The target may have been deleted or edited while the lookup was out (#206).
    local now = self:currentMax(find)
    if now and find.price <= now then found = session:add(find) or found end
  end
  return found
end

-- Says in the debug log why a check stopped reading pages where it did (#285).
-- The browse can also end on its own (all pages read, MAX_PAGES, a search the player waits on, a page that
-- never came), so pages read are logged with the rule's last word.
SnipeView.LOG_RUNS = 12 -- sorted runs of a browse shown in the log (#295)

function SnipeView.logStop(entry, state, results, pages)
  if not (results and ns.DebugHooks and ns.DebugHooks.add) then return end
  if ns.debugLog and not ns.debugLog:isOn() then return end
  local ok, runs = pcall(ns.Sniper.runs, results, SnipeView.LOG_RUNS)
  pcall(ns.DebugHooks.add, "snipe", "check of target %s read %d results in %s pages; stop rule: %s; runs: %s",
    tostring(entry.target.band), #results, tostring(pages or "?"), tostring(state and state.why),
    ok and runs or "?")
end

-- When a check of a target (entry from runnable or watchable) has read enough browse pages (#279): see
-- Sniper.stopper.
function SnipeView:stopper(entry, skip)
  local t, auctionAPI = entry.target, self.addon.auctionAPI
  local function classOf(itemID)
    local info = auctionAPI and (auctionAPI:itemInfo("i:" .. itemID) or auctionAPI:itemType("i:" .. itemID))
    local typeID = info and ns.Targets.typeOf(info)
    return typeID and t.types[typeID] and ns.Targets.BY_ID[typeID].class or nil
  end
  local function level(itemID)
    local info = auctionAPI and auctionAPI:itemInfo("i:" .. itemID)
    return info and info.level or nil
  end
  return ns.Sniper.stopper(t, entry.row.band, { classMax = ns.Sniper.classMax(t, entry.row), classOf = classOf,
    maxOf = function(itemID) return (self:maxFor(entry, itemID)) end, skip = skip, levelFallback = level })
end

-- Whether a find can be bought as things stand: its item was read since the last browse (#273). An API
-- that can't tell (an older fake) counts as fresh.
function SnipeView:freshFind(find)
  local api = self:api()
  return not (api and api.fresh and find.itemKey) or api:fresh(find.itemKey)
end

SnipeView.GONE = "already gone (sold to someone else, or taken down)" -- why a read drops a find (#273, #304)

SnipeView.READY_HOLD = 3 -- seconds checks wait after a read made the next buy ready (#273)

-- Reads a stale find's item again (#273), one at a time and ahead of other searches, so the find can be
-- bought. Checks wait meanwhile, and for READY_HOLD seconds after, so a browse doesn't make it stale again
-- before the click or notch. Auctions the read no longer lists (and that a full read would have shown:
-- something at their price or dearer is listed) are written off, this find's and the item's others (#304).
-- What the read lists that no check has turned up yet becomes finds too, and the top find, if the read
-- listed it, is the buy made ready (#362).
function SnipeView:freshen(find)
  if self.freshening or not self.running then return end
  local run, session = self.run, self.session
  self.freshening = find.auctionID
  self:api():auctions(find.itemKey, function(listings)
    self.freshening = nil
    if self.run ~= run or self.session ~= session then return end
    if listings then
      session:sawListings(find.itemKey, listings)
      -- Every waiting find of the item the read no longer lists goes, not just this one (#304).
      session:delisted(self:now(), find.itemKey, listings, SnipeView.GONE, self.buying)
      -- What the read lists that no check has turned up yet (a seller listing more at the browse's
      -- cheapest price, which checks don't look up again for RELOOK seconds) becomes finds too (#362).
      -- The new finds share the old one's target, with its worth as the target is now.
      local from = { worth = find.worth, max = find.max, target = find.target, level = find.level,
        source = find.source, band = find.band }
      for _, e in ipairs(self:runnable()) do
        if e.target == find.source and e.row.band.min == find.band then
          local m, worth = self:maxFor(e, find.itemID)
          if m then from.max, from.worth = m, worth end
        end
      end
      self:addFinds(session, find.itemKey, listings, from)
      self:logged()
      -- The item was just read, so its finds can be bought: this one if still listed, or a cheaper one the
      -- read just added. Checks hold READY_HOLD seconds so a browse doesn't make them stale again first.
      local top, listed = session:next(), false
      for _, l in ipairs(listings) do
        if top and l.auctionID == top.auctionID then listed = true end
      end
      if listed then self.readyFor, self.readyAt = top.auctionID, self:fineTime() end
    end
    self:refresh()
  end, true)
end

-- The session's rules of this kind (#462): one per ticked target that can run, weighted by the profit it asks
-- of a find (its best item class), and one for the watch rounds over unticked targets (#270), weight 0, so they
-- go about once a minute, from the session's second minute on (the ticked targets have the first to themselves).
function SnipeView:engineRules()
  local out = {}
  for _, e in ipairs(self:runnable()) do
    local best = 0
    for class in pairs(ns.Targets.classes(e.target)) do
      local worth = e.row[class] and e.row[class].net
      if worth then best = math.max(best, ns.Targets.profitOf(e.target, worth)) end
    end
    out[#out + 1] = { key = "de:" .. tostring(e.target), entry = e,
      weight = ns.SnipeQueue.weight({ kind = "de", profit = best }) }
  end
  local warm = self.startedAt and self:now() - self.startedAt >= ns.SnipeQueue.FLOOR
  if #out > 0 and warm and #self:watchable() > 0 then
    out[#out + 1] = { key = SnipeView.WATCH, weight = 0, watch = true }
  end
  return out
end

-- Its part of the status line.
function SnipeView:engineCount()
  local n = #self:runnable()
  if n == 0 then return nil end
  return string.format("%d target%s", n, n == 1 and "" or "s")
end

function SnipeView:engineBegin(run, engine)
  local db = self.addon.disenchant
  SnipeView.file(db, self:now())
  db.session = {}
  self.engine, self.run, self.running = engine, run, true
  self.session = ns.Sniper.Session.new(db.session, self:now())
  self.requested, self.watchIndex, self.readyFor, self.readyAt = {}, 0, nil, nil
  self.freshening, self.loggedTop, self.startedAt = nil, nil, self:now()
  -- Any call of this addon the game blocks while sniping goes in the session log (#96).
  local session, api = self.session, self:api()
  -- Deferred a moment: queries waiting for the auction house (this addon's own) are sent on the same event,
  -- and the Buy button should see that.
  api.onReady = function()
    if not self.env.C_Timer then return end
    self.env.C_Timer.After(0, function()
      if self.running and self.session == session then self:refresh() end
    end)
  end
  api.onBlocked = function(event, what)
    if not self.running or self.session ~= session then return end
    session:log(self:now(), "blocked", nil, what .. (event == "ADDON_ACTION_FORBIDDEN" and " (forbidden)" or ""))
    self:logged()
    self:refresh()
  end
end

-- Ends the session and files it in the history.
function SnipeView:engineEnd()
  if not self.running then return end
  self.running, self.run = false, nil
  SnipeView.file(self.addon.disenchant, self:now(), self.buying ~= nil)
  if self.session then self.session.finds = {} end
end

function SnipeView:engineBusy()
  return self.buying ~= nil
end

-- Why checks wait for this source (#96, #273), or nil.
function SnipeView:engineHold()
  if not self.running then return nil end
  if self.buying then return "a buy waits for its answer" end
  if self.freshening then return "reading the next buy's item again" end
  if self:readyHeld() then return SnipeView.READY end
  return nil
end

-- Whether checks wait for the buy a read just made ready (#273).
function SnipeView:readyHeld()
  local top = self.session and self.session:next()
  return top ~= nil and self.readyFor == top.auctionID and self:fineTime() - (self.readyAt or 0) < SnipeView.READY_HOLD
end

-- What a buy in flight may have spent (no answer yet), for the spend cap.
function SnipeView:engineHeld()
  return self.session and self.session:heldSpend(self:now()) or 0
end

-- The finds the targets still want, for the card (#206).
function SnipeView:engineFinds(quick)
  local out = {}
  if not (self.running and self.session) then return out end
  -- No prune inside a click (#206): nothing but the buy goes before PlaceBid (#130). Every redraw prunes, so
  -- the card shows what a click buys.
  if not quick then self:prune() end
  -- The session keeps its finds most profit first, so the best few are all the card can need; the rest only
  -- count (#484: building hundreds on every redraw stuttered the game).
  local finds = self.session.finds
  for i = 1, math.min(#finds, SnipeView.FINDS_SHOWN) do
    local f = finds[i]
    out[#out + 1] = { id = "de:" .. f.auctionID, name = f.name, price = f.price, at = i, ref = f,
      link = f.link, itemKey = f.itemKey,
      profit = ns.SnipeQueue.profitOf({ kind = "de", worth = f.worth, price = f.price }) }
  end
  return out, #finds
end

-- Whether a find is still waiting in the session, also past the best few handed over (#484).
function SnipeView:engineHolds(find)
  for _, f in ipairs(self.session and self.session.finds or {}) do
    if f == find.ref then return true end
  end
  return false
end

-- Disenchant finds handed to the session at most at a time (#484).
SnipeView.FINDS_SHOWN = 40

function SnipeView:engineFresh(find)
  return self:freshFind(find.ref)
end

function SnipeView:engineFreshen(find)
  return self:freshen(find.ref)
end

function SnipeView:engineCard(find)
  local f, money = find.ref, ns.Money.format
  local count = 0
  for _, x in ipairs(self.session and self.session.finds or {}) do
    if x.itemID == f.itemID and x.price == f.price then count = count + (x.count or 1) end
  end
  local dim = "|cff9d9d9d"
  return { what = f.target, buy = "Buy for " .. money(f.price), lines = {
    (f.level and f.level > 0 and (dim .. "Item level|r " .. f.level .. "  ·  ") or "") .. count .. " at this price",
    dim .. "Buyout:|r " .. money(f.price) .. dim .. "  (max " .. money(f.max) .. ")|r",
    dim .. "Disenchants to:|r " .. (f.worth and money(f.worth) or "-") .. dim .. " after the cut|r",
  } }
end

function SnipeView:enginePass(find)
  if not self.session then return end
  self.session:pass(self:now(), find.ref.auctionID)
  self:logged()
end

-- One check of a rule: a target's browse and lookups, or a watch round. done(problem) when it ends. peek: a
-- check while the pointer rests on the card (#285).
function SnipeView:engineCheck(rule, run, done, peek)
  if rule.watch then
    local watch = self:watchable()
    if #watch == 0 then return done() end
    return self:watchTick(run, watch, done)
  end
  local entry = rule.entry
  local band = entry.row.band
  local query = ns.Sniper.browseQuery(entry.target, band)
  if not query then return done() end
  local api = self:api()
  local stop, stopWhy = self:stopper(entry,
    function(key, minPrice) return self.session:fresh(key, minPrice, self:now()) end)
  api:browse(query, function(results, why, pages)
    if self.run ~= run then return end
    SnipeView.logStop(entry, stopWhy, results, pages)
    if not results then return done(why) end
    -- The pointer reached the card while the browse was out: no lookups now, so the buy finds the pipe free
    -- sooner (#267). The items aren't marked looked up, so the next check looks them up.
    local nowHeld = self.engine and self.engine:holdReason()
    local skipLookups = nowHeld ~= nil and not (peek and SnipeView.SOFT[nowHeld])
    local worthOf, maxOf, whyOf, levelOf = {}, {}, {}, {}
    local function max(itemID)
      if maxOf[itemID] == nil then
        local m, worth, no = self:maxFor(entry, itemID)
        maxOf[itemID], worthOf[itemID], whyOf[itemID] = m or false, worth, no
      end
      return maxOf[itemID] or nil, whyOf[itemID]
    end
    local function level(itemID)
      if levelOf[itemID] == nil then
        local info = self.addon.auctionAPI and self.addon.auctionAPI:itemInfo("i:" .. itemID)
        levelOf[itemID] = info and info.level or false
      end
      return levelOf[itemID] or nil
    end
    local name = ns.DisenchantView.targetName(entry.target, entry.row)
    self:keepListed(entry.target, results)
    local candidates = ns.Sniper.candidates(band, results, max,
      function(key, minPrice) return self.session:fresh(key, minPrice, self:now()) end, level)
    local left = #candidates
    if left == 0 or skipLookups then return done() end
    for _, c in ipairs(candidates) do
      self.session:lookedUp(c.itemKey, c.minPrice, self:now())
      api:auctions(c.itemKey, function(listings)
        if self.run ~= run then return end
        if listings then
          self.session:sawListings(c.itemKey, listings)
          -- Finds kept from an earlier lookup that this one no longer lists are gone (#304).
          self.session:delisted(self:now(), c.itemKey, listings, SnipeView.GONE, self.buying)
          self:logged()
        end
        self:addFinds(self.session, c.itemKey, listings, { worth = worthOf[c.itemKey.itemID],
          max = c.max, target = name, level = c.level, source = entry.target, band = band.min })
        left = left - 1
        if left == 0 then done() else self:refresh() end
      end)
    end
  end, stop)
end

-- Buys a find. Runs inside a click or a mouse wheel turn (a hardware event); the engine checked the limits.
function SnipeView:engineBuy(top, source)
  -- No prune here (#206): nothing but the buy goes before PlaceBid (#130). Every redraw prunes, so the card
  -- shows what this buys.
  local find = top.ref
  if not (self.running and self.session) or self.buying then return end
  local api = self:api()
  -- A browse came after its lookup: PlaceBid would get no answer, so its item is read again first (#273). The
  -- read queues behind a check still out, so a notch off the card while busy still starts it (#277).
  if not self:freshFind(find) then return self:freshen(find) end
  -- Still answering the last buy or check: a buy now would be refused, so this notch does nothing; checks hold
  -- a moment so the next one finds the auction house free (#101, #279).
  if not api:ready() then
    if self.engine then self.engine:wantBuy() end
    return self:refresh()
  end
  -- PlaceBid goes first and the view is redrawn after it (#130): with the redraw first, the game blocked
  -- PlaceBid from the click and the wheel in game. self.buying is set first so a second notch in the same
  -- moment doesn't buy twice.
  self.buying = find
  -- The answer counts in the session the buy was made in, even after Stop or a new Start.
  local session, engine = self.session, self.engine
  api:buy(find.auctionID, find.price, function(bought, failure, kind)
    if self.buying == find then self.buying = nil end
    if bought then
      session:bought(self:now(), find)
      -- Counted toward the cap of the session it was bought in, not one started since.
      if engine and self.session == session then engine:bought(find.price) end
      -- find.price is one auction's buyout (buyoutAmount is per item: a result of quantity n is n single
      -- auctions), and PlaceBid buys one of them.
      if self.addon.purchases then self.addon.purchases:bought(find.itemID, find.link, 1, find.price, self:now()) end
      if self.addon.ledgerAPI then self.addon.ledgerAPI:bought(find.itemID, find.name, 1, find.price, "Snipe") end
      -- pcall: the record must never cost the redraw below.
      if self.addon.snipeProfit then
        pcall(function()
          self.addon.snipeProfit:bought(find.itemID, find.link, find.price, self:now(), self:profitTarget(find))
        end)
      end
    else
      session:missed(self:now(), find, failure, kind)
      -- Not "no answer" (it may still go through, then it counts as bought) nor never sent (#486).
      if engine and self.session == session and kind ~= "unknown" and kind ~= "unsent" then engine:missed() end
    end
    if self.session == session then self:logged() end
    self:refresh()
  end, source)
  self:refresh()
end

-- The target a bought find counts toward in Disenchant > Results (#254): a copy of its name, item level
-- band, profit and the worth the sniper saw, taken now so a later edit of the target doesn't move it.
function SnipeView:profitTarget(find)
  local target = find.source
  if type(target) ~= "table" then return nil end
  local row = self.dview and self.dview:rowFor(find.band)
  local max = row and row.band.max
  if not max then
    for _, b in ipairs(ns.Disenchant.greenBands()) do
      if b.min == find.band then max = b.max end
    end
  end
  return { name = ns.Targets.typesText(target), min = find.band, max = max,
    profit = ns.Targets.profitText(target), worth = find.worth }
end

ns.SnipeView = SnipeView
return SnipeView
