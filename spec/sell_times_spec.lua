local helper = require("spec.helper")

describe("SellTimes (#221)", function()
  local SellTimes = helper.load("BetterAH/Core/SellTimes.lua").SellTimes
  -- 2026-11-16 00:00 UTC, a Monday: weekday-hour 0.
  local MONDAY = 1794787200
  local H = 3600
  local function code(betterBy, advice, rating) return (betterBy or 1000) * 16 + advice * 4 + rating end
  -- One code for every hour but `at`, which gets `special`.
  local function hints(at, special, other)
    other = other or code(50, 2, 2)
    local out = {}
    if at > 0 then out[#out + 1] = at; out[#out + 1] = other end
    out[#out + 1] = 1; out[#out + 1] = special
    if at < 167 then out[#out + 1] = 167 - at; out[#out + 1] = other end
    return out
  end
  -- Best window Sunday 19:00 UTC (weekday-hour 163).
  local function data(entryHints, extra)
    local d = { version = 1, generated = MONDAY + 2 * 86400, market = "/Normal/Horde", days = 26,
      items = { [16204] = { sold = 680, price = 9500, low = 7200, best = 163, hints = entryHints } } }
    for k, v in pairs(extra or {}) do d[k] = v end
    return d
  end
  local WED_10 = MONDAY + 2 * 86400 + 10 * H -- weekday-hour 58

  describe("chart (#503)", function()
    -- Best window Sunday 19:00 UTC; the best hour's split is 100/100, every other hour's says the best window
    -- sells at 125% of its price and 150% of its sales.
    local function chartData(extra)
      local d = data(hints(163, code(0, 1, 0)))
      d.items[16204].split = { 163, 125 * 10000 + 150, 1, 100 * 10000 + 100, 4, 125 * 10000 + 150 }
      d.items[16204].sellDay = 7
      for k, v in pairs(extra or {}) do d.items[16204][k] = v end
      return d
    end

    it("scores every local hour like Best this week, with the best hours", function()
      local c = SellTimes.chart(chartData(), 16204, "/Normal/Horde", WED_10, 3600)
      assert.equal(20, c.best, "Sunday 19:00 UTC is 20:00 local")
      assert.equal("Sun 20:00-23:00", c.window)
      local other = 100 / 150
      assert.near((6 * other + 1) / 7, c.hours[21].score, 1e-9, "20:00 local: six weekdays at betterBy 50")
      assert.near(other, c.hours[5].score, 1e-9)
      assert.is_nil(c.weekdays, "no market days in the file: none")
      assert.equal(9, SellTimes.chart(chartData(), 16204, "/Normal/Horde", WED_10, -10 * 3600).best)
    end)

    it("carries the whole market's best days (#534)", function()
      local d = chartData()
      d.weekdays = { days = 31, items = 160, all = { 13, 12, 9, 8, -7, -24, -11 } }
      local c = SellTimes.chart(d, 16204, "/Normal/Horde", WED_10, 3600)
      assert.equal("Best days: Mon to Thu. Avoid Saturday, usually about 3% cheaper.", c.weekdays.sentence)
    end)

    it("estimates each bar's usual lowest listing and sales against the best hours from the split", function()
      local c = SellTimes.chart(chartData(), 16204, "/Normal/Horde", WED_10, 3600)
      assert.equal(math.floor((6 * 5760 + 7200) / 7 + 0.5), c.hours[21].price)
      assert.equal(5760, c.hours[5].price)
      assert.equal(-33, c.hours[5].sales, "two thirds of the best hours' sales")
      assert.equal(-29, SellTimes.chart(chartData(), 16204, "/Normal/Horde", WED_10, 0).hours[20].sales,
        "19:00 UTC: six weekdays at two thirds, Sunday's best hour at the same")
    end)

    it("gives now on the local clock, for the marker and the verdict (#513)", function()
      local c = SellTimes.chart(chartData(), 16204, "/Normal/Horde", WED_10, 3600)
      assert.equal(11, c.nowHour)
      assert.equal("Wed 11:00", c.nowLabel)
      c = SellTimes.chart(chartData(), 16204, "/Normal/Horde", WED_10, -11 * 3600)
      assert.equal(23, c.nowHour)
      assert.equal("Tue 23:00", c.nowLabel, "west of UTC it is still the day before")
      c = SellTimes.chart(chartData(), 16204, "/Normal/Horde", WED_10 + 45 * 60, 5.5 * 3600)
      assert.equal(15, c.nowHour, "10:45 UTC is 16:15 at +5:30, but its UTC hour is bucketed with the 15:00 bar")
    end)

    it("leaves prices out without a lowest listing or a split, and gives nil with too few sales", function()
      local c = SellTimes.chart(chartData({ low = false }), 16204, "/Normal/Horde", WED_10, 0)
      assert.is_nil(c.hours[5].price)
      assert.equal(-33, c.hours[5].sales)
      c = SellTimes.chart(chartData({ split = false, sellDay = false }), 16204, "/Normal/Horde", WED_10, 0)
      assert.is_nil(c.hours[5].price)
      assert.is_nil(c.hours[5].sales)
      assert.is_nil(SellTimes.chart(chartData({ hints = false }), 16204, "/Normal/Horde", WED_10, 0))
      assert.is_nil(SellTimes.chart(chartData(), 16204, "/Normal/Alliance", WED_10, 0))
    end)

    it("scores an hour with no sales expected as 0", function()
      local c = SellTimes.chart(data(hints(163, code(0, 1, 0), code(nil, 0, 3))), 16204, "/Normal/Horde", WED_10, 0)
      assert.equal(0, c.hours[5].score)
      assert.near(1 / 7, c.hours[20].score, 1e-9)
    end)
  end)

  describe("buy (#469)", function()
    -- Cheapest Tuesday 03:00 UTC (weekday-hour 27), lowest prices on Tuesdays, usually 5s 10c then.
    local function buyData(entry)
      return { version = 1, generated = WED_10, market = "/Normal/Horde", days = 26, items = { [765] = entry } }
    end
    local entry = { buy = 27, buyDay = 2, buyLow = 510 }

    it("names the cheapest 3 hours, the weekday and the usual lowest price, in local time", function()
      local b = SellTimes.buy(buyData(entry), 765, "/Normal/Horde", WED_10, 3600)
      assert.equal("Tue 04:00-07:00", b.window)
      assert.equal("Tuesday", b.day)
      assert.equal(510, b.low)
      assert.equal("Tue vs now", b.compareLabel)
      assert.is_false(b.inWindow)
    end)

    it("says Now inside the window, and today's time later the same day", function()
      local tue4 = MONDAY + 86400 + 4 * H
      assert.equal("Now", SellTimes.buy(buyData(entry), 765, "/Normal/Horde", tue4, 3600).compareLabel)
      local tue1 = MONDAY + 86400 + 1 * H
      assert.equal("04:00 vs now", SellTimes.buy(buyData(entry), 765, "/Normal/Horde", tue1, 3600).compareLabel)
    end)

    it("is nil without buy fields, for another market or stale data", function()
      assert.is_nil(SellTimes.buy(buyData({ sold = 1 }), 765, "/Normal/Horde", WED_10, 0))
      assert.is_nil(SellTimes.buy(buyData(entry), 765, "/Normal/Alliance", WED_10, 0))
      assert.is_nil(SellTimes.buy(buyData(entry), 765, "/Normal/Horde", WED_10 + 4 * 86400, 0))
      assert.is_nil(SellTimes.buy(buyData(entry), 1, "/Normal/Horde", WED_10, 0))
    end)

    it("leaves an item with buy fields only as too few sales for a sell hint", function()
      assert.same({ none = true }, SellTimes.hint(buyData(entry), 765, "/Normal/Horde", WED_10, 0))
    end)
  end)

  it("gives the whole market's best days, not the item's own (#534)", function()
    local d = data(hints(58, code(40, 0, 2)))
    d.items[16204].sellDay = 7
    assert.is_nil(SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600).bestDays, "no market days: none")
    d.weekdays = { days = 31, items = 160, all = { 13, 12, 9, 8, -7, -24, -11 } }
    assert.equal("Mon-Thu (avoid Sat)", SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600).bestDays)
  end)

  describe("weekdays (#534)", function()
    local market = { 13, 12, 9, 8, -7, -24, -11 }
    local herbs = { -10, -6, 53, 58, 11, -63, -43 }
    local function file(extra)
      local d = { weekdays = { days = 31, items = 160, all = market } }
      for k, v in pairs(extra or {}) do d.weekdays[k] = v end
      return d
    end

    it("names the best days and the days to avoid, with how much cheaper they usually are", function()
      local w = SellTimes.weekdays(file(), 16204)
      assert.same({ 1, 2, 3, 4 }, w.best, "at least half the highest")
      assert.same({ 6 }, w.avoid, "Sunday's -1.1% is under the 1.5% to avoid")
      assert.equal(3, w.cheaper, "1.05% over -2.4%")
      assert.equal(-2.4, w.pct[6])
      assert.equal(31, w.days)
      assert.is_false(w.herbs)
      assert.equal("Mon-Thu (avoid Sat)", w.short)
    end)

    it("gives herbs their own rule when the file has one", function()
      local d = file({ herbs = herbs, herbItems = { 765, 13463 } })
      local w = SellTimes.weekdays(d, 13463)
      assert.is_true(w.herbs)
      assert.equal("Best days for herbs: Wed and Thu. Avoid Sat and Sun, usually about 11% cheaper.", w.sentence)
      assert.equal("Wed, Thu (avoid Sat, Sun)", w.short)
      assert.is_false(SellTimes.weekdays(d, 16204).herbs)
    end)

    it("says when no day stands out, and gives nil without the data", function()
      local w = SellTimes.weekdays(file({ all = { 5, 3, 0, -2, -6, -4, 4 } }), 16204)
      assert.is_true(w.flat)
      assert.equal("No weekday stands out right now.", w.sentence)
      assert.is_nil(w.short)
      assert.is_nil(SellTimes.weekdays({}, 16204))
      assert.is_nil(SellTimes.weekdays(nil, 16204))
      assert.is_nil(SellTimes.weekdays(file({ all = { 1, 2 } }), 16204))
    end)

    it("words a single day and days apart", function()
      assert.equal("Best days: Monday. Avoid Wed and Fri, usually about 5% cheaper.",
        SellTimes.weekdays(file({ all = { 30, 0, -20, 10, -20, 0, 0 } }), 1).sentence)
      assert.equal("Best days: Mon, Wed and Fri.",
        SellTimes.weekdays(file({ all = { 10, -5, 10, -5, 10, -10, -10 } }), 1).sentence)
    end)
  end)

  it("numbers weekday-hours from Monday 00:00 UTC like the companion app", function()
    assert.equal(0, SellTimes.weekHour(MONDAY))
    assert.equal(58, SellTimes.weekHour(WED_10 + 59 * 60))
    assert.equal(167, SellTimes.weekHour(MONDAY + 7 * 86400 - 1))
    assert.equal(0, SellTimes.weekHour(MONDAY + 7 * 86400))
  end)

  it("decodes codes and run lengths in the #218 format", function()
    assert.same({ 2, 2, 40 }, { SellTimes.decode(code(40, 2, 2)) })
    local r, a, b = SellTimes.decode(code(nil, 0, 3))
    assert.same({ 3, 0 }, { r, a })
    assert.is_nil(b, "1000 means no sales expected now")
    assert.equal(168, #SellTimes.codes({ 100, 5, 68, 9 }))
    assert.is_nil(SellTimes.codes({ 100, 5 }), "a broken entry is ignored")
  end)

  it("posts for the shortest duration still up at the best time, in local time (mockup B)", function()
    local sat23 = MONDAY + 5 * 86400 + 23 * H -- weekday-hour 143, best is 20h later
    local h = SellTimes.hint(data(hints(143, code(40, 3, 2)), { generated = sat23 }), 16204, "/Normal/Horde",
      sat23 + 600, 3600)
    assert.equal("Average", h.word)
    assert.equal(24, h.duration)
    assert.equal("Sun 20:00-23:00", h.window, "Oslo is UTC+1 in winter")
    assert.equal("Average now. Best Sun 20-23, post 24h.", h.line)
    local sun15 = MONDAY + 6 * 86400 + 15 * H -- 159, 4h before
    h = SellTimes.hint(data(hints(159, code(40, 2, 2)), { generated = sun15 }), 16204, "/Normal/Horde", sun15, 3600)
    assert.equal("Average now. Best Sun 20-23, post 8h.", h.line)
    local sun18 = MONDAY + 6 * 86400 + 18 * H -- 162, 1h before
    h = SellTimes.hint(data(hints(162, code(10, 1, 1)), { generated = sun18 }), 16204, "/Normal/Horde", sun18, 3600)
    assert.equal("Good now. Best Sun 20-23, post 2h.", h.line)
  end)

  it("says when now is the best time", function()
    local sun19 = MONDAY + 6 * 86400 + 19 * H
    local h = SellTimes.hint(data(hints(163, code(0, 1, 0)), { generated = sun19 }), 16204, "/Normal/Horde", sun19, 0)
    assert.equal(0, h.rating)
    assert.equal("Best time now. Post 2h.", h.line)
  end)

  it("says wait when even 24h would end before the best time", function()
    local h = SellTimes.hint(data(hints(58, code(120, 0, 3))), 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal(0, h.duration)
    assert.equal("Slow now. Best Sun 20-23, wait until then.", h.line)
    assert.matches("24h auction posted now would end", h.explain)
  end)

  it("doesn't claim a 2h auction lasts until a best time far away", function()
    local h = SellTimes.hint(data(hints(58, code(10, 1, 1))), 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("Good now. Best Sun 20-23, 10% better.", h.line)
  end)

  it("words no sales now and equal hours for the tooltip", function()
    local h = SellTimes.hint(data(hints(58, code(nil, 0, 3))), 16204, "/Normal/Horde", WED_10, 0)
    assert.equal("no sales expected now", h.better)
    assert.equal("wait until then", h.advice)
    h = SellTimes.hint(data(hints(58, code(0, 1, 1))), 16204, "/Normal/Horde", WED_10, 0)
    assert.equal("about as good as now", h.better)
  end)

  it("names what the tooltip compares and what to do, by weekday or start time (#374)", function()
    -- Wednesday 10:00 UTC, best Sunday 20:00 Oslo: days away, so the weekday.
    local h = SellTimes.hint(data(hints(58, code(96, 0, 2))), 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("Sun vs now", h.compareLabel)
    assert.equal("+96% price and sales", h.compare)
    assert.equal("Wait until Sun", h.todo)
    -- Saturday 23:00 UTC, best 20 h later: under a day, so the start time.
    local sat23 = MONDAY + 5 * 86400 + 23 * H
    h = SellTimes.hint(data(hints(143, code(40, 3, 2)), { generated = sat23 }), 16204, "/Normal/Horde", sat23, 3600)
    assert.equal("20:00 vs now", h.compareLabel)
    assert.equal("Post 24h now", h.todo)
    -- A good hour far from the best: post 2h now.
    h = SellTimes.hint(data(hints(58, code(10, 1, 1))), 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("Post 2h now", h.todo)
    h = SellTimes.hint(data(hints(58, code(nil, 0, 3))), 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("Sales now", h.compareLabel)
    assert.equal("None expected", h.compare)
    h = SellTimes.hint(data(hints(58, code(0, 1, 1))), 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("About the same", h.compare)
    -- Saturday 10:00 UTC (11:00 Oslo): tomorrow. Monday 22:00 UTC (23:00 Oslo): the coming Sunday.
    local sat10 = MONDAY + 5 * 86400 + 10 * H
    h = SellTimes.hint(data(hints(130, code(96, 0, 2)), { generated = sat10 }), 16204, "/Normal/Horde", sat10, 3600)
    assert.equal("Tomorrow vs now", h.compareLabel)
    assert.equal("Wait until tomorrow", h.todo)
    -- Sunday 22:00 UTC (23:00 Oslo), after the best: a week ahead, so not "Sun".
    local sun22 = MONDAY + 6 * 86400 + 22 * H
    h = SellTimes.hint(data(hints(166, code(96, 0, 2)), { generated = sun22 }), 16204, "/Normal/Horde", sun22, 3600)
    assert.equal("Next Sun vs now", h.compareLabel)
    assert.equal("Wait until next Sun", h.todo)
    -- In the best window there is nothing to compare.
    local sun19 = MONDAY + 6 * 86400 + 19 * H
    h = SellTimes.hint(data(hints(163, code(0, 1, 0)), { generated = sun19 }), 16204, "/Normal/Horde", sun19, 0)
    assert.is_nil(h.compare)
    assert.equal("Post 2h now", h.todo)
  end)

  it("splits the comparison into price and sales when the data file has it (#374)", function()
    local d = data(hints(58, code(96, 0, 2)))
    local split = { 58, 0, 1, 1400260, 109, 0 } -- weekday-hour 58 is the 59th code
    d.items[16204].split = split
    local h = SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("Price +40%, sales 2.6x", h.compare)
    split[4] = 900120
    h = SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("Price -10%, sales +20%", h.compare)
    split[4] = 0
    h = SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("+96% price and sales", h.compare, "no split for this hour: the blended figure")
    d.items[16204].split = { 1, 2 }
    h = SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal("+96% price and sales", h.compare, "a broken split is ignored")
  end)

  it("words a change as a percentage, or a multiple from twice as much", function()
    assert.equal("+40%", SellTimes.change(140))
    assert.equal("-25%", SellTimes.change(75))
    assert.equal("same", SellTimes.change(100))
    assert.equal("2.0x", SellTimes.change(200))
    assert.equal("12x", SellTimes.change(1240))
    assert.same({ 140, 260 }, { SellTimes.decodeSplit(1400260) })
    assert.is_nil(SellTimes.decodeSplit(0))
  end)

  it("reads the companion's golden data file with its split (#374)", function()
    local ns = {}
    assert(loadfile("companion/core/tests/golden/SellTimes.lua"))("BetterAH", ns)
    local d = ns.SellTimesData
    -- Sunday 18:00 UTC, an hour before Illusion Dust's best window: same price, more sales.
    local h = SellTimes.hint(d, 16204, d.market, d.generated - 5 * H, 3600)
    assert.equal("Price same, sales +36%", h.compare)
    assert.equal("20:00 vs now", h.compareLabel)
  end)

  it("shows the best window in the local time it will have then, across a clock change", function()
    -- Saturday 12:00 UTC before a change; the window (Sunday 19:00 UTC) is after it.
    local sat12 = MONDAY + 5 * 86400 + 12 * H
    local asked
    local offset = function(t) asked = t; return t >= sat12 + 12 * H and 3600 or 7200 end
    local h = SellTimes.hint(data(hints(132, code(5, 0, 2)), { generated = sat12 }), 16204, "/Normal/Horde",
      sat12 + 1800, offset)
    assert.equal(MONDAY + 6 * 86400 + 19 * H, asked, "asked at the window's start")
    assert.equal("Sun 20:00-23:00", h.window)
  end)

  it("ignores a broken entry or a missing clock", function()
    assert.same({ none = true }, SellTimes.hint(data({ "x", 1 }), 16204, "/Normal/Horde", WED_10, 0))
    local bad = data(hints(58, 1)); bad.items[16204].best = "163"
    assert.same({ none = true }, SellTimes.hint(bad, 16204, "/Normal/Horde", WED_10, 0))
    assert.is_nil(SellTimes.hint(data(hints(58, 1)), 16204, "/Normal/Horde", 0, 0))
    assert.is_nil(SellTimes.hint(data(hints(58, 1)), 16204, nil, WED_10, 0), "market not known yet")
  end)

  it("converts to local time across midnight, the week's end and half-hour zones", function()
    assert.same({ "Sun 19:00-22:00", "Sun 19-22" }, { SellTimes.window(163, 0) })
    assert.same({ "Sun 23:00-02:00", "Sun 23-2" }, { SellTimes.window(163, 4 * H) })
    assert.same({ "Mon 01:00-04:00", "Mon 1-4" }, { SellTimes.window(163, 6 * H) }, "past Sunday wraps to Monday")
    assert.same({ "Sun 11:00-14:00", "Sun 11-14" }, { SellTimes.window(163, -8 * H) })
    assert.same({ "Mon 00:30-03:30", "Mon 00:30-03:30" }, { SellTimes.window(163, 5.5 * H) })
    assert.equal("Sun 21-24", select(2, SellTimes.window(162, 3 * H)))
  end)

  it("says nothing without data, with stale data, for another market or another format", function()
    assert.is_nil(SellTimes.hint(nil, 16204, "/Normal/Horde", WED_10, 0))
    assert.is_nil(SellTimes.hint(data(hints(58, 1)), 16204, "/Normal/Horde", WED_10 + 4 * 86400, 0))
    assert.is_nil(SellTimes.hint(data(hints(58, 1)), 16204, "/PvP/Alliance", WED_10, 0))
    assert.is_nil(SellTimes.hint(data(hints(58, 1), { version = 2 }), 16204, "/Normal/Horde", WED_10, 0))
  end)

  it("says there is too little data for an item without hints", function()
    assert.same({ none = true }, SellTimes.hint(data(hints(58, 1)), 720, "/Normal/Horde", WED_10, 0))
    assert.same({ none = true }, SellTimes.hint(data({ 3, 1 }), 16204, "/Normal/Horde", WED_10, 0))
  end)

  it("works out the local offset from date tables, also across New Year", function()
    assert.equal(3600, SellTimes.offset({ yday = 331, hour = 17, min = 5 }, { yday = 331, hour = 16, min = 5 }))
    assert.equal(-8 * 3600, SellTimes.offset({ yday = 330, hour = 20, min = 0 }, { yday = 331, hour = 4, min = 0 }))
    assert.equal(5.5 * 3600, SellTimes.offset({ yday = 1, hour = 5, min = 0 }, { yday = 365, hour = 23, min = 30 }))
    assert.equal(-3600, SellTimes.offset({ yday = 365, hour = 23, min = 0 }, { yday = 1, hour = 0, min = 0 }))
    assert.equal(0, SellTimes.offset(nil, nil))
  end)

  it("explains the numbers on hover", function()
    local h = SellTimes.hint(data(hints(58, code(120, 0, 3))), 16204, "/Normal/Horde", WED_10, 3600)
    local lines = SellTimes.details(h, function(c) return c .. "c" end)
    assert.equal("Horde Normal, last 26 days.", lines[1])
    assert.equal("Best this week: Sun 20:00-23:00.", lines[2])
    assert.equal("Sun vs now: +120% price and sales.", lines[3], "how now compares (#471)")
    assert.equal("Lowest listing then: 7200c each.", lines[4])
    assert.equal(6, #lines)
    assert.matches("Cancelled auctions count as sales", lines[6])
    for _, l in ipairs(lines) do
      assert.is_nil(l:find("9500", 1, true), "no estimated sale price (#380)")
      assert.is_nil(l:find("Sold", 1, true), "no item-wide sold count (#380)")
    end
    assert.matches("about a week", SellTimes.details({ none = true })[1])
  end)

  it("leaves the lowest listing out with an older data file (#380)", function()
    local d = data(hints(58, code(120, 0, 3)))
    d.items[16204].low = nil
    local h = SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600)
    local lines = SellTimes.details(h, function(c) return c .. "c" end)
    assert.equal("Best this week: Sun 20:00-23:00.", lines[2])
    assert.equal(5, #lines)
    assert.is_nil(h.low)
    d.items[16204].low = 0
    h = SellTimes.hint(d, 16204, "/Normal/Horde", WED_10, 3600)
    assert.equal(5, #SellTimes.details(h, function(c) return c .. "c" end), "never listed then: no line")
    assert.matches("about a week", SellTimes.details({ none = true })[1])
  end)

  describe("today's best 3 hours (#263)", function()
    -- Saturday's best window starts 18:00 UTC (weekday-hour 138), 19:00 in Oslo (UTC+1).
    local DAY_BEST = { 20, false, 60, false, 116, 138, 163 }
    local function withDays(at, special, days)
      local d = data(hints(at, special), { generated = MONDAY + 5 * 86400 })
      d.items[16204].dayBest = days
      return d
    end

    it("names today's best hours and the week's on the Post line", function()
      local sat12 = MONDAY + 5 * 86400 + 12 * H -- weekday-hour 132
      local h = SellTimes.hint(withDays(132, code(40, 2, 2), DAY_BEST), 16204, "/Normal/Horde", sat12, 3600)
      assert.equal("19:00-22:00", h.today)
      assert.equal("19-22", h.todayShort)
      assert.is_false(h.inToday)
      assert.equal("Average now.", h.lead)
      assert.equal("Average now. Best today 19-22, this week Sun 20-23, 40% better.", h.line)
      local lines = SellTimes.details(h, function(c) return c .. "c" end)
      assert.equal("Best today: 19:00-22:00.", lines[2])
      assert.equal("Best this week: Sun 20:00-23:00.", lines[3])
      assert.equal("Lowest listing then: 7200c each.", lines[5])
    end)

    it("says so when now is in today's best hours and rates good", function()
      local sat19 = MONDAY + 5 * 86400 + 19 * H -- weekday-hour 139, inside 138-140
      local h = SellTimes.hint(withDays(139, code(40, 1, 1), DAY_BEST), 16204, "/Normal/Horde", sat19, 3600)
      assert.is_true(h.inToday)
      assert.equal("Best time today. This week's best is Sun 20-23, 40% better.", h.line)
      -- A weak day's best hours rated slow keep the rating word.
      h = SellTimes.hint(withDays(139, code(300, 0, 3), DAY_BEST), 16204, "/Normal/Horde", sat19, 3600)
      assert.equal("Slow now. Best today 19-22, this week Sun 20-23, wait until then.", h.line)
    end)

    it("doesn't repeat the window when today holds the week's best", function()
      local sun10 = MONDAY + 6 * 86400 + 10 * H -- weekday-hour 154
      local d = withDays(154, code(40, 3, 2), DAY_BEST)
      d.generated = sun10
      local h = SellTimes.hint(d, 16204, "/Normal/Horde", sun10, 3600)
      assert.equal("Average now. Best today 20-23, the best of the week, post 24h.", h.line)
    end)

    it("cuts days as the companion did, but shows hours in the player's time", function()
      -- A UK player (UTC+0) at 23:30 UTC Saturday: still Saturday there, but Sunday in Oslo.
      local sat2330 = MONDAY + 5 * 86400 + 23 * H + 1800
      local d = withDays(143, code(40, 2, 2), DAY_BEST)
      d.utcOffset = 1
      local h = SellTimes.hint(d, 16204, "/Normal/Horde", sat2330, 0)
      assert.equal("19:00-22:00", h.today, "Oslo's Sunday window, in UK time")
    end)

    it("uses the local day, which can differ from the UTC day", function()
      -- Monday 23:30 UTC is Tuesday 00:30 in Oslo: Tuesday has no best window.
      local d = withDays(23, code(40, 2, 2), DAY_BEST)
      d.generated = MONDAY + 23 * H
      local h = SellTimes.hint(d, 16204, "/Normal/Horde", MONDAY + 23 * H + 1800, 3600)
      assert.is_nil(h.today)
      assert.equal("Average now. Best Sun 20-23, 40% better.", h.line)
    end)

    it("ignores a broken dayBest and keeps the week's line", function()
      local sat12 = MONDAY + 5 * 86400 + 12 * H
      for _, days in ipairs({ "x", { 1, 2, 3, 4, 5, 999, 7 } }) do
        local h = SellTimes.hint(withDays(132, code(40, 2, 2), days), 16204, "/Normal/Horde", sat12, 3600)
        assert.is_nil(h.today)
      end
    end)
  end)
end)

describe("Sell time in game (#221)", function()
  local ns = helper.load("BetterAH/Core/SellTimes.lua")
  helper.load("BetterAH/Core/TooltipPrices.lua", ns)
  helper.load("BetterAH/Game/TooltipHook.lua", ns)
  helper.load("BetterAH/Core/Money.lua", ns)
  helper.load("BetterAH/UI/PostView.lua", ns)
  local MONDAY = 1794787200

  it("colours the Post line's rating word and profit, and greys out too little data (#471)", function()
    local PostView = ns.PostView
    assert.equal("|cffffd100Average now.|r Best this week: Sun 20:00-23:00. A 8h auction posted now is still up then.",
      PostView.sellTimeText({ rating = 2, lead = "Average now.",
        rest = " Best this week: Sun 20:00-23:00. A 8h auction posted now is still up then." }))
    assert.equal("|cff3ce04aGood now:|r these are today's best hours.\n"
      .. "Profit now |cff3ce04a+3s 21c|r each \194\183 if sold Tue 21:00 |cff3ce04a+4s 40c|r each",
      PostView.sellTimeText({ rating = 1, lead = "Good now:", rest = " these are today's best hours.",
        profitNow = 321, est = false, ifSold = 440, ifSoldAt = "Tue 21:00" }), "#506")
    assert.equal("|cff9d9d9dNot enough sales yet for a sell time.|r\nProfit now |cff3ce04a+12c|r each est.",
      PostView.sellTimeText({ none = true, profitNow = 12, est = true }))
    assert.equal("Profit if sold Thu 17:00 |cffff5a4a-5c|r each",
      PostView.sellTimeText({ ifSold = -5, ifSoldAt = "Thu 17:00" }))
    assert.is_nil(PostView.sellTimeText(nil), "no data file and no cost: no line")
  end)

  it("feeds the Post line the item's hint, cheapest listing and what the player paid (#471)", function()
    local addon = { SellTimesData = { version = 1, generated = MONDAY, market = "/Normal/Horde", days = 9,
        items = { [16204] = { sold = 40, price = 9500, best = 163, low = 700,
          hints = { 168, 2 * 16 + 2 * 4 + 2 } } } },
      tooltipSettings = {},
      purchases = { paid = function(_, item) return item == "i:16204" and { unit = 500, units = 3 } or nil end },
      prices = { current = function() return { listed = true, lowest = 650, seen = MONDAY } end,
        marketValue = function() return 800 end } }
    local v = setmetatable({ env = {}, addon = addon, key = "/Normal/Horde" }, { __index = ns.PostView })
    v.now = function() return MONDAY + 60 end
    v.ownAuctions = function() return { { unit = 640, quantity = 1 } } end
    local paidFor
    addon.purchases.paid = function(_, item, _, held)
      paidFor = held
      return item == "i:16204" and { unit = 500, units = 3 } or nil
    end
    local line, hint = v:outlookLine({ entry = { itemID = 16204 }, have = 3 })
    assert.equal(3, paidFor, "averages over the units Post holds, like the tooltip over the bags")
    assert.equal("Average", hint.word)
    assert.equal("Average now.", line.lead)
    assert.equal(ns.Outlook.afterCut(640) - 500, line.profitNow, "matches the player's own cheaper auction")
    assert.is_false(line.est)
    assert.equal(ns.Outlook.afterCut(699) - 500, line.ifSold, "if sold in the best hours, on what was paid")
    assert.is_nil(v:outlookLine({ entry = {} }), "no item: no line")
    -- Nothing bought through Better AH: the snipe cost of the sniped mats the post sells (#506).
    addon.purchases.paid = function() return nil end
    v.outlook = function() return { units = 18, paid = 18 * 1635 } end
    line = v:outlookLine({ entry = { itemID = 16204 }, have = 18 })
    assert.equal(ns.Outlook.afterCut(640) - 1635, line.profitNow)
    v.outlook = function() return nil end
    assert.is_nil(v:outlookLine({ entry = { itemID = 16204 }, have = 18 }).profitNow, "no cost: no profit")
  end)

  it("reads the local offset from the client's date(), or uses UTC without it", function()
    local env = { date = function(fmt)
      if fmt == "!*t" then return { yday = 331, hour = 16, min = 0 } end
      return { yday = 331, hour = 17, min = 0 }
    end }
    assert.equal(3600, ns.TooltipHook.localOffset(env, MONDAY))
    assert.equal(0, ns.TooltipHook.localOffset({}, MONDAY))
  end)

  it("finds the item's hint in the data file on the addon", function()
    local addon = { SellTimesData = { version = 1, generated = MONDAY, market = "/Normal/Horde", days = 9,
      items = { [16204] = { sold = 40, price = 9500, best = 163, hints = { 168, 2 * 16 + 2 * 4 + 2 } } } } }
    local h = ns.TooltipHook.sellTime({}, addon, 16204, "/Normal/Horde", MONDAY + 60)
    assert.equal("Average", h.word)
    assert.is_nil(ns.TooltipHook.sellTime({}, {}, 16204, "/Normal/Horde", MONDAY), "no data file")
  end)
end)
