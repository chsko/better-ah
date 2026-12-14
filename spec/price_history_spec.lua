local helper = require("spec.helper")

describe("PriceHistory (#333)", function()
  local ns = helper.load("BetterAH/Core/MarketValue.lua")
  helper.load("BetterAH/Core/Money.lua", ns)
  helper.load("BetterAH/Core/Time.lua", ns)
  helper.load("BetterAH/Core/PriceHistory.lua", ns)
  local PriceHistory = ns.PriceHistory
  local DAY, H = 86400, 3600
  -- From the companion's golden PriceHistory.lua (companion/core/tests/golden).
  local GOLDEN_DAILY = ";;;7bw,14,2;;;;7bw,14,f;;;7bw,14,2;;;;7bw,14,f;;;7bw,14,2;;;;7bw,14,f;;;7bw,14,2;;;;7bw,14,f;;"
  local GOLDEN_HOURLY = "1o~7bw,14,2;2u~,,6;,,5;,,4;"
  local HOUR0, DAY0 = 499056, 20772

  describe("decodeDaily", function()
    it("reads the companion's daily string, one entry per day from day0", function()
      local days = PriceHistory.decodeDaily(GOLDEN_DAILY, DAY0)
      assert.equal(8, #days)
      assert.same({ day = DAY0 + 3, low = 9500, supply = 40, sold = 2 }, days[1])
      assert.same({ day = DAY0 + 7, low = 9500, supply = 40, sold = 15 }, days[2])
    end)

    it("gives no price for a day the item only sold out", function()
      local days = PriceHistory.decodeDaily("0,0,4;a,1;", 100)
      assert.same({ day = 100, supply = 0, sold = 4 }, days[1])
      assert.same({ day = 101, low = 10, supply = 1, sold = 0 }, days[2])
    end)

    it("returns nothing for missing or broken input", function()
      assert.same({}, PriceHistory.decodeDaily(nil, 1))
      assert.same({}, PriceHistory.decodeDaily("a,1;", nil))
      assert.same({}, PriceHistory.decodeDaily("", 1))
    end)
  end)

  describe("decodeHourly", function()
    it("reads skips and repeated values like the companion writes them", function()
      local hours = PriceHistory.decodeHourly(GOLDEN_HOURLY, HOUR0)
      assert.equal(4, #hours)
      assert.same({ hour = HOUR0 + 60, low = 9500, supply = 40, sold = 2 }, hours[1])
      assert.same({ hour = HOUR0 + 163, low = 9500, supply = 40, sold = 6 }, hours[2])
      assert.same({ hour = HOUR0 + 164, low = 9500, supply = 40, sold = 5 }, hours[3])
      assert.same({ hour = HOUR0 + 165, low = 9500, supply = 40, sold = 4 }, hours[4])
    end)

    it("matches the companion's hourly encoding example", function()
      -- companion history.rs test hourly_repeats_unchanged_values_and_skips_missing_hours
      local hours = PriceHistory.decodeHourly("2s,5;;,4,1;2~2i;0,0,2;", 1000)
      assert.same({
        { hour = 1000, low = 100, supply = 5, sold = 0 },
        { hour = 1001, low = 100, supply = 5, sold = 0 },
        { hour = 1002, low = 100, supply = 4, sold = 1 },
        { hour = 1005, low = 90, supply = 4, sold = 0 },
        { hour = 1006, supply = 0, sold = 2 },
      }, hours)
      assert.same({ { hour = 1003, low = 36, supply = 1, sold = 0 } }, PriceHistory.decodeHourly("3~10,1;", 1000))
    end)
  end)

  -- A companion file generated at now, with day0/hour0 set like collect does.
  local NOW = (HOUR0 + 167) * H + 600
  local function data(items, extra)
    local d = { version = 1, generated = NOW, market = "/Normal/Horde", day0 = DAY0, days = 30, hour0 = HOUR0,
      hours = 168, items = items }
    for k, v in pairs(extra or {}) do d[k] = v end
    return d
  end
  local function daily(entries) return table.concat(entries, ";") .. ";" end

  describe("series", function()
    local items = { [2589] = { daily({ "a,5", "c,6,2", "", "b,4,1" }), "a,5;;c,6,1;" } }
    local function source(extra)
      local s = { data = data(items), id = 2589, market = "/Normal/Horde", history = {} }
      for k, v in pairs(extra or {}) do s[k] = v end
      return s
    end

    it("charts 30 days from the companion's daily points", function()
      local s = PriceHistory.series(source(), 30, NOW)
      assert.equal("companion", s.source)
      assert.equal(NOW, s.generated)
      assert.is_nil(s.hourly)
      assert.equal(3, #s.points)
      assert.same({ DAY0, DAY0 + 1, DAY0 + 3 }, { s.points[1].slot, s.points[2].slot, s.points[3].slot })
      assert.same({ 10, 12, 11 }, { s.points[1].low, s.points[2].low, s.points[3].low })
      assert.equal(2, s.points[2].sold)
      assert.equal(6, s.points[2].supply)
      assert.equal((DAY0 + 1) * DAY, s.points[2].t)
    end)

    it("works out market value as of each point from the daily lows", function()
      local s = PriceHistory.series(source(), 30, NOW)
      assert.equal(10, s.points[1].mv)
      -- day 2: (10*13 + 12*14) / 27
      assert.equal(ns.MarketValue.smooth({ { day = DAY0, value = 10 }, { day = DAY0 + 1, value = 12 } },
        (DAY0 + 1) * DAY), s.points[2].mv)
    end)

    it("needs hourly points for 7 days, else falls back to own scans", function()
      local d = {}
      for i = 1, 30 do d[i] = "a,1" end
      local s = PriceHistory.series(source({ data = data({ [2589] = { daily(d), "" } }) }), 7, NOW)
      -- no hourly points: falls back to own scans, which are empty
      assert.is_nil(s.source)
      assert.same({}, s.points)
    end)

    it("charts 7 days from the hourly points", function()
      local s = PriceHistory.series(source(), 7, NOW)
      assert.equal("companion", s.source)
      assert.is_true(s.hourly)
      assert.equal(3, #s.points)
      assert.equal(HOUR0 * H, s.points[1].t)
      assert.same({ 10, 10, 12 }, { s.points[1].low, s.points[2].low, s.points[3].low })
      assert.equal(1, s.points[3].sold)
    end)

    local TODAY = math.floor(NOW / DAY)
    local scans = { { day = TODAY - 40, value = 99, points = 1 }, { day = TODAY - 3, value = 50, points = 2 },
      { day = TODAY, value = 60, points = 1 } }

    it("falls back to own scans for another market", function()
      local s = PriceHistory.series(source({ market = "/PvP/Alliance", history = scans }), 30, NOW)
      assert.equal("scans", s.source)
      assert.equal(2, #s.points)
      assert.same({ 50, 60 }, { s.points[1].low, s.points[2].low })
      assert.is_nil(s.points[1].supply)
      assert.is_nil(s.points[1].sold)
      assert.is_not_nil(s.points[2].mv)
    end)

    it("falls back to own scans when the item is missing, the file is stale or another version", function()
      assert.equal("scans", PriceHistory.series(source({ id = 1, history = scans }), 30, NOW).source)
      assert.equal("scans", PriceHistory.series(source({ history = scans }), 30, NOW + 4 * DAY).source)
      assert.equal("scans", PriceHistory.series(source({ data = data(items, { version = 2 }), history = scans }), 30,
        NOW).source)
      assert.equal("scans", PriceHistory.series(source({ data = false, history = scans }), 30, NOW).source)
    end)

    it("uses only the range's days of own scans", function()
      local s = PriceHistory.series(source({ market = "x", history = scans }), 7, NOW)
      assert.equal(2, #s.points)
      assert.is_nil(s.hourly)
    end)

    it("has no source and no points when nothing is known", function()
      local s = PriceHistory.series(source({ market = "x" }), 30, NOW)
      assert.is_nil(s.source)
      assert.same({}, s.points)
      assert.is_nil(PriceHistory.series({ market = "x" }, 7, NOW).source)
    end)

    it("takes market value from own scans when there are any", function()
      local history = { { day = DAY0 + 2, value = 500, points = 1 } }
      local s = PriceHistory.series(source({ history = history }), 30, NOW)
      assert.equal("companion", s.source)
      assert.equal(10, s.points[1].low)
      assert.equal(500, s.points[3].mv)
    end)

    it("gives an hour the market value as of the day before, so later hours don't count", function()
      local s = PriceHistory.series(source(), 7, NOW)
      local asOf = (math.floor(s.points[1].t / DAY) - 1) * DAY
      local values = { { day = DAY0, value = 10 }, { day = DAY0 + 1, value = 12 }, { day = DAY0 + 3, value = 11 } }
      assert.equal(ns.MarketValue.smooth(values, asOf), s.points[1].mv)
    end)

    it("takes an item key or a number", function()
      assert.equal("companion", PriceHistory.series(source({ id = "i:2589" }), 30, NOW).source)
      assert.equal("companion", PriceHistory.series(source({ id = "2589" }), 30, NOW).source)
    end)

    it("prefers own scans when the companion has sales but no prices for the item", function()
      local s = PriceHistory.series(source({ data = data({ [2589] = { daily({ "0,0,4" }), "0,0,1;" } }),
        history = { { day = TODAY, value = 7, points = 1 } } }), 30, NOW)
      assert.equal("scans", s.source)
      assert.equal(TODAY * DAY, s.generated)
    end)

    it("returns an empty series without a time or a source", function()
      assert.is_nil(PriceHistory.series(source(), 30, nil).source)
      assert.is_nil(PriceHistory.series(nil, 30, NOW).source)
    end)

    it("uses the companion data up to 3 days old", function()
      assert.equal("companion", PriceHistory.series(source(), 30, NOW + 3 * DAY).source)
      assert.equal("companion", PriceHistory.series(source(), 30, NOW - 3 * DAY).source)
    end)

    it("treats an unknown range as 30 days", function()
      assert.equal(30, PriceHistory.series(source(), 5, NOW).range)
    end)
  end)

  describe("summary", function()
    it("gives lowest now, cheapest, dearest, change, sales a day and supply", function()
      local series = { range = 7, hourly = true, start = 1, slots = 4, points = {
        { slot = 1, low = 100, supply = 10, sold = 7 },
        { slot = 2, low = 80, supply = 30, sold = 0 },
        { slot = 3, supply = 0, sold = 7 },
        { slot = 4, low = 120, supply = 20, sold = 0 },
      } }
      local s = PriceHistory.summary(series)
      assert.equal(120, s.now)
      assert.equal(4, s.latest.slot)
      assert.equal(2, s.cheapest.slot)
      assert.equal(4, s.dearest.slot)
      assert.equal(20, s.change)
      -- 14 sold over 4 hours of data
      assert.equal(14 / (4 / 24), s.soldPerDay)
      assert.equal(20, s.supplyNow)
      assert.equal(20, s.usualSupply)
    end)

    it("says nothing is listed now when the latest hour has no price", function()
      local s = PriceHistory.summary({ range = 7, hourly = true, start = 1, slots = 2, points = {
        { slot = 1, low = 5, supply = 3, sold = 0 }, { slot = 2, supply = 0, sold = 3 } } })
      assert.equal(0, s.supplyNow)
      assert.is_nil(s.now)
      assert.equal(5, s.latest.low)
    end)

    it("says nothing is listed now when the item hasn't been seen for hours", function()
      local s = PriceHistory.summary({ range = 7, hourly = true, start = 0, slots = 168, points = {
        { slot = 10, low = 10, supply = 5, sold = 0 } } })
      assert.is_nil(s.now)
      assert.equal(0, s.supplyNow)
      assert.equal(10, s.latest.low)
    end)

    it("works out sales a day over the days the data covers", function()
      local s = PriceHistory.summary({ range = 30, start = 1, slots = 30, points = {
        { slot = 28, low = 1, supply = 1, sold = 30 }, { slot = 29, low = 1, supply = 1, sold = 30 },
        { slot = 30, low = 1, supply = 1, sold = 30 } } })
      assert.equal(30, s.soldPerDay)
    end)

    it("leaves out supply and sales for own scans, and change for a single point", function()
      local s = PriceHistory.summary({ range = 30, start = 1, slots = 30, points = { { slot = 30, low = 50 } } })
      assert.equal(50, s.now)
      assert.is_nil(s.change)
      assert.is_nil(s.soldPerDay)
      assert.is_nil(s.supplyNow)
      assert.is_nil(s.usualSupply)
    end)

    it("is empty for an empty series", function()
      assert.same({}, PriceHistory.summary({ range = 7, points = {} }))
      assert.same({}, PriceHistory.summary(nil))
    end)
  end)

  describe("layout", function()
    it("places lines, bars and points by slot and scales prices with some room", function()
      local series = { source = "companion", range = 7, start = 10, slots = 4, points = {
        { slot = 10, low = 100, mv = 110, supply = 4 },
        { slot = 11, low = 200, mv = 120, supply = 8 },
        { slot = 13, low = 150, mv = 130, supply = 2 },
      } }
      local l = PriceHistory.layout(series)
      assert.equal(100 - 8, l.low)
      assert.equal(200 + 8, l.high)
      assert.equal(8, l.supplyMax)
      -- slot 12 missing: the lowest price line breaks there
      assert.equal(2, #l.lows)
      assert.equal(2, #l.lows[1])
      assert.equal(1, #l.lows[2])
      assert.equal(0.125, l.lows[1][1].x)
      assert.equal(0.875, l.lows[2][1].x)
      assert.equal(8 / 116, l.lows[1][1].y)
      assert.same({ x = 0.375, width = 0.25, height = 1 }, l.bars[2])
      assert.equal(3, #l.points)
    end)

    it("joins own scans across days not scanned", function()
      local l = PriceHistory.layout({ source = "scans", range = 30, start = 1, slots = 30, points = {
        { slot = 1, low = 10, mv = 10 }, { slot = 5, low = 20, mv = 15 } } })
      assert.equal(1, #l.lows)
      assert.equal(1, #l.mvs)
      assert.same({}, l.bars)
    end)

    it("breaks the lowest price line on an hour the item wasn't listed", function()
      local l = PriceHistory.layout({ source = "companion", hourly = true, range = 7, start = 0, slots = 3, points = {
        { slot = 0, low = 10, mv = 10, supply = 1 }, { slot = 1, mv = 10, supply = 0 },
        { slot = 2, low = 12, mv = 10, supply = 1 } } })
      assert.equal(2, #l.lows)
      assert.equal(1, #l.mvs)
      assert.equal(2, #l.bars)
    end)

    it("marks local midnights for hours and every 5th day for 30 days", function()
      local hourly = PriceHistory.layout({ hourly = true, range = 7, start = 48, slots = 168, points = {
        { slot = 50, low = 1 } } }, 3600)
      -- local midnight = 23:00 UTC: hours 71, 95, ...
      assert.equal(7, #hourly.ticks)
      assert.equal(71 * 3600, hourly.ticks[1].t)
      local half = PriceHistory.layout({ hourly = true, range = 7, start = 48, slots = 168, points = {
        { slot = 50, low = 1 } } }, 5.5 * 3600)
      assert.equal(7, #half.ticks)
      -- local midnight is 18:30 UTC: the first whole hour of the new day starts at 19:00
      assert.equal(67 * 3600, half.ticks[1].t)
      local dst = PriceHistory.layout({ hourly = true, range = 7, start = 48, slots = 168, points = {
        { slot = 50, low = 1 } } }, function(t) return t < 120 * 3600 and 7200 or 3600 end)
      assert.equal(70 * 3600, dst.ticks[1].t)
      assert.equal(118 * 3600, dst.ticks[3].t)
      assert.equal(143 * 3600, dst.ticks[4].t) -- an hour later after the change
      local byDay = PriceHistory.layout({ range = 30, start = 100, slots = 30, points = { { slot = 101, low = 1 } } })
      assert.equal(6, #byDay.ticks)
      assert.equal(129 * 86400, byDay.ticks[6].t)
      assert.equal(104 * 86400, byDay.ticks[1].t)
      local week = PriceHistory.layout({ range = 7, start = 100, slots = 7, points = { { slot = 101, low = 1 } } })
      assert.equal(7, #week.ticks)
    end)

    it("has no layout without prices", function()
      assert.is_nil(PriceHistory.layout({ points = {} }))
      assert.is_nil(PriceHistory.layout({ start = 1, slots = 1, points = { { slot = 1, supply = 3 } } }))
      assert.is_nil(PriceHistory.layout(nil))
    end)

    it("gives a flat price some room above and below", function()
      local l = PriceHistory.layout({ start = 1, slots = 1, points = { { slot = 1, low = 100, mv = 100 } } })
      assert.equal(95, l.low)
      assert.equal(105, l.high)
    end)

    it("finds the point nearest to the pointer", function()
      local l = PriceHistory.layout({ start = 0, slots = 4, points = { { slot = 0, low = 1 }, { slot = 3, low = 2 } } })
      assert.equal(1, PriceHistory.nearest(l, 0.3).low)
      assert.equal(2, PriceHistory.nearest(l, 0.7).low)
      assert.is_nil(PriceHistory.nearest(nil, 0.5))
    end)
  end)

  describe("words", function()
    local function when(p) return "day " .. p.slot end
    local companion = { source = "companion", range = 30, start = 1, slots = 3, generated = 1000, points = {
      { slot = 1, low = 10000, supply = 4, sold = 20 }, { slot = 2, low = 8000, supply = 6, sold = 10 },
      { slot = 3, low = 12000, supply = 8, sold = 0 } } }

    it("sums up the companion's range for the detail pane", function()
      local title, lines = PriceHistory.detail(companion, PriceHistory.summary(companion), when)
      assert.equal("Last 30 days", title)
      assert.same({
        "Lowest price at last update: 1g 20s 0c",
        "Cheapest: 80s 0c (day 2)",
        "Dearest: 1g 20s 0c (day 3)",
        "Change: +20%",
        "Sold a day: about 10 (estimate)",
        "Listed at last update: 8 (usually 6)",
      }, lines)
    end)

    -- #525: the companion's latest point is up to an hour old; the auctions the page just loaded are now.
    it("takes now from the live auctions when the page has them", function()
      local live = { low = 13800, units = 30 }
      local _, lines = PriceHistory.detail(companion, PriceHistory.summary(companion), when, live)
      assert.equal("Lowest price now: 1g 38s 0c", lines[1])
      assert.equal("Listed now: 30 (usually 6)", lines[#lines])
      local _, none = PriceHistory.detail(companion, PriceHistory.summary(companion), when, { units = 0 })
      assert.equal("Lowest price now: none listed", none[1])
      assert.equal("Listed now: 0 (usually 6)", none[#none])
      local _, bids = PriceHistory.detail(companion, PriceHistory.summary(companion), when, { units = 2 })
      assert.equal("Lowest price now: no buyout", bids[1])
    end)

    it("adds the live lowest price under own scans' market value", function()
      local scans = { source = "scans", range = 7, start = 1, slots = 7, generated = 0, points = {
        { slot = 7, low = 500 } } }
      local _, lines = PriceHistory.detail(scans, PriceHistory.summary(scans), when, { low = 450, units = 3 })
      assert.same({ "Market value now: 5s 0c", "Lowest price now: 4s 50c", "Lowest: 5s 0c (day 7)",
        "Highest: 5s 0c (day 7)", "Listed now: 3" }, lines)
    end)

    it("reads the lowest buyout and units listed from a look at an item's auctions", function()
      assert.same({ low = 13800, units = 4 }, PriceHistory.live({
        { buyoutAmount = 19800, quantity = 1 }, { bidAmount = 500, quantity = 1 },
        { buyoutAmount = 13800, quantity = 2 } }))
      assert.same({ low = 120, units = 25 }, PriceHistory.live({ commodity = true,
        { unit = 120, count = 20 }, { unit = 150, count = 5 } }))
      assert.same({ units = 0 }, PriceHistory.live({}))
      assert.is_nil(PriceHistory.live(nil))
    end)

    it("words own scans as market values", function()
      local scans = { source = "scans", range = 7, start = 1, slots = 7, generated = 0, points = {
        { slot = 3, low = 500 } } }
      local _, lines = PriceHistory.detail(scans, PriceHistory.summary(scans), when)
      assert.same({ "Market value now: not scanned today (5s 0c, day 3)", "Lowest: 5s 0c (day 3)",
        "Highest: 5s 0c (day 3)" }, lines)
      assert.equal("From your own scans: each day's market value. Latest scan: yesterday.",
        PriceHistory.sourceText(scans, "Horde Normal", 86400 + 10))
    end)

    it("says where the data comes from and when it was updated", function()
      assert.equal("Horde Normal, from the companion app: one point per day. Updated 5 min ago.",
        PriceHistory.sourceText(companion, "Horde Normal", 1300))
      local _, lines = PriceHistory.detail({ range = 7, points = {} }, {}, when)
      assert.same({ "No price history for this item yet." }, lines)
      assert.truthy(PriceHistory.sourceText({ points = {} }, "x", 0):find("Scan the auction house", 1, true))
    end)

    it("gives a hover tip per point", function()
      local title, lines = PriceHistory.tip({ slot = 2, low = 8000, mv = 9000, supply = 6, sold = 10 }, companion,
        when)
      assert.equal("day 2", title)
      assert.same({ "Lowest price: 80s 0c", "Market value: 90s 0c", "Listed: 6   Sold: 10" }, lines)
      local _, notListed = PriceHistory.tip({ slot = 2, supply = 0, sold = 3 }, companion, when)
      assert.equal("Lowest price: not listed", notListed[1])
    end)
  end)
end)
