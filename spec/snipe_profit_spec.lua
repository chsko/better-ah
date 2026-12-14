local helper = require("spec.helper")

describe("SnipeProfit", function()
  local ns = helper.load("BetterAH/Core/Purchases.lua")
  local SnipeProfit = helper.load("BetterAH/Core/SnipeProfit.lua", ns).SnipeProfit
  local armor = { name = "Armor", min = 21, max = 25, profit = "2g", worth = 12000 }

  it("stamps a sniped green with its target, band and price", function()
    local sp = SnipeProfit.new({})
    assert.is_true(sp:bought(4251, "item:4251:0:0:0:0:0:-34", 8500, 100, armor))
    local g = sp.store.greens[1]
    assert.same({ t = 100, item = 4251, s = -34, c = 8500,
      target = { name = "Armor", min = 21, max = 25, profit = "2g", worth = 12000 } }, g)
  end)

  it("keeps its own copy of the target, so editing the target later doesn't move the green", function()
    local sp = SnipeProfit.new({})
    local target = { name = "Armor", min = 21, max = 25 }
    sp:bought(4251, nil, 8500, 100, target)
    target.name, target.min = "Weapons", 26
    assert.same("Armor", sp.store.greens[1].target.name)
    assert.same(21, sp.store.greens[1].target.min)
  end)

  it("refuses a buy with no item or no price", function()
    local sp = SnipeProfit.new({})
    assert.is_false(sp:bought(nil, nil, 100, 1, armor))
    assert.is_false(sp:bought(4251, nil, 0, 1, armor))
    assert.same({}, sp.store.greens)
  end)

  it("gives a disenchant's mats to the oldest green of that item and suffix not yet disenchanted", function()
    local sp = SnipeProfit.new({})
    sp:bought(4251, "item:4251:0:0:0:0:0:-34", 8000, 100, armor)
    sp:bought(4251, "item:4251:0:0:0:0:0:-12", 7000, 110, armor)
    sp:bought(4251, "item:4251:0:0:0:0:0:-12", 7500, 120, armor)
    local g = sp:disenchanted(4251, -12, "Regrin-Forever", 200, { [10940] = 3 })
    assert.equal(sp.store.greens[2], g)
    assert.same({ t = 200, char = "Regrin-Forever", mats = { [10940] = 3 } }, g.de)
    local g2 = sp:disenchanted(4251, -12, "Regrin-Forever", 210, { [10940] = 2 })
    assert.equal(sp.store.greens[3], g2)
  end)

  it("pairs a disenchant and a green when either suffix is unknown", function()
    local sp = SnipeProfit.new({})
    sp:bought(4251, "item:4251:0:0:0:0:0:-34", 8000, 100, armor)
    sp:bought(4251, nil, 7000, 110, armor)
    local g = sp:disenchanted(4251, -12, "Alt-Forever", 200, { [10940] = 4 })
    assert.equal(sp.store.greens[2], g, "a green bought without a suffix takes any")
    local g2 = sp:disenchanted(4251, nil, "Alt-Forever", 210, { [10940] = 4 })
    assert.equal(sp.store.greens[1], g2, "no suffix known: the oldest green of the item")
    local g3 = sp:disenchanted(4251, -34, "Alt-Forever", 220, { [10940] = 4 })
    assert.is_nil(g3.target, "both sniped greens are used up, so this one was not sniped")
  end)

  it("never gives a disenchant to a green of another known suffix", function()
    local sp = SnipeProfit.new({})
    sp:bought(4251, "item:4251:0:0:0:0:0:-34", 8000, 100, armor)
    local g = sp:disenchanted(4251, -12, "Alt-Forever", 200, { [10940] = 4 }, 3000)
    assert.is_nil(g.target, "the -34 green is another item, still waiting")
    assert.equal(3000, g.c)
    assert.is_nil(sp.store.greens[1].de)
  end)

  it("adds a disenchant no sniped green matches as Not sniped, at the price the caller knows", function()
    local sp = SnipeProfit.new({})
    local g = sp:disenchanted(9999, nil, "Alt-Forever", 200, { [10940] = 2 }, 4200)
    assert.same({ t = 200, item = 9999, c = 4200,
      de = { t = 200, char = "Alt-Forever", mats = { [10940] = 2 } } }, g)
    local g2 = sp:disenchanted(9998, nil, "Alt-Forever", 210, { [10940] = 1 })
    assert.equal(0, g2.c, "no known price counts as nothing spent")
  end)

  it("drops mats with no count and refuses a disenchant with none", function()
    local sp = SnipeProfit.new({})
    assert.is_nil(sp:disenchanted(4251, nil, "A", 200, {}))
    assert.is_nil(sp:disenchanted(4251, nil, "A", 200, { [10940] = 0 }))
    assert.is_nil(sp:disenchanted(nil, nil, "A", 200, { [10940] = 1 }))
    local g = sp:disenchanted(4251, nil, "A", 200, { [10940] = 2, [10938] = 0 })
    assert.same({ [10940] = 2 }, g.de.mats)
  end)

  it("lets go of greens older than MAX_DAYS and keeps at most MAX_GREENS", function()
    local sp = SnipeProfit.new({})
    local day = 86400
    sp:bought(1, nil, 100, 0, armor)
    sp:bought(2, nil, 100, 10 * day, armor)
    sp:prune((SnipeProfit.MAX_DAYS + 5) * day)
    assert.equal(1, #sp.store.greens)
    assert.equal(2, sp.store.greens[1].item)

    local old = SnipeProfit.MAX_GREENS
    SnipeProfit.MAX_GREENS = 2
    sp:bought(3, nil, 100, 11 * day, armor)
    sp:bought(4, nil, 100, 12 * day, armor)
    SnipeProfit.MAX_GREENS = old
    assert.same({ 3, 4 }, { sp.store.greens[1].item, sp.store.greens[2].item })
  end)

  it("starts a broken store over", function()
    local sp = SnipeProfit.new({ greens = "nope" })
    assert.same({}, sp.store.greens)
    assert.same({}, SnipeProfit.new(nil).store.greens)
  end)
end)

describe("SnipeProfit:results (#257)", function()
  local ns = helper.load("BetterAH/Core/Purchases.lua")
  helper.load("BetterAH/Core/Disenchant.lua", ns)
  local SnipeProfit = helper.load("BetterAH/Core/SnipeProfit.lua", ns).SnipeProfit
  local DUST, ESSENCE = 10940, 10998
  local armor = { name = "Armor", min = 21, max = 25, profit = "2g", worth = 12000 }
  local weapons = { name = "Weapons", min = 21, max = 25, profit = "1g", worth = 15000 }
  local function sale(t, item, n, c, cut, nameOnly)
    return { k = "sale", t = t, item = not nameOnly and item or nil,
      name = nameOnly and ns.Disenchant.BY_ID[item].name or "x", n = n, c = c, cut = cut or 0 }
  end
  local function none() return nil end
  local function rowOf(r, name)
    for _, row in ipairs(r.rows) do if row.name == name then return row end end
  end

  it("credits a mat sale to the disenchant that gave the mats", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 4 })
    local r = sp:results(0, { sale(30, DUST, 4, 8000, 400) }, none)
    local row = r.rows[1]
    assert.same({ "Armor", 21, 25, "2g" }, { row.name, row.min, row.max, row.targetProfit })
    assert.same({ 1, 1, 5000, 7600, 0, 2600 }, { row.greens, row.disenchanted, row.spent, row.earned,
      row.unsold, row.profit })
    assert.same({ got = 4, sold = 4, used = 0, held = 0, earned = 7600, unsold = 0, usedValue = 0 }, row.mats[DUST])
  end)

  it("splits one sale over several disenchants, oldest first", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:bought(2, nil, 6000, 11, weapons)
    sp:disenchanted(2, nil, "A", 20, { [DUST] = 3 })
    sp:disenchanted(1, nil, "A", 21, { [DUST] = 3 })
    local r = sp:results(0, { sale(30, DUST, 4, 4000) }, none)
    assert.equal(3000, rowOf(r, "Weapons").earned, "disenchanted first, sold first")
    assert.equal(1000, rowOf(r, "Armor").earned)
    assert.same({ got = 3, sold = 1, used = 0, held = 2, earned = 1000, unsold = 0,
      usedValue = 0 }, rowOf(r, "Armor").mats[DUST])
  end)

  it("values mats not sold yet at what the caller says a unit brings", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 5, [ESSENCE] = 1 })
    local r = sp:results(0, { sale(30, DUST, 2, 2000) }, function(id) return id == DUST and 900 or nil end)
    local row = r.rows[1]
    assert.equal(2000, row.earned)
    assert.equal(2700, row.unsold, "3 dust at 9s; the essence has no value known")
    assert.equal(-300, row.profit)
  end)

  it("ignores sales made before the disenchant and units sold beyond what was disenchanted", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 2 })
    local r = sp:results(0, { sale(15, DUST, 10, 10000), sale(30, DUST, 5, 5000) }, none)
    assert.equal(2000, r.rows[1].earned, "2 of the 5 later units, at 10s each")
  end)

  it("matches a sale known only by its mail name", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 2 })
    local r = sp:results(0, { sale(30, DUST, 2, 3000, 150, true), { k = "buy", t = 31, item = DUST, n = 2, c = 99 } },
      none)
    assert.equal(2850, r.rows[1].earned)
  end)

  it("counts greens not disenchanted yet as spent and waiting, at the worth the sniper saw", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:bought(1, nil, 6000, 11, armor)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 2 })
    local row = sp:results(0, {}, none).rows[1]
    assert.same({ 2, 1, 11000 }, { row.greens, row.disenchanted, row.spent })
    assert.same({ n = 1, worth = 12000 }, row.waiting)
    assert.equal(-11000, row.profit, "the waiting worth is a guess and stays out of the profit")
  end)

  it("counts only greens bought since from, but matches sales over every green", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:bought(1, nil, 6000, 100, armor)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 2 })
    sp:disenchanted(1, nil, "A", 110, { [DUST] = 2 })
    local r = sp:results(50, { sale(120, DUST, 3, 3000) }, none)
    local row = r.rows[1]
    assert.same({ 1, 6000, 1000 }, { row.greens, row.spent, row.earned },
      "the older green's dust sold first, and it is outside the period")
  end)

  it("keeps a row per target and band, Not sniped last, and a total", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, { name = "Armor", min = 26, max = 30 })
    sp:bought(2, nil, 4000, 11, armor)
    sp:bought(3, nil, 3000, 12, weapons)
    sp:disenchanted(9, nil, "A", 20, { [DUST] = 1 }, 2500)
    local r = sp:results(0, { sale(30, DUST, 1, 1000) }, none)
    local names = {}
    for _, row in ipairs(r.rows) do names[#names + 1] = row.name .. " " .. tostring(row.min) end
    assert.same({ "Armor 21", "Armor 26", "Weapons 21", "Not sniped nil" }, names)
    local other = r.rows[4]
    assert.is_true(other.other)
    assert.same({ 1, 2500, 1000, -1500 }, { other.greens, other.spent, other.earned, other.profit })
    assert.same({ 4, 3, 14500, 1000, -13500 }, { r.total.greens, r.total.waiting.n, r.total.spent,
      r.total.earned, r.total.profit })
  end)

  it("makes the total add up to the rows it shows", function()
    local sp = SnipeProfit.new({})
    for i = 1, 3 do
      sp:bought(i, nil, 10, i, { name = "T" .. i, min = 21, max = 25 })
      sp:disenchanted(i, nil, "A", 10 + i, { [DUST] = 1 })
    end
    local r = sp:results(0, { sale(30, DUST, 3, 100) }, none)
    assert.same({ 33, 33, 33 }, { r.rows[1].earned, r.rows[2].earned, r.rows[3].earned })
    assert.equal(99, r.total.earned)
  end)

  it("stays quick with a long history", function()
    local sp = SnipeProfit.new({})
    for i = 1, 5000 do
      sp:bought(1, nil, 100, i, armor)
      sp:disenchanted(1, nil, "A", i, { [DUST] = 1 })
    end
    local sales = {}
    for i = 1, 20000 do sales[i] = sale(5000 + i, DUST, 1, 10) end
    local start = os.clock()
    local r = sp:results(0, sales, none)
    assert.equal(50000, r.total.earned)
    assert.is_true(os.clock() - start < 0.5, "took " .. (os.clock() - start) .. " s")
  end)

  it("counts greater essences sold from combined lesser ones (#330)", function()
    local LESSER, GREATER = 11174, 11175
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [LESSER] = 8 })
    -- 6 lesser combined into 2 greater and sold for 1g 20s; 1 lesser sold as it is.
    local r = sp:results(0, { sale(30, GREATER, 2, 12000), sale(31, LESSER, 1, 2000) },
      function(id) return id == LESSER and 1500 or nil end)
    local row = r.rows[1]
    assert.same({ got = 8, sold = 7, used = 0, held = 1, earned = 14000, unsold = 1500,
      usedValue = 0 }, row.mats[LESSER])
    assert.is_nil(row.mats[GREATER], "the greater sold are this green's lesser, not mats of their own")
    assert.same({ 14000, 1500, 10500 }, { row.earned, row.unsold, row.profit })
  end)

  it("counts lesser essences sold from split greater ones (#330)", function()
    local LESSER, GREATER = 11134, 11135
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [GREATER] = 3 })
    -- 2 greater split into 6 lesser; 5 sold at 10s each, so one lesser (a third of a greater) is left.
    local r = sp:results(0, { sale(30, LESSER, 5, 5000) }, function(id) return id == GREATER and 3000 or nil end)
    local m = r.rows[1].mats[GREATER]
    assert.same({ got = 3, sold = 2, held = 1, earned = 5000 }, { got = m.got, sold = m.sold, held = m.held,
      earned = m.earned })
    assert.equal(4000, m.unsold, "1 greater and a third held, at 30s a greater")
    assert.equal(4000, r.rows[1].unsold)
  end)

  it("uses up lesser and greater essences of the same kind oldest first", function()
    local LESSER, GREATER = 11174, 11175
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:bought(2, nil, 6000, 11, weapons)
    sp:disenchanted(1, nil, "A", 20, { [LESSER] = 2 })
    sp:disenchanted(2, nil, "A", 21, { [GREATER] = 1 })
    local r = sp:results(0, { sale(30, GREATER, 1, 3000) }, none)
    assert.equal(2000, rowOf(r, "Armor").earned, "its 2 lesser are two thirds of the greater sold")
    assert.equal(1000, rowOf(r, "Weapons").earned)
    assert.same({ got = 1, sold = 0, used = 0, held = 1, earned = 1000, unsold = 0,
      usedValue = 0 }, rowOf(r, "Weapons").mats[GREATER],
      "two thirds of it still held round to one")
  end)

  it("counts mats left beyond what the characters own as used, oldest first, at market value (#338)", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:bought(2, nil, 6000, 11, weapons)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 4 })
    sp:disenchanted(2, nil, "A", 21, { [DUST] = 4 })
    -- 2 sold, 3 owned: of the 6 left, the 3 oldest were used.
    local r = sp:results(0, { sale(30, DUST, 2, 2000) }, function() return 900 end,
      function(id) return id == DUST and 3 or nil end)
    local a, w = rowOf(r, "Armor"), rowOf(r, "Weapons")
    assert.same({ got = 4, sold = 2, used = 2, held = 0, earned = 2000, unsold = 0, usedValue = 1800 }, a.mats[DUST])
    assert.same({ got = 4, sold = 0, used = 1, held = 3, earned = 0, unsold = 2700, usedValue = 900 }, w.mats[DUST])
    assert.same({ 1800, 2000 + 1800 - 5000 }, { a.used, a.profit })
    assert.same({ 2700, 2700, 2000 + 2700 + 2700 - 11000 }, { r.total.used, r.total.unsold, r.total.profit })
  end)

  it("leaves held alone when the characters own enough, or nothing is known (#338)", function()
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [DUST] = 4 })
    local r = sp:results(0, {}, none, function() return 10 end)
    assert.same({ 4, 0 }, { r.rows[1].mats[DUST].held, r.rows[1].mats[DUST].used })
    r = sp:results(0, {}, none, function() return nil end)
    assert.same({ 4, 0 }, { r.rows[1].mats[DUST].held, r.rows[1].mats[DUST].used })
    r = sp:results(0, {}, none)
    assert.same({ 4, 0 }, { r.rows[1].mats[DUST].held, r.rows[1].mats[DUST].used })
  end)

  it("counts owned greater essences as three lesser when capping held (#338)", function()
    local LESSER, GREATER = 11174, 11175
    local sp = SnipeProfit.new({})
    sp:bought(1, nil, 5000, 10, armor)
    sp:disenchanted(1, nil, "A", 20, { [LESSER] = 10 })
    local owns = { [LESSER] = 2, [GREATER] = 2 }
    local r = sp:results(0, {}, none, function(id) return owns[id] end)
    assert.same({ got = 10, held = 8, used = 2 }, { got = r.rows[1].mats[LESSER].got,
      held = r.rows[1].mats[LESSER].held, used = r.rows[1].mats[LESSER].used })
  end)

  it("gives no rows when nothing was bought", function()
    local r = SnipeProfit.new({}):results(0, nil, none)
    assert.same({}, r.rows)
    assert.equal(0, r.total.profit)
  end)
