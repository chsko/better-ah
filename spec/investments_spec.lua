local helper = require("spec.helper")
local ns = helper.load("BetterAH/Core/MyAuctions.lua")
helper.load("BetterAH/Core/Investments.lua", ns)
local Investments = ns.Investments

local DAY = 86400
-- 2026-12-03 01:00 UTC
local NOW = 1796259600

local NONE = {} -- leaves a field out

local function swift(fields)
  local f = { name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000, high = 1400,
    sellBy = NOW + 18 * DAY, note = "Raids open Dec 9", t = NOW }
  for k, v in pairs(fields or {}) do
    if v == NONE then f[k] = nil else f[k] = v end
  end
  return f
end

describe("Investments", function()
  local book
  before_each(function() book = Investments.new({}) end)

  describe("new", function()
    it("starts over from a broken store", function()
      local b = Investments.new({ list = "x", nextId = "y" })
      assert.same({}, b:all())
      assert.equal(1, b:add(swift()).id)
    end)

    it("drops broken entries and keeps new ids above the ones kept", function()
      local store = { nextId = 1, list = { 7,
        { id = 4, t = 0, name = "Swiftthistle", n = 1, cost = 1, low = 2, high = 2 },
        { id = "x" } } }
      local b = Investments.new(store)
      assert.equal(1, #b:all())
      assert.equal(5, b:add(swift()).id)
    end)

    it("never saves NaN or infinity", function()
      local _, err = book:add(swift({ n = 0 / 0 }))
      assert.equal("quantity", err)
      _, err = book:add(swift({ n = math.huge }))
      assert.equal("quantity", err)
      local a = book:add(swift())
      _, err = book:update(a.id, { n = 0 / 0 })
      assert.equal("quantity", err)
      assert.equal(200, a.n)
      _, err = book:add(swift({ low = math.huge, high = math.huge }))
      assert.equal("target", err)
    end)

    it("keeps investments in the store it was given", function()
      local store = {}
      Investments.new(store):add(swift())
      assert.equal("Swiftthistle", Investments.new(store):all()[1].name)
    end)
  end)

  describe("add", function()
    it("saves an investment with its own id", function()
      local a = book:add(swift())
      local b = book:add(swift({ name = "Kingsblood", item = 3356 }))
      assert.are_not.equal(a.id, b.id)
      assert.equal(2, #book:all())
      assert.same({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000, high = 1400 },
        { name = a.name, item = a.item, n = a.n, cost = a.cost, low = a.low, high = a.high })
      assert.equal(NOW + 18 * DAY, a.sellBy)
      assert.equal("Raids open Dec 9", a.note)
      assert.equal(NOW, a.t)
      assert.equal(0, a.used)
    end)

    it("keeps the bare name of an item link", function()
      local a = book:add(swift({ name = "|cffffffff|Hitem:2452::::::::60:::::|h[Swiftthistle]|h|r" }))
      assert.equal("Swiftthistle", a.name)
    end)

    it("refuses an investment with no item, no units or no target", function()
      local _, err = book:add(swift({ name = "" }))
      assert.equal("item", err)
      _, err = book:add(swift({ n = -1 }))
      assert.equal("quantity", err)
      _, err = book:add(swift({ low = NONE, high = NONE }))
      assert.equal("target", err)
      _, err = book:add(swift({ cost = -1 }))
      assert.equal("cost", err)
      assert.same({}, book:all())
    end)

    it("takes a single price as both ends of the target, and puts a reversed range the right way round", function()
      local a = book:add(swift({ high = NONE }))
      assert.same({ 1000, 1000 }, { a.low, a.high })
      local b = book:add(swift({ low = 1400, high = 1000 }))
      assert.same({ 1000, 1400 }, { b.low, b.high })
    end)

    it("rounds money and units to whole numbers", function()
      local a = book:add(swift({ n = 199.6, cost = 519.5 }))
      assert.same({ 200, 520 }, { a.n, a.cost })
    end)

    it("has no sell-by date or note when none is given", function()
      local a = book:add(swift({ sellBy = NONE, note = "" }))
      assert.is_nil(a.sellBy)
      assert.is_nil(a.note)
    end)
  end)

  describe("update", function()
    it("changes the fields given and keeps the rest", function()
      local a = book:add(swift())
      local b = book:update(a.id, { low = 1100, high = 1500, note = "Later" })
      assert.equal(a, b)
      assert.same({ 1100, 1500, "Later", 200, 520 }, { b.low, b.high, b.note, b.n, b.cost })
    end)

    it("clears the sell-by date when asked", function()
      local a = book:add(swift())
      book:update(a.id, { sellBy = false })
      assert.is_nil(a.sellBy)
    end)

    it("refuses a change that would break the investment, and leaves it as it was", function()
      local a = book:add(swift())
      local _, err = book:update(a.id, { n = -5 })
      assert.equal("quantity", err)
      assert.equal(200, a.n)
      assert.is_nil((book:update(99, { n = 5 })))
    end)
  end)

  describe("remove", function()
    it("deletes one investment", function()
      local a = book:add(swift())
      local b = book:add(swift({ name = "Kingsblood" }))
      assert.is_true(book:remove(a.id))
      assert.same({ b }, book:all())
      assert.is_nil(book:get(a.id))
      assert.is_false(book:remove(a.id))
    end)
  end)

  describe("position", function()
    it("values the units left 1c under the cheapest listing now, after the cut (Profit now, #468)", function()
      local p = Investments.position(book:add(swift()), 780, NOW)
      assert.equal(200, p.left)
      assert.equal(104000, p.cost)
      -- 200 x 7s 79c = 15g 58s, less 5% = 14g 80s 10c
      assert.equal(148010, p.worth)
      assert.equal(44010, p.profit)
      assert.equal("waiting", p.status)
    end)

    it("values the units left at what Outlook says they sell for, marked est. at market value (#468)", function()
      local p = Investments.position(book:add(swift()), nil, NOW, 797, true)
      assert.equal(ns.Outlook.afterCut(200 * 797), p.worth)
      assert.is_true(p.est)
      assert.equal("waiting", p.status, "the status still goes by the cheapest listing")
      assert.is_true(Investments.totals({ p }).est)
    end)

    it("has no worth or profit without a price", function()
      local p = Investments.position(book:add(swift()), nil, NOW)
      assert.is_nil(p.worth)
      assert.is_nil(p.profit)
      assert.equal(104000, p.cost)
      assert.equal("waiting", p.status)
    end)

    it("leaves out units marked used or moved", function()
      local a = book:add(swift())
      a.used = 50
      local p = Investments.position(a, 780, NOW)
      assert.equal(150, p.left)
      assert.equal(78000, p.cost)
    end)

    it("says start selling from the low end of the target and sell the rest from the high end", function()
      local a = book:add(swift())
      assert.equal("waiting", Investments.position(a, 999, NOW).status)
      assert.equal("low", Investments.position(a, 1000, NOW).status)
      assert.equal("high", Investments.position(a, 1400, NOW).status)
    end)

    it("says sell by soon from 3 days left, ahead of the target", function()
      local a = book:add(swift({ sellBy = NOW + 4 * DAY - 1 }))
      assert.equal(3, Investments.position(a, 1400, NOW).daysLeft)
      assert.equal("sellby", Investments.position(a, 1400, NOW).status)
      assert.equal("waiting", Investments.position(a, 900, NOW - 1).status)
      assert.equal("sellby", Investments.position(a, 900, NOW + 10 * DAY).status)
    end)

    it("is done when no units are left", function()
      local a = book:add(swift({ sellBy = NOW }))
      a.used = 200
      local p = Investments.position(a, 1400, NOW)
      assert.equal(0, p.left)
      assert.equal("done", p.status)
    end)

    it("tells how many days are left before the sell-by date", function()
      assert.equal(18, Investments.position(book:add(swift()), 780, NOW).daysLeft)
      assert.equal(0, Investments.position(book:add(swift({ sellBy = NOW + 3600 })), 780, NOW).daysLeft)
      assert.equal(-2, Investments.position(book:add(swift({ sellBy = NOW - 2 * DAY })), 780, NOW).daysLeft)
      assert.is_nil(Investments.position(book:add(swift({ sellBy = NONE })), 780, NOW).daysLeft)
    end)
  end)

  describe("totals", function()
    it("adds up cost of every open investment, and worth and profit of those with a price", function()
      local a = Investments.position(book:add(swift()), 780, NOW)
      local b = Investments.position(book:add(swift({ name = "Kingsblood", n = 10, cost = 2200 })), nil, NOW)
      local t = Investments.totals({ a, b })
      assert.equal(104000 + 22000, t.cost)
      assert.equal(148010, t.worth)
      assert.equal(44010, t.profit)
      assert.equal(1, t.unpriced)
    end)
  end)

  describe("parseDay", function()
    local today = { year = 2026, month = 12, day = 3 }

    it("reads a month name and a day either way round", function()
      assert.same({ year = 2026, month = 12, day = 21 }, Investments.parseDay("Dec 21", today))
      assert.same({ year = 2026, month = 12, day = 21 }, Investments.parseDay("21 december", today))
      assert.same({ year = 2026, month = 12, day = 21 }, Investments.parseDay("21. Dec", today))
    end)

    it("reads day.month, day/month and year-month-day", function()
      assert.same({ year = 2026, month = 12, day = 21 }, Investments.parseDay("21.12", today))
      assert.same({ year = 2026, month = 12, day = 21 }, Investments.parseDay("21/12", today))
      assert.same({ year = 2027, month = 1, day = 5 }, Investments.parseDay("2027-01-05", today))
    end)

    it("takes a day already gone this year as next year's", function()
      assert.same({ year = 2027, month = 1, day = 5 }, Investments.parseDay("Jan 5", today))
      assert.same({ year = 2026, month = 12, day = 3 }, Investments.parseDay("Dec 3", today))
    end)

    it("refuses anything else", function()
      assert.is_nil(Investments.parseDay("", today))
      assert.is_nil(Investments.parseDay("soon", today))
      assert.is_nil(Investments.parseDay("Feb 30", today))
      assert.is_nil(Investments.parseDay("31.4", today))
      assert.is_nil(Investments.parseDay("13/13", today))
    end)
  end)

  describe("buys", function()
    local function buy(t, n, c, char, name)
      return { t = t, k = "buy", char = char or "Main", name = name or "Swiftthistle", n = n, c = c }
    end

    it("lists the items bought, newest first, once each", function()
      local entries = { buy(NOW - 60, 80, 40800), { t = NOW - 90, k = "sale", name = "Copper Bar", n = 1, c = 9 },
        buy(NOW - 120, 5, 4500, "Bankalt", "Kingsblood"), buy(NOW - 3600, 60, 31800) }
      local items = Investments.boughtItems(entries)
      assert.same({ "Swiftthistle", "Kingsblood" }, { items[1].name, items[2].name })
    end)

    it("gives an item's buys on every character, and marks the ones an investment already has", function()
      local entries = { buy(NOW - 60, 80, 40800), buy(NOW - 120, 40, 20800, "Bankalt"),
        buy(NOW - 200, 5, 4500, "Main", "Kingsblood") }
      book:add(swift({ buys = { { t = NOW - 100, n = 40, c = 20800 } } }))
      local buys = book:buysOf(entries, "Swiftthistle")
      assert.equal(2, #buys)
      assert.same({ false, true }, { buys[1].used, buys[2].used })
      assert.equal("Bankalt", buys[2].entry.char)
    end)

    it("matches each kept buy to one Ledger buy only", function()
      local entries = { buy(NOW - 10, 20, 10000), buy(NOW - 20, 20, 10000), buy(NOW - 30, 20, 10000) }
      book:add(swift({ buys = { { t = NOW - 20, n = 20, c = 10000 } } }))
      local buys = book:buysOf(entries, "Swiftthistle")
      assert.same({ false, true, false }, { buys[1].used, buys[2].used, buys[3].used })
    end)

    it("adds ticked buys up to a quantity, an average cost each and the earliest time", function()
      local n, each, first = Investments.sum({ buy(NOW - 60, 80, 40800), buy(NOW - 120, 60, 31800) })
      assert.same({ 140, 519, NOW - 120 }, { n, each, first })
      assert.same({ 0, 0 }, { Investments.sum({}) })
    end)

    it("keeps the buys an investment was made from", function()
      local a = book:add(swift({ buys = { { t = NOW, n = 80, c = 40800 }, "junk" } }))
      assert.same({ { t = NOW, n = 80, c = 40800 } }, a.buys)
    end)
  end)

  describe("buy orders", function()
    it("lists the open investments of an item, oldest first", function()
      local b = book:add(swift({ t = NOW }))
      local a = book:add(swift({ t = NOW - DAY }))
      book:add(swift({ item = 3356, name = "Kingsblood" }))
      local done = book:add(swift({ t = NOW - 2 * DAY }))
      done.used = done.n
      assert.same({ a, b }, book:openFor(2452))
    end)

    it("adds a buy to an investment at the average cost, and stamps it", function()
      local a = book:add(swift({ n = 100, cost = 500 }))
      assert.equal(a, book:addBuy(a.id, 100, 60000, NOW + 60))
      assert.same({ 200, 550 }, { a.n, a.cost })
      assert.same({ t = NOW + 60, n = 100, c = 60000 }, a.buys[#a.buys])
      local _, err = book:addBuy(a.id, 0, 10, NOW)
      assert.equal("quantity", err)
      _, err = book:addBuy(99, 1, 10, NOW)
      assert.equal("missing", err)
    end)

    it("has an investment with nothing bought yet waiting for buys", function()
      local a = book:add(swift({ n = 0, cost = 0 }))
      local p = Investments.position(a, 780, NOW)
      assert.equal("buying", p.status)
      assert.same({ a }, book:openFor(2452))
      book:addBuy(a.id, 10, 5000, NOW)
      assert.same({ 10, 500 }, { a.n, a.cost })
      assert.equal("waiting", Investments.position(a, 780, NOW).status)
    end)
  end)

  describe("sales", function()
    local function sale(t, n, c, name, char)
      return { t = t, k = "sale", char = char or "Main", name = name or "Swiftthistle", n = n, c = c,
        cut = math.floor(c * 0.05 + 0.5) }
    end

    it("counts sales of the item after the start, on any character, with realized profit", function()
      local a = book:add(swift({ n = 80, cost = 2200, name = "Kingsblood" }))
      book:sync({ sale(NOW + 60, 20, 62000, "Kingsblood"), sale(NOW + 120, 20, 62000, "Kingsblood", "Bankalt"),
        sale(NOW - 60, 10, 30000, "Kingsblood"), sale(NOW + 60, 5, 9000, "Swiftthistle") })
      local p = Investments.position(a, 3000, NOW)
      assert.same({ 40, 40, 117800 }, { p.left, p.sold, p.soldNet })
      assert.equal(117800 - 40 * 2200, p.realized) -- +2g 98s
      assert.equal(113962 - 88000, p.unrealized) -- 40 x 29s 99c after the cut - cost
      assert.equal(p.realized + p.unrealized, p.profit)
    end)

    it("never counts more than the units left, and fills the oldest investment first", function()
      local old = book:add(swift({ n = 10, t = NOW - DAY }))
      local new = book:add(swift({ n = 10, t = NOW }))
      book:sync({ sale(NOW + 60, 15, 15000), sale(NOW + 120, 30, 30000) })
      assert.same({ 10, 10 }, { old.sold.n, new.sold.n })
      assert.equal(0, Investments.left(old))
      assert.is_false(Investments.isOpen(old))
    end)

    it("shares a sale's gold between investments by units", function()
      local old = book:add(swift({ n = 10, t = NOW - DAY }))
      local new = book:add(swift({ n = 10, t = NOW }))
      book:sync({ sale(NOW + 60, 15, 15000) })
      assert.equal(14250, old.sold.net + new.sold.net)
      assert.equal(9500, old.sold.net)
    end)

    it("drops a sale no investment has room for", function()
      local a = book:add(swift({ n = 10 }))
      book:sync({ sale(NOW + 60, 25, 25000) })
      assert.equal(10, a.sold.n)
      assert.equal(9500, a.sold.net)
    end)

    it("gives a sale between two starts to the older investment only", function()
      local old = book:add(swift({ n = 10, t = NOW - DAY }))
      local new = book:add(swift({ n = 10, t = NOW }))
      book:sync({ sale(NOW - 60, 5, 5000) })
      assert.same({ 5, 0 }, { old.sold.n, new.sold.n })
    end)

    it("matches names ignoring case", function()
      local a = book:add(swift({ n = 10, name = "swiftthistle" }))
      book:sync({ sale(NOW + 60, 4, 4000) })
      assert.equal(4, a.sold.n)
    end)

    it("keeps a sold-out investment done after the Ledger drops its sales, until its numbers change", function()
      local a = book:add(swift({ n = 10, cost = 500 }))
      local newer = book:add(swift({ n = 10, t = NOW + 30 }))
      book:sync({ sale(NOW + 60, 10, 10000) })
      assert.is_true(a.closed)
      book:sync({})
      assert.same({ 10, 9500 }, { a.sold.n, a.sold.net })
      assert.equal("done", Investments.position(a, nil, NOW).status)
      book:sync({ sale(NOW + 60, 10, 10000) })
      assert.equal(0, newer.sold.n, "the closed one still takes its own sales")
      book:update(a.id, { n = 12 })
      book:sync({})
      assert.equal(0, a.sold.n)
    end)

    it("won't add a buy to a sold-out investment", function()
      local a = book:add(swift({ n = 10, cost = 500 }))
      book:sync({ sale(NOW + 60, 10, 10000) })
      local inv, err = book:addBuy(a.id, 5, 2500, NOW + 120)
      assert.same({ nil, "closed" }, { inv, err })
      assert.same({ 10, 500 }, { a.n, a.cost })
      local b = book:add(swift({ n = 10, t = NOW + 30 }))
      b.used = 10
      assert.same({ nil, "closed" }, { book:addBuy(b.id, 5, 2500, NOW + 120) })
    end)

    it("starts a buy order's investment at its first buy", function()
      local a = book:add(swift({ n = 0, cost = 0, t = NOW - DAY }))
      book:addBuy(a.id, 50, 25000, NOW)
      book:sync({ sale(NOW - 60, 20, 20000) })
      assert.equal(0, a.sold.n)
    end)

    it("leaves out units used or moved, and works sales out again on every sync", function()
      local a = book:add(swift({ n = 10 }))
      a.used = 6
      book:sync({ sale(NOW + 60, 10, 10000) })
      assert.equal(4, a.sold.n)
      book:update(a.id, { used = 0 })
      book:sync({ sale(NOW + 60, 10, 10000) })
      assert.equal(10, a.sold.n)
    end)

    it("is done with the final profit when everything is sold", function()
      local a = book:add(swift({ n = 10, cost = 500 }))
      book:sync({ sale(NOW + 60, 10, 10000) })
      local p = Investments.position(a, nil, NOW)
      assert.equal("done", p.status)
      assert.equal(9500 - 5000, p.profit)
      local t = Investments.totals({ p })
      assert.same({ 0, 4500, 0 }, { t.cost, t.profit, t.unpriced })
    end)
  end)

  describe("alerts", function()
    local function row(inv, price, now)
      return { inv = inv, pos = Investments.position(inv, price, now or NOW), price = price }
    end
    local function money(c) return c .. "c" end
    local function day() return "Dec 21" end

    it("fires start selling once, then sell the rest once", function()
      local a = book:add(swift())
      assert.same({}, book:checkAlerts({ row(a, 999) }, "price"))
      local fired = book:checkAlerts({ row(a, 1020) }, "price")
      assert.equal("low", fired[1].kind)
      assert.equal("Swiftthistle is 1020c: start selling (target 1000c to 1400c, 200 left).",
        Investments.alertText(fired[1], money, day))
      assert.same({}, book:checkAlerts({ row(a, 1100) }, "price"))
      assert.equal("high", book:checkAlerts({ row(a, 1400) }, "price")[1].kind)
      assert.same({}, book:checkAlerts({ row(a, 1500) }, "price"))
      assert.equal(2, book:unseen())
      book:markSeen()
      assert.equal(0, book:unseen())
    end)

    it("fires only sell the rest when the price jumps past both ends", function()
      local a = book:add(swift())
      local fired = book:checkAlerts({ row(a, 1500) })
      assert.equal(1, #fired)
      assert.equal("high", fired[1].kind)
    end)

    it("fires sell by soon once, on a date check", function()
      local a = book:add(swift({ sellBy = NOW + 2 * DAY }))
      assert.same({}, book:checkAlerts({ row(a, 500) }, "price"))
      local fired = book:checkAlerts({ row(a, 500) }, "date")
      assert.equal("sellby", fired[1].kind)
      assert.equal("Swiftthistle: sell by Dec 21, 2 days left (200 left).", Investments.alertText(fired[1], money, day))
      assert.same({}, book:checkAlerts({ row(a, 500) }, "date"))
    end)

    it("alerts again after the target or date is edited", function()
      local a = book:add(swift({ sellBy = NOW + 2 * DAY }))
      book:checkAlerts({ row(a, 1500) })
      book:update(a.id, { low = 1600, high = 1800 })
      assert.same({}, book:checkAlerts({ row(a, 1500) }, "price"))
      assert.equal("low", book:checkAlerts({ row(a, 1650) }, "price")[1].kind)
      book:update(a.id, { sellBy = NOW + DAY })
      assert.equal("sellby", book:checkAlerts({ row(a, 1650) }, "date")[1].kind)
    end)

    it("re-arms both ends when only the start of the range is edited", function()
      local a = book:add(swift())
      book:checkAlerts({ row(a, 1500) })
      book:update(a.id, { low = 1100 })
      local fired = book:checkAlerts({ row(a, 1500) }, "price")
      assert.equal(1, #fired)
      assert.equal("high", fired[1].kind, "not start selling after the price passed sell the rest")
    end)

    it("doesn't alert for a done or not yet bought investment", function()
      local a = book:add(swift({ sellBy = NOW }))
      a.used = a.n
      local b = book:add(swift({ n = 0, sellBy = NOW }))
      assert.same({}, book:checkAlerts({ row(a, 1500), row(b, 1500) }))
    end)
  end)
end)

describe("Investments price checks (#411)", function()
  local function inv(item, name) return { item = item, name = name, n = 0 } end

  it("lists each open investment's item once, with its name", function()
    local list = { inv(1, "Swiftthistle"), inv(2, "Arcane Crystal"), inv(1, "Swiftthistle") }
    assert.same({ { item = 1, name = "Swiftthistle" }, { item = 2, name = "Arcane Crystal" } },
      Investments.toCheck(list, function() return 900 end, 1000))
  end)

  it("with a max age, only items whose price is older or missing", function()
    local seen = { [1] = 990, [2] = 100 }
    local list = { inv(1, "A"), inv(2, "B"), inv(3, "C"), { name = "no item", n = 0 } }
    assert.same({ { item = 2, name = "B" }, { item = 3, name = "C" } },
      Investments.toCheck(list, function(id) return seen[id] end, 1000, 60))
  end)

  it("gives the oldest price time of the rows that have one", function()
    assert.equal(100, Investments.oldestSeen({ { seen = 300 }, {}, { seen = 100 } }))
    assert.is_nil(Investments.oldestSeen({ {} }))
  end)

  it("adds up profit as sell now - cut - cost + realized over every kind of row (#545)", function()
    local function make(n, cost)
      return { n = n, cost = cost, sales = {}, used = 0, low = 1000, high = 2000 }
    end
    local positions = {
      Investments.position(make(10, 100), 150, 0),            -- priced
      Investments.position(make(10, 100), nil, 0),            -- unpriced
      Investments.position(make(0, 0), nil, 0),               -- still buying
      Investments.position(make(10, 100), nil, 0, 120, true), -- market value, est.
    }
    local t = Investments.totals(positions)
    assert.equal(t.profit, t.gross - t.cut - t.pricedCost + t.realized)
    assert.equal(2, t.priced)
    assert.equal(1, t.unpriced)
    assert.is_true(t.est)
    local p = positions[1]
    assert.same({ 149, 1490, 75 }, { p.sell, p.gross, p.cut })
    assert.equal(p.unrealized, p.gross - p.cut - p.cost)
  end)
end)
