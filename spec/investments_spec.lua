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
      local store = { nextId = 1, list = { 7, { id = 4, name = "Swiftthistle", n = 1, cost = 1, low = 2, high = 2 },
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
    it("values the units left at the price now, after the cut", function()
      local p = Investments.position(book:add(swift()), 780, NOW)
      assert.equal(200, p.left)
      assert.equal(104000, p.cost)
      -- 200 x 7s 80c = 15g 60s, less 5% = 14g 82s
      assert.equal(148200, p.worth)
      assert.equal(44200, p.profit)
      assert.equal("waiting", p.status)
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
      assert.equal(148200, t.worth)
      assert.equal(44200, t.profit)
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
end)
