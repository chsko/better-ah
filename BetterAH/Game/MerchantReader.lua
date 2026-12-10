-- Merchant reader (#425): records the open merchant's gold prices in addon.vendorPrices
-- (Core/VendorPrices.lua) whenever a merchant window opens. Thin on purpose: VendorPrices.read does the reading.
-- The list may still be loading on MERCHANT_SHOW, so MERCHANT_UPDATE reads it again.
local _, ns = ...
ns = ns or {}

local MerchantReader = {}

MerchantReader.EVENTS = { "MERCHANT_SHOW", "MERCHANT_UPDATE" }

function MerchantReader.install(env, addon)
  local frame = env.CreateFrame("Frame")
  for _, event in ipairs(MerchantReader.EVENTS) do pcall(frame.RegisterEvent, frame, event) end
  frame:SetScript("OnEvent", function()
    if addon.vendorPrices and addon.VendorPrices then addon.vendorPrices:record(addon.VendorPrices.read(env)) end
  end)
  return frame
end

ns.MerchantReader = MerchantReader
if CreateFrame then MerchantReader.install(_G, ns) end
return MerchantReader
