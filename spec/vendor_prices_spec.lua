local helper = require("spec.helper")

describe("VendorPrices (#425)", function()
  local ns = helper.load("BetterAH/Core/VendorPrices.lua")
  local VendorPrices = ns.VendorPrices
  local RUNE_THREAD, CRYSTAL_VIAL = 14341, 8925

  it("knows common vendor reagents without a visit", function()
    local v = VendorPrices.new({})
    assert.equal(5000, v:price(RUNE_THREAD))
    assert.equal(500, v:price(CRYSTAL_VIAL))
    assert.is_nil(v:price(424242))
  end)

  it("prefers the price recorded at a merchant (reputation discounts)", function()
    local v = VendorPrices.new({})
    v:record({ { item = RUNE_THREAD, price = 4500, stack = 1 }, { item = CRYSTAL_VIAL, price = 2250, stack = 5 } })
    assert.equal(4500, v:price(RUNE_THREAD))
    assert.equal(450, v:price(CRYSTAL_VIAL))
  end)

  it("follows the latest merchant, in whole copper", function()
    local v = VendorPrices.new({})
    v:record({ { item = 1, price = 300, stack = 1 } })
    v:record({ { item = 1, price = 400, stack = 1 } })
    assert.equal(400, v:price(1))
    v:record({ { item = 3371, price = 18, stack = 5 } })
    assert.equal(4, v:price(3371))
  end)

  it("ignores broken entries and starts over from a broken store", function()
    local v = VendorPrices.new({ [5] = "x", [6] = 12, nope = 3 })
    assert.equal(12, v:price(6))
    assert.is_nil(v:price(5))
    v:record({ { item = 2, price = 0, stack = 1 }, { item = "x", price = 5, stack = 1 }, { item = 3, price = 9 } })
    assert.is_nil(v:price(2))
    assert.equal(9, v:price(3))
    assert.same({}, VendorPrices.new("broken").store)
  end)

  describe("read", function()
    local function env(items)
      return {
        GetMerchantNumItems = function() return #items end,
        GetMerchantItemID = function(i) return items[i].id end,
        C_MerchantFrame = { GetItemInfo = function(i) return items[i].info end },
      }
    end

    it("reads gold-priced items with price per stack", function()
      local out = VendorPrices.read(env({
        { id = CRYSTAL_VIAL, info = { name = "Crystal Vial", price = 2250, stackCount = 5 } },
        -- Bought with tokens or items: no gold price.
        { id = 99, info = { name = "Token gear", price = 0, stackCount = 1, hasExtendedCost = true } },
        { id = 98, info = { name = "Badge thing", price = 500, stackCount = 1, hasExtendedCost = true } },
        { id = 97, info = { name = "Limited", price = 500, stackCount = 1, numAvailable = 3 } },
        { id = 96, info = { name = "Unlimited", price = 700, stackCount = 1, numAvailable = -1 } },
      }))
      assert.same({ { item = CRYSTAL_VIAL, price = 2250, stack = 5 }, { item = 96, price = 700, stack = 1 } }, out)
    end)

    it("reads nothing from a client without the merchant calls", function()
      assert.same({}, VendorPrices.read({}))
    end)
  end)

  it("records prices when a merchant window opens", function()
    local ns2 = helper.load("BetterAH/Core/VendorPrices.lua")
    helper.load("BetterAH/Game/MerchantReader.lua", ns2)
    ns2.vendorPrices = ns2.VendorPrices.new({})
    local frame
    local env = {
      GetMerchantNumItems = function() return 1 end,
      GetMerchantItemID = function() return 14341 end,
      C_MerchantFrame = { GetItemInfo = function() return { price = 4500, stackCount = 1 } end },
      CreateFrame = function()
        frame = { events = {} }
        function frame:RegisterEvent(e) self.events[e] = true end
        function frame:SetScript(_, fn) self.onEvent = fn end
        return frame
      end,
    }
    ns2.MerchantReader.install(env, ns2)
    assert.is_true(frame.events.MERCHANT_SHOW)
    frame.onEvent(frame, "MERCHANT_SHOW")
    assert.equal(4500, ns2.vendorPrices:price(14341))
  end)
end)
