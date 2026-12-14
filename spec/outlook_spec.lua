local helper = require("spec.helper")

describe("Outlook", function()
  local Outlook = helper.load("BetterAH/Core/Outlook.lua").Outlook
  local now = 1000000

  it("takes the 5% cut, rounding down", function()
    assert.equal(515, Outlook.afterCut(543))
    assert.equal(0, Outlook.afterCut(1))
    assert.equal(0, Outlook.afterCut(nil))
  end)

  describe("sellPrice", function()
    it("undercuts the cheapest listing of a scan under an hour old by 1c", function()
      local each, est = Outlook.sellPrice({ listed = true, lowest = 544, seen = now - 240 }, 797, now)
      assert.equal(543, each)
      assert.is_false(est)
    end)

    it("matches the player's own auction instead of undercutting it, when it is the cheapest", function()
      local fresh = { listed = true, lowest = 544, seen = now - 240 }
      assert.same({ 544, false }, { Outlook.sellPrice(fresh, 797, now, 544) })
      assert.same({ 543, false }, { Outlook.sellPrice(fresh, 797, now, 600) }, "someone else is cheaper")
      assert.same({ 797, true }, { Outlook.sellPrice(nil, 797, now, 544) }, "no fresh scan: market value")
    end)

    it("never goes below 1c", function()
      assert.equal(1, (Outlook.sellPrice({ listed = true, lowest = 1, seen = now }, 797, now)))
    end)

    it("falls back to market value, marked est., when the scan is an hour old or more", function()
      local each, est = Outlook.sellPrice({ listed = true, lowest = 544, seen = now - 3600 }, 797, now)
      assert.equal(797, each)
      assert.is_true(est)
    end)

    it("falls back to market value when nothing is listed or there is no scan", function()
      assert.same({ 797, true }, { Outlook.sellPrice({ listed = false, seen = now }, 797, now) })
      assert.same({ 797, true }, { Outlook.sellPrice(nil, 797, now) })
    end)

    it("has no price without a fresh listing or a market value", function()
      assert.is_nil(Outlook.sellPrice(nil, nil, now))
      assert.is_nil(Outlook.sellPrice({ listed = true, lowest = 544, seen = now - 7200 }, 0, now))
    end)
  end)

  describe("profitNow", function()
    local fresh = { listed = true, lowest = 544, seen = now - 240 }

    it("is what selling now brings after the cut, less the cost (Swiftthistle: -59c each)", function()
      local p, est = Outlook.profitNow(fresh, 797, now, 574, 1)
      assert.equal(515 - 574, p)
      assert.is_false(est)
    end)

    it("prices several units together, taking the cut on the total", function()
      assert.equal(Outlook.afterCut(543 * 12) - 574 * 12, (Outlook.profitNow(fresh, 797, now, 574, 12)))
    end)

    it("uses market value, marked est., without a fresh scan (the old tooltip's +1s83)", function()
      local p, est = Outlook.profitNow(nil, 797, now, 574, 1)
      assert.equal(183, p)
      assert.is_true(est)
    end)

    it("passes the player's own price through", function()
      assert.equal(Outlook.afterCut(544) - 574, (Outlook.profitNow(fresh, 797, now, 574, 1, 544)))
    end)

    it("is nil without a cost or a price", function()
      assert.is_nil(Outlook.profitNow(fresh, 797, now, nil, 1))
      assert.is_nil(Outlook.profitNow(nil, nil, now, 574, 1))
    end)
  end)
end)

describe("Outlook in the .toc", function()
  it("loads before every file that reads ns.Outlook while it loads", function()
    local order, at = {}, nil
    for line in io.lines("BetterAH/BetterAH.toc") do
      if line:match("%.lua$") and not line:match("^#") then
        order[#order + 1] = line
        if line == "Core/Outlook.lua" then at = #order end
      end
    end
    assert.is_not_nil(at)
    for i, file in ipairs(order) do
      local f = io.open("BetterAH/" .. file)
      if f then
        for line in f:lines() do
          -- A top-level line (not indented) runs while the file loads.
          if line:match("^[^%s%-].*ns%.Outlook") then
            assert.is_true(i > at, file .. " reads ns.Outlook before Core/Outlook.lua loads")
          end
        end
        f:close()
      end
    end
  end)
end)
