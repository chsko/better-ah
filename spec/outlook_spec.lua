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

describe("Outlook.timingRows (#470)", function()
  local ns = helper.load("BetterAH/Core/SellTimes.lua")
  local Outlook = ns.Outlook
  local now = 1000000
  local sell = { window = "Thu 17:00-20:00", day = "Thursday", compareLabel = "Thu vs now",
    compare = "Price +9%, sales +34%", todo = "Wait until Thu 17:00", low = 798 }
  local buy = { window = "Tue 03:00-06:00", day = "Tuesday", compareLabel = "Tue vs now", low = 510 }
  local fresh = { listed = true, lowest = 544, seen = now - 240 }

  local function flat(rows)
    local out = {}
    for _, r in ipairs(rows) do
      out[#out + 1] = r.line or (r.label .. "=" .. tostring(r.text or r.money))
    end
    return out
  end

  it("lists sell and buy timing, profit at best times and the sell advice for a held item (mockup B)", function()
    local rows = Outlook.timingRows({ sell = sell, buy = buy, current = fresh, now = now, units = 1, held = true })
    assert.same({ "Sell", "Best this week=Thu 17:00-20:00", "Best day=Thursday", "Thu vs now=Price +9%, sales +34%",
      "Buy", "Best this week=Tue 03:00-06:00", "Best day=Tuesday", "Tue vs now=Price -6%",
      "Profit at best times=" .. (Outlook.afterCut(797) - 510), "Advice=Wait until Thu 17:00" }, flat(rows))
    assert.is_true(rows[9].sign)
  end)

  it("prices profit at best times for every unit while Shift is held", function()
    local rows = Outlook.timingRows({ sell = sell, buy = buy, now = now, units = 174, held = true })
    local profit
    for _, r in ipairs(rows) do if r.label == "Profit at best times" then profit = r.money end end
    assert.equal(Outlook.afterCut(797 * 174) - 510 * 174, profit)
  end)

  it("puts profit at best times first and gives buy advice for an item the player doesn't have", function()
    local rows = flat(Outlook.timingRows({ sell = sell, buy = buy, now = now }))
    assert.equal("Profit at best times=" .. (Outlook.afterCut(797) - 510), rows[1])
    assert.equal("Advice=Buy Tue 03:00-06:00", rows[#rows])
    local inside = { window = buy.window, low = 510, inWindow = true, compareLabel = "Now" }
    rows = flat(Outlook.timingRows({ buy = inside, current = { listed = true, lowest = 520, seen = now }, now = now }))
    assert.same({ "Buy", "Best this week=Tue 03:00-06:00", "Now=In the cheapest hours", "Advice=Buy now" }, rows)
  end)

  it("never advises waiting when a listing is already as cheap as the best hours", function()
    local cheap = { listed = true, lowest = 480, seen = now - 60 }
    local rows = flat(Outlook.timingRows({ buy = buy, current = cheap, now = now }))
    assert.equal("Tue vs now=Price +6%", rows[4])
    assert.equal("Advice=Buy now", rows[5])
    local inside = { window = buy.window, low = 510, inWindow = true, compareLabel = "Now" }
    rows = flat(Outlook.timingRows({ buy = inside, current = { listed = true, lowest = 600, seen = now }, now = now }))
    assert.equal("Advice=Wait for a cheaper listing", rows[#rows], "in the hours, but dearer than usual")
  end)

  it("says when now is in the best hours to sell, and falls back to buy advice without sell data", function()
    local best = { rating = 0, window = sell.window, todo = "Post 2h now" }
    assert.same({ "Sell", "Best this week=Thu 17:00-20:00", "Now=In the best hours", "Advice=Post 2h now" },
      flat(Outlook.timingRows({ sell = best, now = now, held = true })))
    local rows = flat(Outlook.timingRows({ buy = buy, now = now, held = true }))
    assert.equal("Advice=Buy Tue 03:00-06:00", rows[#rows])
  end)

  it("leaves out what it doesn't know", function()
    assert.same({}, Outlook.timingRows({ sell = { none = true }, now = now, held = true }))
    local rows = flat(Outlook.timingRows({ buy = buy, current = { listed = true, lowest = 544, seen = now - 7200 },
      now = now, held = true }))
    assert.same({ "Buy", "Best this week=Tue 03:00-06:00", "Best day=Tuesday", "Advice=Buy Tue 03:00-06:00" }, rows,
      "no fresh scan: no vs now; no sell window: no profit at best times")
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
