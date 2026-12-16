std = "lua51"
max_line_length = 120
-- PriceHistory.lua: generated data (#332), one long line per item.
exclude_files = { ".luarocks", "lua_modules", "BetterAH/PriceHistory.lua", "companion/core/tests/golden/PriceHistory.lua" }

-- WoW client globals the addon writes.
globals = { "BetterAHDB", "SLASH_BETTERAH1", "SlashCmdList" }

-- WoW client globals the addon reads. Add to this list as new APIs are used.
read_globals = {
  "CreateFrame", "GetBuildInfo", "UnitName", "UnitNameUnmodified", "Constants", "C_Container", "GetRealmName", "GetNormalizedRealmName", "UnitGUID", "UnitFactionGroup",
  "GetCurrentRegionName",
  "C_GameRules", "Enum", "C_Seasons", "C_Realm", "GetServerTime", "GetItemInfo", "GetItemInfoInstant", "GetMoney", "ItemLocation", "AUCTION_DURATION_ONE", "AUCTION_DURATION_TWO", "AUCTION_DURATION_THREE",
  "C_AuctionHouse", "C_Timer", "C_Item", "C_Map", "debugprofilestop",
  "QueryAuctionItems", "GetNumAuctionItems", "GetAuctionItemInfo", "GetAuctionItemLink",
  "CanSendAuctionQuery", "PostAuction", "StartAuction", "CancelAuction", "PlaceAuctionBid",
  "ClickAuctionSellItemButton", "GetAuctionSellItemInfo", "CalculateAuctionDeposit", "GetOwnerAuctionItems",
  "DEFAULT_CHAT_FRAME", "UIParent", "UISpecialFrames", "GetCursorPosition", "IsMouseButtonDown", "GameTooltip",
  "AuctionFrame", "AuctionHouseFrame", "CloseAuctionHouse", "hooksecurefunc", "ChatEdit_InsertLink",
  "GetItemQualityColor", "TooltipDataProcessor", "ItemRefTooltip", "GetCoinTextureString", "GetItemCount",
  "IsShiftKeyDown", "IsAltKeyDown", "CursorHasItem", "ClearCursor", "HandleModifiedItemClick", "C_CurrencyInfo",
  "C_TradeSkillUI", "C_MerchantFrame", "GetMerchantNumItems", "GetMerchantItemID", "SpellIsTargeting", "MerchantFrame",
  "ERR_VENDOR_DOESNT_BUY",
}

files["spec/"] = { std = "+busted" }
-- Generated data: one item per line, as long as its numbers make it.
files["companion/core/tests/golden/SellTimes.lua"] = { max_line_length = false }
files["companion/core/tests/golden/SnipeTimes.lua"] = { max_line_length = false }
files["BetterAH/SnipeTimes.lua"] = { max_line_length = false }
files["spec/fake_client.lua"] = { self = false } -- stub methods ignore self