end)

describe("SnipeProfit outlook for a post (#352)", function()
  local ns = helper.load("BetterAH/Core/Purchases.lua")
  helper.load("BetterAH/Core/Money.lua", ns)
  helper.load("BetterAH/Core/Disenchant.lua", ns)
  local SnipeProfit = helper.load("BetterAH/Core/SnipeProfit.lua", ns).SnipeProfit
  local DUST, LESSER, GREATER = 11176, 11174, 11175
  local function int(v) return math.floor(v + 0.5) end
  local function target(profit, worth) return { name = "Armor", min = 46, max = 50, profit = profit, worth = worth } end
  local function values(map) return function(id) return map[id] end end
  local function sale(t, item, n, c) return { k = "sale", t = t, item = item, n = n, c = c, cut = 0 } end

  -- One green for paid copper with target profit, disenchanted at t into mats.
  local function snipe(sp, t, paid, profit, worth, mats)
    sp:bought(1, nil, paid, t, target(profit, worth))
    sp:disenchanted(1, nil, "Me", t + 1, mats)
  end

  it("without a worth, splits a green's price and target profit over its mats by market value", function()
    local sp = SnipeProfit.new({})
    -- 2 dust at 50s and 1 greater at 1g; paid 1g 60s, target 20s.
    snipe(sp, 10, 16000, "20s", nil, { [DUST] = 2, [GREATER] = 1 })
    local held = sp:held({}, nil)
    local o = SnipeProfit.outlook(held, DUST, 2, 6000, 0, values({ [DUST] = 5000, [GREATER] = 10000 }))
    assert.equal(2, o.units)
    assert.equal(12000, o.sale)
    assert.equal(600, o.cut)
    assert.equal(8000, o.paid, "half the value, half the price")
    assert.equal(1000, o.target, "half the target profit")
    assert.equal(2 * 5700 - 8000, o.profit, "2 at 60s, 57s each after the cut")
    assert.equal(4737, o.targetPrice, "45s each after the cut")
    assert.equal("target", o.status)
  end)

  it("works out the same post sold at another price, against the same target (#513)", function()
    local sp = SnipeProfit.new({})
    snipe(sp, 10, 16000, "20s", nil, { [DUST] = 2, [GREATER] = 1 })
    local o = SnipeProfit.outlook(sp:held({}, nil), DUST, 2, 4000, 0, values({ [DUST] = 5000, [GREATER] = 10000 }))
    assert.equal("loss", o.status)
    local later = SnipeProfit.at(o, 6000)
    assert.equal(2 * 5700 - 8000, later.profit, "2 at 60s, 57s each after the cut")
    assert.equal(2 * 5700 - 8000 - 1000, later.gap)
    assert.equal("target", later.status)
    later = SnipeProfit.at(o, 4500)
    assert.equal(2 * 4275 - 8000, later.profit)
    assert.equal("short", later.status, "a profit, but under the target")
    assert.is_nil(SnipeProfit.at(nil, 4500))
    assert.is_nil(SnipeProfit.at(o, nil))
  end)

  it("costs each mat its value times what the green cost over its worth, so disenchant luck evens out (#356)",
    function()
    local sp = SnipeProfit.new({})
    -- Worth 1g after the cut on average, bought for 80s with a 20s target; this one gave only dust.
    snipe(sp, 10, 8000, "20s", 10000, { [DUST] = 4 })
    local o = SnipeProfit.outlook(sp:held({}, nil), DUST, 4, 2000, 0, values({ [DUST] = 2000, [LESSER] = 9000 }))
    assert.equal(4 * 1520, o.paid, "19s after the cut, at 80%, not the whole 80s on 4 dust")
    assert.equal(4 * 380, o.target)
    assert.equal(4 * 1900 - 4 * 1520, o.profit)
    assert.equal("target", o.status, "selling at market value makes the target")
    assert.equal(2000, o.targetPrice)
    local floor = SnipeProfit.outlook(sp:held({}, nil), DUST, 4, 1600, 0, values({ [DUST] = 2000 }))
    assert.equal(0, floor.profit, "80% of market value, the break-even floor, breaks even")
  end)

  it("reads a percent target from the worth the sniper saw", function()
    local sp = SnipeProfit.new({})
    snipe(sp, 10, 9000, "10%", 10000, { [DUST] = 2 })
    local o = SnipeProfit.outlook(sp:held({}, nil), DUST, 2, 4900, 0, values({ [DUST] = 5000 }))
    assert.equal(950, o.target, "10% of each dust's 47s 50c after the cut")
    assert.equal(760, o.profit)
    assert.equal("short", o.status)
    assert.equal(5000, o.targetPrice, "the market value: the profit asked of the worth")
  end)

  it("says loss when the post doesn't cover what the snipes paid", function()
    local sp = SnipeProfit.new({})
    snipe(sp, 10, 9000, "10%", 10000, { [DUST] = 2 })
    local o = SnipeProfit.outlook(sp:held({}, nil), DUST, 2, 4000, 0, values({ [DUST] = 5000 }))
    assert.equal(7600 - 8550, o.profit)
    assert.equal("loss", o.status)
  end)

  it("sells the oldest held units first, after the sold ones and the ones already listed", function()
    local sp = SnipeProfit.new({})
    snipe(sp, 10, 1000, "1s", nil, { [DUST] = 1 })
    snipe(sp, 20, 2000, "2s", nil, { [DUST] = 1 })
    snipe(sp, 30, 3000, "3s", nil, { [DUST] = 1 })
    snipe(sp, 40, 4000, "4s", nil, { [DUST] = 1 })
    local held = sp:held({ sale(25, DUST, 1, 5000) }, nil)
    -- The first is sold, the second is on the auction house: this post sells the third and fourth.
    local o = SnipeProfit.outlook(held, DUST, 5, 10000, 1, values({ [DUST] = 5000 }))
    assert.equal(2, o.units)
    assert.equal(5, o.quantity)
    assert.equal(7000, o.paid)
    assert.equal(700, o.target)
  end)

  it("counts only sniped units, so farmed mats and greens bought another way don't count", function()
    local sp = SnipeProfit.new({})
    sp:disenchanted(2, nil, "Me", 5, { [DUST] = 3 }, 900) -- not sniped
    snipe(sp, 10, 3000, "1s", nil, { [DUST] = 1 })
    local o = SnipeProfit.outlook(sp:held({}, nil), DUST, 10, 4000, 0, values({ [DUST] = 4000 }))
    assert.equal(1, o.units)
    assert.equal(3000, o.paid)
    assert.is_nil(SnipeProfit.outlook(sp:held({}, nil), DUST, 3, 4000, 0, values({ [DUST] = 4000 })),
      "the three oldest are not sniped")
  end)

  it("pools essences in lesser units, so combined greaters carry the lessers' cost", function()
    local sp = SnipeProfit.new({})
    snipe(sp, 10, 9000, "30s", nil, { [LESSER] = 3 })
    snipe(sp, 20, 9000, "30s", nil, { [LESSER] = 3 })
    local held = sp:held({}, function(id) return id == GREATER and 2 or 0 end)
    local o = SnipeProfit.outlook(held, GREATER, 2, 12000, 0, values({ [LESSER] = 4000, [GREATER] = 12000 }))
    assert.equal(2, o.units)
    assert.equal(18000, o.paid)
    assert.equal(6000, o.target)
    assert.equal(2 * 11400 - 18000, o.profit)
    assert.equal(12632, o.targetPrice)
  end)

  it("splits by count when a mat has no market value", function()
    local sp = SnipeProfit.new({})
    snipe(sp, 10, 3000, "3s", nil, { [DUST] = 2, [GREATER] = 1 })
    local o = SnipeProfit.outlook(sp:held({}, nil), GREATER, 1, 5000, 0, values({ [DUST] = 1000 }))
    assert.equal(1000, o.paid)
    assert.equal(100, o.target)
  end)

  it("keeps a part of a greater essence from snipes as a fraction", function()
    local sp = SnipeProfit.new({})
    sp:disenchanted(2, nil, "Me", 5, { [LESSER] = 2 }, 0) -- not sniped
    snipe(sp, 10, 3000, "30s", nil, { [LESSER] = 1 })
    local o = SnipeProfit.outlook(sp:held({}, nil), GREATER, 1, 12000, 0, nil)
    assert.equal(1 / 3, o.units)
    assert.equal(3000, o.paid)
    assert.equal(int(12000 / 3 * 0.95 - 3000), o.profit)
  end)

  it("puts the cut on the sale, so posting at the target price meets the target", function()
    local sp = SnipeProfit.new({})
    snipe(sp, 10, 100, "3c", nil, { [DUST] = 10 })
    local o = SnipeProfit.outlook(sp:held({}, nil), DUST, 10, 11, 0, values({ [DUST] = 10 }))
    assert.equal(11, o.targetPrice)
    assert.equal("target", o.status)
  end)

  it("gives nothing for a mat with no sniped units held", function()
    local sp = SnipeProfit.new({})
    assert.is_nil(SnipeProfit.outlook(sp:held({}, nil), DUST, 2, 5000, 0, values({})))
  end)
end)
