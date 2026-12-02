local helper = require("spec.helper")

describe("Sniper", function()
  local ns = helper.load("BetterAH/Core/Money.lua")
  helper.load("BetterAH/Core/Targets.lua", ns)
  helper.load("BetterAH/Core/Sniper.lua", ns)
  local Sniper = ns.Sniper
  local band = { min = 26, max = 30, required = { min = 21, max = 25 } }

  local function target(types)
    local set = {}
    for _, id in ipairs(types) do set[id] = true end
    return { types = set, band = 26, profit = { kind = "percent", amount = 10 }, enabled = true }
  end

  it("knows the most a target pays per class (#285)", function()
    local row = { armor = { net = 10000 }, weapon = { net = 30000 } }
    assert.same({ armor = 9000 }, Sniper.classMax(target({ "cloth" }), row))
    assert.same({ armor = 9000, weapon = 27000 }, Sniper.classMax(target({ "cloth", "onehand" }), row))
    assert.same({}, Sniper.classMax(target({ "cloth" }), { weapon = { net = 30000 } }), "no armor worth known")
  end)

  it("reads on until each class's cheapest in the band is read, for Profit now (#279)", function()
    local t = target({ "cloth", "onehand" })
    local classes = { [1] = "armor", [2] = "weapon", [3] = "armor" }
    local function classOf(id) return classes[id] end
    local results = {
      { itemKey = { itemID = 3, itemLevel = 20 }, minPrice = 100 }, -- out of the band
      { itemKey = { itemID = 1, itemLevel = 27 }, minPrice = 200 },
      { itemKey = { itemID = 4, itemLevel = 27 }, minPrice = 900 }, -- not one of its types
    }
    local stop, state = Sniper.stopper(t, band, { classMax = { armor = 500, weapon = 500 }, classOf = classOf })
    assert.is_false(stop(results), "past the max, but no weapon in the band read yet")
    assert.equal("no weapon in the band yet", state.why)
    results[#results + 1] = { itemKey = { itemID = 2, itemLevel = 28 }, minPrice = 950 }
    assert.is_true(stop(results), "both classes' cheapest read, and past the max")
    local armorOnly = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 500 }, classOf = classOf })
    assert.is_true(armorOnly({ results[1], results[2], results[3] }))
    armorOnly = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 500 }, classOf = classOf })
    assert.is_false(armorOnly({ results[1], results[3] }), "nothing of its own in the band yet")
  end)

  it("stops once a check has its lookups, though most results are under the max (#285)", function()
    local function classOf() return "armor" end
    local function maxOf() return 5000 end
    local results = {}
    for i = 1, 6 do results[i] = { itemKey = { itemID = i, itemLevel = 27 }, minPrice = 100 * i } end
    local looked = { [1] = true }
    local stop, state = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 5000 }, classOf = classOf,
      maxOf = maxOf, skip = function(key) return looked[key.itemID] end })
    assert.is_false(stop({ results[1], results[2], results[3], results[4] }), "one was looked up lately")
    assert.equal("3 armor to look up, still under its max", state.why)
    assert.is_true(stop(results))
    assert.equal("5 armor to look up", state.why)
    stop, state = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 5000 }, classOf = classOf,
      maxOf = maxOf })
    assert.is_true(stop({ results[2], results[1], results[3], results[4], results[5] }))
    assert.equal("4 armor to look up (1 favorite first)", state.why)
    stop, state = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 5000 }, classOf = classOf,
      maxOf = maxOf })
    assert.is_false(stop({ results[2], results[1], results[3], results[2], results[4] }))
    assert.equal("2 armor to look up, still under its max", state.why)
  end)

  it("describes a browse's sorted runs for the log (#295)", function()
    local function r(p) return { itemKey = { itemID = 1 }, minPrice = p } end
    assert.equal("1-2 900..15999, 3-5 100..300, 7-7 50..50",
      Sniper.runs({ r(900), r(15999), r(100), r(200), r(300), r(0), r(50) }))
    assert.equal("1-1 3..3, 2-2 2..2, +1 more", Sniper.runs({ r(3), r(2), r(1) }, 2))
    assert.equal("", Sniper.runs({}))
  end)

  it("reads favorites first in a browse as their own sorted block (#287)", function()
    local function classOf() return "armor" end
    local function maxOf() return 5000 end
    local results = {
      { itemKey = { itemID = 7, itemLevel = 27 }, minPrice = 4000 }, -- favorites, in no price order (#293)
      { itemKey = { itemID = 9, itemLevel = 27 }, minPrice = 900 },
      { itemKey = { itemID = 8, itemLevel = 27 }, minPrice = 15999 },
    }
    for i = 1, 4 do results[#results + 1] = { itemKey = { itemID = i, itemLevel = 27 }, minPrice = 100 * i } end
    local stop, state = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 5000 }, classOf = classOf,
      maxOf = maxOf })
    assert.is_true(stop(results))
    assert.equal("4 armor to look up (3 favorites first)", state.why)
    local few = { results[1], results[2], results[3], results[4], results[5], results[6] }
    stop, state = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 5000 }, classOf = classOf,
      maxOf = maxOf })
    assert.is_false(stop(few), "favorites don't count toward the lookups: cheaper ones may be on the next page")
    assert.equal("3 armor to look up, still under its max", state.why)
    local late = {}
    for i = 1, Sniper.FAVORITES_WITHIN do late[i] = { itemKey = { itemID = 1, itemLevel = 20 }, minPrice = i } end
    late[#late + 1] = { itemKey = { itemID = 1, itemLevel = 27 }, minPrice = 1 }
    stop, state = Sniper.stopper(target({ "cloth" }), band, { classMax = { armor = 5000 }, classOf = classOf,
      maxOf = maxOf })
    assert.is_false(stop(late), "a drop past the favorites block reads every page")
    assert.equal("out of price order at result 101 (1 after 100)", state.why)
  end)

  it("reads on for a weapon that could be more profitable than the armor read so far (#285)", function()
    local classes = { [1] = "armor", [2] = "armor", [3] = "armor", [4] = "armor", [5] = "weapon", [6] = "weapon" }
    local function classOf(id) return classes[id] end
    local function maxOf(id) return classes[id] == "weapon" and 20000 or 1000 end
    local results = {}
    for i = 1, 5 do results[i] = { itemKey = { itemID = i, itemLevel = 27 }, minPrice = 100 * i } end
    local stop, state = Sniper.stopper(target({ "cloth", "onehand" }), band, { classOf = classOf, maxOf = maxOf,
      classMax = { armor = 1000, weapon = 20000 } })
    assert.is_false(stop(results), "4 armor, but only one weapon and under its max")
    assert.equal("1 weapon to look up, still under its max", state.why)
    results[6] = { itemKey = { itemID = 6, itemLevel = 27 }, minPrice = 25000 }
    assert.is_true(stop(results), "past the weapon max")
    assert.equal("1 weapon to look up, 4 armor to look up", state.why)
  end)

  it("looks up the most profitable first, not the cheapest (#285)", function()
    local maxes = { [1] = 1000, [2] = 20000 }
    local out = Sniper.candidates(band, {
      { itemKey = { itemID = 1, itemLevel = 27 }, minPrice = 500 },
      { itemKey = { itemID = 2, itemLevel = 27 }, minPrice = 5000 },
    }, function(id) return maxes[id] end)
    assert.equal(2, out[1].itemKey.itemID, "15,000 under its max beats 500 under")
  end)

  it("browses a target's greens by type and required level, cheapest first", function()
    local q = Sniper.browseQuery(target({ "cloth", "ranged" }), band)
    assert.equal(21, q.minLevel)
    assert.equal(25, q.maxLevel)
    assert.same({ 8 }, q.filters)
    assert.same({ sortOrder = 0, reverseSort = false }, q.sorts[1])
    assert.same({ sortOrder = 1, reverseSort = false }, q.sorts[2], "Price alone came back unsorted (#297)")
    assert.equal(6, #q.itemClassFilters, "cloth, then five ranged subclasses")
    assert.same({ classID = 4, subClassID = 1 }, q.itemClassFilters[1])
    assert.same({ classID = 2, subClassID = 19 }, q.itemClassFilters[6])
    local top = Sniper.browseQuery(target({ "plate" }), { min = 61, max = 99, required = { min = 56, max = 94 } })
    assert.equal(56, top.minLevel)
    assert.is_nil(top.maxLevel, "the open top band has no ceiling")
    assert.is_nil(Sniper.browseQuery(target({}), band), "no types, nothing to browse")
  end)

  it("picks the cheap browse results in the band, cheapest first, a few at a time", function()
    local function result(id, level, price)
      return { itemKey = { itemID = id, itemLevel = level }, minPrice = price }
    end
    local maxOf = function(id) if id == 9 then return nil end return 1000 end
    local out = Sniper.candidates(band, {
      result(1, 28, 900), result(2, 28, 1001), result(3, 31, 10), result(4, 25, 10), result(9, 28, 5),
      result(5, 26, 300), result(6, 30, 400), result(7, 27, 500), result(8, 29, 600), result(10, 28, 0),
    }, maxOf)
    local ids = {}
    for i, c in ipairs(out) do ids[i] = c.itemKey.itemID end
    assert.same({ 5, 6, 7, 8 }, ids, "over max, out of band, worthless and free results are left out")
    assert.equal(1000, out[1].max)
    assert.same({}, Sniper.candidates(band, nil, maxOf))
  end)

  it("reads the item level from the item's details when the key has none", function()
    local results = { { itemKey = { itemID = 1, itemLevel = 0 }, minPrice = 500 },
      { itemKey = { itemID = 2, itemLevel = 0 }, minPrice = 600 }, { itemKey = { itemID = 3 }, minPrice = 700 } }
    local maxOf = function() return 1000 end
    local levels = { [1] = 28, [2] = 40 }
    local function levelOf(id) return levels[id] end
    assert.equal(0, #Sniper.candidates(band, results, maxOf), "no level, no guess")
    local out = Sniper.candidates(band, results, maxOf, nil, levelOf)
    assert.equal(1, #out)
    assert.equal(1, out[1].itemKey.itemID)
    assert.equal(1, #Sniper.near(band, results, maxOf, levelOf))
    local wrongKey = { { itemKey = { itemID = 1, itemLevel = 23 }, minPrice = 500 } }
    assert.equal(1, #Sniper.candidates(band, wrongKey, maxOf, nil, levelOf), "the details win over the key")
  end)

  it("lists the results nearest their max price, buyable ones first", function()
    local function result(id, level, price)
      return { itemKey = { itemID = id, itemLevel = level }, minPrice = price }
    end
    local maxOf = function(id) if id == 9 then return nil end return 1000 end
    local a = Sniper.near(band, { result(1, 28, 820), result(2, 28, 1300), result(3, 31, 10), result(9, 28, 5),
      result(4, 27, 1010) }, maxOf)
    assert.equal(3, #a, "out of band and unknown worth left out")
    assert.equal(180, a[1].delta)
    local b = Sniper.near(band, { result(5, 26, 990), result(6, 26, 2000), result(7, 26, 999) }, maxOf)
    local ids = {}
    for i, e in ipairs(Sniper.closest({ a, b }, 5)) do ids[i] = e.itemKey.itemID end
    assert.same({ 1, 5, 7, 4, 2 }, ids, "under the max (most first), then over it (closest first), five at most")
    assert.equal(6, #Sniper.closest({ a, b }), "up to 20 by default (#201)")
    assert.same({}, Sniper.closest({}))
  end)

  it("tells which closest entries are new or changed since the last list (#201)", function()
    local function e(id, price, max, under)
      return { itemKey = { itemID = id, itemLevel = 28 }, minPrice = price, max = max, target = under or "T" }
    end
    local changed, prev = Sniper.changes(nil, { e(1, 900, 1000), e(2, 1200, 1000) })
    assert.same({}, changed, "nothing to compare the first list with")
    changed, prev = Sniper.changes(prev, { e(1, 900, 1000), e(2, 1100, 1000), e(3, 50, 1000), e(1, 900, 1000, "U") })
    assert.same({ [Sniper.nearKey(e(2))] = true, [Sniper.nearKey(e(3))] = true,
      [Sniper.nearKey(e(1, 0, 0, "U"))] = true }, changed,
      "a moved price, a new item, and the same item under another target")
    changed = Sniper.changes(prev, { e(1, 900, 1200), e(2, 1100, 1000) })
    assert.same({ [Sniper.nearKey(e(1))] = true }, changed, "an edited max counts too; a dropped entry doesn't")
  end)

  it("gives every browse result one reason, so the counts add up", function()
    local function result(id, level, price)
      return { itemKey = { itemID = id, itemLevel = level }, minPrice = price }
    end
    local reasons = { [1] = { nil, "loading" }, [2] = { nil, "type" }, [4] = { nil, "worth" }, [5] = { 0 },
      [6] = { 1000 }, [7] = { 1000 } }
    local reasonOf = function(id) local r = reasons[id] or { 1000 } return r[1], r[2] end
    local results = { result(1, 28, 10), result(2, 28, 10), result(3, 40, 10), result(4, 28, 10),
      result(5, 28, 10), result(6, 28, 0), result(7, 28, 900), { minPrice = 5 } }
    local why = Sniper.why(band, results, reasonOf)
    assert.same({ loading = 1, type = 1, band = 1, worth = 1, profit = 1, price = 1, fits = 1, unreadable = 1 }, why)
    local total = 0
    for _, n in pairs(why) do total = total + n end
    assert.equal(#results, total)
    assert.same({}, Sniper.why(band, nil, reasonOf))
  end)

  it("buys other sellers' buyouts at or under the max", function()
    local out = Sniper.buys({
      { auctionID = 1, unit = 900, count = 1, ownCount = 0 },
      { auctionID = 2, unit = 1000, count = 1, ownCount = 0 },
      { auctionID = 3, unit = 1001, count = 1, ownCount = 0 },
      { auctionID = 4, unit = 500, count = 1, ownCount = 1 },
      { unit = 500, count = 1, ownCount = 0 },
      { auctionID = 6, unit = 0, count = 1, ownCount = 0 },
    }, 1000)
    assert.equal(2, #out)
    assert.equal(1, out[1].auctionID)
    assert.equal(2, out[2].auctionID)
  end)

  describe("Session", function()
    it("queues finds once, most profit first", function()
      local s = Sniper.Session.new(nil, 100)
      assert.is_true(s:add({ auctionID = 1, name = "A", price = 900, worth = 1000 }))
      assert.is_true(s:add({ auctionID = 2, name = "B", price = 500, worth = 1000 }))
      assert.is_false(s:add({ auctionID = 1, name = "A", price = 900, worth = 1000 }), "already seen")
      assert.equal(2, s:next().auctionID)
      assert.equal(500, s:next().profit)
      s:pass(110, 2)
      assert.equal(1, s:next().auctionID)
      assert.is_false(s:add({ auctionID = 2, name = "B", price = 500, worth = 1000 }), "a pass lasts the session")
      assert.equal("passed", s.saved.log[1].kind)
    end)

    it("drops finds whose target is gone or now asks for more profit (#206)", function()
      local s = Sniper.Session.new(nil, 100)
      local kept, blank = { band = 31 }, { band = 26 }
      local keyA, keyB = { itemID = 5 }, { itemID = 6 }
      s:add({ auctionID = 1, name = "A", price = 900, worth = 1420, itemKey = keyA, source = kept })
      s:add({ auctionID = 2, name = "B", price = 950, worth = 1000, itemKey = keyB, source = blank })
      s:add({ auctionID = 3, name = "C", price = 1200, worth = 1420, itemKey = keyA, source = kept })
      s:lookedUp(keyB, 950, 100)
      local maxes = { [kept] = 1000 } -- the blank target was deleted; kept now pays at most 1000
      assert.equal(2, s:keep(function(f) return maxes[f.source] end))
      assert.equal(1, #s.finds)
      assert.equal(1, s:next().auctionID)
      assert.equal(1000, s:next().max, "the max is the target's current one")
      assert.is_false(s:fresh(keyB, 950, 101), "its item is looked up again")
      assert.is_true(s:add({ auctionID = 2, name = "B", price = 950, worth = 1000, itemKey = keyB, source = kept }),
        "not written off: another target may still want it")
    end)

    it("leaves the find a buy waits on alone", function()
      local s = Sniper.Session.new(nil, 100)
      local f = { auctionID = 1, name = "A", price = 900, worth = 1420 }
      s:add(f)
      assert.equal(0, s:keep(function() return nil end, f))
      assert.equal(f, s:next())
    end)

    it("counts what it bought and logs what it missed", function()
      local saved = {}
      local s = Sniper.Session.new(saved, 100)
      local a = { auctionID = 1, name = "A", price = 900, worth = 1420 }
      local b = { auctionID = 2, name = "B", price = 600, worth = 1000 }
      s:add(a)
      s:add(b)
      s:bought(120, a)
      s:missed(130, b, "sold to someone else")
      assert.is_nil(s:next())
      assert.same({ started = 100, spent = 900, bought = 1, worth = 1420, profit = 520 }, s:summary())
      assert.equal(900, saved.spent, "kept in the saved table")
      assert.same({ time = 130, kind = "missed", name = "B", price = 600, note = "sold to someone else" }, saved.log[1])
      assert.equal("bought", saved.log[2].kind)
      local again = Sniper.Session.new(saved, 999)
      assert.equal(100, again:summary().started, "a /reload keeps the session")
    end)

    it("keeps a find that was never sent, and lets one with no answer be found again", function()
      local s = Sniper.Session.new(nil, 100)
      local key = { itemID = 5, itemLevel = 28 }
      local a = { auctionID = 1, name = "A", price = 900, worth = 1420, itemKey = key }
      s:add(a)
      s:lookedUp(key, 900, 100)
      s:missed(110, a, "the game blocked UNKNOWN()", "unsent")
      assert.equal(a, s:next(), "still next, to buy again")
      assert.equal("unsent", s.saved.log[1].kind)
      s:missed(120, a, "no answer from the auction house", "unknown")
      assert.is_nil(s:next())
      assert.is_false(s:fresh(key, 900, 121), "its item is looked up again on the next check")
      assert.is_true(s:add({ auctionID = 1, name = "A", price = 900, worth = 1420, itemKey = key }),
        "still listed: it comes back")
    end)

    it("logs a buy that wasn't sent once per reason, and writes off a refused one", function()
      local s = Sniper.Session.new(nil, 100)
      local key = { itemID = 5 }
      local a = { auctionID = 1, name = "A", price = 900, worth = 1420, itemKey = key }
      s:add(a)
      s:missed(110, a, "busy", "unsent")
      s:missed(111, a, "busy", "unsent")
      assert.equal(1, #s.saved.log, "a second try for the same reason isn't logged again")
      s:missed(112, a, "blocked", "unsent")
      assert.equal(2, #s.saved.log)
      s:lookedUp(key, 900, 112)
      s:missed(113, a, "sold to someone else", "refused")
      assert.is_false(s:add({ auctionID = 1, name = "A", price = 900, worth = 1420, itemKey = key }),
        "a refused auction doesn't come back")
      assert.is_true(s:fresh(key, 900, 114))
    end)

    it("drops the rest of an item's finds when one is already gone, and looks the item up again", function()
      local s = Sniper.Session.new(nil, 100)
      local key, other = { itemID = 5 }, { itemID = 6 }
      local a = { auctionID = 1, name = "A", price = 900, worth = 1420, itemKey = key }
      s:add(a)
      s:add({ auctionID = 2, name = "A", price = 900, worth = 1420, itemKey = { itemID = 5 } })
      s:add({ auctionID = 3, name = "A", price = 900, worth = 1420, itemKey = key })
      s:add({ auctionID = 4, name = "B", price = 900, worth = 1000, itemKey = other })
      s:lookedUp(key, 900, 100)
      assert.equal(2, s:missed(110, a, "already gone", "gone"))
      assert.equal(1, #s.finds, "only the other item's find is left")
      assert.equal(4, s:next().auctionID)
      assert.equal("already gone. Dropped 2 more from the same search; looking again", s.saved.log[1].note)
      assert.equal(1, #s.saved.log, "one line for the lot")
      assert.is_false(s:fresh(key, 900, 111), "the item is looked up again")
      assert.is_false(s:add(a), "the gone auction doesn't come back")
      assert.is_true(s:add({ auctionID = 2, name = "A", price = 900, worth = 1420, itemKey = key }),
        "the dropped ones come back if they are still listed")
    end)

    it("writes off every find of an item a new read no longer lists, in one line (#304)", function()
      local s = Sniper.Session.new(nil, 100)
      local key = { itemID = 5 }
      for id = 1, 4 do s:add({ auctionID = id, name = "A", price = 3760, worth = 4329, itemKey = key }) end
      s:add({ auctionID = 5, name = "A", price = 3900, worth = 4329, itemKey = { itemID = 5 } })
      s:add({ auctionID = 6, name = "B", price = 3760, worth = 4329, itemKey = { itemID = 6 } })
      local buying = s.finds[4]
      -- The read lists auction 5 (and dearer ones), not 1-4: someone else bought the batch at 37s 60c.
      local n = s:delisted(110, key, { { auctionID = 5, unit = 3900 }, { auctionID = 9, unit = 3849 } },
        "already gone", buying)
      assert.equal(3, n, "the one whose buy is out is left alone")
      local left = {}
      for _, f in ipairs(s.finds) do left[#left + 1] = f.auctionID end
      table.sort(left)
      assert.same({ buying.auctionID, 5, 6 }, left)
      assert.equal(1, #s.saved.log, "one line for the lot")
      assert.equal("missed", s.saved.log[1].kind)
      assert.equal("already gone. 2 more of the same item were gone too", s.saved.log[1].note)
      assert.is_false(s:add({ auctionID = 1, name = "A", price = 3760, worth = 4329, itemKey = key }),
        "a gone auction doesn't come back")
    end)

    it("keeps finds a read of their item doesn't reach (#304)", function()
      local s = Sniper.Session.new(nil, 100)
      local key = { itemID = 5 }
      s:add({ auctionID = 1, name = "A", price = 3760, worth = 4329, itemKey = key })
      s:add({ auctionID = 2, name = "A", price = 3900, worth = 4329, itemKey = key })
      -- Only the first page came back: nothing at or past 39s, so auction 2 may still be listed.
      assert.equal(1, s:delisted(110, key, { { auctionID = 7, unit = 3800 } }, "already gone"))
      assert.equal(2, s:next().auctionID)
      assert.equal("already gone", s.saved.log[1].note)
      assert.equal(0, s:delisted(111, key, {}, "already gone"), "an empty read says nothing")
      -- A read that ends at 39s may have more at 39s on its next page.
      assert.equal(0, s:delisted(112, key, { { auctionID = 8, unit = 3900 } }, "already gone"))
      assert.equal(2, s:next().auctionID)
      assert.equal(1, #s.saved.log)
    end)

    it("logs one gone auction plainly when nothing else from its search waits", function()
      local s = Sniper.Session.new(nil, 100)
      local a = { auctionID = 1, name = "A", price = 900, worth = 1420, itemKey = { itemID = 5 } }
      s:add(a)
      assert.equal(0, s:missed(110, a, "already gone", "gone"))
      assert.equal("already gone", s.saved.log[1].note)
    end)

    it("says what is left from an item's lookup once some are bought or gone (#145)", function()
      local s = Sniper.Session.new(nil, 100)
      local key = { itemID = 5 }
      assert.is_nil(s:cheapest(key), "no lookup yet")
      s:lookedUp(key, 900, 100)
      s:sawListings(key, { { auctionID = 1, unit = 900 }, { auctionID = 2, unit = 950 },
        { auctionID = 3, unit = 800, ownCount = 1 }, { auctionID = 4, unit = 1000 } })
      assert.equal(900, s:cheapest(key), "your own auction doesn't count")
      s:bought(101, { auctionID = 1, name = "A", price = 900 })
      assert.equal(950, s:cheapest(key))
      s:missed(102, { auctionID = 2, name = "A", price = 950 }, "already gone", "gone")
      s:lookedUp(key, 900, 102)
      s:sawListings(key, { { auctionID = 2, unit = 950 }, { auctionID = 4, unit = 1000 } })
      assert.equal(1000, s:cheapest(key), "a gone auction still in a newer lookup is left out")
      s:missed(103, { auctionID = 4, name = "A", price = 1000 }, "no", "refused")
      assert.is_false(s:cheapest(key), "nothing left")
    end)

    it("counts a listing of several items down one buy at a time (#145)", function()
      local s = Sniper.Session.new(nil, 100)
      local key = { itemID = 5 }
      s:lookedUp(key, 900, 100)
      s:sawListings(key, { { auctionID = 1, unit = 900, count = 2 }, { auctionID = 2, unit = 1000 } })
      s:bought(101, { auctionID = 1, name = "A", price = 900 })
      assert.equal(900, s:cheapest(key), "one of the two is still up")
      s:bought(102, { auctionID = 1, name = "A", price = 900 })
      assert.equal(1000, s:cheapest(key))
    end)

    it("keeps an item's full name from a lookup's links (#147)", function()
      local s = Sniper.Session.new(nil, 100)
      local key = { itemID = 5, itemSuffix = 3 }
      assert.is_nil(s:nameOf(key))
      s:sawListings(key, { { auctionID = 1, unit = 900, link = "|cff1eff00|Hitem:5::|h[Gloves of the Eagle]|h|r" } })
      assert.equal("Gloves of the Eagle", s:nameOf(key), "kept even without a lookup to price from")
      assert.is_nil(s:nameOf({ itemID = 5 }), "another suffix is another key")
    end)

    it("keeps the log short", function()
      local s = Sniper.Session.new(nil, 0)
      for i = 1, Sniper.LOG_LINES + 5 do s:log(i, "passed", { name = "X" .. i }) end
      assert.equal(Sniper.LOG_LINES, #s.saved.log)
      assert.equal("X" .. (Sniper.LOG_LINES + 5), s.saved.log[1].name, "newest first")
    end)

    it("stops buying at the spend cap and above the gold to keep", function()
      local s = Sniper.Session.new({ spent = 4000 }, 0)
      assert.is_true(s:canBuy(1000, 100000, 5000, 0))
      local ok, why = s:canBuy(1001, 100000, 5000, 0)
      assert.is_false(ok)
      assert.equal("over your spend cap for this session", why)
      assert.is_true(s:canBuy(50000, 100000, 0, 0), "0: no cap")
      ok, why = s:canBuy(1000, 20500, 0, 20000)
      assert.is_false(ok)
      assert.equal("it would leave you under the gold you keep", why)
      ok, why = s:canBuy(1000, 500, 0, 0)
      assert.is_false(ok)
      assert.equal("not enough gold", why)
    end)

    it("counts a buy with no answer toward the spend cap until it settles (#163)", function()
      local s = Sniper.Session.new({ spent = 0 }, 0)
      local a = { auctionID = 1, name = "A", price = 3000, itemKey = { itemID = 9 } }
      s:add(a)
      s:missed(10, a, "no answer from the auction house", "unknown")
      local ok, why = s:canBuy(3000, 100000, 5000, 0, 20)
      assert.is_false(ok, "both could go through and pass the cap")
      assert.equal("over your spend cap for this session if buys still waiting for an answer went through", why)
      assert.is_true(s:canBuy(2000, 100000, 5000, 0, 20), "room for both")
      assert.is_true(s:canBuy(3000, 100000, 0, 0, 20), "no cap")
      s:bought(30, a) -- the late confirmation
      assert.equal(3000, s.saved.spent)
      assert.equal(0, s:heldSpend(30), "counted once, as spent")
      assert.is_false(s:canBuy(3000, 100000, 5000, 0, 30))

      local b = { auctionID = 2, name = "B", price = 1000, itemKey = { itemID = 9 } }
      s:add(b)
      s:missed(40, b, "the auction house closed", "closed")
      assert.equal(1000, s:heldSpend(41))
      s:lookedUp({ itemID = 9 }, 1000, 50)
      s:sawListings({ itemID = 9 }, { { auctionID = 2, unit = 1000, count = 1 } })
      assert.equal(0, s:heldSpend(51), "still listed: it wasn't bought")

      local c = { auctionID = 3, name = "C", price = 1500, itemKey = { itemID = 9 } }
      s:add(c)
      s:missed(60, c, "no answer from the auction house", "unknown")
      assert.equal(1500, s:heldSpend(60 + Sniper.HOLD - 1))
      assert.equal(0, s:heldSpend(60 + Sniper.HOLD), "let go after a while")
    end)

    it("keeps holding a buy from an auction of several items that a lookup shows with fewer (#163)", function()
      local s = Sniper.Session.new({ spent = 0 }, 0)
      local key = { itemID = 9 }
      s:lookedUp(key, 1000, 0)
      s:sawListings(key, { { auctionID = 5, unit = 1000, count = 3 } })
      local a = { auctionID = 5, name = "A", price = 1000, itemKey = key }
      s:add(a)
      s:missed(10, a, "no answer from the auction house", "unknown")
      s:lookedUp(key, 1000, 20)
      s:sawListings(key, { { auctionID = 5, unit = 1000, count = 2 } })
      assert.equal(1000, s:heldSpend(21), "one item fewer: it may be ours")
      s:sawListings(key, { { auctionID = 5, unit = 1000, count = 3 } })
      assert.equal(0, s:heldSpend(22))
    end)
  end)
end)

describe("SnipeAPI", function()
  local fake = require("spec.fake_client")

  local function setup()
    local env = fake.new()
    local ns = helper.load("BetterAH/Core/Money.lua")
    helper.load("BetterAH/Game/PostingAPI.lua", ns)
    helper.load("BetterAH/Game/SnipeAPI.lua", ns)
    ns.PostingAPI.install(env, ns)
    local api = ns.SnipeAPI.install(env, ns)
    return env, api, ns
  end

  it("browses once the auction house is open and answers with the results", function()
    local env, api = setup()
    local got, why
    api:browse({ searchString = "" }, function(r, w) got, why = r, w end)
    assert.is_nil(got)
    assert.equal("the auction house is closed", why)
    env.openAuctionHouse()
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    api:browse({ searchString = "" }, function(r, w) got, why = r, w end)
    env.runTimers()
    assert.equal(1, #env.browses)
    assert.equal(5, got[1].minPrice)
    assert.is_nil(why)
  end)

  it("knows whether an item was read since the last browse, any addon's (#273)", function()
    local env = fake.new()
    -- hooksecurefunc as the client does it: the original runs first, then the hook.
    env.hooksecurefunc = function(t, name, fn)
      local original = t[name]
      t[name] = function(...)
        local a, b = original(...)
        fn(...)
        return a, b
      end
    end
    local ns = helper.load("BetterAH/Core/Money.lua")
    helper.load("BetterAH/Game/PostingAPI.lua", ns)
    helper.load("BetterAH/Game/SnipeAPI.lua", ns)
    ns.PostingAPI.install(env, ns)
    local api = ns.SnipeAPI.install(env, ns)
    env.openAuctionHouse()
    local key = { itemID = 5001, itemLevel = 28 }
    env.listings[5001] = { item = true, level = 28, { buyoutAmount = 900, auctionID = 77 } }
    assert.is_false(api:fresh(key), "never read")
    api:auctions(key, function() end)
    env.runTimers()
    assert.is_true(api:fresh(key))
    assert.is_false(api:fresh({ itemID = 5001, itemLevel = 30 }), "another item level is another item")
    env.C_AuctionHouse.SendBrowseQuery({}) -- another addon's browse
    env.runTimers()
    assert.is_false(api:fresh(key))
    api:auctions(key, function() end)
    env.runTimers()
    api:browse({}, function() end)
    env.runTimers()
    assert.is_false(api:fresh(key), "our own browse")
    assert.equal(2, api.browses, "counted once, through the hook")
  end)

  it("reads every page of a browse, up to a cap", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    env.browsePages = { { { itemKey = { itemID = 2 }, minPrice = 6 } }, { { itemKey = { itemID = 3 }, minPrice = 7 } } }
    local got
    api:browse({}, function(r) got = r end)
    env.runTimers()
    assert.equal(3, #got, "the first page and two more")
    assert.equal(3, got[3].itemKey.itemID)
    assert.equal(2, env.moreBrowses)
    env.browsePages = {}
    for i = 1, api.MAX_PAGES + 2 do env.browsePages[i] = { { itemKey = { itemID = 100 + i }, minPrice = 1 } } end
    api:browse({}, function(r) got = r end)
    env.runTimers()
    assert.equal(1 + api.MAX_PAGES, #got, "no more than MAX_PAGES extra pages")
  end)

  it("reads no more pages once the caller has enough (#279)", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    env.browsePages = { { { itemKey = { itemID = 2 }, minPrice = 60 } },
      { { itemKey = { itemID = 3 }, minPrice = 70 } } }
    local got
    api:browse({}, function(r) got = r end, function(r) return r[#r].minPrice > 50 end)
    env.runTimers()
    assert.equal(2, #got, "the first page, and the one that went past 50")
    assert.equal(1, env.moreBrowses)
  end)

  it("sends no item search on top of a browse, and the browse none on top of a search (#279)", function()
    local env, api, ns = setup()
    env.openAuctionHouse()
    env.browseSilent = true
    local browsed
    api:browse({}, function(r) browsed = r end)
    assert.equal(1, #env.browses)
    local listed
    env.listings[5001] = { item = true, { buyoutAmount = 900, auctionID = 77 } }
    api:auctions({ itemID = 5001 }, function(l) listed = l end, true)
    assert.equal(0, #env.searches, "waits for the browse's answer")
    env.browseSilent = false
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    env.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert.equal(1, #browsed)
    assert.equal(1, #env.searches, "goes once the browse is answered")
    env.searchSilent = true
    env.runTimers()
    assert.equal(1, #listed)
    -- A search out: a new browse waits for it.
    api:auctions({ itemID = 5001 }, function() end)
    assert.equal(2, #env.searches)
    api:browse({}, function() end)
    assert.equal(1, #env.browses, "waits for the search's answer")
    env.searchSilent = false
    env.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 5001, itemLevel = 0, itemSuffix = 0 })
    assert.is_nil(ns.postingAPI.active)
    assert.equal(2, #env.browses, "goes once the search is answered")
  end)

  it("stops paging for a search the player waits on, which goes next (#279)", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    env.browsePages = { { { itemKey = { itemID = 2 }, minPrice = 6 } } }
    env.listings[5001] = { item = true, { buyoutAmount = 900, auctionID = 77 } }
    local got
    api:browse({}, function(r) got = r end, function() return false end)
    api:auctions({ itemID = 5001 }, function() end, true)
    env.runTimers()
    assert.equal(1, #got, "the first page only")
    assert.equal(0, env.moreBrowses or 0)
    assert.equal(1, #env.searches)
  end)

  it("gives a sent browse page a few seconds, not ten (#279)", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.browseSilent = true
    local why
    api:browse({}, function(_, w) why = w end)
    assert.is_true(api.PAGE_TIMEOUT <= 3)
    env.runTimers(api.PAGE_TIMEOUT)
    assert.equal("no answer from the auction house", why)
  end)

  it("doesn't send a browse that waited for a search once the auction house closed (#279)", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.searchSilent = true
    api:auctions({ itemID = 5001 }, function() end)
    local why
    api:browse({}, function(_, w) why = w end)
    assert.equal(0, #env.browses)
    env.fire("AUCTION_HOUSE_CLOSED")
    assert.equal(0, #env.browses)
    assert.equal("the auction house closed", why)
  end)

  it("lets a browse go while a search waits for its item's details, and sends the search after (#279)", function()
    local env, api, ns = setup()
    env.openAuctionHouse()
    env.uncached[6001] = true
    env.listings[6001] = { { unitPrice = 10, quantity = 5 } }
    ns.postingAPI:search(ns.PostingAPI.commodityEntry(env, 6001), function() end)
    assert.is_true(ns.postingAPI.active.waitingInfo)
    env.browseSilent = true
    api:browse({}, function() end)
    assert.equal(1, #env.browses, "the browse isn't held up by the details")
    env.uncached[6001] = nil
    env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 6001)
    assert.equal(0, #env.searches, "the search waits for the browse")
    env.browseSilent = false
    env.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert.equal(1, #env.searches, "then goes")
  end)

  it("doesn't let the next browse jump a search it held back (#279)", function()
    local env, api, ns = setup()
    env.openAuctionHouse()
    env.uncached[6001] = true
    env.listings[6001] = { { unitPrice = 10, quantity = 5 } }
    ns.postingAPI:search(ns.PostingAPI.commodityEntry(env, 6001), function() end)
    env.browseSilent = true
    api:browse({}, function() end)
    env.uncached[6001] = nil
    env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 6001)
    env.throttled = true -- the lock is still shut when the browse is answered
    env.browseSilent = false
    env.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env.browseSilent = true
    api:browse({}, function() end) -- the next check, queued before the lock opens
    env.throttled = false
    env.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    assert.equal(1, #env.searches, "the held-back search goes first")
    assert.equal(1, #env.browses, "the next browse waits for it")
  end)

  it("ends a browse's paging for a search it held back (#279)", function()
    local env, api, ns = setup()
    env.openAuctionHouse()
    env.uncached[6001] = true
    env.listings[6001] = { { unitPrice = 10, quantity = 5 } }
    ns.postingAPI:search(ns.PostingAPI.commodityEntry(env, 6001), function() end)
    env.browseSilent = true
    local got
    api:browse({}, function(r) got = r end)
    env.uncached[6001] = nil
    env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 6001)
    env.browseSilent = false
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    env.browsePages = { { { itemKey = { itemID = 2 }, minPrice = 6 } } }
    env.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert.equal(1, #got, "no more pages")
    assert.equal(1, #env.searches, "the search goes")
  end)

  it("asks again for a page the client dropped", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    local page = { { itemKey = { itemID = 2 }, minPrice = 6 } }
    env.browsePages = { page }
    local requestMore = env.C_AuctionHouse.RequestMoreBrowseResults
    local dropped = false
    env.C_AuctionHouse.RequestMoreBrowseResults = function()
      if not dropped then
        dropped = true
        env.C_Timer.After(0, function() env.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end)
        return
      end
      return requestMore()
    end
    local got
    api:browse({}, function(r) got = r end)
    env.runTimers()
    assert.equal(1, #env.browses, "the browse isn't sent again")
    assert.equal(2, #got)
  end)

  it("keeps the pages read when a later page never comes", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
    env.browsePages = { { { itemKey = { itemID = 2 }, minPrice = 6 } } }
    local got, why
    api:browse({}, function(r, w) got, why = r, w end)
    env.browseSilent = true
    env.runTimers(10)
    assert.equal(1, #got)
    assert.is_nil(why)
  end)

  it("waits for the throttle and gives up when nothing answers", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.throttled = true
    local got, why
    api:browse({}, function(r, w) got, why = r, w end)
    assert.equal(0, #env.browses, "waits for the throttled message system")
    env.throttled = false
    env.browseSilent = true
    env.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    assert.equal(1, #env.browses)
    env.runTimers(10)
    assert.is_nil(got)
    assert.equal("no answer from the auction house", why)
  end)

  it("buys at the buyout and reports a failed buy", function()
    local env, api, ns = setup()
    env.openAuctionHouse()
    local result, why
    api:buy(7, 900, function(ok, w) result, why = ok, w end)
    assert.is_true(ns.postingAPI.buying, "the posting adapter leaves the error event to the buy")
    env.runTimers()
    assert.is_true(result)
    assert.same({ auctionID = 7, amount = 900 }, env.bids[1])
    assert.is_nil(ns.postingAPI.buying)
    env.bidFails = true
    api:buy(8, 900, function(ok, w) result, why = ok, w end)
    env.runTimers()
    assert.is_false(result)
    assert.equal("sold to someone else, or the auction house refused", why)
  end)

  it("names the call the game blocked during a buy, and the input it came from", function()
    local env, api = setup()
    env.openAuctionHouse()
    local result, why, kind
    local placeBid = env.C_AuctionHouse.PlaceBid
    env.C_AuctionHouse.PlaceBid = function()
      env.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "CastSpellByName()")
      assert.is_nil(result, "another addon's block isn't the buy's")
      env.fire("ADDON_ACTION_BLOCKED", "BetterAH", "UNKNOWN()") -- inside the call, like the client
    end
    api:buy(7, 900, function(ok, w, k) result, why, kind = ok, w, k end, "the mouse wheel")
    env.runTimers(10)
    assert.is_false(result)
    assert.equal("the game blocked UNKNOWN() from the mouse wheel", why)
    assert.equal("unsent", kind, "a blocked buy never reached the auction house")
    assert.is_nil(api.buying)
    env.C_AuctionHouse.PlaceBid = placeBid
    api:buy(8, 900, function(ok) result = ok end)
    env.runTimers()
    assert.is_true(result, "the next buy goes through")
  end)

  it("counts a blocked buy the auction house confirms after all", function()
    local env, api = setup()
    env.openAuctionHouse()
    local results = {}
    local placeBid = env.C_AuctionHouse.PlaceBid
    env.C_AuctionHouse.PlaceBid = function(...)
      placeBid(...)
      env.fire("ADDON_ACTION_BLOCKED", "BetterAH", "UNKNOWN()")
    end
    api:buy(7, 900, function(ok, _, k) results[#results + 1] = { ok, k } end)
    env.runTimers()
    assert.same({ { false, "unsent" }, { true } }, results)
  end)

  it("leaves a PlaceBid block of another addon alone", function()
    local env, api = setup()
    env.openAuctionHouse()
    local result
    api:buy(7, 900, function(ok) result = ok end)
    env.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "C_AuctionHouse.PlaceBid()")
    assert.is_nil(result)
    env.runTimers()
    assert.is_true(result)
  end)

  it("hands other blocks of this addon to onBlocked", function()
    local env, api = setup()
    local got = {}
    api.onBlocked = function(event, what) got[#got + 1] = event .. " " .. what end
    env.fire("ADDON_ACTION_BLOCKED", "BetterAH", "SetPoint()")
    env.fire("ADDON_ACTION_FORBIDDEN", "SomeOtherAddon", "PickupItem()")
    assert.same({ "ADDON_ACTION_BLOCKED SetPoint()" }, got)
  end)

  it("doesn't send a buy while a query waits on the throttle", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.throttled = true
    local result, why, kind
    api:buy(7, 900, function(ok, w, k) result, why, kind = ok, w, k end)
    assert.equal(0, #env.bids)
    assert.is_false(result)
    assert.equal("the auction house was still answering a check, so the buy wasn't sent", why)
    assert.equal("unsent", kind)
    assert.is_nil(api.buying)
  end)

  it("says an auction the auction house can't find is gone (#130)", function()
    local env, api = setup()
    env.openAuctionHouse()
    env.bidFails, env.bidError = true, 4
    local result, why, kind
    api:buy(7, 900, function(ok, w, k) result, why, kind = ok, w, k end)
    env.runTimers()
    assert.is_false(result)
    assert.equal("already gone (sold to someone else, or taken down)", why)
    assert.equal("gone", kind)
  end)

  it("says a buy with no answer may still be listed, and a refused one was refused", function()
    local env, api = setup()
    env.openAuctionHouse()
    local kind
    env.C_AuctionHouse.PlaceBid = function() end
    api:buy(7, 900, function(_, _, k) kind = k end)
    env.runTimers(10)
    assert.equal("unknown", kind)
  end)

  it("probes for browse and buy", function()
    local ns = helper.load("BetterAH/Core/Money.lua")
    helper.load("BetterAH/Core/SelfTest.lua", ns)
    helper.load("BetterAH/Core/Probes.lua", ns)
    helper.load("BetterAH/Game/PostingAPI.lua", ns)
    helper.load("BetterAH/Game/SnipeAPI.lua", ns)
    local env = fake.new()
    ns.PostingAPI.install(env, ns)
    ns.SnipeAPI.install(env, ns)
    local found
    for _, r in ipairs(ns.Probes.suite():run(env, ns)) do
      if r.name == "Snipe API" then found = r end
    end
    assert.same({ name = "Snipe API", status = "pass", detail = "browse and buy are available" }, found)
  end)
  it("checks an unticked target every WATCH_EVERY-th round while there is one (#270)", function()
    local Sniper = helper.load("BetterAH/Core/Sniper.lua", helper.load("BetterAH/Core/Money.lua")).Sniper
    local watched = {}
    for n = 1, 12 do watched[#watched + 1] = Sniper.watchRound(n, 2) and n or nil end
    assert.same({ 4, 8, 12 }, watched)
    assert.is_false(Sniper.watchRound(4, 0), "none unticked: every round snipes")
    assert.is_false(Sniper.watchRound(4, nil))
  end)
end)
