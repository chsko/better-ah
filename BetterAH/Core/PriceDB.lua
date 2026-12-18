-- Price database: scans recorded per market (ADR 0001, ADR 0003). Pure: callers pass plain
-- listing tables and a time; nothing here calls the WoW API.
local _, ns = ...
ns = ns or {}

local PriceDB = {}
PriceDB.__index = PriceDB

-- store is the saved-variables table to keep data in (BetterAHDB.prices in the client).
function PriceDB.new(store)
  return setmetatable({ store = store or {} }, PriceDB)
end

local function marketData(self, key, create)
  local data = self.store[key]
  if not data and create then
    data = { items = {} }
    self.store[key] = data
  end
  return data
end

local MarketValue = function() return ns.MarketValue end
-- Records one item's point (below, with recordPoints).
local recordPoint
PriceDB.HISTORY_DAYS = 30
PriceDB.MAX_PRICE = 2 ^ 31 - 1 -- the most copper a character can hold; imports above it are refused

-- Records one scan of a market. listings is an array of
--   { item = "i:2589", name = "Linen Cloth", count = 20, buyout = 12000 }
-- where buyout is the whole stack's buyout in copper (0 or nil for bid-only listings).
-- Every item seen gets its lowest buyout per unit, its quantity and a market value point for today;
-- items not in this scan keep their earlier numbers and seen time. Returns the number of distinct items.
-- With some = true the listings are a scan of only some items (the materials scan): each one counts
-- like a full scan of that item, but the market's lastScan stays.
function PriceDB:recordScan(key, time, listings, some)
  local recorder = self:scanRecorder(key, time, listings, { some = some })
  while not recorder:step(math.huge) do end
  -- Callers that record in one go hear of a failed item, as before the recorder skipped them.
  if recorder.failed then error(recorder.firstError, 0) end
  return recorder.items
end

