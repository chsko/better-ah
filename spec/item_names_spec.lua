local helper = require("spec.helper")

describe("ItemNames (#454)", function()
  local ItemNames = helper.load("BetterAH/Core/ItemNames.lua").ItemNames

  local function data()
    return { version = 1, chunks = {
      function(t) t[279271] = "Felblood Soul Bag"; t[7] = "Plain" end,
      function(t) t[5] = "Plain" end,
      function() error("bad chunk") end,
    } }
  end

  it("finds an item by its exact name, case and outer spaces ignored", function()
    assert.same({ 279271, "Felblood Soul Bag" }, { ItemNames.find(data(), "  felblood soul BAG ") })
  end)

  it("picks the lowest ID when names repeat, and skips a broken chunk", function()
    assert.same({ 5, "Plain" }, { ItemNames.find(data(), "plain") })
  end)

  it("finds nothing for a partial name, a blank name or no data", function()
    assert.is_nil(ItemNames.find(data(), "Felblood"))
    assert.is_nil(ItemNames.find(data(), " "))
    assert.is_nil(ItemNames.find(nil, "Plain"))
    assert.is_nil(ItemNames.find({ version = 2, chunks = { function(t) t[1] = "Plain" end } }, "Plain"))
  end)

  it("runs the chunks once", function()
    local d, runs = { version = 1, chunks = {} }, 0
    d.chunks[1] = function(t) runs = runs + 1; t[1] = "A" end
    ItemNames.find(d, "a")
    ItemNames.find(d, "a")
    assert.equal(1, runs)
  end)
end)
