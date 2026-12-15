local helper = require("spec.helper")

describe("VendorFlipView (#493)", function()
  local ns = {}
  for _, f in ipairs({ "BetterAH/Core/Money.lua", "BetterAH/Core/SnipeQueue.lua", "BetterAH/Core/VendorFlip.lua",
    "BetterAH/UI/VendorFlipView.lua" }) do
    helper.load(f, ns)
  end
  local View, VendorFlip, SnipeQueue = ns.VendorFlipView, ns.VendorFlip, ns.SnipeQueue

  local names = { [14047] = "Runecloth", [10] = "Guardian Gloves", [11] = "Linen Robe" }
  local function view(store)
    local env = {
      GetServerTime = function() return 1000 end,
      GetTime = function() return 50 end,
      -- The game's own sell price (field 11), which decides (#522): as the list here.
      C_Item = { GetItemNameByID = function(id) return names[id] end, GetItemInfo = function(id)
        local sell = ({ [14047] = 400, [10] = 10200, [11] = 22 })[id]
        if not sell then return nil end
        return names[id], nil, nil, nil, nil, nil, nil, nil, nil, nil, sell
      end },
    }
    local data = { version = 1, chunks = { function(t) t[14047] = 400; t[10] = 10200; t[11] = 22 end } }
    local addon = { vendorFlip = VendorFlip.new(store or { on = true, v = 2, minPct = 20 }, data) }
    local v = View.new({ env = env, model = {} }, addon)
    v.running, v.run = true, {}
    return v
  end

  local rows = {
    { itemKey = { itemID = 14047 }, minPrice = 200, totalQuantity = 30 },
    { itemKey = { itemID = 10, itemLevel = 40 }, minPrice = 4500, totalQuantity = 1 },
    { itemKey = { itemID = 11 }, minPrice = 20 }, -- +10%: under 20%
  }

  it("keeps a sweep's finds and replaces them on the group's next sweep", function()
    local v = view()
    v:swept(1, rows, 3)
    local shown = v:rowsShown()
    assert.equal(2, #shown)
    assert.same({ 10, "Guardian Gloves" }, { shown[1].id, shown[1].name }) -- +126%
    assert.equal(14047, shown[2].id)
    assert.same({ 3, 1 }, { #rows, v.sweeps[1].finds > 0 and 1 or 0 })
    v:swept(1, { rows[1] }, 1)
    assert.equal(1, #v:rowsShown())
  end)

  it("offers a find not read yet that can't be bought before a read", function()
    local v = view()
    v:swept(1, { rows[2] }, 1)
    local finds = v:engineFinds()
    assert.equal(1, #finds)
    assert.is_true(finds[1].unread)
    assert.is_false(v:engineFresh(finds[1]))
    assert.equal(10200 - 4500, finds[1].profit)
  end)

  it("reads a stackable: units that pay, a chosen quantity and what it costs", function()
    local v = view()
    v:swept(1, { rows[1] }, 1)
    local c = v.candidates["14047:0:0"]
    v:read("14047:0:0", c, { { unit = 200, count = 10, ownCount = 0 }, { unit = 300, count = 6, ownCount = 2 },
      { unit = 390, count = 50, ownCount = 0 } })
    local f = v:engineFinds()[1]
    assert.same({ 14, 3200 }, { f.n, f.price }) -- 10 at 2s + 4 at 3s (2 of them are yours)
    assert.equal(400 * 14 - 3200, f.profit)
    local card = v:engineCard(f)
    assert.same({ 14, 14 }, { card.qty.n, card.qty.max })
    assert.equal("Buy 14 for " .. ns.Money.format(3200), card.buy)
    assert.matches("(" .. ns.Money.format(400) .. " each)", card.lines[2], 1, true) -- #530
    v:engineSetQty(f, 5)
    local five = v:engineFinds()[1]
    assert.same({ 5, 1000 }, { five.n, five.price })
    assert.same({ false }, { (v:engineStill(f)) })
    assert.is_true(v:engineStill(five))
    v:engineSetQty(five, 99)
    assert.equal(14, v:engineFinds()[1].n)
  end)

  it("reads single items: one find per auction that pays, the player's own left out", function()
    local v = view()
    v:swept(1, { rows[2] }, 1)
    local k = "10:40:0"
    v:read(k, v.candidates[k], { { unit = 4500, count = 1, ownCount = 0, auctionID = 7 },
      { unit = 5000, count = 1, ownCount = 1, auctionID = 8 },
      { unit = 9900, count = 1, ownCount = 0, auctionID = 9 } })
    local finds = v:engineFinds()
    assert.equal(1, #finds)
    assert.same({ "vendor:a:7", 4500 }, { finds[1].id, finds[1].price })
    v:dropAuction(k, 7)
    assert.is_true(v.dropped[k])
    assert.equal(0, #v:engineFinds())
  end)

  it("drops a read that finds nothing paying, and a pass", function()
    local v = view()
    v:swept(1, rows, 1)
    v:read("14047:0:0", v.candidates["14047:0:0"], { { unit = 390, count = 5, ownCount = 0 } })
    assert.is_true(v.dropped["14047:0:0"])
    local f = v:engineFinds()[1]
    v:enginePass(f)
    assert.equal(0, #v:engineFinds())
  end)

  it("books a buy as flips held", function()
    local v = view()
    v:booked({ id = 14047, name = "Runecloth", vendor = 400 }, 14, 3200)
    assert.equal(14, v:flip():held(14047))
  end)

  it("has one rule per class group while ticked, counted once on the tab", function()
    local v = view()
    local rules = v:engineRules()
    assert.equal(#View.GROUPS, #rules)
    assert.is_falsy(rules[1].watch)
    assert.is_true(rules[2].watch)
    v:flip().store.on = false
    assert.equal(0, #v:engineRules())
    assert.same({ searchString = "", filters = {}, itemClassFilters = { { classID = 2 } },
      sorts = View.PRICE_SORT }, View.query(View.GROUPS[1]))
    assert.same({ { classID = 4, subClassID = 1 } }, View.query(View.GROUPS[2]).itemClassFilters)
    assert.equal(8, #View.GROUPS[8].filters)
  end)

  it("weighs and prices vendor finds in SnipeQueue", function()
    assert.equal(1, SnipeQueue.weight({ kind = "vendor", profit = 0 }))
    assert.equal(500, SnipeQueue.weight({ kind = "vendor", profit = 500 }))
    assert.equal(400 * 14 - 3200, SnipeQueue.profitOf({ kind = "vendor", vendor = 400, price = 3200, count = 14 }))
    assert.equal(-5, SnipeQueue.profitOf({ kind = "vendor", vendor = 5, price = 10 }))
    assert.equal(0, SnipeQueue.profitOf({ kind = "vendor", price = 10 }))
  end)
  it("counts units that pay at today's min %, and a new quantity or cost is a new find", function()
    local v = view()
    v:swept(1, { rows[1] }, 1)
    v:read("14047:0:0", v.candidates["14047:0:0"], { { unit = 200, count = 10, ownCount = 0 },
      { unit = 330, count = 4, ownCount = 0 } })
    local f = v:engineFinds()[1]
    assert.equal(14, f.n)
    v:flip():setMinPct(50)
    local g = v:engineFinds()[1]
    assert.same({ 10, 2000 }, { g.n, g.price }) -- 3s30 is only +21%
    assert.are_not.equal(f.id, g.id)
  end)

  it("cancels a quote still out on Stop, and one that answers after Stop", function()
    local cancels, quoted = 0, nil
    local v = view()
    v.addon.browseAPI = {
      blocked = function() return nil end,
      cancelCommodity = function() cancels = cancels + 1 end,
      quoteCommodity = function(_, _, _, cb) quoted = cb end,
      confirmCommodity = function() error("must not buy after Stop") end,
    }
    v:swept(1, { rows[1] }, 1)
    v:read("14047:0:0", v.candidates["14047:0:0"], { { unit = 200, count = 10, ownCount = 0 } })
    v:engineBuy(v:engineFinds()[1], "a click")
    assert.is_true(v:engineBusy())
    v:engineEnd()
    assert.equal(1, cancels)
    assert.is_false(v:engineBusy())
    quoted(200, 2000)
    assert.equal(2, cancels)
  end)

  it("lets a new sweep offer a dropped item again, but not a passed one", function()
    local v = view()
    v:swept(1, rows, 1)
    v:read("14047:0:0", v.candidates["14047:0:0"], { { unit = 390, count = 5, ownCount = 0 } })
    v:enginePass({ ref = v.candidates["10:40:0"], name = "Guardian Gloves" })
    v:swept(1, rows, 1)
    assert.is_nil(v.dropped["14047:0:0"])
    assert.is_true(v.dropped["10:40:0"])
  end)

  it("never buys a single item at vendor price, even at a min of 0%", function()
    local v = view()
    v:flip():setMinPct(0)
    v:swept(1, { rows[2] }, 1)
    v:read("10:40:0", v.candidates["10:40:0"], { { unit = 10200, count = 1, ownCount = 0, auctionID = 7 } })
    assert.equal(0, #v:engineFinds())
  end)
  it("buys only as many units of a stack as fit Max per buy (#511)", function()
    local v = view()
    local old = ns.SnipeView
    ns.SnipeView = { settings = function() return { maxBuy = 2500 } end }
    v:swept(1, { rows[1] }, 1)
    v:read("14047:0:0", v.candidates["14047:0:0"], { { unit = 200, count = 10, ownCount = 0 },
      { unit = 300, count = 4, ownCount = 0 } })
    local f = v:engineFinds()[1]
    assert.same({ 11, 2300 }, { f.n, f.price })
    assert.equal(11, v:engineCard(f).qty.max)
    ns.SnipeView = old
  end)

  it("goes by the game's own sell price, and skips an item the game hasn't loaded (#522)", function()
    local v = view()
    local asked = {}
    v.env.C_Item.RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end
    -- 777: on the list at 50s but not loaded; 10: the game pays 1g 2s whatever the list says.
    v:flip().data = nil
    assert.is_nil(v:valueOf(777))
    assert.same({ 777 }, asked)
    assert.equal(10200, (v:valueOf(10)))
  end)
end)
