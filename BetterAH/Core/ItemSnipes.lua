-- Item snipes (#441, #442): items you searched for in Browse, watched on the auction house and offered to
-- buy when a listing is at or under your max. Pure: the store is the saved-variables table
-- (BetterAHDB.itemSnipes in the client); listings, market values and times are passed in. Specs in
-- spec/item_snipes_spec.lua.
--
-- A snipe is account-wide: { id, name, key = item key { itemID, itemLevel, itemSuffix }, quality, mode, max, pct,
-- n = buy at most (nil: no limit), on = ticked, bought = count, spent = copper, last = time of the last buy,
-- t = when it was made }. mode is "fixed" (max = copper each), "percent" (pct = whole percent of market
-- value) or "any" (any price, for scarce items).
local _, ns = ...
ns = ns or {}

local ItemSnipes = {}
ItemSnipes.__index = ItemSnipes

ItemSnipes.MODES = { fixed = true, percent = true, any = true }
ItemSnipes.DEFAULT_PCT = 80 -- the form's starting max: 80% of market value

-- A whole number; NaN and infinity count as 0, so they never reach the saved variables.
local function int(v)
  v = tonumber(v) or 0
  if v ~= v or v == math.huge or v == -math.huge then return 0 end
  return math.floor(v + 0.5)
end

-- The name without an item link around it.
local function bare(v)
  if type(v) ~= "string" then return nil end
  v = v:match("%[(.-)%]") or v
  v = v:gsub("^%s+", ""):gsub("%s+$", "")
  return v ~= "" and v or nil
end

-- A copy of an item key with only the fields that tell items apart, or nil.
local function keyOf(k)
  if type(k) ~= "table" then return nil end
  local id = int(k.itemID)
  if id <= 0 then return nil end
  return { itemID = id, itemLevel = int(k.itemLevel), itemSuffix = int(k.itemSuffix) }
end

-- Whether two item keys are the same item: item, item level and suffix (as Browse tells rows apart).
function ItemSnipes.sameKey(a, b)
  return type(a) == "table" and type(b) == "table" and a.itemID == b.itemID
    and (a.itemLevel or 0) == (b.itemLevel or 0) and (a.itemSuffix or 0) == (b.itemSuffix or 0)
end

local FIELDS = { "name", "key", "quality", "mode", "max", "pct", "n" }

-- Checks and tidies a snipe's fields in place. Returns nil, or what is wrong: "item", "mode", "max",
-- "percent" or "quantity". An empty buy at most (nil, false, "" or 0 written as "") means no limit.
local function settle(s)
  s.name = bare(s.name)
  s.key = keyOf(s.key)
  if not s.name or not s.key then return "item" end
  s.quality = tonumber(s.quality) and math.max(0, math.min(9, int(s.quality))) or nil
  if not ItemSnipes.MODES[s.mode] then return "mode" end
  if s.mode == "fixed" then
    s.max, s.pct = int(s.max), nil
    if s.max <= 0 then return "max" end
  elseif s.mode == "percent" then
    s.max, s.pct = nil, int(s.pct)
    if s.pct <= 0 then return "percent" end
  else
    s.max, s.pct = nil, nil
  end
  if s.n == nil or s.n == false or s.n == "" then
    s.n = nil
  else
    s.n = int(s.n)
    if s.n < 1 then return "quantity" end
  end
  return nil
end

-- A market value to work with: a positive, finite number, else nil.
local function value(v)
  v = tonumber(v)
  if not v or v ~= v or v <= 0 or v == math.huge then return nil end
  return v
end

local function valid(s)
  return type(s) == "table" and type(s.id) == "number" and s.id == s.id and s.id >= 1 and s.id < 2 ^ 31
    and s.id == math.floor(s.id)
end

-- Snipes a hand edit or an older version broke are dropped; ids stay above every id kept.
function ItemSnipes.new(store)
  store = type(store) == "table" and store or {}
  if type(store.list) ~= "table" then store.list = {} end
  local kept, top, seen = {}, 0, {}
  for _, s in ipairs(store.list) do
    if valid(s) and not seen[s.id] and not settle(s) then
      seen[s.id] = true
      s.bought, s.spent, s.on = math.max(0, int(s.bought)), math.max(0, int(s.spent)), s.on ~= false
      s.t, s.last = int(s.t), s.last ~= nil and int(s.last) or nil
      kept[#kept + 1] = s
      top = math.max(top, s.id)
    end
  end
  store.list = kept
  store.nextId = math.max(int(store.nextId), top + 1)
  return setmetatable({ store = store }, ItemSnipes)
end

-- Adds a snipe from f = { name, key, mode, max, pct, n, t }. Returns it, or nil and what is wrong.
function ItemSnipes:add(f)
  if type(f) ~= "table" then return nil, "item" end
  local s = {}
  for _, k in ipairs(FIELDS) do s[k] = f[k] end
  local err = settle(s)
  if err then return nil, err end
  s.id = int(self.store.nextId)
  self.store.nextId = s.id + 1
  s.on, s.bought, s.spent, s.t = true, 0, 0, int(f.t)
  self.store.list[#self.store.list + 1] = s
  return s
end

function ItemSnipes:get(id)
  for _, s in ipairs(self.store.list) do
    if s.id == id then return s end
  end
  return nil
end

function ItemSnipes:list()
  return self.store.list
end

-- Whether two keys are the same item and suffix, where item level 0 stands for any level (#448). The
-- suffix sign in links is unverified, so suffixes compare by size.
function ItemSnipes.looseKey(a, b)
  if not (type(a) == "table" and type(b) == "table" and a.itemID == b.itemID) then return false end
  if math.abs(a.itemSuffix or 0) ~= math.abs(b.itemSuffix or 0) then return false end
  return (a.itemLevel or 0) == 0 or (b.itemLevel or 0) == 0 or a.itemLevel == b.itemLevel
end

-- The snipe of an item key, or nil. A snipe made for an item nobody had listed has item level 0 (#448): it
-- stands for that item and suffix at any level, so it is found for the listed key too; and a level-0 key
-- (an item nobody lists now) finds a snipe made at the item's level. An exact match wins.
function ItemSnipes:forKey(key)
  if type(key) ~= "table" then return nil end
  local loose
  for _, s in ipairs(self.store.list) do
    if ItemSnipes.sameKey(s.key, key) then return s end
    if not loose and ItemSnipes.looseKey(s.key, key) then loose = s end
  end
  return loose
end

-- The item ID, suffix ID and name in an item link ("|Hitem:id:...|h[Name]|h"), or nil.
function ItemSnipes.fromLink(link)
  local id, suffix = ItemSnipes.linkSuffix(link)
  if not id or id <= 0 then return nil end
  return id, suffix, link:match("|h%[(.-)%]|h")
end

-- Changes the fields in f (n = false clears the count), keeping progress. Returns the snipe, or nil and
-- what is wrong; a refused change leaves it as it was. The item stays: its progress belongs to it.
function ItemSnipes:update(id, f)
  local s = self:get(id)
  if not s then return nil, "missing" end
  if type(f) ~= "table" then return nil, "item" end
  local copy = {}
  for _, k in ipairs(FIELDS) do
    if f[k] ~= nil then copy[k] = f[k] else copy[k] = s[k] end
  end
  copy.name, copy.key, copy.quality = s.name, s.key, s.quality
  local err = settle(copy)
  if err then return nil, err end
  for _, k in ipairs(FIELDS) do s[k] = copy[k] end
  return s
end

function ItemSnipes:remove(id)
  for i, s in ipairs(self.store.list) do
    if s.id == id then
      table.remove(self.store.list, i)
      return true
    end
  end
  return false
end

function ItemSnipes:tick(id, on)
  local s = self:get(id)
  if s then s.on = on and true or false end
  return s
end

-- Starts a done snipe over with the same max and count.
function ItemSnipes:renew(id)
  local s = self:get(id)
  if not s then return nil end
  s.bought, s.spent, s.last, s.on = 0, 0, nil, true
  return s
end

-- Whether the snipe has bought as many as it may. A snipe without a count is never done.
function ItemSnipes.done(s)
  return s.n ~= nil and (s.bought or 0) >= s.n
end

-- Records one bought for copper at time t. Returns the snipe and whether it is done now, or nil, "missing".
function ItemSnipes:bought(id, copper, t)
  local s = self:get(id)
  if not s then return nil, "missing" end
  s.bought, s.spent, s.last = s.bought + 1, s.spent + math.max(0, int(copper)), int(t)
  return s, ItemSnipes.done(s)
end

-- The most to pay for one: copper, math.huge for any price, or nil for a share of a market value that
-- isn't there (no market value means no max, never "buy anything").
function ItemSnipes.maxFor(s, marketValue)
  if s.mode == "fixed" then return s.max end
  if s.mode == "any" then return math.huge end
  local mv = value(marketValue)
  if not mv then return nil end
  return math.floor(mv * s.pct / 100)
end

-- The form's starting fixed max: DEFAULT_PCT of market value, rounded to whole silver from 1 gold up.
function ItemSnipes.defaultMax(marketValue)
  local mv = value(marketValue)
  if not mv then return nil end
  local c = math.floor(mv * ItemSnipes.DEFAULT_PCT / 100)
  if c >= 10000 then c = math.floor(c / 100 + 0.5) * 100 end
  return c
end

-- The item ID and suffix ID in an item link ("item:id:enchant:gem1:gem2:gem3:gem4:suffix:..."), or nil.
function ItemSnipes.linkSuffix(link)
  if type(link) ~= "string" then return nil end
  local body = link:match("item:([%-%d:]+)")
  if not body then return nil end
  local parts, i = {}, 0
  for field in (body .. ":"):gmatch("([^:]*):") do
    i = i + 1
    parts[i] = field
  end
  return tonumber(parts[1]), tonumber(parts[7]) or 0
end

-- Whether a listing is of the snipe's exact item: its own item key when it has one, else the item and suffix
-- in its link. A listing with neither is taken as the searched key's (the search was for that key).
local function ofItem(s, l)
  if type(l.key) == "table" then return ItemSnipes.looseKey(s.key, l.key) end
  local id, suffix = ItemSnipes.linkSuffix(l.link)
  if id then return id == s.key.itemID and math.abs(suffix) == math.abs(s.key.itemSuffix or 0) end
  return true
end

-- The listings of the snipe's item (as PostingAPI.readListings gives them: { unit, count, ownCount,
-- auctionID, link, key }) it would buy: other sellers' listings of exactly its item key at or under max.
-- Each find is { snipe = id, auctionID, price, count, under = copper below max (nil for any price),
-- ofMarket = whole % of market value or nil }; count is capped at what is left of buy at most. None once
-- the snipe is done. The runner buys one at a time and books each, so bought never passes the count.
function ItemSnipes.finds(s, listings, marketValue)
  local out = {}
  local max = ItemSnipes.maxFor(s, marketValue)
  if not max or ItemSnipes.done(s) then return out end
  local mv = value(marketValue)
  local left = s.n and (s.n - (s.bought or 0)) or math.huge
  for _, l in ipairs(listings or {}) do
    local price = tonumber(l.unit)
    if price and price == price and price > 0 and price <= max and (l.ownCount or 0) == 0 and l.auctionID
      and ofItem(s, l) then
      out[#out + 1] = { snipe = s.id, auctionID = l.auctionID, price = price,
        count = math.min(math.max(1, int(l.count or 1)), left),
        under = max ~= math.huge and (max - price) or nil,
        ofMarket = mv and math.floor(price / mv * 100 + 0.5) or nil }
    end
  end
  ItemSnipes.sort(out)
  return out
end

-- Best first: furthest under max, then the lowest share of market value, then the cheapest. Finds without
-- an under (any price) come after those with one; without a share of market after those with one.
function ItemSnipes.sort(finds)
  table.sort(finds, function(a, b)
    if (a.under ~= nil) ~= (b.under ~= nil) then return a.under ~= nil end
    if a.under and a.under ~= b.under then return a.under > b.under end
    if (a.ofMarket ~= nil) ~= (b.ofMarket ~= nil) then return a.ofMarket ~= nil end
    if a.ofMarket and a.ofMarket ~= b.ofMarket then return a.ofMarket < b.ofMarket end
    if a.price ~= b.price then return a.price < b.price end
    if (a.snipe or 0) ~= (b.snipe or 0) then return (a.snipe or 0) < (b.snipe or 0) end
    return (tonumber(a.auctionID) or 0) < (tonumber(b.auctionID) or 0)
  end)
  return finds
end

-- "Done", "Off", "No market value" (a share of a missing market value), "N ready" or "Waiting".
function ItemSnipes.status(s, ready, marketValue)
  if ItemSnipes.done(s) then return "Done" end
  if not s.on then return "Off" end
  if s.mode == "percent" and not ItemSnipes.maxFor(s, marketValue) then return "No market value" end
  if ready and ready > 0 then return ready .. " ready" end
  return "Waiting"
end

-- The next snipe to check after the one with id afterId: the ticked snipes that aren't done, in list order,
-- starting over after the last. nil when none is left.
function ItemSnipes.nextToCheck(list, afterId)
  local live, at = {}, nil
  for _, s in ipairs(list) do
    if s.on and not ItemSnipes.done(s) then live[#live + 1] = s end
    if s.id == afterId then at = #live end
  end
  if #live == 0 then return nil end
  return live[(at or 0) % #live + 1]
end

ns.ItemSnipes = ItemSnipes
return ItemSnipes
