-- Addon entry point. Every file receives (addonName, ns) from the client;
-- ns is the shared private namespace for the addon's modules.
local addonName, ns = ...

ns.name = addonName
ns.modules = ns.modules or {}

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, loadedName)
  if event == "ADDON_LOADED" and loadedName == addonName then
    BetterAHDB = BetterAHDB or {}
    ns.db = BetterAHDB
    BetterAHDB.prices = BetterAHDB.prices or {}
    if ns.PriceDB then ns.prices = ns.PriceDB.new(BetterAHDB.prices) end
    BetterAHDB.characters = BetterAHDB.characters or {}
    if ns.CharacterRecords then ns.characters = ns.CharacterRecords.new(BetterAHDB.characters) end
    BetterAHDB.posting = BetterAHDB.posting or {}
    if ns.Posting then ns.posting = ns.Posting.Settings.new(BetterAHDB.posting) end
    BetterAHDB.purchases = BetterAHDB.purchases or {}
    if ns.Purchases then ns.purchases = ns.Purchases.new(BetterAHDB.purchases) end
    -- Sniped greens and their disenchants (#254). SnipeProfit.new starts a broken store over.
    if ns.SnipeProfit then
      ns.snipeProfit = ns.SnipeProfit.new(BetterAHDB.snipeProfit)
      BetterAHDB.snipeProfit = ns.snipeProfit.store
    end
    -- The auction house ledger (#137). Ledger.new starts a broken store over.
    if ns.Ledger then
      ns.ledger = ns.Ledger.new(BetterAHDB.ledger)
      BetterAHDB.ledger = ns.ledger.store
    end
    -- Investments (#307), account-wide. Investments.new starts a broken store over.
    if ns.Investments then
      ns.investments = ns.Investments.new(BetterAHDB.investments)
      BetterAHDB.investments = ns.investments.store
    end
    -- Buy orders (#314), account-wide. BuyOrders.new drops broken orders.
    if ns.BuyOrders then
      ns.buyOrders = ns.BuyOrders.new(BetterAHDB.buyOrders)
      BetterAHDB.buyOrders = ns.buyOrders.store
    end
    -- Item snipes (#441), account-wide. ItemSnipes.new drops broken snipes.
    if ns.ItemSnipes then
      ns.itemSnipes = ns.ItemSnipes.new(BetterAHDB.itemSnipes)
      BetterAHDB.itemSnipes = ns.itemSnipes.store
    end
    -- Recipes of every opened profession window, per character (#424). Crafting.new drops broken ones.
    if ns.Crafting then
      ns.recipes = ns.Crafting.new(BetterAHDB.recipes)
      BetterAHDB.recipes = ns.recipes.store
    end
    -- The Crafting profit view's settings: its filters (#490), cleaned by Crafting.savedFilters.
    if type(BetterAHDB.crafting) ~= "table" then BetterAHDB.crafting = {} end
    ns.craftingSettings = BetterAHDB.crafting
    -- Vendor reagent prices recorded at merchants (#425). VendorPrices.new drops broken entries.
    if ns.VendorPrices then
      ns.vendorPrices = ns.VendorPrices.new(BetterAHDB.vendor)
      BetterAHDB.vendor = ns.vendorPrices.store
    end
    -- Vendor flipping (#492): learned merchant payouts and the flips held, with the synced vendor price list.
    if ns.VendorFlip then
      ns.vendorFlip = ns.VendorFlip.new(BetterAHDB.vendorFlip, ns.VendorSellData)
      BetterAHDB.vendorFlip = ns.vendorFlip.store
    end
    BetterAHDB.tooltip = BetterAHDB.tooltip or {}
    ns.tooltipSettings = BetterAHDB.tooltip
    BetterAHDB.disenchant = BetterAHDB.disenchant or {}
    ns.disenchant = BetterAHDB.disenchant
    -- Browse's search history and history panel width (#129). A hand-edited or broken value starts over.
    if type(BetterAHDB.browse) ~= "table" then BetterAHDB.browse = {} end
    if type(BetterAHDB.browse.history) ~= "table" then BetterAHDB.browse.history = {} end
    ns.browseSettings = BetterAHDB.browse
    if ns.SearchHistory then ns.searchHistory = ns.SearchHistory.new(BetterAHDB.browse.history) end
    -- Each view's detail panel width (#236), by view id.
    if type(BetterAHDB.panes) ~= "table" then BetterAHDB.panes = {} end
    ns.paneSettings = BetterAHDB.panes
    -- My bids (#95): per character, the auctions bid on and what was bid (Core/MyBids.lua).
    if type(BetterAHDB.bids) ~= "table" then BetterAHDB.bids = {} end
    ns.bidSettings = BetterAHDB.bids
    -- The Mailbox window's settings (#154): replace = false keeps Blizzard's mail frame.
    if type(BetterAHDB.mail) ~= "table" then BetterAHDB.mail = {} end
    ns.mailSettings = BetterAHDB.mail
    BetterAHDB.fullScan = BetterAHDB.fullScan or {}
    if ns.auctionAPI then ns.auctionAPI:useStore(BetterAHDB.fullScan) end
    self:UnregisterEvent("ADDON_LOADED")
  end
end)
