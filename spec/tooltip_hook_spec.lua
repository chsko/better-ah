local helper = require("spec.helper")

-- The hook's own job: read the item from the client, hand it to TooltipPrices and draw the answer.
-- The real tooltip and its refresh on Shift need the client (see #119).
describe("TooltipHook", function()
  local ns, env, tip, lines

  local link = "|cff1eff00|Hitem:4251:0:0:0:0:0:-34:0|h[Hillman's Shoulders]|h|r"

  before_each(function()
    ns = helper.load("BetterAH/Core/Money.lua")
    for _, f in ipairs({ "MarketValue", "PriceDB", "Disenchant", "Purchases", "TooltipPrices", "CharacterRecords" }) do
      helper.load("BetterAH/Core/" .. f .. ".lua", ns)
    end
    helper.load("BetterAH/Game/TooltipHook.lua", ns)
    ns.AuctionAPI = { currentMarket = function() return "/Normal/Horde" end }
    ns.prices = ns.PriceDB.new({})
    ns.purchases = ns.Purchases.new({})
    ns.tooltipSettings = {}
    lines = {}
    tip = {
      item = link,
      GetItem = function(self) return "Hillman's Shoulders", self.item end,
      AddLine = function(_, text) lines[#lines + 1] = text end,
      AddDoubleLine = function(_, left, right) lines[#lines + 1] = left .. " | " .. right end,
      Show = function() end,
    }
    env = {
      GameTooltip = tip, now = 86400 * 100, shift = false, count = 1,
      GetServerTime = function() return env.now end,
      IsShiftKeyDown = function() return env.shift end,
      -- Like the Forever client (#153): no global GetItemInfo, GetItemCount or GetCoinTextureString.
      C_Item = {
        GetItemCount = function() return env.count end,
        -- name, link, quality, item level, required level, class, subclass, max stack, equip slot, icon, sell, classID
        GetItemInfo = function() return "Hillman's Shoulders", link, 2, 26, 21, "Armor", "Leather", 1,
          "INVTYPE_SHOULDER", 0, 500, 4 end,
      },
    }
  end)

  it("adds the block to the main tooltip with market value, disenchant value, paid and profit", function()
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:4251"] = { value = 42000 }, ["i:11083"] = { value = 3000 },
      ["i:11082"] = { value = 9000 }, ["i:11084"] = { value = 8000 } })
    ns.purchases:bought(4251, link, 1, 21000, env.now)
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.equal(" ", lines[1])
    assert.equal("Better AH", lines[2])
    assert.equal("Market value | 4g 20s 0c", lines[3])
    assert.matches("^Disenchant value | ", lines[4])
    assert.equal("   Soul Dust | 75% · 1-2", lines[5])
    assert.equal("   Greater Astral Essence | 20% · 1-2", lines[6])
    assert.equal("   Large Glimmering Shard | 5% · 1", lines[7])
    assert.equal("   " .. ns.TooltipPrices.SALVAGER_LINE, lines[8])
    assert.equal("You paid | 2g 10s 0c", lines[9])
    assert.equal("Profit now | +1g 89s 0c est.", lines[10], "no scan of it: market value, marked est. (#468)")
    assert.matches("^Profit if disenchanted | ", lines[11])
  end)

  it("prices Profit now from a fresh scan with Min buyout off, matching the player's own auction (#468)", function()
    ns.tooltipSettings = { lowest = false, disenchant = false, materials = false }
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:4251"] = { value = 42000 } })
    ns.prices:recordSeen("/Normal/Horde", env.now - 60, { ["i:4251"] = { lowest = 30000, quantity = 3 } })
    ns.purchases:bought(4251, link, 1, 21000, env.now)
    ns.TooltipHook.new(env, ns):onItem(tip)
    -- 1c under 3g: 29,999 x 0.95 = 28,499, less 2g 10s.
    assert.equal("Profit now | +74s 99c", lines[#lines])
    ns.MyAuctionsAPI = { readOwned = function() return { { itemID = 4251, unit = 30000 }, { itemID = 4251,
      unit = 25000, sold = true } } end }
    ns.myAuctionsAPI = { open = true }
    lines = {}
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.equal("Profit now | +75s 0c", lines[#lines], "the 3g auction is the player's own: matched, not undercut")
  end)

  it("adds when the item is cheapest to buy from the companion's data, with buy advice when not in the bags (#470)",
    function()
    helper.load("BetterAH/Core/SellTimes.lua", ns)
    env.count = 0
    ns.tooltipSettings = { disenchant = false, materials = false }
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:4251"] = { value = 42000 } })
    ns.SellTimesData = { version = 1, generated = env.now, market = "/Normal/Horde", days = 26,
      items = { [4251] = { buy = 27, buyDay = 2, buyLow = 30000 } } }
    ns.TooltipHook.new(env, ns):onItem(tip)
    local text = table.concat(lines, "\n")
    assert.matches("\nBuy\n", text)
    assert.matches("Best day | Tuesday", text, 1, true)
    assert.matches("Advice | Buy Tue 03:00%-06:00", text)
  end)

  it("lists the disenchant materials with the shared Arcane Salvager setting, and without a price (#301)", function()
    ns.disenchant = { salvager = false }
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.equal(ns.TooltipPrices.NO_PRICE, lines[3])
    assert.equal("Disenchants into", lines[4], "a heading of their own without a disenchant value")
    assert.equal("   Soul Dust | 75% · 1-2", lines[5])
    assert.equal("   Large Glimmering Shard | 5% · 1", lines[7])
    assert.is_nil(lines[8], "no Salvager line while it isn't counted")
    lines = {}
    ns.tooltipSettings = { materials = false }
    ns.disenchant = {}
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.is_nil(lines[4], "the part turned off")
  end)

  it("says when an item has no price, and leaves comparison tooltips alone", function()
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.equal(ns.TooltipPrices.NO_PRICE, lines[3])
    lines = {}
    local other = setmetatable({}, { __index = tip })
    ns.TooltipHook.new(env, ns):onItem(other)
    assert.same({}, lines)
  end)

  it("adds nothing when the setting is off", function()
    ns.tooltipSettings.show = false
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.same({}, lines)
  end)

  it("skips a quest item with no price: it can never be on the auction house", function()
    env.C_Item.GetItemInfo = function()
      return "Quest Thing", link, 1, 10, 1, "Quest", "Quest", 1, "", 0, 0, 12, 0, 4
    end
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.same({}, lines)
  end)

  it("skips a soulbound item with no price that doesn't disenchant", function()
    env.C_Item.GetItemInfo = function()
      return "Bound Thing", link, 1, 20, 15, "Armor", "Cloth", 1, "INVTYPE_CHEST", 0, 0, 4, 1, 1
    end
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.same({}, lines)
  end)

  it("shows a soulbound green's disenchant materials, without the no-price message (#301)", function()
    env.C_Item.GetItemInfo = function()
      return "Bound Thing", link, 2, 20, 15, "Armor", "Cloth", 1, "INVTYPE_CHEST", 0, 0, 4, 1, 1
    end
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:10940"] = { value = 1000 } })
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.equal("Better AH", lines[2])
    assert.matches("^Disenchant value | ", lines[3])
    assert.equal("   Strange Dust | 75% · 2-3", lines[4])
  end)

  it("draws the tooltip again when the Arcane Salvager is switched within the same second (#301)", function()
    local hook = ns.TooltipHook.new(env, ns)
    hook:onItem(tip)
    assert.equal(8, #lines)
    lines, ns.disenchant = {}, { salvager = false }
    hook:onItem(tip)
    assert.equal(7, #lines)
  end)

  it("draws the full block once an item that wasn't cached has loaded", function()
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:4251"] = { value = 42000 }, ["i:11083"] = { value = 3000 } })
    local info = env.C_Item.GetItemInfo
    env.C_Item.GetItemInfo = function() end
    local hook = ns.TooltipHook.new(env, ns)
    hook:onItem(tip)
    assert.is_nil(lines[4])
    lines, env.C_Item.GetItemInfo = {}, info
    hook:onItem(tip)
    assert.matches("^Disenchant value | ", lines[4])
  end)

  it("never breaks the tooltip when something in it throws", function()
    ns.prices = { marketValue = function() error("bad data") end }
    assert.has_no.errors(function() ns.TooltipHook.new(env, ns):onItem(tip) end)
    assert.same({}, lines)
  end)

  it("draws money with the coin icons from C_CurrencyInfo", function()
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:4251"] = { value = 42000 } })
    env.C_CurrencyInfo = { GetCoinTextureString = function(c) return "coins:" .. c end }
    env.GetCoinTextureString = function() return "old global" end
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.equal("Market value | coins:42000", lines[3])
  end)

  it("still reads a client that has only the old globals", function()
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:4251"] = { value = 42000 }, ["i:11083"] = { value = 3000 } })
    env.GetItemInfo, env.C_Item = env.C_Item.GetItemInfo, nil
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.matches("^Disenchant value | ", lines[4])
  end)

  it("shows the bag totals on the main tooltip while Shift is held", function()
    ns.prices:importPrices("/Normal/Horde", env.now, { ["i:4251"] = { value = 42000 } })
    env.shift, env.count = true, 3
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.equal("Better AH |cff9d9d9d(3 in bags)|r", lines[2])
    assert.equal("Market value | 12g 60s 0c", lines[3])
  end)
end)

describe("TooltipHook, an item not in the bags", function()
  it("shows no paid price or profit on someone else's copy", function()
    local ns = helper.load("BetterAH/Core/Money.lua")
    for _, f in ipairs({ "MarketValue", "PriceDB", "Disenchant", "Purchases", "TooltipPrices" }) do
      helper.load("BetterAH/Core/" .. f .. ".lua", ns)
    end
    helper.load("BetterAH/Game/TooltipHook.lua", ns)
    ns.AuctionAPI = { currentMarket = function() return "/Normal/Horde" end }
    ns.prices, ns.purchases, ns.tooltipSettings = ns.PriceDB.new({}), ns.Purchases.new({}), {}
    ns.prices:importPrices("/Normal/Horde", 100, { ["i:2589"] = { value = 100 } })
    ns.purchases:bought(2589, nil, 5, 300, 100)
    local lines = {}
    local tip = { GetItem = function() return "Linen Cloth", "item:2589" end, Show = function() end,
      AddLine = function(_, t) lines[#lines + 1] = t end,
      AddDoubleLine = function(_, l) lines[#lines + 1] = l end }
    local env = { GameTooltip = tip, GetServerTime = function() return 100 end,
      C_Item = { GetItemCount = function() return 0 end,
        GetItemInfo = function() return "Linen Cloth", "item:2589", 1, 5, 0, "Trade Goods", "Cloth", 20 end } }
    ns.TooltipHook.new(env, ns):onItem(tip)
    assert.same({ " ", "Better AH |cff9d9d9d(each)|r", "Market value" }, lines)
  end)
end)
