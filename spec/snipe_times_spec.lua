local helper = require("spec.helper")

describe("SnipeTimes (#415)", function()
  local SnipeTimes = helper.load("BetterAH/Core/SnipeTimes.lua").SnipeTimes
  local NOW = 1797202800
  local H = 3600

  -- 168 entries from a function of the weekday-hour index (0-167).
  local function week(f)
    local out = {}
    for i = 0, 167 do out[#out + 1] = f(i) .. ";" end
    return table.concat(out)
  end
  local function b36(n)
    local digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    if n == 0 then return "0" end
    local s = ""
    while n > 0 do
      local d = n % 36
      s = digits:sub(d + 1, d + 1) .. s
      n = math.floor(n / 36)
    end
    return s
  end
  -- Bucket 30 holds 1024-1290c (step 3). Every hour 2 collected hours; cloth has 2 greens in bucket 30 each
  -- hour, and 8 more on Tuesday 22:00-01:00 UTC (weekday-hours 46, 47, 48).
  local function data(extra)
    local d = {
      version = 1, generated = NOW, market = "/Normal/Horde", step = 3,
      hours = week(function() return "2" end),
      bands = { [36] = {
        cloth = week(function(i)
          local n = (i == 46 or i == 47 or i == 48) and 10 or 2
          return "u:" .. b36(n)
        end),
        leather = week(function() return "10:" .. b36(4) end), -- bucket 36: 4096c and up, over max
      } },
    }
    for k, v in pairs(extra or {}) do d[k] = v end
    return d
  end
  local band = { min = 36, max = 40 }
  local cloth = { cloth = true }

  it("counts a bucket wholly under the max, none over, and a share of the one it falls in", function()
    assert.equal(1, SnipeTimes.share(30, 3, 2000))
    assert.equal(0, SnipeTimes.share(30, 3, 1000))
    assert.equal(1, SnipeTimes.share(30, 3, 2 ^ (31 / 3)), "the next bucket's floor")
    local half = SnipeTimes.share(30, 3, 1024 * 2 ^ (1 / 6))
    assert.is_true(math.abs(half - 0.5) < 1e-9)
  end)

  it("averages greens at or under the max per hour of the week over the collected hours", function()
    local w, hours = SnipeTimes.week(data(), 36, { cloth = true, leather = true }, 2000)
    assert.equal(2, hours[1])
    assert.equal(1, w[1], "2 greens over 2 collected hours; leather is over the max")
    assert.equal(5, w[47])
  end)

  it("finds the best 3-hour window and day in local time", function()
    local r = SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, 0, band, cloth, 2000)
    assert.equal(22, r.best)
    assert.equal("Cheapest 22:00-01:00, best day Tuesday", r.line)
    local later = SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, H, band, cloth, 2000)
    assert.equal("23:00-02:00", later.window, "22:00 UTC is 23:00 at UTC+1")
    assert.equal("Wednesday", later.day, "two of the three busy hours are now past midnight")
    local west = SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, -5 * H, band, cloth, 2000)
    assert.equal("17:00-20:00", west.window)
    assert.equal("Tuesday", west.day)
    local india = SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, 5.5 * H, band, cloth, 2000)
    assert.equal("03:30-06:30", india.window, "22:00 UTC is 03:30 at UTC+5:30")
    assert.equal("Wednesday", india.day)
    assert.equal(24, #r.hours)
    assert.equal(7, #r.days)
  end)

  it("says nothing without enough data", function()
    assert.is_nil(SnipeTimes.forTarget(nil, "/Normal/Horde", NOW, 0, band, cloth, 2000))
    assert.is_nil(SnipeTimes.forTarget(data(), "/PvP/Horde", NOW, 0, band, cloth, 2000), "another market")
    assert.is_nil(SnipeTimes.forTarget(data(), "/Normal/Horde", NOW + 4 * 86400, 0, band, cloth, 2000), "stale")
    assert.is_nil(SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, 0, band, cloth, 1000), "nothing under max")
    assert.is_nil(SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, 0, band, { leather = true }, 2000))
    assert.is_nil(SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, 0, { min = 41 }, cloth, 2000), "no band")
    assert.is_nil(SnipeTimes.forTarget(data(), "/Normal/Horde", NOW, 0, band, { plate = true }, 2000), "no type")
    local gap = data({ hours = week(function(i) return i % 24 == 5 and "0" or "2" end) })
    assert.is_nil(SnipeTimes.forTarget(gap, "/Normal/Horde", NOW, 0, band, cloth, 2000), "05:00 never collected")
    assert.is_nil(SnipeTimes.forTarget(data({ hours = "1;2;" }), "/Normal/Horde", NOW, 0, band, cloth, 2000))
  end)

  it("reads the companion's golden file", function()
    local file = assert(io.open("companion/core/tests/golden/SnipeTimes.lua"))
    local text = file:read("*a")
    file:close()
    local ns = {}
    assert(loadstring(text))("BetterAH", ns)
    local d = ns.SnipeTimesData
    local w = SnipeTimes.week(d, 36, cloth, 1000000)
    assert.equal(1, w[23], "Monday 22:00 UTC: one green each of the 4 weeks")
  end)
end)
