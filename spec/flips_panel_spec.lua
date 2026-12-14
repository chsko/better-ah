local helper = require("spec.helper")
local fake = require("spec.fake_client")

describe("FlipsPanel (#494)", function()
  local function setup()
    local env = fake.new()
    local ns = helper.load("BetterAH/Core/Money.lua")
    helper.load("BetterAH/Core/VendorFlip.lua", ns)
    helper.load("BetterAH/UI/FlipsPanel.lua", ns)
    local data = { version = 1, chunks = { function(t) t[14047] = 400; t[10] = 10200; t[11] = 22 end } }
    local flip = ns.VendorFlip.new({}, data)
    flip:bought(14047, 14, 2800)
    flip:bought(10, 1, 4500)
    flip:bought(11, 1, 10)
    local ledger = { sales = {} }
    function ledger.vendorSold(_, id, name, n, c) ledger.sales[#ledger.sales + 1] = { id, name, n, c } end
    local addon = { vendorFlip = flip, ledgerAPI = ledger }
    local names = { [14047] = "Runecloth", [10] = "Guardian Gloves", [11] = "Linen Robe", [99] = "Hearthstone" }
    -- Bags: backpack slots 1-4. The player's own Hearthstone isn't a flip.
    env.bags = { [0] = { { id = 14047, n = 14 }, { id = 10, n = 1 }, { id = 99, n = 1 }, { id = 11, n = 1 } } }
    env.gold = 100000
    env.GetMoney = function() return env.gold end
    env.used = {}
    env.C_Item = { GetItemNameByID = function(id) return names[id] end, GetItemInfo = function() return nil end }
    env.C_Container = {
      GetContainerNumSlots = function(bag) return env.bags[bag] and 4 or 0 end,
      GetContainerItemInfo = function(bag, slot)
        local s = env.bags[bag] and env.bags[bag][slot]
        return s and { itemID = s.id, stackCount = s.n } or nil
      end,
      UseContainerItem = function(bag, slot) env.used[#env.used + 1] = { bag, slot } end,
    }
    env.ERR_VENDOR_DOESNT_BUY = "The merchant doesn't want that item."
    local p = ns.FlipsPanel.new(env, addon)
    -- The merchant: pays env.pays[id] each for a slot sold, "refuse" says it won't buy, "silent" never answers.
    env.pays = { [14047] = 400, [10] = 10200 }
    env.C_Container.UseContainerItem = function(bag, slot)
      env.used[#env.used + 1] = { bag, slot }
      local it = env.bags[bag][slot]
      local each = env.pays[it.id]
      if each == "refuse" then return p:onEvent("UI_ERROR_MESSAGE", 1, env.ERR_VENDOR_DOESNT_BUY) end
      if each == "range" then return p:onEvent("UI_ERROR_MESSAGE", 2, "Out of range.") end
      if each == nil or each == "silent" then return end
      env.bags[bag][slot] = nil
      env.gold = env.gold + each * it.n
    end
    return p, env, flip, ledger
  end
  it("shows only at a merchant with flips in the bags, and offers to sell them", function()
    local p = setup()
    p:onEvent("MERCHANT_SHOW")
    assert.is_true(p.frame:IsShown())
    assert.matches("^Sell 16 flips for ", p.sellButton:GetText())
    p:onEvent("MERCHANT_CLOSED")
    assert.is_false(p.frame:IsShown())
  end)

  it("sells only flip slots one at a time, learns what was paid, and logs the profit", function()
    local p, env, flip, ledger = setup()
    env.pays[10] = 9000 -- the gloves pay less than listed
    env.pays[11] = "refuse"
    p:onEvent("MERCHANT_SHOW")
    p.sellButton:Click()
    assert.same({ { 0, 1 } }, env.used) -- one in the click, the rest after
    assert.is_false(p.sellButton:IsEnabled())
    env.runTimers(40)
    assert.same({ { 0, 1 }, { 0, 2 }, { 0, 4 } }, env.used) -- never the Hearthstone
    assert.is_nil(p.selling)
    assert.same({ 0, 0, 1 }, { flip:held(14047), flip:held(10), flip:held(11) })
    assert.same({ "proven", "skipped", "skipped" }, { flip:status(14047, 400), flip:status(10, 10200),
      flip:status(11, 22) })
    assert.same({ { 14047, "Runecloth", 14, 5600 }, { 10, "Guardian Gloves", 1, 9000 } }, ledger.sales)
    assert.matches("Sold 15 flips for 1g 46s 0c, profit 73s 0c", p.lines[1], 1, true)
    assert.matches("Guardian Gloves: merchant paid 90s 0c, not 1g 2s 0c", p.lines[2], 1, true)
    assert.matches("Linen Robe: the merchant won't buy it", p.lines[3], 1, true)
  end)

  it("leaves a slot with no answer unsold and not skipped", function()
    local p, env, flip = setup()
    env.pays[11] = "silent"
    p:onEvent("MERCHANT_SHOW")
    p.sellButton:Click()
    env.runTimers(40)
    assert.is_nil(p.selling)
    assert.same({ 1, "new" }, { flip:held(11), flip:status(11, 22) })
    assert.matches("1 not sold: no answer", p.lines[#p.lines], 1, true)
  end)

  it("ignores other errors during a sale", function()
    local p, env, flip = setup()
    env.pays[11] = "range"
    p:onEvent("MERCHANT_SHOW")
    p.sellButton:Click()
    env.runTimers(40)
    assert.same({ 1, "new" }, { flip:held(11), flip:status(11, 22) })
  end)

  it("doesn't learn money that is more than a slot can bring", function()
    local p, env, flip, ledger = setup()
    env.pays[14047] = 500 -- someone else's money arrived in the same moment
    p:onEvent("MERCHANT_SHOW")
    p.sellButton:Click()
    env.runTimers(40)
    assert.equal(0, flip:held(14047))
    assert.equal("new", flip:status(14047, 400))
    assert.equal(5600, ledger.sales[1][4])
  end)

  it("stops after the merchant closes, without marking anything skipped", function()
    local p, env, flip = setup()
    p:onEvent("MERCHANT_SHOW")
    p.sellButton:Click()
    p:onEvent("MERCHANT_CLOSED")
    env.runTimers(40)
    assert.is_nil(p.selling)
    assert.same({ 0, 1, 1 }, { flip:held(14047), flip:held(10), flip:held(11) })
    assert.equal("new", flip:status(10, 10200))
    assert.equal(1, #env.used)
  end)

  it("won't start with a spell waiting for a target", function()
    local p, env = setup()
    env.SpellIsTargeting = function() return true end
    p:onEvent("MERCHANT_SHOW")
    p.sellButton:Click()
    assert.equal(0, #env.used)
    assert.matches("Not sold: a spell", p.lines[1], 1, true)
  end)

  it("records a flip sold by hand, without Sell flips (#523)", function()
    local p, env, flip, ledger = setup()
    p:onEvent("MERCHANT_SHOW")
    -- A right-click: the hook runs while the gloves are still in the slot; the merchant answers after.
    p:onUse(0, 2)
    env.bags[0][2] = nil
    env.gold = env.gold + 10200
    env.runTimers(10)
    assert.is_nil(p.selling)
    assert.equal(0, flip:held(10))
    assert.same({ { 10, "Guardian Gloves", 1, 10200 } }, ledger.sales)
    p:onUse(0, 3) -- the Hearthstone isn't a flip
    assert.is_nil(p.selling)
  end)

  it("counts only the flips' share of a stack sold by hand (#523)", function()
    local p, env, flip, ledger = setup()
    env.bags[0][1].n = 20 -- 14 flips and 6 of the player's own Runecloth
    p:onEvent("MERCHANT_SHOW")
    p:onUse(0, 1)
    env.bags[0][1] = nil
    env.gold = env.gold + 20 * 400
    env.runTimers(10)
    assert.equal(0, flip:held(14047))
    assert.same({ { 14047, "Runecloth", 14, 5600 } }, ledger.sales)
  end)

  it("records flips sold by hand in a row, one click right after another (#523)", function()
    local p, env, flip, ledger = setup()
    p:onEvent("MERCHANT_SHOW")
    p:onUse(0, 1)
    p:onUse(0, 2) -- the next right-click, before the first answer
    env.bags[0][1], env.bags[0][2] = nil, nil
    env.gold = env.gold + 14 * 400 + 10200
    env.runTimers(20)
    assert.is_nil(p.selling)
    assert.same({ 0, 0 }, { flip:held(14047), flip:held(10) })
    assert.equal(2, #ledger.sales)
  end)
end)
