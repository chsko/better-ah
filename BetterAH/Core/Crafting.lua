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
Crafting.AH_CUT = 0.05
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

-- What the units of one craft bring in, and from where ("ah" or "de"). product = { lowest = cheapest listing
-- each, de = disenchant value each after the cut (Disenchant.net), bound = true when soulbound }. A soulbound
-- craft is worth its disenchant value only; any other the better of selling it (less the cut) and
-- disenchanting it. nil when neither is known.
function Crafting.sale(made, product)
  if type(product) ~= "table" then return nil end
  made = positive(made) or 1
  local de = positive(product.de)
  local ah = not product.bound and positive(product.lowest) or nil
  ah = ah and positive(math.floor(ah * (1 - Crafting.AH_CUT))) or nil
  local each, source
  if ah and (not de or ah >= de) then
    each, source = ah, "ah"
  elseif de then
    each, source = de, "de"
  else
    return nil
  end
  return math.floor(each * made + 0.5), source
end

-- One recipe's numbers: { cost, parts, sale, saleSource, profit, missing }. priceOf(item) -> each, source for
-- reagents; productOf(item) gives the product table for sale. profit is nil (and missing true) when a
-- reagent or the product has no price, so no made-up profit is shown.
function Crafting.row(recipe, priceOf, productOf)
  local cost, parts, missingReagents = Crafting.cost(recipe.reagents, priceOf)
  local sale, source = Crafting.sale(recipe.made, productOf(recipe.item))
  local missing = missingReagents > 0 or sale == nil
  return { cost = cost, parts = parts, sale = sale, saleSource = source, missing = missing,
    profit = not missing and sale - cost or nil }
end

ns.Crafting = Crafting
return Crafting
