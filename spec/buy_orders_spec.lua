local helper = require("spec.helper")

describe("BuyOrders", function()
  local BuyOrders = helper.load("BetterAH/Core/BuyOrders.lua").BuyOrders

  -- Up to 200 Swiftthistle at 5s 50c each or less, 10g at most: the spec's motivating order.
  local function swiftthistle(orders, f)
    f = f or {}
    return orders:add({ name = f.name or "Swiftthistle", item = 2452, max = f.max or 550, n = f.n or 200,
      budget = f.budget or 100000, t = 10 })
  end

  describe("the store", function()
    it("adds an order with its limits, ticked, nothing bought yet", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders)
      assert.same({ id = 1, name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000, on = true,
        bought = 0, spent = 0, t = 10 }, o)
      assert.equal(o, orders:get(1))
      assert.same({ o }, orders:list())
    end)

    it("takes the bare name out of an item link", function()
      local o = swiftthistle(BuyOrders.new({}), { name = "|cffffffff|Hitem:2452::::::::60|h[Swiftthistle]|h|r" })
      assert.equal("Swiftthistle", o.name)
    end)

    it("says what is wrong instead of adding a broken order", function()
      local orders = BuyOrders.new({})
      assert.same({ nil, "item" }, { orders:add({ name = "", item = 2452, max = 1, n = 1, budget = 1 }) })
      assert.same({ nil, "item" }, { orders:add({ name = "Swiftthistle", max = 1, n = 1, budget = 1 }) })
      assert.same({ nil, "max" }, { orders:add({ name = "Swiftthistle", item = 2452, max = 0, n = 1, budget = 1 }) })
      assert.same({ nil, "quantity" },
        { orders:add({ name = "Swiftthistle", item = 2452, max = 1, n = 0, budget = 1 }) })
      assert.same({ nil, "budget" }, { orders:add({ name = "Swiftthistle", item = 2452, max = 5, n = 1, budget = 4 }) },
        "a budget that can't buy one unit at max")
      assert.same({}, orders:list())
    end)

    it("edits limits and keeps progress; a refused edit changes nothing", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders)
      orders:bought(o.id, 10, 5100, 20)
      assert.equal(o, orders:update(o.id, { max = 600, n = 300 }))
      assert.same({ 600, 300, 10, 5100 }, { o.max, o.n, o.bought, o.spent })
      assert.same({ nil, "max" }, { orders:update(o.id, { max = -1 }) })
      assert.equal(600, o.max)
      assert.same({ nil, "missing" }, { orders:update(99, { max = 1 }) })
    end)

    it("ticks, removes and renews", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders)
      orders:tick(o.id, false)
      assert.is_false(o.on)
      orders:bought(o.id, 200, 100000, 20)
      orders:renew(o.id)
      assert.same({ 0, 0, true }, { o.bought, o.spent, o.on })
      assert.is_nil(o.first)
      assert.is_true(orders:remove(o.id))
      assert.is_false(orders:remove(o.id))
      assert.same({}, orders:list())
    end)

    it("drops broken entries from the saved variables and keeps ids unique", function()
      local store = { list = { { id = 4, name = "Kingsblood", item = 3356, max = 2000, n = 80, budget = 160000,
        bought = 0, spent = 0, on = true }, "junk", { id = "x" } }, nextId = 2 }
      local orders = BuyOrders.new(store)
      assert.equal(1, #orders:list())
      assert.equal(5, swiftthistle(orders).id)
      assert.same({}, BuyOrders.new({ list = "broken" }):list())
    end)

    it("drops saved orders with broken limits or a repeated id", function()
      local good = { id = 1, name = "Kingsblood", item = 3356, max = 2000, n = 80, budget = 160000 }
      local orders = BuyOrders.new({ list = { good,
        { id = 1, name = "Copy", item = 1, max = 1, n = 1, budget = 1 },
        { id = 2, name = "Nan", item = 1, max = 0 / 0, n = 1, budget = 1 },
        { id = 3, name = "Huge", item = 1, max = math.huge, n = 1, budget = math.huge },
        { id = 4, name = "Zero", item = 1, max = 0, n = 1, budget = 1 } }, nextId = 9 })
      assert.same({ good }, orders:list())
      assert.same({ 0, 0, true }, { good.bought, good.spent, good.on })
      assert.equal(9, swiftthistle(orders).id, "a bigger saved nextId is kept")
    end)

    it("refuses changing the item once something was bought, and other bad edits", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders)
      assert.equal(o, orders:update(o.id, { item = 3356, name = "Kingsblood" }), "nothing bought yet")
      orders:bought(o.id, 1, 500, 1)
      assert.same({ nil, "item" }, { orders:update(o.id, { item = 2452, name = "Swiftthistle" }) })
      assert.same({ nil, "budget" }, { orders:update(o.id, { budget = 10 }) })
      assert.same({ nil, "item" }, { orders:update(o.id, nil) })
      assert.same({ nil, "item" }, { orders:add(nil) })
    end)

    it("links and unlinks an investment", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders)
      orders:link(o.id, 7)
      assert.equal(7, o.investment)
      orders:link(o.id, nil)
      assert.is_nil(o.investment)
    end)
  end)

  describe("progress", function()
    it("records buys and becomes filled at the quantity", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders, { n = 100 })
      local _, filled = orders:bought(o.id, 60, 31200, 20)
      assert.is_false(filled)
      _, filled = orders:bought(o.id, 40, 21600, 30)
      assert.is_true(filled)
      assert.same({ 100, 52800, 20, 30 }, { o.bought, o.spent, o.first, o.last })
      assert.is_true(BuyOrders.filled(o))
      assert.equal(528, BuyOrders.average(o))
    end)

    it("is filled once less than one unit at max is left of the budget", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders, { budget = 1000 })
      orders:bought(o.id, 1, 500, 20)
      assert.same({ 199, 500 }, { BuyOrders.left(o) })
      assert.is_true(BuyOrders.filled(o), "500c left can't buy one at 550c")
    end)

    it("refuses a buy of nothing", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders)
      assert.same({ nil, "quantity" }, { orders:bought(o.id, 0, 0, 1) })
      assert.same({ nil, "missing" }, { orders:bought(99, 1, 1, 1) })
    end)

    it("names a status", function()
      local orders = BuyOrders.new({})
      local o = swiftthistle(orders)
      assert.equal("Waiting", BuyOrders.status(o))
      assert.equal("40 ready", BuyOrders.status(o, 40))
      orders:tick(o.id, false)
      assert.equal("Off", BuyOrders.status(o, 40))
      orders:bought(o.id, 200, 100000, 1)
      assert.equal("Filled", BuyOrders.status(o, 40))
    end)

    it("says which limit stops the order first", function()
      local o = swiftthistle(BuyOrders.new({}))
      assert.same({ "budget", 181 }, { BuyOrders.limitHint(o) })
      o.budget = 200000
      assert.same({ "quantity", 200 }, { BuyOrders.limitHint(o) })
    end)
  end)

  describe("nextToCheck", function()
    it("takes the ticked, unfilled orders in turn, starting over after the last", function()
      local orders = BuyOrders.new({})
      local a = swiftthistle(orders)
      local b = swiftthistle(orders, { name = "Kingsblood" })
      local c = swiftthistle(orders, { name = "Dreamfoil" })
      orders:tick(b.id, false)
      local list = orders:list()
      assert.equal(a, BuyOrders.nextToCheck(list, nil))
      assert.equal(c, BuyOrders.nextToCheck(list, a.id))
      assert.equal(a, BuyOrders.nextToCheck(list, c.id))
      assert.equal(a, BuyOrders.nextToCheck(list, 99), "a deleted order starts from the top")
      orders:bought(a.id, 200, 100000, 1)
      assert.equal(c, BuyOrders.nextToCheck(list, c.id), "the only one left comes round again")
      orders:tick(c.id, false)
      assert.is_nil(BuyOrders.nextToCheck(list, c.id))
    end)
  end)

  describe("plan", function()
    local o
    before_each(function() o = swiftthistle(BuyOrders.new({})) end)

    it("takes every unit at or under max, cheapest first", function()
      local listings = { { unit = 540, count = 10 }, { unit = 510, count = 30 }, { unit = 560, count = 99 } }
      local p = BuyOrders.plan(o, listings, 10000000, 0)
      assert.same({ n = 40, low = 510, high = 540, total = 30 * 510 + 10 * 540 }, p)
    end)

    it("skips my own listings", function()
      local listings = { { unit = 500, count = 20, ownCount = 20 }, { unit = 520, count = 10, ownCount = 4 } }
      local p = BuyOrders.plan(o, listings, 10000000, 0)
      assert.same({ n = 6, low = 520, high = 520, total = 3120 }, p)
    end)

    it("stops at the quantity left", function()
      o.bought = 190
      assert.same({ n = 10, low = 500, high = 500, total = 5000 },
        BuyOrders.plan(o, { { unit = 500, count = 50 } }, 10000000, 0))
    end)

    it("stops at the budget left, partway into a row", function()
      o.spent = 99000 -- 1000c left
      assert.same({ n = 2, low = 500, high = 500, total = 1000 },
        BuyOrders.plan(o, { { unit = 500, count = 50 } }, 10000000, 0))
    end)

    it("never goes under the gold to keep", function()
      assert.same({ n = 3, low = 500, high = 500, total = 1500 },
        BuyOrders.plan(o, { { unit = 500, count = 50 } }, 51900, 50000))
      assert.is_nil(BuyOrders.plan(o, { { unit = 500, count = 50 } }, 50400, 50000))
      assert.is_nil(BuyOrders.plan(o, { { unit = 500, count = 50 } }, 40000, 50000))
    end)

    it("has nothing to buy when every listing is over max, the order is off or filled", function()
      assert.is_nil(BuyOrders.plan(o, { { unit = 551, count = 50 } }, 10000000, 0))
      assert.is_nil(BuyOrders.plan(o, {}, 10000000, 0))
      assert.is_nil(BuyOrders.plan(o, nil, 10000000, 0))
      o.on = false
      assert.is_nil(BuyOrders.plan(o, { { unit = 500, count = 50 } }, 10000000, 0))
      o.on, o.bought = true, 200
      assert.is_nil(BuyOrders.plan(o, { { unit = 500, count = 50 } }, 10000000, 0))
    end)

    it("leaves out an own row that is cheapest, even unsorted", function()
      local listings = { { unit = 530, count = 5 }, { unit = 500, count = 10, ownCount = 10 } }
      assert.same({ n = 5, low = 530, high = 530, total = 2650 }, BuyOrders.plan(o, listings, 10000000, 0))
    end)

    it("stops exactly at a row edge when the budget runs out there", function()
      o.spent = 100000 - 5000
      local listings = { { unit = 500, count = 10 }, { unit = 510, count = 10 } }
      assert.same({ n = 10, low = 500, high = 500, total = 5000 }, BuyOrders.plan(o, listings, 10000000, 0))
    end)

    it("ignores broken listing rows", function()
      assert.same({ n = 5, low = 500, high = 500, total = 2500 },
        BuyOrders.plan(o, { "junk", { unit = 500 }, { count = 3 }, { unit = 500, count = 5 } }, 10000000, 0))
    end)

    it("confirms only a quote of exactly the plan's total", function()
      local p = { n = 40, low = 510, high = 540, total = 20700 }
      assert.is_true(BuyOrders.quoteOk(p, 20700))
      assert.is_false(BuyOrders.quoteOk(p, 20701), "dearer: a unit past the plan, maybe over max")
      -- The planned rows sold; 20 at 1s and 20 at 6s took their place: cheaper in all, but 20 are over max.
      assert.is_false(BuyOrders.quoteOk(p, 20 * 100 + 20 * 600))
      assert.is_false(BuyOrders.quoteOk(p, nil))
      assert.is_false(BuyOrders.quoteOk(nil, 1))
    end)
  end)
end)
