-- Crafting profit (#423, #424): the recipes of every profession window opened on any character, and what a
-- craft costs, sells for and makes. Pure: the recipe reader (Game/RecipeReader.lua) hands plain recipes in,
-- and prices come in as functions. Specs in spec/crafting_spec.lua.
--
-- Stored in BetterAHDB.recipes as
--   store[characterKey][profession] = { seen = time of the read, recipes = { recipe, ... } }
-- where a recipe is { id = recipe ID, name, learned = true/false, item = crafted item ID, made = units made
-- per craft (the average when it varies), reagents = { { item, n }, ... } } (basic reagents only).
local _, ns = ...
ns = ns or {}

local Crafting = {}
Crafting.__index = Crafting

-- The auction house's cut of a sale.
Crafting.AH_CUT = ns.Outlook.AH_CUT
-- A listing below this share of market value is a troll price (as in Disenchant.buyPriceOf) and is ignored.
Crafting.TROLL = 0.1

local function positive(v)
  v = tonumber(v)
  if v and v > 0 and v == v and v ~= math.huge then return v end
  return nil
end

-- A clean copy of a recipe, or nil when it can't be used (no id, name, crafted item or reagents).
local function clean(r)
  if type(r) ~= "table" then return nil end
  local id, item = tonumber(r.id), tonumber(r.item)
  if not (id and item and type(r.name) == "string" and r.name ~= "" and type(r.reagents) == "table") then
    return nil
  end
  local reagents = {}
  for _, g in ipairs(r.reagents) do
    local gi, n = type(g) == "table" and tonumber(g.item), type(g) == "table" and positive(g.n)
    if not (gi and n) then return nil end
    reagents[#reagents + 1] = { item = gi, n = n }
  end
  if #reagents == 0 then return nil end
  return { id = id, name = r.name, learned = r.learned ~= false, item = item, made = positive(r.made) or 1,
    reagents = reagents }
end

function Crafting.new(store)
  if type(store) ~= "table" then store = {} end
  for char, profs in pairs(store) do
    if type(char) ~= "string" or type(profs) ~= "table" then
      store[char] = nil
    else
      for prof, p in pairs(profs) do
        if type(prof) ~= "string" or type(p) ~= "table" or type(p.recipes) ~= "table" then
          profs[prof] = nil
        else
          local kept = {}
          for _, r in ipairs(p.recipes) do kept[#kept + 1] = clean(r) end
          p.recipes = kept
          p.seen = tonumber(p.seen) or 0
        end
      end
    end
  end
  return setmetatable({ store = store }, Crafting)
end

-- Replaces the recipes of one profession of one character with recipes read at time t. A read with no
-- usable recipe is ignored (the list may not be loaded yet): returns false then, else true.
function Crafting:setProfession(char, profession, recipes, t)
  if type(char) ~= "string" or char == "" or type(profession) ~= "string" or profession == "" then return false end
  local kept = {}
  for _, r in ipairs(type(recipes) == "table" and recipes or {}) do kept[#kept + 1] = clean(r) end
  if #kept == 0 then return false end
  self.store[char] = self.store[char] or {}
  self.store[char][profession] = { seen = tonumber(t) or 0, recipes = kept }
  return true
end

-- When a character's profession was last read, or nil.
function Crafting:seen(char, profession)
  local p = self.store[char] and self.store[char][profession]
  return p and p.seen or nil
end

-- Every stored recipe as a copy with char and profession added, by name, then character.
function Crafting:list()
  local out = {}
  for char, profs in pairs(self.store) do
    for prof, p in pairs(profs) do
      for _, r in ipairs(p.recipes) do
        local row = { char = char, profession = prof }
        for k, v in pairs(r) do row[k] = v end
        out[#out + 1] = row
      end
    end
  end
  table.sort(out, function(a, b)
    if a.name ~= b.name then return a.name < b.name end
    if a.char ~= b.char then return a.char < b.char end
    return a.id < b.id
  end)
  return out
end

-- The price rule (Christian, 2026-12-10): a vendor price first; else the cheapest listing of the latest scan
-- or lookup while it is still listed and isn't a troll price. Market value never stands in (it lags: Lesser
-- Nether Essence showed 55s while listed at 88s): an item with neither has no price, and its recipe is flagged.
-- marketOf(item) gives a market value, currentOf(item) a PriceDB:current entry, vendorOf(item) a vendor price
-- each; any may give nil. Returns a function(item) -> each (nil when unknown), source ("vendor" or "ah"),
-- market value (shown beside the price).
function Crafting.priceOf(marketOf, currentOf, vendorOf)
  return function(item)
    local value = marketOf and positive(marketOf(item)) or nil
    local vendor = vendorOf and positive(vendorOf(item)) or nil
    if vendor then return vendor, "vendor", value end
    local c = currentOf and currentOf(item)
    local lowest = type(c) == "table" and c.listed and positive(c.lowest) or nil
    if lowest and value and lowest < value * Crafting.TROLL then lowest = nil end
    if lowest then return lowest, "ah", value end
    return nil, nil, value
  end
end

-- What the reagents cost: total, parts ({ item, n, each, total, source } per reagent; each is nil when it
-- has no price) and how many reagents had no price. priceOf(item) -> each, source.
function Crafting.cost(reagents, priceOf)
  local total, parts, missing = 0, {}, 0
  for _, g in ipairs(reagents or {}) do
    local each, source = priceOf(g.item)
    each = positive(each)
    local part = { item = g.item, n = g.n }
    if each then
      part.each, part.source = each, source
      part.total = math.floor(each * g.n + 0.5)
      total = total + part.total
    else
      missing = missing + 1
    end
    parts[#parts + 1] = part
  end
  return total, parts, missing
end

-- What the units of one craft bring in, from where ("ah" or "de"), and est (true when the "ah" price is market
-- value). product = { lowest = the price to sell one at (Outlook.sellPrice, #473), est, de = disenchant
-- value each after the cut (Disenchant.net), bound = true when soulbound }. A soulbound
-- craft is worth its disenchant value only; any other the better of selling it (less the cut) and
-- disenchanting it. nil when neither is known.
function Crafting.sale(made, product)
  if type(product) ~= "table" then return nil end
  made = positive(made) or 1
  local de = positive(product.de)
  local ah = not product.bound and positive(product.lowest) or nil
  ah = ah and positive(ns.Outlook.afterCut(ah)) or nil
  local each, source
  if ah and (not de or ah >= de) then
    each, source = ah, "ah"
  elseif de then
    each, source = de, "de"
  else
    return nil
  end
  return math.floor(each * made + 0.5), source, source == "ah" and product.est or nil
end

-- Profit at best times for one craft (#473), as the tooltip prices it: each reagent bought at its best buy
-- window's usual lowest listing (buyLowOf(item), nil to keep today's price; vendor reagents keep theirs), the
-- product sold 1c under its best sell window's (sellLowOf(item)) after the cut, or at today's disenchant value.
-- o = { buyLowOf, sellLowOf, sale, saleSource, est }. nil when a price is missing or no window changes anything,
-- and when the product has no sell window and today's sale is only market value (est), as the tooltip shows
-- none without both prices.
function Crafting.bestTimes(recipe, parts, o)
  local cost, changed = 0, false
  for _, part in ipairs(parts or {}) do
    local each = part.source ~= "vendor" and positive(o.buyLowOf(part.item)) or nil
    if each then changed = true else each = positive(part.each) end
    if not each then return nil end
    cost = cost + math.floor(each * part.n + 0.5)
  end
  local sale
  if o.saleSource == "ah" then
    local low = positive(o.sellLowOf(recipe.item))
    if low then
      changed = true
      sale = ns.Outlook.afterCut(math.max(1, math.floor(low) - 1) * (positive(recipe.made) or 1))
    elseif not o.est then
      sale = o.sale
    end
  elseif o.saleSource == "de" then
    sale = o.sale
  end
  if not (sale and changed) then return nil end
  return sale - cost
end

-- One recipe's numbers: { cost, parts, sale, saleSource, est, profit, missing }. priceOf(item) -> each, source for
-- reagents; productOf(item) gives the product table for sale. profit is nil (and missing true) when a
-- reagent or the product has no price, so no made-up profit is shown.
function Crafting.row(recipe, priceOf, productOf)
  local cost, parts, missingReagents = Crafting.cost(recipe.reagents, priceOf)
  local sale, source, est = Crafting.sale(recipe.made, productOf(recipe.item))
  local missing = missingReagents > 0 or sale == nil
  return { cost = cost, parts = parts, sale = sale, saleSource = source, missing = missing, est = est,
    profit = not missing and sale - cost or nil }
end

-- The Crafting profit view's filters (#490), kept account-wide in BetterAHDB.crafting.filters so the ticks and
-- drop-downs survive /reload and logins. Cleans the saved table in place (a broken value is dropped) and returns
-- it; without settings (nothing saved yet) a fresh table. The search box text isn't kept: the box starts empty.
function Crafting.savedFilters(settings)
  if type(settings) ~= "table" then return { profitable = false, learned = false } end
  local f = settings.filters
  if type(f) ~= "table" then
    f = {}
    settings.filters = f
  end
  f.profitable = f.profitable == true
  f.learned = f.learned == true
  if type(f.profession) ~= "string" then f.profession = nil end
  if type(f.char) ~= "string" then f.char = nil end
  f.search = nil
  return f
end

-- Clears a saved profession or character drop-down (#490) that none of rows has any more, so a remembered pick
-- can't hide every recipe while its drop-down shows "All". With no rows yet nothing is cleared.
function Crafting.clearMissing(f, rows)
  if not rows or #rows == 0 then return end
  for _, field in ipairs({ "profession", "char" }) do
    if f[field] ~= nil then
      local found = false
      for _, r in ipairs(rows) do
        if r[field] == f[field] then
          found = true
          break
        end
      end
      if not found then f[field] = nil end
    end
  end
end

-- The view's list (#426): rows ({ recipe fields, char, profession, profit, missing, ... }) kept by
-- f = { profession, char, profitable = true, learned = true, search = text } (nil fields keep everything),
-- sorted by profit per craft, highest first; rows without a profit last, by name.
function Crafting.filter(rows, f)
  f = f or {}
  local search = type(f.search) == "string" and f.search:lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
  local out = {}
  for _, r in ipairs(rows or {}) do
    local keep = (not f.profession or r.profession == f.profession) and (not f.char or r.char == f.char)
      and (not f.profitable or (r.profit ~= nil and r.profit > 0))
      and (not f.learned or r.learned ~= false)
      and (search == "" or r.name:lower():find(search, 1, true) ~= nil)
    if keep then out[#out + 1] = r end
  end
  table.sort(out, function(a, b)
    if (a.profit ~= nil) ~= (b.profit ~= nil) then return a.profit ~= nil end
    if a.profit and a.profit ~= b.profit then return a.profit > b.profit end
    if a.name ~= b.name then return a.name < b.name end
    return a.char < b.char
  end)
  return out
end

-- The recipes a price check covers (#528): those the filters show, in the order shown, except that Profitable
-- only is ignored, so a recipe that has no price yet or loses money now can still be priced and come back.
function Crafting.checkScope(rows, f)
  f = f or {}
  return Crafting.filter(rows, { profession = f.profession, char = f.char, learned = f.learned, search = f.search })
end

-- The oldest price time (row.seen) among rows, or nil when none has one: what "Prices N ago" says (#528).
function Crafting.oldest(rows)
  local oldest
  for _, r in ipairs(rows or {}) do
    if r.seen and (not oldest or r.seen < oldest) then oldest = r.seen end
  end
  return oldest
end

-- The items to look up for a price check (#426): every crafted item and reagent of recipes once, in order,
-- as { item = id }, and the disenchant materials of each crafted item (matsOf(item) gives their IDs, or nil),
-- since a disenchant value is priced from them. skipOf(id) true leaves an item out: vendor reagents (their
-- price isn't the auction house's) and soulbound crafts (never listed). seenOf(id) gives the time of the
-- item's current price, or nil. With maxAge only those older than that (or missing) at now; without, every one
-- (the Refresh button).
Crafting.STALE = 30 * 60 -- seconds; opening the view checks prices older than this

function Crafting.toCheck(recipes, seenOf, now, maxAge, skipOf, matsOf)
  local out, taken = {}, {}
  local function add(id)
    if taken[id] then return end
    taken[id] = true
    if skipOf and skipOf(id) then return end
    local seen = seenOf(id)
    if not maxAge or not seen or now - seen > maxAge then out[#out + 1] = { item = id } end
  end
  for _, r in ipairs(recipes or {}) do
    add(r.item)
    for _, g in ipairs(r.reagents) do add(g.item) end
    for _, m in ipairs(matsOf and matsOf(r.item) or {}) do add(m) end
  end
  return out
end

-- Whether a price and its market value differ enough to say so (#426, the Nether Essence case): the
-- cheapest listing at least STALE_SHARE above or below market value.
Crafting.STALE_SHARE = 0.3
function Crafting.moved(each, value)
  each, value = positive(each), positive(value)
  if not (each and value) then return false end
  return math.abs(each - value) >= value * Crafting.STALE_SHARE
end

-- What to buy for crafts crafts of recipe (#427): one entry per auction house reagent, { item, n = need x
-- crafts less what the characters hold (heldOf(item)), max = the price each the profit used }. Also gives the
-- reagents left out, { item, why = "vendor" (buy it at a merchant), "held" (enough already) or "price" (no
-- price to cap an order at) }. nil when crafts isn't a whole number of 1 or more.
function Crafting.shopping(recipe, crafts, heldOf, priceOf)
  crafts = tonumber(crafts)
  if not crafts or crafts < 1 or crafts ~= math.floor(crafts) then return nil end
  local list, skipped = {}, {}
  for _, g in ipairs(recipe.reagents) do
    local each, source = priceOf(g.item)
    local n = math.ceil(g.n * crafts) - (tonumber(heldOf(g.item)) or 0)
    if source == "vendor" then
      skipped[#skipped + 1] = { item = g.item, why = "vendor" }
    elseif n <= 0 then
      skipped[#skipped + 1] = { item = g.item, why = "held" }
    elseif not positive(each) then
      skipped[#skipped + 1] = { item = g.item, why = "price" }
    else
      list[#list + 1] = { item = g.item, n = n, max = math.floor(each + 0.5) }
    end
  end
  return list, skipped
end

ns.Crafting = Crafting
return Crafting
