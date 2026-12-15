local helper = require("spec.helper")
local ns = helper.load("BetterAH/Core/Crafting.lua")
local Crafting = ns.Crafting

local NOW = 1796900000

-- Arcane Salvager: 1 Lesser Nether Essence + 2 Vision Dust (Enchanting).
local LNE, DUST, SALVAGER = 279900, 279901, 279985
local function salvager(fields)
  local r = { id = 1001, name = "Arcane Salvager", learned = true, item = SALVAGER, made = 1,
    reagents = { { item = LNE, n = 1 }, { item = DUST, n = 2 } } }
  for k, v in pairs(fields or {}) do r[k] = v end
  return r
end

describe("Crafting", function()
  describe("recipe store", function()
    local book
    before_each(function() book = Crafting.new({}) end)

    it("keeps a character's recipes per profession", function()
      book:setProfession("Alt-6841", "Enchanting", { salvager() }, NOW)
      local list = book:list()
      assert.equal(1, #list)
      assert.equal("Alt-6841", list[1].char)
      assert.equal("Enchanting", list[1].profession)
      assert.equal("Arcane Salvager", list[1].name)
      assert.same({ { item = LNE, n = 1 }, { item = DUST, n = 2 } }, list[1].reagents)
      assert.equal(NOW, book:seen("Alt-6841", "Enchanting"))
    end)

    it("replaces a profession's recipes on each read and keeps the others", function()
      book:setProfession("Alt-6841", "Enchanting", { salvager() }, NOW)
      book:setProfession("Alt-6841", "Leatherworking", { salvager({ id = 2002, name = "Mender's Shoes" }) }, NOW)
      book:setProfession("Alt-6841", "Enchanting", { salvager({ id = 1003, name = "Dreambough Wand" }) }, NOW + 1)
      local names = {}
      for _, r in ipairs(book:list()) do names[#names + 1] = r.name end
      table.sort(names)
      assert.same({ "Dreambough Wand", "Mender's Shoes" }, names)
    end)

    it("ignores an empty read, so a list that isn't loaded yet doesn't wipe the recipes", function()
      book:setProfession("Alt-6841", "Enchanting", { salvager() }, NOW)
      assert.is_false(book:setProfession("Alt-6841", "Enchanting", {}, NOW + 1))
      assert.equal(1, #book:list())
    end)

    it("drops broken recipes and starts over from a broken store", function()
      local b = Crafting.new({ ["Alt-6841"] = "x", Main = { Skinning = { recipes = 5 }, [3] = { recipes = {} } },
        [7] = { Enchanting = { recipes = {} } } })
      assert.same({}, b:list())
      b:setProfession("Alt-6841", "Enchanting", { salvager(), { id = "x" }, salvager({ id = 7, reagents = "y" }),
        { id = 8, name = "No item", reagents = {} } }, NOW)
      assert.equal(1, #b:list())
    end)

    it("lists recipes of every character, sorted by name then character", function()
      book:setProfession("B-1", "Enchanting", { salvager() }, NOW)
      book:setProfession("A-1", "Enchanting", { salvager() }, NOW)
      local list = book:list()
      assert.equal("A-1", list[1].char)
      assert.equal("B-1", list[2].char)
    end)
  end)

  describe("priceOf", function()
    local market = { [LNE] = 5500, [DUST] = 800 }
    local current = {
      [LNE] = { lowest = 8800, listed = true, seen = NOW - 60 },
      [DUST] = { quantity = 0, listed = false, seen = NOW - 60 },
    }
    local function priceOf(vendor)
      return Crafting.priceOf(function(id) return market[id] end, function(id) return current[id] end,
        function(id) return vendor and vendor[id] end)
    end

    it("uses the cheapest listing, with market value beside it", function()
      local each, source, value = priceOf()(LNE)
      assert.equal(8800, each)
      assert.equal("ah", source)
      assert.equal(5500, value)
    end)

    it("has no price when nothing is listed, but still gives market value to show beside it", function()
      local each, source, value = priceOf()(DUST)
      assert.is_nil(each)
      assert.is_nil(source)
      assert.equal(800, value)
    end)

    it("ignores a troll listing below a tenth of market value", function()
      current[999] = { lowest = 1, listed = true, seen = NOW }
      market[999] = 10000
      assert.is_nil((priceOf()(999)))
    end)

    it("prefers a vendor price", function()
      local each, source = priceOf({ [LNE] = 100 })(LNE)
      assert.equal(100, each)
      assert.equal("vendor", source)
    end)

    it("gives nil when nothing is known", function()
      assert.is_nil(priceOf()(424242))
    end)
  end)

  describe("cost", function()
    local prices = { [LNE] = 8800, [DUST] = 800 }
    local function priceOf(id) return prices[id], prices[id] and "ah" or nil, nil end

    it("adds up need x each", function()
      local total, parts, missing = Crafting.cost(salvager().reagents, priceOf)
      assert.equal(8800 + 1600, total)
      assert.equal(0, missing)
      assert.same({ item = DUST, n = 2, each = 800, total = 1600, source = "ah" }, parts[2])
    end)

    it("counts reagents without a price as missing", function()
      local total, parts, missing = Crafting.cost({ { item = LNE, n = 1 }, { item = 5, n = 3 } }, priceOf)
      assert.equal(8800, total)
      assert.equal(1, missing)
      assert.is_nil(parts[2].each)
    end)
  end)

  describe("sale", function()
    it("is the cheapest listing less the 5% cut, times units made", function()
      local value, source = Crafting.sale(2, { lowest = 12500 })
      assert.equal(2 * 11875, value)
      assert.equal("ah", source)
    end)

    it("takes the disenchant value when it is higher", function()
      local value, source = Crafting.sale(1, { lowest = 10000, de = 9400 })
      assert.equal(9500, value)
      assert.equal("ah", source)
      value, source = Crafting.sale(1, { lowest = 10000, de = 9800 })
      assert.equal(9800, value)
      assert.equal("de", source)
    end)

    it("values a soulbound craft at its disenchant value only", function()
      local value, source = Crafting.sale(1, { lowest = 50000, de = 4000, bound = true })
      assert.equal(4000, value)
      assert.equal("de", source)
      assert.is_nil(Crafting.sale(1, { lowest = 50000, bound = true }))
    end)

    it("ignores a listing that is worth nothing after the cut", function()
      assert.is_nil(Crafting.sale(1, { lowest = 1 }))
    end)

    it("gives nil when there is no price", function()
      assert.is_nil(Crafting.sale(1, {}))
      assert.is_nil(Crafting.sale(1, nil))
    end)

    it("passes on est. when the sell price is market value (#473)", function()
      local value, source, est = Crafting.sale(1, { lowest = 10000, est = true })
      assert.equal(9500, value)
      assert.equal("ah", source)
      assert.is_true(est)
      local _, source2, est2 = Crafting.sale(1, { lowest = 10000, de = 9800, est = true })
      assert.equal("de", source2)
      assert.is_falsy(est2, "a disenchant value is not the estimated listing")
    end)
  end)

  describe("bestTimes (#473)", function()
    local recipe = { made = 2, reagents = { { item = 1, n = 3 }, { item = 2, n = 1 } } }
    local parts = { { item = 1, n = 3, each = 100, source = "ah" }, { item = 2, n = 1, each = 50, source = "vendor" } }

    it("buys reagents at their best buy window's usual lowest and sells at the best sell window's", function()
      local profit = Crafting.bestTimes(recipe, parts, { buyLowOf = function(id) return id == 1 and 80 or 999 end,
        sellLowOf = function() return 400 end, saleSource = "ah", sale = 700 })
      assert.equal(ns.Outlook.afterCut(399 * 2) - (80 * 3 + 50), profit, "vendor reagents keep their price")
    end)

    it("keeps today's price for a reagent or a product without a window, and the disenchant value", function()
      local profit = Crafting.bestTimes(recipe, parts, { buyLowOf = function() return nil end,
        sellLowOf = function() return 400 end, saleSource = "ah", sale = 700 })
      assert.equal(ns.Outlook.afterCut(399 * 2) - 350, profit)
      profit = Crafting.bestTimes(recipe, parts, { buyLowOf = function() return 80 end,
        sellLowOf = function() return 400 end, saleSource = "de", sale = 900 })
      assert.equal(900 - 290, profit, "disenchanted: no sell window")
      assert.is_nil(Crafting.bestTimes(recipe, parts, { buyLowOf = function() return 80 end,
        sellLowOf = function() return nil end, saleSource = "ah", sale = 700, est = true }),
        "no estimate from today's market value")
    end)

    it("is nil when no window changes anything or a price is missing", function()
      assert.is_nil(Crafting.bestTimes(recipe, parts, { buyLowOf = function() return nil end,
        sellLowOf = function() return nil end, saleSource = "ah", sale = 700 }), "same as now")
      local missing = { { item = 1, n = 3 }, parts[2] }
      assert.is_nil(Crafting.bestTimes(recipe, missing, { buyLowOf = function(id) return id == 2 and 40 or nil end,
        sellLowOf = function() return 400 end, saleSource = "ah", sale = 700 }))
      assert.is_nil(Crafting.bestTimes(recipe, parts, { buyLowOf = function() return 80 end,
        sellLowOf = function() return nil end }), "no sale")
    end)
  end)

  describe("row", function()
    local prices = { [LNE] = 8800, [DUST] = 800 }
    local function priceOf(id) return prices[id], prices[id] and "ah" or nil end

    it("gives cost, sale and profit per craft", function()
      local row = Crafting.row(salvager(), priceOf, function(item)
        assert.equal(SALVAGER, item)
        return { lowest = 12500 }
      end)
      assert.equal(10400, row.cost)
      assert.equal(11875, row.sale)
      assert.equal("ah", row.saleSource)
      assert.equal(1475, row.profit)
      assert.is_false(row.missing)
    end)

    it("leaves profit out when a reagent or the product has no price", function()
      local row = Crafting.row(salvager({ reagents = { { item = 5, n = 1 } } }), priceOf,
        function() return { lowest = 12500 } end)
      assert.is_nil(row.profit)
      assert.is_true(row.missing)
      row = Crafting.row(salvager(), priceOf, function() return nil end)
      assert.is_nil(row.profit)
      assert.is_true(row.missing)
    end)
  end)

  describe("filter", function()
    local rows = {
      { name = "Arcane Salvager", char = "Alt-1", profession = "Enchanting", profit = 1500 },
      { name = "Mender's Shoes", char = "Alt-1", profession = "Leatherworking", profit = 17000 },
      { name = "Lesser Eternal Wand", char = "Alt-1", profession = "Enchanting", profit = -3100 },
      { name = "Unpriced", char = "Alt-1", profession = "Enchanting", learned = false },
      { name = "Arcane Salvager", char = "Main-1", profession = "Enchanting", profit = 1500 },
    }
    local function names(list)
      local out = {}
      for _, r in ipairs(list) do out[#out + 1] = r.name .. "/" .. r.char end
      return out
    end

    it("sorts by profit, unpriced last", function()
      assert.same({ "Mender's Shoes/Alt-1", "Arcane Salvager/Alt-1", "Arcane Salvager/Main-1",
        "Lesser Eternal Wand/Alt-1", "Unpriced/Alt-1" }, names(Crafting.filter(rows)))
    end)

    it("keeps one profession, one character, profitable ones or a name match", function()
      assert.equal(4, #Crafting.filter(rows, { profession = "Enchanting" }))
      assert.equal(1, #Crafting.filter(rows, { char = "Main-1" }))
      assert.same({ "Mender's Shoes/Alt-1", "Arcane Salvager/Alt-1", "Arcane Salvager/Main-1" },
        names(Crafting.filter(rows, { profitable = true })))
      assert.same({ "Arcane Salvager/Alt-1", "Arcane Salvager/Main-1" }, names(Crafting.filter(rows,
        { search = " salv " })))
      assert.equal(4, #Crafting.filter(rows, { learned = true }), "only Unpriced isn't learned")
    end)
  end)

  describe("checkScope (#528)", function()
    local rows = {
      { name = "Arcane Salvager", char = "Alt-1", profession = "Enchanting", profit = 1500, seen = 300 },
      { name = "Mender's Shoes", char = "Alt-1", profession = "Leatherworking", profit = 17000, seen = 500 },
      { name = "Lesser Eternal Wand", char = "Alt-1", profession = "Enchanting", profit = -3100, seen = 200 },
      { name = "Unpriced", char = "Alt-1", profession = "Enchanting" },
      { name = "Unlearned", char = "Alt-1", profession = "Enchanting", learned = false, profit = 900, seen = 100 },
    }
    local function names(list)
      local out = {}
      for _, r in ipairs(list) do out[#out + 1] = r.name end
      return out
    end

    it("keeps the recipes the filters show, losing and unpriced ones too, in list order", function()
      assert.same({ "Mender's Shoes", "Arcane Salvager", "Lesser Eternal Wand", "Unpriced" },
        names(Crafting.checkScope(rows, { profitable = true, learned = true })))
      assert.same({ "Arcane Salvager", "Lesser Eternal Wand", "Unpriced" },
        names(Crafting.checkScope(rows, { profession = "Enchanting", learned = true, search = "" })))
      assert.equal(5, #Crafting.checkScope(rows, {}))
    end)

    it("gives the oldest price time among the rows, nil without one", function()
      assert.equal(200, Crafting.oldest(Crafting.checkScope(rows, { learned = true })))
      assert.equal(100, Crafting.oldest(rows))
      assert.is_nil(Crafting.oldest({ rows[4] }))
      assert.is_nil(Crafting.oldest({}))
    end)
  end)

  describe("savedFilters (#490)", function()
    it("keeps the saved ticks and drop-downs, cleans broken values and drops the search text", function()
      local settings = { filters = { profitable = true, learned = "yes", profession = "Enchanting", char = 5,
        search = "salv" } }
      local f = Crafting.savedFilters(settings)
      assert.equal(settings.filters, f, "the saved table itself, so changes are saved")
      assert.same({ profitable = true, learned = false, profession = "Enchanting" }, f)
    end)

    it("starts a filters table in the settings, or a loose one without settings", function()
      local settings = {}
      local f = Crafting.savedFilters(settings)
      assert.equal(settings.filters, f)
      assert.same({ profitable = false, learned = false }, f)
      settings = { filters = "broken" }
      assert.same({ profitable = false, learned = false }, Crafting.savedFilters(settings))
      assert.same({ profitable = false, learned = false }, Crafting.savedFilters(nil))
    end)

    it("clears a saved drop-down that no recipe has any more, but not before recipes load", function()
      local f = { profession = "Tailoring", char = "Alt-1" }
      Crafting.clearMissing(f, {})
      assert.same({ profession = "Tailoring", char = "Alt-1" }, f)
      Crafting.clearMissing(f, { { profession = "Enchanting", char = "Alt-1" } })
      assert.same({ char = "Alt-1" }, f)
    end)
  end)

  describe("toCheck", function()
    it("lists each product and reagent once, skipping vendor items and fresh prices", function()
      local seen = { [LNE] = NOW - 60, [DUST] = NOW - 3600 }
      local recipes = { salvager(), salvager({ id = 2, item = 777, reagents = { { item = LNE, n = 2 },
        { item = 14341, n = 1 } } }) }
      local function seenOf(id) return seen[id] end
      local function vendorOf(id) return id == 14341 and 5000 or nil end
      assert.same({ { item = SALVAGER }, { item = DUST }, { item = 777 } },
        Crafting.toCheck(recipes, seenOf, NOW, Crafting.STALE, vendorOf))
      assert.equal(4, #Crafting.toCheck(recipes, seenOf, NOW, nil, vendorOf))
    end)

    it("adds each crafted item's disenchant materials", function()
      local function matsOf(id) return id == SALVAGER and { 10940, DUST } or nil end
      assert.same({ { item = SALVAGER }, { item = LNE }, { item = DUST }, { item = 10940 } },
        Crafting.toCheck({ salvager() }, function() return nil end, NOW, nil, nil, matsOf))
    end)
  end)

  describe("moved", function()
    it("says when the cheapest listing is far from market value", function()
      assert.is_true(Crafting.moved(8800, 5500))
      assert.is_true(Crafting.moved(3000, 5500))
      assert.is_false(Crafting.moved(800, 790))
      assert.is_false(Crafting.moved(nil, 790))
    end)
  end)

  describe("shopping", function()
    local prices = { [LNE] = { 8800, "ah" }, [DUST] = { 800, "ah" }, [14341] = { 5000, "vendor" } }
    local function priceOf(id)
      local p = prices[id]
      if p then return p[1], p[2] end
    end

    it("asks for need x crafts of each auction house reagent, less what is held, at the price used", function()
      local recipe = salvager({ reagents = { { item = LNE, n = 1 }, { item = DUST, n = 2 }, { item = 14341, n = 1 } } })
      local held = { [DUST] = 6 }
      local list, skipped = Crafting.shopping(recipe, 20, function(id) return held[id] or 0 end, priceOf)
      assert.same({ { item = LNE, n = 20, max = 8800 }, { item = DUST, n = 34, max = 800 } }, list)
      assert.same({ { item = 14341, why = "vendor" } }, skipped)
    end)

    it("leaves out reagents already held and says which have no price", function()
      local recipe = salvager({ reagents = { { item = LNE, n = 1 }, { item = 5, n = 1 } } })
      local list, skipped = Crafting.shopping(recipe, 3, function(id) return id == LNE and 9 or 0 end, priceOf)
      assert.same({}, list)
      assert.same({ { item = LNE, why = "held" }, { item = 5, why = "price" } }, skipped)
    end)

    it("needs at least one craft", function()
      assert.is_nil(Crafting.shopping(salvager(), 0, function() return 0 end, priceOf))
      assert.is_nil(Crafting.shopping(salvager(), "x", function() return 0 end, priceOf))
    end)
  end)
end)
