-- Buy orders (#314): buy a commodity (herbs, mats) up to a max price each, a quantity and a gold budget,
-- cheapest first. Pure: the store is the saved-variables table (BetterAHDB.buyOrders in the client);
-- listings, money and times are passed in. Specs in spec/buy_orders_spec.lua.
--
-- An order is account-wide: { id, name, item = item ID, max = copper each, n = quantity, budget = copper,
-- on = ticked, bought = units, spent = copper, first, last = times of the first and last buy,
-- investment = linked investment id (#317), t = when it was made }.
local _, ns = ...
ns = ns or {}

local BuyOrders = {}
BuyOrders.__index = BuyOrders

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

local function valid(o)
  return type(o) == "table" and type(o.id) == "number" and type(o.name) == "string" and type(o.item) == "number"
    and type(o.max) == "number" and type(o.n) == "number" and type(o.budget) == "number"
end

-- Checks and tidies an order's limits in place. Returns nil, or what is wrong: "item", "max", "quantity" or
-- "budget" (a budget too small to buy one unit at max).
local function settle(o)
  o.name = bare(o.name)
  o.item = tonumber(o.item) and int(o.item) or nil
  if not o.name or not o.item or o.item <= 0 then return "item" end
  o.max = int(o.max)
  if o.max <= 0 then return "max" end
  o.n = int(o.n)
  if o.n < 1 then return "quantity" end
  o.budget = int(o.budget)
  if o.budget < o.max then return "budget" end
  return nil
end

local FIELDS = { "name", "item", "max", "n", "budget" }

-- Orders a hand edit or an older version broke (bad limits, a repeated id) are dropped; ids stay above every
-- id kept.
function BuyOrders.new(store)
  store = type(store) == "table" and store or {}
  if type(store.list) ~= "table" then store.list = {} end
  local kept, top, seen = {}, 0, {}
  for _, o in ipairs(store.list) do
    if valid(o) and not seen[o.id] and not settle(o) then
      seen[o.id] = true
      o.bought, o.spent, o.on = math.max(0, int(o.bought)), math.max(0, int(o.spent)), o.on ~= false
      kept[#kept + 1] = o
      top = math.max(top, o.id)
    end
  end
  store.list = kept
  store.nextId = math.max(int(store.nextId), top + 1)
  return setmetatable({ store = store }, BuyOrders)
end

-- Adds an order from f = { name, item, max, n, budget, t }. Returns it, or nil and what is wrong.
function BuyOrders:add(f)
  if type(f) ~= "table" then return nil, "item" end
  local o = {}
  for _, k in ipairs(FIELDS) do o[k] = f[k] end
  local err = settle(o)
  if err then return nil, err end
  o.id = int(self.store.nextId)
  self.store.nextId = o.id + 1
  o.on, o.bought, o.spent, o.t = true, 0, 0, int(f.t)
  self.store.list[#self.store.list + 1] = o
  return o
end

function BuyOrders:get(id)
  for _, o in ipairs(self.store.list) do
    if o.id == id then return o end
  end
  return nil
end

function BuyOrders:list()
  return self.store.list
end

-- Changes the limits in f, keeping progress. Returns the order, or nil and what is wrong; a refused change
-- leaves it as it was. The item can't change once something was bought: its progress belongs to that item.
function BuyOrders:update(id, f)
  local o = self:get(id)
  if not o then return nil, "missing" end
  if type(f) ~= "table" then return nil, "item" end
  if f.item ~= nil and tonumber(f.item) ~= o.item and o.bought > 0 then return nil, "item" end
  local copy = {}
  for _, k in ipairs(FIELDS) do
    if f[k] ~= nil then copy[k] = f[k] else copy[k] = o[k] end
  end
  local err = settle(copy)
  if err then return nil, err end
  for _, k in ipairs(FIELDS) do o[k] = copy[k] end
  return o
end

function BuyOrders:remove(id)
  for i, o in ipairs(self.store.list) do
    if o.id == id then
      table.remove(self.store.list, i)
      return true
    end
  end
  return false
end

function BuyOrders:tick(id, on)
  local o = self:get(id)
  if o then o.on = on and true or false end
  return o
end

-- Starts a filled order over with the same limits.
function BuyOrders:renew(id)
  local o = self:get(id)
  if not o then return nil end
  o.bought, o.spent, o.first, o.last, o.on = 0, 0, nil, nil, true
  return o
end

-- Links the order to an investment id, or unlinks it with nil.
function BuyOrders:link(id, investment)
  local o = self:get(id)
  if o then o.investment = tonumber(investment) end
  return o
end

-- Units and copper left before the quantity and budget are reached.
function BuyOrders.left(o)
  return math.max(0, o.n - o.bought), math.max(0, o.budget - o.spent)
end

-- Whether the order has reached its quantity, or has less than one unit at max left of its budget.
function BuyOrders.filled(o)
  local units, copper = BuyOrders.left(o)
  return units <= 0 or copper < o.max
end

-- Records a buy of n units for copper in all at time t. Returns the order and whether it is filled now, or
-- nil and what is wrong ("missing", "quantity").
function BuyOrders:bought(id, n, copper, t)
  local o = self:get(id)
  if not o then return nil, "missing" end
  n = int(n)
  if n < 1 then return nil, "quantity" end
  o.bought, o.spent = o.bought + n, o.spent + math.max(0, int(copper))
  t = int(t)
  o.first, o.last = o.first or t, t
  return o, BuyOrders.filled(o)
end

-- Copper paid each, on average, or nil before the first buy.
function BuyOrders.average(o)
  if (o.bought or 0) < 1 then return nil end
  return math.floor(o.spent / o.bought + 0.5)
end

-- "Filled", "Off", "N ready" (ready = units buyable now) or "Waiting".
function BuyOrders.status(o, ready)
  if BuyOrders.filled(o) then return "Filled" end
  if not o.on then return "Off" end
  if ready and ready > 0 then return ready .. " ready" end
  return "Waiting"
end

-- Which limit stops the order first, and how many units it buys at max: "budget", count or
-- "quantity", count.
function BuyOrders.limitHint(o)
  local byBudget = math.floor(o.budget / o.max)
  if byBudget < o.n then return "budget", byBudget end
  return "quantity", o.n
end

-- The next order to check after the one with id afterId: the ticked, unfilled orders in list order, starting
-- over after the last. nil when none is left to buy.
function BuyOrders.nextToCheck(list, afterId)
  local live, at = {}, nil
  for _, o in ipairs(list) do
    if o.on and not BuyOrders.filled(o) then live[#live + 1] = o end
    if o.id == afterId then at = #live end
  end
  if #live == 0 then return nil end
  return live[(at or 0) % #live + 1]
end

-- What to buy now: listings are a commodity's rows ({ unit, count, ownCount }), in any order. Takes the
-- units at or under max, cheapest first, and stops at the quantity left, the budget left and the money above
-- keep. Returns { n, low, high, total } or nil when there is nothing to buy.
function BuyOrders.plan(o, listings, money, keep)
  if not o.on or BuyOrders.filled(o) or type(listings) ~= "table" then return nil end
  local rows = {}
  for _, r in ipairs(listings) do
    local unit = type(r) == "table" and tonumber(r.unit)
    if unit and unit == unit and unit > 0 and unit < math.huge and tonumber(r.count) then
      rows[#rows + 1] = { unit = int(unit), count = int(r.count), ownCount = int(r.ownCount) }
    end
  end
  table.sort(rows, function(a, b) return a.unit < b.unit end)
  local units, copper = BuyOrders.left(o)
  copper = math.min(copper, int(money) - int(keep))
  local n, total, low, high = 0, 0, nil, nil
  for _, r in ipairs(rows) do
    if r.unit > o.max or units <= 0 then break end
    local take = math.min(r.count - (tonumber(r.ownCount) or 0), units, math.floor((copper - total) / r.unit))
    if take > 0 then
      n, total, units = n + take, total + take * r.unit, units - take
      low, high = low or r.unit, r.unit
    end
    if (copper - total) < r.unit then break end
  end
  if n < 1 then return nil end
  return { n = n, low = low, high = high, total = total }
end

-- Whether a price quote for a plan's units can be confirmed. The quote is only a total, and a total no
-- dearer than the plan's can still hide a unit over max (the planned rows sold, a cheap row and dearer ones
-- in their place), so only a quote of exactly the plan's total is confirmed: then the listings are very
-- likely the ones the plan saw. Anything else is cancelled and the item checked again. The runner also checks
-- the quote's unit price where the client gives one (#316).
function BuyOrders.quoteOk(plan, quotedTotal)
  quotedTotal = tonumber(quotedTotal)
  return plan ~= nil and quotedTotal ~= nil and quotedTotal == plan.total
end

ns.BuyOrders = BuyOrders
return ns
