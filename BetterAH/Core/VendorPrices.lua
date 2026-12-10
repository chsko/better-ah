-- Vendor reagent prices (#425): what a merchant charges for reagents such as vials, thread and flux, so
-- crafting costs don't price them at the auction house. Recorded when a merchant window opens (the
-- character's reputation discount included), else a small bundled table of full prices. Pure apart from
-- read(env), which reads the open merchant through the given client table. Specs in spec/vendor_prices_spec.lua.
--
-- Stored in BetterAHDB.vendor as store[itemID] = whole copper each, from the latest merchant seen selling it.
-- Game/MerchantReader.lua records on MERCHANT_SHOW / MERCHANT_UPDATE.
local _, ns = ...
ns = ns or {}

local VendorPrices = {}
VendorPrices.__index = VendorPrices

-- Full vendor prices each, from azeroth.wiki's Forever vendor observations (2026-12-10; 10% reputation
-- discounts taken back out). A merchant visit replaces these with what that character pays.
VendorPrices.BUNDLED = {
  [2320] = 10,    -- Coarse Thread
  [2321] = 100,   -- Fine Thread
  [4291] = 500,   -- Silken Thread
  [8343] = 2000,  -- Heavy Silken Thread
  [14341] = 5000, -- Rune Thread
  [3371] = 4,     -- Empty Vial
  [3372] = 40,    -- Leaded Vial
  [8925] = 500,   -- Crystal Vial
  [18256] = 6000, -- Imbued Vial
  [4289] = 50,    -- Salt
  [2880] = 100,   -- Weak Flux
  [3466] = 2000,  -- Strong Flux
  [11291] = 4500, -- Star Wood
  [2678] = 2,     -- Mild Spices
}

local function positive(v)
  v = tonumber(v)
  if v and v > 0 and v == v and v ~= math.huge then return v end
  return nil
end

function VendorPrices.new(store)
  if type(store) ~= "table" then store = {} end
  for k, v in pairs(store) do
    if type(k) ~= "number" or not positive(v) then store[k] = nil end
  end
  return setmetatable({ store = store }, VendorPrices)
end

-- Records a merchant's items ({ item, price = copper for stack units, stack }) as whole copper each. The
-- latest merchant wins, so a price that changes is followed.
function VendorPrices:record(items)
  for _, it in ipairs(type(items) == "table" and items or {}) do
    local item, price = type(it) == "table" and tonumber(it.item), type(it) == "table" and positive(it.price)
    if item and price then
      self.store[item] = math.max(1, math.floor(price / (positive(it.stack) or 1) + 0.5))
    end
  end
end

-- An item's vendor price each, or nil when no merchant sells it as far as Better AH knows.
function VendorPrices:price(item)
  item = tonumber(item)
  return item and (self.store[item] or VendorPrices.BUNDLED[item]) or nil
end

-- The open merchant's gold-priced items as { item, price, stack }. Forever has no GetMerchantItemInfo
-- (api.json 70790): C_MerchantFrame.GetItemInfo(i) gives { price, stackCount, hasExtendedCost, ... }.
-- Items with an extended cost (tokens, items) are left out: their gold price isn't the whole price; so are
-- limited-stock items (numAvailable 0 or more; -1 means unlimited), which can't be bought at will.
function VendorPrices.read(env)
  local out = {}
  local api = env.C_MerchantFrame
  if type(env.GetMerchantNumItems) ~= "function" or type(env.GetMerchantItemID) ~= "function"
    or type(api) ~= "table" or type(api.GetItemInfo) ~= "function" then
    return out
  end
  local ok, n = pcall(env.GetMerchantNumItems)
  for i = 1, ok and tonumber(n) or 0 do
    local okInfo, info = pcall(api.GetItemInfo, i)
    local okId, id = pcall(env.GetMerchantItemID, i)
    local limited = type(info) == "table" and (tonumber(info.numAvailable) or -1) >= 0
    if okInfo and okId and type(info) == "table" and not info.hasExtendedCost and not limited and tonumber(id)
      and positive(info.price) then
      out[#out + 1] = { item = tonumber(id), price = info.price, stack = positive(info.stackCount) or 1 }
    end
  end
  return out
end

ns.VendorPrices = VendorPrices
return VendorPrices
