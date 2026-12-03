-- Investments (#307): stock bought to sell later at a target price, by a sell-by date. Pure: the store is
-- the saved-variables table (BetterAHDB.investments in the client); prices and times are passed in.
-- An investment is account-wide: { id, name, item, t = when it started, n = units bought, cost = copper
-- each, low = start selling at, high = sell the rest at, sellBy = time or nil, note, used = units marked
-- used or moved, buys = { { t, n, c = paid in all }, ... } the buys it was made from or that a buy order
-- added (#310) }. n may be 0 for an investment a buy order will fill: it is "buying" until then.
local _, ns = ...
ns = ns or {}

local Investments = {}
Investments.__index = Investments

Investments.DAY = 86400
Investments.SOON_DAYS = 3 -- "Sell by soon" from this many days before the sell-by date
Investments.BUY_MATCH = 120 -- seconds: a Ledger buy this close to a kept buy of the same count is that buy

-- A whole number; NaN and infinity count as 0, so they never reach the saved variables.
local function int(v)
  v = tonumber(v) or 0
  if v ~= v or v == math.huge or v == -math.huge then return 0 end
  return math.floor(v + 0.5)
end

-- The name without an item link around it, as the Ledger keeps it.
local function bare(v)
  if type(v) ~= "string" then return nil end
  v = v:match("%[(.-)%]") or v
  v = v:gsub("^%s+", ""):gsub("%s+$", "")
  return v ~= "" and v or nil
end

local function net(copper)
  return ns.MyAuctions.net(copper)
end

function Investments.new(store)
  store = type(store) == "table" and store or {}
  if type(store.list) ~= "table" then store.list = {} end
  -- Entries a hand edit or an older version broke are dropped; ids stay above every id kept.
  local kept, top = {}, 0
  for _, inv in ipairs(store.list) do
    if type(inv) == "table" and type(inv.id) == "number" and type(inv.name) == "string" and type(inv.n) == "number"
      and type(inv.cost) == "number" and type(inv.low) == "number" and type(inv.high) == "number" then
      kept[#kept + 1] = inv
      top = math.max(top, inv.id)
    end
  end
  store.list = kept
  store.nextId = math.max(tonumber(store.nextId) or 0, top + 1)
  return setmetatable({ store = store }, Investments)
end

-- Checks and tidies the fields of an investment in place. Returns nil, or what is wrong: "item",
-- "quantity", "cost" or "target".
local function settle(inv)
  inv.name = bare(inv.name)
  if not inv.name then return "item" end
  inv.item = tonumber(inv.item)
  local raw = tonumber(inv.n)
  if not raw or raw ~= raw or raw == math.huge or raw == -math.huge then return "quantity" end
  inv.n = int(raw)
  if inv.n < 0 then return "quantity" end
  inv.cost = int(inv.cost)
  if inv.cost < 0 then return "cost" end
  local low, high = inv.low and int(inv.low), inv.high and int(inv.high)
  low, high = low or high, high or low
  if not low or low <= 0 or high <= 0 then return "target" end
  low, high = int(low), int(high)
  if high < low then low, high = high, low end
  inv.low, inv.high = low, high
  inv.sellBy = tonumber(inv.sellBy) and int(inv.sellBy) or nil
  inv.note = type(inv.note) == "string" and inv.note ~= "" and inv.note or nil
  inv.used = math.max(0, int(inv.used))
  local buys = {}
  for _, b in ipairs(type(inv.buys) == "table" and inv.buys or {}) do
    if type(b) == "table" and int(b.n) > 0 then buys[#buys + 1] = { t = int(b.t), n = int(b.n), c = int(b.c) } end
  end
  inv.buys = buys
  return nil
end

local FIELDS = { "name", "item", "n", "cost", "low", "high", "sellBy", "note", "t", "used", "buys" }

-- Adds an investment from f = { name, item, n, cost, low, high, sellBy, note, t }. Returns it, or nil and
-- what is wrong (see settle).
function Investments:add(f)
  local inv = {}
  for _, k in ipairs(FIELDS) do inv[k] = f[k] end
  inv.t = int(f.t)
  local err = settle(inv)
  if err then return nil, err end
  inv.id = int(self.store.nextId)
  self.store.nextId = inv.id + 1
  self.store.list[#self.store.list + 1] = inv
  return inv
end

function Investments:get(id)
  for _, inv in ipairs(self.store.list) do
    if inv.id == id then return inv end
  end
  return nil
end

-- Changes the fields in f (false clears sellBy or note). Returns the investment, or nil and what is wrong;
-- a refused change leaves it as it was.
function Investments:update(id, f)
  local inv = self:get(id)
  if not inv then return nil, "missing" end
  local copy = {}
  for _, k in ipairs(FIELDS) do copy[k] = inv[k] end
  for _, k in ipairs(FIELDS) do
    if f[k] == false then copy[k] = nil elseif f[k] ~= nil then copy[k] = f[k] end
  end
  local err = settle(copy)
  if err then return nil, err end
  for _, k in ipairs(FIELDS) do inv[k] = copy[k] end
  return inv
end

function Investments:remove(id)
  local list = self.store.list
  for i, inv in ipairs(list) do
    if inv.id == id then
      table.remove(list, i)
      return true
    end
  end
  return false
end

function Investments:all()
  return self.store.list
end

-- Where an investment stands at time now, with price = what one unit sells for now (the latest scan's
-- cheapest), or nil when unknown:
--   { left, cost = cost of the units left, worth = the units left at price after the cut (nil without a
--   price), profit = worth - cost (nil without a price), daysLeft = whole days to the sell-by date (nil
--   without one), status = "done" | "sellby" | "high" | "low" | "waiting" }.
function Investments.position(inv, price, now)
  local left = math.max(0, inv.n - (inv.used or 0))
  local p = { left = left, cost = left * inv.cost }
  price = tonumber(price)
  if price then
    p.worth = net(left * price)
    p.profit = p.worth - p.cost
  end
  if inv.sellBy then p.daysLeft = math.floor((inv.sellBy - now) / Investments.DAY) end
  if inv.n == 0 then
    p.status = "buying"
  elseif left == 0 then
    p.status = "done"
  elseif p.daysLeft and p.daysLeft <= Investments.SOON_DAYS then
    p.status = "sellby"
  elseif price and price >= inv.high then
    p.status = "high"
  elseif price and price >= inv.low then
    p.status = "low"
  else
    p.status = "waiting"
  end
  return p
end

-- Whether an investment still has units to sell, or is waiting for its first buys.
function Investments.isOpen(inv)
  return inv.n == 0 or inv.n - (inv.used or 0) > 0
end

-- The open investments of an item id, oldest first (a buy order picks one to fill).
function Investments:openFor(itemID)
  local out = {}
  for _, inv in ipairs(self.store.list) do
    if inv.item == tonumber(itemID) and Investments.isOpen(inv) then out[#out + 1] = inv end
  end
  table.sort(out, function(a, b)
    if a.t ~= b.t then return a.t < b.t end
    return a.id < b.id
  end)
  return out
end

-- Adds n units that cost copper in all, bought at time t (a buy order's buy): the quantity grows, cost each
-- becomes the average, and the buy is kept so the Ledger's record of it isn't offered again. Returns the
-- investment, or nil and "missing" or "quantity".
function Investments:addBuy(id, n, copper, t)
  local inv = self:get(id)
  if not inv then return nil, "missing" end
  n, copper = int(n), math.max(0, int(copper))
  if n < 1 then return nil, "quantity" end
  local total = inv.n + n
  inv.cost = int((inv.n * inv.cost + copper) / total)
  inv.n = total
  inv.buys = inv.buys or {}
  inv.buys[#inv.buys + 1] = { t = int(t), n = n, c = copper }
  return inv
end

-- The items bought in Ledger entries (newest first, as Ledger:entries gives them), once each, newest buy
-- first: { { name, item, t }, ... }.
function Investments.boughtItems(entries)
  local out, seen = {}, {}
  for _, e in ipairs(entries) do
    if e.k == "buy" and e.name and e.name ~= "?" and not seen[e.name] then
      seen[e.name] = true
      out[#out + 1] = { name = e.name, item = e.item, t = e.t }
    end
  end
  return out
end

-- An item's buys in Ledger entries, on every character, in the entries' order: { { entry, used }, ... } where
-- used = an investment of the item already holds that buy. Each kept buy uses up one Ledger buy: the one of
-- the same count nearest in time, within BUY_MATCH.
function Investments:buysOf(entries, name)
  name = bare(name)
  local mine = {}
  for _, e in ipairs(entries) do
    if e.k == "buy" and e.name == name then mine[#mine + 1] = e end
  end
  local claimed = {}
  for _, inv in ipairs(self.store.list) do
    if inv.name == name then
      for _, b in ipairs(inv.buys or {}) do
        local best, gap
        for _, e in ipairs(mine) do
          local d = math.abs(b.t - e.t)
          if not claimed[e] and e.n == b.n and d <= Investments.BUY_MATCH and (not gap or d < gap) then
            best, gap = e, d
          end
        end
        if best then claimed[best] = true end
      end
    end
  end
  local out = {}
  for _, e in ipairs(mine) do out[#out + 1] = { entry = e, used = claimed[e] == true } end
  return out
end

-- Ticked Ledger buys added up: units, average cost each and the earliest buy's time (0, 0, nil for none).
function Investments.sum(buys)
  local n, c, first = 0, 0, nil
  for _, e in ipairs(buys) do
    n, c = n + e.n, c + e.c
    if not first or e.t < first then first = e.t end
  end
  if n == 0 then return 0, 0, nil end
  return n, int(c / n), first
end

-- Totals over positions: { cost, worth, profit } where worth and profit count only positions with a price,
-- and unpriced = how many had none.
function Investments.totals(positions)
  local t = { cost = 0, worth = 0, profit = 0, unpriced = 0 }
  for _, p in ipairs(positions) do
    t.cost = t.cost + p.cost
    if p.worth then
      t.worth = t.worth + p.worth
      t.profit = t.profit + p.profit
    else
      t.unpriced = t.unpriced + 1
    end
  end
  return t
end

local MONTHS = { "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec" }
local DAYS_IN = { 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function leap(y) return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0 end

local function month(word)
  word = word:lower()
  if #word < 3 then return nil end
  for i, m in ipairs(MONTHS) do
    if word:sub(1, 3) == m then return i end
  end
  return nil
end

-- Reads a typed date: "Dec 21", "21 December", "21.12", "21/12" (day first) or "2026-12-21". today =
-- { year, month, day }; a day and month with no year that is already gone this year is next year's.
-- Returns { year, month, day } or nil.
function Investments.parseDay(text, today)
  if type(text) ~= "string" then return nil end
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  local y, m, d = text:match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$")
  if y then
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
  else
    local a, b = text:match("^(%a+)%.?%s*(%d%d?)%.?$")
    if a then
      m, d = month(a), tonumber(b)
    else
      a, b = text:match("^(%d%d?)%.?%s*(%a+)%.?$")
      if a then
        d, m = tonumber(a), month(b)
      else
        a, b = text:match("^(%d%d?)[%./](%d%d?)%.?$")
        if a then d, m = tonumber(a), tonumber(b) end
      end
    end
    if not (m and d) then return nil end
    y = today.year
    if m < today.month or (m == today.month and d < today.day) then y = y + 1 end
  end
  if not (m and d) or m < 1 or m > 12 or d < 1 then return nil end
  if d > DAYS_IN[m] or (m == 2 and d == 29 and not leap(y)) then return nil end
  return { year = y, month = m, day = d }
end

ns.Investments = Investments
return Investments
