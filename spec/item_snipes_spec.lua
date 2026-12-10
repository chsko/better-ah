local helper = require("spec.helper")

describe("ItemSnipes", function()
  local ItemSnipes = helper.load("BetterAH/Core/ItemSnipes.lua").ItemSnipes

  local ROBE = { itemID = 18853, itemLevel = 50, itemSuffix = 0 }
  local MONKEY = { itemID = 15405, itemLevel = 30, itemSuffix = 596 }

  local function robe(snipes, f)
    f = f or {}
    return snipes:add({ name = f.name or "Robe of Winter Night", key = f.key or ROBE, mode = f.mode or "fixed",
      max = f.max or 450000, pct = f.pct, n = f.n, t = 10 })
  end

  describe("the store", function()
    it("adds a snipe ticked, nothing bought yet", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes, { n = 1 })
      assert.same({ id = 1, name = "Robe of Winter Night", key = ROBE, mode = "fixed", max = 450000, n = 1,
        on = true, bought = 0, spent = 0, t = 10 }, s)
      assert.equal(s, snipes:get(1))
      assert.same({ s }, snipes:list())
    end)

    it("keeps its own copy of the item key", function()
      local key = { itemID = 15405, itemLevel = 30, itemSuffix = 596, extra = "x" }
      local s = robe(ItemSnipes.new({}), { key = key })
      key.itemSuffix = 1
      assert.same(MONKEY, s.key)
    end)

    it("keeps the item's quality for its colour", function()
      local snipes = ItemSnipes.new({})
      assert.equal(3, snipes:add({ name = "Robe", key = ROBE, quality = 3, mode = "any" }).quality)
      assert.is_nil(snipes:add({ name = "Robe", key = ROBE, quality = "x", mode = "any" }).quality)
    end)

    it("takes the bare name out of an item link", function()
      local s = robe(ItemSnipes.new({}), { name = "|cff0070dd|Hitem:18853::::::::60|h[Robe of Winter Night]|h|r" })
      assert.equal("Robe of Winter Night", s.name)
    end)

    it("stores only what its mode needs", function()
      local snipes = ItemSnipes.new({})
      local p = robe(snipes, { mode = "percent", pct = 70, max = 5 })
      assert.same({ "percent", 70 }, { p.mode, p.pct })
      assert.is_nil(p.max)
      local a = robe(snipes, { mode = "any", max = 5, pct = 5 })
      assert.is_nil(a.max)
      assert.is_nil(a.pct)
    end)

    it("says what is wrong instead of adding a broken snipe", function()
      local snipes = ItemSnipes.new({})
      assert.same({ nil, "item" }, { snipes:add({ name = "", key = ROBE, mode = "any" }) })
      assert.same({ nil, "item" }, { snipes:add({ name = "Robe", mode = "any" }) })
      assert.same({ nil, "item" }, { snipes:add({ name = "Robe", key = { itemID = 0 }, mode = "any" }) })
      assert.same({ nil, "mode" }, { snipes:add({ name = "Robe", key = ROBE, mode = "cheap" }) })
      assert.same({ nil, "max" }, { snipes:add({ name = "Robe", key = ROBE, mode = "fixed", max = 0 }) })
      assert.same({ nil, "percent" }, { snipes:add({ name = "Robe", key = ROBE, mode = "percent", pct = 0 }) })
      assert.same({ nil, "quantity" }, { snipes:add({ name = "Robe", key = ROBE, mode = "any", n = 0 }) })
      assert.same({}, snipes:list())
    end)

    it("treats an empty buy at most as no limit", function()
      local s = robe(ItemSnipes.new({}), { n = "" })
      assert.is_nil(s.n)
    end)

    it("edits the max and count and keeps progress; a refused edit changes nothing", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes, { n = 2 })
      snipes:bought(s.id, 385000, 20)
      assert.equal(s, snipes:update(s.id, { mode = "percent", pct = 80, n = 3 }))
      assert.same({ "percent", 80, 3, 1, 385000 }, { s.mode, s.pct, s.n, s.bought, s.spent })
      assert.is_nil(s.max)
      assert.same({ nil, "percent" }, { snipes:update(s.id, { pct = -1 }) })
      assert.equal(80, s.pct)
      assert.same({ nil, "missing" }, { snipes:update(99, { pct = 1 }) })
    end)

    it("clears the count when an edit sets it empty", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes, { n = 2 })
      snipes:update(s.id, { n = false })
      assert.is_nil(s.n)
    end)

    it("ticks, removes and renews", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes, { n = 1 })
      snipes:tick(s.id, false)
      assert.is_false(s.on)
      snipes:bought(s.id, 385000, 20)
      snipes:renew(s.id)
      assert.same({ 0, 0, true }, { s.bought, s.spent, s.on })
      assert.is_nil(s.last)
      assert.is_true(snipes:remove(s.id))
      assert.is_false(snipes:remove(s.id))
      assert.same({}, snipes:list())
    end)

    it("drops broken saved snipes and keeps ids above every kept id", function()
      local store = { list = {
        { id = 4, name = "Robe", key = ROBE, mode = "any", bought = 2, spent = 9, on = false },
        { id = 4, name = "Again", key = ROBE, mode = "any" },
        { id = 7, name = "Bad", key = ROBE, mode = "fixed", max = -1 },
        { id = "x" },
      }, nextId = 2 }
      local snipes = ItemSnipes.new(store)
      assert.equal(1, #snipes:list())
      assert.same({ 2, 9, false }, { snipes:get(4).bought, snipes:get(4).spent, snipes:get(4).on })
      assert.equal(5, robe(snipes).id)
    end)

    it("drops saved snipes with a broken key, mode, share or count, and odd ids, without failing to load", function()
      local snipes = ItemSnipes.new({ list = {
        { id = 1, name = "No key", mode = "any" },
        { id = 2, name = "Odd mode", key = ROBE, mode = "cheap" },
        { id = 3, name = "No share", key = ROBE, mode = "percent" },
        { id = 4, name = "No count", key = ROBE, mode = "any", n = -2 },
        { id = 0 / 0, name = "NaN id", key = ROBE, mode = "any" },
        { id = math.huge, name = "Huge id", key = ROBE, mode = "any" },
        { id = 1.5, name = "Half id", key = ROBE, mode = "any" },
        { id = 6, name = "Kept", key = ROBE, mode = "any", t = 0 / 0 },
      }, nextId = 9 })
      assert.equal(1, #snipes:list())
      assert.equal(0, snipes:get(6).t)
      assert.equal(9, robe(snipes).id, "a saved next id above the top id is kept")
    end)

    it("keeps the name and item on an edit, and wants the new mode's max", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes)
      snipes:update(s.id, { name = "Other", key = MONKEY, max = 1000 })
      assert.same({ "Robe of Winter Night", ROBE, 1000 }, { s.name, s.key, s.max })
      assert.same({ nil, "percent" }, { snipes:update(s.id, { mode = "percent" }) })
      assert.same({ nil, "max" }, { snipes:update(s.id, { max = 0 }) })
      assert.is_nil(snipes:tick(99, true))
      assert.is_nil(snipes:renew(99))
    end)

    it("finds a snipe made with no item level for the item's listed key (#448)", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes, { key = { itemID = 15405, itemSuffix = 596 } })
      assert.equal(0, s.key.itemLevel)
      assert.equal(s, snipes:forKey(MONKEY))
      assert.is_nil(snipes:forKey({ itemID = 15405, itemLevel = 30, itemSuffix = 590 }))
    end)

    it("reads the item, suffix and name from a link", function()
      assert.same({ 15405, 596, "Bandit Cinch of the Monkey" },
        { ItemSnipes.fromLink("|cff1eff00|Hitem:15405::::::596:12:60:::::|h[Bandit Cinch of the Monkey]|h|r") })
      assert.is_nil(ItemSnipes.fromLink("Bandit Cinch"))
    end)

    it("finds a snipe by item key", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes, { key = MONKEY })
      assert.equal(s, snipes:forKey({ itemID = 15405, itemLevel = 30, itemSuffix = 596 }))
      assert.is_nil(snipes:forKey({ itemID = 15405, itemLevel = 30, itemSuffix = 597 }))
    end)
  end)

  describe("item keys", function()
    it("match on item, item level and suffix", function()
      assert.is_true(ItemSnipes.sameKey(MONKEY, { itemID = 15405, itemLevel = 30, itemSuffix = 596 }))
      assert.is_false(ItemSnipes.sameKey(MONKEY, { itemID = 15405, itemLevel = 30, itemSuffix = 590 }))
      assert.is_false(ItemSnipes.sameKey(MONKEY, { itemID = 15405, itemLevel = 31, itemSuffix = 596 }))
      assert.is_true(ItemSnipes.sameKey({ itemID = 1 }, { itemID = 1, itemLevel = 0, itemSuffix = 0 }))
    end)
  end)

  describe("the max", function()
    it("is the fixed price, a share of market value, or anything", function()
      assert.equal(450000, ItemSnipes.maxFor({ mode = "fixed", max = 450000 }, 580000))
      assert.equal(406000, ItemSnipes.maxFor({ mode = "percent", pct = 70 }, 580000))
      assert.equal(math.huge, ItemSnipes.maxFor({ mode = "any" }, nil))
    end)

    it("is unknown for a share of a market value that isn't there", function()
      assert.is_nil(ItemSnipes.maxFor({ mode = "percent", pct = 70 }, nil))
      assert.is_nil(ItemSnipes.maxFor({ mode = "percent", pct = 70 }, 0))
    end)

    it("takes a market value that isn't a number as missing", function()
      local pct = { mode = "percent", pct = 70 }
      assert.is_nil(ItemSnipes.maxFor(pct, math.huge))
      assert.is_nil(ItemSnipes.maxFor(pct, 0 / 0))
      assert.is_nil(ItemSnipes.defaultMax(math.huge))
      assert.equal("No market value", ItemSnipes.status({ on = true, bought = 0, mode = "percent", pct = 70 }, 0,
        0 / 0))
    end)

    it("starts the form at 80% of market value, whole silver from 1 gold up", function()
      assert.equal(73600, ItemSnipes.defaultMax(92000))
      assert.equal(464000, ItemSnipes.defaultMax(580049))
      assert.equal(79, ItemSnipes.defaultMax(99))
      assert.is_nil(ItemSnipes.defaultMax(nil))
    end)
  end)

  describe("finds", function()
    local listings = {
      { unit = 385000, count = 1, ownCount = 0, auctionID = 11 },
      { unit = 460000, count = 1, ownCount = 0, auctionID = 12 },
      { unit = 300000, count = 1, ownCount = 1, auctionID = 13 },
      { unit = 440000, count = 2, ownCount = 0, auctionID = 14 },
    }

    it("are the other sellers' listings at or under max, with how far under and the share of market", function()
      local finds = ItemSnipes.finds({ id = 3, mode = "fixed", max = 450000 }, listings, 580000)
      assert.same({
        { snipe = 3, auctionID = 11, price = 385000, count = 1, under = 65000, ofMarket = 66 },
        { snipe = 3, auctionID = 14, price = 440000, count = 2, under = 10000, ofMarket = 76 },
      }, finds)
    end)

    it("follow a share of market value", function()
      local finds = ItemSnipes.finds({ id = 3, mode = "percent", pct = 70 }, listings, 580000)
      assert.same({ { snipe = 3, auctionID = 11, price = 385000, count = 1, under = 21000, ofMarket = 66 } }, finds)
      assert.same({}, ItemSnipes.finds({ id = 3, mode = "percent", pct = 70 }, listings, math.huge))
      local any = ItemSnipes.finds({ id = 3, mode = "any" }, listings, 0 / 0)
      assert.is_nil(any[1].ofMarket)
    end)

    it("are only of the snipe's exact item key, by the listing's key or its link", function()
      local s = { id = 5, key = MONKEY, mode = "any" }
      local list = {
        { unit = 100, auctionID = 1, key = { itemID = 15405, itemLevel = 30, itemSuffix = 596 } },
        { unit = 100, auctionID = 2, key = { itemID = 15405, itemLevel = 30, itemSuffix = 590 } },
        { unit = 100, auctionID = 3, link = "|cff1eff00|Hitem:15405::::::596:12:60:::::|h[Cinch]|h|r" },
        { unit = 100, auctionID = 4, link = "|cff1eff00|Hitem:15405::::::-590:12:60:::::|h[Cinch]|h|r" },
        { unit = 100, auctionID = 5, link = "|cff1eff00|Hitem:15405::::::-596:12:60:::::|h[Cinch]|h|r" },
        { unit = 100, auctionID = 6 },
      }
      local ids = {}
      for i, f in ipairs(ItemSnipes.finds(s, list)) do ids[i] = f.auctionID end
      assert.same({ 1, 3, 5, 6 }, ids)
    end)

    it("offer no more than is left to buy", function()
      local finds = ItemSnipes.finds({ id = 3, mode = "any", n = 3, bought = 2 },
        { { unit = 10, count = 5, auctionID = 1 } })
      assert.equal(1, finds[1].count)
    end)

    it("are every listing for any price, without an under", function()
      local finds = ItemSnipes.finds({ id = 3, mode = "any" }, listings, nil)
      assert.equal(3, #finds)
      assert.is_nil(finds[1].under)
      assert.is_nil(finds[1].ofMarket)
    end)

    it("are none for a share of a missing market value", function()
      assert.same({}, ItemSnipes.finds({ id = 3, mode = "percent", pct = 80 }, listings, nil))
    end)

    it("are none once the snipe is done", function()
      assert.same({}, ItemSnipes.finds({ id = 3, mode = "any", n = 1, bought = 1 }, listings, 1))
    end)

    it("go best first: furthest under max, then lowest share of market, then cheapest", function()
      local list = {
        { snipe = 1, price = 900, under = 100, ofMarket = 90 },
        { snipe = 2, price = 500, under = 500, ofMarket = 50 },
        { snipe = 3, price = 800, ofMarket = 40 },
        { snipe = 4, price = 700, ofMarket = 70 },
        { snipe = 5, price = 600 },
        { snipe = 6, price = 400, under = 500, ofMarket = 60 },
      }
      ItemSnipes.sort(list)
      local order = {}
      for i, f in ipairs(list) do order[i] = f.snipe end
      assert.same({ 2, 6, 1, 3, 4, 5 }, order)
    end)
  end)

  describe("buy at most", function()
    it("makes a snipe done at the count; none means never done", function()
      local snipes = ItemSnipes.new({})
      local s = robe(snipes, { n = 2 })
      assert.same({ s, false }, { snipes:bought(s.id, 1000, 20) })
      assert.same({ s, true }, { snipes:bought(s.id, 1000, 30) })
      assert.same({ 2, 2000, 30 }, { s.bought, s.spent, s.last })
      local open = robe(snipes)
      for _ = 1, 5 do snipes:bought(open.id, 1, 1) end
      assert.is_false(ItemSnipes.done(open))
      assert.same({ nil, "missing" }, { snipes:bought(99, 1, 1) })
    end)

    it("shows in the status", function()
      assert.equal("Done", ItemSnipes.status({ on = true, n = 1, bought = 1 }, 0))
      assert.equal("Off", ItemSnipes.status({ on = false, bought = 0 }, 2))
      assert.equal("2 ready", ItemSnipes.status({ on = true, bought = 0 }, 2))
      assert.equal("Waiting", ItemSnipes.status({ on = true, bought = 0 }, 0))
      assert.equal("No market value", ItemSnipes.status({ on = true, bought = 0, mode = "percent", pct = 70 }, 0, nil))
    end)
  end)

  describe("checking in turn", function()
    it("goes round the ticked snipes that aren't done", function()
      local list = {
        { id = 1, on = true, bought = 0 },
        { id = 2, on = false, bought = 0 },
        { id = 3, on = true, bought = 1, n = 1 },
        { id = 4, on = true, bought = 0 },
      }
      assert.equal(1, ItemSnipes.nextToCheck(list).id)
      assert.equal(4, ItemSnipes.nextToCheck(list, 1).id)
      assert.equal(1, ItemSnipes.nextToCheck(list, 4).id)
      assert.equal(4, ItemSnipes.nextToCheck(list, 2).id)
      assert.is_nil(ItemSnipes.nextToCheck({ { id = 2, on = false, bought = 0 } }))
    end)
  end)
end)
