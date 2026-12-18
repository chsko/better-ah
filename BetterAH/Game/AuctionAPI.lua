-- Auction API: the only module that calls Forever's auction house functions. Forever has
-- C_AuctionHouse only (ADR 0004). Scans use ReplicateItems, which returns every listing on
-- the market in one reply. Checked in game with /bah selftest; specs use spec/fake_client.lua.
local _, ns = ...
ns = ns or {}

local AuctionAPI = {}
AuctionAPI.__index = AuctionAPI

AuctionAPI.TIMEOUT = 120

-- The server answers one full scan (ReplicateItems) per 15 minutes per Battle.net account, whichever
-- addon or character asks (#114). A request inside that window gets no answer at all.
AuctionAPI.THROTTLE = 15 * 60

-- An answer nobody here asked for (another addon's request) is read as our scan, but repeat events for
-- one answer within this many seconds are not read again.
AuctionAPI.ANSWER_GAP = 60

-- How often the replicate list is checked directly, in case the update event never comes.
AuctionAPI.POLL = 1

-- Listings read per slice (#549): the replicate list (200k-430k listings) is read a few milliseconds
-- per frame (ns.Slices), not in one frame, which froze the game for seconds.
AuctionAPI.READ_SLICE = 250
-- Listings' worth of price recording per slice (PriceDB scan recorder).
AuctionAPI.RECORD_SLICE = 500
-- Seconds an answer may take to read and record. Past it (a Lua error stopped the work), the scan is
-- ended, so it can't block every later scan until a reload.
AuctionAPI.READ_LIMIT = 180

-- Auction house events watched during a scan, only to report what the client did when a
-- scan fails. Unknown events are skipped (RegisterEvent errors on them).
AuctionAPI.TRACE_EVENTS = {
  "REPLICATE_ITEM_LIST_UPDATE", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "AUCTION_HOUSE_BROWSE_FAILURE", "UI_ERROR_MESSAGE",
}

-- Maps (uiMapID) whose only auction house is a neutral one: Tanaris (Gadgetzan),
-- Stranglethorn Vale (Booty Bay) and Winterspring (Everlook).
AuctionAPI.NEUTRAL_MAPS = { [1446] = "Gadgetzan", [1434] = "Booty Bay", [1452] = "Everlook" }

-- env is the game's global table (_G in the client, a fake in specs).
function AuctionAPI.new(env)
  -- store: { askedAt, askedBy, answeredAt }: the last full scan request, ours ("us") or another addon's
  -- ("other"), and when the server last answered one (for any addon).
  local self = setmetatable({ env = env, store = {} }, AuctionAPI)
  self.events = env.CreateFrame("Frame")
  self.events:SetScript("OnEvent", function(_, event, ...) self:onEvent(event, ...) end)
  self.events:RegisterEvent("AUCTION_HOUSE_SHOW")
  self.events:RegisterEvent("AUCTION_HOUSE_CLOSED")
  -- Always watched: the answer to another addon's request lands in the same replicate list.
  self.events:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
  self:hookReplicate()
  return self
end

-- Keeps the last full scan request in saved variables, so the 15-minute wait survives a reload and a
-- change of character (the limit is per account, like BetterAHDB). A request noted before the saved
-- variables loaded is kept when it is newer.
function AuctionAPI:useStore(store)
  local early = self.store
  self.store = store
  if early.askedAt and (tonumber(store.askedAt) or 0) < early.askedAt then
    store.askedAt, store.askedBy = early.askedAt, early.askedBy
  end
  if early.answeredAt and (tonumber(store.answeredAt) or 0) < early.answeredAt then
    store.answeredAt = early.answeredAt
  end
end

-- When the last full scan was asked for (server time) and by whom ("us" or "other"), or nil; and when
-- the server last answered one, or nil. A saved time from the future (a clock that jumped, a hand edit)
-- is pulled back to now and saved, so the 15 minutes run from there instead of holding scans back (#274).
function AuctionAPI:lastAsk()
  local store, now = self.store, self:now()
  for _, field in ipairs({ "askedAt", "answeredAt" }) do
    local at = tonumber(store[field])
    if at and now > 0 and at > now then store[field] = now end
  end
  return tonumber(store.askedAt), store.askedBy, tonumber(store.answeredAt)
end

-- True while the server's 15 minutes from the last request or answer (any addon's) still run.
function AuctionAPI:windowOpen()
  local askedAt, _, answeredAt = self:lastAsk()
  local from = askedAt and answeredAt and math.max(askedAt, answeredAt) or askedAt or answeredAt
  return from ~= nil and self:now() - from < AuctionAPI.THROTTLE
end

function AuctionAPI:noteAsk(by)
  self.store.askedAt, self.store.askedBy = self:now(), by
end

-- Notices every ReplicateItems call, also other addons' (ForeverForge, TSM, Auctionator), because they
-- use up the same 15 minutes. hooksecurefunc runs after the call and leaves it untouched.
function AuctionAPI:hookReplicate()
  local C, hook = self.env.C_AuctionHouse, self.env.hooksecurefunc
  if not (C and type(C.ReplicateItems) == "function" and type(hook) == "function") then return end
  pcall(hook, C, "ReplicateItems", function() self:onReplicateCall() end)
end

-- Another addon asked for a full scan: onOtherScan() is told, so the next scan of ours moves. Whether the
-- server answers it shows when REPLICATE_ITEM_LIST_UPDATE comes (onOtherAnswer). A request inside the
-- server's 15 minutes is ignored by the server and doesn't move them: an addon asking over and over must
-- not hold our scans back for ever (#274). If the server answers it after all, onUnaskedAnswer notes that.
function AuctionAPI:onReplicateCall()
  if self.asking or self:windowOpen() then return end
  self:noteAsk("other")
  if self.onOtherScan then pcall(self.onOtherScan) end
end

local function nonEmpty(value)
  if type(value) == "string" and value ~= "" then return value end
  return nil
end

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, value = pcall(fn, ...)
  if ok then return value end
  return nil
end

-- Every realm source we know of, for the self-test only (ADR 0005).
function AuctionAPI.realmSources(env)
  local guid = try(env.UnitGUID, "player")
  return {
    { "GetNormalizedRealmName", nonEmpty(try(env.GetNormalizedRealmName)) },
    { "GetRealmName", nonEmpty(try(env.GetRealmName)) },
    { "UnitGUID server id", type(guid) == "string" and guid:match("^Player%-(%d+)%-") or nil },
  }
end

-- The neutral auction house's name when the player stands at one, else nil.
function AuctionAPI.neutralHouse(env)
  local map = env.C_Map and try(env.C_Map.GetBestMapForUnit, "player")
  return map and AuctionAPI.NEUTRAL_MAPS[map]
end

-- The ruleset the character plays on (ADR 0005): "Normal", "PvP", "Roleplay", "Roleplay PvP" or
-- "Hardcore", from the game rules that are on, the way TSM reads it on Forever. GetActiveGameMode and
-- GetForeverExperiencePreset say 1 on both Normal and PvP, so they can't tell rulesets apart. A client
-- without these rules, or whose rules can't be read, falls back to GetActiveGameMode.
function AuctionAPI.ruleset(env)
  local rules, enum = env.C_GameRules, env.Enum and env.Enum.GameRule
  if rules and rules.IsGameRuleActive and enum and enum.PvPRuleset ~= nil then
    -- A rule that can't be read must not quietly count as off: that would file a PvP character
    -- under Normal. Then the whole rules path is skipped.
    local readable = true
    local function on(name)
      if enum[name] == nil then return false end
      local value = try(rules.IsGameRuleActive, enum[name])
      if type(value) ~= "boolean" then readable = false end
      return value == true
    end
    local hardcore, pvp, rp = on("HardcoreRuleset"), on("PvPRuleset"), on("RPRuleset")
    if readable then
      if hardcore then return "Hardcore" end
      if rp and pvp then return "Roleplay PvP" end
      if rp then return "Roleplay" end
      if pvp then return "PvP" end
      return "Normal"
    end
  end
  local mode = rules and try(rules.GetActiveGameMode)
  return mode ~= nil and tostring(mode) or "default"
end

-- The market the player is on now: key, parts, or nil and a reason.
-- Realm is pinned empty (ADR 0005): Forever has rulesets instead of realms and its
-- GetRealmName() is empty, so the market is ruleset plus faction. Realm sources are only
-- reported by the self-test. Neutral auction houses are their own faction, "Neutral".
function AuctionAPI.currentMarket(env)
  local faction = AuctionAPI.neutralHouse(env) and "Neutral" or nonEmpty(try(env.UnitFactionGroup, "player"))
  if not faction then return nil, "Your faction isn't known yet." end
  local parts = { realm = "", ruleset = AuctionAPI.ruleset(env), faction = faction }
  local ok, key = pcall(ns.MarketKey.build, parts)
  if not ok then return nil, tostring(key) end
  return key, parts
end

-- An item's name from the client's item cache, or nil while it isn't loaded.
function AuctionAPI:itemName(item)
  local id = type(item) == "string" and tonumber(item:match("^i:(%d+)$"))
  if not id then return nil end
  local items = self.env.C_Item
  return nonEmpty(items and try(items.GetItemNameByID, id)) or nonEmpty(try(self.env.GetItemInfo, id))
end

-- What Disenchant needs to know about an item, from GetItemInfo: { id, quality, classID, level, equip, bind },
-- or nil while the item isn't in the client's cache.
function AuctionAPI:itemInfo(item)
  local id = type(item) == "string" and tonumber(item:match("^i:(%d+)$"))
  if not id then return nil end
  -- The global GetItemInfo, or C_Item.GetItemInfo where a client only has that one.
  local get = self.env.GetItemInfo
  if type(get) ~= "function" then get = self.env.C_Item and self.env.C_Item.GetItemInfo end
  if type(get) ~= "function" then return nil end
  local r = { pcall(get, id) }
  if not r[1] or r[2] == nil then return nil end
  -- name, link, quality, itemLevel, minLevel, type, subType, stackCount, equipLoc, texture, sellPrice, classID,
  -- subclassID, bindType (1 = binds on pickup)
  return { id = id, quality = r[4], level = r[5], required = r[6], equip = r[10], classID = r[13],
    subclassID = r[14], bind = r[15] }
end

-- An item's class, subclass and equip slot from GetItemInfoInstant, which answers without the item being
-- in the client's cache: { id, classID, subclassID, equip }, or nil when the client has no such call.
function AuctionAPI:itemType(item)
  local id = type(item) == "string" and tonumber(item:match("^i:(%d+)$"))
  if not id then return nil end
  local get = self.env.GetItemInfoInstant
  if type(get) ~= "function" then get = self.env.C_Item and self.env.C_Item.GetItemInfoInstant end
  if type(get) ~= "function" then return nil end
  local r = { pcall(get, id) }
  if not r[1] or r[2] == nil then return nil end
  -- itemID, type, subType, equipLoc, icon, classID, subclassID
  return { id = id, equip = r[5], classID = r[7], subclassID = r[8] }
end

function AuctionAPI:now()
  return try(self.env.GetServerTime) or try(self.env.time) or 0
end

-- Starts a full scan. onDone(listings, info, release) gets listings plus
-- { listings, incomplete, skipped, seconds, frames } on success, or (nil, message) on failure. The
-- answer is read over several frames (#549); the scan counts as running (self.pending) until then.
-- When onDone returns true the scan keeps running until it calls release(): for work on the
-- listings that also takes several frames.
-- Returns true when the scan started, or false and a message.
-- opts.listen: don't ask; read the answer to another addon's request, which has just come.
function AuctionAPI:scan(onDone, opts)
  local listen = opts and opts.listen
  local C = self.env.C_AuctionHouse
  if self.pending then return false, "A scan is already running." end
  if not self.open then return false, "Open the auction house to scan." end
  if not (C and C.ReplicateItems and C.GetNumReplicateItems and C.GetReplicateItemInfo) then
    return false, "This client can't do a full scan (C_AuctionHouse.ReplicateItems is missing)."
  end
  -- The client keeps the last replicate list, so remember its size: polling only accepts a
  -- list that differs from it, never an old one left over from an earlier or throttled scan.
  local pending = { onDone = onDone, started = self:now(), seen = {}, order = {}, first = {}, unknown = {},
    before = try(C.GetNumReplicateItems) or 0, stable = 0, listen = listen or nil }
  self.pending = pending
  for _, event in ipairs(AuctionAPI.TRACE_EVENTS) do
    if not pcall(self.events.RegisterEvent, self.events, event) then pending.unknown[#pending.unknown + 1] = event end
  end
  local ok, err = true, nil
  if not listen then
    self.asking = true
    ok, err = pcall(C.ReplicateItems)
    self.asking = false
    -- Noted even when no answer comes: a request whose answer is lost still spends the 15 minutes (#274).
    if ok then self:noteAsk("us") end
  end
  if not ok then
    -- The caller hears of a refusal from the return value only, so it is counted as one failure.
    pending.onDone = nil
    self:finish()
    return false, "The auction house refused the scan: " .. tostring(err)
  end
  if listen then
    -- An event with an empty list is no answer: don't record it as a scan.
    if pending.before == 0 then
      self:finish(nil, "Another addon's full scan came back empty.")
      return true
    end
    self:complete("another addon's request")
    return true
  end
  if self.env.C_Timer then
    self:poll(pending)
    self.env.C_Timer.After(AuctionAPI.TIMEOUT, function()
      if self.pending == pending and not pending.reading then
        self:finish(nil, "No reply from the auction house after " .. AuctionAPI.TIMEOUT
          .. " seconds. The server answers one full scan per 15 minutes per account, for all addons. "
          .. self:diagnosis(pending))
      end
    end)
  end
  return true
end

-- What the client did during a failed scan, for the self-test.
function AuctionAPI:diagnosis(pending)
  local events = {}
  for _, event in ipairs(pending.order) do
    local first = pending.first[event]
    events[#events + 1] = event .. " x" .. pending.seen[event] .. (first and (" (" .. first .. ")") or "")
  end
  return string.format("(replicate list: %s listings before, %s now; events: %s; not in this client: %s)",
    tostring(pending.before), tostring(try(self.env.C_AuctionHouse.GetNumReplicateItems)),
    #events > 0 and table.concat(events, ", ") or "none",
    #pending.unknown > 0 and table.concat(pending.unknown, ", ") or "none")
end

-- Fallback for clients that fill the replicate list without firing REPLICATE_ITEM_LIST_UPDATE:
-- read it once its size is non-zero, differs from the size before the scan, and has stayed the
-- same for two polls in a row.
function AuctionAPI:poll(pending)
  self.env.C_Timer.After(AuctionAPI.POLL, function()
    if self.pending ~= pending or pending.reading then return end
    local n = try(self.env.C_AuctionHouse.GetNumReplicateItems) or 0
    if n > 0 and n ~= pending.before and n == pending.lastCount then
      pending.stable = pending.stable + 1
      if pending.stable >= 2 then return self:complete("polling") end
    else
      pending.stable = 0
    end
    pending.lastCount = n
    self:poll(pending)
  end)
end

function AuctionAPI:finish(listings, info)
  local pending = self.pending
  if pending and pending.job then pending.job:cancel() end
  self.pending = nil
  for _, event in ipairs(AuctionAPI.TRACE_EVENTS) do
    -- REPLICATE_ITEM_LIST_UPDATE stays registered (another addon's answers).
    if event ~= "REPLICATE_ITEM_LIST_UPDATE" then pcall(self.events.UnregisterEvent, self.events, event) end
  end
  if not (pending and pending.onDone) then return end
  -- A failure ends the scan here. An answer stays running until released: nothing else may start (or
  -- read this answer again) while it is recorded.
  if not listings then return pending.onDone(listings, info) end
  pending.held = true
  self.pending = pending
  local released = false
  local function release()
    if released then return end
    released = true
    if self.pending == pending then self.pending = nil end
    -- Item data loads fire the update event long after the answer; that is not a new answer.
    self.store.answeredAt = self:now()
  end
  pending.release = release
  if pending.onDone(listings, info, release) ~= true then release() end
end

-- The answer came: read it over several frames, then hand it over.
function AuctionAPI:complete(via)
  local pending = self.pending
  self.store.answeredAt = self:now()
  pending.reading = true
  local seconds = self:now() - pending.started
  local reader = self:replicateReader()
  local timer = self.env.C_Timer
  if timer and timer.After then
    timer.After(AuctionAPI.READ_LIMIT, function()
      if self.pending ~= pending then return end
      if pending.release then return pending.release() end
      self:finish(nil, "Reading the full scan stopped. Next scan in 15 minutes.")
    end)
  end
  pending.job = ns.Slices.run(self.env, function()
    if self.pending ~= pending then return true end
    return reader:step(AuctionAPI.READ_SLICE)
  end, function()
    if self.pending ~= pending then return end
    if reader.failed then return self:finish(nil, reader.failed) end
    local info = reader.info
    info.seconds, info.via, info.frames = seconds, via, pending.job and pending.job.frames or 1
    self:finish(reader.listings, info)
  end, { onError = function(message)
    if self.pending ~= pending then return end
    AuctionAPI.log("error", "reading the full scan failed: %s", message)
    self:finish(nil, "Reading the full scan failed: " .. message)
  end })
end

-- Writes to the debug log when it is on (Game/DebugHooks.lua loads later, so it is looked up here).
function AuctionAPI.log(what, fmt, ...)
  local hooks = ns.DebugHooks
  if hooks and hooks.add then pcall(hooks.add, what, fmt, ...) end
end

-- Reads the replicate list a slice at a time: reader:step(limit) reads up to limit listings and
-- returns true when it is done (reader.listings, reader.info), or failed (reader.failed: why).
-- Indices start at 0. The return order follows C_AuctionHouse.GetReplicateItemInfo; the self-test
-- shows a sample to confirm it in Forever. A list that changes size while it is read (a new answer,
-- or the client dropped it) fails: its indices no longer mean the same listings.
local Reader = {}
Reader.__index = Reader

function AuctionAPI:replicateReader()
  local C = self.env.C_AuctionHouse
  return setmetatable({ api = self, C = C, n = try(C.GetNumReplicateItems) or 0, i = 0, listings = {},
    requested = {}, info = { listings = 0, incomplete = 0, skipped = 0 } }, Reader)
end

function Reader:step(limit)
  local C, info, listings, requested = self.C, self.info, self.listings, self.requested
  if (try(C.GetNumReplicateItems) or 0) ~= self.n then
    self.failed = "The full scan's answer changed while it was read. Next scan in 15 minutes."
    return true
  end
  local items = self.api.env.C_Item
  local load = items and items.RequestLoadItemDataByID
  local i, last = self.i, math.min(self.n, self.i + limit)
  while i < last do
    local ok, name, _, count, quality, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID, hasAllInfo =
      pcall(C.GetReplicateItemInfo, i)
    i = i + 1
    if ok and itemID then
      listings[#listings + 1] = {
        item = "i:" .. tostring(itemID), name = nonEmpty(name), count = count, buyout = buyout,
        owner = nonEmpty(owner), quality = quality,
      }
      if not hasAllInfo then
        info.incomplete = info.incomplete + 1
        -- Ask the client to load the item, so the next scan or the Prices view has its name. Once per
        -- item: a scan has ~140k such listings of a few thousand items, and each load fires an event.
        if load and not requested[itemID] then
          requested[itemID] = true
          pcall(load, itemID)
        end
      end
    else
      info.skipped = info.skipped + 1
      -- The client may drop the list when the auction house closes: a partial read is no full scan.
      if not self.api.open then
        self.failed = "The auction house closed while the full scan was read. Next scan in 15 minutes."
        return true
      end
    end
  end
  self.i = i
  info.listings = #listings
  return i >= self.n
end

function AuctionAPI:onEvent(event, ...)
  if event == "REPLICATE_ITEM_LIST_UPDATE" and not self.pending then
    return self:onUnaskedAnswer()
  end
  local busy = self.pending and (self.pending.reading or self.pending.held)
  if event == "AUCTION_HOUSE_SHOW" then
    self.open = true
    return
  elseif event == "AUCTION_HOUSE_CLOSED" then
    self.open = false
    -- An answer being read is already here: reading it goes on (#549).
    if self.pending and not busy then self:finish(nil, "The auction house closed before the scan finished.") end
    return
  end
  local pending = self.pending
  -- Events while the answer is read (item data loading fires the update event thousands of times)
  -- are not a new answer.
  if not pending or busy then return end
  if not pending.seen[event] then
    pending.order[#pending.order + 1] = event
    -- Keep the first text argument (for example a UI error message) to tell events apart.
    for i = 1, select("#", ...) do
      local arg = select(i, ...)
      if type(arg) == "string" and arg ~= "" then
        pending.first[event] = arg
        break
      end
    end
  end
  pending.seen[event] = (pending.seen[event] or 0) + 1
  if event == "REPLICATE_ITEM_LIST_UPDATE" then
    -- The same guard as polling: an empty list, or one the same size as before our request, is no answer
    -- (a throttled request, or the list from an earlier scan). Keep waiting; polling or the timeout ends it.
    local n = try(self.env.C_AuctionHouse.GetNumReplicateItems) or 0
    if n > 0 and n ~= pending.before then self:complete("event") end
  end
end

-- A full scan answer came while no scan of ours waited: another addon's request (or a late answer to one
-- of ours). It used up the 15 minutes either way; onOtherAnswer() may read it as our scan.
function AuctionAPI:onUnaskedAnswer()
  local now, answered = self:now(), tonumber(self.store.answeredAt)
  if answered and now - answered < AuctionAPI.ANSWER_GAP then return end
  self.store.answeredAt = now
  if self.open and self.onOtherAnswer then pcall(self.onOtherAnswer) end
end

-- Runs a scan of the current market into the price database and keeps a report for the
-- self-test. onDone(ok, message) is called when it ends. opts as for AuctionAPI:scan. The listings
-- are recorded over several frames (#549); the scan counts as running until they are.
function AuctionAPI.scanIntoPrices(addon, onDone, opts)
  local api = addon.auctionAPI
  local key, why = AuctionAPI.currentMarket(api.env)
  if not key then return false, why end
  local started, refused = api:scan(function(listings, info, release)
    if not listings then
      addon.lastScanReport = { ok = false, detail = info }
      return onDone(false, "Scan failed. " .. info)
    end
    -- Many listings arrive without a name (the item isn't in the client's cache yet); name what we can,
    -- once per item.
    local recorder = addon.prices:scanRecorder(key, api:now(), listings, {
      nameOf = function(item) return api:itemName(item) end,
    })
    local job
    job = ns.Slices.run(api.env, function() return recorder:step(AuctionAPI.RECORD_SLICE) end, function()
      local items, first = recorder.items, listings[1]
      local name = first and (first.name or api:itemName(first.item))
      local failed = recorder.failed
          and string.format(", %d items failed (first: %s)", recorder.failed, recorder.firstError) or ""
      AuctionAPI.log("scan", "full scan recorded: %d items in %d frames%s", items, job and job.frames or 1, failed)
      addon.lastScanReport = {
        ok = true,
        detail = string.format("%d listings, %d items, %d without full info, %d unreadable, %ds via %s, "
          .. "read in %d frames, recorded in %d frames%s; first: %s",
          info.listings, items, info.incomplete, info.skipped, info.seconds, info.via or "?",
          info.frames or 1, job and job.frames or 1, failed,
          first and string.format("%s x%s for %s", tostring(name or first.item), tostring(first.count),
            tostring(first.buyout)) or "none"),
      }
      -- The views redraw on the next frame, not in the one the last slice used.
      local function done()
        release()
        onDone(true, string.format("%s %d listings of %d items in %d seconds.",
          opts and opts.listen and "Read another addon's full scan:" or "Scanned", info.listings, items, info.seconds))
      end
      local timer = api.env.C_Timer
      if timer and timer.After then timer.After(0, done) else done() end
    end, { later = true, onError = function(message)
      -- A slice that throws ends the scan now, as a failure, instead of holding it until READ_LIMIT (#553).
      AuctionAPI.log("error", "recording the full scan failed: %s", message)
      addon.lastScanReport = { ok = false, detail = "Recording failed: " .. message }
      release()
      onDone(false, "Scan failed. Saving its prices failed: " .. message)
    end })
    return true
  end, opts)
  -- A refusal comes back here only (not through onDone): the self-test still shows it.
  if not started then addon.lastScanReport = { ok = false, detail = refused } end
  return started, refused
end

function AuctionAPI.install(env, addon)
  local api = AuctionAPI.new(env)
  addon.auctionAPI = api
  if addon.Probes then
    local suite = addon.Probes.suite()
    suite:add("Realm sources", function()
      local out = {}
      for _, source in ipairs(AuctionAPI.realmSources(env)) do
        out[#out + 1] = source[1] .. "=" .. tostring(source[2] or "(empty)")
      end
      return "info", table.concat(out, ", ")
    end)
    suite:add("Neutral auction house", function()
      local map = env.C_Map and try(env.C_Map.GetBestMapForUnit, "player")
      return "info", string.format("map %s: %s", tostring(map), AuctionAPI.neutralHouse(env) or "not neutral")
    end)
    suite:add("Market key", function()
      local key, why = AuctionAPI.currentMarket(env)
      if not key then return "fail", why end
      return "pass", string.format("%q (%s)", key, ns.MarketKey.describe(key))
    end)
    suite:add("Full scan", function()
      local report = addon.lastScanReport
      if not report then
        return "info", "not run yet: open the auction house, wait for a full scan, then run this again"
      end
      return report.ok and "pass" or "fail", report.detail
    end)
  end
  return api
end

ns.AuctionAPI = AuctionAPI
if ns.MarketKey and CreateFrame then AuctionAPI.install(_G, ns) end
return AuctionAPI
