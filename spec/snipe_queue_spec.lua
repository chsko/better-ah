local helper = require("spec.helper")

describe("SnipeQueue", function()
  local Q = helper.load("BetterAH/Core/SnipeQueue.lua").SnipeQueue

  -- Runs a schedule from one time to another, one check every step, over rules (fresh tables each call, as
  -- the engine builds them). Returns checks per key and the longest wait per key.
  local function run(schedule, rulesAt, from, to, step)
    local count, longest, lastAt = {}, {}, {}
    local now = from
    while now < to do
      now = now + step
      local rules = rulesAt(now)
      local r = schedule:next(rules, now)
      if r then
        if lastAt[r.key] then longest[r.key] = math.max(longest[r.key] or 0, now - lastAt[r.key]) end
        lastAt[r.key] = now
        schedule:checked(r.key, rules, now, step)
        count[r.key] = (count[r.key] or 0) + 1
      end
    end
    return count, longest
  end

  local function fixed(list)
    return function()
      local out = {}
      for i, r in ipairs(list) do out[i] = { key = r.key, weight = r.weight } end
      return out
    end
  end

  describe("Schedule", function()
    it("returns nil for no rules", function()
      local s = Q.Schedule.new()
      assert.is_nil(s:next({}, 100))
      assert.is_nil(s:next(nil, 100))
    end)

    it("checks a rule never checked first, in list order", function()
      local s = Q.Schedule.new()
      s:checked("a", { { key = "a", weight = 500 } }, 90)
      local rules = { { key = "a", weight = 500 }, { key = "b", weight = 1 }, { key = "c", weight = 9 } }
      assert.equal("b", s:next(rules, 100).key)
      assert.is_nil(s:last("b"))
      assert.equal(90, s:last("a"))
    end)

    it("checks a rule at or past the floor next, oldest first", function()
      local s = Q.Schedule.new()
      local rules = { { key = "a", weight = 1000 }, { key = "b", weight = 0 }, { key = "c", weight = 0 } }
      s:checked("c", rules, 30)
      s:checked("b", rules, 40)
      s:checked("a", rules, 99)
      assert.equal(60, Q.FLOOR)
      assert.equal("c", s:next(rules, 100).key)
      assert.equal("c", s:next(rules, 90).key) -- exactly FLOOR seconds counts
    end)

    it("shares checks by weight over a run and keeps every rule within the floor", function()
      local count, longest = run(Q.Schedule.new(), fixed({ { key = "big", weight = 300 },
        { key = "mid", weight = 100 }, { key = "zero", weight = 0 } }), 0, 600, 1)
      assert.is_true(count.big > 2.7 * count.mid and count.big < 3.3 * count.mid)
      assert.is_true(count.zero >= 9 and count.zero <= 11) -- about once a minute
      assert.is_true(longest.zero <= Q.FLOOR)
    end)

    it("keeps the shares with 3 s checks and realistic weights", function()
      local count, longest = run(Q.Schedule.new(), fixed({ { key = "de:1", weight = 15000 },
        { key = "item:2", weight = 2000 }, { key = "order:3", weight = 50 } }), 0, 1800, 3)
      assert.is_true(count["de:1"] > 5 * count["item:2"])
      for _, k in ipairs({ "de:1", "item:2", "order:3" }) do assert.is_true(longest[k] <= Q.FLOOR) end
    end)

    it("lets rules with no weight take turns", function()
      local count = run(Q.Schedule.new(), fixed({ { key = "a", weight = 0 }, { key = "b", weight = 0 },
        { key = "c", weight = 0 } }), 0, 120, 1)
      assert.same({ a = 40, b = 40, c = 40 }, count)
    end)

    it("treats a missing or negative weight as zero: checked only at the floor", function()
      local count = run(Q.Schedule.new(), fixed({ { key = "a", weight = -5 }, { key = "b" },
        { key = "c", weight = 1 } }), 0, 120, 1)
      assert.is_true(count.a <= 3 and count.b <= 3)
      assert.is_true(count.c >= 114)
    end)

    it("doesn't let a rule ticked again after a while take every check to catch up", function()
      local all = { { key = "a", weight = 1000 }, { key = "b", weight = 1000 }, { key = "c", weight = 1000 } }
      local s = Q.Schedule.new()
      local function rulesAt(now)
        local out = {}
        for _, r in ipairs(all) do
          if r.key ~= "b" or now <= 60 or now > 900 then out[#out + 1] = { key = r.key, weight = r.weight } end
        end
        return out
      end
      run(s, rulesAt, 0, 900, 3)
      local count = run(s, rulesAt, 900, 1200, 3)
      assert.is_true(count.b <= 40 and count.a >= 30 and count.c >= 30)
    end)

    it("follows a weight that changes", function()
      local w = 0
      local s = Q.Schedule.new()
      local function rulesAt()
        return { { key = "a", weight = 100 }, { key = "b", weight = w } }
      end
      run(s, rulesAt, 0, 120, 1)
      w = 100
      local count = run(s, rulesAt, 120, 240, 1)
      assert.is_true(count.b >= 50 and count.a >= 50)
    end)

    it("shares in turn when there are more rules than the floor allows", function()
      local list = {}
      for i = 1, 25 do list[i] = { key = i, weight = 100 } end
      list[26] = { key = "big", weight = 100000 }
      local count = run(Q.Schedule.new(), fixed(list), 0, 780, 3)
      assert.is_true(count.big <= 12)
      assert.is_true(count[1] >= 9)
    end)
  end)

  describe("every", function()
    it("estimates seconds between checks from each rule's share, capped at the floor", function()
      local rules = { { key = "a", weight = 300 }, { key = "b", weight = 100 }, { key = "z", weight = 0 } }
      local e = Q.every(rules, 1.5)
      -- 3 checks in a minute go to the floor-held zero rule's 1 check; the rest share by weight.
      assert.is_true(e.a < e.b)
      assert.near(e.b / e.a, 3, 0.01)
      assert.equal(Q.FLOOR, e.z)
      assert.is_true(e.a >= 1.5)
    end)

    it("gives every rule the floor when no rule has a weight", function()
      local e = Q.every({ { key = "a", weight = 0 }, { key = "b" } }, 2)
      assert.same({ a = 60, b = 60 }, e)
    end)

    it("gives a lone rule every round", function()
      local e = Q.every({ { key = "a", weight = 5 } }, 2)
      assert.equal(2, e.a)
    end)

    it("says floor-held rules wait longer when there are more of them than checks in a floor", function()
      local rules = {}
      for i = 1, 40 do rules[i] = { key = i, weight = 0 } end
      local e = Q.every(rules, 2)
      assert.equal(80, e[1])
    end)

    it("is empty for no rules", function()
      assert.same({}, Q.every({}, 1))
    end)
  end)

  describe("weight", function()
    it("is a disenchant target's target profit, at least 1c", function()
      assert.equal(15000, Q.weight({ kind = "de", profit = 15000 }))
      assert.equal(1, Q.weight({ kind = "de", profit = 0 }))
      assert.equal(1, Q.weight({ kind = "de" }))
    end)

    it("is an item snipe's market value minus its max", function()
      assert.equal(1950, Q.weight({ kind = "item", mode = "fixed", max = 4500 + 50, value = 6500 }))
      assert.equal(0, Q.weight({ kind = "item", mode = "fixed", max = 9000, value = 6500 }))
      assert.equal(0, Q.weight({ kind = "item", mode = "fixed", max = 9000 }))
    end)

    it("takes a % snipe's max as it is now", function()
      -- 70% of 9g 20s
      assert.equal(27600, Q.weight({ kind = "item", mode = "percent", max = 64400, value = 92000 }))
    end)

    it("is a quarter of market value for an Any price snipe", function()
      assert.equal(25000, Q.weight({ kind = "item", mode = "any", value = 100000 }))
      assert.equal(0, Q.weight({ kind = "item", mode = "any" }))
    end)

    it("is an order's saving under market value on the units it still wants, within its budget", function()
      -- 60 units at 5s 50c max, market 6s 80c: 1s 30c * 60
      assert.equal(7800, Q.weight({ kind = "order", max = 550, value = 680, units = 60, budget = 100000 }))
      -- budget buys only 10 more at max
      assert.equal(1300, Q.weight({ kind = "order", max = 550, value = 680, units = 60, budget = 5500 }))
      assert.equal(0, Q.weight({ kind = "order", max = 550, units = 60, budget = 100000 }))
      assert.equal(0, Q.weight({ kind = "order", max = 700, value = 680, units = 60, budget = 100000 }))
    end)

    it("is 0 for anything else", function()
      assert.equal(0, Q.weight({ kind = "deal" }))
      assert.equal(0, Q.weight(nil))
    end)
  end)

  describe("profitOf", function()
    it("is worth minus price for a disenchant find", function()
      assert.equal(21500, Q.profitOf({ kind = "de", worth = 32000, price = 10500 }))
    end)

    it("is market value minus price for an item find, 0 without a market value", function()
      assert.equal(19500, Q.profitOf({ kind = "item", value = 58000, price = 38500 }))
      assert.equal(0, Q.profitOf({ kind = "item", price = 38500 }))
    end)

    it("is the saving under market value on every unit of an order find", function()
      assert.equal(6800, Q.profitOf({ kind = "order", value = 680, price = 510, count = 40 }))
      assert.equal(0, Q.profitOf({ kind = "order", price = 510, count = 40 }))
    end)

    it("can be negative", function()
      assert.equal(-100, Q.profitOf({ kind = "item", value = 900, price = 1000 }))
    end)
  end)

  describe("rank", function()
    it("puts Any price finds first, then gold profit, then lower price, then older", function()
      local finds = {
        { id = "de", profit = 21500, price = 10500, at = 1 },
        { id = "order", profit = 6800, price = 510, at = 2 },
        { id = "any", any = true, profit = 0, price = 900000, at = 3 },
        { id = "item", profit = 21500, price = 9000, at = 4 },
        { id = "older", profit = 6800, price = 510, at = 0 },
      }
      local ids = {}
      for _, f in ipairs(Q.rank(finds)) do ids[#ids + 1] = f.id end
      assert.same({ "any", "item", "de", "older", "order" }, ids)
    end)

    it("ranks two Any price finds by profit", function()
      local finds = { { id = "a", any = true, profit = 0, price = 5 }, { id = "b", any = true, profit = 9, price = 5 } }
      assert.equal("b", Q.rank(finds)[1].id)
    end)
  end)

  describe("canBuy", function()
    it("refuses one buy dearer than the max per buy (#511), 0 for no limit", function()
      assert.same({ false, "over your max per buy" }, { Q.canBuy(100001, 10 ^ 9, 0, 0, 0, 100000) })
      assert.is_true(Q.canBuy(100000, 10 ^ 9, 0, 0, 0, 100000))
      assert.is_true(Q.canBuy(10 ^ 7, 10 ^ 9, 0, 0, 0, 0))
    end)

    it("allows a buy that keeps gold to keep and the cap", function()
      assert.is_true(Q.canBuy(1000, 50000, 40000, 0, 0))
      assert.is_true(Q.canBuy(1000, 50000, 0, 2000, 1000))
    end)

    it("refuses without enough gold", function()
      local ok, why = Q.canBuy(1000, 500, 0, 0, 0)
      assert.is_false(ok)
      assert.equal("not enough gold", why)
    end)

    it("refuses a buy that would leave less than gold to keep", function()
      local ok, why = Q.canBuy(1000, 50000, 49500, 0, 0)
      assert.is_false(ok)
      assert.equal("it would leave you under the gold you keep", why)
    end)

    it("refuses a buy past a spend cap", function()
      local ok, why = Q.canBuy(1001, 50000, 0, 2000, 1000)
      assert.is_false(ok)
      assert.equal("over your spend cap for this session", why)
    end)

    it("refuses a buy without a price", function()
      local ok, why = Q.canBuy(nil, 50000, 0, 0, 0)
      assert.is_false(ok)
      assert.equal("no price", why)
    end)

    it("treats a cap of 0 as none and an unknown money as enough", function()
      assert.is_true(Q.canBuy(1000, nil, 50000, 0, 999999))
    end)
  end)
end)
