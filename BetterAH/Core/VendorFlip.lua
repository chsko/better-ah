-- Vendor flipping (#492, spec #489): buy auctions priced under what a merchant pays, then sell them to a
-- vendor. Pure: data in, data out, no WoW API. Specs in spec/vendor_flip_spec.lua.
--
-- Vendor prices come from the game's own sell price and the list the companion app syncs (VendorSell.lua,
-- ns.VendorSellData: { version = 1, chunks = { function(t) t[id] = copper ... end } }); the list never goes
-- above the game's price (#522). What merchants really paid is recorded: once one paid less than the price
-- Better AH went by, the item is skipped (the Loom reagents list 2g 50s but trade at ~58s, 2026-12-14).
--
-- Stored in BetterAHDB.vendorFlip:
--   on        whether the session sweeps the auction house (the Vendor tab's tick)
--   minPct    least profit as a % of the buyout (default MIN_PCT)
--   paid      [itemID] = copper each the last merchant paid
--   held      [itemID] = { { n, t }, ... } units bought by vendor sniping and not sold yet, oldest first,
--             t = what the lot's n units cost in all (whole copper)
local _, ns = ...
ns = ns or {}

local VendorFlip = {}
VendorFlip.__index = VendorFlip

VendorFlip.VERSION = 1
VendorFlip.MIN_PCT = 20

local function num(v)
  v = tonumber(v)
  if not v or v ~= v or v == math.huge or v == -math.huge then return nil end
  return v
end

local function positive(v)
  v = num(v)
  if v and v > 0 then return math.floor(v + 0.5) end
  return nil
end

-- The bundled list as one table { [id] = copper }, built once and kept on the data table (its chunks dropped);
-- nil without usable data.
function VendorFlip.list(data)
  if type(data) ~= "table" or data.version ~= VendorFlip.VERSION then return nil end
  if data.prices then return data.prices end
  local prices = {}
  for _, chunk in ipairs(type(data.chunks) == "table" and data.chunks or {}) do
    if type(chunk) == "function" then pcall(chunk, prices) end
  end
  data.prices, data.chunks = prices, nil
  return prices
end

-- store: the saved table (made when missing); data: ns.VendorSellData or nil.
function VendorFlip.new(store, data)
  if type(store) ~= "table" then store = {} end
  if type(store.paid) ~= "table" then store.paid = {} end
  if type(store.held) ~= "table" then store.held = {} end
  -- Off until ticked on the Vendor tab: Start shouldn't sweep the whole AH for someone who never asked to.
  -- v2: a store saved by the first build (on by default) starts off once too.
  if store.on == nil or store.v ~= 2 then store.on, store.v = false, 2 end
  for id, paid in pairs(store.paid) do
    local p = num(paid)
    if type(id) ~= "number" or not p or p < 0 then store.paid[id] = nil else store.paid[id] = p end
  end
  for id, lots in pairs(store.held) do
    local keep = {}
    if type(id) == "number" and type(lots) == "table" then
      for _, lot in ipairs(lots) do
        local n, t = positive(lot and lot.n), num(lot and lot.t)
        if n and t and t >= 0 then keep[#keep + 1] = { n = n, t = math.floor(t + 0.5) } end
      end
    end
    store.held[id] = #keep > 0 and keep or nil
  end
  return setmetatable({ store = store, data = data }, VendorFlip)
end

-- Least profit % for a find, from the store or the default.
function VendorFlip:minPct()
  local p = num(self.store.minPct)
  if p and p >= 0 then return p end
  return VendorFlip.MIN_PCT
end

function VendorFlip:setMinPct(p)
  p = num(p)
  if not p or p < 0 then return false end
  self.store.minPct = p
  return true
end

-- The list's price: copper each, 0 for an item the list says no merchant buys, nil when it isn't listed.
function VendorFlip:listPrice(id)
  local list = VendorFlip.list(self.data)
  local p = list and num(list[id])
  if p and p >= 0 then return math.floor(p + 0.5) end
  return nil
end

-- The game's own sell price (clientEach, nil while the item isn't loaded) is what a merchant pays, so the list
-- never goes above it (#522): Six Demon Bag is listed at 1g 54s 95c and sells for 1g 20s 2c. A game price of 0
-- means no merchant buys it.
function VendorFlip:priceOf(id, clientEach)
  local listed = self:listPrice(id)
  if listed == 0 then return nil end
  local client = num(clientEach)
  if client and client <= 0 then return nil end
  if client then client = math.floor(client + 0.5) end
  if listed and client and client < listed then return client, "client" end
  if listed then return listed, "list" end
  if client then return client, "client" end
  return nil
end

-- A merchant paid paidEach for one: kept as the item's real price.
function VendorFlip:record(id, paidEach)
  paidEach = num(paidEach)
  if type(id) ~= "number" or not paidEach or paidEach < 0 then return end
  self.store.paid[id] = math.floor(paidEach + 0.5)
end

-- What the item's vendor price means now: "skipped" once a merchant paid less than expectedEach, "proven" once
-- one paid it (or more), else "new". expectedEach: the price Better AH goes by (priceOf).
function VendorFlip:status(id, expectedEach)
  local paid = num(self.store.paid[id])
  if not paid then return "new" end
  if expectedEach and paid < expectedEach then return "skipped" end
  return "proven"
end

-- The vendor price to snipe by and its status (see status): the shape finds' priceOf takes.
function VendorFlip:valueOf(id, clientEach)
  local each = self:priceOf(id, clientEach)
  if not each then return nil end
  return each, self:status(id, each)
end

-- What selling one to a merchant brings: what one paid last when known, else priceOf.
function VendorFlip:sellEach(id, clientEach)
  local paid = num(self.store.paid[id])
  if paid then return math.floor(paid + 0.5) end
  return self:priceOf(id, clientEach)
end

-- Profit and profit % of buying n at total copper and selling them to a vendor at each.
function VendorFlip.profit(total, n, each)
  total, n, each = num(total), num(n), num(each)
  if not (total and n and each) or total <= 0 or n <= 0 then return nil end
  local profit = each * n - total
  return profit, profit / total * 100
end

-- Finds from browse results: rows { itemKey = { itemID, ... }, minPrice, totalQuantity }, minPrice the
-- cheapest listing's buyout (per unit for a commodity). priceOf(itemID) gives the vendor price each and its
-- status ("skipped" leaves the item out; VendorFlip:valueOf has this shape). Keeps rows whose profit % reaches
-- minPct; a row whose cheapest listing is the player's own (containsOwnerItem) is left out, and of several rows
-- of one item (random suffixes) only the best is kept. Returns
-- { { itemKey, id, price, vendor, profit, pct, quantity, status } }, most profit % first.
function VendorFlip.finds(rows, priceOf, minPct)
  local best = {}
  minPct = num(minPct) or VendorFlip.MIN_PCT
  for _, row in ipairs(type(rows) == "table" and rows or {}) do
    local key = type(row) == "table" and row.itemKey
    local id = key and num(key.itemID)
    local price = positive(row and row.minPrice)
    if id and price and not row.containsOwnerItem then
      local vendor, status = priceOf(id)
      vendor = positive(vendor)
      if vendor and status ~= "skipped" then
        local profit, pct = VendorFlip.profit(price, 1, vendor)
        -- Whole numbers for the cut: profit * 100 >= minPct * price.
        if profit and profit > 0 and profit * 100 >= minPct * price then
          local had = best[id]
          if not had or pct > had.pct then
            best[id] = { itemKey = key, id = id, price = price, vendor = vendor, profit = profit, pct = pct,
              quantity = positive(row.totalQuantity) or 1, status = status }
          end
        end
      end
    end
  end
  local out = {}
  for _, f in pairs(best) do out[#out + 1] = f end
  table.sort(out, function(a, b)
    if a.pct ~= b.pct then return a.pct > b.pct end
    return a.id < b.id
  end)
  return out
end

-- How many units of a commodity pay: listings { { unitPrice, quantity } } (any order). Each unit counts while
-- its own profit % reaches minPct. Returns n, total copper, and the dearest unit price taken (0, 0, nil when
-- none pays).
function VendorFlip.unitsThatPay(listings, vendor, minPct)
  vendor, minPct = positive(vendor), num(minPct) or VendorFlip.MIN_PCT
  local rows = {}
  for _, l in ipairs(type(listings) == "table" and listings or {}) do
    local unit, q = positive(l and l.unitPrice), positive(l and l.quantity)
    if unit and q then rows[#rows + 1] = { unit = unit, q = q } end
  end
  table.sort(rows, function(a, b) return a.unit < b.unit end)
  local n, total, high = 0, 0, nil
  if not vendor then return n, total, high end
  for _, r in ipairs(rows) do
    if r.unit >= vendor or (vendor - r.unit) * 100 < minPct * r.unit then break end
    n, total, high = n + r.q, total + r.unit * r.q, r.unit
  end
  return n, total, high
end

-- What n units of a commodity cost from listings, cheapest first: total copper and the dearest unit price,
-- or nil when fewer than n are listed.
function VendorFlip.costOf(listings, n)
  n = positive(n)
  if not n then return nil end
  local rows = {}
  for _, l in ipairs(type(listings) == "table" and listings or {}) do
    local unit, q = positive(l and l.unitPrice), positive(l and l.quantity)
    if unit and q then rows[#rows + 1] = { unit = unit, q = q } end
  end
  table.sort(rows, function(a, b) return a.unit < b.unit end)
  local left, total = n, 0
  for _, r in ipairs(rows) do
    local high = r.unit
    local take = math.min(left, r.q)
    total, left = total + take * r.unit, left - take
    if left == 0 then return total, high end
  end
  return nil
end

-- Vendor sniping bought n units for total copper.
function VendorFlip:bought(id, n, total)
  n, total = positive(n), num(total)
  if type(id) ~= "number" or not n or not total or total < 0 then return end
  local lots = self.store.held[id] or {}
  lots[#lots + 1] = { n = n, t = math.floor(total + 0.5) }
  self.store.held[id] = lots
end

-- Units of the item that vendor sniping bought and that aren't sold yet.
function VendorFlip:held(id)
  local n = 0
  for _, lot in ipairs(self.store.held[id] or {}) do n = n + lot.n end
  return n
end

-- Every item held: { [id] = units }.
function VendorFlip:heldAll()
  local out = {}
  for id in pairs(self.store.held) do
    local n = self:held(id)
    if n > 0 then out[id] = n end
  end
  return out
end

-- What taking k units of a lot costs: its share of the lot's total, so taking all that is left costs exactly
-- what is left and no copper is lost to rounding.
local function share(lot, k)
  if k >= lot.n then return lot.t end
  return math.floor(lot.t * k / lot.n + 0.5)
end

-- What n held units cost, oldest first, without taking them (nil past what is held).
function VendorFlip:costHeld(id, n)
  n = positive(n)
  if not n then return nil end
  local cost = 0
  for _, lot in ipairs(self.store.held[id] or {}) do
    local take = math.min(n, lot.n)
    cost, n = cost + share(lot, take), n - take
    if n == 0 then return cost end
  end
  return nil
end

-- n held units were sold to a merchant for paid copper in all: takes them out (oldest first) and records what
-- the merchant paid each (not when learn is false). Returns the profit and what they cost; nil when fewer are held.
function VendorFlip:sold(id, n, paid, learn)
  n, paid = positive(n), num(paid)
  if not n or not paid or paid < 0 then return nil end
  local cost = self:costHeld(id, n)
  if not cost then return nil end
  local lots, left = self.store.held[id], n
  while left > 0 and lots[1] do
    local lot = lots[1]
    local take = math.min(left, lot.n)
    local c = share(lot, take)
    lot.n, lot.t, left = lot.n - take, lot.t - c, left - take
    if lot.n == 0 then table.remove(lots, 1) end
  end
  if #lots == 0 then self.store.held[id] = nil end
  if learn ~= false then self:record(id, paid / n) end
  return math.floor(paid - cost + 0.5), cost
end

-- What to sell at a merchant: bag slots { { bag, slot, id, count } } and the held units per item. Only flips are
-- sold, and never more units of an item than held: a stack is taken whole, and one that would go past what is
-- held is left (a stack the client merged with the player's own units stays). priceOf(id) gives what a merchant
-- pays for one (VendorFlip:sellEach). Returns { slots = { ... }, items = { { id, n, paid,
-- vendor, profit } }, n, paid, vendor, profit }, items in bag order.
function VendorFlip:sellPlan(bags, priceOf)
  local plan = { slots = {}, items = {}, n = 0, paid = 0, vendor = 0, profit = 0 }
  local left, byId = self:heldAll(), {}
  for _, s in ipairs(type(bags) == "table" and bags or {}) do
    local id, count = s and num(s.id), s and positive(s.count)
    local each = id and priceOf and positive(priceOf(id))
    if id and count and each and (left[id] or 0) >= count then
      left[id] = left[id] - count
      plan.slots[#plan.slots + 1] = { bag = s.bag, slot = s.slot, id = id, count = count }
      local item = byId[id]
      if not item then
        item = { id = id, n = 0, vendor = 0, each = each }
        byId[id] = item
        plan.items[#plan.items + 1] = item
      end
      item.n, item.vendor = item.n + count, item.vendor + each * count
    end
  end
  for _, item in ipairs(plan.items) do
    item.paid = self:costHeld(item.id, item.n) or 0
    item.profit = item.vendor - item.paid
    plan.n, plan.paid = plan.n + item.n, plan.paid + item.paid
    plan.vendor, plan.profit = plan.vendor + item.vendor, plan.profit + item.profit
  end
  return plan
end


-- Vendor flips in Snipe Results (#516): one row per item with a Vendor flip buy or sale in the Ledger since
-- from. entries: Ledger entries; heldOf(id): units held now. Row: { id, name, n (units
-- bought), spent, sold (units), sales (what merchants paid), heldN, held (cost of those held), earned =
-- sales + held - spent }. Rows by name; total sums them.
function VendorFlip.results(entries, from, heldOf)
  local byId, rows = {}, {}
  for _, e in ipairs(entries or {}) do
    local id = tonumber(e.item)
    if id and e.src == "Vendor flip" and (tonumber(e.t) or 0) >= (from or 0)
      and (e.k == "buy" or e.k == "sale") then
      local r = byId[id]
      if not r then
        r = { id = id, name = e.name, n = 0, spent = 0, sold = 0, sales = 0, heldN = 0, held = 0 }
        byId[id] = r
        rows[#rows + 1] = r
      end
      if e.k == "buy" then
        r.n, r.spent = r.n + (tonumber(e.n) or 0), r.spent + (tonumber(e.c) or 0)
      else
        r.sold, r.sales = r.sold + (tonumber(e.n) or 0), r.sales + (tonumber(e.c) or 0)
      end
      if (not r.name or r.name == "?") and e.name then r.name = e.name end
    end
  end
  -- Flips resold on the auction house instead (#523): the Ledger marks such a sale with the flip's ID and units
  -- (LedgerAPI:flipSold); what came in for them after the cut counts.
  local byId2 = {}
  for _, r in ipairs(rows) do byId2[r.id] = r end
  for _, e in ipairs(entries or {}) do
    local r = e.k == "sale" and not e.src and byId2[tonumber(e.flip)]
    if r and (tonumber(e.t) or 0) >= (from or 0) then
      local n, fn = math.max(1, tonumber(e.n) or 1), tonumber(e.fn) or 0
      r.sold = r.sold + fn
      r.sales = r.sales + math.floor(math.max(0, (tonumber(e.c) or 0) - (tonumber(e.cut) or 0)) * fn / n)
    end
  end
  local total = { name = "Vendor flips", n = 0, spent = 0, sold = 0, sales = 0, heldN = 0, held = 0, earned = 0 }
  local kept = {}
  for _, r in ipairs(rows) do
    -- Only what this period bought counts: a sale of units bought before it would be income with no cost.
    if r.n > 0 then kept[#kept + 1] = r end
    if r.sold > r.n then r.sales, r.sold = math.floor(r.sales * r.n / r.sold + 0.5), r.n end
  end
  rows = kept
  for _, r in ipairs(rows) do
    local n = heldOf and tonumber((heldOf(r.id))) or 0
    -- Held: units still in the bags, never more than this period bought and didn't sell, at their average cost.
    r.heldN = math.max(0, math.min(n, r.n - r.sold))
    r.held = math.floor(r.spent * r.heldN / r.n + 0.5)
    r.earned = r.sales + r.held - r.spent
    for _, k in ipairs({ "n", "spent", "sold", "sales", "heldN", "held", "earned" }) do total[k] = total[k] + r[k] end
  end
  table.sort(rows, function(a, b) return tostring(a.name) < tostring(b.name) end)
  return { rows = rows, total = total }
end

ns.VendorFlip = VendorFlip
return VendorFlip
