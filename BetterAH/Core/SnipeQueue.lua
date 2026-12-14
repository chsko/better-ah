-- The one snipe session's rules (#460, #461): which rule the next auction house check goes to (Schedule), how
-- often each rule gets checked, what a find makes and which find is bought first, and whether a buy keeps the session's
-- limits. Pure: data in, data out. A rule is a disenchant target, an item snipe or a buy order; the views
-- turn theirs into the plain tables these functions take.
local _, ns = ...
ns = ns or {}

local SnipeQueue = {}

-- Seconds: every ticked rule is checked at least this often, whatever its weight (Christian, 2026-12-14).
SnipeQueue.FLOOR = 60

local function num(v)
  v = tonumber(v)
  if not v or v ~= v or v == math.huge or v == -math.huge then return nil end
  return v
end

local function weightOf(r)
  local w = num(r.weight)
  return (w and w > 0) and w or 0
end

-- A schedule: which rule the next check goes to. It keeps each rule's last check and its place in the queue
-- (pass) by key, so the caller can build fresh rule tables { key, weight } on every call. Keys must be unique
-- across kinds ("de:3", "item:7", "order:2"). Times are one session's clock (GetTime): make a new schedule
-- for each session.
local Schedule = {}
Schedule.__index = Schedule
SnipeQueue.Schedule = Schedule

function Schedule.new()
  -- v: the queue's front, the lowest pass in the queue at the last check. A rule back in the queue after a
  -- while counts from it.
  return setmetatable({ state = {}, v = 0 }, Schedule)
end

-- The last check of key, or nil.
function Schedule:last(key)
  local st = self.state[key]
  return st and st.last or nil
end

-- The next rule to check, from rules { key, weight } (weight: expected gold per check). A rule never checked
-- goes first, in list order; then a rule whose last check is FLOOR seconds or more ago, oldest first;
-- otherwise the lowest pass (ties: the rule checked longest ago). nil for no rules.
function Schedule:next(rules, now)
  if type(rules) ~= "table" or #rules == 0 then return nil end
  now = num(now) or 0
  for _, r in ipairs(rules) do
    if not self.state[r.key] then return r end
  end
  local due, dueLast
  for _, r in ipairs(rules) do
    local last = self.state[r.key].last
    if now - last >= SnipeQueue.FLOOR and (not due or last < dueLast) then due, dueLast = r, last end
  end
  if due then return due end
  local best, bestPass, bestLast
  for _, r in ipairs(rules) do
    local st = self.state[r.key]
    -- A rule that fell behind the queue (unticked a while, then ticked again) counts from the queue's front,
    -- so it can't take every check to catch up.
    local pass = math.max(st.pass, self.v)
    if not best or pass < bestPass or (pass == bestPass and st.last < bestLast) then
      best, bestPass, bestLast = r, pass, st.last
    end
  end
  return best
end

-- Records that the rule with key was checked at now: its last check, and its pass moved on by the interval
-- every() gives it among rules, so a rule with twice the share comes round twice as often (stride
-- scheduling). A rule new to the queue or behind it starts from the queue's front. checkSeconds: how long a
-- check takes now (measured; default 1).
function Schedule:checked(key, rules, now, checkSeconds)
  rules = rules or {}
  local st = self.state[key] or {}
  self.state[key] = st
  -- The queue's front moves to the lowest pass in it (a check the floor called early doesn't move it on).
  local front
  for _, r in ipairs(rules) do
    local other = self.state[r.key]
    local p = other and other.pass or self.v
    if not front or p < front then front = p end
  end
  self.v = math.max(self.v, front or self.v)
  local pass = math.max(st.pass or self.v, self.v)
  local every = SnipeQueue.every(rules, checkSeconds or 1)
  st.pass = pass + (every[key] or SnipeQueue.FLOOR)
  st.last = num(now) or 0
end

-- Estimated seconds between checks of each rule, by key, when one check takes checkSeconds (pass the measured
-- recent check time): a rule held to the floor (no weight, or a share too small to beat it) gets one check a
-- FLOOR, and the checks left over are shared by weight. Never faster than one check a round (checkSeconds).
-- Floor-held rules wait FLOOR, or longer when there are more of them than checks in a FLOOR (then each waits
-- for all of them to take a turn). With that many rules every rule is held to the floor and the checks go
-- round in turn: the floor wins over the weights when both can't be met.
function SnipeQueue.every(rules, checkSeconds)
  local out = {}
  if type(rules) ~= "table" or #rules == 0 then return out end
  local step = math.max(num(checkSeconds) or 1, 0.1)
  local perFloor = SnipeQueue.FLOOR / step -- checks in one FLOOR
  local floored = {}
  for _, r in ipairs(rules) do
    if weightOf(r) == 0 then floored[r] = true end
  end
  -- Move rules whose share works out slower than the floor onto the floor until none does.
  local changed = true
  while changed do
    changed = false
    local left, total = perFloor, 0
    for _, r in ipairs(rules) do
      if floored[r] then left = left - 1 else total = total + weightOf(r) end
    end
    for _, r in ipairs(rules) do
      if not floored[r] then
        local checks = left > 0 and total > 0 and left * weightOf(r) / total or 0
        if checks <= 1 then
          floored[r], changed = true, true
        else
          out[r.key] = math.max(step, SnipeQueue.FLOOR / checks)
        end
      end
    end
  end
  local nFloored = 0
  for _, r in ipairs(rules) do
    if floored[r] then nFloored = nFloored + 1 end
  end
  for _, r in ipairs(rules) do
    if floored[r] then out[r.key] = math.max(SnipeQueue.FLOOR, nFloored * step) end
  end
  return out
