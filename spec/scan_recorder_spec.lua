local helper = require("spec.helper")

local function newDB()
  local ns = helper.load("BetterAH/Core/MarketKey.lua")
  helper.load("BetterAH/Core/MarketValue.lua", ns)
  helper.load("BetterAH/Core/PriceDB.lua", ns)
  return ns.PriceDB.new({}), ns
end

local KEY, NOW = "/1/Horde", 1765900000

local function listings()
  return {
    { item = "i:2589", name = "Linen Cloth", count = 20, buyout = 4000 },
    { item = "i:2589", count = 5, buyout = 400 },
    { item = "i:2592", count = 1, buyout = 999 },
    { item = "i:2592", count = 2, buyout = 1500 },
    { item = "i:2770", name = "Copper Ore", count = 10, buyout = 3000 },
    { item = "i:2770", count = 0, buyout = 3000 },
  }
end

describe("PriceDB:scanRecorder (#549)", function()
  it("records the same prices a slice at a time as recordScan does at once", function()
    local whole = newDB()
    assert.equal(3, whole:recordScan(KEY, NOW, listings()))
    local sliced = newDB()
    local recorder = sliced:scanRecorder(KEY, NOW, listings())
    local steps = 1
    while not recorder:step(1) do steps = steps + 1 end
    assert.is_true(steps > 6, "one listing's work per step")
    assert.equal(3, recorder.items)
    assert.same(whole:items(KEY), sliced:items(KEY))
    assert.equal(NOW, sliced:lastScan(KEY))
    assert.equal(whole:version(KEY), sliced:version(KEY))
  end)

  it("marks the scan only once the last item is recorded", function()
    local db = newDB()
    local recorder = db:scanRecorder(KEY, NOW, listings())
    recorder:step(3)
    assert.is_nil(db:lastScan(KEY))
    local before = db:version(KEY)
    while not recorder:step(1) do end
    assert.equal(NOW, db:lastScan(KEY))
    assert.equal(before + 1, db:version(KEY))
    assert.is_true(recorder:step(1), "stays done")
    assert.equal(before + 1, db:version(KEY), "and counts once")
  end)

  it("asks a name once per item none of whose listings had one", function()
    local db = newDB()
    local asked = {}
    local recorder = db:scanRecorder(KEY, NOW, listings(), { nameOf = function(item)
      asked[#asked + 1] = item
      return "Fine Thread"
    end })
    while not recorder:step(2) do end
    assert.same({ "i:2592" }, asked)
    local names = {}
    for _, row in ipairs(db:items(KEY)) do names[row.item] = row.name end
    assert.equal("Fine Thread", names["i:2592"])
    assert.equal("Linen Cloth", names["i:2589"])
  end)

  it("records an empty scan as a scan", function()
    local db = newDB()
    assert.is_true(db:scanRecorder(KEY, NOW, {}):step(1))
    assert.equal(NOW, db:lastScan(KEY))
  end)

  it("keeps a listing above the most copper a character holds out of the history (#553)", function()
    local db = newDB()
    local troll = { { item = "i:284167", name = "Troll", count = 1, buyout = 99999999999 } }
    db:recordScan(KEY, NOW, troll)
    local row = db:items(KEY)[1]
    assert.equal(99999999999, row.lowest, "still seen, at its price")
    assert.is_nil(db:marketValue(KEY, "i:284167", NOW))
    assert.equal(NOW, db:lastScan(KEY))
  end)

  it("records a 9,999,999g listing where string.format refuses %d past 2^31, as in WoW (#553)", function()
    local db = newDB()
    -- luacheck: push ignore 122
    local real = string.format
    -- WoW's string.format refuses %d past 2^31; this Lua doesn't, so act like WoW here.
    string.format = function(fmt, ...)
      for _, v in ipairs({ ... }) do
        if fmt:find("%%d") and type(v) == "number" and v >= 2 ^ 31 then
          for spec in fmt:gmatch("%%%.?%d*[df]") do
            if spec == "%d" then error("bad argument to 'format' (number has no integer representation)", 0) end
          end
        end
      end
      return real(fmt, ...)
    end
    local ok, err = pcall(db.recordScan, db, KEY, NOW,
      { { item = "i:1", count = 1, buyout = 99999999999 }, { item = "i:2", count = 1, buyout = 5 } })
    string.format = real
    -- luacheck: pop
    assert.is_true(ok, err)
  end)

  it("skips an item that throws and says which, in slices (#553)", function()
    local db, ns = newDB()
    local scanValue = ns.MarketValue.scanValue
    ns.MarketValue.scanValue = function(l)
      if l[1].buyout == 999 then error("bad", 0) end
      return scanValue(l)
    end
    local recorder = db:scanRecorder(KEY, NOW, listings())
    while not recorder:step(2) do end
    ns.MarketValue.scanValue = scanValue
    assert.equal(1, recorder.failed)
    assert.equal("i:2592: bad", recorder.firstError)
    assert.equal(NOW, db:lastScan(KEY))
    local db2, ns2 = newDB()
    ns2.MarketValue.scanValue = function() error("bad", 0) end
    local ok, err = pcall(db2.recordScan, db2, KEY, NOW, listings())
    assert.is_false(ok, "recording in one go still raises it")
    assert.matches("bad", err)
  end)
end)
