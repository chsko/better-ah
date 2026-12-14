local helper = require("spec.helper")

describe("VendorFlip (#492)", function()
  local VendorFlip = helper.load("BetterAH/Core/VendorFlip.lua").VendorFlip

  local function data()
    return { version = 1, chunks = {
      function(t) t[14047] = 400; t[273131] = 25000 end,
      function(t) t[2] = 0 end,
      function() error("bad chunk") end,
    } }
  end

  describe("vendor prices", function()
    it("reads the bundled list first, then the client's price", function()
      local v = VendorFlip.new({}, data())
      assert.same({ 400, "list" }, { v:priceOf(14047, 999) })
      assert.same({ 77, "client" }, { v:priceOf(5, 77) })
      assert.is_nil(v:priceOf(2, 0))
      assert.is_nil(v:priceOf(6))
    end)

    it("never goes above the game's own sell price, and 0 there means no merchant buys it (#522)", function()
      local v = VendorFlip.new({}, data())
      assert.same({ 380, "client" }, { v:priceOf(14047, 380) }, "Six Demon Bag: listed higher than it sells for")
      assert.same({ 400, "list" }, { v:priceOf(14047) }, "the list alone while the item isn't loaded")
      assert.is_nil(v:priceOf(14047, 0))
      assert.is_nil(v:priceOf(2, 50), "the list says no merchant buys it")
    end)

    it("works without a list or with a list of another version", function()
      assert.same({ 9, "client" }, { VendorFlip.new({}, nil):priceOf(14047, 9) })
      assert.same({ 9, "client" }, { VendorFlip.new({}, { version = 2, chunks = {} }):priceOf(14047, 9) })
    end)

    it("learns what merchants pay and skips an item once one paid less", function()
      local v = VendorFlip.new({}, data())
      assert.equal("new", v:status(273131, 25000))
      v:record(273131, 0)
      assert.equal("skipped", v:status(273131, 25000))
      v:record(14047, 400)
      assert.equal("proven", v:status(14047, 400))
      v:record("x", 5)
      v:record(1, -3)
      assert.is_nil(v.store.paid[1])
    end)
  end)

  describe("min profit %", function()
    it("defaults to 20 and takes a new value", function()
      local v = VendorFlip.new({})
      assert.equal(20, v:minPct())
      assert.is_true(v:setMinPct("35"))
      assert.equal(35, v:minPct())
      assert.is_false(v:setMinPct(-1))
      assert.is_false(v:setMinPct("abc"))
      assert.equal(35, v:minPct())
    end)
  end)

  describe("finds", function()
    local function priceOf(statuses)
      return function(id)
        local prices = { [1] = 100, [2] = 100, [3] = 1000, [4] = 50, [5] = 100 }
        return prices[id], statuses[id] or "new"
      end
    end

    it("keeps rows under vendor price by at least the min %, most % first", function()
      local rows = {
        { itemKey = { itemID = 1 }, minPrice = 80, totalQuantity = 3 }, -- +25%
        { itemKey = { itemID = 2 }, minPrice = 90 }, -- +11%
        { itemKey = { itemID = 3 }, minPrice = 500 }, -- +100%
        { itemKey = { itemID = 4 }, minPrice = 60 }, -- loss
        { itemKey = { itemID = 9 }, minPrice = 1 }, -- no vendor price
        { itemKey = { itemID = 5 }, minPrice = 10 }, -- skipped
        { minPrice = 1 },
      }
      local out = VendorFlip.finds(rows, priceOf({ [5] = "skipped" }), 20)
      assert.equal(2, #out)
      assert.same({ 3, 500, 1000, 500, 100 }, { out[1].id, out[1].price, out[1].vendor, out[1].profit, out[1].pct })
      assert.same({ 1, 20, 25, 3 }, { out[2].id, out[2].profit, out[2].pct, out[2].quantity })
    end)

    it("takes exactly the min % and nothing without a profit", function()
      local rows = { { itemKey = { itemID = 1 }, minPrice = 100 } }
      assert.equal(0, #VendorFlip.finds(rows, priceOf({}), 0))
      rows = { { itemKey = { itemID = 1 }, minPrice = 80 } }
      assert.equal(1, #VendorFlip.finds(rows, priceOf({}), 25))
      assert.equal(0, #VendorFlip.finds(nil, priceOf({}), 25))
    end)
  end)

  describe("stackables", function()
    local listings = { { unitPrice = 300, quantity = 2 }, { unitPrice = 200, quantity = 5 },
      { unitPrice = 350, quantity = 10 }, { unitPrice = 390, quantity = 4 } }

    it("counts the units that pay, cheapest first", function()
      -- vendor 400: 200 (+100%), 300 (+33%), 350 (+14%), 390 (+3%)
      assert.same({ 7, 1600, 300 }, { VendorFlip.unitsThatPay(listings, 400, 20) })
      assert.same({ 21, 6660, 390 }, { VendorFlip.unitsThatPay(listings, 400, 0) })
      assert.same({ 0, 0 }, { VendorFlip.unitsThatPay(listings, 150, 0) })
      assert.same({ 0, 0 }, { VendorFlip.unitsThatPay(listings, nil, 0) })
    end)

    it("prices a chosen quantity, cheapest first", function()
      assert.same({ 1300, 300 }, { VendorFlip.costOf(listings, 6) })
      assert.same({ 200, 200 }, { VendorFlip.costOf(listings, 1) })
      assert.is_nil(VendorFlip.costOf(listings, 22))
      assert.is_nil(VendorFlip.costOf(listings, 0))
    end)
  end)

  describe("flips held", function()
    it("keeps units bought, sells oldest first and learns the payout", function()
      local v = VendorFlip.new({}, data())
      v:bought(14047, 10, 200) -- 20 each
      v:bought(14047, 4, 120) -- 30 each
      assert.equal(14, v:held(14047))
      assert.equal(230, v:costHeld(14047, 11))
      assert.is_nil(v:costHeld(14047, 15))
      assert.same({ 4400 - 230, 230 }, { v:sold(14047, 11, 4400) })
      assert.equal(3, v:held(14047))
      assert.equal("proven", v:status(14047, 400))
      assert.is_nil(v:sold(14047, 4, 1600))
      assert.is_nil(v:sold(14047, 1, -5))
      assert.same({ 1200 - 90, 90 }, { v:sold(14047, 3, 1200) })
      assert.is_nil(v.store.held[14047])
    end)

    it("drops broken saved entries", function()
      local v = VendorFlip.new({ paid = { [1] = "x", [2] = 5, [6] = "7" }, held = { [3] = { { n = 0, t = 1 },
        { n = 2, t = 8 } }, [4] = "bad", [5] = { { n = 1 } } } })
      assert.same({ [2] = 5, [6] = 7 }, v.store.paid)
      assert.same({ [3] = 2 }, v:heldAll())
      assert.is_false(v.store.on)
    end)

    it("turns the sweep off once for a store saved by the first build, then keeps the player's tick", function()
      local v = VendorFlip.new({ on = true })
      assert.same({ false, 2 }, { v.store.on, v.store.v })
      v.store.on = true
      assert.is_true(VendorFlip.new(v.store).store.on)
    end)
  end)

  describe("rounding", function()
    it("loses no copper selling a lot one unit at a time", function()
      local v = VendorFlip.new({})
      v:bought(1, 3, 100)
      local cost = 0
      for _ = 1, 3 do
        local _, c = v:sold(1, 1, 50)
        cost = cost + c
      end
      assert.equal(100, cost)
    end)
  end)

  describe("valueOf and sellEach", function()
    it("gives finds the price and status, and selling the learned payout", function()
      local v = VendorFlip.new({}, data())
      v:record(273131, 0)
      local rows = { { itemKey = { itemID = 273131 }, minPrice = 5800 },
        { itemKey = { itemID = 14047 }, minPrice = 200 } }
      local out = VendorFlip.finds(rows, function(id) return v:valueOf(id) end, 20)
      assert.equal(1, #out)
      assert.equal(14047, out[1].id)
      assert.equal(0, v:sellEach(273131))
      assert.equal(400, v:sellEach(14047))
      assert.is_nil(v:valueOf(2, 50)) -- listed at 0: no merchant buys it, whatever the client says
    end)

    it("leaves out the player's own listings and keeps one find per item", function()
      local rows = { { itemKey = { itemID = 1, itemSuffix = 1 }, minPrice = 50 },
        { itemKey = { itemID = 1, itemSuffix = 2 }, minPrice = 40 },
        { itemKey = { itemID = 2 }, minPrice = 10, containsOwnerItem = true } }
      local out = VendorFlip.finds(rows, function() return 100, "new" end, 0)
      assert.equal(1, #out)
      assert.equal(40, out[1].price)
    end)
  end)

  describe("sell plan", function()
    it("sells only flips, whole stacks within what is held", function()
      local v = VendorFlip.new({}, data())
      v:bought(14047, 14, 280)
      v:bought(7, 1, 45)
      local bags = {
        { bag = 0, slot = 1, id = 14047, count = 10 },
        { bag = 0, slot = 2, id = 99, count = 1 }, -- not a flip
        { bag = 1, slot = 1, id = 14047, count = 20 }, -- would pass what is held
        { bag = 1, slot = 2, id = 14047, count = 4 },
        { bag = 1, slot = 3, id = 7, count = 1 },
      }
      local each = { [14047] = 400, [7] = 102, [99] = 5 }
      local plan = v:sellPlan(bags, function(id) return each[id] end)
      assert.equal(3, #plan.slots)
      assert.same({ 0, 1, 1, 2, 1, 3 }, { plan.slots[1].bag, plan.slots[1].slot, plan.slots[2].bag,
        plan.slots[2].slot, plan.slots[3].bag, plan.slots[3].slot })
      assert.same({ 14047, 14, 280, 5600, 5320 }, { plan.items[1].id, plan.items[1].n, plan.items[1].paid,
        plan.items[1].vendor, plan.items[1].profit })
      assert.same({ 15, 325, 5702, 5377 }, { plan.n, plan.paid, plan.vendor, plan.profit })
    end)

    it("is empty with nothing held", function()
      local plan = VendorFlip.new({}):sellPlan({ { bag = 0, slot = 1, id = 1, count = 1 } }, function() return 5 end)
      assert.same({ 0, 0 }, { #plan.slots, plan.n })
    end)
  end)
  it("can sell without learning the payout (#494: money not pinned to the item)", function()
    local v = VendorFlip.new({})
    v:bought(1, 2, 100)
    assert.equal(-100, (v:sold(1, 2, 0, false)))
    assert.equal(0, v:held(1))
    assert.equal("new", v:status(1, 50))
  end)
  it("adds up Vendor flip buys and sales per item for Results (#516)", function()
    local entries = {
      { t = 50, k = "buy", item = 14047, name = "Runecloth", n = 14, c = 2800, src = "Vendor flip" },
      { t = 60, k = "sale", item = 14047, name = "Runecloth", n = 14, c = 5600, src = "Vendor flip" },
      { t = 70, k = "buy", item = 10, name = "Hacking Cleaver", n = 1, c = 5500, src = "Vendor flip" },
      { t = 70, k = "buy", item = 10, name = "Hacking Cleaver", n = 1, c = 9000 }, -- not a flip
      { t = 10, k = "buy", item = 11, name = "Linen Robe", n = 1, c = 10, src = "Vendor flip" }, -- too old
    }
    local r = VendorFlip.results(entries, 40, function(id) if id == 10 then return 1 end return 0 end)
    assert.equal(2, #r.rows)
    assert.same({ "Hacking Cleaver", 1, 5500, 0, 1, 5500, 0 }, { r.rows[1].name, r.rows[1].n, r.rows[1].spent,
      r.rows[1].sales, r.rows[1].heldN, r.rows[1].held, r.rows[1].earned })
    assert.same({ 2800, 5600, 2800 }, { r.rows[2].spent, r.rows[2].sales, r.rows[2].earned })
    assert.same({ 8300, 5600, 5500, 2800 }, { r.total.spent, r.total.sales, r.total.held, r.total.earned })
  end)

  it("counts a flip sold on the auction house as sold in Results (#523)", function()
    local entries = {
      { t = 50, k = "sale", name = "Blinding Powder", n = 72, c = 9000, cut = 400 }, -- not a flip
      { t = 60, k = "buy", item = 5530, name = "Blinding Powder", n = 72, c = 7920, src = "Vendor flip" },
      -- Marked by LedgerAPI:flipSold: all 72 were flips.
      { t = 90, k = "sale", name = "Blinding Powder", n = 72, c = 9329, cut = 466, flip = 5530, fn = 72 },
    }
    local r = VendorFlip.results(entries, 0, function() return 72 end)
    assert.same({ 72, 8863, 0, 0, 943 }, { r.rows[1].sold, r.rows[1].sales, r.rows[1].heldN, r.rows[1].held,
      r.rows[1].earned })
  end)

  it("counts in Results only what the period bought, held at its average cost (#516)", function()
    local entries = {
      { t = 10, k = "buy", item = 5, name = "Belt", n = 2, c = 1000, src = "Vendor flip" }, -- before the period
      { t = 50, k = "buy", item = 5, name = "Belt", n = 2, c = 3000, src = "Vendor flip" },
      { t = 60, k = "sale", item = 5, name = "Belt", n = 3, c = 6000, src = "Vendor flip" },
      { t = 60, k = "sale", item = 6, name = "Cloak", n = 1, c = 900, src = "Vendor flip" }, -- bought before
    }
    local r = VendorFlip.results(entries, 40, function() return 1 end)
    assert.equal(1, #r.rows, "a sale with no buy in the period isn't income")
    -- 3 sold but only 2 bought in the period: 2 of the 3 sales count; nothing of the period's buys is left.
    assert.same({ 2, 3000, 2, 4000, 0, 0, 1000 }, { r.rows[1].n, r.rows[1].spent, r.rows[1].sold, r.rows[1].sales,
      r.rows[1].heldN, r.rows[1].held, r.rows[1].earned })
    local held = VendorFlip.results({ entries[2] }, 40, function() return 5 end)
    assert.same({ 2, 3000 }, { held.rows[1].heldN, held.rows[1].held }, "never more held than bought")
  end)
end)