-- The same as recordScan, a slice at a time (#549): a full scan has 200k-430k listings, too many
-- for one frame. recorder:step(limit) does about limit listings' worth of work and returns true once
-- the scan is recorded; recorder.items is then the number of items. Nothing else may change
-- listings until then. opts.some: as recordScan's; opts.nameOf(item): a name for an item none of
-- whose listings had one (asked once per item). An item whose recording throws is skipped, not the
-- whole scan (#553): recorder.failed counts them and recorder.firstError says what the first one was.
local Recorder = {}
Recorder.__index = Recorder

function PriceDB:scanRecorder(key, time, listings, opts)
  return setmetatable({ db = self, key = key, time = time, listings = listings, some = opts and opts.some,
    nameOf = opts and opts.nameOf, seen = {}, order = {}, i = 0, j = 0, phase = "group" }, Recorder)
end

function Recorder:step(limit)
  local work = 0
  if self.phase == "group" then
    local listings, seen, order = self.listings, self.seen, self.order
    local i, n = self.i, #listings
    while i < n and work < limit do
      i = i + 1
      work = work + 1
      local l = listings[i]
      local count = tonumber(l.count) or 0
      if l.item ~= nil and count > 0 then
        local entry = seen[l.item]
        if not entry then
          entry = { quantity = 0, listings = {} }
          seen[l.item] = entry
          order[#order + 1] = l.item
        end
        if not entry.name and l.name and l.name ~= "" then entry.name = l.name end
        entry.quantity = entry.quantity + count
        entry.listings[#entry.listings + 1] = { count = count, buyout = tonumber(l.buyout) or 0 }
      end
    end
    self.i = i
    if i < n then return false end
    self.phase = "value"
    self.data = marketData(self.db, self.key, true)
    self.day = MarketValue().day(self.time)
  end
  local order, seen, source = self.order, self.seen, self.some and "itemscan" or "scan"
  local j = self.j
  while j < #order and work < limit do
    j = j + 1
    local item = order[j]
    local entry = seen[item]
    seen[item] = nil
    work = work + #entry.listings
    local ok, err = pcall(self.recordItem, self, item, entry, source)
    if not ok then
      self.failed = (self.failed or 0) + 1
      self.firstError = self.firstError or (tostring(item) .. ": " .. tostring(err))
    end
  end
  self.j = j
  if j < #order then return false end
  if not self.items then
    if source == "scan" then self.data.lastScan = self.time end
    self.data.updated = (self.data.updated or 0) + 1
    self.items = #order
  end
  return true
end

function Recorder:recordItem(item, entry, source)
  if not entry.name and self.nameOf then entry.name = self.nameOf(item) end
  local value, info = MarketValue().scanValue(entry.listings)
  recordPoint(self.data, self.day, self.time, item, {
    name = entry.name, value = value, lowest = info and info.lowest, quantity = entry.quantity,
    listings = #entry.listings, units = info and info.units, used = info and info.used,
    dropped = info and info.dropped,
  }, source)
end

-- Records what one item's search found right now (the Post view looks up each item it posts), as
-- a market value point for today. listings is an array of { unit = copper per unit, count = units,
-- ownCount = how many of them are the player's }; only other sellers' units count, so the player's own
-- listings can't move the value their floor comes from. Because that value also sets the floor of
-- the post that undercuts these listings, it is the median unit price (not the cheapest band a scan
-- averages), so the one cheap listing being undercut can't set its own floor; it needs at least
-- MIN_SEARCH_UNITS units over at least two listings, is taken at most once per item per day, and never
-- on a day a full scan already saw the item. It is not a scan: lastScan, lowest,
-- quantity and seen stay as the last scan left them. Returns true when it recorded a value.
PriceDB.MIN_SEARCH_UNITS = 3

function PriceDB:recordSearch(key, time, item, listings, name)
  local stacks, units = {}, 0
  for _, l in ipairs(listings or {}) do
    local count, unit = tonumber(l.count) or 0, tonumber(l.unit) or 0
    count = count - math.min(count, tonumber(l.ownCount) or 0)
    if count > 0 and unit > 0 then
      units = units + count
      stacks[#stacks + 1] = { count = count, unit = unit }
    end
  end
  if units < PriceDB.MIN_SEARCH_UNITS or #stacks < 2 then return false end
  local data = marketData(self, key)
  local e = data and data.items[item]
  local today = MarketValue().day(time)
  for _, field in ipairs({ "scan", "search" }) do
    local day = e and e[field] and tonumber(string.match(e[field], "^(%-?%d+):"))
    if day == today then return false end
  end
  table.sort(stacks, function(a, b) return a.unit < b.unit end)
  local middle, seen, value = math.ceil(units / 2), 0, nil
  for _, s in ipairs(stacks) do
    seen = seen + s.count
    if seen >= middle then value = math.floor(s.unit + 0.5) break end
  end
  if not value or value < 1 then return false end
  self:recordPoints(key, time, { [item] = { name = name, value = value, units = units } }, "search")
  return true
end

-- Records imported prices (ADR 0001): prices maps item to { value = copper, name = optional }.
-- They go through recordPoints like a scan, so market value and history treat them the same way.
-- Returns the number of items taken.
function PriceDB:importPrices(key, time, prices)
  local points, n = {}, 0
  for item, p in pairs(prices) do
    local value = tonumber(p.value)
    if value and value >= 1 and value <= PriceDB.MAX_PRICE then
      points[item] = { name = p.name, value = math.floor(value) }
      n = n + 1
    end
  end
  self:recordPoints(key, time, points, "import")
  return n
end

-- History is kept per item as one short string, "day:value:points;day:value:points", oldest day
-- first. A full scan has about 7,000 items, so a table per day per item would make the saved
-- variables tens of megabytes; this keeps 30 days at a few hundred bytes per item.
local function decodeHistory(str)
  local out = {}
  for day, value, points in string.gmatch(str or "", "(%-?%d+):(%d+):(%d+)") do
    out[#out + 1] = { day = tonumber(day), value = tonumber(value), points = tonumber(points) }
  end
  return out
end

local function encodeHistory(history)
  local parts = {}
  -- %.0f, not %d: WoW's string.format refuses %d past 2^31 with an error that names no file (#553).
  for i, h in ipairs(history) do parts[i] = string.format("%d:%.0f:%d", h.day, h.value, h.points) end
  return table.concat(parts, ";")
end

-- Adds a value to the item's point for that day, keeping days in order and the newest 30.
local function addToHistory(e, day, value)
  local history = decodeHistory(e.hist)
  local at = #history + 1
  for i = #history, 1, -1 do
    if history[i].day == day then
      local h = history[i]
      h.value = math.floor((h.value * h.points + value) / (h.points + 1) + 0.5)
      h.points = h.points + 1
      at = nil
      break
    elseif history[i].day < day then
      break
    end
    at = i
  end
  if at then table.insert(history, at, { day = day, value = value, points = 1 }) end
  local newest = history[#history].day
  while history[1].day <= newest - PriceDB.HISTORY_DAYS do table.remove(history, 1) end
  e.hist = encodeHistory(history)
end

-- The one way prices get in. points maps item to
--   { value, name, lowest, quantity, listings, units, used, dropped } (all optional but value)
-- and each value is added to the item's history point for that day (averaged with earlier points
-- of the same day). A scan also updates the item's lowest buyout, quantity and seen time, and keeps
-- how its value was worked out; a search (recordSearch) keeps only how its value was worked out; an
-- import only notes the day it came in.
function recordPoint(data, day, time, item, p, source)
  -- A value above what a character can hold is a troll listing (Forever's 9,999,999g 99s 99c cap), not
  -- a price: it stays out of the history. One such item stopped a whole full scan's recording (#553).
  if p.value and p.value > PriceDB.MAX_PRICE then
    local copy = {}
    for k, v in pairs(p) do copy[k] = v end
    copy.value = nil
    p = copy
  end
  local e = data.items[item]
  if not e then
    e = {}
    data.items[item] = e
  end
  if p.name and p.name ~= "" then e.name = p.name end
  if source == "scan" or source == "itemscan" then
    e.lowest, e.quantity, e.listings, e.seen = p.lowest, p.quantity, p.listings, time
    if p.value then e.scan = string.format("%d:%d:%d:%d", day, p.units or 0, p.used or 0, p.dropped or 0) end
  elseif source == "search" then
    if p.value then e.search = string.format("%d:%d:%d:%d", day, p.units or 0, p.used or 0, p.dropped or 0) end
  elseif p.value and (not e.imported or day > e.imported) then
    e.imported = day
  end
  if p.value then addToHistory(e, day, p.value) end
end

function PriceDB:recordPoints(key, time, points, source)
  local data = marketData(self, key, true)
  local day = MarketValue().day(time)
  for item, p in pairs(points) do recordPoint(data, day, time, item, p, source) end
  if source == "scan" then data.lastScan = time end
  data.updated = (data.updated or 0) + 1
end

-- Changes whenever anything about a market's prices changes; for callers that cache.
function PriceDB:version(key)
  local data = marketData(self, key)
  return data and data.updated or 0
end

-- How old the companion's market values (#539) may be before the addon's own are used instead.
PriceDB.COMPANION_FRESH = 2 * 86400

-- The companion's market value of an item (#538, #539): forever-ah.com's daily 10th-percentile
-- price, weighted median over 14 days, from PriceHistory.lua (ns.PriceHistoryData). nil when the
-- file is missing, for another market, older than COMPANION_FRESH, or has no value for the item.
function PriceDB.companionValue(data, key, item, now)
  if type(data) ~= "table" or data.version ~= 1 or data.market ~= key or type(data.values) ~= "table" then
    return nil
  end
  local at = data.valuesAt
  if type(at) ~= "number" or type(now) ~= "number" or math.abs(now - at) > PriceDB.COMPANION_FRESH then
    return nil
  end
  local id = type(item) == "string" and tonumber(item:match("^i:(%d+)$")) or tonumber(item)
  local value = id and data.values[id]
  if type(value) ~= "number" or value <= 0 then return nil end
  return value, at
end

-- An item's market value on a market at time now, or nil. When the companion's file has a fresh
-- value for the item (#539) that is it, with info { source = "forever-ah", at = when it was
-- worked out }. Else the addon's own value from scans; the second value explains it:
--   { days, oldest } from MarketValue.smooth, plus
--   scan = { day, units, used, dropped } for the item's latest scan with buyouts, if any,
--   search = the same for its latest search in the Post view (recordSearch), if any, and
--   imported = the day of its latest imported price, if any.
function PriceDB:marketValue(key, item, now)
  local companion, at = PriceDB.companionValue(self.companion or ns.PriceHistoryData, key, item, now)
  if companion then return companion, { source = "forever-ah", at = at } end
  local data = marketData(self, key)
  local e = data and data.items[item]
  if not (e and e.hist) then return nil end
  local value, info = MarketValue().smooth(decodeHistory(e.hist), now)
  if not value then return nil end
  for _, field in ipairs({ "scan", "search" }) do
    local day, units, used, dropped = string.match(e[field] or "", "^(%-?%d+):(%d+):(%d+):(%d+)$")
    if day then
      info[field] = { day = tonumber(day), units = tonumber(units), used = tonumber(used), dropped = tonumber(dropped) }
    end
  end
  info.imported = e.imported
  return value, info
end

-- What the latest scan or lookup saw of an item (#194, #410): { lowest = cheapest buyout per unit,
-- quantity, seen = time of the scan or lookup that saw it, listed = false when a full scan since then
-- didn't list it, or the latest lookup found none }, or nil when nothing ever saw it.
function PriceDB:current(key, item)
  local data = marketData(self, key)
  local e = data and data.items[item]
  if not (e and e.seen) then return nil end
  if data.lastScan and data.lastScan > e.seen then
    return { quantity = 0, seen = data.lastScan, listed = false }
  end
  if (e.quantity or 0) <= 0 then return { quantity = 0, seen = e.seen, listed = false } end
  return { lowest = e.lowest, quantity = e.quantity, seen = e.seen, listed = true }
end

-- What one lookup's listings say of its item right now (#410), for recordSeen. listings are
-- { unit = copper per unit, count = units } (PostingAPI.readListings; ownCount is ignored: a scan counts
-- the player's own listings too). A listing without a buyout (unit 0) counts toward quantity but not lowest,
-- as in a scan. Gives { lowest, quantity, listings }.
function PriceDB.lookupSummary(listings)
  local lowest, quantity, n = nil, 0, 0
  for _, l in ipairs(listings or {}) do
    local unit, count = tonumber(l.unit) or 0, tonumber(l.count) or 0
    if count > 0 then
      if unit > 0 and (not lowest or unit < lowest) then lowest = unit end
      quantity, n = quantity + count, n + 1
    end
  end
  return { lowest = lowest and math.floor(lowest + 0.5) or nil, quantity = quantity, listings = n }
end

-- The same per item from browse results (C_AuctionHouse.GetBrowseResults: itemKey, totalQuantity, minPrice):
-- item ("i:<id>") to { lowest, quantity }, the cheapest minPrice and summed totalQuantity of that item ID's
-- rows. Only for a complete answer: a cut-off one may miss rows. Random-suffix gear is left out: it has a row
-- per suffix, and a search by name may match only some suffixes, while prices are per item ID.
function PriceDB.browseSummaries(results)
  local out, suffixed = {}, {}
  for _, r in ipairs(results or {}) do
    local key = type(r.itemKey) == "table" and r.itemKey or nil
    local id = key and tonumber(key.itemID)
    if id and (tonumber(key.itemSuffix) or 0) ~= 0 then suffixed["i:" .. id] = true end
    local count, price = tonumber(r.totalQuantity) or 0, tonumber(r.minPrice) or 0
    if id and count > 0 and price > 0 then
      local item = "i:" .. id
      local s = out[item]
      if not s then
        s = { quantity = 0 }
        out[item] = s
      end
      if not s.lowest or price < s.lowest then s.lowest = price end
      s.quantity = s.quantity + count
    end
  end
  for item in pairs(suffixed) do out[item] = nil end
  return out
end

-- Records what lookups saw of some items right now (#410): seen maps item to { lowest, quantity,
-- listings, name } (lookupSummary, browseSummaries); a quantity of 0 means none listed. Only what current()
-- gives changes: no market value point, and lastScan stays, so a full scan still marks what it didn't see.
-- A lookup older than what the item already has is ignored, and so is one that found none of an item
-- nothing has priced yet (no entry is made for it). Returns how many items it took.
function PriceDB:recordSeen(key, time, seen)
  local data, n = nil, 0
  for item, s in pairs(seen or {}) do
    data = data or marketData(self, key, true)
    local e = data.items[item]
    local found = (tonumber(s.quantity) or 0) > 0
    if (e or found) and not (e and e.seen and e.seen > time) then
      if not e then
        e = {}
        data.items[item] = e
      end
      if s.name and s.name ~= "" then e.name = s.name end
      local quantity = math.max(0, math.floor(tonumber(s.quantity) or 0))
      local lowest = quantity > 0 and tonumber(s.lowest) or nil
      e.lowest, e.quantity, e.seen = lowest and lowest > 0 and lowest or nil, quantity, time
      e.listings = quantity > 0 and tonumber(s.listings) or nil
      n = n + 1
    end
  end
  if n > 0 then data.updated = (data.updated or 0) + 1 end
  return n
end

-- Time of the last scan of a market, or nil.
function PriceDB:lastScan(key)
  local data = marketData(self, key)
  return data and data.lastScan
end

-- An item's history on a market, oldest day first: { day, value, points } per day.
function PriceDB:history(key, item)
  local data = marketData(self, key)
  local e = data and data.items[item]
  return decodeHistory(e and e.hist)
end

-- Every item recorded for a market, as copies:
--   { item, name, lowest, quantity, listings, seen, value }
-- value is the market value at time now, when now is given.
-- nameOf(item), if given, names items the scan didn't (the caller looks them up; this module stays
-- pure). Items are sorted by name, ignoring case; items still without a name come last, by item key.
function PriceDB:items(key, nameOf, now)
  local data = marketData(self, key)
  local out = {}
  if not data then return out end
  local sortKey = {}
  for item, e in pairs(data.items) do
    local name = e.name
    if not name and nameOf then
      name = nameOf(item)
      if type(name) ~= "string" or name == "" then name = nil end
    end
    local copy = {
      item = item, name = name, lowest = e.lowest, quantity = e.quantity, listings = e.listings, seen = e.seen,
      value = now and (self:marketValue(key, item, now)) or nil,
    }
    out[#out + 1] = copy
    sortKey[copy] = name and name:lower()
  end
  table.sort(out, function(a, b)
    local ak, bk = sortKey[a], sortKey[b]
    if (ak == nil) ~= (bk == nil) then return ak ~= nil end
    if ak and ak ~= bk then return ak < bk end
    return tostring(a.item) < tostring(b.item)
  end)
  return out
end

ns.PriceDB = PriceDB
return PriceDB
