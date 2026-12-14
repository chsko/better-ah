-- Snipe profit (#254): what each disenchant target really earned. Pure: the Snipe view hands in each green
-- it buys, with the target it was sniped for, and Game/DisenchantWatch.lua hands in each disenchant with the
-- mats it gave. Specs in spec/snipe_profit_spec.lua.
--
-- Kept in BetterAHDB.snipeProfit as
--   greens = { green, ... } oldest first, where a green is
--     { t = time bought, item = itemID, s = suffix id or nil, c = copper paid,
--       target = { name, min, max, profit, worth } or nil,
--       de = { t = time, char = character key, mats = { [matID] = count } } or nil }
--
-- target is a copy taken when the green was bought: its name (the target's item types, as the Targets tab
-- shows them), its item level band (min, max), its profit text and what the sniper expected the green to
-- be worth. A copy, so editing or deleting a target later doesn't move old results. A green with no target
-- was not sniped: a disenchant of a green Better AH didn't snipe adds one, at the price the caller knows
-- (the Purchases record of a Browse buy) or nothing.
local _, ns = ...
ns = ns or {}

local SnipeProfit = {}
SnipeProfit.__index = SnipeProfit

SnipeProfit.MAX_GREENS = 5000 -- the oldest go first
SnipeProfit.MAX_DAYS = 400 -- as long as the Ledger keeps the sales they are matched to
SnipeProfit.DAY = 86400

local function int(v) return math.floor((tonumber(v) or 0) + 0.5) end

function SnipeProfit.new(store)
  if type(store) ~= "table" then store = {} end
  if type(store.greens) ~= "table" then store.greens = {} end
  return setmetatable({ store = store }, SnipeProfit)
end

local function push(self, g)
  local list = self.store.greens
  list[#list + 1] = g
  while #list > SnipeProfit.MAX_GREENS do table.remove(list, 1) end
  return g
end

local function suffixOf(link)
  if not ns.Purchases or type(link) ~= "string" then return nil end
  local _, suffix = ns.Purchases.parseLink(link)
  return suffix
end

-- Records a green bought through the sniper: itemID (and its link, for the suffix) for copper, at t.
-- target = { name, min, max, profit, worth }, or nil for a green bought another way.
function SnipeProfit:bought(itemID, link, copper, t, target)
  local item, c = tonumber(itemID), int(copper)
  if not item or c <= 0 then return false end
  local g = { t = int(t), item = item, s = suffixOf(link), c = c }
  if type(target) == "table" then
    g.target = { name = target.name, min = tonumber(target.min), max = tonumber(target.max),
      profit = target.profit, worth = tonumber(target.worth) }
  end
  push(self, g)
  return true
end

-- The oldest green of item not disenchanted yet that ok(green) takes.
local function oldestWaiting(greens, item, ok)
  for _, g in ipairs(greens) do
    if not g.de and g.item == item and ok(g) then return g end
  end
  return nil
end

-- Records a disenchant on char at t of itemID (with its suffix id or nil), which gave mats ({ [matID] =
-- count }). The mats go to the oldest green of that item and suffix not disenchanted yet. When one side's
-- suffix is unknown (nil) they may pair up, but two known suffixes that differ never do: that green is
-- another one, still waiting in the bags. With none, a Not sniped green is added at paid copper (0 when
-- unknown). Returns the green, or nil when there is nothing to record.
function SnipeProfit:disenchanted(itemID, suffix, char, t, mats, paid)
  local item = tonumber(itemID)
  if not item or type(mats) ~= "table" then return nil end
  local got, any = {}, false
  for id, n in pairs(mats) do
    id, n = tonumber(id), int(n)
    if id and n > 0 then got[id], any = n, true end
  end
  if not any then return nil end
  suffix = tonumber(suffix)
  local greens = self.store.greens
  local g = oldestWaiting(greens, item, function(x) return x.s == suffix end)
    or oldestWaiting(greens, item, function(x) return suffix == nil or x.s == nil end)
  if not g then
    g = push(self, { t = int(t), item = item, s = suffix, c = math.max(0, int(paid)) })
  end
  g.de = { t = int(t), char = char, mats = got }
  return g
end

-- Drops greens bought more than MAX_DAYS before now.
function SnipeProfit:prune(now)
  local cutoff = int(now) - SnipeProfit.MAX_DAYS * SnipeProfit.DAY
  local kept = {}
  for _, g in ipairs(self.store.greens) do
    if (g.t or 0) >= cutoff then kept[#kept + 1] = g end
  end
  self.store.greens = kept
end

-- The mat a Ledger sale is of: its item ID, else its name looked up among the disenchant mats (mail
-- invoices only give names).
local function matOf(e)
  if e.item then return tonumber(e.item) end
  if not ns.Disenchant or type(e.name) ~= "string" then return nil end
  local plain = e.name:match("|h%[(.-)%]|h") or e.name
  for _, m in ipairs(ns.Disenchant.MATERIALS) do
    if m.name == plain then return m.id end
  end
  return nil
end

local function newRow(g)
  local t = g.target
  return { name = t and (t.name or "?") or "Not sniped", min = t and t.min, max = t and t.max,
    targetProfit = t and t.profit, other = not t or nil, greens = 0, disenchanted = 0, spent = 0, earned = 0,
    unsold = 0, used = 0, waiting = { n = 0, worth = 0 }, profit = 0, mats = {} }
end

local function rowKey(g)
  local t = g.target
  if not t then return "\255" end -- Not sniped sorts last
  return string.format("%s\0%05d\0%05d", tostring(t.name or "?"), tonumber(t.min) or 0, tonumber(t.max) or 0)
end

-- The pool a mat's units go in and how many pool units one of it is: an essence's lesser form and 3 for a
-- greater (Disenchant.GREATER), else the mat itself and 1.
local LESSER = {}
local function pool(id)
  if next(LESSER) == nil and ns.Disenchant then
    for lesser, greater in pairs(ns.Disenchant.GREATER or {}) do LESSER[greater] = lesser end
  end
  if LESSER[id] then return LESSER[id], 3 end
  return id, 1
end

-- The disenchanted units per pool after sales and use: { queues = { [pool] = { head, unit, ... } },
-- units = { [green] = { [matID] = unit } } }, where a unit is { g, id, got, w, left (pool units), used,
-- earned, t }. See results for how sales and owned match up.
local function walk(self, sales, owned)
  -- Disenchanted units per pool, oldest disenchant first. left counts pool units (lesser essences).
  local queues = {}
  local done = {}
  for _, g in ipairs(self.store.greens) do
    if g.de then done[#done + 1] = g end
  end
  table.sort(done, function(a, b) return (a.de.t or 0) < (b.de.t or 0) end)
  local units = {} -- [green][matID] = { g, id, got, w, left (pool units), earned, t }
  for _, g in ipairs(done) do
    units[g] = {}
    for id, n in pairs(g.de.mats or {}) do
      id = tonumber(id)
      if id then
        local key, w = pool(id)
        local u = { g = g, id = id, got = n, w = w, left = n * w, used = 0, earned = 0, t = g.de.t or 0 }
        units[g][id] = u
        queues[key] = queues[key] or { head = 1 }
        table.insert(queues[key], u)
      end
    end
  end
  local sold = {}
  for _, e in ipairs(sales or {}) do
    if e.k == "sale" and not e.src then sold[#sold + 1] = e end
  end
  table.sort(sold, function(a, b) return (a.t or 0) < (b.t or 0) end)
  for _, e in ipairs(sold) do
    local id, n = matOf(e), math.max(0, int(e.n))
    local key, w = pool(id)
    local q = id and queues[key]
    if q and n > 0 then
      -- Units are used up front to back (sales come oldest first, the queue is oldest disenchant first), so
      -- q.head skips the used ones, and the first unit disenchanted after the sale ends the walk. n and each
      -- are in pool units: a greater essence sold is three lesser.
      local each = ((tonumber(e.c) or 0) - (tonumber(e.cut) or 0)) / (n * w)
      n = n * w
      local i = q.head
      while n > 0 and q[i] and q[i].t <= (e.t or 0) do
        local u = q[i]
        local take = math.min(u.left, n)
        u.left, u.earned, n = u.left - take, u.earned + take * each, n - take
        if u.left == 0 then i = i + 1 end
      end
      q.head = i
    end
  end
  -- More left than the characters own: the oldest units left were used.
  if owned then
    for key, q in pairs(queues) do
      local ids = { key }
      local greater = ns.Disenchant and ns.Disenchant.GREATER and ns.Disenchant.GREATER[key]
      if greater then ids[2] = greater end
      local have
      for _, id in ipairs(ids) do
        local n = tonumber(owned(id))
        if n then have = (have or 0) + math.max(0, int(n)) * select(2, pool(id)) end
      end
      if have then
        local left = 0
        for i = q.head, #q do left = left + q[i].left end
        local extra = left - have
        local i = q.head
        while extra > 0 and q[i] do
          local take = math.min(q[i].left, extra)
          q[i].left, q[i].used, extra = q[i].left - take, q[i].used + take, extra - take
          i = i + 1
        end
      end
    end
  end

  return { queues = queues, units = units }
end

-- What each target earned, for greens bought at or after from. sales: Ledger entries (only k = "sale" ones
-- count: c = sold for, cut = the AH cut, n units, item or name). valueOf(matID): copper one unit brings
-- when sold now (after the cut), or nil when unknown.
--
-- Each mat's sales go to its disenchanted units first in, first out: the units of the oldest disenchant
-- first, and only units disenchanted before the sale. A sale's units beyond those are not ours (farmed or
-- bought mats). This runs over every green kept, so a period's greens get the sales their own mats made.
-- A sale's time is when its gold was taken from the mail (all the Ledger knows), not when it sold, so a
-- mat sold before a disenchant but collected after it can still be credited to it.
-- A lesser essence and its greater are one pool, counted in lesser units (a greater is three), since three
-- lesser combine into a greater and a greater splits into three lesser before they are posted: a greater
-- sale uses up three lesser units each, a lesser sale a third of a greater (#330).
-- owned(matID), when given, is how many of a mat the player's characters own now (bags, bank, auctions),
-- or nil when unknown. Units left beyond what is owned of their pool were used (enchanting, crafting;
-- #338): the oldest go first, and they count at valueOf like a sale to yourself.
-- Units left are valued with valueOf. A green not disenchanted yet counts as spent and as waiting, at the
-- worth the sniper expected; that worth stays out of the profit (profit = earned + unsold + used - spent).
--
-- Returns { rows = { row, ... } by target name and band, Not sniped last, total = row }, where a row is
-- { name, min, max, targetProfit, other, greens, disenchanted, spent, earned, unsold, used,
--   waiting = { n, worth }, profit, mats = { [matID] = { got, sold, used, held, earned, unsold, usedValue } } }.
function SnipeProfit:results(from, sales, valueOf, owned)
  from = tonumber(from) or 0
  local units = walk(self, sales, owned).units

  local values = {}
  local function value(id)
    if values[id] == nil then values[id] = valueOf and tonumber(valueOf(id)) or false end
    return values[id] or 0
  end
  local rows, byKey, keys = {}, {}, {}
  local total = newRow({ target = { name = "Total" } })
  total.targetProfit = nil
  local function add(row, g)
    row.greens = row.greens + 1
    row.spent = row.spent + (g.c or 0)
    if g.de then
      row.disenchanted = row.disenchanted + 1
      for id, u in pairs(units[g] or {}) do
        local m = row.mats[id]
        if not m then
          m = { got = 0, sold = 0, used = 0, held = 0, earned = 0, unsold = 0, usedValue = 0 }
          row.mats[id] = m
        end
        local held, used = u.left / u.w, u.used / u.w
        m.got, m.held, m.used = m.got + u.got, m.held + held, m.used + used
        m.earned, m.unsold = m.earned + u.earned, m.unsold + held * value(id)
        m.usedValue = m.usedValue + used * value(id)
      end
    else
      row.waiting.n = row.waiting.n + 1
      row.waiting.worth = row.waiting.worth + (g.target and tonumber(g.target.worth) or 0)
    end
  end
  for _, g in ipairs(self.store.greens) do
    if (g.t or 0) >= from then
      local key = rowKey(g)
      local row = byKey[key]
      if not row then
        row = newRow(g)
        byKey[key] = row
        keys[#keys + 1] = key
      end
      add(row, g)
      add(total, g)
    end
  end
  table.sort(keys)
  local function finish(row)
    for _, m in pairs(row.mats) do
      -- A greater essence partly split leaves a part held; held and sold show whole units.
      m.held, m.used = int(m.held), int(m.used)
      m.sold = m.got - m.held - m.used
      m.earned, m.unsold, m.usedValue = int(m.earned), int(m.unsold), int(m.usedValue)
      row.earned, row.unsold, row.used = row.earned + m.earned, row.unsold + m.unsold, row.used + m.usedValue
    end
    row.profit = row.earned + row.unsold + row.used - row.spent
    return row
  end
  for _, key in ipairs(keys) do rows[#rows + 1] = finish(byKey[key]) end
  -- The total adds up the rounded rows, so the column sums match what the rows show.
  finish(total)
  total.earned, total.unsold, total.used = 0, 0, 0
  for _, row in ipairs(rows) do
    total.earned, total.unsold, total.used = total.earned + row.earned, total.unsold + row.unsold, total.used + row.used
  end
  total.profit = total.earned + total.unsold + total.used - total.spent
  return { rows = rows, total = total }
end

-- The target profit a green's copy of its target asks, in copper: a percent of the worth the sniper saw,
-- or a fixed amount ("2g 5s"). 0 when it can't be read.
function SnipeProfit.targetProfit(t)
  if type(t) ~= "table" then return 0 end
  local text = tostring(t.profit or "")
  local pct = tonumber(text:match("^%s*([%d%.]+)%s*%%%s*$"))
  if pct then return math.floor((tonumber(t.worth) or 0) * pct / 100 + 0.5) end
  return ns.Money and ns.Money.parse(text) or 0
end

-- The disenchanted units still held, per pool, oldest first (#352): what results matches sales and use
-- against, kept for outlook. sales and owned as for results.
function SnipeProfit:held(sales, owned)
  local queues = walk(self, sales, owned).queues
  local out = {}
  for key, q in pairs(queues) do
    local list = {}
    for i = q.head, #q do
      if q[i].left > 0 then list[#list + 1] = q[i] end
    end
    out[key] = list
  end
  return out
end

local CUT = ns.Outlook.AH_CUT

-- What one pool unit of a held mat cost and the target profit it carries, per pool unit; cached on the
-- unit. A green was bought at a price against its worth (the sniper's average disenchant value, after the
-- cut), so each mat costs its own value after the cut times price over worth, and carries target profit
-- over worth of it the same way (#356). Disenchant luck then evens out: a green that gave only dust
-- doesn't load its whole price onto the dust. Posting at the break-even floor about covers a snipe at its
-- max price (to rounding, and while the worth hasn't moved). Without a worth or a value for each of its
-- mats, the price and target profit are split over the mats it gave by their value, or by count.
local function costOf(u, valueOf)
  if u.paidEach then return u.paidEach, u.targetEach end
  local g = u.g
  local worth, value = tonumber(g.target and g.target.worth), tonumber(valueOf(u.id))
  -- Every mat the green gave needs a value, else one green's mats would be costed two ways at once.
  local valued = true
  for id in pairs(g.de.mats or {}) do
    local v = tonumber(valueOf(tonumber(id)))
    if not v or v <= 0 then valued = false end
  end
  if valued and worth and worth > 0 and value and value > 0 then
    local each = value * (1 - CUT) / u.w
    u.paidEach = each * (g.c or 0) / worth
    u.targetEach = each * SnipeProfit.targetProfit(g.target) / worth
    return u.paidEach, u.targetEach
  end
  local total, count, known = 0, 0, true
  for id, n in pairs(g.de.mats or {}) do
    local v = tonumber(valueOf(tonumber(id)))
    if not v or v <= 0 then known = false else total = total + v * n end
    count = count + n
  end
  local share
  if known and total > 0 then
    share = (value or 0) * u.got / total
  else
    share = count > 0 and u.got / count or 0
  end
  local units = u.got * u.w
  u.paidEach = units > 0 and (g.c or 0) * share / units or 0
  u.targetEach = units > 0 and SnipeProfit.targetProfit(g.target) * share / units or 0
  return u.paidEach, u.targetEach
end

-- A post's status against its target: "target", "short" (under it, or a copper a mat under nothing, which is
-- rounding: the floor, a percent target) or "loss".
function SnipeProfit.status(profit, target, units)
  return profit >= target and "target" or profit >= -math.ceil(units) and "short" or "loss"
end

-- The SnipeProfit.outlook o sold at price each instead (#513), as in the best hours: { profit (after the cut),
-- gap (profit less the target), status }, or nil.
function SnipeProfit.at(o, price)
  price = tonumber(price)
  if not (o and price) then return nil end
  local profit = math.floor(price * o.units * (1 - CUT) + 1e-6) - o.paid
  return { profit = profit, gap = profit - o.target, status = SnipeProfit.status(profit, o.target, o.units) }
end

-- What posting quantity of mat item at price each earns against the snipe targets that bought them (#352).
-- held: from SnipeProfit:held. listed: how many of the mat are on the auction house now; they are the
-- oldest held units, so the post sells the ones after them. valueOf(matID): one unit's market value.
-- Only units from sniped greens count. Returns nil when none of the post's units came from snipes, else
-- { quantity, units (from snipes; a fraction when part of a greater essence was), price, sale (price x units),
--   cut (the auction house's 5% of it), paid, target,
--   profit (after the 5% cut, on those units), targetPrice (each, the least that makes the target),
--   status = "target" | "short" | "loss" }.
function SnipeProfit.outlook(held, item, quantity, price, listed, valueOf)
  item, quantity, price = tonumber(item), int(quantity), tonumber(price)
  if not (held and item and price) or quantity <= 0 then return nil end
  valueOf = valueOf or function() return nil end
  local key, w = pool(item)
  local list = held[key]
  if not list then return nil end
  local skip, need = math.max(0, int(listed)) * w, quantity * w
  local sniped, paid, target = 0, 0, 0
  for _, u in ipairs(list) do
    if need <= 0 then break end
    local left = u.left
    local skipped = math.min(left, skip)
    skip, left = skip - skipped, left - skipped
    local take = math.min(left, need)
    need = need - take
    if take > 0 and u.g.target then
      local p, t = costOf(u, valueOf)
      sniped, paid, target = sniped + take, paid + take * p, target + take * t
    end
  end
  if sniped <= 0 then return nil end
  -- In the posted item's units, so a part of a greater essence stays a fraction. The cut is on the sale.
  local units = sniped / w
  local sale = int(price * units)
  -- Rounded down, so the cut rounds up and the target price below is never a copper too high.
  local net = math.floor(price * units * (1 - CUT) + 1e-6)
  paid, target = int(paid), int(target)
  local profit = net - paid
  -- A copper a mat under nothing is rounding (the floor, a percent target), not a loss.
  local status = SnipeProfit.status(profit, target, units)
  local targetPrice = math.ceil((paid + target) / units / (1 - CUT) - 1e-6)
  return { quantity = quantity, units = units, price = price, sale = sale, cut = sale - net, paid = paid,
    target = target, profit = profit,
    targetPrice = targetPrice, status = status }
end

ns.SnipeProfit = SnipeProfit
return SnipeProfit
