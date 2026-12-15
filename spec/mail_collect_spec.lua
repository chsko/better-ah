local helper = require("spec.helper")
local ns = helper.load("BetterAH/Core/Money.lua")
helper.load("BetterAH/Core/Mailbox.lua", ns)
helper.load("BetterAH/Core/MailCollect.lua", ns)
local MailCollect, Mailbox = ns.MailCollect, ns.Mailbox

local SUBJECTS = { expired = "Auction expired: %s", sold = "Auction successful: %s" }

local function rows(mails) return Mailbox.rows(mails, SUBJECTS) end

-- Fresh mails for a test that changes them (the other tests share INBOX's tables).
local function copy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = copy(v) end
  return c
end

local INBOX = {
  { invoice = "seller", subject = "Auction successful: A", money = 100 },
  { subject = "Auction expired: B", items = 2, slots = { { slot = 1, itemID = 11 }, { slot = 3, itemID = 12 } } },
  { sender = "Mirella", subject = "Hi", hasText = true, items = 1, slots = { { slot = 1, itemID = 13 } } },
  { sender = "Krugg", subject = "Lotus", cod = 500, items = 1, slots = { { slot = 1, itemID = 14 } } },
  { sender = "Gorvash", subject = "Mats", money = 50, items = 1, slots = { { slot = 1, itemID = 15 } } },
  { sender = "Blizzard", subject = "Gift", isGM = true, items = 1, slots = { { slot = 1, itemID = 16 } } },
}

-- INBOX as it starts: some tests below take its gold and items.
local PRISTINE = copy(INBOX)

describe("MailCollect.ticked", function()
  it("ticks every auction kind and other player mail, not letters, and never COD", function()
    for _, k in ipairs({ "sold", "bought", "outbid", "cancelled", "expired", "other" }) do
      assert.is_true(MailCollect.ticked({}, k), k)
    end
    assert.is_false(MailCollect.ticked({}, "letter"))
    assert.is_false(MailCollect.ticked({ cod = true }, "cod"))
  end)

  it("follows the player's own ticks", function()
    assert.is_true(MailCollect.ticked({ letter = true }, "letter"))
    assert.is_false(MailCollect.ticked({ sold = false }, "sold"))
  end)
end)

describe("MailCollect.preview", function()
  it("adds up the mails, gold and items Collect takes, leaving out letters, COD and a Game Master's mail", function()
    assert.are.same({ mails = 3, gold = 150, items = 3 }, MailCollect.preview(rows(INBOX), {}))
    assert.are.same({ mails = 4, gold = 150, items = 4 }, MailCollect.preview(rows(INBOX), { letter = true }))
  end)
end)

describe("MailCollect.preview gold only (#532)", function()
  it("counts only the ticked mails that hold gold, and no items", function()
    assert.are.same({ mails = 2, gold = 150, items = 0 }, MailCollect.preview(rows(INBOX), {}, true))
    assert.are.same({ mails = 1, gold = 50, items = 0 }, MailCollect.preview(rows(INBOX), { sold = false }, true))
  end)

  it("says a mail whose gold is taken holds nothing more to collect gold from", function()
    local r = rows(copy(PRISTINE))
    assert.is_true(MailCollect.collects(r[5], {}, true))
    assert.is_false(MailCollect.collects(r[2], {}, true), "items only")
    r[5].mail.money = 0
    assert.is_false(MailCollect.collects(r[5], {}, true))
    assert.is_true(MailCollect.collects(r[5], {}), "Collect still takes its item")
  end)
end)

describe("MailCollect.nextTake", function()
  it("takes each mail's money first, then its items from the last slot down", function()
    local r = rows(INBOX)
    local t = MailCollect.nextTake(r, {})
    assert.are.same({ "money", 1 }, { t.take, t.row.index })
    r[1].mail.money = 0
    t = MailCollect.nextTake(r, {})
    assert.are.same({ "item", 2, 3 }, { t.take, t.row.index, t.slot })
  end)

  it("keeps taking money but no items once the bags are full", function()
    local r = rows(INBOX)
    r[1].mail.money = 0
    local t = MailCollect.nextTake(r, {}, { bagsFull = true })
    assert.are.same({ "money", 5 }, { t.take, t.row.index })
    r[5].mail.money = 0
    assert.is_nil(MailCollect.nextTake(r, {}, { bagsFull = true }))
    assert.are.equal(3, MailCollect.itemsLeft(r, {}))
  end)

  it("takes only gold on a gold-only run, whatever room the bags have (#532)", function()
    local r = rows(copy(PRISTINE))
    local t = MailCollect.nextTake(r, {}, { goldOnly = true })
    assert.are.same({ "money", 1 }, { t.take, t.row.index })
    r[1].mail.money = 0
    t = MailCollect.nextTake(r, {}, { goldOnly = true })
    assert.are.same({ "money", 5 }, { t.take, t.row.index })
    r[5].mail.money = 0
    assert.is_nil(MailCollect.nextTake(r, {}, { goldOnly = true }))
  end)

  it("skips an item the game refused to hand over", function()
    local r = rows(INBOX)
    r[1].mail.money = 0
    local t = MailCollect.nextTake(r, {}, { failed = { [12] = true } })
    assert.are.same({ 2, 1 }, { t.row.index, t.slot })
  end)

  it("never plans a COD, a letter or a Game Master's mail", function()
    local r = rows({ INBOX[3], INBOX[4], INBOX[6] })
    assert.is_nil(MailCollect.nextTake(r, {}))
  end)
end)

describe("MailCollect.keepFree", function()
  it("keeps no bag slots free unless the player picked a number", function()
    assert.are.equal(0, MailCollect.keepFree(nil))
    assert.are.equal(0, MailCollect.keepFree({}))
    assert.are.equal(2, MailCollect.keepFree({ keepFree = 2 }))
    assert.are.equal(5, MailCollect.keepFree({ keepFree = 5 }))
  end)

  it("reads a broken or out of range number as the nearest one allowed", function()
    assert.are.equal(20, MailCollect.keepFree({ keepFree = 99 }))
    assert.are.equal(0, MailCollect.keepFree({ keepFree = -3 }))
    assert.are.equal(3, MailCollect.keepFree({ keepFree = 3.7 }))
    assert.are.equal(0, MailCollect.keepFree({ keepFree = "lots" }))
    assert.are.equal(0, MailCollect.keepFree({ keepFree = 0 / 0 }))
  end)
end)

describe("MailCollect.itemRoom", function()
  it("is the free slots above the ones kept free", function()
    assert.are.equal(4, MailCollect.itemRoom(6, 2))
    assert.are.equal(0, MailCollect.itemRoom(2, 2))
    assert.are.equal(0, MailCollect.itemRoom(1, 2))
    assert.are.equal(6, MailCollect.itemRoom(6, 0))
  end)

  it("is unknown when the game can't say how many slots are free", function()
    assert.is_nil(MailCollect.itemRoom(nil, 2))
  end)
end)

describe("MailCollect.summary", function()
  it("sums a run up in one line", function()
    assert.are.equal("Collected 31g 4s: 12 sold, 2 bought, 4 expired back.",
      MailCollect.summary({ money = 310400, kinds = { sold = 12, expired = 4, bought = 2 } }))
    assert.are.equal("Collected 2 mails: 1 cancelled back, 1 other mail.",
      MailCollect.summary({ money = 0, kinds = { cancelled = 1, other = 1 } }))
    assert.are.equal("Nothing collected.", MailCollect.summary({ money = 0, kinds = {} }))
  end)

  it("says a gold-only run left the items in the mail (#532)", function()
    assert.are.equal("Collected gold only: 33g 3s from 13 mails. Items stay in the mail.",
      MailCollect.summary({ goldOnly = true, money = 330300, kinds = { sold = 12, other = 1 } }))
    assert.are.equal("Collected gold only: 1g 50s from 1 mail. Items stay in the mail.",
      MailCollect.summary({ goldOnly = true, money = 15000, kinds = { other = 1 } }))
    assert.are.equal("No gold collected.", MailCollect.summary({ goldOnly = true, money = 0, kinds = {} }))
  end)
end)
