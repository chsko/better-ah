local helper = require("spec.helper")

describe("TooltipPrices", function()
  local TooltipPrices = helper.load("BetterAH/Core/TooltipPrices.lua").TooltipPrices
  local on = TooltipPrices.options({})

  local function rows(out)
    local list = {}
    for i, r in ipairs(out.rows) do list[i] = r.label .. "=" .. r.money end
    return list
  end

  it("shows a sniped green's value, disenchant value, price paid and both profits (mockup A)", function()
    local out = TooltipPrices.lines({ value = 42000, disenchant = 38500, paid = { unit = 21000, units = 1 },
      bags = 1 }, on)
    assert.equal("Better AH", out.title)
    assert.is_nil(out.note)
    assert.same({ "Market value=42000", "Disenchant value=38500", "You paid=21000", "Profit now=18900",
      "Profit if disenchanted=15500" }, rows(out))
    assert.is_true(out.rows[4].sign)
    assert.is_nil(out.hint, "one in the bags: nothing to total")
  end)

  it("prices a stack each, with the average paid and a Shift hint (mockup B)", function()
    local out = TooltipPrices.lines({ value = 2140, paid = { unit = 1780, units = 12 }, stackable = true, bags = 34 },
      on)
    assert.equal("(each)", out.note)
    assert.same({ "Market value=2140", "You paid, average=1780", "Profit now=253" }, rows(out))
    assert.equal("Hold Shift for all 34 in your bags", out.hint)
  end)

  it("totals everything in the bags while Shift is held, profit only for the units with a price (mockup C)", function()
    local out = TooltipPrices.lines({ value = 2140, paid = { unit = 1780, units = 12 }, stackable = true, bags = 34,
      shift = true }, on)
    assert.equal("(34 in bags)", out.note)
    assert.same({ "Market value=72700", "You paid (12 of 34)=21300", "Profit now (those 12)=3036" }, rows(out))
    assert.is_nil(out.hint)
  end)

  it("prices Profit now 1c under a fresh scan's cheapest listing, not at market value (#468)", function()
    -- Swiftthistle in Christian's screenshot: market value 7s97, cheapest 5s44 four minutes ago, paid 5s74.
    local out = TooltipPrices.lines({ value = 797, paid = { unit = 574, units = 20 }, stackable = true, bags = 174,
      current = { listed = true, lowest = 544, seen = 1000 - 240 }, now = 1000 }, on)
    local profit = out.rows[#out.rows]
    assert.equal("Profit now", profit.label)
    assert.equal(-59, profit.money)
    assert.is_true(profit.sign)
    assert.is_falsy(profit.est)
  end)

  it("marks Profit now est. when it falls back to market value (#468)", function()
    local out = TooltipPrices.lines({ value = 797, paid = { unit = 574, units = 1 }, bags = 1,
      current = { listed = true, lowest = 544, seen = 1000 - 3600 }, now = 1000 }, on)
    local profit = out.rows[#out.rows]
    assert.equal(183, profit.money)
    assert.is_true(profit.est)
  end)

  it("leaves out paid and profit for an item not bought through Better AH (mockup D)", function()
    local out = TooltipPrices.lines({ value = 26500, disenchant = 29000, bags = 1 }, on)
    assert.same({ "Market value=26500", "Disenchant value=29000" }, rows(out))
  end)

  it("says so when an item has no price (mockup E)", function()
    local out = TooltipPrices.lines({ bags = 1 }, on)
    assert.equal(TooltipPrices.NO_PRICE, out.message)
    assert.same({}, rows(out))
  end)

  it("shows a loss as a negative profit", function()
    local out = TooltipPrices.lines({ value = 1000, paid = { unit = 1200, units = 1 } }, on)
    assert.equal(-250, out.rows[3].money)
  end)

  it("follows the settings", function()
    local item = { value = 2140, disenchant = 900, paid = { unit = 1780, units = 12 }, stackable = true, bags = 34,
      shift = true }
    assert.is_nil(TooltipPrices.lines(item, TooltipPrices.options({ show = false })))
    local out = TooltipPrices.lines(item, TooltipPrices.options({ disenchant = false, paid = false, shift = false }))
    assert.same({ "Market value=2140" }, rows(out), "no totals with Shift off, and no hint")
    assert.is_nil(out.hint)
  end)

  it("keeps what is turned off, so a new part starts on", function()
    local saved = {}
    TooltipPrices.set(saved, "paid", false)
    assert.same({ paid = false }, saved)
    assert.same({ show = true, disenchant = true, materials = true, paid = false, shift = true, lowest = true,
      sales = true, sellTime = true }, TooltipPrices.options(saved))
    TooltipPrices.set(saved, "paid", true)
    assert.same({}, saved)
  end)

  it("rounds money from 1 gold up to the silver", function()
    assert.equal(253, TooltipPrices.round(253))
    assert.equal(72700, TooltipPrices.round(72760))
    assert.equal(-15500, TooltipPrices.round(-15575))
  end)
end)

describe("TooltipPrices, min buyout (#194)", function()
  local ns = helper.load("BetterAH/Core/Time.lua")
  local TooltipPrices = helper.load("BetterAH/Core/TooltipPrices.lua", ns).TooltipPrices
  local on = TooltipPrices.options({})

  it("shows the cheapest buyout from the latest scan and how old it is", function()
    local out = TooltipPrices.lines({ value = 2140, stackable = true, bags = 1, now = 7200,
      current = { lowest = 1990, listed = true, seen = 0 } }, on)
    assert.same({ label = "Min buyout (2 h ago)", money = 1990 }, out.rows[2])
  end)

  it("says none listed when the latest scan didn't list it", function()
    local out = TooltipPrices.lines({ value = 2140, bags = 1, now = 600,
      current = { listed = false, seen = 0 } }, on)
    assert.same({ label = "Min buyout (10 min ago)", text = "none listed", dim = true }, out.rows[2])
  end)

  it("leaves the min buyout out when the item has no market value", function()
    local out = TooltipPrices.lines({ bags = 1, now = 0, current = { lowest = 1990, listed = true, seen = 0 } }, on)
    assert.same({}, out.rows)
  end)

  it("prices all of the item in the bags while Shift is held, and goes with its setting", function()
    local item = { value = 2140, stackable = true, bags = 5, shift = true, now = 0,
      current = { lowest = 1990, listed = true, seen = 0 } }
    assert.same({ label = "Min buyout (just now)", money = 9950 }, TooltipPrices.lines(item, on).rows[2],
      "for all 5 in the bags (#210)")
    assert.equal(1, #TooltipPrices.lines(item, TooltipPrices.options({ lowest = false })).rows)
  end)
end)

describe("TooltipPrices, best times to buy and sell (#470)", function()
  local ns = helper.load("BetterAH/Core/SellTimes.lua")
  helper.load("BetterAH/Core/TooltipPrices.lua", ns)
  local TooltipPrices = ns.TooltipPrices
  local sell = { rating = 2, word = "Average", window = "Thu 17:00-20:00", bestDays = "Mon-Thu (avoid Sat)",
    compareLabel = "Thu vs now",
    compare = "Price +9%, sales +34%", todo = "Wait until Thu 17:00", low = 798, today = "19:00-22:00" }
  local buy = { window = "Tue 03:00-06:00", day = "Tuesday", compareLabel = "Tue vs now", low = 510 }
  local current = { listed = true, lowest = 544, seen = 1000 - 240 }

  local function labels(rows)
    local out = {}
    for _, r in ipairs(rows) do out[#out + 1] = r.line or r.label end
    return out
  end

  it("shows the full outlook under the prices, without Shift (mockup B)", function()
    local out = TooltipPrices.lines({ value = 797, bags = 174, stackable = true, paid = { unit = 574, units = 174 },
      current = current, now = 1000, sellTime = sell, buyTime = buy }, TooltipPrices.options({}))
    assert.same({ "Market value", "Min buyout", "You paid, average", "Profit now", "Sell", "Best this week",
      "Best days", "Thu vs now", "Buy", "Best this week", "Best day", "Tue vs now", "Profit at best times", "Advice" },
      labels(out.rows))
    assert.equal(TooltipPrices.afterCut(797) - 510, out.rows[13].money)
    assert.equal("Wait until Thu 17:00", out.rows[14].text)
    for _, row in ipairs(out.rows) do assert.truthy(row.line or row.label ~= "", "every row has a label (#374)") end
  end)

  it("totals profit at best times for the bags while Shift is held", function()
    local out = TooltipPrices.lines({ value = 797, bags = 174, stackable = true, shift = true, now = 1000,
      sellTime = sell, buyTime = buy }, TooltipPrices.options({}))
    local profit
    for _, r in ipairs(out.rows) do if r.label == "Profit at best times" then profit = r.money end end
    assert.equal(TooltipPrices.round(TooltipPrices.afterCut(797 * 174) - 510 * 174), profit)
  end)

  it("gives buy advice for an item not in the bags", function()
    local out = TooltipPrices.lines({ value = 797, bags = 0, now = 1000, sellTime = sell, buyTime = buy },
      TooltipPrices.options({}))
    assert.equal("Buy Tue 03:00-06:00", out.rows[#out.rows].text)
  end)

  it("adds nothing with too little data or with the setting off", function()
    assert.equal(1, #TooltipPrices.lines({ value = 1, bags = 1, sellTime = { none = true } }).rows)
    assert.equal(1, #TooltipPrices.lines({ value = 1, bags = 1, sellTime = sell, buyTime = buy },
      TooltipPrices.options({ sellTime = false })).rows)
  end)
end)

describe("TooltipPrices, your sales (#194)", function()
  local TooltipPrices = helper.load("BetterAH/Core/TooltipPrices.lua").TooltipPrices
  local on = TooltipPrices.options({})

  local function salesRow(sales)
    for _, r in ipairs(TooltipPrices.lines({ value = 100, bags = 1, sales = sales }, on).rows) do
      if r.label == "Sold, past 7 days" then return r.text end
    end
  end

  it("shows how many sold of how many posted, and nothing when there were neither", function()
    assert.equal("12 sold, 20 posted", salesRow({ sold = 12, posted = 20 }))
    assert.equal("3 sold, 0 posted", salesRow({ sold = 3, posted = 0 }))
    assert.is_nil(salesRow({ sold = 0, posted = 0 }))
    assert.is_nil(salesRow(nil))
  end)
end)

describe("TooltipPrices, disenchant materials (#301)", function()
  local TooltipPrices = helper.load("BetterAH/Core/TooltipPrices.lua").TooltipPrices
  local on = TooltipPrices.options({})
  local green = {
    { name = "Vision Dust", chance = 0.75, min = 1, max = 2 },
    { name = "Greater Mystic Essence", chance = 0.20, min = 1, max = 2 },
    { name = "Large Glowing Shard", chance = 0.05, min = 1, max = 1 },
  }

  local function texts(out)
    local list = {}
    for i, r in ipairs(out.rows) do
      list[i] = r.line or (r.label .. "=" .. (r.text or r.money))
    end
    return list
  end

  it("lists each material's chance and count under the disenchant value (mockup A)", function()
    local out = TooltipPrices.lines({ value = 41000, disenchant = 29600, bags = 1,
      materials = { mats = green, salvager = true } }, on)
    assert.same({ "Market value=41000", "Disenchant value=29600", "Vision Dust=75% · 1-2",
      "Greater Mystic Essence=20% · 1-2", "Large Glowing Shard=5% · 1",
      "+ Arcane Salvager: 50% for 1 extra dust or essence" }, texts(out))
    assert.is_true(out.rows[3].indent)
    assert.is_true(out.rows[6].dim)
  end)

  it("leaves the Salvager line out when it isn't counted or adds nothing", function()
    local out = TooltipPrices.lines({ value = 41000, disenchant = 22500, bags = 1,
      materials = { mats = green, salvager = false } }, on)
    assert.equal(5, #out.rows)
    out = TooltipPrices.lines({ disenchant = 24000, materials = { mats = {
      { name = "Large Glowing Shard", chance = 1, min = 1, max = 1 } } } }, on)
    assert.same({ "Disenchant value=24000", "Large Glowing Shard=100% · 1" }, texts(out))
  end)

  it("shows small chances with a decimal", function()
    local out = TooltipPrices.lines({ materials = { mats = {
      { name = "Large Brilliant Shard", chance = 0.995, min = 1, max = 1 },
      { name = "Nexus Crystal", chance = 0.005, min = 1, max = 1 } } } }, on)
    assert.same({ "Disenchants into", "Large Brilliant Shard=99.5% · 1", "Nexus Crystal=0.5% · 1" }, texts(out))
  end)

  it("lists the materials while Shift is held too, per disenchant, before the profits", function()
    local out = TooltipPrices.lines({ value = 41000, disenchant = 29600, bags = 3, shift = true,
      paid = { unit = 20000, units = 3 }, materials = { mats = green } }, on)
    local list = texts(out)
    assert.equal("Disenchant value=88800", list[2])
    assert.equal("Vision Dust=75% · 1-2", list[3])
    assert.equal("You paid=60000", list[6])
  end)

  it("follows its own setting, apart from the disenchant value", function()
    local item = { value = 41000, disenchant = 29600, materials = { mats = green, salvager = true } }
    local out = TooltipPrices.lines(item, TooltipPrices.options({ materials = false }))
    assert.same({ "Market value=41000", "Disenchant value=29600" }, texts(out))
    out = TooltipPrices.lines(item, TooltipPrices.options({ disenchant = false }))
    assert.equal("Vision Dust=75% · 1-2", texts(out)[3])
  end)
end)

describe("TooltipPrices, disenchant materials without a disenchant value (#301)", function()
  local TooltipPrices = helper.load("BetterAH/Core/TooltipPrices.lua").TooltipPrices
  local mats = { { name = "Large Glowing Shard", chance = 1, min = 1, max = 1 } }

  it("gives the materials their own heading, and leaves out the no-price message for bound gear", function()
    local out = TooltipPrices.lines({ unsellable = true, materials = { mats = mats } }, TooltipPrices.options({}))
    assert.is_nil(out.message)
    assert.equal("Disenchants into", out.rows[1].line)
    assert.is_nil(out.rows[1].indent)
    assert.equal("Large Glowing Shard", out.rows[2].label)
    out = TooltipPrices.lines({ value = 500, materials = { mats = mats } },
      TooltipPrices.options({ disenchant = false }))
    assert.equal("Disenchants into", out.rows[2].line, "under Market value, not indented below it")
  end)
end)