end

-- Expected gold (copper) per check of a rule, the weight its share of checks follows:
--   { kind = "de", profit }: a disenchant target's target profit, at least 1c.
--   { kind = "item", mode, max, value }: market value minus max; a quarter of market value for Any price.
--   max is the snipe's max as it is now (ItemSnipes.maxFor: a % snipe's share of market value).
--   { kind = "order", max, value, units, budget }: market value minus max on the units still wanted, no more
--   than the budget left buys at max.
-- 0 for anything else, or without a market value.
function SnipeQueue.weight(r)
  if type(r) ~= "table" then return 0 end
  if r.kind == "de" then
    return math.max(1, num(r.profit) or 0)
  end
  -- Vendor flipping (#493): the best profit the sweep's last pass of the group found, at least 1.
  if r.kind == "vendor" then return math.max(1, num(r.profit) or 0) end
  local value = num(r.value)
  if not value or value <= 0 then return 0 end
  if r.kind == "item" then
    if r.mode == "any" then return math.floor(value / 4) end
    local max = num(r.max)
    return max and math.max(0, value - max) or 0
  end
  if r.kind == "order" then
    local max = num(r.max)
    if not max or max <= 0 then return 0 end
    local units = math.max(0, num(r.units) or 0)
    local budget = num(r.budget)
    if budget then units = math.min(units, math.floor(math.max(0, budget) / max)) end
    return math.max(0, value - max) * units
  end
  return 0
end

-- The gold (copper) a find makes, by kind: a disenchant find its worth minus its price; an item find market
-- value minus price; an order find the saving under market value on every unit (count). 0 without a value.
-- Kept behind this one function so one shared profit rule can replace these later (#460).
function SnipeQueue.profitOf(f)
  if type(f) ~= "table" then return 0 end
  local price = num(f.price) or 0
  if f.kind == "de" then
    local worth = num(f.worth)
    return worth and (worth - price) or 0
  end
  if f.kind == "vendor" then
    -- What a merchant pays for them (vendor each, count units) minus their price; no auction house cut.
    local vendor = num(f.vendor)
    return vendor and (vendor * math.max(1, num(f.count) or 1) - price) or 0
  end
  local value = num(f.value)
  if not value then return 0 end
  if f.kind == "order" then return (value - price) * math.max(1, num(f.count) or 1) end
  return value - price
end

-- Sorts finds best first: Any price finds (any = true) on top, then the most gold profit, then the lower
-- price, then the older find (at). Returns finds.
function SnipeQueue.rank(finds)
  table.sort(finds, function(a, b)
    if (a.any and true or false) ~= (b.any and true or false) then return a.any and true or false end
    local pa, pb = num(a.profit) or 0, num(b.profit) or 0
    if pa ~= pb then return pa > pb end
    local ca, cb = num(a.price) or 0, num(b.price) or 0
    if ca ~= cb then return ca < cb end
    return (num(a.at) or 0) < (num(b.at) or 0)
  end)
  return finds
end

-- Whether a buy at price keeps the session's limits: at least keep copper left on the character (money nil:
-- not known, so not checked) and, with a cap (0: none), no more than cap spent this session counting it.
-- Returns true, or false and why. A missing price is refused.
function SnipeQueue.canBuy(price, money, keep, cap, spent, maxBuy)
  price = num(price)
  if not price or price < 0 then return false, "no price" end
  maxBuy = num(maxBuy) or 0
  if maxBuy > 0 and price > maxBuy then return false, "over your max per buy" end
  keep, cap, spent = num(keep) or 0, num(cap) or 0, num(spent) or 0
  if cap > 0 and spent + price > cap then return false, "over your spend cap for this session" end
  money = num(money)
  if money and money < price then return false, "not enough gold" end
  if money and money - price < keep then return false, "it would leave you under the gold you keep" end
  return true
end

ns.SnipeQueue = SnipeQueue
return ns
