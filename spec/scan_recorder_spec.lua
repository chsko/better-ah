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
end)
