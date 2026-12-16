local helper = require("spec.helper")
local fake = require("spec.fake_client")

local function setup(opts)
  local env = fake.new(opts)
  local ns = helper.load("BetterAH/Core/WindowModel.lua")
  helper.load("BetterAH/Core/BrowseFilters.lua", ns)
  helper.load("BetterAH/Core/Browse.lua", ns)
  helper.load("BetterAH/Core/SearchHistory.lua", ns)
  helper.load("BetterAH/Core/Buying.lua", ns)
  local core = { "Money", "Time", "MarketKey", "MarketValue", "Disenchant", "ValueHistory", "Targets", "Sniper",
    "PriceDB", "CharacterRecords", "MatFloors", "EssenceSwap", "Posting", "PostQueue", "SelfTest", "Probes",
    "Purchases", "SnipeProfit", "TooltipPrices", "MyAuctions", "MyBids", "Ledger", "Investments", "BuyOrders",
    "ItemSnipes", "ItemNames",
    "PriceHistory", "SellTimes", "SnipeTimes", "VendorPrices", "Crafting" }
  for _, file in ipairs(core) do
    helper.load("BetterAH/Core/" .. file .. ".lua", ns)
  end
  helper.load("BetterAH/Core/AutoScan.lua", ns)
  helper.load("BetterAH/Game/AuctionAPI.lua", ns)
  helper.load("BetterAH/Game/PostingAPI.lua", ns)
  helper.load("BetterAH/Game/SnipeAPI.lua", ns)
  helper.load("BetterAH/UI/Loading.lua", ns)
  helper.load("BetterAH/UI/Dropdown.lua", ns)
  helper.load("BetterAH/UI/SellChart.lua", ns)
  helper.load("BetterAH/UI/PostView.lua", ns)
  helper.load("BetterAH/UI/SnipeView.lua", ns)
  helper.load("BetterAH/UI/ResultsView.lua", ns)
  helper.load("BetterAH/UI/ValueChart.lua", ns)
  helper.load("BetterAH/UI/DisenchantView.lua", ns)
  helper.load("BetterAH/UI/SettingsView.lua", ns)
  helper.load("BetterAH/Game/BrowseAPI.lua", ns)
  helper.load("BetterAH/UI/PriceChart.lua", ns)
  helper.load("BetterAH/UI/ItemSnipeForm.lua", ns)
  helper.load("BetterAH/UI/BrowseItemView.lua", ns)
  helper.load("BetterAH/UI/BrowseHistory.lua", ns)
  helper.load("BetterAH/UI/BrowseFilterBar.lua", ns)
  helper.load("BetterAH/UI/BrowseView.lua", ns)
  helper.load("BetterAH/Game/MyAuctionsAPI.lua", ns)
  helper.load("BetterAH/UI/MyAuctionsView.lua", ns)
  helper.load("BetterAH/Game/MyBidsAPI.lua", ns)
  helper.load("BetterAH/UI/MyBidsView.lua", ns)
  helper.load("BetterAH/Game/LedgerAPI.lua", ns)
  helper.load("BetterAH/UI/LedgerView.lua", ns)
  helper.load("BetterAH/Game/TooltipHook.lua", ns)
  helper.load("BetterAH/UI/InvestmentsView.lua", ns)
  helper.load("BetterAH/UI/BuyOrdersView.lua", ns)
  helper.load("BetterAH/UI/CraftingView.lua", ns)
  helper.load("BetterAH/UI/ItemSnipeView.lua", ns)
  helper.load("BetterAH/Core/SnipeQueue.lua", ns)
  helper.load("BetterAH/UI/SnipeEngine.lua", ns)
  helper.load("BetterAH/UI/SnipeHub.lua", ns)
  helper.load("BetterAH/Core/DetailPane.lua", ns)
  helper.load("BetterAH/UI/Divider.lua", ns)
  helper.load("BetterAH/UI/Window.lua", ns)
  ns.prices = ns.PriceDB.new({})
  -- Auto scan (#30) is off unless a spec turns it on, so scans start only where a spec starts one.
  ns.autoScan = false
  ns.characters = ns.CharacterRecords.new({})
  ns.posting = ns.Posting.Settings.new({})
  ns.purchases = ns.Purchases.new({})
  ns.snipeProfit = ns.SnipeProfit.new({})
  ns.searchHistory = ns.SearchHistory.new({})
  ns.browseSettings = {}
  ns.paneSettings = opts and opts.panes or {}
  ns.bidSettings = {}
  ns.tooltipSettings = {}
  ns.AuctionAPI.install(env, ns)
  ns.PostingAPI.install(env, ns)
  ns.SnipeAPI.install(env, ns)
  ns.BrowseAPI.install(env, ns)
  ns.MyAuctionsAPI.install(env, ns)
  ns.MyBidsAPI.install(env, ns)
  ns.ledger = ns.Ledger.new({})
  ns.LedgerAPI.install(env, ns)
  if opts and opts.tracker then
    helper.load("BetterAH/Game/CharacterTracker.lua", ns)
    ns.CharacterTracker.install(env, ns)
  end
  if opts and opts.watch then ns.disenchantWatch = {} end -- a stand-in DisenchantWatch, for its onChange
  local w = ns.Window.install(env, ns)
  if opts and opts.debug then
    helper.load("BetterAH/Core/DebugLog.lua", ns)
    helper.load("BetterAH/Game/DebugHooks.lua", ns)
    ns.DebugHooks.install(env, ns)
    ns.DebugHooks.load(env)
  end
  return env, w, ns
end

-- The sidebar button of a view; the views that are Snipe's tabs now (#462) give their tab's button.
local HUB_TABS = { disenchant = "targets", itemsnipe = "items", orders = "orders" }
-- A Snipe tab's view as it was before one session ran every kind (#462): its Start, card, log and settings are
-- the session's (SnipeEngine), the rest the view's own. start and stop run the session.
local ENGINE_KEYS = { startButton = true, buyButton = true, passButton = true, cardText = true, cardName = true,
  cardLabel = true, logText = true, spentText = true, card = true, keepInput = true, capInput = true, box = true,
  log = true, spentLabel = true, sessionHead = true, boughtText = true, missedText = true, badge = true,
  badgeText = true }
local function sessionView(w, v)
  local e = w.snipeEngine
  return setmetatable({}, { __index = function(_, k)
    -- The Items tab called its card's find card(), and the card's frame cardFrame.
    if v.kind == "item" and k == "card" then
      return function() local top = e:top(); return top and top.ref or nil end
    end
    if k == "cardFrame" then return e.card end
    if ENGINE_KEYS[k] then return e[k] end
    if k == "stop" or k == "start" then return function(_, ...) return e[k](e, ...) end end
    if k == "buy" then return function() return e:buy("the Buy button") end end
    if k == "setKeep" then return function(_, text) e:saveSetting("keep", text); e:refresh() end end
    local x = v[k]
    if type(x) == "function" then return function(_, ...) return x(v, ...) end end
    return x
  end, __newindex = v })
end

local function sidebarButton(w, id)
  if HUB_TABS[id] and w.snipeHub then return w.snipeHub.buttons[HUB_TABS[id]] end
  return w.buttons[id]
end

describe("Window", function()
  it("shows Better AH and conceals Blizzard's window when the auction house opens", function()
    local env, w = setup()
    env.openAuctionHouse()
    assert.is_true(env.BetterAHFrame:IsShown())
    assert.equal("PortraitFrameTemplate", env.BetterAHFrame.template, "the same frame as Blizzard's auction house")
    assert.equal("Better AH", env.BetterAHFrame.title)
    assert.equal("Interface\\Icons\\INV_Misc_Coin_02", env.BetterAHFrame.portrait)
    assert.equal(2, w.textLayer:GetFrameLevel(), "texts draw above the panel art")
    assert.equal("auctionhouse-background-categories", w.sidebarPanel.Background.atlas)
    assert.equal("auctionhouse-background-index", w.mainPanel.Background.atlas)
    assert.equal(0, env.AuctionFrame.alpha)
    assert.is_false(env.AuctionFrame.mouse)
    assert.is_true(env.AuctionFrame:IsShown(), "Blizzard's window must not be hidden, or the AH closes")
    assert.is_true(env.open)
    assert.equal("Post", w.heading:GetText())
  end)

  it("conceals Blizzard's window before it is drawn, not a frame later", function()
    local env = setup()
    env.open = true
    env.AuctionFrame:Show()
    env.fire("AUCTION_HOUSE_SHOW")
    assert.equal(0, env.AuctionFrame.alpha, "concealed in the same frame, before any timer runs")
    env.runTimers()
    assert.is_true(env.BetterAHFrame:IsShown())
  end)

  it("conceals Blizzard's window when it shows before the open event, on later visits", function()
    local env = setup()
    env.openAuctionHouse()
    env.CloseAuctionHouse()
    assert.equal(1, env.AuctionFrame.alpha)
    env.open = true
    env.AuctionFrame:Show()
    assert.equal(0, env.AuctionFrame.alpha, "hidden as it shows, before our handler runs")
    env.fire("AUCTION_HOUSE_SHOW")
    env.runTimers()
    assert.is_true(env.BetterAHFrame:IsShown())
    assert.equal(0, env.AuctionFrame.alpha)
  end)

  it("conceals Blizzard's window when it shows after the open event, on later visits", function()
    local env = setup()
    env.openAuctionHouse()
    env.CloseAuctionHouse()
    assert.equal(1, env.AuctionFrame.alpha)
    env.open = true
    env.fire("AUCTION_HOUSE_SHOW")
    env.AuctionFrame:Show()
    assert.equal(0, env.AuctionFrame.alpha, "hidden as it shows")
    assert.is_false(env.AuctionFrame.mouse)
  end)

  it("leaves Blizzard's window alone when it shows while the player chose it", function()
    local env, w = setup()
    env.openAuctionHouse()
    w.toggleButton:Click()
    assert.equal("blizzard", w.model.mode)
    env.AuctionFrame.scripts.OnShow(env.AuctionFrame)
    assert.equal(1, env.AuctionFrame.alpha)
    assert.is_true(env.AuctionFrame.mouse)
  end)

  it("switches the main view from the sidebar", function()
    local env, w = setup()
    env.openAuctionHouse()
    sidebarButton(w, "snipe"):Click()
    assert.equal("Snipe", w.heading:GetText())
    local selected, other = sidebarButton(w, "snipe"), sidebarButton(w, "post")
    assert.is_true(selected.selectedTexture:IsShown())
    assert.equal("auctionhouse-nav-button-select", selected.selectedTexture.atlas)
    assert.equal("GameFontHighlightSmall", selected:GetFontString().font)
    assert.is_false(other.selectedTexture:IsShown())
    assert.equal("GameFontNormalSmall", other:GetFontString().font)
    assert.is_nil(w.buttons.deals, "Deals below market is gone (#460)")
    assert.is_nil(w.buttons.orders, "Buy orders is a Snipe tab")
  end)

  it("shows Snipe's tabs over the targets, item snipes, orders and results (#462)", function()
    local env, w = setup()
    env.openAuctionHouse()
    sidebarButton(w, "snipe"):Click()
    local hub = w.snipeHub
    assert.is_true(hub.row:IsShown())
    assert.equal("targets", hub:current())
    assert.is_true(hub.buttons.targets.selectedTexture:IsShown())
    hub.buttons.orders:Click()
    assert.equal("orders", w.model.view)
    assert.is_true(w.buyOrdersPanel:IsShown())
    assert.is_false(w.disenchantPanel:IsShown())
    assert.is_true(sidebarButton(w, "snipe").selectedTexture:IsShown(), "Snipe stays selected")
    hub.buttons.results:Click()
    assert.equal("disenchant", w.model.view)
    assert.equal("results", w.disenchantView.tab)
    assert.equal("results", hub:current())
    hub.buttons.items:Click()
    assert.equal("itemsnipe", w.model.view)
    sidebarButton(w, "post"):Click()
    assert.is_false(hub.row:IsShown())
    sidebarButton(w, "snipe"):Click()
    assert.equal("items", hub:current(), "back on the tab used last")
    assert.is_nil(hub.buttons.run, "the run tab went into the one Start and card (#462)")
    assert.equal("Start", w.snipeEngine.startButton:GetText(), "one Start on the tab row")
    assert.is_true(w.snipeEngine.startButton:IsVisible())
  end)

  it("draws sidebar entries with Blizzard's category list art, not action buttons", function()
    local env, w = setup()
    env.openAuctionHouse()
    local b = sidebarButton(w, "post")
    assert.is_nil(b.template)
    assert.equal("Post", b:GetText())
    local atlases = {}
    for _, t in ipairs(b.textures) do atlases[t.layer] = t.atlas end
    assert.same({ BACKGROUND = "auctionhouse-nav-button", ARTWORK = "auctionhouse-nav-button-select",
      HIGHLIGHT = "auctionhouse-nav-button-highlight" }, atlases)
  end)

  it("describes every placeholder view", function()
    local env, w = setup()
    env.openAuctionHouse()
    for id in pairs(w.buttons) do
      w:select(id)
      if w.placeholder:IsShown() then assert.is_truthy((w.placeholder:GetText() or ""):find("%w"), id) end
    end
  end)

  it("explains both toggle buttons with tooltips", function()
    local env, w = setup()
    local tip = { lines = {} }
    function tip.SetOwner() end
    function tip.SetText(_, t) tip.title = t end
    function tip.AddLine(_, t) tip.lines[#tip.lines + 1] = t end
    function tip.Show() tip.shown = true end
    function tip.Hide() tip.shown = false end
    env.GameTooltip = tip
    env.openAuctionHouse()
    w.toggleButton.scripts.OnEnter(w.toggleButton)
    assert.equal("Blizzard UI", tip.title)
    assert.equal("Switch to Blizzard's auction house window. Use the Better AH button there to come back.",
      tip.lines[1])
    w.toggleButton.scripts.OnLeave(w.toggleButton)
    assert.is_false(tip.shown)
    w.toggleButton:Click()
    w.returnButton.scripts.OnEnter(w.returnButton)
    assert.equal("Better AH", tip.title)
  end)

  it("toggles to Blizzard's window and back without closing the auction house", function()
    local env, w = setup()
    env.openAuctionHouse()
    w.toggleButton:Click()
    assert.is_false(env.BetterAHFrame:IsShown())
    assert.equal(1, env.AuctionFrame.alpha)
    assert.is_true(env.AuctionFrame.mouse)
    assert.is_true(env.open)
    w.returnButton:Click()
    assert.is_true(env.BetterAHFrame:IsShown())
    assert.equal(0, env.AuctionFrame.alpha)
    assert.is_true(env.open)
  end)

  it("closes the auction house when Better AH's close button is pressed", function()
    local env = setup()
    env.openAuctionHouse()
    env.BetterAHFrameCloseButton:Click()
    assert.is_false(env.open)
    assert.is_false(env.BetterAHFrame:IsShown())
    assert.equal(1, env.AuctionFrame.alpha, "Blizzard's window is restored for next time")
  end)

  it("closes the auction house from Blizzard's window too", function()
    local env, w = setup()
    env.openAuctionHouse()
    w.toggleButton:Click()
    env.AuctionFrame:Hide()
    assert.is_false(env.open)
    assert.is_false(env.BetterAHFrame:IsShown())
  end)

  it("hides Better AH and restores Blizzard's window when the auction house closes", function()
    local env = setup()
    env.openAuctionHouse()
    env.closed = 0
    env.CloseAuctionHouse() -- walking away from the auctioneer
    assert.is_false(env.BetterAHFrame:IsShown())
    assert.equal(1, env.AuctionFrame.alpha)
    assert.equal(1, env.AuctionFrame.scale)
    assert.is_true(env.AuctionFrame.mouse)
    assert.is_true(env.closed <= 2, "no close loop")
  end)

  it("closes with Escape like other game windows", function()
    local env = setup()
    env.openAuctionHouse()
    assert.same({ "BetterAHFrame" }, env.UISpecialFrames)
    env.pressEscape()
    assert.is_false(env.open)
    assert.is_false(env.BetterAHFrame:IsShown())
  end)

  it("stays hidden if the auction house closes before the deferred render runs", function()
    local env = setup()
    env.open = true
    env.AuctionFrame:Show()
    env.fire("AUCTION_HOUSE_SHOW")
    env.CloseAuctionHouse()
    env.runTimers()
    assert.is_false(env.BetterAHFrame ~= nil and env.BetterAHFrame:IsShown())
    assert.equal(1, env.AuctionFrame.alpha)
  end)

  it("restores Blizzard's own mouse setting", function()
    local env, w = setup()
    env.AuctionFrame.mouse = false
    env.openAuctionHouse()
    w.toggleButton:Click()
    assert.is_false(env.AuctionFrame.mouse)
  end)

  it("never creates a second window", function()
    local env, w = setup()
    w:build()
    env.openAuctionHouse()
    local count = 0
    for _, f in ipairs(env.frames) do if f.name == "BetterAHFrame" then count = count + 1 end end
    assert.equal(1, count)
    assert.equal(1, #env.UISpecialFrames)
  end)

  it("adds a self-test check that builds the window", function()
    local env, _, ns = setup()
    local results = ns.Probes.suite():run(env, { db = {} })
    local last = results[#results]
    assert.equal("Better AH window", last.name)
    assert.equal("pass", last.status)
    assert.equal("window created with 11 sidebar entries; close button CloseButton; auction house art found",
      last.detail)
  end)

  it("finds the close button by its global name when it has no parent key", function()
    local env, _, ns = setup({ template = "named" })
    local last = ns.Probes.suite():run(env, { db = {} })
    last = last[#last]
    assert.equal("pass", last.status)
    assert.equal("window created with 11 sidebar entries; close button BetterAHFrameCloseButton; "
      .. "auction house art found", last.detail)
  end)

  it("fails the window check when the client lacks the auction house art", function()
    local env, _, ns = setup({ missingArt = { "auctionhouse-nav-button-select", "auctionhouse-background-index" } })
    local last = ns.Probes.suite():run(env, { db = {} })
    last = last[#last]
    assert.equal("fail", last.status)
    assert.equal("auction house art missing from this client: auctionhouse-background-index, "
      .. "auctionhouse-nav-button-select", last.detail)
  end)

  it("says when it can't check the art", function()
    local env, _, ns = setup({ noAtlasInfo = true })
    local last = ns.Probes.suite():run(env, { db = {} })
    last = last[#last]
    assert.equal("pass", last.status)
    assert.equal("window created with 11 sidebar entries; close button CloseButton; "
      .. "art not checked (no C_Texture.GetAtlasInfo)", last.detail)
  end)

  it("ignores a global with the close button's name that belongs to another frame", function()
    local env, _, ns = setup({ template = "bare" })
    env.BetterAHFrameCloseButton = env.CreateFrame("Button", nil, env.UIParent)
    local last = ns.Probes.suite():run(env, { db = {} })
    last = last[#last]
    assert.equal("fail", last.status)
  end)

  it("closes the window from the template's close button", function()
    local env = setup()
    env.openAuctionHouse()
    env.BetterAHFrame.CloseButton:Click()
    assert.is_false(env.BetterAHFrame:IsShown())
    assert.is_false(env.open)
  end)

  it("fails the window check when the window has no close button", function()
    local env, _, ns = setup({ template = "bare" })
    local last = ns.Probes.suite():run(env, { db = {} })
    last = last[#last]
    assert.equal("fail", last.status)
    assert.equal("window has no close button (looked for CloseButton and BetterAHFrameCloseButton)", last.detail)
  end)

  it("gives every list's scroll bar room from the rows and the panel's edge", function()
    local env, w = setup()
    env.openAuctionHouse()
    local lists = { w.rows, w.altsRows, w.postView.rows, w.disenchantView.targetRows }
    -- Lists start 10 px into the main panel, which is 564 px wide: 554 px to its edge. The bar is 8 px.
    for i, rows in ipairs(lists) do
      local bar = rows.scrollBar
      assert.is_not_nil(bar, "list " .. i)
      local x = bar.points.TOPLEFT.x
      assert.is_true(x >= rows.width + 8, "list " .. i .. ": room from the rows")
      assert.is_true(x + 8 <= 554 - 16, "list " .. i .. ": room from the panel's edge")
      local cells = rows[1]
      local lastCell = cells[#cells]
      assert.is_true(lastCell.points.LEFT.x + lastCell.width <= rows.width, "list " .. i .. ": columns fit the rows")
    end
    assert.equal(140, w.disenchantView.targetRows[1][2].width, "target names keep their room")
  end)

  describe("Prices and history", function()
    local function rowText(w, r)
      local out = {}
      for c, cell in ipairs(w.rows[r]) do out[c] = cell:GetText() end
      return out
    end

    it("asks for a first scan on a market never scanned", function()
      local env, w = setup()
      env.openAuctionHouse()
      w:select("prices")
      assert.is_true(w.pricesPanel:IsShown())
      assert.is_false(w.placeholder:IsShown())
      assert.equal("No scan of this market yet. One starts when the auction house is open.", w.scanStatus:GetText())
    end)

    it("scans and lists items with lowest buyout, quantity and seen time", function()
      local env, w = setup()
      env.auctions = {
        { name = "Wool Cloth", count = 10, buyout = 30500, itemID = 2592 },
        { name = "Linen Cloth", count = 20, buyout = 4000, itemID = 2589 },
      }
      env.openAuctionHouse()
      w:select("prices")
      w:startScan()
      assert.equal("Scanning the auction house (a minute or two).", w.scanStatus:GetText())
      local bar, spinner = w.scanLoading.barFrame, w.scanLoading.spinnerFrame
      assert.is_true(spinner:IsShown(), "a spinner: the auction house doesn't say how far along it is")
      assert.is_false(bar:IsShown(), "not a bar that sweeps over and over")
      env.runTimers()
      assert.equal("Scanned 2 listings of 2 items in 0 seconds.", w.scanStatus:GetText())
      assert.is_false(spinner:IsShown())
      assert.is_false(bar:IsShown())
      assert.same({ "Linen Cloth", "2s 0c", "2s 0c", "20", "just now" }, rowText(w, 1))
      assert.same({ "Wool Cloth", "30s 50c", "30s 50c", "10", "just now" }, rowText(w, 2))
      assert.same({ "", "", "", "", "" }, rowText(w, 3))
    end)

    it("scans by itself when the auction house opens and the last scan is old, and says so", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      ns.prices:recordScan("/1/Horde", env.now - 3600, { { item = "i:1", name = "Thing", count = 1, buyout = 1 } })
      env.auctions = { { name = "Linen Cloth", count = 20, buyout = 4000, itemID = 2589 } }
      local replicate, scans = env.C_AuctionHouse.ReplicateItems, 0
      env.C_AuctionHouse.ReplicateItems = function() scans = scans + 1 return replicate() end
      env.replicateSilent = true
      env.openAuctionHouse()
      assert.equal("Scanned 1 h ago. Next scan in a moment.", w.scanStateText:GetText())
      env.runTimers(2)
      assert.equal(1, scans)
      assert.equal("Scanning the auction house...", w.scanStateText:GetText())
      assert.is_true(w.scanSpinner:IsShown())
      -- Just left of the right-aligned text, not of the whole box.
      local at = w.scanSpinner.points.RIGHT
      assert.equal(w.scanStateText, at.rel)
      assert.equal(-(#"Scanning the auction house..." * 6) - 6, at.x)
      env.replicateSilent = false
      env.fire("REPLICATE_ITEM_LIST_UPDATE")
      env.runTimers(5)
      assert.equal("Scanned just now. Next scan in 15 min.", w.scanStateText:GetText())
      assert.is_false(w.scanSpinner:IsShown())
      assert.equal(-(#"Scanned just now. Next scan in 15 min." * 6) - 6, w.scanSpinner.points.RIGHT.x,
        "moves with the text")
      env.runTimers(14 * 60)
      assert.equal(1, scans, "not before 15 minutes")
      env.runTimers(60)
      assert.equal(2, scans, "again 15 minutes after the last one")
    end)

    it("doesn't scan when the last scan is fresh, and stops when the auction house closes", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      ns.prices:recordScan("/1/Horde", env.now - 4 * 60, { { item = "i:1", name = "Thing", count = 1, buyout = 1 } })
      local replicate, scans = env.C_AuctionHouse.ReplicateItems, 0
      env.C_AuctionHouse.ReplicateItems = function() scans = scans + 1 return replicate() end
      env.openAuctionHouse()
      env.runTimers(5)
      assert.equal(0, scans)
      assert.equal("Scanned 4 min ago. Next scan in 11 min.", w.scanStateText:GetText())
      env.CloseAuctionHouse()
      env.runTimers(20 * 60)
      assert.equal(0, scans, "nothing while the auction house is closed")
      w:renderScanState()
      assert.equal("Scanned 24 min ago. Open the auction house to scan.", w.scanStateText:GetText())
    end)

    it("tries a failed scan again after 2 minutes, then 5", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      local calls = 0
      env.C_AuctionHouse.ReplicateItems = nil
      local get = env.C_AuctionHouse
      setmetatable(get, { __index = function(_, k) if k == "ReplicateItems" then calls = calls + 1 end end })
      env.openAuctionHouse()
      env.runTimers(2)
      assert.equal("Scan failed: this client can't do a full scan (C_AuctionHouse.ReplicateItems is missing). "
        .. "Trying again in 2 min.", w.scanStateText:GetText())
      local before = calls
      env.runTimers(119)
      assert.equal(before, calls)
      env.runTimers(2)
      assert.is_true(calls > before, "tried again")
      assert.matches("Trying again in 5 min.", w.scanStateText:GetText(), 1, true)
    end)

    it("doesn't count closing the auction house mid-scan as a failure, and keeps the title short", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      env.replicateSilent = true
      env.openAuctionHouse()
      env.runTimers(2)
      env.CloseAuctionHouse()
      assert.is_nil(w.scanWhy)
      assert.equal(0, w.scanFailures or 0)
      assert.equal("no reply from the auction house after 120 seconds",
        ns.Window.shortReason("Scan failed. No reply from the auction house after 120 seconds. Full scans may be "
          .. "limited (replicate list: 0 listings before)."))
    end)

    it("shows the result when the auction house replies before the scan call returns", function()
      local env, w = setup()
      env.openAuctionHouse()
      w:select("prices")
      env.auctions = { { name = "Linen Cloth", count = 20, buyout = 4000, itemID = 2589 } }
      local replicate = env.C_AuctionHouse.ReplicateItems
      env.C_AuctionHouse.ReplicateItems = function()
        replicate()
        env.runTimers()
      end
      w:startScan()
      assert.equal("Scanned 1 listings of 1 items in 0 seconds.", w.scanStatus:GetText())
    end)

    it("says why a scan can't start", function()
      local env, w = setup()
      env.openAuctionHouse()
      w:select("prices")
      env.C_AuctionHouse.ReplicateItems = nil
      w:startScan()
      assert.equal("This client can't do a full scan (C_AuctionHouse.ReplicateItems is missing).",
        w.scanStatus:GetText())
    end)

    it("drops the last scan message when the player is on another market", function()
      local env, w = setup()
      env.openAuctionHouse()
      w:select("prices")
      w:startScan()
      env.runTimers()
      env.C_Map = { GetBestMapForUnit = function() return 1446 end }
      w:renderPrices()
      assert.equal("No scan of this market yet. One starts when the auction house is open.", w.scanStatus:GetText())
    end)

    it("shows only the current market's items", function()
      local env, w, ns = setup()
      ns.prices:recordScan("/1/Alliance", env.now, { { item = "i:1", name = "Elsewhere", count = 1, buyout = 1 } })
      env.openAuctionHouse()
      w:select("prices")
      assert.same({ "", "", "", "", "" }, rowText(w, 1))
    end)

    it("shows the last scan time when coming back later", function()
      local env, w, ns = setup()
      ns.prices:recordScan("/1/Horde", env.now - 600, { { item = "i:1", name = "Thing", count = 1, buyout = 1 } })
      env.openAuctionHouse()
      w:select("prices")
      assert.equal("1 items. Last scan of ruleset 1, Horde: 10 min ago.", w.scanStatus:GetText())
      assert.same({ "Thing", "1c", "1c", "1", "10 min ago" }, rowText(w, 1))
    end)

    it("explains the selected item's market value in the detail panel", function()
      local env, w, ns = setup()
      local listings = { { item = "i:1", name = "Troll Target", count = 1, buyout = 1 } }
      for i = 2, 11 do listings[i] = { item = "i:1", name = "Troll Target", count = 10, buyout = 10 * 5000 } end
      ns.prices:recordScan("/1/Horde", env.now - 86400, { { item = "i:1", count = 1, buyout = 3000 } })
      ns.prices:recordScan("/1/Horde", env.now, listings)
      env.openAuctionHouse()
      w:select("prices")
      assert.equal("Select an item to see its market value and how it was worked out.", w.detailBody:GetText())
      w.rows[1].button:Click()
      assert.is_true(w.rows[1].button.selectedTexture:IsShown())
      assert.equal("Troll Target", w.detailTitle:GetText())
      assert.equal(table.concat({
        "Market value: 40s 37c",
        "Lowest buyout: 1c",
        "Quantity listed: 101",
        "",
        "Scan today: the average of the cheapest 30 of 100 listed, leaving out 1 priced far below the rest.",
        "Smoothed over 2 days of the last 14, with recent days counting most.",
        "",
        "Daily value (average of each day's scans and checks)",
        "Today: 50s 0c",
        "Yesterday: 30s 0c",
      }, "\n"), w.detailBody:GetText())
      assert.same({ "Troll Target", "1c", "40s 37c", "101", "just now" }, rowText(w, 1))
    end)

    it("shows a dash for items with no market value and says why in the detail", function()
      local env, w, ns = setup()
      ns.prices:recordScan("/1/Horde", env.now, { { item = "i:9", name = "Bid Only", count = 1, buyout = 0 } })
      env.openAuctionHouse()
      w:select("prices")
      assert.same({ "Bid Only", "bid only", "-", "1", "just now" }, rowText(w, 1))
      w.rows[1].button:Click()
      assert.matches("Market value: none yet", w.detailBody:GetText(), 1, true)
      assert.matches("No buyouts seen in the last 14 days", w.detailBody:GetText(), 1, true)
    end)

    it("clears the detail when the selected item is gone and ignores clicks on empty rows", function()
      local env, w, ns = setup()
      ns.prices:recordScan("/1/Horde", env.now, { { item = "i:1", name = "Thing", count = 1, buyout = 5 } })
      env.openAuctionHouse()
      w:select("prices")
      w.rows[2].button:Click()
      assert.is_nil(w.selected)
      w.pricesPanel.scripts.OnMouseWheel(w.pricesPanel, -1)
      w.rows[1].button:Click()
      assert.equal("i:1", w.selected)
      env.C_Map = { GetBestMapForUnit = function() return 1446 end }
      w:renderPrices()
      assert.is_nil(w.selected)
      assert.equal("", w.detailTitle:GetText())
      assert.is_false(w.rows[1].button:IsShown())
      w:select("post")
      assert.equal("", w.detailBody:GetText(), "other views clear the detail panel")
    end)

    it("tells an item scanned before price history existed to be scanned again", function()
      local _, _, ns = setup()
      local text = ns.Window.detailText({ item = "i:1", seen = 1, lowest = 195 }, nil, nil, {}, 1)
      assert.matches("Scanned before Better AH kept price history", text, 1, true)
    end)

    it("says a market value comes from forever-ah (#539)", function()
      local _, _, ns = setup()
      local text = ns.Window.detailText({ item = "i:1", seen = 1, lowest = 195 }, 100,
        { source = "forever-ah", at = 1 }, {}, 1)
      assert.matches("From forever-ah.com", text, 1, true)
      assert.is_nil(text:find("Smoothed over", 1, true))
    end)

    it("shows what a green item disenchants into, and what that's worth here", function()
      local env, w, ns = setup()
      ns.prices:importPrices("/1/Horde", env.now, { ["i:16204"] = { value = 200 }, ["i:16203"] = { value = 1000 } })
      ns.prices:recordScan("/1/Horde", env.now, { { item = "i:15000", name = "Green Robe", count = 1, buyout = 500 } })
      env.GetItemInfo = function(id)
        if id ~= 15000 then return nil end
        return "Green Robe", "link", 2, 58, 53, "Armor", "Cloth", 1, "INVTYPE_ROBE", 0, 100, 4
      end
      env.openAuctionHouse()
      w:select("prices")
      for r = 1, 14 do
        if w.rows[r][1]:GetText() == "Green Robe" then w.rows[r].button:Click() end
      end
      assert.matches(table.concat({
        "Disenchant value: 7s 0c (6s 65c after the 5% auction house cut)",
        "Illusion Dust (75%, 1-2): 3s 0c",
        "Greater Eternal Essence (20%, 1-2): 4s 0c",
        "Large Brilliant Shard (5%, 1): no price",
        "Materials without a price count as nothing. Scan to price them.",
        "Counts an Arcane Salvager (set in Settings).",
      }, "\n"), w.detailBody:GetText(), 1, true)
      ns.disenchant = { salvager = false }
      w:renderPrices()
      assert.matches("Disenchant value: 5s 25c (4s 98c after the 5% auction house cut)\n"
        .. "Illusion Dust (75%, 1-2): 2s 25c", w.detailBody:GetText(), 1, true)
      assert.is_nil(w.detailBody:GetText():find("Salvager", 1, true))
      env.GetItemInfo = function() return nil end
      w:renderPrices()
      assert.is_nil(w.detailBody:GetText():find("Disenchant", 1, true), "item details not loaded: no section")
      assert.matches("Market value", w.detailBody:GetText(), 1, true)
    end)

    it("scans only the disenchant materials, without counting as a full scan", function()
      local env, w, ns = setup()
      env.listings[16204] = { { unitPrice = 150, quantity = 20, numOwnerItems = 20 },
        { unitPrice = 200, quantity = 50 }, { unitPrice = 210, quantity = 30 } }
      env.listings[16203] = { { unitPrice = 1000, quantity = 5 } }
      env.openAuctionHouse()
      w:select("prices")
      w.materialsButton:Click()
      assert.is_false(w.materialsButton:IsEnabled(), "one materials scan at a time")
      assert.matches("Scanning materials: 0 of 24.", w.scanStatus:GetText(), 1, true)
      local bar = w.scanLoading.barFrame
      assert.is_true(bar:IsShown())
      assert.same({ 0, 24 }, { bar:GetMinMaxValues() })
      assert.equal(0, bar:GetValue())
      assert.equal(bar, w.scanStatus.points.LEFT.rel, "the status line moves right of the bar")
      env.runTimers()
      assert.equal("Materials: 2 updated, 22 not listed by others.", w.scanStatus:GetText())
      assert.is_false(bar:IsShown())
      assert.equal(w.materialsButton, w.scanStatus.points.LEFT.rel)
      assert.is_true(w.materialsButton:IsEnabled())
      assert.equal(24, #env.searches)
      assert.equal(200, (ns.prices:marketValue("/1/Horde", "i:16204", env.now)), "your own listings don't count")
      assert.equal(1000, (ns.prices:marketValue("/1/Horde", "i:16203", env.now)))
      assert.is_nil(ns.prices:lastScan("/1/Horde"), "not a full scan")
      assert.equal("Illusion Dust", rowText(w, 2)[1])
    end)

    it("won't start a materials scan beside a full scan (#114)", function()
      local env, w = setup()
      env.replicateSilent = true
      env.openAuctionHouse()
      w:select("prices")
      w:startScan()
      w:scanMaterials()
      assert.is_nil(w.materialScan)
      assert.equal(0, #env.searches)
      assert.equal("A full scan is running. Scan materials when it is done.", w.scanStatus:GetText())
    end)

    it("reads another addon's full scan, then waits 15 minutes from it (#114)", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      env.hooksecurefunc = function(t, name, fn)
        local orig = t[name]
        t[name] = function(...) orig(...) fn(...) end
      end
      ns.auctionAPI:hookReplicate()
      ns.prices:recordScan("/1/Horde", env.now - 3600, { { item = "i:1", name = "Thing", count = 1, buyout = 1 } })
      env.auctions = { { name = "Linen Cloth", count = 20, buyout = 4000, itemID = 2589 } }
      env.openAuctionHouse()
      env.C_AuctionHouse.ReplicateItems() -- another addon, before our auto scan
      local calls = env.replicateCalls
      assert.equal("Scanned 1 h ago. Another addon ran a full scan just now. Next scan in 15 min.",
        w.scanStateText:GetText())
      env.runTimers(5)
      assert.equal(calls, env.replicateCalls, "we didn't ask as well")
      assert.equal(200, (ns.prices:marketValue("/1/Horde", "i:2589", env.now)))
      assert.equal("Scanned just now. Next scan in 15 min.", w.scanStateText:GetText())
      env.runTimers(15 * 60)
      assert.equal(calls + 1, env.replicateCalls, "ours, once the 15 minutes are up")
    end)

    it("doesn't ask again after a reload while our own unanswered request holds the 15 minutes (#274)", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      -- Saved before the /reload: asked 194 s ago, the answer lost; the last answer hours old.
      ns.auctionAPI:useStore({ askedAt = env.now - 194, askedBy = "us", answeredAt = env.now - 4 * 3600 })
      ns.prices:recordScan("/1/Horde", env.now - 4 * 3600, { { item = "i:1", name = "Thing", count = 1, buyout = 1 } })
      env.openAuctionHouse()
      env.runTimers(5)
      assert.equal(0, env.replicateCalls)
      assert.equal("Scanned 4 h ago. Last request (3 min ago) got no answer. Next scan in 12 min.",
        w.scanStateText:GetText())
      env.runTimers(15 * 60 - 194 - 5 - 1)
      assert.equal(0, env.replicateCalls, "not before the 15 minutes are up")
      env.runTimers(2)
      assert.equal(1, env.replicateCalls)
    end)

    it("doesn't ask again on reopening after the auction house closed mid-scan (#274)", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      ns.auctionAPI:useStore({ askedAt = env.now - 3600, askedBy = "us", answeredAt = env.now - 3600 })
      ns.prices:recordScan("/1/Horde", env.now - 3600, { { item = "i:1", name = "Thing", count = 1, buyout = 1 } })
      env.replicateSilent = true
      env.openAuctionHouse()
      env.runTimers(2)
      assert.equal(1, env.replicateCalls)
      env.CloseAuctionHouse()
      env.runTimers(20)
      env.openAuctionHouse()
      env.runTimers(5)
      assert.equal(1, env.replicateCalls, "the first request spent the 15 minutes")
      assert.matches("got no answer. Next scan in 15 min.", w.scanStateText:GetText(), 1, true)
    end)

    it("doesn't ask while another addon's unanswered request holds the 15 minutes (#114)", function()
      local env, w, ns = setup()
      ns.autoScan = nil
      ns.auctionAPI:useStore({ askedAt = env.now - 60, askedBy = "other" })
      ns.prices:recordScan("/1/Horde", env.now - 3600, { { item = "i:1", name = "Thing", count = 1, buyout = 1 } })
      env.openAuctionHouse()
      env.runTimers(5)
      assert.equal(0, env.replicateCalls, "a reload or a new visit doesn't skip the wait")
      assert.equal("Scanned 1 h ago. Another addon ran a full scan 1 min ago. Next scan in 14 min.",
        w.scanStateText:GetText())
      env.runTimers(14 * 60)
      assert.equal(1, env.replicateCalls)
    end)


    it("takes a material the auction house answers as an item, and retries one with no answer", function()
      local env, w, ns = setup()
      env.listings[16204] = { item = true, level = 5, { buyoutAmount = 200, quantity = 5 } }
      env.listings[11083] = { { unitPrice = 446, quantity = 5 } }
      env.uncached[11083] = true -- not in the item cache: loaded before its search
      env.listings[16203] = { { unitPrice = 1000, quantity = 5 } }
      env.openAuctionHouse()
      w:select("prices")
      local send = env.C_AuctionHouse.SendSearchQuery
      local dropped = false
      env.C_AuctionHouse.SendSearchQuery = function(key, ...)
        if key.itemID == 16203 and not dropped then
          dropped = true -- the first lookup gets no answer
          return
        end
        return send(key, ...)
      end
      w.materialsButton:Click()
      env.runTimers(30)
      assert.equal("Materials: 3 updated, 21 not listed by others.", w.scanStatus:GetText())
      assert.equal(200, (ns.prices:marketValue("/1/Horde", "i:16204", env.now)), "answered as an item")
      assert.equal(446, (ns.prices:marketValue("/1/Horde", "i:11083", env.now)), "searched once its data loaded")
      assert.equal(1000, (ns.prices:marketValue("/1/Horde", "i:16203", env.now)), "answered on the retry")
    end)

    it("says when the auction house closes during a materials scan", function()
      local env, w, ns = setup()
      env.listings[16204] = { { unitPrice = 200, quantity = 50 } }
      env.openAuctionHouse()
      w:select("prices")
      w:scanMaterials()
      local render, draws = w.renderMaterials, 0
      w.renderMaterials = function(...) draws = draws + 1; return render(...) end
      env.CloseAuctionHouse()
      assert.is_nil(w.materialScan, "the scan ends")
      assert.equal(1, draws, "redrawn once, not once per lookup (#436)")
      assert.matches("24 failed (the auction house closed)", w.scanStatus:GetText(), 1, true)
      assert.is_nil(ns.prices:marketValue("/1/Horde", "i:16204", env.now))
    end)

    it("asks for the auction house before scanning materials", function()
      local env, w, ns = setup()
      env.openAuctionHouse()
      w:select("prices")
      ns.postingAPI.open = false
      w:scanMaterials()
      assert.equal("Open the auction house to scan materials.", w.scanStatus:GetText())
    end)

    it("explains an item known only from imported prices", function()
      local env, w, ns = setup()
      ns.prices:importPrices("/1/Horde", env.now, { ["i:5"] = { value = 777, name = "Imported" } })
      env.openAuctionHouse()
      w:select("prices")
      w.rows[1].button:Click()
      assert.equal(table.concat({
        "Market value: 7s 77c",
        "Lowest buyout: not scanned yet",
        "",
        "Includes imported prices from today.",
        "Smoothed over 1 day of the last 14, with recent days counting most.",
        "",
        "Daily value (average of each day's scans and checks)",
        "Today: 7s 77c",
      }, "\n"), w.detailBody:GetText())
      assert.same({ "Imported", "-", "7s 77c", "-", "never" }, rowText(w, 1))
    end)

    it("scrolls through more items than fit", function()
      local env, w, ns = setup()
      local listings = {}
      for i = 1, 26 do
        listings[i] = { item = "i:" .. i, name = string.format("Item %02d", i), count = 1, buyout = i }
      end
      ns.prices:recordScan("/1/Horde", env.now, listings)
      env.openAuctionHouse()
      w:select("prices")
      w.pricesPanel.scripts.OnMouseWheel(w.pricesPanel, -1)
      assert.equal("Item 04", rowText(w, 1)[1])
      for _ = 1, 10 do w.pricesPanel.scripts.OnMouseWheel(w.pricesPanel, -1) end
      assert.equal("Item 07", rowText(w, 1)[1], "stops at the last full page")
      assert.equal("Item 26", rowText(w, 20)[1])
      local bar = w.rows.scrollBar
      assert.is_true(bar:IsShown())
      assert.same({ 1, 20 / 26 }, { bar:GetScrollPercentage(), bar:GetVisibleExtentPercentage() },
        "the wheel moves the scroll bar too")
      bar:drag(0.5)
      assert.equal("Item 04", rowText(w, 1)[1], "dragging halfway shows the middle page")
      assert.equal(0.5, bar:GetScrollPercentage(), "the thumb stays where it was dragged")
      w.pricesPanel.scripts.OnMouseWheel(w.pricesPanel, 1)
      assert.equal("Item 01", rowText(w, 1)[1])
      assert.equal(0, bar:GetScrollPercentage())
      bar:drag(0.95)
      assert.equal("Item 07", rowText(w, 1)[1], "near the bottom rounds to the last page")
      bar:wheel(1)
      assert.equal("Item 04", rowText(w, 1)[1], "a wheel notch over the bar moves 3 rows, as over the list")
    end)
  end)

  describe("Alts and inventory", function()
    local function altRow(w, r)
      local out = {}
      for c, cell in ipairs(w.altsRows[r]) do out[c] = cell:GetText() end
      return out
    end

    it("says nothing is recorded before any character has been read", function()
      local env, w = setup()
      env.openAuctionHouse()
      w:select("alts")
      assert.is_true(w.altsPanel:IsShown())
      assert.is_false(w.pricesPanel:IsShown())
      assert.is_false(w.placeholder:IsShown())
      assert.equal("Nothing recorded yet. Your bags are read as you play, your bank when you open it.",
        w.altsStatus:GetText())
      assert.equal("", w.detailBody:GetText())
    end)

    it("lists every item with its total and how many characters have it", function()
      local env, w, ns = setup()
      ns.characters:setCharacter("Thrall-6841", { name = "Thrall" })
      ns.characters:setCharacter("Jaina-6946", { name = "Jaina" })
      ns.characters:setPlace("Thrall-6841", "bags", { { item = "i:2589", count = 25, name = "Linen Cloth" },
        { item = "i:2592", count = 3, name = "Wool Cloth" } }, 1)
      ns.characters:setPlace("Thrall-6841", "bank", { { item = "i:2589", count = 40 } }, 1)
      ns.characters:setPlace("Jaina-6946", "auctions", { { item = "i:2589", count = 10 } }, 1)
      env.openAuctionHouse()
      w:select("alts")
      assert.equal("2 items across 2 characters. Bank not read yet for Jaina: open it once to include it.",
        w.altsStatus:GetText())
      assert.same({ "Linen Cloth", "75", "2" }, altRow(w, 1))
      assert.is_false(w.altsRows.scrollBar:IsShown(), "no scroll bar when everything fits")
      assert.same({ "Wool Cloth", "3", "1" }, altRow(w, 2))
      assert.is_false(w.altsRows[3].button:IsShown())
      assert.equal("Select an item to see which characters have it, and where.", w.detailBody:GetText())

      w.altsRows[1].button:Click()
      assert.is_true(w.altsRows[1].button.selectedTexture:IsShown())
      assert.equal("Linen Cloth", w.detailTitle:GetText())
      assert.equal("Total: 75\n\nJaina: 10 on the auction house\nThrall: 65 (25 in bags, 40 in the bank)",
        w.detailBody:GetText())
    end)

    it("scrolls through more items than fit", function()
      local env, w, ns = setup()
      local items = {}
      for i = 1, 26 do items[i] = { item = "i:" .. i, count = i, name = string.format("Item %02d", i) } end
      ns.characters:setPlace("Me-1", "bags", items, 1)
      env.openAuctionHouse()
      w:select("alts")
      for _ = 1, 10 do w.altsPanel.scripts.OnMouseWheel(w.altsPanel, -1) end
      assert.equal("Item 07", altRow(w, 1)[1], "stops at the last full page")
      assert.is_true(w.altsRows.scrollBar:IsShown())
      assert.equal(1, w.altsRows.scrollBar:GetScrollPercentage())
      w.altsRows.scrollBar:drag(0)
      assert.equal("Item 01", altRow(w, 1)[1], "dragging the bar to the top")
      assert.equal("26 items across 1 character. Bank not read yet for Me-1: open it once to include it.",
        w.altsStatus:GetText())
      ns.characters:setPlace("Me-1", "bank", {}, 2)
      w:renderAlts()
      assert.equal("26 items across 1 character.", w.altsStatus:GetText())
    end)

    it("updates while open when the bags change", function()
      local env, w = setup({ tracker = true })
      env.containers = { [0] = { { itemID = 2589, count = 5, name = "Linen Cloth" } } }
      env.openAuctionHouse()
      w:select("alts")
      env.fire("BAG_UPDATE_DELAYED")
      assert.same({ "Linen Cloth", "5", "1" }, altRow(w, 1))
    end)
  end)

  describe("Disenchant", function()
    -- Christian's prices from his spreadsheet: Soul Dust, Greater Astral Essence, Large Glimmering Shard.
    local function deSetup()
      local env, w, ns = setup()
      ns.prices:importPrices("/1/Horde", env.now, { ["i:11083"] = { value = 446 }, ["i:11082"] = { value = 1568 },
        ["i:11084"] = { value = 3978 } })
      env.openAuctionHouse()
      w:select("disenchant")
      return env, w, ns
    end

    it("shows each target's real profit on Results (#258)", function()
      local env, w, ns = deSetup()
      local armor = { name = "Armor", min = 26, max = 30, profit = "2s", worth = 4000 }
      ns.snipeProfit:bought(5001, nil, 3000, env.now - 100, armor)
      ns.snipeProfit:bought(5002, nil, 2000, env.now - 50, armor)
      ns.snipeProfit:disenchanted(5001, nil, "A", env.now - 90, { [11083] = 4 })
      ns.ledger:sale({ t = env.now - 10, name = "Soul Dust", n = 2, money = 1900, cut = 100 })
      local v = w.disenchantView
      v.tabButtons.results:Click()
      assert.is_true(v.resultsPanel:IsShown())
      assert.is_false(v.targetsPanel:IsShown())
      local rows = v.results.rows
      local function cells(r)
        local out = {}
        for c = 1, 8 do out[c] = rows[r][c]:GetText() end
        return out
      end
      -- Soul Dust held: 2 at 446c market value, 423c after the cut (rounded down, #468).
      assert.same({ "Armor 26-30", "2", "50s 0c", "19s 0c", "8s 46c", "0", "1", "-22s 54c" }, cells(1))
      assert.same("Total", cells(2)[1])
      assert.equal("1 disenchant recorded. Last 1 min ago.", v.results.status:GetText())
      assert.is_false(v.results.detail:IsShown())
      rows[1].button:Click()
      assert.is_true(v.results.detail:IsShown())
      assert.equal("Armor 26-30", w.detailTitle:GetText())
      assert.equal("2 greens, 25s 0c each", v.results.facts[1]:GetText())
      assert.equal("1, worth about 40s 0c", v.results.facts[3]:GetText())
      local mat = {}
      for c = 1, 6 do mat[c] = v.results.matRows[1][c]:GetText() end
      assert.same({ "Soul Dust", "4", "2", "0", "2", "19s 0c" }, mat, "no bags seen yet: nothing counts as used")
      rows[2].button:Click()
      assert.equal("All greens", w.detailTitle:GetText())
      rows[2].button:Click()
      assert.is_false(v.results.detail:IsShown(), "clicking the picked row again lets it go")
      rows[1].button:Click()
      v.results:setPeriod("today")
      assert.is_false(v.results.detail:IsShown(), "a new period drops the pick")
      assert.equal("Armor 26-30", rows[1][1]:GetText(), "bought today, so still shown")
      v.tabButtons.targets:Click()
      assert.is_false(v.results.detail:IsShown(), "the detail goes with the tab")
    end)

    it("counts mats the characters no longer own as Used on Results (#338)", function()
      local env, w, ns = deSetup()
      local armor = { name = "Armor", min = 26, max = 30, profit = "2s", worth = 4000 }
      ns.snipeProfit:bought(5001, nil, 3000, env.now - 100, armor)
      ns.snipeProfit:disenchanted(5001, nil, "A", env.now - 90, { [11083] = 4 })
      ns.characters:setCharacter("Thrall-6841", { name = "Thrall" })
      ns.characters:setPlace("Thrall-6841", "bags", { { item = "i:11083", count = 1 } }, env.now)
      local v = w.disenchantView
      v.tabButtons.results:Click()
      local row = {}
      for c = 1, 8 do row[c] = v.results.rows[1][c]:GetText() end
      -- 3 Soul Dust used and 1 held, each 423c after the cut.
      assert.same({ "Armor 26-30", "1", "30s 0c", "0", "4s 23c", "12s 69c", "0", "-13s 8c" }, row)
      v.results.rows[1].button:Click()
      local mat = {}
      for c = 1, 6 do mat[c] = v.results.matRows[1][c]:GetText() end
      assert.same({ "Soul Dust", "4", "0", "3", "1", "0" }, mat)
      assert.equal("Held mats: 4s 23c at market value. Used mats: 12s 69c at market value.",
        v.results.held:GetText())
    end)

    it("redraws Results when the bags change, so new mats show as held (#338)", function()
      local env, w, ns = setup({ tracker = true })
      ns.prices:importPrices("/1/Horde", env.now, { ["i:11083"] = { value = 446 } })
      env.openAuctionHouse()
      w:select("disenchant")
      local v = w.disenchantView
      v.tabButtons.results:Click()
      env.containers = { [0] = { { itemID = 2589, count = 5, name = "Linen Cloth" } } }
      env.fire("BAG_UPDATE_DELAYED")
      ns.snipeProfit:disenchanted(5001, nil, "A", env.now, { [11083] = 2 })
      v.results:render()
      assert.equal("8s 46c", v.results.rows[1][6]:GetText(), "the loot isn't in the bags yet")
      env.containers[0][2] = { itemID = 11083, count = 2, name = "Soul Dust" }
      env.fire("BAG_UPDATE_DELAYED")
      assert.same({ "8s 46c", "0" }, { v.results.rows[1][5]:GetText(), v.results.rows[1][6]:GetText() },
        "held, not used, once the dust is in the bags")
    end)

    it("redraws Results when a disenchant is recorded", function()
      local env, w, ns = setup({ watch = true })
      env.openAuctionHouse()
      w:select("disenchant")
      local v = w.disenchantView
      v.tabButtons.results:Click()
      assert.is_false(v.results.rows[1].button:IsShown())
      ns.snipeProfit:disenchanted(5001, nil, "A", env.now, { [11083] = 2 })
      ns.disenchantWatch.onChange()
      assert.equal("Not sniped", v.results.rows[1][1]:GetText())
    end)

    it("shows vendor flips under the targets on Results, in the one Total (#516)", function()
      local env, w, ns = deSetup()
      local armor = { name = "Armor", min = 26, max = 30, profit = "2s", worth = 4000 }
      ns.snipeProfit:bought(5001, nil, 3000, env.now - 100, armor)
      ns.snipeProfit:disenchanted(5001, nil, "A", env.now - 90, { [11083] = 4 })
      ns.ledger:sale({ t = env.now - 10, name = "Soul Dust", n = 4, money = 1900, cut = 100 })
      helper.load("BetterAH/Core/VendorFlip.lua", ns)
      ns.vendorFlip = ns.VendorFlip.new({}, {})
      -- Belt: 2 bought for 1g, 1 sold to a merchant for 65s, 1 held. Robe: bought, not sold yet.
      ns.ledger:buy({ t = env.now - 80, name = "Belt", item = 7001, n = 2, c = 10000, src = "Vendor flip" })
      ns.vendorFlip:bought(7001, 2, 10000)
      ns.ledger:sale({ t = env.now - 20, name = "Belt", item = 7001, n = 1, money = 6500, src = "Vendor flip" })
      ns.vendorFlip:sold(7001, 1, 6500)
      ns.ledger:buy({ t = env.now - 70, name = "Robe", item = 7002, n = 1, c = 4000, src = "Vendor flip" })
      ns.vendorFlip:bought(7002, 1, 4000)
      local v = w.disenchantView
      v.tabButtons.results:Click()
      local rows = v.results.rows
      local function cells(r)
        local out = {}
        for c = 1, 8 do out[c] = rows[r][c]:GetText() end
        return out
      end
      assert.equal("Armor 26-30", cells(1)[1])
      assert.same({ "VENDOR FLIPS", "Bought", "Spent", "Sold", "Held", "", "", "Earned" }, cells(2))
      assert.same({ "Belt", "2", "1g 0s", "65s 0c", "50s 0c", "", "", "+15s 0c" }, cells(3))
      assert.same({ "Robe", "1", "40s 0c", "0", "40s 0c", "", "", "held" }, cells(4))
      -- Greens: 30s spent, 19s sales = -11s. Flips: +15s. Total -11s + 15s = +4s.
      assert.same({ "Total", "1", "1g 70s", "84s 0c", "90s 0c", "0", "0", "+4s 0c" }, cells(5))
      rows[2].button:Click()
      assert.is_nil(v.results.selected, "the heading can't be picked")
      rows[3].button:Click()
      assert.equal("Belt", w.detailTitle:GetText())
      assert.is_false(v.results.detail:IsShown(), "no mats table for a flip")
      assert.matches("Sold: 1 for 65s 0c", w.detailBody:GetText())
      rows[5].button:Click()
      assert.equal("All results", w.detailTitle:GetText())
      assert.matches("Vendor flips: 3 bought, earned %+15s 0c", w.detailBody:GetText())
    end)

    it("says so on Results when nothing was bought yet", function()
      local _, w = deSetup()
      local v = w.disenchantView
      v.tabButtons.results:Click()
      assert.is_true(v.results.empty:IsShown())
      assert.equal("No disenchants recorded yet.", v.results.status:GetText())
      assert.is_false(v.results.rows[1].button:IsShown())
    end)

    local function typeIn(box, text)
      box:SetFocus()
      box:SetText(text)
      box.scripts.OnEnterPressed(box)
    end

    local function target(w, r)
      local out = {}
      for c = 1, #w.disenchantView.targetRows[r] do out[c] = w.disenchantView.targetRows[r][c]:GetText() or "" end
      return out
    end

    it("lists every green band, armor and weapons, as a potential target with its worth (#386)", function()
      local env, w, ns = deSetup()
      local v = w.disenchantView
      assert.is_true(w.disenchantPanel:IsShown())
      assert.is_false(w.placeholder:IsShown())
      assert.is_false(w.pricesPanel:IsShown())
      assert.equal(22, #ns.disenchant.targets, "a row for each of 11 bands and both classes")
      assert.same({ "", "Armor, ilvl 5-15", "-", "-", "-", "10%", "-", "|cff9d9d9dOff|r" }, target(w, 1))
      assert.same({ "", "Armor, ilvl 26-30", "14s 20c", "12s 78c", "-", "1s 42c", "-", "|cff9d9d9dOff|r" },
        target(w, 7), "unticked targets are not checked")
      assert.equal("Weapons, ilvl 26-30", target(w, 8)[2])
      assert.matches("^%d+s %d+c %*$", target(w, 8)[3], "weapons miss Greater Magic Essence: marked as too low")
      assert.is_false(v.targetRows[7].check:GetChecked(), "nothing is sniped until ticked")
      assert.same({ 0.62, 0.62, 0.62 }, v.targetRows[7][2].textColor, "unticked names are grey")
      assert.equal("22 rows, 0 ticked", v.targetsCount:GetText())
      assert.equal("Prices from ruleset 1, Horde.", v.status:GetText())
      assert.equal(18, #v.targetRows, "rows that fit under the filters and over Start sniping")
      assert.is_true(v.targetRows.scrollBar:IsShown())
      ns.prices:recordScan("/1/Horde", env.now, { { item = "i:10940", name = "Strange Dust", count = 5, buyout = 500 },
        { item = "i:10939", name = "Greater Magic Essence", count = 5, buyout = 5000 },
        { item = "i:10998", name = "Lesser Astral Essence", count = 5, buyout = 2000 },
        { item = "i:10978", name = "Small Glimmering Shard", count = 5, buyout = 2500 } }, true)
      v:render()
      local tip = { lines = {} }
      function tip:SetOwner() self.lines = {} end
      function tip:SetText(text) self.lines[#self.lines + 1] = text end
      function tip:AddLine(text) self.lines[#self.lines + 1] = text end
      function tip.Show() end
      function tip.Hide() end
      env.GameTooltip = tip
      v.targetRows[5].button.scripts.OnEnter(v.targetRows[5].button)
      assert.equal("Armor, ilvl 21-25", tip.lines[1])
      assert.equal("Material prices: today", tip.lines[#tip.lines - 2], "how old the oldest material price is")
      v.targetRows[9].button.scripts.OnEnter(v.targetRows[9].button)
      assert.equal("* A material has no price yet, so worth is too low.", tip.lines[#tip.lines - 2])
    end)

    it("ticks a band to snipe it, and keeps its settings when unticked (#386)", function()
      local _, w, ns = deSetup()
      local v = w.disenchantView
      v.targetRows[7].check:Click()
      assert.is_true(ns.disenchant.targets[7].enabled, "ticked: sniped")
      assert.same({ 1, 1, 1 }, v.targetRows[7][2].textColor)
      assert.equal("Not sniping. Ticked: 1 target.", w.snipeEngine.status:GetText())
      v.targetRows[7].button:Click()
      typeIn(v.profitInput, "30")
      v.targetRows[7].check:Click()
      assert.is_false(ns.disenchant.targets[7].enabled, "kept but not sniped")
      assert.same({ kind = "percent", amount = 30 }, ns.disenchant.targets[7].profit)
      assert.equal(22, #ns.disenchant.targets, "never a second target for a band")
    end)

    it("moves saved targets onto their rows, one per band and class (#386)", function()
      local env, w = setup()
      local both = { types = { cloth = true, onehand = true }, band = 26, profit = { kind = "gold", amount = 300 },
        enabled = true }
      local twin = { types = { plate = true }, band = 26, profit = { kind = "percent", amount = 5 }, enabled = false }
      w.addon.disenchant = { targets = { twin, both } }
      env.openAuctionHouse()
      w:select("disenchant")
      local saved = w.addon.disenchant.targets
      assert.equal(22, #saved)
      assert.equal(both, saved[7], "the ticked one wins its row")
      assert.same({ cloth = true }, both.types)
      assert.same({ onehand = true }, saved[8].types, "its weapon half gets the weapons row")
      assert.is_true(saved[8].enabled)
    end)

    it("filters by armor or weapons and by ticked, and remembers the filters (#386)", function()
      local _, w, ns = deSetup()
      local v = w.disenchantView
      v.targetRows[7].check:Click()
      v.classDrop:Click()
      fake.pick(v.classDrop, "Weapons")
      assert.equal("weapon", ns.disenchant.filter.class)
      assert.equal("Weapons, ilvl 5-15", target(w, 1)[2])
      assert.equal("11 of 22 rows", v.targetsCount:GetText())
      v.tickDrop:Click()
      fake.pick(v.tickDrop, "Ticked")
      assert.is_true(v.targetsEmpty:IsShown(), "no ticked weapons")
      assert.is_false(v.targetRows[1].button:IsShown())
      v.classDrop:Click()
      fake.pick(v.classDrop, "Armor and weapons")
      assert.is_nil(ns.disenchant.filter.class)
      assert.equal("Armor, ilvl 26-30", target(w, 1)[2])
      assert.is_false(v.targetRows[2].button:IsShown())
      v.targetRows[1].button:Click()
      assert.equal(7, v.target, "the row on screen picks its saved target")
      v.targetRows[1].check:Click()
      assert.is_false(ns.disenchant.targets[7].enabled)
      assert.is_true(v.targetsEmpty:IsShown(), "unticked, it leaves the Ticked filter")
    end)

    it("counts the Arcane Salvager unless it is turned off, and remembers the choice", function()
      local _, w, ns = deSetup()
      local box = w.disenchantView.salvagerButton
      assert.is_true(box:GetChecked(), "on by default")
      box:Click()
      assert.is_false(box:GetChecked())
      assert.is_false(ns.disenchant.salvager, "saved")
      assert.equal("11s 12c", target(w, 7)[3])
      box:Click()
      assert.is_true(ns.disenchant.salvager)
      assert.equal("14s 20c", target(w, 7)[3])
    end)

    it("explains a band's materials on the Materials page (#52, #386)", function()
      local _, w, ns = deSetup()
      local v = w.disenchantView
      assert.equal("Select a target to change it or see its materials.", w.detailBody:GetText())
      assert.is_false(v.paneButtons.target:IsShown())
      v.targetRows[7].button:Click()
      assert.is_true(v.targetRows[7].button.selectedTexture:IsShown())
      assert.equal("Armor, ilvl 26-30", w.detailTitle:GetText())
      assert.is_true(v.editor:IsShown(), "the Target page first")
      assert.is_false(v.bandDetail:IsShown())
      v.paneButtons.materials:Click()
      assert.equal("materials", ns.disenchant.pane, "remembered")
      assert.is_false(v.editor:IsShown())
      assert.is_true(v.bandDetail:IsShown())
      assert.equal("Usually required level 21-25", v.bandRequired:GetText())
      local armor, weapon = v.classBoxes.armor, v.classBoxes.weapon
      assert.equal("14s 20c", armor.value:GetText(), "after the cut, big")
      assert.equal("14s 95c\nbefore the cut", armor.before:GetText())
      assert.matches("^%d+s %d+c%*$", weapon.value:GetText(), "a material without a price")
      assert.is_true(armor.selected)
      assert.equal("What armor gives", v.materialsTitle:GetText())
      local line = v.materialLines[1]
      assert.equal("Lg. Glimmering Shard", v.materialLines[3].material:GetText(), "shortened to fit")
      assert.equal("Large Glimmering Shard", v.materialLines[3].name)
      assert.same({ "Soul Dust", "6s 69c", "75% chance of 1-2" },
        { line.material:GetText(), line.adds:GetText(), line.detail:GetText() })
      assert.is_true(line.share > 0.4 and line.share < 0.5, "Soul Dust is under half of 14s 95c")
      assert.is_true(v.materialLines[3].track:IsShown())
      assert.equal(3, #v.materialLines, "a green gives at most three materials")
      assert.equal(math.floor(276 * line.share + 0.5), line.fill:GetWidth(), "the bar shows the share")
      assert.equal("", v.materialsNote:GetText())
      assert.equal("Counts the Arcane Salvager's 50% chance of one extra dust or essence.", v.salvagerNote:GetText())
      assert.equal("", w.detailBody:GetText())
      weapon:Click()
      assert.is_true(weapon.selected)
      assert.equal("What weapons give", v.materialsTitle:GetText())
      assert.equal("none", v.materialLines[2].adds:GetText(), "Greater Magic Essence has no price")
      assert.matches("has no price yet", v.materialsNote:GetText(), 1, true)
      assert.equal("Greater Magic Ess.", v.materialLines[2].material:GetText(), "short enough for its column")
      v.tabButtons.results:Click()
      assert.is_false(v.bandDetail:IsShown())
      assert.is_false(v.salvagerNote:IsShown())
      assert.is_false(v.paneButtons.materials:IsShown())
      v.tabButtons.targets:Click()
      assert.is_true(weapon.selected, "the class stays chosen")
      w:select("prices")
      assert.is_false(v.bandDetail:IsShown())
      w:select("disenchant")
      assert.equal("Armor, ilvl 26-30", w.detailTitle:GetText(), "the selection stays")
      v.targetRows[8].button:Click()
      assert.is_true(v.bandDetail:IsShown(), "the page stays chosen")
      assert.equal("What weapons give", v.materialsTitle:GetText(), "a weapons row shows weapons")
      v.paneButtons.target:Click()
      assert.is_true(v.editor:IsShown())
      assert.is_false(v.bandDetail:IsShown())
    end)

    it("redraws when a full scan finishes, and keeps the detail panel its own", function()
      local env, w = setup()
      env.auctions = { { name = "Soul Dust", count = 10, buyout = 5000, itemID = 11083 } }
      env.openAuctionHouse()
      w:select("prices")
      w:startScan()
      w:select("disenchant")
      assert.is_false(w.disenchantView.materialsButton:IsEnabled(), "no materials scan during a full scan")
      w.disenchantView.targetRows[7].button:Click()
      env.runTimers()
      assert.is_true(w.disenchantView.materialsButton:IsEnabled())
      assert.equal("Armor, ilvl 26-30", w.detailTitle:GetText())
      assert.matches("^%d+s %d+c %*$", target(w, 7)[3], "the scanned Soul Dust counts")
    end)

    it("drops the materials scan message once a full scan starts", function()
      local env, w = deSetup()
      w.disenchantView.materialsButton:Click()
      env.runTimers()
      assert.matches("Materials: ", w.disenchantView.status:GetText(), 1, true)
      env.auctions = { { name = "Linen Cloth", count = 20, buyout = 4000, itemID = 2589 } }
      w:startScan()
      env.runTimers()
      assert.equal("Full scan just now.", w.disenchantView.status:GetText())
    end)

    it("opens on Targets, with Results beside it", function()
      local _, w = deSetup()
      local v = w.disenchantView
      assert.is_true(v.targetsPanel:IsShown())
      assert.is_true(v.tabButtons.targets.selectedTexture:IsShown())
      assert.is_nil(v.tabButtons.values, "Values is part of Targets (#386)")
      assert.is_true(v.tabButtons.results:IsEnabled())
      assert.is_nil(v.tabButtons.snipe, "sniping runs from the tab row's Start (#462)")
      assert.is_false(v.targetsEmpty:IsShown())
      assert.is_true(v.targetRows[1].button:IsShown())
      assert.is_true(v.salvagerButton:IsVisible())
      assert.equal(v.targetsPanel, v.salvagerButton:GetParent(),
        "on the Scan materials row, clear of Start and the session status on the tab row (#483)")
      assert.equal(v.salvagerButton, v.status.points.RIGHT.rel, "the scan status stops before it")
      v.tabButtons.results:Click()
      assert.is_false(v.salvagerButton:IsVisible(), "Results shows real sales, which the Salvager doesn't change")
    end)

    it("shows a target's max price from the band's worth", function()
      local _, w = deSetup()
      local v = w.disenchantView
      v.targetRows[7].button:Click()
      assert.is_true(v.editor:IsShown())
      assert.equal("Armor, ilvl 26-30", w.detailTitle:GetText())
      assert.equal("12s 78c", v.maxText:GetText())
      assert.equal("Worth 14s 20c after the cut", v.worthText:GetText())
      assert.equal("Item level 26-30, usually required level 21-25", v.bandText:GetText())
      assert.is_true(v.typeBoxes.jewelry:IsShown())
      assert.is_false(v.typeBoxes.onehand:IsShown(), "only the row's class's types")
    end)

    it("prices a target's materials at the latest scan's cheapest when it is under market value (#250)", function()
      local env, w, ns = deSetup()
      local v = w.disenchantView
      assert.equal("14s 20c", target(w, 7)[3], "market value alone before a scan lists the dust cheaper")
      -- One Soul Dust listed at 1s: under its market value, which the rest of the listings keep near 4s 46c.
      local listings = { { item = "i:11083", name = "Soul Dust", count = 1, buyout = 100 } }
      for _ = 1, 9 do listings[#listings + 1] = { item = "i:11083", name = "Soul Dust", count = 1, buyout = 446 } end
      ns.prices:recordScan("/1/Horde", env.now, listings, true)
      v:render()
      assert.same({ "Armor, ilvl 26-30", "9s 27c", "8s 34c", "93c" },
        { target(w, 7)[2], target(w, 7)[3], target(w, 7)[4], target(w, 7)[6] })
      v.targetRows[7].button:Click()
      assert.equal("Worth 9s 27c after the cut", v.worthText:GetText())
      v.paneButtons.materials:Click()
      assert.equal("9s 27c", v.classBoxes.armor.value:GetText(), "and so does the band's detail")
    end)

    it("saves snapshots at the price Targets pays, and doesn't compare with an older kind (#368)", function()
      local env, w, ns = deSetup()
      local v = w.disenchantView
      -- A snapshot from before #368, at market value only: no buy mark.
      w.addon.disenchant = w.addon.disenchant or {}
      w.addon.disenchant.snapshots = { ["/1/Horde"] = { { time = env.now - 3600, prices = { [11083] = 9000 },
        kind = "materials" } } }
      local listings = { { item = "i:11083", name = "Soul Dust", count = 1, buyout = 100 } }
      for _ = 1, 9 do listings[#listings + 1] = { item = "i:11083", name = "Soul Dust", count = 1, buyout = 446 } end
      ns.prices:recordScan("/1/Horde", env.now, listings, true)
      ns.DisenchantView.snapshot(w.addon, "/1/Horde", env.now, "full")
      local saved = w.addon.disenchant.snapshots["/1/Horde"]
      assert.equal(2, #saved)
      assert.equal(100, saved[2].prices[11083], "the scan's cheapest, under market value")
      assert.is_true(saved[2].buy)
      v:render()
      assert.equal("9s 27c", target(w, 7)[3])
      assert.same({ 1, 1, 1 }, v.targetRows[7][3].textColor, "no change against a market-value snapshot")
      assert.is_nil(v.status:GetText():find("Changes since", 1, true))
    end)

    it("edits a target's types and profit", function()
      local _, w, ns = deSetup()
      local v = w.disenchantView
      v.targetRows[7].check:Click()
      v.targetRows[7].button:Click()
      v.typeBoxes.plate:Click()
      v.typeBoxes.mail:Click()
      assert.same({ cloth = true, leather = true }, ns.disenchant.targets[7].types)
      assert.equal("Armor, ilvl 26-30", target(w, 7)[2], "the row keeps its name")
      v:setType("onehand", true)
      assert.is_nil(ns.disenchant.targets[7].types.onehand, "no weapon types on an armor row")
      v.goldButton:Click()
      assert.same({ kind = "gold", amount = 142 }, ns.disenchant.targets[7].profit, "the max price stays put")
      typeIn(v.profitInput, "3s")
      assert.equal("11s 20c", v.maxText:GetText())
      assert.equal("3s 0c", target(w, 7)[6], "Target profit, beside Profit now (#283)")
      typeIn(v.profitInput, "lots")
      assert.equal("Type an amount like 3s or 1g 5s.", v.editorStatus:GetText())
      v.percentButton:Click()
      assert.same({ kind = "percent", amount = 21 }, ns.disenchant.targets[7].profit)
      typeIn(v.profitInput, "150")
      assert.equal("Type a percent from 0 to 99, like 20.", v.editorStatus:GetText())
      v.targetRows[9].button:Click()
      assert.equal("Armor, ilvl 31-35", w.detailTitle:GetText())
      assert.matches("%*$", target(w, 9)[3], "only Soul Dust is priced for that band")
      assert.equal("A material has no price yet, so this is too low. Press Scan materials.",
        v.editorStatus:GetText())
      v.typeBoxes.cloth:Click()
      v.typeBoxes.leather:Click()
      v.typeBoxes.mail:Click()
      v.typeBoxes.plate:Click()
      assert.equal("Pick at least one item type to snipe.", v.editorStatus:GetText())
      assert.equal("Armor, ilvl 31-35", target(w, 9)[2], "a row without types keeps its place")
    end)

    it("saves what was typed to the target it was typed for, and drops it on Escape", function()
      local _, w, ns = deSetup()
      local v = w.disenchantView
      v.selectTarget(v, 1)
      v.profitInput:SetFocus()
      v.profitInput:SetText("30")
      v.render(v) -- a materials scan step while typing
      assert.equal("30", v.profitInput:GetText(), "the box keeps what is being typed")
      v.targetRows[2].button:Click()
      v.profitInput:ClearFocus() -- the click takes the focus
      assert.same({ kind = "percent", amount = 30 }, ns.disenchant.targets[1].profit)
      assert.same({ kind = "percent", amount = 10 }, ns.disenchant.targets[2].profit)
      v.profitInput:SetFocus()
      v.profitInput:SetText("50")
      v.profitInput.scripts.OnEscapePressed(v.profitInput)
      assert.same({ kind = "percent", amount = 10 }, ns.disenchant.targets[2].profit, "Escape drops it")
      assert.equal("10", v.profitInput:GetText())
    end)

    it("scrolls through the rows that don't fit", function()
      local _, w, ns = deSetup()
      local v = w.disenchantView
      v.targetRows.scrollBar:drag(1)
      assert.equal(4, v.targetOffset)
      v.targetRows[18].button:Click()
      assert.equal(22, v.target)
      v.targetRows[18].check:Click()
      assert.is_true(ns.disenchant.targets[22].enabled)
      assert.equal("Weapons, ilvl 61+", w.detailTitle:GetText())
    end)

    it("scans materials from the view and shows the new values", function()
      local env, w = deSetup()
      env.listings[11083] = { { unitPrice = 500, quantity = 50 } }
      w.disenchantView.materialsButton:Click()
      assert.is_false(w.disenchantView.materialsButton:IsEnabled())
      assert.equal("Scanning materials: 0 of 24.", w.disenchantView.status:GetText())
      assert.is_true(w.disenchantView.loading.barFrame:IsShown())
      env.runTimers()
      assert.is_false(w.disenchantView.loading.barFrame:IsShown())
      assert.equal("Materials scan just now.", w.disenchantView.status:GetText(), "a clean result is one short line")
      assert.is_true(w.disenchantView.materialsButton:IsEnabled())
      assert.are_not.equal("14s 20c", target(w, 7)[3], "the new Soul Dust price counts")
    end)

    it("a full scan updates the values and the status line names it (#143)", function()
      local env, w, ns = deSetup()
      local v = w.disenchantView
      env.auctions = { { name = "Soul Dust", count = 50, buyout = 25000, itemID = 11083 } }
      w:startScan()
      env.runTimers()
      assert.equal(1, #ns.disenchant.snapshots["/1/Horde"])
      assert.equal("full", ns.disenchant.snapshots["/1/Horde"][1].kind)
      w:select("disenchant")
      assert.equal("Full scan just now.", v.status:GetText())
      v.materialsButton:Click()
      env.runTimers()
      assert.equal("Materials: 0 updated, 24 not listed by others. Full scan just now.",
        v.status:GetText(), "a materials scan that found nothing leaves the full scan's prices")
      env.now = env.now + 2 * 3600
      w.addon.auctionAPI.store.answeredAt = nil
      w:startScan()
      env.auctions[2] = { name = "Soul Dust", count = 10, buyout = 6000, itemID = 11083 } -- a fresh list
      env.runTimers()
      w:select("disenchant")
      assert.equal("Full scan just now. Changes since 2 h ago.", v.status:GetText())
    end)

    it("marks what the last scan changed in green or red (#106)", function()
      local env, w, ns = deSetup()
      local v = w.disenchantView
      env.listings[11083] = { { unitPrice = 500, quantity = 50 } }
      v.materialsButton:Click()
      env.runTimers()
      assert.same({ 1, 1, 1 }, v.targetRows[7][3].textColor, "nothing to compare the first scan with")
      assert.is_nil(v.status:GetText():find("Changes since", 1, true))
      env.listings[11083] = { { unitPrice = 900, quantity = 50 } }
      v.materialsButton:Click()
      env.runTimers()
      assert.equal(2, #ns.disenchant.snapshots["/1/Horde"])
      assert.same({ 0.12, 1, 0 }, v.targetRows[7][3].textColor, "worth went up: green")
      assert.equal("Materials scan just now. Changes since a moment ago.", v.status:GetText())
      w.materialStatus, w.materialQuiet = "Materials: 23 updated, 0 not listed by others, 1 failed (x).", false
      v:render()
      assert.equal("Materials: 23 updated, 0 not listed by others, 1 failed (x). Changes since a moment ago.",
        v.status:GetText(), "a failure stays, without naming the materials scan twice")
      w.materialStatus = w.MATERIALS_WAIT
      v:render()
      assert.equal(w.MATERIALS_WAIT, v.status:GetText(), "the wait message stands alone")
      w.materialStatus, w.materialQuiet = nil, true
      v.targetRows[7].button:Click()
      v.paneButtons.materials:Click()
      assert.matches("^|cff1eff00%+", v.classBoxes.armor.change:GetText())
      assert.matches("^|cff1eff00%+", v.materialLines[1].change:GetText(), "Soul Dust went up")
      assert.equal("same", v.materialLines[2].change:GetText(), "Greater Astral Essence didn't move")
      env.listings[11083] = { { unitPrice = 100, quantity = 50 } }
      v.materialsButton:Click()
      assert.equal("Scanning materials: 0 of 24.", v.status:GetText(), "a running scan stands alone")
      env.runTimers()
      assert.matches("^|cffff4a3a%-", v.materialLines[1].change:GetText(), "and down again, in red")
    end)

    it("charts the chosen class's daily value with a trend line (#106)", function()
      local env, w, ns = deSetup()
      local v = w.disenchantView
      v.targetRows[7].button:Click()
      v.paneButtons.materials:Click()
      assert.equal(1, #v.chartSeries)
      assert.equal("One day of prices so far: no trend yet.", v.trendText:GetText())
      assert.equal("Armor: daily value", v.chartTitle:GetText())
      ns.prices:importPrices("/1/Horde", env.now - 2 * 86400, { ["i:11083"] = { value = 300 },
        ["i:11082"] = { value = 1200 }, ["i:11084"] = { value = 3000 } })
      v:render()
      assert.equal(3, #v.chartSeries, "yesterday carries the day before's prices")
      assert.matches("^Trend |cff1eff00%+.* over 2 days$", v.trendText:GetText(), "the days it covers")
      local shown = 0
      for _, dot in ipairs(v.chart.pools.dot) do if dot:IsShown() then shown = shown + 1 end end
      assert.is_true(shown > 2, "drawn as dots without CreateLine")
      v.chartButtons[7]:Click()
      assert.equal(7, ns.disenchant.chartDays)
      assert.equal(3, #v.chartSeries, "all within a week")
      v.classBoxes.weapon:Click()
      assert.equal("Weapons: daily value", v.chartTitle:GetText())
    end)

    describe("Snipe", function()
      -- An Armor target for 26-30 (worth 14s 20c, 10% profit: max 12s 78c), and one cheap bracer on the
      -- auction house among results that aren't buys.
      local function snipeSetup()
        local env, w, ns = deSetup()
        local v = w.disenchantView
        v.tabButtons.targets:Click()
        v:setEnabled(7, true) -- Armor, ilvl 26-30
        env.browseResults = {
          { itemKey = { itemID = 5001, itemLevel = 28 }, minPrice = 900, totalQuantity = 2 },
          { itemKey = { itemID = 5002, itemLevel = 28 }, minPrice = 5000, totalQuantity = 1 },
          { itemKey = { itemID = 5003, itemLevel = 35 }, minPrice = 100, totalQuantity = 1 },
        }
        env.listings[5001] = { item = true, level = 28,
          { buyoutAmount = 900, auctionID = 77, itemLink = "[Ridgeback Bracers]" },
          { buyoutAmount = 1200, auctionID = 78, itemLink = "[Ridgeback Bracers]" },
          { buyoutAmount = 1300, auctionID = 79, itemLink = "[Ridgeback Bracers]" } }
        -- Item details: two leather pieces. Others aren't loaded.
        local names = { [5001] = "Ridgeback Bracers", [5002] = "Ridgeback Boots", [5003] = "Ridgeback Belt" }
        env.GetItemInfo = function(id)
          if not names[id] or env.uncached[id] then return nil end
          return names[id], "link", 2, id == 5003 and 35 or 28, 23, "Armor", "Leather", 1, "INVTYPE_WRIST", 0, 100, 4, 2
        end
        v.tabButtons.targets:Click()
        -- One session for every kind (#462): Start, the card, the log and the settings are the engine's; the
        -- finds and the saved session are the disenchant source's.
        local e = w.snipeEngine
        local s = setmetatable({ panel = e.box }, { __index = function(_, k)
          local x = e[k]
          if x ~= nil and type(x) ~= "function" then return x end
          return v.snipe[k]
        end })
        return env, w, ns, s
      end

      describe("Profit now on Targets (#246)", function()
        local function instant(env)
          env.GetItemInfoInstant = function(id)
            if id >= 5001 and id <= 5003 then return id, "Armor", "Leather", "INVTYPE_WRIST", 0, 4, 2 end
            return id, "Trade Goods", "Enchanting", "", 0, 7, 12
          end
        end
        local function fakeTip(env)
          local tip = { lines = {} }
          function tip:SetOwner() self.lines = {} end
          function tip:SetText(text) self.lines[#self.lines + 1] = text end
          function tip:AddLine(text) self.lines[#self.lines + 1] = text end
          function tip:Show() self.shown = true end
          function tip:Hide() self.shown = false end
          env.GameTooltip = tip
          return tip
        end

        it("hands the session only the best disenchant finds, but counts them all (#484)", function()
          local env, w, _, s = snipeSetup()
          instant(env)
          local l = env.listings[5001]
          for i = 1, 100 do
            l[#l + 1] = { buyoutAmount = 900, auctionID = 1000 + i, itemLink = "[Ridgeback Bracers]" }
          end
          s.startButton:Click()
          env.runTimers(3)
          local e = w.snipeEngine
          assert.equal(40, #e:finds(), "the best 40 only")
          assert.matches("101 more", s.cardLabel:GetText(), "yet the card counts every find")
          assert.equal(e:finds(), e:finds(), "built once and reused until something changes")
          e:refresh()
          assert.equal(40, #e:finds())
          -- 45 better finds at once push the card's find past the best 40: Buy still waits a moment (#267).
          local entry, before = s:runnable()[1], e:finds()[1].id
          e.swappedAt = nil
          for i = 1, 45 do
            s.session:add({ auctionID = 5000 + i, itemID = 5001, name = "[Better]", price = 100, worth = 1420,
              max = 1278, target = "Armor", source = entry.target, band = entry.row.band.min })
          end
          e:refresh()
          assert.are_not.equal(before, e:finds()[1].id)
          assert.is_not_nil(e.swappedAt, "the find before still waits, past the best 40")
        end)

        it("shows the full scan's best listing, green when the sniper would buy it", function()
          local env, w, ns = snipeSetup()
          instant(env)
          ns.prices:recordScan("/1/Horde", env.now - 360, {
            { item = "i:5001", name = "Ridgeback Bracers", count = 1, buyout = 900 },
            { item = "i:5002", name = "Ridgeback Boots", count = 1, buyout = 5000 },
            { item = "i:5003", name = "Ridgeback Belt", count = 1, buyout = 100 }, -- item level 35: out of band
            { item = "i:10940", name = "Strange Dust", count = 5, buyout = 500 } })
          local v = w.disenchantView
          v.tabButtons.targets:Click()
          assert.same({ "", "Armor, ilvl 26-30", "14s 20c", "12s 78c", "9s 0c", "1s 42c", "5s 20c", "3s" },
            target(w, 7),
            "a ticked target is checked about every 3 s while it is the only rule")
          local cells = v.targetRows[7]
          assert.same({ 0.12, 1, 0 }, cells[7].textColor, "green")
          assert.is_true(cells.tint:IsShown())
          cells.button:Click()
          assert.equal("Now 9s 0c: 5s 20c profit", v.nowText:GetText())
          local tip = fakeTip(env)
          cells.button.scripts.OnEnter(cells.button)
          assert.same({ "Armor, ilvl 26-30", "Ridgeback Bracers", "9s 0c, worth 14s 20c after the cut",
            "5s 20c profit: the sniper buys it", "Target profit: 1s 42c (10% of worth)",
            "Best time to buy: not enough data yet",
            "Material prices: 3 of 4 priced", "Item level 26-30, usually required level 21-25",
            "From the full scan 6 min ago" }, tip.lines)
          assert.is_false(v.bestBlock:IsShown(), "no snipe times file: no block")
        end)

        it("shows when the target's greens are cheapest from the companion's snipe times (#415)", function()
          local env, w, ns = snipeSetup()
          instant(env)
          ns.prices:recordScan("/1/Horde", env.now - 360, {
            { item = "i:10940", name = "Strange Dust", count = 5, buyout = 500 } })
          -- Two leather greens of item level 26-30 at 813-1024c (bucket 29, under the 12s 78c max) every hour,
          -- ten on Tuesday 22:00-01:00 UTC; one collected hour each.
          local hours, leather = {}, {}
          for i = 0, 167 do
            hours[#hours + 1] = "1;"
            leather[#leather + 1] = ((i == 46 or i == 47 or i == 48) and "t:a" or "t:2") .. ";"
          end
          ns.SnipeTimesData = { version = 1, generated = env.now, market = "/1/Horde", step = 3,
            hours = table.concat(hours), bands = { [26] = { leather = table.concat(leather) } } }
          env.date = function(fmt, t) return os.date(fmt == "*t" and "!*t" or fmt, t) end -- the client in UTC
          local v = w.disenchantView
          v.tabButtons.targets:Click()
          local cells = v.targetRows[7]
          cells.button:Click()
          assert.is_true(v.bestBlock:IsShown())
          assert.equal("Cheapest |cffffd10022:00-01:00|r, best day |cffffd100Tuesday|r", v.bestLine:GetText())
          assert.same({ 1, 0.82, 0, 1 }, v.hourBars[23].color, "22:00 is in the best window")
          assert.same({ 0.42, 0.35, 0.16, 1 }, v.hourBars[22].color)
          assert.same({ 1, 0.82, 0, 1 }, v.dayBars[2].color, "Tuesday")
          local tip = fakeTip(env)
          cells.button.scripts.OnEnter(cells.button)
          assert.equal("Cheapest 22:00-01:00, best day Tuesday", tip.lines[4])
        end)

        it("shows it for an unticked target too", function()
          local env, w, ns = snipeSetup()
          instant(env)
          ns.prices:recordScan("/1/Horde", env.now, { { item = "i:5001", name = "Ridgeback Bracers", count = 1,
            buyout = 900 } })
          local v = w.disenchantView
          v.tabButtons.targets:Click()
          v.targetRows[7].check:Click()
          assert.is_false(ns.disenchant.targets[7].enabled)
          assert.equal("5s 20c", target(w, 7)[7])
        end)

        it("is yellow under the target's profit and red at a loss", function()
          local env, w, ns = snipeSetup()
          instant(env)
          ns.prices:recordScan("/1/Horde", env.now, { { item = "i:5001", name = "Ridgeback Bracers", count = 1,
            buyout = 1300 } })
          local v = w.disenchantView
          v.tabButtons.targets:Click()
          assert.equal("1s 20c", target(w, 7)[7])
          assert.same({ 1, 0.8, 0.2 }, v.targetRows[7][7].textColor, "yellow")
          local tip = fakeTip(env)
          v.targetRows[7].button.scripts.OnEnter(v.targetRows[7].button)
          assert.equal("1s 20c profit, under your target profit", tip.lines[4])
          ns.prices:recordScan("/1/Horde", env.now + 1, { { item = "i:5001", name = "Ridgeback Bracers", count = 1,
            buyout = 2000 } })
          v:render()
          assert.equal("-5s 80c", target(w, 7)[7])
          assert.same({ 1, 0.29, 0.23 }, v.targetRows[7][7].textColor, "red")
          assert.is_false(v.targetRows[7].tint:IsShown(), "a loss isn't tinted")
        end)

        it("shows a dash with nothing listed, and waits for item details", function()
          local env, w, ns = snipeSetup()
          instant(env)
          local v = w.disenchantView
          v.tabButtons.targets:Click()
          assert.equal("-", target(w, 7)[7], "no full scan")
          env.uncached[5001] = true
          ns.prices:recordScan("/1/Horde", env.now, { { item = "i:5001", name = "Ridgeback Bracers", count = 1,
            buyout = 900 } })
          v:render()
          assert.equal("...", target(w, 7)[7], "loading")
          env.runTimers(1)
          assert.equal("5s 20c", target(w, 7)[7], "drawn again once the details load")
        end)

        it("takes the sniper's check over an older full scan", function()
          local env, w, ns = snipeSetup()
          instant(env)
          ns.prices:recordScan("/1/Horde", env.now - 600, { { item = "i:5001", name = "Ridgeback Bracers", count = 1,
            buyout = 2000 } })
          local v = w.disenchantView
          w.snipeEngine:start()
          env.runTimers()
          v.tabButtons.targets:Click()
          assert.equal("9s 0c", target(w, 7)[5], "the check's cheapest")
          local tip = fakeTip(env)
          v.targetRows[7].button.scripts.OnEnter(v.targetRows[7].button)
          assert.matches("^From the sniper's check", tip.lines[#tip.lines])
          v.targetRows[7].button:Click()
          v.typeBoxes.mail:Click() -- a different query: the check no longer counts
          assert.equal("20s 0c", target(w, 7)[5], "back to the full scan")
        end)

        it("keeps a check to the market it was made on", function()
          local env, w, ns = snipeSetup()
          instant(env)
          local v = w.disenchantView
          w.snipeEngine:start()
          env.runTimers()
          v.snipe.listed[ns.disenchant.targets[7]].market = "/1/Alliance"
          v.tabButtons.targets:Click()
          assert.equal("-", target(w, 7)[5], "no full scan here, and the check was elsewhere")
        end)

        it("only waits on item details of the target's own types", function()
          local env, w, ns = snipeSetup()
          instant(env)
          local inner = env.GetItemInfoInstant
          env.GetItemInfoInstant = function(id)
            if id == 5009 then return id, "Weapon", "Swords", "INVTYPE_WEAPON", 0, 2, 7 end
            return inner(id)
          end
          env.uncached[5009] = true
          ns.prices:recordScan("/1/Horde", env.now, { { item = "i:5009", name = "Sword", count = 1, buyout = 900 } })
          local v = w.disenchantView
          v.tabButtons.targets:Click()
          assert.equal("-", target(w, 7)[7], "an armor target doesn't wait on a sword")
        end)
      end)

      it("starts from the tab row and puts the best buy on the one Next buy card (#462)", function()
        local env, w, ns, s = snipeSetup()
        local e = w.snipeEngine
        assert.equal("Not sniping. Ticked: 1 target.", e.status:GetText())
        e.startButton:Click()
        assert.is_true(e.running)
        assert.is_true(w.disenchantView.snipe.running, "the disenchant source runs in the session")
        assert.equal("Stop", e.startButton:GetText())
        assert.equal(21, env.browses[1].minLevel)
        assert.equal(25, env.browses[1].maxLevel)
        env.runTimers()
        assert.equal(1, #env.searches, "only the cheap bracer in the band is looked up")
        assert.equal("[Ridgeback Bracers]", s.cardName:GetText())
        assert.matches("Disenchant.*Armor, ilvl 26%-30", s.cardLabel:GetText())
        assert.matches("1 at this price", s.cardText:GetText())
        assert.matches("Profit: .*%+5s 20c", s.cardText:GetText())
        assert.matches("Still looking for cheaper", s.cardText:GetText())
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        assert.equal(1, #env.sounds)
        assert.matches("Found %[Ridgeback Bracers%] at 9s 0c", s.logText:GetText())
        assert.matches("^Sniping 1 target", e.status:GetText())
        assert.equal("Next buy", w.detailTitle:GetText())
        assert.is_true(e.box:IsShown())
        assert.is_not_nil(ns.disenchant.session, "the session is saved")
      end)

      it("buys with the button or a mouse wheel turn and counts the spend", function()
        local env, _, ns, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        s.buyButton:Click()
        assert.equal("Buying...", s.buyButton:GetText())
        assert.is_false(s.buyButton:IsEnabled())
        env.runTimers()
        assert.same({ auctionID = 77, amount = 900 }, env.bids[1])
        assert.equal("9s 0c", s.spentText:GetText())
        assert.matches("Bought %[Ridgeback Bracers%] for 9s 0c", s.logText:GetText())
        assert.equal("Buy for 12s 0c", s.buyButton:GetText())
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        env.runTimers()
        assert.same({ auctionID = 78, amount = 1200 }, env.bids[2])
        assert.equal("21s 0c", s.spentText:GetText())
        assert.equal(2100, ns.disenchant.session.spent)
        env.runTimers(1)
        assert.equal(2, #env.browses, "the next round starts after a rest")
        assert.equal("Nothing at or under your max yet", s.cardName:GetText(), "bought auctions don't come back")
      end)

      it("holds checks a moment after a notch the busy auction house couldn't take (#279)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        local browses = #env.browses
        env.throttled = true -- still answering the last query
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(0, #env.bids, "the auction house is busy: no buy")
        env.throttled = false
        env.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        env.runTimers(1)
        assert.equal(browses, #env.browses, "no new check right after the notch")
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        env.runTimers()
        assert.same({ auctionID = 77, amount = 900 }, env.bids[1], "the next notch buys")
        env.runTimers(3)
        assert.is_true(#env.browses > browses, "checks go on")
      end)

      it("sends PlaceBid before redrawing, from the button and the wheel (#130)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        local placeBid, seen = env.C_AuctionHouse.PlaceBid, {}
        env.C_AuctionHouse.PlaceBid = function(...)
          seen[#seen + 1] = { text = s.buyButton:GetText(), enabled = s.buyButton:IsEnabled() }
          return placeBid(...)
        end
        s.buyButton:Click()
        assert.same({ text = "Buy for 9s 0c", enabled = true }, seen[1], "the view is not redrawn before the call")
        assert.equal("Buying...", s.buyButton:GetText(), "redrawn after it")
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(1, #seen, "a second notch while the buy is in flight doesn't buy again")
        env.runTimers()
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.same({ text = "Buy for 12s 0c", enabled = true }, seen[2])
        assert.equal("Buying...", s.buyButton:GetText())
      end)

      it("keeps a find the game blocks inside PlaceBid, and the next notch tries it again (#130)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        local placeBid = env.C_AuctionHouse.PlaceBid
        env.C_AuctionHouse.PlaceBid = function() env.fire("ADDON_ACTION_BLOCKED", "BetterAH", "PlaceBid()") end
        s.buyButton:Click()
        assert.matches("Not bought %[Ridgeback Bracers%]: the game blocked PlaceBid%(%) from the Buy button%. "
          .. "It's still next%.", s.logText:GetText())
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        assert.is_true(s.buyButton:IsEnabled())
        env.C_AuctionHouse.PlaceBid = placeBid
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        env.runTimers()
        assert.same({ auctionID = 77, amount = 900 }, env.bids[1], "the same auction, bought")
      end)

      it("drops the rest of a search when one auction is already gone, and looks again (#130)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        assert.equal(1, #env.searches)
        env.bidFails, env.bidError = true, 4
        s.buyButton:Click()
        env.runTimers()
        assert.equal(1, #env.bids, "the other bracer from the same search isn't tried")
        assert.matches("Missed %[Ridgeback Bracers%]: already gone %(sold to someone else, or taken down%)%. "
          .. "Dropped 1 more from the same search; looking again", s.logText:GetText())
        assert.equal("Nothing at or under your max yet", s.cardName:GetText())
        env.bidFails, env.bidError = false, nil
        env.runTimers(1)
        env.runTimers()
        assert.equal(2, #env.searches, "the item is looked up again on the next check")
        assert.equal("[Ridgeback Bracers]", s.cardName:GetText(), "what is still listed comes back")
        assert.equal("Buy for 12s 0c", s.buyButton:GetText(), "but not the auction that was gone")
      end)

      it("checks unticked targets about once a minute, without buying for them (#270, #462)", function()
        local env, w, ns, s = snipeSetup()
        local v = w.disenchantView
        v.tabButtons.targets:Click()
        env.browseResults[1].minPrice = 1300 -- over the ticked target's max: no find pauses the checks
        env.browseResults[2].minPrice = 1400
        s.startButton:Click()
        env.runTimers(30)
        assert.is_nil(s.listed[ns.disenchant.targets[1]], "the ticked target has the first minute to itself")
        env.runTimers(32)
        assert.is_not_nil(s.listed[ns.disenchant.targets[1]], "then an unticked band is checked")
        assert.is_nil(s.listed[ns.disenchant.targets[2]], "the next one waits: watch rounds go once a minute")
        env.runTimers(62)
        assert.is_true(#env.browses >= 100, "the ticked target was checked meanwhile")
        assert.is_not_nil(s.listed[ns.disenchant.targets[2]], "and the next one in turn")
        assert.equal(0, #env.searches, "and nothing was looked up or bought for them")
        assert.equal("Nothing at or under your max yet", s.cardName:GetText())
        assert.matches("^Sniping 1 target,", s.status:GetText(), "the status only counts ticked targets")
      end)

      it("checks no unticked target the filters hide: Ticked turns the watch rounds off (#386)", function()
        local env, _, ns, s = snipeSetup()
        ns.disenchant.filter = { ticked = "ticked" }
        env.browseResults[1].minPrice = 1300
        assert.same({}, s:watchable())
        ns.disenchant.filter = { class = "weapon" }
        for _, e in ipairs(s:watchable()) do assert.equal("weapon", e.target.class) end
        assert.equal(11, #s:watchable(), "every unticked weapons row")
        ns.disenchant.filter = { ticked = "ticked" }
        s.startButton:Click()
        env.runTimers(ns.Sniper.WATCH_EVERY * 2)
        for _, b in ipairs(env.browses) do assert.equal(21, b.minLevel) end
        assert.equal(0, s.watchIndex, "with no watch rounds")
      end)

      it("checks only ticked targets when no unticked one has item types (#270)", function()
        local env, w, ns, s = snipeSetup()
        for i, t in ipairs(w.disenchantView:targets():list()) do if i ~= 7 then t.types = {} end end
        env.browseResults[1].minPrice = 1300
        s.startButton:Click()
        env.runTimers(ns.Sniper.WATCH_EVERY * 2)
        assert.is_true(#env.browses >= ns.Sniper.WATCH_EVERY)
        for _, b in ipairs(env.browses) do assert.equal(21, b.minLevel) end
        assert.equal(0, s.watchIndex, "with no watch rounds")
      end)

      it("says on the filter line that ticking or changing a target acts at once while sniping (#206, #386)",
        function()
        local env, w, ns, s = snipeSetup()
        local v = w.disenchantView
        v.tabButtons.targets:Click()
        assert.equal("22 rows, 1 ticked", v.targetsCount:GetText())
        s.startButton:Click()
        env.runTimers()
        v.tabButtons.targets:Click()
        assert.equal(ns.DisenchantView.TARGETS_LIVE_HINT, v.targetsCount:GetText())
        assert.matches("act at once", v.targetsCount:GetText())
        w.snipeEngine:stop()
        assert.equal("22 rows, 1 ticked", v.targetsCount:GetText())
      end)

      it("ignores lookup answers for a target unticked while they were out (#206)", function()
        local env, w, ns, s = snipeSetup()
        local v = w.disenchantView
        local api, pending = ns.snipeAPI, {}
        local auctions = api.auctions
        api.auctions = function(a, key, done)
          pending[#pending + 1] = function() auctions(a, key, done) end
        end
        local sounds = 0
        local alert = api.alert
        api.alert = function(a) sounds = sounds + 1; return alert(a) end
        s.startButton:Click()
        env.runTimers()
        assert.is_true(#pending > 0, "a lookup is out")
        v.tabButtons.targets:Click()
        v:setEnabled(7, false)
        for _, f in ipairs(pending) do f() end
        env.runTimers()
        assert.is_nil(s.session:next(), "no find from the unticked target")
        assert.equal(0, sounds, "and no sound")
      end)

      it("keeps a find while its item's details aren't loaded (#206)", function()
        local env, w, ns, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        local find = s.session:next()
        assert.is_not_nil(find)
        ns.auctionAPI.itemInfo = function() return nil end
        ns.auctionAPI.itemType = function() return nil end
        w.disenchantView:render()
        assert.equal(find, s.session:next())
      end)

      it("drops the finds of a target unticked while sniping (#206)", function()
        local env, w, _, s = snipeSetup()
        local v = w.disenchantView
        env.GetTime = function() return 100 end
        s.startButton:Click()
        env.runTimers(3)
        assert.is_not_nil(s.session:next(), "the target's find")
        v.tabButtons.targets:Click()
        v.targetRows[7].check:Click()
        assert.is_nil(s.session:next(), "its finds go with it")
        s.buyButton:Click()
        assert.equal(0, #env.bids)
      end)

      it("drops finds over a target's max once its profit goes up (#206)", function()
        local env, w, _, s = snipeSetup()
        local v = w.disenchantView
        s.startButton:Click()
        env.runTimers()
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        local t = v:targets():list()[7]
        t.profit = { kind = "percent", amount = 99 }
        v:render()
        assert.is_nil(s.session:next(), "9s is now over the max")
        assert.equal(0, #env.bids)
      end)

      it("passes, logs a missed buy and stops at the spend cap", function()
        local env, w, ns, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        assert.matches("checked just now", s.status:GetText())
        s.passButton:Click()
        assert.equal("Buy for 12s 0c", s.buyButton:GetText(), "most profit first: 78 was behind 77")
        env.bidFails = true
        s.buyButton:Click()
        assert.equal("Buying...", s.buyButton:GetText(), "while the auction house answers")
        env.runTimers()
        assert.matches("Missed %[Ridgeback Bracers%]: sold to someone else", s.logText:GetText())
        assert.matches("Passed", s.logText:GetText())
        assert.equal(0, ns.disenchant.session.spent)
        env.bidFails = false
        s.capInput:SetFocus()
        s.capInput:SetText("10s")
        s.capInput:ClearFocus()
        assert.equal(1000, ns.disenchant.snipe.cap)
        assert.equal("0c", s.spentText:GetText())
        assert.matches("^spent of ", s.spentLabel:GetText(), "the cap beside it (#486)")
        w.snipeEngine.spent = 500
        local entry = s:runnable()[1]
        s.session:add({ auctionID = 90, itemID = 5001, name = "[Pricey]", price = 600, worth = 1420, max = 1278,
          target = "Armor", source = entry.target, band = entry.row.band.min })
        w.disenchantView:render()
        s.buyButton:Click()
        assert.equal(1, #env.bids, "no bid over the cap")
        assert.matches("Can't buy %[Pricey%]: over your spend cap for this session%.", s.cardText:GetText())
      end)

      it("stops when the auction house closes and keeps the session in the history", function()
        local env, w, ns, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        s.buyButton:Click()
        env.runTimers()
        env.CloseAuctionHouse()
        assert.is_false(s.running)
        assert.equal("The auction house closed, so sniping stopped.", s.status:GetText())
        assert.equal(1, #ns.disenchant.history)
        assert.equal(900, ns.disenchant.history[1].spent)
        assert.equal("Start", s.startButton:GetText())
        assert.is_true(s.box:IsShown(), "the last session stays on the pane (#486)")
        assert.matches("^LAST SESSION", s.sessionHead:GetText())
        assert.equal("1", s.boughtText:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
        w:select("prices")
        assert.is_false(s.box:IsShown())
      end)

      it("records a sniped green with a copy of its target for Results (#255)", function()
        local env, _, ns, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        s.buyButton:Click()
        env.runTimers()
        local g = ns.snipeProfit.store.greens[1]
        assert.is_truthy(g, "the buy is recorded")
        assert.equal(5001, g.item)
        assert.equal(900, g.c)
        assert.equal("Armor", g.target.name)
        assert.is_number(g.target.min)
        assert.is_number(g.target.max)
        assert.is_true(g.target.max >= g.target.min)
        assert.is_string(g.target.profit)
        assert.is_number(g.target.worth)
        assert.is_nil(g.de)
      end)

      it("counts a buy the auction house confirms after Stop", function()
        local env, _, ns, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        s.buyButton:Click()
        s.startButton:Click()
        assert.is_false(s.running)
        env.runTimers()
        assert.equal(900, ns.disenchant.history[1].spent, "the filed session has the late buy")
        assert.equal(900, ns.disenchant.session.spent)
        s.startButton:Click()
        assert.equal(1, #ns.disenchant.history, "filed once")
        assert.equal(0, ns.disenchant.session.spent, "a new session")
      end)

      it("counts a buy confirmed after the timeout", function()
        local env, _, ns, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        local placeBid = env.C_AuctionHouse.PlaceBid
        env.C_AuctionHouse.PlaceBid = function(id, amount)
          env.bids[#env.bids + 1] = { auctionID = id, amount = amount }
        end
        s.buyButton:Click()
        env.runTimers(10)
        assert.equal(0, ns.disenchant.session.spent, "missed for now")
        env.C_AuctionHouse.PlaceBid = placeBid
        env.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
        assert.equal(900, ns.disenchant.session.spent)
        assert.equal(1, ns.disenchant.session.bought)
      end)

      it("keeps checking while a find waits, and pauses while the pointer is on the next buy (#267)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        assert.equal(1, #env.browses)
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        env.runTimers(1)
        assert.equal(2, #env.browses, "checks go on while a find waits")
        assert.matches("checked just now", s.status:GetText())
        assert.matches("Still looking for cheaper", s.cardText:GetText())
        s.card.mouseOver = true
        env.runTimers(1)
        local paused = #env.browses
        env.runTimers(3)
        assert.equal(paused, #env.browses, "no checks while the pointer is on the card")
        assert.equal("Sniping 1 target, paused: your pointer is on the next buy", s.status:GetText())
        assert.is_nil(s.cardText:GetText():find("Still looking", 1, true))
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "the buy is free to go")
        s.card.mouseOver = false
        env.runTimers(1)
        assert.is_true(#env.browses > paused, "checking again once the pointer leaves")
      end)

      it("still checks every few seconds while you buy, and a more profitable find goes on top (#285)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        s.card.mouseOver = true
        env.runTimers(1)
        local paused = #env.browses
        env.listings[5001][#env.listings[5001] + 1] = { buyoutAmount = 100, auctionID = 90 }
        for _, r in ipairs(env.browseResults) do
          if r.itemKey.itemID == 5001 then r.minPrice = 100 end
        end
        env.runTimers(s.PEEK_EVERY + 1)
        assert.is_true(#env.browses > paused, "a check went while the pointer stayed on the card")
        env.runTimers(1)
        assert.equal("Buy for 1s 0c", s.buyButton:GetText(), "the more profitable find is next, read and ready")
      end)

      it("keeps checking behind another view, wherever the pointer is (#267)", function()
        local env, w, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        s.card.mouseOver = true -- the card's rectangle, under whatever the other view shows there
        w:select("prices")
        local before = #env.browses
        env.runTimers(2)
        assert.is_true(#env.browses > before)
      end)

      it("looks nothing up once the pointer reaches the card during a browse (#267)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        local searches = #env.searches
        env.listings[5002] = { item = true, level = 28,
          { buyoutAmount = 700, auctionID = 90, itemLink = "[Ridgeback Boots]" } }
        env.browseResults[2].minPrice = 700
        local send = env.C_AuctionHouse.SendBrowseQuery
        env.C_AuctionHouse.SendBrowseQuery = function(...)
          s.card.mouseOver = true
          return send(...)
        end
        env.runTimers(1)
        assert.equal(searches, #env.searches, "the browse ends the check")
        env.C_AuctionHouse.SendBrowseQuery = send
        s.card.mouseOver = false
        env.runTimers(1)
        assert.is_true(#env.searches > searches, "looked up on the next check")
      end)

      it("pauses checks while a buy waits for its answer", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.C_AuctionHouse.PlaceBid = function() end
        s.buyButton:Click()
        local before = #env.browses
        env.runTimers(3)
        assert.equal(before, #env.browses)
        assert.equal("Sniping 1 target, paused: a buy waits for its answer", s.status:GetText())
      end)

      it("puts a cheaper listing found while waiting on top and keeps the pricier one (#267)", function()
        local env, w, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        table.insert(env.listings[5001], 1, { buyoutAmount = 800, auctionID = 80, itemLink = "[Ridgeback Bracers]" })
        env.browseResults[1].minPrice = 800
        env.GetTime = function() return 50 end
        env.runTimers(1)
        s.card.mouseOver = true
        w.disenchantView:render()
        assert.equal("Wait...", s.buyButton:GetText(), "a moment to see the new next buy")
        s.buyButton:Click()
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(0, #env.bids, "a click or notch meant for the find before buys nothing")
        env.GetTime = function() return 51.5 end
        s.card.mouseOver = true -- checks went on: the pointer on the card reads the item again (#273)
        env.runTimers(1)
        assert.equal("Buy for 8s 0c", s.buyButton:GetText(), "the undercut is the next buy")
        local ids = {}
        for _, f in ipairs(s.session.finds) do ids[#ids + 1] = f.auctionID end
        assert.same({ 80, 77, 78 }, ids, "the pricier finds stay queued")
        env.GetTime = function() return 52 end
        s.buyButton:Click()
        env.runTimers()
        w.disenchantView:render()
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "bought: the next one waits no moment")
      end)

      it("keeps checking while the next find can't be bought", function()
        local env, _, ns, s = snipeSetup()
        ns.disenchant.snipe = { cap = 500 }
        s.startButton:Click()
        env.runTimers()
        assert.equal("[Ridgeback Bracers]", s.cardName:GetText())
        env.runTimers(1)
        assert.equal(2, #env.browses, "over the spend cap: nothing to wait for")
      end)

      it("waits for a full scan before the next check, and holds the auto scan while sniping", function()
        local env, w, ns, s = snipeSetup()
        ns.auctionAPI.pending = {}
        s.startButton:Click()
        env.runTimers(3)
        assert.equal(0, #env.browses)
        assert.equal("Sniping 1 target, paused: a full scan is running", s.status:GetText())
        ns.auctionAPI.pending = nil
        env.runTimers(1)
        assert.equal(1, #env.browses)
        assert.is_true(w:scanState().held, "a due auto scan waits for sniping to stop")
      end)

      it("keeps a find whose buy wasn't sent, and finds one with no answer again", function()
        local env, w, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.throttled = true
        s.card.mouseOver = true
        w.disenchantView:render()
        assert.equal("Wait...", s.buyButton:GetText(), "the auction house is still answering")
        assert.is_false(s.buyButton:IsEnabled())
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(0, #env.bids, "a wheel notch does nothing meanwhile")
        assert.equal("[Ridgeback Bracers]", s.cardName:GetText(), "still the next buy")
        assert.is_nil(s.logText:GetText():find("Not bought", 1, true), "and isn't logged")
        env.throttled = false
        env.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        env.runTimers()
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "ready again")
        assert.is_true(s.buyButton:IsEnabled())
        env.throttled = true
        w.disenchantView:render()
        env.throttled = false
        s.card.mouseOver = true
        env.runTimers(1)
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "ready without the event: the clock notices")
        s.card.mouseOver = false
        local placeBid = env.C_AuctionHouse.PlaceBid
        env.C_AuctionHouse.PlaceBid = function() end
        s.buyButton:Click()
        local searches = #env.searches
        s.card.mouseOver = true -- no checks meanwhile: the miss alone is seen first
        local class = getmetatable(w.snipeEngine).__index
        local peekEvery = class.PEEK_EVERY
        finally(function() class.PEEK_EVERY = peekEvery end)
        class.PEEK_EVERY = 100 -- (no check while you buy either, #285)
        env.runTimers(4)
        assert.matches("Missed %[Ridgeback Bracers%]: no answer", s.logText:GetText())
        assert.equal("Buy for 12s 0c", s.buyButton:GetText(), "the next find")
        env.C_AuctionHouse.PlaceBid = placeBid
        s.card.mouseOver = false
        env.runTimers(1)
        assert.is_true(#env.searches > searches, "its item is looked up again while the next find waits")
        s.card.mouseOver = true
        env.runTimers(2) -- past the moment a new next buy waits before it can be bought
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "still listed: found again")
      end)

      it("logs a call of this addon the game blocks while sniping", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.fire("ADDON_ACTION_BLOCKED", "BetterAH", "UNKNOWN()")
        assert.matches("The game blocked UNKNOWN%(%)", s.logText:GetText())
      end)

      it("counts the age of the last check up while the next one waits", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        assert.matches("checked just now", s.status:GetText())
        s.passButton:Click()
        s.passButton:Click()
        env.browseSilent = true
        env.runTimers(3)
        assert.matches("checked 3s ago", s.status:GetText())
        s.startButton:Click()
        assert.equal("Start", s.startButton:GetText())
      end)

      it("doesn't look up the same item again until a cheaper auction shows up", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        assert.equal(1, #env.searches)
        s.passButton:Click()
        s.passButton:Click()
        env.runTimers(1)
        assert.equal(2, #env.browses)
        assert.equal(1, #env.searches, "nothing cheaper: the slot goes to other items")
        assert.equal("Nothing at or under your max yet", s.cardName:GetText(), "passed: nothing to buy")
        env.browseResults[1].minPrice = 800
        env.listings[5001][4] = { buyoutAmount = 800, auctionID = 80, itemLink = "[Ridgeback Bracers]" }
        env.runTimers(2)
        assert.equal(2, #env.searches)
        s.card.mouseOver = true
        env.runTimers(1)
        assert.equal("Buy for 8s 0c", s.buyButton:GetText())
      end)

      it("reads a find's item again before buying it once a browse came after its lookup (#273)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "looked up after the last browse")
        local searches = #env.searches
        env.runTimers(1)
        assert.is_true(#env.browses >= 2, "checks went on")
        assert.equal(searches, #env.searches, "same cheapest: not looked up again")
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "off the card Buy shows its price (#277)")
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(0, #env.bids, "a notch buys nothing")
        assert.equal(searches + 1, #env.searches, "but reads the item again")
        s.card.mouseOver = true
        env.runTimers(1)
        assert.equal(searches + 1, #env.searches, "one read at a time, and none once fresh")
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        s.buyButton:Click()
        assert.equal(1, #env.bids)
        assert.equal(77, env.bids[1].auctionID)
      end)

      it("shows Buy's price off the card, and Wait... on it until the buy is ready (#277)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.runTimers(3)
        env.throttled = true -- a check is out
        s.card.scripts.OnUpdate(s.card)
        assert.equal("Buy for 9s 0c", s.buyButton:GetText(), "off the card: not stuck on Wait...")
        assert.is_true(s.buyButton:IsEnabled())
        env.throttled = false
        local searches = #env.searches
        s.card.mouseOver = true
        s.card.scripts.OnUpdate(s.card)
        assert.equal("Wait...", s.buyButton:GetText(), "on the card: the item is read again first")
        env.runTimers()
        assert.equal(searches + 1, #env.searches, "read at once, not after the next check")
        s.card.mouseOver = false
        s.card.scripts.OnUpdate(s.card)
        s.card.mouseOver = true
        s.card.scripts.OnUpdate(s.card)
        env.runTimers(1)
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        s.buyButton:Click()
        assert.equal(1, #env.bids)
      end)

      it("shows Buy's price again when the pointer leaves the card (#277)", function()
        local env, w, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.throttled = true
        s.card.mouseOver = true
        w.disenchantView:render()
        assert.equal("Wait...", s.buyButton:GetText())
        s.card.mouseOver = false
        s.card.scripts.OnUpdate(s.card)
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        s.buyButton:SetText("drawn")
        s.card.scripts.OnUpdate(s.card)
        assert.equal("drawn", s.buyButton:GetText(), "no redraw while the pointer stays put")
        s.startButton:Click()
        s.card.mouseOver = true
        s.card.scripts.OnUpdate(s.card)
        assert.equal("Press Start to snipe", s.cardName:GetText(), "not sniping: no find on the card")
        assert.equal("Start", s.startButton:GetText())
      end)

      it("says why a find over the spend cap can't be bought, even while a check is out (#277)", function()
        local env, w, ns, s = snipeSetup()
        ns.disenchant.snipe = { cap = 500 }
        s.startButton:Click()
        env.runTimers()
        env.throttled = true
        s.card.mouseOver = true
        w.disenchantView:render()
        assert.equal("Buy for 9s 0c", s.buyButton:GetText())
        s.buyButton:Click()
        assert.matches("Can't buy %[Ridgeback Bracers%]: over your spend cap for this session%.", s.cardText:GetText())
        assert.equal(0, #env.bids)
      end)

      it("buys a stale find with two wheel notches off the card: the first reads it, checks wait (#273)", function()
        local env, _, _, s = snipeSetup()
        env.GetTime = function() return 10 end
        s.startButton:Click()
        env.runTimers()
        env.runTimers(1)
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        local browses = #env.browses
        env.runTimers(1)
        assert.equal(browses, #env.browses, "no browse while the next buy is ready")
        assert.equal("Sniping 1 target, paused: the next buy is ready", s.status:GetText())
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(1, #env.bids, "the second notch buys")
        env.runTimers()
        env.GetTime = function() return 20 end
        env.runTimers(1)
        assert.is_true(#env.browses > browses, "checks go on after")
      end)

      it("keeps a stale find a partial read doesn't reach (#273)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.runTimers(1)
        env.listings[5001] = { item = true, level = 28,
          { buyoutAmount = 500, auctionID = 81, itemLink = "[Ridgeback Bracers]" } } -- only the first page
        s.card.mouseOver = true
        env.runTimers(1)
        assert.is_nil(s.logText:GetText():find("already gone", 1, true))
      end)

      it("writes off a stale find whose auction is gone when its item is read again (#273)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.runTimers(1)
        table.remove(env.listings[5001], 1) -- 77 sold to someone else
        s.card.mouseOver = true
        env.runTimers(1)
        assert.matches("Missed %[Ridgeback Bracers%]: already gone", s.logText:GetText())
        assert.equal(0, #env.bids)
      end)

      it("writes off a stale find's whole gone batch with one read (#304)", function()
        local env, _, _, s = snipeSetup()
        table.insert(env.listings[5001], 1, { buyoutAmount = 900, auctionID = 76, itemLink = "[Ridgeback Bracers]" })
        s.startButton:Click()
        env.runTimers()
        env.runTimers(1)
        assert.matches("2 at this price", s.cardText:GetText())
        -- Someone else bought both at 9s: the next read lists only the dearer ones.
        table.remove(env.listings[5001], 1)
        table.remove(env.listings[5001], 1)
        s.card.mouseOver = true
        env.runTimers(1)
        assert.matches("Missed %[Ridgeback Bracers%]: already gone %(sold to someone else, or taken down%)%. "
          .. "1 more of the same item was gone too", s.logText:GetText())
        assert.equal(0, #env.bids)
        assert.equal(1, #s.session.finds, "only the dearer find, still listed, waits")
        assert.equal(78, s.session:next().auctionID)
        assert.matches("1 at this price", s.cardText:GetText())
      end)

      it("adds new listings a read of the next buy's item turns up at the same cheapest price (#362)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.runTimers(1)
        assert.matches("1 at this price", s.cardText:GetText())
        -- A seller lists another at 9s: the browse's cheapest stays 9s, so checks don't look the item up
        -- again, but the read made on the card does see it.
        table.insert(env.listings[5001], 2, { buyoutAmount = 900, auctionID = 80, itemLink = "[Ridgeback Bracers]" })
        s.card.mouseOver = true
        env.runTimers(1)
        assert.matches("2 at this price", s.cardText:GetText())
        assert.equal(3, #s.session.finds)
      end)

      it("swaps a cheaper listing from the card's read in over a find still listed, then buys it (#362)", function()
        local env, _, _, s = snipeSetup()
        env.GetTime = function() return 10 end
        s.startButton:Click()
        env.runTimers()
        env.runTimers(1)
        table.insert(env.listings[5001], 1, { buyoutAmount = 800, auctionID = 82, itemLink = "[Ridgeback Bracers]" })
        s.card.mouseOver = true
        env.runTimers(1)
        assert.equal(82, s.session:next().auctionID)
        assert.equal(82, s.readyFor)
        assert.equal(3, #s.session.finds, "77 at 9s still waits behind it")
        env.GetTime = function() return 12 end
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(82, env.bids[#env.bids].auctionID)
      end)

      it("puts a cheaper listing found by the card's read on the card, ready to buy (#362)", function()
        local env, _, _, s = snipeSetup()
        s.startButton:Click()
        env.runTimers()
        env.runTimers(1)
        table.remove(env.listings[5001], 1) -- 77 sold to someone else
        table.insert(env.listings[5001], 1, { buyoutAmount = 800, auctionID = 82, itemLink = "[Ridgeback Bracers]" })
        s.card.mouseOver = true
        env.runTimers(1)
        assert.equal(82, s.session:next().auctionID)
        assert.equal(82, s.readyFor, "the read listed it, so checks hold off for the buy")
        s.panel.scripts.OnMouseWheel(s.panel, -1)
        assert.equal(1, #env.bids)
        assert.equal(82, env.bids[1].auctionID)
      end)

      it("finds greens when the auction house gives no item level in its keys", function()
        local env, _, _, s = snipeSetup()
        for _, r in ipairs(env.browseResults) do r.itemKey.itemLevel = 0 end
        s.startButton:Click()
        env.runTimers()
        assert.equal("[Ridgeback Bracers]", s.cardName:GetText(), "the level comes from the item's details")
        assert.matches("Item level|r 28", s.cardText:GetText(), 1, true)
      end)

      it("judges items only once their details are loaded", function()
        local env, _, _, s = snipeSetup()
        env.uncached[5001] = true
        s.startButton:Click()
        env.runTimers()
        assert.equal(0, #env.searches, "an unknown item isn't guessed at")
        env.uncached[5001] = nil
        env.runTimers(2)
        assert.equal(1, #env.searches)
      end)

      it("judges an item not in the cache by its class from GetItemInfoInstant", function()
        local env, _, _, s = snipeSetup()
        env.uncached[5001] = true
        env.GetItemInfoInstant = function(id)
          if id == 5001 then return id, "Armor", "Leather", "INVTYPE_WRIST", 0, 4, 2 end
          return nil
        end
        s.startButton:Click()
        env.runTimers()
        assert.equal(1, #env.searches, "the bracer is looked up at once, by its key's item level")
        assert.equal(5001, env.searches[1].itemKey.itemID)
      end)

      it("shows the item tooltip over the next buy", function()
        local env, _, _, s = snipeSetup()
        local shown = {}
        env.GameTooltip = {
          SetOwner = function(_, owner) shown.owner = owner end,
          IsOwned = function(_, f) return shown.visible and shown.owner == f end,
          Hide = function() shown.visible = false end,
          SetHyperlink = function(_, link) shown.link, shown.visible = link, true return true end,
          SetItemKey = function(_, id, level, suffix) shown.key, shown.visible = { id, level, suffix }, true end,
        }
        s.cardHover.scripts.OnEnter(s.cardHover)
        assert.is_false(shown.visible, "no find, no tooltip")
        s.startButton:Click()
        env.runTimers()
        s.cardHover.scripts.OnEnter(s.cardHover)
        assert.equal("[Ridgeback Bracers]", shown.link, "the auction's own link, with its random stats")
        assert.is_true(shown.visible)
        s.cardHover.scripts.OnLeave(s.cardHover)
        assert.is_false(shown.visible)
        s.cardHover.scripts.OnEnter(s.cardHover)
        shown.link = nil
        s.passButton:Click()
        assert.equal("[Ridgeback Bracers]", shown.link, "the tooltip follows the card to the next find")
        assert.is_true(shown.visible)
      end)

      it("keeps sniping behind other views without drawing over them", function()
        local env, w, _, s = snipeSetup()
        s.startButton:Click()
        w:select("alts")
        env.runTimers()
        assert.is_true(s.running)
        assert.are_not.equal("Next buy", w.detailTitle:GetText())
        assert.is_false(s.box:IsShown())
        assert.equal(1, #env.searches)
      end)

      it("asks for the auction house and a ticked target before it starts", function()
        local env, w, _, s = snipeSetup()
        w.disenchantView.tabButtons.targets:Click()
        w.disenchantView.targetRows[7].check:Click()
        s.startButton:Click()
        assert.is_falsy(s.running)
        assert.equal("Tick a target, an item snipe, a buy order or the vendor sweep first.", s.status:GetText())
        env.CloseAuctionHouse()
        s.startButton:Click()
        assert.equal("Open the auction house to snipe.", s.status:GetText())
      end)
    end)
  end)

  describe("Settings", function()
    it("turns the debug log on and off, and the log then follows clicks, views and browses (#99)", function()
      local env, w, ns = setup({ debug = true })
      env.openAuctionHouse()
      env.runTimers()
      sidebarButton(w, "settings"):Click()
      local sv = w.settingsView
      local drop = sv.debugDrop
      assert.equal("Off", drop:GetText(), "off to start with")
      assert.equal(0, ns.debugLog:count(), "nothing is kept while off")
      drop:Click()
      fake.pick(drop, "On")
      assert.is_true(ns.debugLog:isOn())
      assert.equal("On", drop:GetText())
      assert.same({ "On" }, fake.selected(drop))
      sidebarButton(w, "post"):Click()
      env.browseResults = { { itemKey = { itemID = 1 }, minPrice = 5 } }
      ns.snipeAPI:browse({ searchString = "Arcane" }, function() end)
      env.runTimers()
      local text = table.concat(ns.debugLog.saved.lines, "\n")
      assert.matches("%[session%]", text)
      assert.matches("%[debug%] log on", text)
      assert.matches("%[view%] settings %-> post", text)
      assert.matches("%[ui%] click \"Post\" in settings", text)
      assert.matches("%[browse%] {searchString=Arcane} %-> 1 results", text)
      sidebarButton(w, "settings"):Click()
      drop:Click()
      fake.pick(drop, "Off")
      local count = ns.debugLog:count()
      sidebarButton(w, "post"):Click()
      assert.equal(count, ns.debugLog:count(), "nothing more once off")
      assert.is_true(w.postPanel:IsShown(), "clicks still work")
    end)

    it("picks the default duration, which new items then post for", function()
      local env, w, ns = setup()
      env.containers[0] = { { itemID = 4306, count = 10, name = "Silk Cloth" } }
      env.listings[4306] = {}
      ns.prices:importPrices("/1/Horde", env.now, { ["i:4306"] = { value = 2000 } })
      env.openAuctionHouse()
      env.runTimers()
      sidebarButton(w, "settings"):Click()
      local sv = w.settingsView
      assert.equal("Settings", w.heading:GetText())
      assert.is_false(w.placeholder:IsShown())
      assert.is_true(w.settingsPanel:IsShown())
      assert.is_false(w.postPanel:IsShown())
      assert.equal("Default duration", w.detailTitle:GetText())
      assert.equal("24 hours", sv.durationDrop:GetText(), "24 hours to start with")
      assert.same({ "2 hours", "8 hours", "24 hours" }, fake.menuLabels(sv.durationDrop))
      assert.is_true(sv.resetButton:IsShown())
      assert.is_false(sv.resetButton:IsEnabled(), "nothing to reset")
      sv.durationDrop:Click()
      fake.pick(sv.durationDrop, "8 hours")
      assert.equal(2, ns.posting:defaultDuration())
      assert.equal("8 hours", sv.durationDrop:GetText())
      assert.same({ "8 hours" }, fake.selected(sv.durationDrop))
      assert.is_true(sv.resetButton:IsEnabled())

      sidebarButton(w, "post"):Click()
      assert.is_false(sv.resetButton:IsShown(), "the reset button belongs to the Settings view")
      env.runTimers()
      w.postView:selectRow(1)
      assert.equal("8 hours", w.postView.durationDrop:GetText(), "the Post view starts on the default")
      w.postView.postButton:Click()
      assert.equal(2, env.posts[1].duration)

      sidebarButton(w, "settings"):Click()
      sv.resetButton:Click()
      assert.equal(3, ns.posting:defaultDuration())
      assert.is_false(sv.resetButton:IsEnabled())
    end)

    it("turns the tooltip parts on and off, all on to start with (#119)", function()
      local env, w, ns = setup()
      env.openAuctionHouse()
      sidebarButton(w, "settings"):Click()
      local checks = w.settingsView.tooltipChecks
      assert.equal(8, #checks)
      assert.equal("Disenchant materials", checks[3].label:GetText())
      assert.equal("Min buyout", checks[6].label:GetText())
      assert.is_true(checks[8].points.TOPLEFT.y >= -308 + 24 + 6, "every part fits above the Mail group")
      assert.equal("Best times to buy and sell", checks[8].label:GetText())
      assert.equal("Show Better AH prices on item tooltips", checks[1].label:GetText())
      for _, b in ipairs(checks) do assert.is_true(b:GetChecked()) end
      checks[4]:Click()
      assert.same({ paid = false }, ns.tooltipSettings)
      assert.is_false(checks[4]:GetChecked())
      checks[1]:Click()
      assert.is_false(checks[2]:IsEnabled(), "the parts wait while the block is off")
      assert.is_true(checks[1]:IsEnabled())
      checks[1]:Click()
      checks[4]:Click()
      assert.same({}, ns.tooltipSettings, "back to everything on")
    end)

    it("counts the Arcane Salvager or not, the same setting as the Disenchant view's box (#301)", function()
      local env, w, ns = setup()
      ns.disenchant = {}
      env.openAuctionHouse()
      sidebarButton(w, "settings"):Click()
      local b = w.settingsView.salvagerCheck
      assert.equal("Count the Arcane Salvager", b.label:GetText())
      assert.is_true(b:GetChecked(), "on to start with")
      b:Click()
      assert.is_false(ns.disenchant.salvager)
      assert.is_false(b:GetChecked())
      sidebarButton(w, "disenchant"):Click()
      assert.is_false(w.disenchantView.salvagerButton:GetChecked(), "the Disenchant view shows the same setting")
      w.disenchantView.salvagerButton:Click()
      sidebarButton(w, "settings"):Click()
      assert.is_true(b:GetChecked())
    end)

    it("turns the Mailbox window's replacement of Blizzard's mail frame off and on (#154)", function()
      local env, w, ns = setup()
      ns.mailSettings = {}
      env.openAuctionHouse()
      sidebarButton(w, "settings"):Click()
      local b = w.settingsView.mailCheck
      assert.is_true(b:GetChecked(), "on to start with")
      b:Click()
      assert.same({ replace = false }, ns.mailSettings)
      assert.is_false(b:GetChecked())
      b:Click()
      assert.same({}, ns.mailSettings)
    end)

    it("keeps an item saved with only a limit on the default duration", function()
      local env, w, ns = setup()
      env.containers[0] = { { itemID = 4306, count = 10, name = "Silk Cloth" } }
      env.listings[4306] = {}
      ns.prices:importPrices("/1/Horde", env.now, { ["i:4306"] = { value = 2000 } })
      ns.posting:setDefaultDuration(2)
      env.openAuctionHouse()
      env.runTimers()
      w.postView:selectRow(1)
      w.postView.limitInput:SetText("5")
      w.postView:saveProfile()
      assert.same({ limit = 5 }, ns.posting:profile("i:4306"), "no duration picked, none saved")
      sidebarButton(w, "settings"):Click()
      w.settingsView.resetButton:Click()
      assert.equal(3, ns.posting:durationFor("i:4306"), "follows the default when it changes")
      w.settingsView.resetButton:Click()
      assert.equal(3, ns.posting:defaultDuration(), "a disabled reset does nothing")
    end)

    it("leaves an item's own duration alone", function()
      local env, w, ns = setup()
      env.containers[0] = { { itemID = 4306, count = 10, name = "Silk Cloth" } }
      env.listings[4306] = {}
      ns.prices:importPrices("/1/Horde", env.now, { ["i:4306"] = { value = 2000 } })
      ns.posting:setProfile("i:4306", "", 3)
      env.openAuctionHouse()
      sidebarButton(w, "settings"):Click()
      fake.pick(w.settingsView.durationDrop, "2 hours")
      sidebarButton(w, "post"):Click()
      env.runTimers()
      w.postView.postButton:Click()
      assert.equal(3, env.posts[1].duration)
    end)
  end)

  describe("Post", function()
    local linen = { itemID = 2589, count = 20, name = "Linen Cloth" }

    local function cells(w, r)
      local out = {}
      for c, cell in ipairs(w.postView.rows[r]) do out[c] = cell:GetText() end
      return out
    end

    -- The detail text the Post view shows: an item's in its scroll area, else the panel's own.
    local function postDetail(w)
      local pv = w.postView
      if pv.detailFrame:IsShown() then return pv.detailText:GetText() end
      return w.detailBody:GetText()
    end

    local function postSetup()
      local env, w, ns = setup()
      env.containers[0] = { linen, { itemID = 2589, count = 20, name = "Linen Cloth" },
        { itemID = 2592, count = 3, name = "Wool Cloth" }, { itemID = 4306, count = 10, name = "Silk Cloth" } }
      env.listings[2589] = { { unitPrice = 950, quantity = 40 } }
      env.listings[2592] = { { unitPrice = 500, quantity = 20 } }
      env.listings[4306] = {}
      ns.prices:importPrices("/1/Horde", env.now, { ["i:2589"] = { value = 1000 }, ["i:2592"] = { value = 1000 },
        ["i:4306"] = { value = 2000 } })
      ns.posting:setProfile("i:2589", "", 2)
      ns.posting:setProfile("i:2592", 20, 2)
      return env, w, ns
    end

    it("matches your own cheapest auction instead of undercutting it, even when the search doesn't mark it (#132)",
      function()
      local env, w = postSetup()
      env.listings[2589] = { { unitPrice = 950, quantity = 40 }, { unitPrice = 990, quantity = 5 } }
      env.owned = { { id = 7, itemID = 2589, quantity = 40, buyout = 950 } }
      env.openAuctionHouse()
      env.runTimers()
      assert.equal("9s 50c", cells(w, 1)[3])
      w.postView.rows[1].button:Click()
      assert.matches("Your own auction is the cheapest listing, at 9s 50c each, so this posts at 9s 50c",
        postDetail(w), 1, true)
    end)

    it("shows the Best time to sell chart under the detail text, with prices on hover (#503)", function()
      local env, w, ns = postSetup()
      local code = function(betterBy, rating) return betterBy * 16 + 4 + rating end
      ns.SellTimesData = { version = 1, generated = env.now, market = "/1/Horde", days = 26, items = {
        [2589] = { sold = 40, price = 1000, low = 1000, best = 163, sellDay = 7,
          hints = { 163, code(50, 2), 1, code(0, 0), 4, code(50, 2) },
          split = { 163, 125 * 10000 + 150, 1, 100 * 10000 + 100, 4, 125 * 10000 + 150 } } },
        weekdays = { days = 31, items = 160, all = { 13, 12, 9, 8, -7, -24, -11 } } }
      env.openAuctionHouse()
      env.runTimers()
      w.postView.rows[1].button:Click()
      local chart = w.postView.sellChart
      assert.is_true(chart:frame():IsShown())
      -- How now rates, at the local time, and the week's best hours, all in the chart (#513).
      assert.matches("^|c%x+Average now %(%a%a%a %d%d:00%)%.|r Best: |c%x+Sun 19:00%-22:00|r%. ", chart.line:GetText())
      assert.equal("Hours: this item, your local time, last 26 days. Days: the whole auction house, Oslo days, "
        .. "last 31 days. Hover a bar for its usual price.", chart.caption:GetText())
      assert.is_true(chart.nowTick:IsShown(), "now marked on the hour bars")
      -- The whole market's best days (#534).
      assert.equal("Best days: Mon to Thu. Avoid Saturday, usually about 3% cheaper.", chart.daySentence:GetText())
      assert.equal("-2%", chart.dayPcts[6]:GetText())
      assert.equal("+1%", chart.dayPcts[1]:GetText())
      assert.same({ 1, 0.6, 0.18 }, chart.dayPcts[6].textColor, "orange: avoid")
      assert.is_false(chart.rows[1].left:IsShown(), "nothing paid: no profit rows")
      assert.is_false(w.postView.sellTimeLine:IsShown(), "the chart says it all: no line over the profile")
      assert.is_true(w.postView.sumHeight >= chart:frame():GetHeight(), "the scroll area makes room for it")
      -- Narrower, the verdict wraps to more lines: the scroll area grows with the chart.
      w.postView:layoutPanes(500, 420)
      local before = w.postView.sumHeight
      w.postView:layoutPanes(500, 240)
      assert.is_true(w.postView.sumHeight > before)
      assert.equal(w.postView.sumPart + 12 + chart:frame():GetHeight(), w.postView.sumHeight)
      local tip = {}
      env.GameTooltip = { SetOwner = function() end, Show = function() end, Hide = function() end,
        SetText = function(_, t) tip[#tip + 1] = t end, AddLine = function(_, t) tip[#tip + 1] = t end }
      chart.hourBars[6].hit.scripts.OnEnter(chart.hourBars[6].hit)
      assert.equal("05:00-06:00", tip[1])
      assert.equal("Lowest listing usually about 8s 0c each.", tip[2])
      assert.equal("Sales -33% against the best hours.", tip[3])
      ns.SellTimesData.weekdays = nil
      w.postView.rows[2].button:Click()
      w.postView.rows[1].button:Click()
      assert.is_false(chart.daySentence:IsShown(), "no market days: no week row")
      assert.is_false(chart.dayLabels[1]:IsShown())
      assert.equal("Hours: this item, your local time, last 26 days. Hover a bar for its usual price.",
        chart.caption:GetText())
      ns.SellTimesData = nil
      w.postView.rows[2].button:Click()
      assert.is_false(chart:frame():IsShown(), "no data: no chart")
    end)

    it("puts Profit now and if sold in the best hours at the top of the chart, per unit (#513)", function()
      local _, _, ns = postSetup()
      local rows = ns.PostView.chartRows({ profitNow = 120, est = true, ifSold = -45, ifSoldAt = "Thu 00:00" })
      assert.same({ { label = "Profit now (est.)", amount = "|cff3ce04a+1s 20c|r each" },
        { label = "If sold Thu 00:00", amount = "|cffff5a4a-45c|r each" } }, rows)
      rows = ns.PostView.chartRows({ profitNow = 120, ifSold = 130, ifSoldAt = "now" })
      assert.same({ { label = "Profit now", amount = "|cff3ce04a+1s 20c|r each" } }, rows,
        "now is the best hours: no second row")
      assert.is_nil(ns.PostView.chartRows({ lead = "Good now." }))
      assert.is_nil(ns.PostView.chartRows(nil))
      local env, w = postSetup()
      env.openAuctionHouse()
      local chart = w.postView.sellChart
      local data = { hours = {}, days = {}, best = 0, bestDay = 1, window = "Mon 00:00-03:00", nowHour = 5 }
      for i = 1, 24 do data.hours[i] = { score = 1 } end
      for i = 1, 7 do data.days[i] = { score = 1 } end
      chart:render(data, 3)
      local y = chart.line.points.TOPLEFT.y
      chart:render(data, 3, { rows = rows })
      assert.is_true(chart.rows[1].left:IsShown())
      assert.equal(y - ns.SellChart.ROW, chart.line.points.TOPLEFT.y, "the verdict moves down under the row")
    end)

    it("counts other sellers' listings toward market value, once per day, and not as a full scan", function()
      local env, w, ns = setup()
      env.containers[0] = { linen, { itemID = 2592, count = 3, name = "Wool Cloth" },
        { itemID = 4306, count = 10, name = "Silk Cloth" } }
      env.listings[2589] = { { unitPrice = 950, quantity = 40 }, { unitPrice = 1000, quantity = 10 } }
      env.listings[2592] = { { unitPrice = 500, quantity = 20 } }
      env.listings[4306] = {}
      env.openAuctionHouse()
      assert.equal(950, (ns.prices:marketValue("/1/Horde", "i:2589", env.now)), "no scan needed")
      assert.same({ "Linen Cloth", "20", "9s 49c", "7s 60c", "Ready: 20" }, cells(w, 1), "no setup needed")
      assert.is_nil(ns.prices:marketValue("/1/Horde", "i:2592", env.now), "one listing is too few to judge")
      assert.is_nil(ns.prices:marketValue("/1/Horde", "i:4306", env.now))
      assert.is_nil(ns.prices:lastScan("/1/Horde"), "a search is not a full scan")
      w.postView.rows[2].button:Click()
      assert.matches("nobody else has it listed", postDetail(w), 1, true)
      w.postView.rows[3].button:Click()
      assert.matches("too few other listings", postDetail(w), 1, true)
      w.postView.queue:forget("i:2589") -- looked up again, as after a post
      w.postView:refresh()
      env.runTimers()
      assert.equal(1, ns.prices:history("/1/Horde", "i:2589")[1].points, "once per day")
      w:select("prices")
      w.rows[1].button:Click()
      assert.matches("Post view check today: the middle price of the 50 units other sellers have listed.",
        postDetail(w), 1, true)
    end)

    it("tries failed price checks again later and after a full scan, and rereads an empty bag read (#82)", function()
      local env, w, ns = postSetup()
      ns.posting:setFilter("mats")
      env.containers[1] = { { itemID = 10998, count = 4, name = "Lesser Astral Essence" } }
      env.searchSilent = true -- no answer
      env.openAuctionHouse()
      env.runTimers(11)
      local pv = w.postView
      assert.equal("failed", pv.queue:rows()[1].state)
      env.searchSilent = false
      env.listings[10998] = { { unitPrice = 1800, quantity = 60 } }
      env.runTimers(ns.PostView.RETRY)
      assert.are_not.equal("failed", pv.queue:rows()[1].state, "looked up again by itself")
      assert.matches("on post: 4 items, 1 mats", table.concat(pv:debugLines(), "\n"), 1, true)

      -- A read that finds the bags empty all of a sudden is read again a moment later.
      local saved = env.containers
      env.containers = { [0] = {}, [1] = {} }
      pv:refresh()
      assert.equal("Disenchant mats (1)", pv.filterButtons.mats:GetText(), "the empty read isn't taken")
      env.containers = saved
      env.runTimers(1)
      assert.equal("Disenchant mats (1)", pv.filterButtons.mats:GetText())

      -- Read again after 1, 2, 4 and 8 seconds; then the bags are taken to be empty.
      env.containers = { [0] = {}, [1] = {} }
      pv:refresh()
      env.runTimers(7)
      assert.equal("Disenchant mats (1)", pv.filterButtons.mats:GetText(), "still waiting")
      env.runTimers(8)
      assert.equal("Disenchant mats (0)", pv.filterButtons.mats:GetText())
    end)

    it("doesn't count partial search results", function()
      local env, _, ns = setup()
      env.containers[0] = { linen }
      env.listings[2589] = { { unitPrice = 950, quantity = 40 }, { unitPrice = 1000, quantity = 10 } }
      env.fullResults = false
      env.openAuctionHouse()
      assert.is_nil(ns.prices:marketValue("/1/Horde", "i:2589", env.now))
    end)

    it("keeps floors set before rulesets had names (ADR 0005)", function()
      local env, w, ns = postSetup()
      ns.posting:setFloor("/1/Horde", "i:2592", 400)
      env.Enum = { GameRule = { HardcoreRuleset = 1, PvPRuleset = 2, RPRuleset = 3 } }
      env.C_GameRules.IsGameRuleActive = function() return false end
      env.openAuctionHouse()
      assert.equal("/Normal/Horde", w.postView.key)
      assert.equal(400, ns.posting:floor("/Normal/Horde", "i:2592"))
      assert.is_nil(ns.posting:floor("/1/Horde", "i:2592"))
    end)

    it("checks every price again on Refresh, without reopening the auction house (#378)", function()
      local env, w = postSetup()
      env.openAuctionHouse()
      local pv = w.postView
      assert.is_true(pv.refreshButton:IsShown())
      assert.is_true(pv.refreshButton:IsEnabled())
      assert.equal("9s 49c", cells(w, 1)[3])
      pv.skipButton:Click()
      assert.equal("Skipped", cells(w, 1)[5])
      env.listings[2589] = { { unitPrice = 900, quantity = 40 } }
      env.listings[4306] = { { unitPrice = 1900, quantity = 5 } }
      local searches = #env.searches
      pv.refreshButton:Click()
      env.runTimers()
      assert.equal("Skipped", cells(w, 1)[5], "a skip stays until the auction house closes")
      assert.equal("18s 99c", cells(w, 2)[3], "Silk Cloth undercuts the new listing")
      assert.is_true(#env.searches > searches)
      pv.filterButtons.mats:Click()
      assert.is_true(pv.refreshButton:IsShown(), "on both tabs")
    end)

    it("greys Refresh while prices are being checked (#378)", function()
      local env, w = postSetup()
      env.searchSilent = true
      env.openAuctionHouse()
      assert.is_false(w.postView.refreshButton:IsEnabled())
    end)

    it("leaves Refresh greyed and does nothing while a post is under way (#378)", function()
      local env, w = postSetup()
      env.openAuctionHouse()
      local pv = w.postView
      pv.busy = { item = "i:2589" }
      pv:render()
      assert.is_false(pv.refreshButton:IsEnabled())
      local searches = #env.searches
      pv:recheck()
      assert.equal(searches, #env.searches)
    end)

    it("is the first view, and checks the price of each item in the bags", function()
      local env, w = postSetup()
      env.openAuctionHouse()
      assert.is_true(w.postPanel:IsShown())
      assert.is_false(w.placeholder:IsShown())
      assert.equal("3 items in your bags.", w.postView.status:GetText())
      assert.same({ "Linen Cloth", "40", "9s 49c", "8s 0c", "Ready: 40" }, cells(w, 1), "both bag stacks at once")
      assert.same({ "Silk Cloth", "10", "20s 0c", "16s 0c", "Ready: 10" }, cells(w, 2), "no profile needed")
      assert.same({ "Wool Cloth", "3", "", "8s 0c", "Below floor" }, cells(w, 3))
      assert.equal("Post next: Linen Cloth, 40 for 9s 49c each", w.postView.postButton:GetText())
    end)

    it("says when combining essences earns more, from a search of the greater one (#234)", function()
      local env, w, ns = postSetup()
      env.containers[0] = { { itemID = 11174, count = 20, name = "Lesser Nether Essence" } }
      env.listings[11174] = { { unitPrice = 3884, quantity = 100 } }
      env.listings[11175] = { { unitPrice = 11960, quantity = 50 } }
      ns.prices:importPrices("/1/Horde", env.now, { ["i:11174"] = { value = 3885 }, ["i:11175"] = { value = 11575 } })
      env.openAuctionHouse()
      env.runTimers()
      local searched = {}
      for _, s in ipairs(env.searches) do searched[#searched + 1] = s.itemKey.itemID end
      assert.same({ 11174, 11175 }, searched, "the greater is looked up after the bags' items")
      local row = cells(w, 1)
      assert.equal("Lesser Nether Essence", row[1])
      assert.equal("38s 83c", row[3])
      assert.equal("|cffffd100Combine +17s|r", row[5])
      assert.equal("Post next: Lesser Nether Essence, 20 for 38s 83c each", w.postView.postButton:GetText(),
        "advice only: it still posts as is")
      w.postView.rows[1].button:Click()
      local text = postDetail(w)
      assert.matches("Post 20 as is: 7g 37s", text, 1, true)
      assert.matches("Combine into 6 Greater Nether Essence, 2 left: 7g 55s", text, 1, true)
      assert.matches("Combining earns 17s 67c more, after the 5% cut.", text, 1, true)
      assert.equal(1, #w.postView.queue:rows(), "the greater isn't a row: it isn't in the bags")
      w.postView.skipButton:Click()
      assert.equal("Skipped", cells(w, 1)[5], "a skipped essence says so, not the advice")
    end)

    it("fits a big gain in the Status column", function()
      local _, _, ns = postSetup()
      assert.equal("12g", ns.PostView.gainText(123456))
      assert.equal("4g 12s", ns.PostView.gainText(41234))
      assert.equal("17s", ns.PostView.gainText(1767))
      assert.equal("45c", ns.PostView.gainText(45))
    end)

    it("words the break-even floor as what covers the snipes (#326)", function()
      local _, _, ns = postSetup()
      local mf = { source = "breakeven", share = 0.89, profit = 0.11, marketValue = 4750 }
      assert.equal("the least that covers a snipe at its max price, 11% under the 47s 50c market value",
        ns.PostView.matFloorSource(mf))
      mf.share, mf.profit = 1, 0
      assert.equal("the least that covers a snipe at its max price, the 47s 50c market value",
        ns.PostView.matFloorSource(mf), "no '0% under'")
    end)

    it("colours a sniped mat's Post at against its snipe target and explains it (#352)", function()
      local env, w, ns = postSetup()
      env.containers[1] = { { itemID = 10940, count = 20, name = "Strange Dust" } }
      env.listings[10940] = { { unitPrice = 1800, quantity = 60 } }
      ns.prices:importPrices("/1/Horde", env.now, { ["i:10940"] = { value = 2000 } })
      ns.posting:setProfile("i:10940", 20, 3)
      -- Two greens of 10 dust each, worth 2g, bought for 1g 50c with a 30s target: each dust costs 75% of its
      -- 19s after the cut and carries 15% of it as target, so 18s (90% of market value) makes the target.
      local armor = { name = "Armor", min = 21, max = 25, profit = "30s", worth = 20000 }
      ns.snipeProfit:bought(5001, nil, 15000, env.now - 100, armor)
      ns.snipeProfit:disenchanted(5001, nil, "A", env.now - 90, { [10940] = 10 })
      ns.snipeProfit:bought(5001, nil, 15000, env.now - 80, armor)
      ns.snipeProfit:disenchanted(5001, nil, "A", env.now - 70, { [10940] = 10 })
      env.openAuctionHouse()
      local pv = w.postView
      pv.filterButtons.mats:Click()
      -- 17s 99c is a copper under the 18s target price, well above the 14s 25c paid.
      assert.equal("|cffff9a2e17s 99c|r", cells(w, 1)[3])
      pv.rows[1].button:Click()
      local function sum()
        local out = { pv.sumTitle:GetText() }
        for _, r in ipairs(pv.sumRows) do
          out[#out + 1] = r.left:GetText() .. " | " .. r.right:GetText() .. (r.rule:IsShown() and " (rule)" or "")
        end
        out[#out + 1] = pv.sumNote:GetText()
        return out
      end
      assert.is_true(pv.sumBox:IsShown())
      assert.same({ "Your snipe target",
        "Sell 20 x 17s 99c | 3g 59s 80c",
        "- 5% auction house cut | -17s 99c",
        "- Snipe cost (14s 25c each) | -2g 85s 0c",
        "= Profit now | |cffff9a2e+56s 81c|r (rule)",
        "- Target profit | -57s 0c",
        "= Short of your target | |cffff9a2e-19c|r (rule)",
        " | ", " | ",
        "Hits your target at 18s 0c each." }, sum())
      -- The explanation scrolls in its own area above the posting profile, so it never runs into the fields,
      -- and reaches down to the sell time line's text: here only Profit now on what the snipes cost (#506).
      assert.is_true(pv.detailFrame:IsShown())
      assert.matches("^Profit now |c%x+%+", pv.sellTimeLine.text:GetText())
      assert.equal(44, pv.detailFrame.points.BOTTOMLEFT.y)
      assert.equal("", w.detailBody:GetText())
      -- With sell data, the sum adds if sold in the best hours for the whole stack (#513).
      local code = function(betterBy, rating) return betterBy * 16 + 4 + rating end
      ns.SellTimesData = { version = 1, generated = env.now, market = "/1/Horde", days = 20, items = {
        [10940] = { sold = 40, price = 2000, low = 2100, best = 163, sellDay = false,
          hints = { 163, code(50, 2), 1, code(0, 0), 4, code(50, 2) } } } }
      pv.rows[1].button:Click()
      local withData = sum()
      -- 20 at 20s 99c (1c under the usual 21s), 39881c after the cut, less the 2g 85s paid.
      assert.equal("If sold Sun 19:00 instead | |cff4cd964+1g 13s 81c|r", withData[8])
      assert.equal("    vs your target | |cff4cd964+56s 81c, hits it|r", withData[9])
      assert.is_false(pv.sellTimeLine:IsShown(), "the chart shows instead of the line")
      assert.is_false(pv.sellChart.rows[1].left:IsShown(), "the sum has the profits: none in the chart")
      ns.SellTimesData = nil
      pv.rows[1].button:Click()
      pv.detailFrame:SetHeight(60)
      pv:scrollDetail(1000)
      assert.is_true(pv.detailBar:IsShown())
      assert.is_true(pv.detailScroll > 0)
      w:select("prices")
      assert.is_false(pv.detailFrame:IsShown())
    end)

    it("sets the snipe target out as a sum, for over and part-sniped posts (#352)", function()
      local _, _, ns = postSetup()
      assert.equal("12s 0c", ns.PostView.priceText(1200, nil))
      assert.equal("|cff4cd96412s 0c|r", ns.PostView.priceText(1200, { status = "target" }))
      assert.equal("|cffff5a4a12s 0c|r", ns.PostView.priceText(1200, { status = "loss" }))
      local over = ns.PostView.targetSum({ quantity = 4, units = 4, price = 150, sale = 600, cut = 30, paid = 400,
        target = 100, profit = 170, targetPrice = 132, status = "target" })
      assert.same({ label = "= Over your target", amount = "+70c", colour = "ff4cd964", total = true }, over.rows[6])
      assert.equal("Your snipe target", over.title)
      local part = ns.PostView.targetSum({ quantity = 1, units = 1 / 3, price = 12000, sale = 4000, cut = 200,
        paid = 3000, target = 1000, profit = 800, targetPrice = 12632, status = "short" })
      assert.equal("Your snipe target, 1/3 of 1 from snipes", part.title)
      assert.equal("Sell 1/3 x 1g 20s 0c", part.rows[1].label)
      assert.equal("- Snipe cost (90s 0c each)", part.rows[3].label)
      assert.is_nil(ns.PostView.targetSum(nil))
      -- Sold in the best hours instead, the same stack against the same target (#513).
      local o = { quantity = 2, units = 2, price = 4000, sale = 8000, cut = 400, paid = 8000, target = 1000,
        profit = -400, targetPrice = 4737, status = "loss" }
      local later = ns.PostView.targetSum(o, { at = "Thu 00:00", price = 6000 })
      assert.equal(8, #later.rows)
      assert.same({ label = "If sold Thu 00:00 instead", amount = "+34s 0c", colour = "ff4cd964" }, later.rows[7])
      assert.same({ label = "    vs your target", amount = "+24s 0c, hits it", colour = "ff4cd964" }, later.rows[8])
      later = ns.PostView.targetSum(o, { at = "Thu 00:00", price = 4500 })
      assert.equal("-4s 50c, short", later.rows[8].amount)
      assert.equal(6, #ns.PostView.targetSum(o).rows)
    end)

    it("names an item whose data hasn't loaded, never with a blank (#375)", function()
      local env, w, ns = postSetup()
      env.containers[1] = { { itemID = 10940, count = 40, name = "" }, { itemID = 2589, count = 20, name = "" } }
      env.listings[10940] = { { unitPrice = 1800, quantity = 60 } }
      env.listings[2589] = { { unitPrice = 100, quantity = 60 } }
      ns.prices:importPrices("/1/Horde", env.now, { ["i:10940"] = { value = 2000 }, ["i:2589"] = { value = 120 } })
      env.openAuctionHouse()
      local pv = w.postView
      local names = {}
      for r = 1, 2 do names[#names + 1] = cells(w, r)[1] end
      table.sort(names)
      assert.same({ "Linen Cloth", "Strange Dust" }, names, "from the item cache, or a material's known name")
      assert.matches("^Post next: [^,]+[^ ], ", pv.postButton:GetText())
      assert.not_matches("^Post next: ,", pv.postButton:GetText())
    end)

    it("shows only disenchant materials with their floors from the rule (#71)", function()
      local env, w, ns = postSetup()
      env.containers[1] = { { itemID = 10938, count = 9, name = "Lesser Magic Essence" },
        { itemID = 10940, count = 40, name = "Strange Dust" } }
      env.listings[10938] = { { unitPrice = 699, quantity = 20 } }
      env.listings[10940] = { { unitPrice = 1800, quantity = 60 } }
      -- Greater Magic Essence under its own floor, so combining isn't advised (#234).
      env.listings[10939] = { { unitPrice = 2000, quantity = 20 } }
      ns.prices:importPrices("/1/Horde", env.now, { ["i:10938"] = { value = 900 }, ["i:10939"] = { value = 2800 },
        ["i:10940"] = { value = 2000 } })
      ns.disenchant = { targets = { { enabled = true, band = 21, types = { cloth = true },
        profit = { kind = "percent", amount = 25 } } } }
      ns.posting:setProfile("i:10940", 20, 3)
      env.openAuctionHouse()
      local pv = w.postView
      assert.is_false(pv.ruleButton:IsShown())
      assert.equal("All items (5)", pv.filterButtons.all:GetText())
      assert.equal("Disenchant mats (2)", pv.filterButtons.mats:GetText())
      pv.filterButtons.mats:Click()
      assert.equal("mats", ns.posting:filter(), "remembered")
      assert.equal("2 disenchant materials in your bags.", pv.status:GetText())
      -- Break-even at a 25% profit: 75% of market value. A lesser essence keeps a third of the greater's.
      assert.same({ "Lesser Magic Essence", "9", "", "7s 0c", "Below floor" }, cells(w, 1))
      assert.same({ "Strange Dust", "40", "17s 99c", "15s 0c", "Ready: 20" }, cells(w, 2), "Post at most 20")
      assert.equal("Post next: Strange Dust, 20 for 17s 99c each", pv.postButton:GetText())
      pv.rows[1].button:Click()
      assert.matches("a third of Greater Magic Essence's floor of 21s 0c", postDetail(w), 1, true)
      assert.matches("Posting as is earns 2s 70c more, after the 5% cut.", postDetail(w), 1, true)
      pv.rows[2].button:Click()
      assert.matches("Your floor is 15s 0c (the least that covers a snipe at its max price, 25% under the 20s 0c "
        .. "market value).",
        postDetail(w), 1, true)

      assert.is_true(pv.ruleButton:IsShown())
      pv.ruleButton:Click()
      assert.equal("Floor rule for all mats", w.detailTitle:GetText())
      assert.is_true(pv.ruleEditor:IsShown())
      assert.is_true(pv.ruleBreakEven:GetChecked())
      assert.matches("Your smallest snipe profit is 25%", postDetail(w), 1, true)
      pv.rulePercentInput:SetText("60")
      pv.rulePercentInput.scripts.OnEnterPressed(pv.rulePercentInput)
      assert.is_true(pv.rulePercent:GetChecked())
      assert.equal("12s 0c", cells(w, 2)[4])
      pv.ruleConvert:Click()
      assert.equal("5s 40c", cells(w, 1)[4], "60% of its own 9s, without the essence rule")

      -- A gold profit is weighed against the band's worth from this market, without the Disenchant view,
      -- and against the class worth most: that one pays the most, so it needs the highest floor.
      local both = { enabled = true, band = 21, types = { cloth = true, onehand = true } }
      local D = ns.DisenchantView
      local list = D.rows(function(id) return pv:marketValue("i:" .. id) end, D.options(ns))
      local row
      for _, r in ipairs(list) do if r.band.min == 21 then row = r end end
      assert.is_true(row.armor.net ~= row.weapon.net)
      assert.equal(math.max(row.armor.net, row.weapon.net), pv:targetWorth(both))
      pv.rulePercentInput:SetText("0")
      pv.rulePercentInput.scripts.OnEnterPressed(pv.rulePercentInput)
      assert.equal("Type a whole percent from 1 to 1000.", pv.ruleStatus:GetText())
      assert.equal(60, ns.posting:matRule().percent)

      pv.filterButtons.all:Click()
      assert.equal(5, #pv.queue:rows())
      assert.is_false(pv.ruleButton:IsShown())
      assert.is_false(pv.ruleEditor:IsShown())
    end)

    it("keeps its counts and what it found when an item's data unloads between switches (#82)", function()
      local env, w, ns = postSetup()
      env.openAuctionHouse()
      local pv = w.postView
      local searches = #env.searches
      assert.equal("All items (3)", pv.filterButtons.all:GetText())
      env.containers[0][4].unknown = true -- Silk Cloth: the client dropped its data
      pv.filterButtons.mats:Click()
      pv.filterButtons.all:Click()
      assert.equal("All items (3)", pv.filterButtons.all:GetText())
      assert.equal("3 items in your bags.", pv.status:GetText())
      assert.equal(searches, #env.searches, "nothing looked up again")

      -- Item loads re-read the bags only for an item the view asked for, once per burst.
      env.containers[0][5] = { itemID = 777, count = 2, name = "Fresh Loot", unknown = true }
      local reads, read = 0, ns.PostingAPI.readBags
      ns.PostingAPI.readBags = function(...) reads = reads + 1 return read(...) end
      pv:refresh()
      reads = 0
      env.fire("ITEM_DATA_LOAD_RESULT", 2589, true)
      env.runTimers()
      assert.equal(0, reads, "not for an item it didn't ask for")
      env.containers[0][5].unknown = nil
      env.fire("ITEM_DATA_LOAD_RESULT", 777, true)
      env.fire("ITEM_DATA_LOAD_RESULT", 777, true)
      env.runTimers()
      assert.equal(1, reads)
      assert.equal("All items (4)", pv.filterButtons.all:GetText())
    end)

    it("posts all of a commodity in one click and moves on as the bags empty", function()
      local env, w = postSetup()
      env.openAuctionHouse()
      env.runTimers()
      w.postView.postButton:Click()
      assert.same({ kind = "commodity", loc = { bag = 0, slot = 1 }, duration = 2, quantity = 40, price = 949 },
        env.posts[1], "both bag stacks in one post")
      assert.equal("Posting...", w.postView.postButton:GetText())
      w.postView.postButton:Click()
      assert.equal(1, #env.posts, "no second post before the game and the bags answer")
      env.containers[0][1], env.containers[0][2] = false, false
      env.runTimers() -- the auction is created
      env.fire("BAG_UPDATE_DELAYED")
      env.runTimers()
      assert.equal("Post next: Silk Cloth, 10 for 20s 0c each", w.postView.postButton:GetText())
      w.postView.postButton:Click()
      assert.same({ kind = "commodity", loc = { bag = 0, slot = 4 }, duration = 3, quantity = 10, price = 2000 },
        env.posts[2], "24 hours without a profile")
      env.containers[0][4] = false
      env.runTimers()
      env.fire("BAG_UPDATE_DELAYED")
      env.runTimers()
      assert.equal("Nothing ready to post", w.postView.postButton:GetText())
      assert.is_false(w.postView.postButton:IsEnabled())
    end)

    it("posts gear one auction per click, and stops at the limit", function()
      local env, w, ns = setup()
      local green = { itemID = 5001, count = 1, name = "Green Blade", item = true }
      env.containers[0] = { green, { itemID = 5001, count = 1, name = "Green Blade", item = true },
        { itemID = 5001, count = 1, name = "Green Blade", item = true } }
      env.listings[5001] = { item = true, { buyoutAmount = 5000, quantity = 1 } }
      ns.prices:importPrices("/1/Horde", env.now, { ["i:5001"] = { value = 5000 } })
      ns.posting:setProfile("i:5001", 2, 3)
      env.openAuctionHouse()
      env.runTimers()
      assert.same({ "Green Blade", "3", "49s 99c", "40s 0c", "Ready: 2 x 1" }, cells(w, 1))
      w.postView.postButton:Click()
      assert.same({ "item", 1 }, { env.posts[1].kind, env.posts[1].quantity })
      env.containers[0][1] = false
      env.runTimers()
      env.fire("BAG_UPDATE_DELAYED")
      env.runTimers()
      assert.equal("Ready: 1", cells(w, 1)[5], "one more to reach the limit of 2")
      w.postView.postButton:Click()
      assert.same({ bag = 0, slot = 2 }, env.posts[2].loc)
      env.containers[0][2] = false
      env.runTimers()
      env.fire("BAG_UPDATE_DELAYED")
      env.runTimers()
      assert.equal("At limit", cells(w, 1)[5])
      assert.equal(2, #env.posts)
    end)

    it("shows the price checks in progress", function()
      local env, w = postSetup()
      env.searchSilent = true
      env.openAuctionHouse()
      assert.equal("Checking prices: 0 of 3 items", w.postView.status:GetText())
      local bar = w.postView.loading.barFrame
      assert.is_true(bar:IsShown())
      assert.same({ 0, 3 }, { bar:GetMinMaxValues() })
      assert.equal("Checking...", cells(w, 1)[5])
      assert.equal("Checking prices...", w.postView.postButton:GetText())
      env.runTimers(10)
      assert.equal("Not checked", cells(w, 1)[5])
      w.postView.rows[1].button:Click()
      assert.equal("Couldn't check the price: no answer from the auction house.", postDetail(w))
    end)

    it("asks for a second click when the game wants the post confirmed", function()
      local env, w = postSetup()
      env.needsConfirmation = true
      env.openAuctionHouse()
      env.runTimers()
      w.postView.postButton:Click()
      assert.equal("Confirm post: Linen Cloth, 40 for 9s 49c each", w.postView.postButton:GetText())
      w.postView.postButton:Click()
      assert.equal("confirm commodity", env.posts[2].kind)
    end)

    it("skips an item for this visit", function()
      local env, w = postSetup()
      env.openAuctionHouse()
      env.runTimers()
      w.postView.skipButton:Click()
      assert.equal("Skipped", cells(w, 1)[5])
      assert.equal("Post next: Silk Cloth, 10 for 20s 0c each", w.postView.postButton:GetText())
      env.CloseAuctionHouse()
      env.openAuctionHouse()
      env.runTimers()
      assert.equal("Ready: 40", cells(w, 1)[5], "a new visit forgets it")
    end)

    it("says how far under the competitor a post goes, and when it can only tie (#163)", function()
      local _, _, ns = postSetup()
      local function text(undercut, price, step)
        local row = { state = "ready", have = 1, plan = { action = "post", undercut = undercut, price = price,
          floor = 1, posts = 1, remainder = 0 } }
        return (ns.PostView.detailText(row, 1, nil, step):match("^[^\n]*"))
      end
      assert.equal("The cheapest other listing is 1s 0c each, the lowest price the auction house takes, so this "
        .. "posts at 1s 0c too.", text(100, 100, 100))
      assert.equal("The cheapest other listing is 1s 50c each, so this posts at 1s 0c, 50c under it.",
        text(150, 100, 100))
      assert.equal("The cheapest other listing is 3s 0c each, so this posts at 2s 0c, a silver under it.",
        text(300, 200, 100))
    end)

    it("shows the floor's math when what you paid counts (#547)", function()
      local _, _, ns = postSetup()
      local row = { state = "skipped", have = 29, paid = 17000, matFloor = nil,
        plan = { action = "skip", reason = "below-floor", price = 16252, floor = 17895, floorBy = "paid" } }
      local text = ns.PostView.detailText(row, nil, 20498, 1)
      assert.matches("below your floor of 1g 78s 95c %(break%-even on what you paid%)", text)
      assert.matches("What you paid: 1g 70s 0c each\n%+ the 5%% auction house cut %(divided by 0.95%)\n"
        .. "= Break%-even: 1g 78s 95c", text)
      assert.matches("Market%-value floor: 1g 63s 99c %(80%% of the 2g 4s 98c market value%)", text)
      assert.matches("Break%-even is higher, so it is your floor%.", text)
      row.paidFrom = "snipe"
      assert.matches("Snipe cost: 1g 70s 0c each", ns.PostView.detailText(row, nil, 20498, 1))
      row.paid = 12000
      assert.matches("The market%-value floor is higher", ns.PostView.detailText(row, nil, 20498, 1))
      assert.is_nil(ns.PostView.detailText(row, 5000, 20498, 1):find("What you paid", 1, true),
        "your own floor: no math")
      row.paid = nil
      assert.is_nil(ns.PostView.detailText(row, nil, 20498, 1):find("What you paid", 1, true), "gathered")
    end)

    it("explains the price and saves a posting profile from the detail panel", function()
      local env, w, ns = postSetup()
      env.openAuctionHouse()
      env.runTimers()
      w.postView.rows[1].button:Click()
      assert.equal("Linen Cloth", w.detailTitle:GetText())
      assert.equal(table.concat({
        "The cheapest other listing is 9s 50c each, so this posts at 9s 49c, 1 copper under it.",
        "Your floor is 8s 0c (80% of the 10s 0c market value).", "", "Posts all 40 in one go.",
      }, "\n"), postDetail(w))

      w.postView.rows[2].button:Click()
      assert.is_true(w.postView.editor:IsShown())
      assert.equal("Post at most", w.postView.limitLabel:GetText())
      assert.equal("", w.postView.limitInput:GetText(), "no limit: everything")
      w.postView.limitInput:SetText("5")
      fake.pick(w.postView.durationDrop, "2 hours")
      w.postView.saveButton:Click()
      assert.equal("Checking auctions", cells(w, 2)[5], "a limit waits for what is already listed (#364)")
      env.runTimers()
      assert.same({ limit = 5, duration = 1 }, ns.posting:profile("i:4306"))
      assert.equal("Ready: 5", cells(w, 2)[5])
      assert.matches("Posts 5 in one go.\nThe other 5 stay in your bags (Post at most 5).", postDetail(w), 1,
        true)
      w.postView.limitInput:SetText("0")
      w.postView.saveButton:Click()
      assert.equal("Post at most must be a whole number of 1 or more, or empty for everything.",
        w.postView.editorStatus:GetText())
      w.postView.limitInput:SetText("")
      w.postView.saveButton:Click()
      assert.same({ duration = 1 }, ns.posting:profile("i:4306"))
      assert.equal("Ready: 10", cells(w, 2)[5])
    end)

    it("sets a floor price per market from the detail panel", function()
      local env, w, ns = postSetup()
      env.openAuctionHouse()
      env.runTimers()
      w.postView.rows[3].button:Click()
      assert.matches("below your floor of 8s 0c", postDetail(w))
      w.postView.floorInput:SetText("4s")
      w.postView.floorButton:Click()
      assert.equal(400, ns.posting:floor("/1/Horde", "i:2592"))
      env.runTimers() -- Post at most 20: the owned list says none are listed yet (#364)
      assert.same({ "Wool Cloth", "3", "4s 99c", "4s 0c", "Ready: 3" }, cells(w, 3))
      w.postView.floorInput:SetText("lots")
      w.postView.floorButton:Click()
      assert.equal("Type a price like 20s or 1g 5s, or leave it empty.", w.postView.editorStatus:GetText())
      w.postView.floorInput:SetText("")
      w.postView.floorButton:Click()
      assert.is_nil(ns.posting:floor("/1/Horde", "i:2592"))
    end)

    it("never draws over another view when a price check or post answers late", function()
      local env, w = postSetup()
      env.searchSilent = true
      env.openAuctionHouse()
      w.postView.rows[1].button:Click()
      w:select("prices")
      local before = postDetail(w)
      env.runTimers(10)
      env.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
      assert.equal(before, postDetail(w))
      assert.is_false(w.postView.editor:IsShown())
    end)

    it("explains a first post against other sellers once the price is known", function()
      local env, w = postSetup()
      env.listings[4306] = { { unitPrice = 2100, quantity = 5 } }
      env.searchSilent = true
      env.openAuctionHouse()
      w.postView.rows[2].button:Click()
      env.searchSilent = false
      env.runTimers(10) -- the silent checks time out
      env.fire("BAG_UPDATE_DELAYED") -- and are tried again
      env.runTimers()
      assert.equal("Ready: 10", cells(w, 2)[5])
      assert.matches("The cheapest other listing is 21s 0c each, so this posts at 20s 99c", postDetail(w))
      assert.equal("", w.postView.limitInput:GetText())
    end)

    it("drops a pending confirmation when the floor changes", function()
      local env, w = postSetup()
      env.needsConfirmation = true
      env.openAuctionHouse()
      env.runTimers()
      w.postView.postButton:Click()
      w.postView.rows[1].button:Click()
      w.postView.floorInput:SetText("10s")
      w.postView.floorButton:Click()
      assert.equal("Floor set to 10s 0c.", w.postView.editorStatus:GetText())
      assert.equal("Below floor", cells(w, 1)[5])
      assert.equal("Post next: Silk Cloth, 10 for 20s 0c each", w.postView.postButton:GetText())
      w.postView.postButton:Click()
      assert.same({ "commodity", 4306 }, { env.posts[2].kind, env.containers[0][env.posts[2].loc.slot].itemID },
        "nothing confirmed below the new floor: the next item posts instead")
    end)

    it("keeps the rest in the bags once the limit is posted", function()
      local env, w, ns = postSetup()
      env.containers[0][2] = { itemID = 2589, count = 5, name = "Linen Cloth" }
      ns.posting:setProfile("i:2589", 20, 2)
      env.openAuctionHouse()
      env.runTimers()
      assert.equal("Ready: 20", cells(w, 1)[5])
      w.postView.postButton:Click()
      env.containers[0][1] = false
      env.runTimers()
      env.fire("BAG_UPDATE_DELAYED")
      env.runTimers()
      assert.equal("At limit", cells(w, 1)[5])
      assert.equal(1, #env.posts)
    end)

    it("posts again under the limit when some of the listed units sell, without reopening (#364)", function()
      local env, w, ns = postSetup()
      env.containers[0][2] = { itemID = 2589, count = 15, name = "Linen Cloth" }
      ns.posting:setProfile("i:2589", 20, 2)
      env.owned = { { id = 3, itemID = 2589, quantity = 5, buyout = 990 } } -- left from an earlier visit
      env.openAuctionHouse()
      env.runTimers()
      assert.equal("Ready: 15", cells(w, 1)[5], "the 5 already listed count toward the 20")
      w.postView.postButton:Click()
      env.containers[0][1], env.containers[0][2] = false, { itemID = 2589, count = 20, name = "Linen Cloth" }
      env.owned[2] = { id = 4, itemID = 2589, quantity = 15, buyout = 949 }
      env.runTimers()
      env.fire("BAG_UPDATE_DELAYED")
      env.runTimers()
      assert.equal("At limit", cells(w, 1)[5])
      env.fire("OWNED_AUCTIONS_UPDATED")
      assert.equal("At limit", cells(w, 1)[5], "the owned list now has the 15")
      -- 8 of the 15 sell while the auction house stays open.
      env.owned[2].quantity = 7
      env.owned[3] = { id = 4, itemID = 2589, quantity = 8, buyout = 7592, status = 1 }
      env.fire("OWNED_AUCTIONS_UPDATED") -- the character tracker asks after the sale notice
      assert.equal("Ready: 8", cells(w, 1)[5])
    end)

    it("holds a limited item until the owned list says what is listed, and asks again if it got lost (#364)",
      function()
      local env, w, ns = postSetup()
      ns.posting:setProfile("i:2589", 20, 2)
      env.owned = { { id = 3, itemID = 2589, quantity = 5, buyout = 990 } }
      local ask = env.C_AuctionHouse.QueryOwnedAuctions
      env.C_AuctionHouse.QueryOwnedAuctions = function() env.ownedQueries = (env.ownedQueries or 0) + 1 end
      env.openAuctionHouse()
      env.runTimers()
      assert.equal("Checking auctions", cells(w, 1)[5])
      w.postView.rows[1].button:Click()
      assert.matches("Checking how many you already have listed", postDetail(w), 1, true)
      assert.equal("Post next: Silk Cloth, 10 for 20s 0c each", w.postView.postButton:GetText(), "not Linen yet")
      assert.equal(1, env.ownedQueries, "the answer is lost")
      env.C_AuctionHouse.QueryOwnedAuctions = ask
      env.runTimers(3)
      assert.equal(2, env.ownedQueries, "asked again")
      assert.equal("Ready: 15", cells(w, 1)[5])
    end)

    it("doesn't count a refused post toward the limit", function()
      local env, w, ns = postSetup()
      ns.posting:setProfile("i:2589", 20, 2)
      env.openAuctionHouse()
      env.runTimers()
      w.postView.postButton:Click()
      assert.equal(20, env.posts[1].quantity)
      env.fire("AUCTION_HOUSE_POST_ERROR")
      env.runTimers()
      assert.equal("Ready: 20", cells(w, 1)[5])
    end)

    it("takes back a post with no answer, and counts it again if it goes up late (#163)", function()
      local env, w, ns = postSetup()
      ns.posting:setProfile("i:2589", 20, 2)
      env.openAuctionHouse()
      env.runTimers()
      env.postSilent = true
      w.postView.postButton:Click()
      assert.equal(20, env.posts[1].quantity)
      env.runTimers(5)
      env.runTimers()
      assert.equal("Ready: 20", cells(w, 1)[5], "the unanswered post doesn't count toward Post at most")
      assert.matches("No answer from the auction house for that post yet", w.postView.message, 1, true)
      env.fire("AUCTION_HOUSE_SHOW_ERROR", 7)
      assert.matches("No answer from the auction house", w.postView.message, 1, true,
        "a later error is not about that post")
      env.fire("AUCTION_HOUSE_AUCTION_CREATED", 1)
      env.runTimers()
      assert.equal("At limit", cells(w, 1)[5], "it went up after all")
    end)

    it("hides the editor on other views and says when nothing can be posted", function()
      local env, w = setup()
      env.openAuctionHouse()
      assert.equal("Nothing in your bags can be posted.", w.postView.status:GetText())
      w:select("prices")
      assert.is_false(w.postPanel:IsShown())
      assert.is_false(w.postView.editor:IsShown())
    end)
  end)
end)

describe("Browse view", function()
  local function browse()
    local env, w, ns = setup()
    env.openAuctionHouse()
    w:select("browse")
    return env, w, ns, w.browseView
  end
  local function results(env)
    env.itemNames = { [1] = "Ridgeback Bracers", [2] = "Battleforge Shoulderpads" }
    env.itemQualities = { [1] = 2, [2] = 2 }
    env.browseResults = {
      { itemKey = { itemID = 1, itemLevel = 28 }, totalQuantity = 3, minPrice = 890 },
      { itemKey = { itemID = 2, itemLevel = 30 }, totalQuantity = 1, minPrice = 1250 },
      { itemKey = { itemID = 3, itemLevel = 30 }, totalQuantity = 2, minPrice = 600 },
    }
  end

  it("is the first Buy entry and takes the detail panel's room", function()
    local _, w, _, view = browse()
    assert.equal("Browse", w.heading:GetText())
    assert.is_true(view.panel:IsShown())
    assert.is_false(w.detailPanel:IsShown())
    assert.is_false(w.placeholder:IsShown())
    w:select("prices")
    assert.is_true(w.detailPanel:IsShown(), "other views get the detail panel back")
    assert.is_false(view.container:IsShown())
  end)

  it("searches with the typed name and levels and lists the results cheapest first", function()
    local env, w, ns, view = browse()
    results(env)
    ns.prices:recordScan(w:market(), env.now,
      { { item = "i:1", name = "Ridgeback Bracers", count = 1, buyout = 1420 } })
    view.searchBox:SetText("bracers")
    view.minLevel:SetText("30")
    view.maxLevel:SetText("21")
    view.searchButton:Click()
    assert.equal("Searching the auction house...", view.status:GetText())
    assert.is_false(view.searchButton:IsEnabled(), "one search at a time")
    env.runTimers()
    local q = env.browses[#env.browses]
    assert.equal("bracers", q.searchString)
    assert.equal(21, q.minLevel)
    assert.equal(30, q.maxLevel)
    assert.equal("Loading item...", view.rows[1][1]:GetText(), "item 3 is cheapest but its name isn't loaded")
    assert.equal("Ridgeback Bracers", view.rows[2][1]:GetText())
    assert.equal("8s 90c", view.rows[2][4]:GetText())
    assert.equal("14s 20c", view.rows[2][5]:GetText())
    assert.equal("63%", view.rows[2][6]:GetText())
    assert.same(ns.BrowseView.TONES.cheap, view.rows[2][6].textColor)
    assert.equal("12s 50c", view.rows[3][4]:GetText())
    assert.equal("-", view.rows[3][6]:GetText(), "no market value, no percent")
    assert.truthy(view.status:GetText():find('^3 items for "bracers", level 21%-30%. Searched'))
    assert.is_true(view.searchButton:IsEnabled())
  end)

  it("makes a complete answer each item's current price everywhere (#410)", function()
    local env, w, ns, view = browse()
    results(env)
    ns.prices:recordScan(w:market(), env.now - 9 * 3600,
      { { item = "i:1", name = "Ridgeback Bracers", count = 1, buyout = 1420 } })
    view.searchButton:Click()
    env.runTimers()
    assert.same({ lowest = 890, quantity = 3, seen = env.now, listed = true }, ns.prices:current(w:market(), "i:1"))
    assert.equal(env.now - 9 * 3600, ns.prices:lastScan(w:market()), "a browse isn't a full scan")
  end)

  it("records a lookup's listings, but not one suffix variant's, and none found as not listed (#410)", function()
    local env, w, ns = browse()
    local key = w:market()
    ns.prices:recordScan(key, env.now - 60, { { item = "i:4", count = 2, buyout = 900 } })
    local variant = { item = "i:4", itemKey = { itemID = 4, itemSuffix = 12 } }
    assert.equal(0, w:sawListings(variant, { { unit = 1, count = 1 } }))
    assert.equal(450, ns.prices:current(key, "i:4").lowest)
    assert.equal(1, w:sawListings({ item = "i:4", itemKey = { itemID = 4 }, commodity = true }, {}))
    assert.same({ quantity = 0, seen = env.now, listed = false }, ns.prices:current(key, "i:4"))
  end)

  it("leaves prices alone when the answer was cut off (#410)", function()
    local env, w, ns, view = browse()
    results(env)
    env.C_AuctionHouse.HasFullBrowseResults = function() return false end
    view.searchButton:Click()
    env.runTimers()
    assert.is_nil(ns.prices:current(w:market(), "i:1"))
  end)

  it("sorts by a clicked header and reverses on a second click", function()
    local env, _, _, view = browse()
    results(env)
    view.searchButton:Click()
    env.runTimers()
    view.headers[1]:Click()
    assert.equal("Battleforge Shoulderpads", view.rows[1][1]:GetText())
    assert.is_true(view.headers[1].arrow:IsShown())
    assert.is_false(view.headers[4].arrow:IsShown())
    view.headers[1]:Click()
    assert.equal("Ridgeback Bracers", view.rows[1][1]:GetText())
    assert.equal("Loading item...", view.rows[3][1]:GetText(), "unknown names stay last")
    assert.same({ 0, 1, 1, 0 }, view.headers[1].arrow.texCoord)
  end)

  it("redraws names once the client loads them", function()
    local env, _, _, view = browse()
    results(env)
    view.searchButton:Click()
    env.runTimers()
    env.itemNames[3] = "Ironforge Chain"
    env.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 3)
    env.runTimers(1)
    assert.equal("Ironforge Chain", view.rows[1][1]:GetText())
  end)

  it("says so when the levels are wrong, the house is busy or the search fails", function()
    local env, _, ns, view = browse()
    view.minLevel:SetText("abc")
    view.searchButton:Click()
    assert.truthy(view.status:GetText():find("whole numbers"))
    view.minLevel:SetText("")
    ns.snipeAPI.browsing = {}
    view.searchButton:Click()
    assert.truthy(view.status:GetText():find("Sniping is checking"))
    ns.snipeAPI.browsing = nil
    view.searchButton:Click()
    env.fire("AUCTION_HOUSE_BROWSE_FAILURE")
    assert.equal("The search failed: the auction house couldn't browse.", view.status:GetText())
  end)

  it("asks for the auction house when it is closed", function()
    local env, w, _, view = browse()
    env.CloseAuctionHouse()
    w.model.mode = "better"
    view:search()
    assert.equal("Open the auction house to search.", view.status:GetText())
  end)

  it("searches a shift-clicked item's name while the box has focus", function()
    local env, _, _, view = browse()
    view.searchBox:SetFocus()
    view:insertLink("|cff1eff00|Hitem:1::::::::20:::::|h[Ridgeback Bracers]|h|r")
    assert.equal("Ridgeback Bracers", env.browses[#env.browses].searchString)
    view:insertLink("|cff1eff00|Hitem:2::::::::20:::::|h[Other]|h|r")
    assert.equal(1, #env.browses, "no focus, no search")
  end)

  it("tells the player when a search hits the page limit", function()
    local env, _, ns, view = browse()
    results(env)
    ns.SnipeAPI.MAX_PAGES = 0
    env.browsePages = { {} }
    view.searchButton:Click()
    env.runTimers()
    ns.SnipeAPI.MAX_PAGES = 10
    assert.truthy(view.status:GetText():find("first ones only"))
  end)
end)

describe("Browse view, after review", function()
  local function browse()
    local env, w, ns = setup()
    env.openAuctionHouse()
    w:select("browse")
    env.itemNames = { [1] = "Ridgeback Bracers", [2] = "Battleforge Shoulderpads" }
    env.browseResults = {
      { itemKey = { itemID = 1, itemLevel = 28 }, totalQuantity = 3, minPrice = 890 },
      { itemKey = { itemID = 2, itemLevel = 30 }, totalQuantity = 1, minPrice = 1250 },
    }
    return env, w, ns, w.browseView
  end

  it("ignores Enter during its own search and shows the results' summary after", function()
    local env, _, _, view = browse()
    view:search()
    view:search()
    assert.equal(1, #env.browses)
    env.runTimers()
    assert.truthy(view.status:GetText():find("^2 items"))
  end)

  it("clears an earlier message when results arrive", function()
    local env, _, ns, view = browse()
    ns.snipeAPI.browsing = {}
    view:search()
    assert.truthy(view.status:GetText():find("Sniping is checking"))
    ns.snipeAPI.browsing = nil
    view:search()
    env.runTimers()
    assert.truthy(view.status:GetText():find("^2 items"))
  end)

  it("keeps the selected item across a redraw and fills in levels as they load", function()
    local env, _, _, view = browse()
    env.GetItemInfo = function(id)
      if env.levels and env.levels[id] then return "x", "link", 2, 30, env.levels[id] end
    end
    view:search()
    env.runTimers()
    view.selected = view.results.rows[1].itemKey
    view:render()
    assert.is_true(view.rows[1].button.selectedTexture:IsShown())
    assert.equal("-", view.rows[1][2]:GetText())
    env.levels = { [1] = 23, [2] = 25 }
    env.fire("GET_ITEM_INFO_RECEIVED", 1)
    env.runTimers(1)
    assert.equal("23", view.rows[1][2]:GetText())
    assert.is_true(view.rows[1].button.selectedTexture:IsShown(), "still selected after the rebuild")
  end)

  it("stops rebuilding when nothing new loads, and forgets results when the house closes", function()
    local env, w, _, view = browse()
    view:search()
    env.runTimers()
    local calls = 0
    local rebuild = view.rebuild
    view.rebuild = function(v) calls = calls + 1; return rebuild(v) end
    for _ = 1, 10 do
      env.fire("GET_ITEM_INFO_RECEIVED", 1)
      env.runTimers(1)
    end
    assert.is_true(calls <= w.browseView.MAX_IDLE_REBUILDS, "gave up after a few rebuilds")
    env.CloseAuctionHouse()
    assert.is_nil(view.results)
  end)
end)

describe("Browse item page", function()
  local function setupItem()
    local env, w, ns = setup()
    env.openAuctionHouse()
    w:select("browse")
    env.guid = "Player-1"
    env.itemNames = { [10] = "Battleforge Shoulderpads", [20] = "Strange Dust" }
    env.browseResults = {
      { itemKey = { itemID = 10, itemLevel = 30 }, totalQuantity = 3, minPrice = 1250 },
      { itemKey = { itemID = 20, itemLevel = 0 }, totalQuantity = 34, minPrice = 98 },
    }
    env.listings[10] = { item = true,
      { auctionID = 7, buyoutAmount = 1500, bidAmount = 1120, minBid = 1180, timeLeft = 2, owners = { "Mirelle" } },
      { auctionID = 5, buyoutAmount = 1250, minBid = 900, timeLeft = 3, owners = { "Grukdar" } },
      { auctionID = 9, buyoutAmount = 1750, minBid = 1200, containsOwnerItem = true },
    }
    env.listings[20] = { { unitPrice = 110, quantity = 20 }, { unitPrice = 98, quantity = 6 },
      { unitPrice = 102, quantity = 8 } }
    local view = w.browseView
    view.searchButton:Click()
    env.runTimers()
    return env, w, ns, view
  end
  local function open(view, env, name)
    for _, cells in ipairs(view.rows) do
      if cells[1]:GetText() == name then cells.button:Click() break end
    end
    env.runTimers()
    return view.item
  end

  it("makes a complete look at an item's auctions its current price (#410)", function()
    local env, w, ns, view = setupItem()
    env.listings[20] = { { unitPrice = 95, quantity = 5 } }
    open(view, env, "Strange Dust")
    assert.same({ lowest = 95, quantity = 5, seen = env.now, listed = true }, ns.prices:current(w:market(), "i:20"))
    ns.prices:recordScan(w:market(), env.now + 1, { { item = "i:99", count = 1, buyout = 1 } })
    env.now = env.now + 5
    open(view, env, "Battleforge Shoulderpads")
    assert.same({ lowest = 1250, quantity = 3, seen = env.now, listed = true }, ns.prices:current(w:market(), "i:10"))
  end)

  it("opens an item's auctions with the buy controls on the detail panel", function()
    local env, w, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    assert.is_false(view.panel:IsShown())
    assert.is_true(item.panel:IsShown())
    assert.is_true(w.detailPanel:IsShown(), "the detail panel comes back for the buy controls")
    assert.equal("Battleforge Shoulderpads", item.nameText:GetText())
    assert.equal("12s 50c", item.itemRows[1][1]:GetText())
    assert.equal("Grukdar", item.itemRows[1][4]:GetText())
    assert.equal("11s 20c", item.itemRows[2][2]:GetText())
    assert.equal("You", item.itemRows[3][4]:GetText())
    assert.same({ 0.6, 0.6, 0.6 }, item.itemRows[3][1].textColor)
    assert.is_true(item.itemControls.buy:IsShown())
    assert.is_false(item.itemControls.buy:IsEnabled(), "nothing selected yet")
    item.backButton:Click()
    assert.is_true(view.panel:IsShown())
    assert.is_false(w.detailPanel:IsShown())
    assert.is_false(item.itemControls.buy:IsShown())
  end)

  it("buys out the selected auction and looks again", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    local searches = #env.searches
    item.itemRows[1].button:Click()
    assert.equal("Buy out for 12s 50c", item.itemControls.buy:GetText())
    assert.is_true(item.itemControls.buy:IsEnabled())
    item.itemControls.buy:Click()
    assert.same({ auctionID = 5, amount = 1250 }, env.bids[1])
    env.runTimers()
    assert.equal("Bought Battleforge Shoulderpads for 12s 50c.", item.messageText:GetText())
    assert.equal(searches + 1, #env.searches, "the auctions are looked up again")
  end)

  it("bids at least the lowest bid, filled in on selection", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.itemRows[2].button:Click()
    local boxes = item.itemControls.boxes
    assert.same({ "", "11", "80" }, { boxes[1]:GetText(), boxes[2]:GetText(), boxes[3]:GetText() })
    boxes[3]:SetText("0")
    item:renderDetail()
    assert.is_false(item.itemControls.bid:IsEnabled(), "under the lowest bid")
    boxes[2]:SetText("12")
    item:renderDetail()
    item.itemControls.bid:Click()
    assert.same({ auctionID = 7, amount = 1200 }, env.bids[1])
    env.runTimers(5)
    assert.truthy(item.messageText:GetText():find("^Bid 12s 0c sent"))
  end)

  it("takes only a bid-placed notice as the bid's answer (#163)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.itemRows[2].button:Click()
    item.itemControls.boxes[2]:SetText("12")
    item:renderDetail()
    env.C_AuctionHouse.PlaceBid = function() end -- the answer comes as a notification
    item.itemControls.bid:Click()
    env.runTimers(0)
    env.fire("AUCTION_HOUSE_SHOW_NOTIFICATION", 4) -- AuctionSold, about another auction
    assert.equal("Bidding...", item.messageText:GetText(), "not this bid's answer")
    env.fire("AUCTION_HOUSE_SHOW_NOTIFICATION", 0) -- BidPlaced
    assert.truthy(item.messageText:GetText():find("^Bid 12s 80c sent"))
  end)

  it("can't buy your own auction", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.itemRows[3].button:Click()
    assert.is_false(item.itemControls.buy:IsEnabled())
    assert.is_false(item.itemControls.bid:IsEnabled())
  end)

  it("buys a quantity of a commodity after a quote and a confirm", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    assert.is_true(item.commodityList:IsShown())
    assert.equal("98c", item.commodityRows[1][1]:GetText())
    assert.equal("14 for 14s 4c", item.commodityRows[2][3]:GetText())
    local c = item.commodityControls
    c.quantity:SetText("20")
    item:quantityChanged() -- the client's OnTextChanged
    assert.is_true(item.commodityRows[3].button.selectedTexture:IsShown())
    assert.equal("6 of 20", item.commodityRows[3][2]:GetText())
    assert.equal("Buy 20 for 20s 64c", c.buy:GetText())
    env.quote = function(_, qty) return 106, qty * 105 + 52 end
    c.buy:Click()
    assert.same({ itemID = 20, quantity = 20 }, env.quoted)
    env.runTimers()
    assert.is_true(c.confirm:IsShown())
    assert.truthy(c.confirmText:GetText():find("The price went up: 20 now cost 21s 52c"))
    assert.equal(0, #env.commodityBuys)
    c.confirm:Click()
    env.runTimers()
    assert.same({ itemID = 20, quantity = 20 }, env.commodityBuys[1])
    assert.equal("Bought 20 Strange Dust for 21s 52c.", item.messageText:GetText())
    assert.is_false(c.confirm:IsShown())
  end)

  it("confirms a quote when more were typed than are for sale (#163)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("5000")
    item:quantityChanged()
    local qty = item.ladder.quantity
    assert.is_true(qty < 5000, "cut to what is listed")
    env.quote = function(_, q) return 100, q * 100 end
    c.buy:Click()
    env.runTimers()
    item.ladder.quantity = qty - 10 -- a Refresh found fewer for sale since the quote
    c.confirm:Click()
    env.runTimers()
    assert.same({ itemID = 20, quantity = qty }, env.commodityBuys[1], "the server's quote still stands")
  end)

  it("says the quote ran out instead of confirming a stale one (#163)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    local left = 30
    env.C_AuctionHouse.GetQuoteDurationRemaining = function() return left end
    env.quote = function(_, q) return 98, q * 98 end
    c.buy:Click()
    env.runTimers()
    left = 0
    c.confirm:Click()
    env.runTimers()
    assert.equal(0, #env.commodityBuys)
    assert.equal(1, env.quoteCancelled)
    assert.truthy(item.messageText:GetText():find("quote ran out", 1, true))
  end)

  it("still confirms on a client that always says no quote time is left (#163)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    env.C_AuctionHouse.GetQuoteDurationRemaining = function() return 0 end
    env.quote = function(_, q) return 98, q * 98 end
    c.buy:Click()
    env.runTimers()
    c.confirm:Click()
    env.runTimers()
    assert.equal(1, #env.commodityBuys)
  end)

  it("starts a commodity at 1, and goes back to 1 after a buy (#125)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    assert.equal("1", c.quantity:GetText())
    assert.truthy(c.buy:GetText():find("^Buy 1 for "))
    assert.is_true(c.buy:IsEnabled())
    env.quote = function(_, qty) return 98, qty * 98 end
    c.buy:Click()
    env.runTimers()
    assert.is_true(c.confirm:IsShown())
    c.confirm:Click()
    env.runTimers()
    assert.same({ itemID = 20, quantity = 1 }, env.commodityBuys[1])
    assert.equal("1", c.quantity:GetText())
  end)

  it("sets the quantity from Max or a clicked row, and cancels a quote", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    env.money = 6 * 98 + 102
    c.max:Click()
    assert.equal("7", c.quantity:GetText())
    item.commodityRows[2].button:Click()
    assert.equal("14", c.quantity:GetText())
    env.money = 100000
    env.fire("PLAYER_MONEY")
    env.quote = function(_, qty) return 100, qty * 100 end
    c.buy:Click()
    env.runTimers()
    c.cancel:Click()
    assert.equal(1, env.quoteCancelled)
    assert.is_false(c.confirm:IsShown())
  end)

  it("closes the item page when the auction house closes", function()
    local env, w, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    env.CloseAuctionHouse()
    assert.is_nil(item.row)
    assert.is_true(view:wide())
    w.model.mode = "better"
    w:select("prices")
    assert.is_false(item.commodityControls.buy:IsShown())
  end)

  describe("Price history tab (#334)", function()
    local function history(env, w, ns)
      local hour = math.floor(env.now / 3600)
      ns.PriceHistoryData = { version = 1, generated = env.now, market = w:market(),
        day0 = math.floor(env.now / 86400) - 29, days = 30, hour0 = hour - 167, hours = 168,
        -- item 10: listed the last 3 hours at 12s 50c, 12s 50c, then 13s, 10 then 8 units; a day point
        -- 2 days ago
        items = { [10] = { string.rep(";", 27) .. "yq,a,3;;;", "4l~yq,a;,8,2;104;" } } }
    end

    it("switches between auctions and price history and keeps the choice", function()
      local env, w, ns, view = setupItem()
      history(env, w, ns)
      local item = open(view, env, "Battleforge Shoulderpads")
      assert.is_true(item.itemList:IsShown())
      assert.is_false(item.history:IsShown())
      item.tabButtons.history:Click()
      assert.is_false(item.itemList:IsShown())
      assert.is_true(item.history:IsShown())
      assert.equal("history", ns.browseSettings.itemTab)
      assert.is_true(item.itemControls.buy:IsShown(), "the buy controls stay")
      item.backButton:Click()
      item = open(view, env, "Strange Dust")
      assert.is_true(item.history:IsShown(), "the tab stays while clicking through items")
      assert.is_false(item.commodityList:IsShown())
      item.tabButtons.auctions:Click()
      assert.is_true(item.commodityList:IsShown())
      assert.equal("auctions", ns.browseSettings.itemTab)
    end)

    it("charts the companion's data and sums it up beside the chart", function()
      local env, w, ns, view = setupItem()
      history(env, w, ns)
      ns.browseSettings.itemTab = "history"
      local item = open(view, env, "Battleforge Shoulderpads")
      assert.equal("Last 30 days", w.detailTitle:GetText())
      local body = w.detailBody:GetText()
      -- Now is the auctions the page just loaded (#525), not the companion's latest point.
      assert.truthy(body:find("Lowest price now: 12s 50c", 1, true), body)
      assert.truthy(body:find("Listed now: 3 (usually 10)", 1, true), body)
      assert.truthy(body:find("Sold a day: about 1 (estimate)", 1, true), body)
      assert.truthy(item.status:GetText():find("from the companion app: one point per day", 1, true))
      assert.truthy(body:find("Select an auction", 1, true), "what the Auctions tab says stays below")
      item.rangeButtons[7]:Click()
      assert.equal(7, ns.browseSettings.historyRange)
      assert.equal("Last 7 days", w.detailTitle:GetText())
      body = w.detailBody:GetText()
      assert.truthy(body:find("Lowest price now: 12s 50c", 1, true), body)
      assert.truthy(body:find("Listed now: 3 (usually 9)", 1, true), body)
      assert.truthy(item.status:GetText():find("one point per hour", 1, true))
      assert.equal("", item.chart.empty:GetText())
      -- A partial look isn't now: the companion's latest point is named for what it is.
      item.complete = false
      item:render()
      body = w.detailBody:GetText()
      assert.truthy(body:find("Lowest price at last update: 13s 0c", 1, true), body)
      assert.truthy(body:find("Listed at last update: 8 (usually 9)", 1, true), body)
    end)

    it("falls back to own scans, and says so when there is nothing", function()
      local env, w, ns, view = setupItem()
      ns.browseSettings.itemTab = "history"
      local item = open(view, env, "Battleforge Shoulderpads")
      assert.equal("No price history for this item yet.", item.chart.empty:GetText())
      assert.truthy(item.status:GetText():find("Scan the auction house", 1, true))
      ns.prices:recordPoints(w:market(), env.now, { ["i:10"] = { value = 1500 } }, "import")
      item:render()
      assert.equal("", item.chart.empty:GetText())
      assert.truthy(w.detailBody:GetText():find("Market value now: 15s 0c", 1, true), w.detailBody:GetText())
      assert.truthy(item.status:GetText():find("From your own scans", 1, true))
      assert.truthy(item.legend:GetText():find("Smoothed market value", 1, true), "own scans have no supply")
    end)

    it("keeps the range's numbers while a bid is typed", function()
      local env, w, ns, view = setupItem()
      history(env, w, ns)
      ns.browseSettings.itemTab = "history"
      local item = open(view, env, "Battleforge Shoulderpads")
      assert.truthy(item.legend:GetText():find("Units listed", 1, true))
      local box = item.itemControls.boxes[1]
      box:SetText("5")
      box:GetScript("OnTextChanged")(box)
      assert.equal("Last 30 days", w.detailTitle:GetText())
    end)

    it("redraws the chart when the pane divider moves", function()
      local env, w, ns, view = setupItem()
      history(env, w, ns)
      ns.browseSettings.itemTab = "history"
      local item = open(view, env, "Battleforge Shoulderpads")
      local layout = item.chart.layout
      item:layoutPanes(400, 300)
      assert.equal(400, item.chart.width)
      assert.equal(layout, item.chart.layout)
      assert.equal(layout, item.chart.drawn[1])
    end)

    it("names a day point by its UTC day, an hour point in local time", function()
      local ns_view = select(3, setupItem()).BrowseItemView
      local item = { env = { date = function(fmt, t)
        -- a player at UTC-6: local time is 6 hours behind
        if fmt:sub(1, 1) == "!" then return os.date(fmt, t) end
        return os.date("!" .. fmt, t - 6 * 3600)
      end } }
      local t = 1764547200 -- 1 Dec 2025 00:00 UTC
      assert.equal("Mon 1 Dec", ns_view.when(item, t, false))
      assert.equal("1 Dec", ns_view.when(item, t, false, true))
      assert.equal("Sun 30 Nov 18:00", ns_view.when(item, t, true))
      assert.equal("Mon 1 Dec 09:00", ns_view.when(item, t + 15 * 3600, true))
    end)
  end)
end)

describe("Browse item page, after review", function()
  local function setupItem()
    local env, w, ns = setup()
    env.openAuctionHouse()
    w:select("browse")
    env.itemNames = { [10] = "Battleforge Shoulderpads", [20] = "Strange Dust" }
    env.browseResults = {
      { itemKey = { itemID = 10, itemLevel = 30 }, totalQuantity = 1, minPrice = 1250 },
      { itemKey = { itemID = 20, itemLevel = 0 }, totalQuantity = 6, minPrice = 98 },
    }
    env.listings[10] = { item = true, { auctionID = 5, buyoutAmount = 1250, minBid = 900, owners = { "Grukdar" } } }
    env.listings[20] = { { unitPrice = 98, quantity = 6 } }
    w.browseView.searchButton:Click()
    env.runTimers()
    return env, w, ns, w.browseView
  end
  local function open(view, env, name)
    for _, cells in ipairs(view.rows) do
      if cells[1]:GetText() == name then cells.button:Click() break end
    end
    env.runTimers()
    return view.item
  end

  it("keeps its buy controls off other views, whatever redraws it", function()
    local env, w, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.itemRows[1].button:Click()
    w:select("disenchant")
    env.fire("PLAYER_MONEY")
    item:load()
    env.runTimers()
    assert.is_false(item.itemControls.buy:IsShown())
    w:select("browse")
    assert.is_true(item.itemControls.buy:IsShown(), "back on Browse, the page is still open")
  end)

  it("frees the buttons when a pending quote is dropped, and never confirms an old quantity", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("3")
    item:quantityChanged()
    env.quote = function(_, qty) return 98, qty * 98 end
    c.buy:Click()
    c.quantity:SetText("1")
    item:quantityChanged()
    env.runTimers()
    assert.is_nil(item.quoted, "the quote for 3 is dropped")
    assert.is_nil(item.busy)
    c.buy:Click()
    item.backButton:Click()
    env.runTimers()
    open(view, env, "Strange Dust")
    assert.is_nil(view.item.busy, "reopening starts free")
  end)

  it("asks for an item's auctions ahead of the background searches (#122)", function()
    local _, _, ns = setupItem()
    local posting = ns.browseAPI:posting()
    local search = posting.search
    local first
    posting.search = function(_, _, _, f) first = f end
    ns.browseAPI:auctions({ itemID = 1, name = "x" }, function() end)
    posting.search = search
    assert.is_true(first)
  end)

  it("says a timed-out commodity buy may have gone through, and reports a late success", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("2")
    item:quantityChanged()
    env.quote = function(_, qty) return 98, qty * 98 end
    c.buy:Click()
    env.runTimers()
    local confirm = env.C_AuctionHouse.ConfirmCommoditiesPurchase
    env.C_AuctionHouse.ConfirmCommoditiesPurchase = function() end
    c.confirm:Click()
    env.runTimers(ns.BrowseAPI.TIMEOUT + 1)
    assert.truthy(item.messageText:GetText():find("may have gone through"))
    env.C_AuctionHouse.ConfirmCommoditiesPurchase = confirm
    env.fire("COMMODITY_PURCHASE_SUCCEEDED")
    assert.truthy(item.messageText:GetText():find("^Bought 2 Strange Dust"))
  end)

  it("drops an open quote when another view shows, so the sniper isn't held up", function()
    local env, w, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    item.commodityControls.quantity:SetText("2")
    item:quantityChanged()
    env.quote = function(_, qty) return 98, qty * 98 end
    item.commodityControls.buy:Click()
    env.runTimers()
    assert.is_true(ns.postingAPI.buying)
    w:select("disenchant")
    assert.is_nil(ns.postingAPI.buying)
    assert.is_nil(ns.browseAPI.commodity)
  end)

  it("drops an open quote when the auction house closes, so buys work after reopening (#161)", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    item.commodityControls.quantity:SetText("20")
    item:quantityChanged()
    env.quote = function(_, qty) return 98, qty * 98 end
    item.commodityControls.buy:Click()
    env.runTimers()
    assert.equal("quoted", ns.browseAPI.commodity.step)
    local cancelled = env.quoteCancelled or 0
    env.CloseAuctionHouse()
    assert.is_nil(ns.browseAPI.commodity)
    assert.is_nil(ns.postingAPI.buying)
    assert.equal(cancelled + 1, env.quoteCancelled, "the client's quote is cancelled too")
    env.openAuctionHouse()
    assert.is_nil(ns.browseAPI:blocked())
    local bids = #env.bids
    ns.snipeAPI:buy(1, 100, function() end)
    assert.equal(bids + 1, #env.bids, "a snipe buy is sent")
  end)

  it("cancels a quote still waiting for its price when the auction house closes (#161)", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    item.commodityControls.quantity:SetText("2")
    item:quantityChanged()
    env.quote = function(_, qty) return 98, qty * 98 end
    item.commodityControls.buy:Click()
    assert.equal("quote", ns.browseAPI.commodity.step)
    local cancelled = env.quoteCancelled or 0
    env.CloseAuctionHouse()
    assert.equal(cancelled + 1, env.quoteCancelled)
    assert.is_nil(ns.browseAPI.commodity)
    assert.is_nil(ns.postingAPI.buying)
  end)

  it("names the price quote when the game blocks it as UNKNOWN(), and frees the buttons (#108)", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("1")
    item:quantityChanged()
    env.blockQuote = { "BetterAH", "UNKNOWN()" }
    c.buy:Click()
    assert.is_true(item.busy, "a price may still come for a while")
    env.runTimers(ns.BrowseAPI.BLOCK_GRACE + 1)
    assert.equal("No price: the game blocked StartCommoditiesPurchase. Click Buy to try again.",
      item.messageText:GetText())
    assert.is_nil(item.busy)
    assert.is_nil(ns.browseAPI.commodity)
    assert.is_nil(ns.postingAPI.buying)
    env.blockQuote = nil
    env.quote = function(_, qty) return 98, qty * 98 end
    c.buy:Click()
    env.runTimers()
    assert.is_true(c.confirm:IsShown(), "a second try works")
  end)

  it("calls StartCommoditiesPurchase directly, so its errors are not swallowed (#108)", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    item.commodityControls.quantity:SetText("1")
    item:quantityChanged()
    env.C_AuctionHouse.StartCommoditiesPurchase = function() error("boom") end
    assert.has_error(function() item.commodityControls.buy:Click() end)
    env.runTimers(ns.BrowseAPI.TIMEOUT + 1)
    assert.truthy(item.messageText:GetText():find("the price request failed", 1, true))
    assert.is_nil(item.busy)
  end)

  it("does not count a bid whose call threw as placed", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.itemRows[1].button:Click()
    assert.is_true(item.itemControls.bid:IsEnabled(), "the lowest bid is filled in")
    env.C_AuctionHouse.PlaceBid = function() error("boom") end
    assert.has_error(function() item.itemControls.bid:Click() end)
    env.runTimers(ns.BrowseAPI.BID_SETTLE + 1)
    assert.is_nil(ns.browseAPI.placing)
    assert.is_nil(ns.browseAPI.bidding)
    assert.truthy(item.messageText:GetText():find("^Bid not placed"))
  end)

  it("still shows a price that comes after a block (#112)", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("2")
    item:quantityChanged()
    local start = env.C_AuctionHouse.StartCommoditiesPurchase
    env.C_AuctionHouse.StartCommoditiesPurchase = function(itemID, quantity)
      env.fire("ADDON_ACTION_BLOCKED", "BetterAH", "UNKNOWN()")
      return start(itemID, quantity)
    end
    env.quote = function(_, qty) return 98, qty * 98 end
    c.buy:Click()
    env.runTimers()
    assert.is_true(c.confirm:IsShown(), "the price came: Confirm is offered")
    env.runTimers(ns.BrowseAPI.BLOCK_GRACE + 1)
    assert.is_true(c.confirm:IsShown(), "the block doesn't undo the quote")
  end)

  it("sends the purchase before redrawing, so the clicked button is still as clicked (#120)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("1")
    item:quantityChanged()
    local start, seen = env.C_AuctionHouse.StartCommoditiesPurchase, nil
    env.C_AuctionHouse.StartCommoditiesPurchase = function(...)
      seen = { enabled = c.buy:IsEnabled(), message = item.messageText:GetText() }
      return start(...)
    end
    env.quote = function(_, qty) return 98, qty * 98 end
    c.buy:Click()
    assert.is_true(seen.enabled, "Buy is still enabled when the game is asked")
    assert.are_not.equal("Asking for the price...", seen.message, "nothing redrawn yet")
    assert.equal("Asking for the price...", item.messageText:GetText(), "drawn right after")
    assert.is_false(c.buy:IsEnabled())
    local item2 = open(view, env, "Battleforge Shoulderpads")
    item2.itemRows[1].button:Click()
    local placeBid, bidSeen = env.C_AuctionHouse.PlaceBid, nil
    env.C_AuctionHouse.PlaceBid = function(...)
      bidSeen = item2.itemControls.buy:IsEnabled()
      return placeBid(...)
    end
    item2.itemControls.buy:Click()
    assert.is_true(bidSeen, "Buy out is still enabled when PlaceBid runs")
  end)

  it("asks for the price on Enter in the quantity box (#120)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("2")
    item:quantityChanged()
    env.quote = function(_, qty) return 98, qty * 98 end
    c.quantity.scripts.OnEnterPressed(c.quantity)
    env.runTimers()
    assert.is_true(c.confirm:IsShown())
    local asked = 0
    local start = env.C_AuctionHouse.StartCommoditiesPurchase
    env.C_AuctionHouse.StartCommoditiesPurchase = function(...) asked = asked + 1 return start(...) end
    c.quantity.scripts.OnEnterPressed(c.quantity)
    assert.equal(0, asked, "Enter doesn't ask again over a quote that is showing")
  end)

  it("ignores another addon's block while a quote is asked for (#108)", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Strange Dust")
    item.commodityControls.quantity:SetText("1")
    item:quantityChanged()
    env.blockQuote = { "OtherAddon", "Foo()" }
    item.commodityControls.buy:Click()
    assert.is_true(item.busy, "still waiting for the quote")
  end)

  -- #162: a buy's answer can come after the page has moved on. It is booked for the item that was bought.
  local function booked(ns)
    local out = {}
    for _, e in ipairs(ns.ledger.store.entries) do
      if e.k == "buy" then out[#out + 1] = { item = e.item, name = e.name, n = e.n, c = e.c, src = e.src } end
    end
    return out
  end

  it("books a buyout answered after leaving the item page (#162)", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.itemRows[1].button:Click()
    local placeBid = env.C_AuctionHouse.PlaceBid
    env.C_AuctionHouse.PlaceBid = function(id, amount) env.bids[#env.bids + 1] = { auctionID = id, amount = amount } end
    item.itemControls.buy:Click()
    item.backButton:Click()
    assert.is_nil(item.row, "the page is closed before the answer")
    env.C_AuctionHouse.PlaceBid = placeBid
    env.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 5)
    env.runTimers()
    assert.same({ { item = 10, name = "Battleforge Shoulderpads", n = 1, c = 1250, src = "Browse" } }, booked(ns))
    assert.is_truthy(ns.purchases:paid("i:10"), "You paid is recorded")
    assert.is_nil(item.row, "the closed page stays closed")
  end)

  it("books a late buyout success without touching the page's next buy (#162)", function()
    local env, _, ns, view = setupItem()
    env.listings[10][2] = { auctionID = 6, buyoutAmount = 1300, minBid = 900, owners = { "Grukdar" } }
    local item = open(view, env, "Battleforge Shoulderpads")
    item.itemRows[1].button:Click()
    local placeBid = env.C_AuctionHouse.PlaceBid
    env.C_AuctionHouse.PlaceBid = function(id, amount) env.bids[#env.bids + 1] = { auctionID = id, amount = amount } end
    item.itemControls.buy:Click()
    env.runTimers(10)
    assert.truthy(item.messageText:GetText():find("No answer", 1, true))
    item.itemRows[2].button:Click()
    item.itemControls.buy:Click()
    assert.is_true(item.busy, "the second buy waits")
    env.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 5)
    assert.is_true(item.busy, "the late answer to the first buy doesn't free the buttons")
    assert.equal(1, #booked(ns), "but it is booked")
    env.C_AuctionHouse.PlaceBid = placeBid
  end)

  it("books a late commodity success under the item bought, not the one open now (#162)", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    local c = item.commodityControls
    c.quantity:SetText("2")
    item:quantityChanged()
    env.quote = function(_, qty) return 98, qty * 98 end
    c.buy:Click()
    env.runTimers()
    local confirm = env.C_AuctionHouse.ConfirmCommoditiesPurchase
    env.C_AuctionHouse.ConfirmCommoditiesPurchase = function() end
    c.confirm:Click()
    env.runTimers(ns.BrowseAPI.TIMEOUT + 1)
    env.C_AuctionHouse.ConfirmCommoditiesPurchase = confirm
    item = open(view, env, "Battleforge Shoulderpads")
    assert.equal(10, item.row.itemID)
    env.fire("COMMODITY_PURCHASE_SUCCEEDED")
    env.runTimers()
    assert.same({ { item = 20, name = "Strange Dust", n = 2, c = 196, src = "Browse" } }, booked(ns))
    assert.is_truthy(ns.purchases:paid("i:20"))
    assert.is_nil(ns.purchases:paid("i:10"), "nothing booked for the item open now")
    assert.is_nil((item.messageText:GetText() or ""):find("Bought", 1, true),
      "the other item's page doesn't say it was bought")
  end)
end)

describe("My auctions view (#123)", function()
  local DUST, PADS, BAR, SHARD = 11176, 7000, 12359, 14344
  local function owned(env)
    env.owned = {
      { id = 101, itemID = DUST, quantity = 20, buyout = 185, timeLeftSeconds = 86400, cost = 18,
        link = "|cffffffff|Hitem:11176::::::::60:::::|h[Arcane Dust]|h|r" },
      { id = 102, itemID = PADS, quantity = 1, buyout = 1500, timeLeftSeconds = 7000, cost = 42,
        link = "|cff1eff00|Hitem:7000::::::::60:::::|h[Battleforge Shoulderpads]|h|r" },
      { id = 103, itemID = BAR, quantity = 20, buyout = 3800, timeLeftSeconds = 86400, cost = 30,
        link = "|cffffffff|Hitem:12359::::::::60:::::|h[Thorium Bar]|h|r" },
      { id = 104, itemID = SHARD, quantity = 2, buyout = 11000, status = 1, timeLeftSeconds = 2700,
        link = "|cff0070dd|Hitem:14344::::::::60:::::|h[Large Brilliant Shard]|h|r" },
    }
    env.listings[DUST] = { { unitPrice = 179, quantity = 100 }, { unitPrice = 185, quantity = 20, numOwnerItems = 20 } }
    env.listings[PADS] = { item = true, { buyoutAmount = 1250, quantity = 1 },
      { buyoutAmount = 1500, quantity = 1, containsOwnerItem = true } }
    env.listings[BAR] = { { unitPrice = 3800, quantity = 20, numOwnerItems = 20 }, { unitPrice = 4000, quantity = 5 } }
  end

  local function open(opts)
    local env, w, ns = setup(opts)
    owned(env)
    env.openAuctionHouse()
    env.runTimers()
    sidebarButton(w, "auctions"):Click()
    env.runTimers()
    return env, w, ns, w.myAuctionsView
  end

  local function statusOf(v, name)
    for _, cells in ipairs(v.rows) do
      if (cells[1]:GetText() or ""):find(name, 1, true) then return cells[6]:GetText() end
    end
  end

  it("is called My auctions in the sidebar, under Sell", function()
    local _, w = setup()
    assert.equal("My auctions", w.model:label("auctions"))
    assert.is_nil(w.model:label("cancel"))
  end)

  it("lists every auction, checks each item's price once, and marks the undercut ones", function()
    local env, w, _, v = open()
    assert.is_true(w.myAuctionsPanel:IsShown())
    assert.equal(3, #env.searches, "one search per item up for sale; the sold one isn't looked up")
    assert.matches("Undercut by 6c", statusOf(v, "Arcane Dust"))
    assert.matches("Undercut by 2s 50c", statusOf(v, "Battleforge Shoulderpads"))
    assert.matches("Lowest", statusOf(v, "Thorium Bar"))
    assert.matches("Sold, gold in 45 min", statusOf(v, "Large Brilliant Shard"))
    assert.matches("Arcane Dust", v.rows[1][1]:GetText(), "undercut auctions come first")
    assert.matches("Large Brilliant Shard", v.rows[4][1]:GetText(), "sold ones last")
    assert.equal("All 4", v.filterButtons.all:GetText())
    assert.equal("Undercut 2", v.filterButtons.undercut:GetText())
    assert.matches("My auctions.*2", sidebarButton(w, "auctions"):GetText(), "the sidebar counts undercut auctions")
    assert.matches("3 auctions · listed for", v.footer:GetText())
    assert.matches("· 1 sold, you get 1g 4s$", v.footer:GetText(), "11000 sold, 10450 after the cut")
    assert.matches("Prices checked", v.status:GetText())
    assert.matches("Undercut: 2%. Cancelling them all loses 60c in deposits", w.detailBody:GetText())
  end)

  it("ends a running price check on close without redrawing per answer (#436)", function()
    local env, w = setup()
    owned(env)
    env.searchSilent = true
    env.openAuctionHouse()
    env.runTimers()
    sidebarButton(w, "auctions"):Click()
    local v = w.myAuctionsView
    assert.is_not_nil(v.checking)
    local render, draws = v.render, 0
    v.render = function(...) draws = draws + 1; return render(...) end
    env.CloseAuctionHouse()
    env.runTimers()
    assert.is_nil(v.checking)
    assert.is_true(draws <= 1, "redrawn " .. draws .. " times on close")
  end)

  it("filters to the undercut auctions", function()
    local _, _, _, v = open()
    v.filterButtons.undercut:Click()
    assert.matches("Arcane Dust", v.rows[1][1]:GetText())
    assert.matches("Battleforge", v.rows[2][1]:GetText())
    assert.is_false(v.rows[3].button:IsShown())
  end)

  it("explains a selected auction and cancels it in the click, then moves to the next undercut", function()
    local env, w, _, v = open()
    v.rows[1].button:Click()
    assert.matches("Arcane Dust", w.detailTitle:GetText())
    local body = w.detailBody:GetText()
    assert.matches("Your price: 1s 85c each %(37s 0c%)", body)
    assert.matches("Lowest that isn't yours: 1s 79c", body)
    assert.matches("Cheaper than yours: 100 units", body)
    assert.matches("Deposit you lose: 18c", body)
    assert.matches("comes back by mail", body)
    assert.is_true(v.cancelButton:IsShown())
    v.cancelButton:Click()
    assert.same({ 101 }, env.cancels, "cancelled inside the click")
    assert.matches("Battleforge", w.detailTitle:GetText(), "the next undercut is selected for the next click")
    v.cancelButton:Click()
    assert.same({ 101, 102 }, env.cancels)
    env.runTimers()
    assert.matches("Cancelled Battleforge Shoulderpads%. It comes back by mail", v.note:GetText())
    assert.equal("All 2", v.filterButtons.all:GetText(), "the list is read again after the cancels")
    assert.is_false(v.nextButton:IsEnabled())
  end)

  it("cancels the next undercut from the detail panel's button, one per click", function()
    local env, _, _, v = open()
    assert.equal("Cancel next undercut (2 left)", v.nextButton:GetText())
    v.nextButton:Click()
    assert.same({ 101 }, env.cancels)
    assert.equal("Cancel next undercut (1 left)", v.nextButton:GetText())
    v.nextButton:Click()
    v.nextButton:Click()
    assert.same({ 101, 102 }, env.cancels, "nothing more to cancel")
  end)

  it("doesn't offer to cancel a sold auction", function()
    local env, _, _, v = open()
    v.rows[4].button:Click()
    assert.is_false(v.cancelButton:IsEnabled())
    v.cancelButton:Click()
    assert.same({}, env.cancels)
  end)

  it("waits for the auctions list when a cancel gets no answer, then lets it be tried again (#163)", function()
    local env, _, _, v = open()
    env.cancelSilent = true
    local query = env.C_AuctionHouse.QueryOwnedAuctions
    env.C_AuctionHouse.QueryOwnedAuctions = function() end -- the list comes later
    v.rows[1].button:Click()
    v.cancelButton:Click()
    env.runTimers(10)
    assert.matches("No answer yet about cancelling Arcane Dust", v.note:GetText(), 1, true)
    v.rows[1].button:Click()
    assert.is_false(v.cancelButton:IsEnabled(), "never sent twice while it may still go through")
    v.cancelButton:Click()
    assert.same({ 101 }, env.cancels)
    query() -- the list the timeout asked for still has it
    env.runTimers()
    assert.matches("The auction house didn't cancel Arcane Dust. You can try again.", v.note:GetText(), 1, true)
    v.rows[1].button:Click()
    assert.is_true(v.cancelButton:IsEnabled())
  end)

  it("counts a slow cancel as done once the auctions list no longer has it (#163)", function()
    local env, _, _, v = open()
    env.cancelSilent = true
    v.rows[1].button:Click()
    v.cancelButton:Click()
    table.remove(env.owned, 1) -- the server cancelled it, but never said so
    env.runTimers(10)
    env.runTimers()
    assert.matches("Cancelled 20 Arcane Dust. It comes back by mail", v.note:GetText(), 1, true)
  end)

  it("counts a late answer to a cancel (#163)", function()
    local env, _, ns, v = open()
    env.cancelSilent = true
    env.C_AuctionHouse.QueryOwnedAuctions = function() end -- the list is slow too
    v.rows[1].button:Click()
    v.cancelButton:Click()
    env.runTimers(10)
    assert.matches("No answer yet", v.note:GetText(), 1, true)
    env.fire("AUCTION_CANCELED", 101)
    assert.matches("Cancelled 20 Arcane Dust", v.note:GetText(), 1, true)
    assert.is_nil(ns.myAuctionsAPI.late[101])
  end)

  it("starts afresh on the next visit", function()
    local env, _, _, v = open()
    env.CloseAuctionHouse()
    assert.is_nil(v.visit)
    assert.is_false(v.cancelButton:IsShown())
    env.searches = {}
    env.openAuctionHouse()
    env.runTimers()
    env.runTimers()
    assert.equal(3, #env.searches, "prices are checked again")
  end)
end)

describe("My auctions view, after review (#123)", function()
  local DUST, CINCH = 11176, 9800
  local function setupOwned(opts)
    local env, w, ns = setup(opts)
    env.owned = {
      { id = 101, itemID = DUST, quantity = 20, buyout = 185, timeLeftSeconds = 86400 },
      { id = 102, itemID = CINCH, quantity = 1, buyout = 2200, timeLeftSeconds = 86400,
        itemKey = { itemID = CINCH, itemLevel = 0, itemSuffix = 1017 } },
    }
    env.listings[DUST] = { { unitPrice = 179, quantity = 100 }, { unitPrice = 181, quantity = 50 } }
    env.listings[CINCH] = { item = true, { buyoutAmount = 1900, quantity = 1 }, { buyoutAmount = 2000, quantity = 1 },
      { buyoutAmount = 2100, quantity = 1 } }
    return env, w, ns
  end

  it("counts a commodity's check toward market value, but not a random-suffix variant's", function()
    local env, w, ns = setupOwned()
    env.now = 1000000
    env.openAuctionHouse()
    env.runTimers()
    w:select("auctions")
    env.runTimers()
    local key = ns.AuctionAPI.currentMarket(env)
    assert.is_not_nil(ns.prices:marketValue(key, "i:" .. DUST, env.now))
    assert.is_nil(ns.prices:marketValue(key, "i:" .. CINCH, env.now), "one suffix doesn't price the whole item")
  end)

  it("takes back checks still waiting when you leave, and finishes them when you come back", function()
    local env, w = setupOwned()
    env.openAuctionHouse()
    env.runTimers()
    w:select("auctions")
    assert.equal(1, #env.searches, "the first check is running")
    w:select("post")
    env.runTimers()
    local searched = #env.searches
    w:select("auctions")
    env.runTimers()
    assert.equal(searched + 1, #env.searches, "only the item not checked yet is looked up")
    local v = w.myAuctionsView
    assert.matches("Prices checked", v.status:GetText())
  end)

  it("clears the sidebar count when the auction house closes", function()
    local env, w = setupOwned()
    env.openAuctionHouse()
    env.runTimers()
    w:select("auctions")
    env.runTimers()
    assert.matches("My auctions.*2", w.buttons.auctions:GetText())
    env.CloseAuctionHouse()
    assert.equal("My auctions", w.buttons.auctions:GetText())
  end)

  it("doesn't take another auction's cancel answer for ours", function()
    local env, w, ns = setupOwned()
    env.openAuctionHouse()
    env.runTimers()
    local done
    env.cancelSilent = true
    assert.is_true(ns.myAuctionsAPI:cancel(101, function(ok) done = ok end))
    env.fire("AUCTION_CANCELED", 555)
    assert.is_nil(done, "an id that isn't ours finishes nothing")
    env.fire("AUCTION_CANCELED", 101)
    assert.is_true(done)
    assert.is_not_nil(w)
  end)

  it("leaves asking for the auction list to the character tracker when it is installed", function()
    local env, w = setupOwned({ tracker = true })
    env.openAuctionHouse()
    env.runTimers()
    w:select("auctions")
    env.runTimers()
    assert.equal(1, env.ownedQueries, "one query on opening, from the tracker")
    w.myAuctionsView.rows[1].button:Click()
    w.myAuctionsView.cancelButton:Click()
    env.runTimers()
    assert.equal(2, env.ownedQueries, "one more after the cancel")
  end)
end)

describe("My auctions view, in-game fixes (#123)", function()
  local ESSENCE, SOUL = 11175, 11083
  local function open()
    local env, w, ns = setup()
    env.itemNames = { [SOUL] = "Soul Dust" }
    env.itemQualities = { [SOUL] = 1 }
    -- As Forever lists a partly sold commodity auction: the rest and each sale share one auction id, and a
    -- sale's buyoutAmount is the whole sale.
    env.owned = {
      { id = 7, itemID = ESSENCE, quantity = 54, buyout = 1444, timeLeftSeconds = 25200,
        link = "|cff1eff00|Hitem:11175|h[Greater Astral Essence]|h|r" },
      { id = 7, itemID = ESSENCE, quantity = 2, buyout = 2888, status = 1, timeLeftSeconds = 1860,
        link = "|cff1eff00|Hitem:11175|h[Greater Astral Essence]|h|r" },
      { id = 9, itemID = SOUL, quantity = 2, buyout = 830, status = 1, timeLeftSeconds = 1860 },
    }
    env.listings[ESSENCE] = { { unitPrice = 1444, quantity = 60, numOwnerItems = 54 } }
    env.openAuctionHouse()
    env.runTimers()
    w:select("auctions")
    env.runTimers()
    return env, w, ns, w.myAuctionsView
  end

  local function rowFor(v, qty)
    for _, cells in ipairs(v.rows) do
      if cells[2]:GetText() == tostring(qty) then return cells end
    end
  end

  it("names an auction without a link from the auction house's item info, in its quality colour", function()
    local _, _, _, v = open()
    assert.equal("|cffffffffSoul Dust|r", v.rows[3][1]:GetText(), "sold rows sort by name; it has no link")
  end)

  it("selects one row when a sale shares its auction id with the rest of the auction", function()
    local _, w, _, v = open()
    rowFor(v, 54).button:Click()
    local selected = 0
    for _, cells in ipairs(v.rows) do
      if cells.button.selectedTexture:IsShown() then selected = selected + 1 end
    end
    assert.equal(1, selected)
    assert.matches("54 units", w.detailBody:GetText())
  end)

  it("reads a sale's buyout as the whole sale", function()
    local _, w, _, v = open()
    local sale = v.rows[2]
    assert.matches("Greater Astral Essence", sale[1]:GetText())
    assert.equal("14s 44c", sale[3]:GetText(), "the price per unit, like the other rows")
    sale.button:Click()
    assert.matches("You get 27s 43c after the 5%% cut", w.detailBody:GetText())
  end)

  it("keeps the active part selected when a new sale of it is listed first", function()
    local env, w, _, v = open()
    rowFor(v, 54).button:Click()
    table.insert(env.owned, 1, { id = 7, itemID = ESSENCE, quantity = 3, buyout = 4332, status = 1,
      timeLeftSeconds = 3600 })
    env.owned[2].quantity = 51
    env.fire("OWNED_AUCTIONS_UPDATED")
    assert.matches("51 units · 7 h left", w.detailBody:GetText())
    assert.is_true(v.cancelButton:IsEnabled())
  end)

  it("names an item once the client loads it, asking only once", function()
    local env, _, _, v = open()
    local asked = 0
    env.C_Item.RequestLoadItemDataByID = function(id)
      asked = asked + 1
      env.C_Timer.After(0, function() env.fire("GET_ITEM_INFO_RECEIVED", id, false) end)
    end
    env.owned[#env.owned + 1] = { id = 12, itemID = 99999, quantity = 1, buyout = 100, status = 1 }
    env.fire("OWNED_AUCTIONS_UPDATED")
    env.runTimers()
    env.runTimers()
    assert.equal(1, asked, "an item that never loads isn't asked for again and again")
    env.itemNames[99999] = "Mystery Dust"
    env.fire("OWNED_AUCTIONS_UPDATED")
    local names = {}
    for _, cells in ipairs(v.rows) do names[#names + 1] = cells[1]:GetText() or "" end
    assert.matches("Mystery Dust", table.concat(names, ","))
  end)

  it("says a cancel that costs nothing loses nothing", function()
    local _, w, _, v = open()
    rowFor(v, 54).button:Click()
    assert.matches("Deposit you lose: nothing", w.detailBody:GetText())
  end)
end)

describe("Browse search history", function()
  local function browse(settings)
    local env, w, ns = setup()
    if settings then ns.browseSettings = settings end
    env.openAuctionHouse()
    w:select("browse")
    env.itemNames = { [1] = "Ridgeback Bracers" }
    env.browseResults = { { itemKey = { itemID = 1, itemLevel = 28 }, totalQuantity = 3, minPrice = 890 } }
    return env, w, ns, w.browseView
  end
  local function run(env, view, text, lo, hi)
    view.searchBox:SetText(text)
    view.minLevel:SetText(lo or "")
    view.maxLevel:SetText(hi or "")
    view.searchButton:Click()
    env.runTimers()
  end

  it("lists searches that ran in the panel right of the results, newest first", function()
    local env, _, ns, view = browse()
    local h = view.history
    assert.is_true(h.panel:IsShown())
    assert.is_true(h.empty:IsShown(), "nothing searched yet")
    run(env, view, "bracers", "30", "21")
    run(env, view, "")
    run(env, view, "linen")
    local _, recent = ns.searchHistory:list()
    assert.equal(2, #recent, "the blank search isn't kept")
    assert.is_false(h.empty:IsShown())
    assert.equal("RECENT", h.lines[1].heading:GetText())
    assert.equal("linen", h.lines[2].name:GetText())
    assert.equal("bracers", h.lines[3].name:GetText())
    assert.equal("level 21-30", h.lines[3].detail:GetText())
    assert.equal("now", h.lines[3].age:GetText())
    assert.is_false(h.lines[4]:IsShown())
  end)

  it("does not remember a search that failed", function()
    local env, _, ns, view = browse()
    env.browseSilent = true
    run(env, view, "linen")
    env.runTimers()
    local _, recent = ns.searchHistory:list()
    assert.equal(0, #recent)
  end)

  it("searches again with a click, filling the search row", function()
    local env, _, _, view = browse()
    run(env, view, "bracers", "21", "30")
    run(env, view, "linen")
    local h = view.history
    local before = #env.browses
    h.lines[1]:Click() -- the heading does nothing
    assert.equal(before, #env.browses)
    h.lines[3]:Click()
    assert.equal("bracers", view.searchBox:GetText())
    assert.equal("21", view.minLevel:GetText())
    assert.equal("30", view.maxLevel:GetText())
    env.runTimers()
    assert.equal(before + 1, #env.browses)
    local q = env.browses[#env.browses]
    assert.equal("bracers", q.searchString)
    assert.equal(21, q.minLevel)
    assert.equal(30, q.maxLevel)
    assert.equal("bracers", h.lines[2].name:GetText(), "moved to the top")
  end)

  it("leaves the search row alone while a search is running", function()
    local env, _, _, view = browse()
    run(env, view, "bracers", "21", "30")
    view.searchBox:SetText("linen")
    view.minLevel:SetText("")
    view.maxLevel:SetText("")
    view.searchButton:Click()
    local h = view.history
    h.lines[2]:Click()
    assert.equal("linen", view.searchBox:GetText())
    assert.equal("Wait for this search to finish.", h.foot:GetText())
    env.runTimers()
    assert.equal("linen", env.browses[#env.browses].searchString)
  end)

  it("pins, unpins and removes entries, and clears only the recent ones", function()
    local env, _, ns, view = browse()
    run(env, view, "a")
    run(env, view, "b")
    local h = view.history
    h.lines[3].star:Click() -- pin "a"
    assert.equal("PINNED", h.lines[1].heading:GetText())
    assert.equal("a", h.lines[2].name:GetText())
    assert.equal("", h.lines[2].age:GetText(), "pinned searches show no age")
    assert.equal("RECENT", h.lines[3].heading:GetText())
    assert.equal("b", h.lines[4].name:GetText())
    h.clearButton:Click()
    assert.equal("a", h.lines[2].name:GetText())
    assert.is_false(h.lines[3]:IsShown())
    assert.is_false(h.clearButton:IsShown(), "nothing left to clear")
    h.lines[2].star:Click() -- unpin
    assert.equal("RECENT", h.lines[1].heading:GetText())
    h.lines[2].remove:Click()
    assert.is_true(h.empty:IsShown())
    local pinned, recent = ns.searchHistory:list()
    assert.equal(0, #pinned + #recent)
  end)

  it("scrolls a long history with the wheel", function()
    local env, _, _, view = browse()
    for i = 1, 15 do run(env, view, "s" .. i) end
    local h = view.history
    local lines = #h.lines
    assert.is_true(lines < 16)
    h.panel.scripts.OnMouseWheel(h.panel, -50)
    assert.equal(16 - lines, h.offset, "stops at the end")
    assert.equal("s1", h.lines[lines].name:GetText())
    h.panel.scripts.OnMouseWheel(h.panel, 50)
    assert.equal(0, h.offset)
  end)

  it("gives way to an item's page and comes back with the results", function()
    local env, _, _, view = browse()
    run(env, view, "bracers")
    view.rows[1].button:Click()
    assert.is_false(view.history.panel:IsShown())
    assert.is_false(view.divider:IsShown())
    view:closeItem()
    assert.is_true(view.history.panel:IsShown())
    assert.is_true(view.divider:IsShown())
  end)

  describe("divider", function()
    it("starts at the saved width, and lays the results out for the room left", function()
      local _, _, ns, view = browse({ historyWidth = 270 })
      assert.equal(270, view.historyWidth)
      assert.equal(ns.BrowseView.WIDTH - ns.BrowseView.DIVIDER - 270, view.panel:GetWidth())
      local name = view.rows[1][1]
      assert.equal(view.columns[1][3], name.width)
      assert.equal(view.listWidth - 22 - 4, view.columns[6][2] + view.columns[6][3])
    end)

    it("turns cursor movement into window units at any UI and window scale", function()
      local env, w, _, view = browse({})
      env.uiScale = 0.75
      w.frame:SetScale(1.2)
      local start = view.historyWidth
      local d = view.divider
      env.cursorX, env.mouseDown = 600, true
      d.scripts.OnMouseDown(d, "LeftButton")
      env.cursorX = 600 - 9 -- 9 screen px = 12 UI units = 10 px of the scaled window
      d.scripts.OnUpdate(d, 0.01)
      assert.equal(start + 10, view.historyWidth)
      env.mouseDown = false
      d.scripts.OnUpdate(d, 0.01) -- released where the divider didn't hear it
      assert.is_nil(view.dragging)
    end)

    it("keeps the status line inside the results when the history widens", function()
      local env, _, _, view = browse({})
      run(env, view, "bracers")
      local d = view.divider
      env.uiScale = 1
      env.cursorX, env.mouseDown = 500, true
      d.scripts.OnMouseDown(d, "LeftButton")
      env.cursorX = 400
      d.scripts.OnUpdate(d, 0.01)
      assert.is_true(view.status.width <= view.listWidth - 8)
    end)

    it("drags wider and narrower within limits, saves on release, and resets on double-click", function()
      local env, w, ns, view = browse({})
      local settings = ns.browseSettings
      local d = view.divider
      local start = view.historyWidth
      env.uiScale = 1 -- cursor pixels are window units (the window is at scale 1)
      w.frame:SetScale(1)
      env.cursorX, env.mouseDown = 500, true
      d.scripts.OnMouseDown(d, "LeftButton")
      env.cursorX = 485 -- 15 px left: the history gets wider
      d.scripts.OnUpdate(d, 0.01)
      assert.equal(start + 15, view.historyWidth)
      env.cursorX = 0
      d.scripts.OnUpdate(d, 0.01)
      assert.equal(ns.Browse.HISTORY_MAX, view.historyWidth, "no wider than the filter row allows (#213)")
      assert.is_nil(settings.historyWidth, "saved only when the drag ends")
      env.cursorX = 2000
      d.scripts.OnUpdate(d, 0.01)
      assert.equal(ns.Browse.HISTORY_MIN, view.historyWidth)
      env.cursorX = 485
      d.scripts.OnUpdate(d, 0.01)
      env.mouseDown = false
      d.scripts.OnMouseUp(d, "LeftButton")
      assert.equal(start + 15, settings.historyWidth)
      d.scripts.OnDoubleClick(d)
      assert.equal(ns.Browse.HISTORY_WIDTH, view.historyWidth)
      assert.is_nil(settings.historyWidth)
      assert.truthy(w)
    end)
  end)
end)

describe("Browse categories and filters", function()
  -- Shaped like Blizzard's AuctionCategories.
  local function categories()
    local chest = { name = "Chest", filters = { { classID = 4, subClassID = 3, inventoryType = 5 } } }
    local mail = { name = "Mail", filters = { { classID = 4, subClassID = 3 } }, subCategories = { chest } }
    return {
      { name = "Weapons", filters = { { classID = 2, subClassID = 0 } } },
      { name = "Armor", filters = { { classID = 4, subClassID = 3 } }, subCategories = { mail } },
      { name = "Quest Items", filters = { { classID = 12 } } },
      { name = "WoW Token", filters = { { classID = 18 } }, flags = { WOW_TOKEN_FLAG = true } },
    }
  end
  local function browse(opts)
    local env, w, ns = setup(opts)
    env.AuctionCategories = categories()
    if opts and opts.settings then ns.browseSettings = opts.settings end
    env.openAuctionHouse()
    w:select("browse")
    env.itemNames = { [1] = "Ridgeback Bracers" }
    env.browseResults = { { itemKey = { itemID = 1, itemLevel = 28 }, totalQuantity = 3, minPrice = 890 } }
    return env, w, ns, w.browseView, w.browseView.filterBar
  end

  it("lists Forever's categories and searches the one picked, submenu by submenu", function()
    local env, _, _, view, bar = browse()
    assert.equal("All items", bar.categoryButton:GetText())
    assert.equal("WowStyle2DropdownTemplate", bar.categoryButton.template, "Blizzard's drop-down (#189)")
    bar.categoryButton:Click()
    assert.is_true(bar.categoryButton:IsMenuOpen())
    assert.same({ "All items", "Weapons", "Armor", "Quest Items" }, fake.menuLabels(bar.categoryButton),
      "no WoW Token")
    assert.same({ "All items" }, fake.selected(bar.categoryButton))
    assert.same({ "All armor", "Mail" }, fake.menuLabels(bar.categoryButton, "Armor"))
    assert.same({ "All mail", "Chest" }, fake.menuLabels(bar.categoryButton, "Armor", "Mail"))
    fake.pick(bar.categoryButton, "Armor", "All armor")
    env.runTimers()
    assert.is_false(bar.categoryButton:IsMenuOpen())
    assert.equal("Armor", bar.categoryButton:GetText())
    local q = env.browses[#env.browses]
    assert.same({ { classID = 4, subClassID = 3 } }, q.itemClassFilters)
    assert.is_nil(q.path, "Browse's own fields aren't sent to the client")
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Armor", "Mail", "Chest")
    env.runTimers()
    assert.is_false(bar.categoryButton:IsMenuOpen(), "a category without subcategories closes the menu")
    assert.equal("Armor / Mail / Chest", bar.categoryButton:GetText())
    assert.same({ "Armor" }, fake.selected(bar.categoryButton), "the chosen category's parents are ticked")
    assert.same({ "Chest" }, fake.selected(bar.categoryButton, "Armor", "Mail"))
    q = env.browses[#env.browses]
    assert.same({ { classID = 4, subClassID = 3, inventoryType = 5 } }, q.itemClassFilters)
    assert.truthy(view.status:GetText():find("in Armor / Mail / Chest", 1, true))
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "All items")
    env.runTimers()
    assert.equal("All items", bar.categoryButton:GetText())
    assert.same({}, env.browses[#env.browses].itemClassFilters)
  end)

  it("keeps the menu open when a category with subcategories is picked itself", function()
    local env, _, _, _, bar = browse()
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Armor")
    env.runTimers()
    assert.is_true(bar.categoryButton:IsMenuOpen(), "Armor's subcategories still to show")
    assert.equal("Armor", bar.categoryButton:GetText())
    assert.same({ { classID = 4, subClassID = 3 } }, env.browses[#env.browses].itemClassFilters)
  end)

  it("sends the filter chips with the next search, and clears them", function()
    local env, _, _, view, bar = browse()
    assert.is_false(bar.clearButton:IsShown())
    bar.usableCheck:Click()
    assert.equal(0, #env.browses, "a filter waits for Search")
    bar.rarityButton:Click()
    assert.is_true(bar.rarityButton:IsMenuOpen())
    local labels = fake.menuLabels(bar.rarityButton)
    assert.equal(6, #labels)
    assert.truthy(labels[3]:find("Uncommon", 1, true))
    fake.pick(bar.rarityButton, labels[1]) -- Poor off
    fake.pick(bar.rarityButton, labels[2]) -- Common off
    assert.is_true(bar.rarityButton:IsMenuOpen(), "ticking keeps the menu open")
    assert.equal(4, #fake.selected(bar.rarityButton))
    assert.equal("Uncommon and up", bar.rarityButton:GetText())
    view.searchButton:Click()
    assert.is_false(bar.rarityButton:IsMenuOpen(), "searching closes the menu")
    env.runTimers()
    assert.same({ 2, 8, 9, 10, 11 }, env.browses[#env.browses].filters)
    assert.is_true(bar.clearButton:IsShown())
    bar.clearButton:Click()
    assert.is_false(bar.usableCheck:GetChecked())
    assert.equal("Any rarity", bar.rarityButton:GetText())
    assert.is_false(bar.clearButton:IsShown())
  end)

  it("keeps the category and filters in the search history and brings them back", function()
    local env, _, ns, view, bar = browse()
    bar.usableCheck:Click()
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Armor", "All armor")
    env.runTimers()
    local _, recent = ns.searchHistory:list()
    assert.equal("Everything", recent[1].name)
    assert.equal("Armor · usable by me", recent[1].detail)
    bar:clear()
    env.runTimers() -- leaving the category searched everything
    view.history.lines[2]:Click()
    assert.equal("Armor", bar.categoryButton:GetText())
    assert.is_true(bar.usableCheck:GetChecked())
    env.runTimers()
    local q = env.browses[#env.browses]
    assert.same({ { classID = 4, subClassID = 3 } }, q.itemClassFilters)
    assert.equal(2, q.filters[1])
  end)

  it("remembers the last category and filters per character", function()
    local settings = {}
    local env, _, _, _, bar = browse({ tracker = true, settings = settings })
    env.guid = "Player-6841-0A1B2C3D"
    bar.exactCheck:Click()
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Quest Items")
    local saved = settings.characters["Thrall-6841"]
    assert.same({ "Quest Items" }, saved.path)
    assert.is_true(saved.chips.exact)
    local _, _, _, _, again = browse({ tracker = true, settings = settings })
    assert.equal("Quest Items", again.categoryButton:GetText(), "after a reload")
    assert.is_true(again.exactCheck:GetChecked())
    settings.characters = nil
    local stranger, _, _, _, other = browse({ tracker = true, settings = settings })
    assert.truthy(stranger)
    assert.equal("All items", other.categoryButton:GetText(), "another character starts fresh")
  end)

  it("searches everything when a saved category is no longer on the auction house", function()
    local settings = { characters = { ["Thrall-6841"] = { path = { "Gone" }, chips = {} } } }
    local env, _, _, view, bar = browse({ tracker = true, settings = settings })
    assert.truthy(env)
    assert.equal("Gone", bar.categoryButton:GetText())
    view.searchButton:Click()
    env.runTimers()
    assert.equal("All items", bar.categoryButton:GetText())
    assert.truthy(view.status:GetText():find("isn't on this auction house", 1, true))
  end)

  it("searches a category picked during a search once that one ends, and saves only that one", function()
    local env, _, ns, _, bar = browse()
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Armor") -- Armor: searching, menu open
    fake.pick(bar.categoryButton, "Armor", "Mail") -- Mail, before Armor's answer
    assert.equal(1, #env.browses)
    env.runTimers()
    assert.equal(2, #env.browses, "Mail is searched after Armor")
    local _, recent = ns.searchHistory:list()
    assert.equal(1, #recent, "Armor was replaced before it finished, so it isn't kept (#185)")
    assert.equal("Armor / Mail", recent[1].detail)
    assert.is_true(bar.categoryButton:IsMenuOpen(), "Mail has a slot submenu to show")
  end)

  it("keeps only the last of several categories picked while searches run (#185)", function()
    local env, _, ns, _, bar = browse()
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Weapons") -- searching
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Armor", "All armor") -- before Weapons' answer
    env.runTimers()
    local _, recent = ns.searchHistory:list()
    assert.equal(1, #recent)
    assert.equal("Armor", recent[1].detail, "Weapons was replaced, Armor kept")
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Quest Items") -- searching
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "All items") -- before its answer: a blank search, never kept
    env.runTimers()
    _, recent = ns.searchHistory:list()
    assert.equal(1, #recent, "Quest Items was replaced too")
    assert.equal("Armor", recent[1].detail)
  end)

  it("searches everything when Clear filters leaves a category", function()
    local env, _, _, _, bar = browse()
    bar.categoryButton:Click()
    fake.pick(bar.categoryButton, "Quest Items")
    env.runTimers()
    local n = #env.browses
    bar.clearButton:Click()
    env.runTimers()
    assert.equal(n + 1, #env.browses)
    assert.same({}, env.browses[#env.browses].itemClassFilters)
  end)

  it("lets a long submenu scroll instead of running off the screen", function()
    local env, _, _, _, bar = browse()
    local many = {}
    for i = 1, 25 do many[i] = { name = "Sub " .. i, filters = { { classID = 7, subClassID = i } } } end
    env.AuctionCategories[#env.AuctionCategories + 1] = { name = "Trade Goods", filters = {}, subCategories = many }
    bar.categoryButton:Click()
    local trade = fake.menu(bar.categoryButton, "Trade Goods")
    assert.equal(26, #trade.children)
    assert.equal(400, trade.scrollExtent)
    assert.is_nil(fake.menu(bar.categoryButton).scrollExtent, "the short top list doesn't scroll")
  end)
  it("calls past profit Earned in the Ledger and Results, never Profit (#474)", function()
    local _, _, ns = setup()
    local t = { sold = 1, sales = 500, bought = 1, purchases = 300, cut = 25, kept = 0, moneyOut = 325, net = 175 }
    local text = ns.LedgerView.totalsText(t)
    assert.matches("Earned|r\n|c%x+%+1s 75c", text)
    assert.is_nil(text:lower():find("profit", 1, true))
    assert.equal("Earned", ns.LedgerView.ITEM_COLUMNS[#ns.LedgerView.ITEM_COLUMNS][1])
    local item = ns.LedgerView.itemText({ bought = 1, paid = 300, avgPaid = 300, sold = 1, sales = 500, avgSold = 500,
      cost = 25, profit = 175 })
    assert.matches("Earned|r\n", item)
    assert.is_nil(item:lower():find("profit", 1, true))
    assert.equal("Earned", ns.ResultsView.COLUMNS[#ns.ResultsView.COLUMNS][1])
    assert.equal("Sales", ns.ResultsView.COLUMNS[4][1], "mat sales are Sales, so Earned means one thing")
  end)

  describe("Ledger view", function()
    local function open()
      local env, w, ns = setup()
      env.date, env.time = os.date, os.time
      env.UnitName = function() return "Me" end
      ns.CharacterTracker = ns.CharacterTracker or { characterKey = function() return "Me" end }
      local now = env.now
      ns.ledger:sale({ t = now - 60, char = "Me", name = "Large Brilliant Shard", n = 2, money = 20900 + 50, cut = 1100,
        deposit = 50 })
      ns.ledger:buy({ t = now - 120, char = "Me", name = "Ridge Cleaver", n = 1, c = 2210, src = "Snipe" })
      ns.ledger:deposit({ t = now - 180, char = "Me", name = "Large Brilliant Shard", n = 2, c = 50 })
      ns.ledger:buy({ t = now - 40 * 86400, char = "Alt", name = "Old", n = 1, c = 5 })
      env.openAuctionHouse()
      env.runTimers()
      sidebarButton(w, "ledger"):Click()
      return env, w, ns, w.ledgerView
    end

    it("is in the sidebar under Data", function()
      local _, w = setup()
      assert.equal("Ledger", w.model:label("ledger"))
    end)

    it("lists the last 7 days' entries, newest first, with totals on the right", function()
      local _, w, _, v = open()
      assert.is_true(w.ledgerPanel:IsShown())
      assert.equal("Sold", v.entryRows[1][2]:GetText())
      assert.equal("Large Brilliant Shard", v.entryRows[1][3]:GetText())
      assert.matches("%+2g 9s 0c", v.entryRows[1][5]:GetText(), "after the cut")
      assert.equal("Bought · Snipe", v.entryRows[2][2]:GetText())
      assert.matches("%-22s 10c", v.entryRows[2][5]:GetText())
      assert.equal("Deposit", v.entryRows[3][2]:GetText())
      assert.is_false(v.entryRows[4].button:IsShown(), "the 40-day-old buy is outside 7 days")
      assert.equal("Last 7 days, all characters", w.detailTitle:GetText())
      local body = w.detailBody:GetText()
      assert.matches("Sales %(1 auction%): |c%x+2g 20s 0c", body)
      assert.matches("Purchases %(1 item%): |c%x+22s 10c", body)
      assert.matches("Deposits not back yet: |c%x+0c", body, "the deposit came back with the sale")
      assert.matches("%+1g 86s 90c", body, "22000 - 1100 - 2210 = 18690")
    end)

    it("filters money in and out, and changes period", function()
      local _, _, _, v = open()
      assert.equal("7 days", v.periodDrop:GetText())
      assert.equal("WowStyle2DropdownTemplate", v.filterDrop.template, "Blizzard's Settings drop-down")
      v.filterDrop:Click()
      assert.is_true(v.filterDrop:IsMenuOpen())
      assert.same({ "Money in and out", "Money in", "Money out" }, fake.menuLabels(v.filterDrop))
      fake.pick(v.filterDrop, "Money out")
      assert.is_false(v.filterDrop:IsMenuOpen(), "picking closes the menu")
      assert.equal("Money out", v.filterDrop:GetText())
      assert.equal("Bought · Snipe", v.entryRows[1][2]:GetText())
      fake.pick(v.filterDrop, "Money in and out")
      v.periodDrop:Click()
      fake.pick(v.periodDrop, "All time")
      assert.equal("All time", v.periodDrop:GetText())
      assert.equal("Old", v.entryRows[4][3]:GetText())
    end)

    it("ticks the chosen option, and closes an open menu on leaving the view", function()
      local _, w, _, v = open()
      v.periodDrop:Click()
      assert.same({ "7 days" }, fake.selected(v.periodDrop), "the chosen period is ticked")
      sidebarButton(w, "browse"):Click()
      sidebarButton(w, "ledger"):Click()
      assert.is_false(v.periodDrop:IsMenuOpen())
      v.tabButtons["items"]:Click()
      v.tabButtons["entries"]:Click()
      assert.is_true(v.filterDrop:IsShown(), "back on Transactions")
    end)

    it("shows one character only when asked", function()
      local _, _, _, v = open()
      fake.pick(v.periodDrop, "All time")
      assert.equal("All characters", v.charsDrop:GetText())
      fake.pick(v.charsDrop, "This character")
      assert.equal("This character", v.charsDrop:GetText())
      assert.is_false(v.entryRows[4].button:IsShown(), "Alt's buy is left out")
    end)

    it("shows an entry's details when its row is clicked", function()
      local _, w, _, v = open()
      v.entryRows[1].button:Click()
      assert.equal("Large Brilliant Shard", w.detailTitle:GetText())
      assert.matches("2 units sold for 2g 20s 0c", w.detailBody:GetText())
      assert.matches("AH cut: |c%x+11s 0c", w.detailBody:GetText())
    end)

    it("adds up each item on By item", function()
      local _, w, _, v = open()
      v.periodDrop:Click()
      v.tabButtons["items"]:Click()
      assert.is_false(v.periodDrop:IsMenuOpen(), "changing tab closes an open menu")
      assert.is_false(v.filterDrop:IsShown(), "money in or out is for Transactions only")
      assert.is_true(v.itemList:IsShown())
      assert.is_false(v.entryList:IsShown())
      assert.equal("Large Brilliant Shard", v.itemRows[1][1]:GetText())
      assert.matches("%+2g 9s 0c", v.itemRows[1][6]:GetText(), "sold 22000, cut 1100, deposit back")
      assert.equal("Ridge Cleaver", v.itemRows[2][1]:GetText())
      v.itemRows[2].button:Click()
      assert.equal("Ridge Cleaver", w.detailTitle:GetText())
      assert.matches("1 for |c%x+22s 10c", w.detailBody:GetText())
    end)

    it("draws a column per day on By day", function()
      local _, w, _, v = open()
      v.tabButtons["days"]:Click()
      assert.is_true(v.chart:IsShown())
      assert.equal(7, #v.columns)
      local today = v.columns[7]
      assert.is_true(today.up:IsShown())
      assert.is_true(today.down:IsShown())
      assert.is_false(v.columns[1].up:IsShown())
      today:Click()
      assert.matches("Earned: |c%x+%+1g 86s 90c", w.detailBody:GetText())
    end)

    it("redraws when something is recorded while it is on screen", function()
      local _, _, ns, v = open()
      ns.ledgerAPI:bought(1, "New thing", 1, 100, "Browse")
      assert.equal("New thing", v.entryRows[1][3]:GetText())
    end)

    it("says how sales are counted while it is empty", function()
      local env, w = setup()
      env.date, env.time = os.date, os.time
      env.openAuctionHouse()
      env.runTimers()
      sidebarButton(w, "ledger"):Click()
      assert.matches("take their gold", w.ledgerView.empty:GetText())
    end)
  end)
end)

describe("My bids view (#95)", function()
  local BELT, BRACERS, BOOTS = 10275, 15366, 9900
  local ME, OTHER = "Player-6841-0A1B2C3D", "Player-6841-FFFF0000"
  local function bids(env)
    env.myBids = {
      { id = 201, itemID = BELT, band = 2, minBid = 20075, bid = 19500, buyout = 21000, bidder = OTHER,
        outbidUnlessNamed = true, link = "|cff1eff00|Hitem:10275::::::::60:::::|h[Gryphon Mail Belt]|h|r" },
      { id = 202, itemID = BRACERS, band = 0, minBid = 790, bid = 750, buyout = 890, bidder = ME,
        link = "|cff1eff00|Hitem:15366::::::::60:::::|h[Ridgeback Bracers]|h|r" },
      { id = 203, itemID = BOOTS, band = 1, minBid = 1500, bid = 1400, bidder = OTHER, outbidUnlessNamed = true,
        link = "|cff1eff00|Hitem:9900::::::::60:::::|h[Scouting Boots of the Bear]|h|r" },
    }
  end

  local function open(opts, before)
    local env, w, ns = setup(opts)
    bids(env)
    if before then before(env, ns) end
    env.openAuctionHouse()
    env.runTimers()
    sidebarButton(w, "bids"):Click()
    env.runTimers()
    return env, w, ns, w.myBidsView
  end

  local function rowText(v, r)
    local cells = v.rows[r]
    return cells[1]:GetText(), cells[2]:GetText(), cells[3]:GetText(), cells[4]:GetText(), cells[5]:GetText()
  end

  it("sits under Buy, after Browse", function()
    local _, w = setup()
    assert.equal("My bids", w.model:label("bids"))
  end)

  it("lists the bids the client knows, and the outbid ones it was asked about", function()
    -- What this character bid earlier, still in the store: the belt at 1g 80s, the boots unknown.
    local env, w, _, v = open(nil, function(_, ns)
      ns.myBidsAPI.session[201] = { bid = 18000, at = 1000000, misses = 0 }
      ns.myBidsAPI.session[203] = { misses = 0 }
    end)
    assert.is_true(w.myBidsPanel:IsShown())
    local q = env.bidQueries[#env.bidQueries]
    table.sort(q)
    assert.same({ 201, 203 }, q, "the query names the auctions bid on before")
    local item, yours, status, _, buyout = rowText(v, 1)
    assert.matches("Scouting Boots", item, "outbid first, ending soonest first")
    assert.equal("-", yours, "an amount never seen")
    assert.matches("Outbid", status)
    assert.equal("none", buyout)
    local left
    item, yours, status, left, buyout = rowText(v, 2)
    assert.matches("Gryphon Mail Belt", item)
    assert.equal("1g 80s 0c", yours)
    assert.matches("Outbid", status)
    assert.equal("2-12 h", left)
    assert.equal("2g 10s 0c", buyout)
    item, yours, status, left = rowText(v, 3)
    assert.matches("Ridgeback Bracers", item)
    assert.equal("7s 50c", yours)
    assert.matches("Highest", status)
    assert.equal("under 30 min", left)
    assert.matches("^3 bids · highest on 1 · 7s 50c tied up in bids · checked just now$", v.footer:GetText())
    assert.matches("My bids.*2", sidebarButton(w, "bids"):GetText(), "the sidebar counts outbid bids")
    assert.matches("Tied up in bids: 7s 50c", w.detailBody:GetText())
  end)

  it("asks once per visit and again on Refresh", function()
    local env, _, _, v = open()
    assert.equal(1, #env.bidQueries)
    v.refreshButton:Click()
    env.runTimers()
    assert.equal(2, #env.bidQueries)
  end)

  it("fills the lowest new bid and bids again inside the click", function()
    local env, w, _, v = open(nil, function(_, ns)
      ns.myBidsAPI.session[201] = { bid = 18000, at = 1000000, misses = 0 }
    end)
    v.rows[1].button:Click()
    assert.matches("Gryphon Mail Belt", w.detailTitle:GetText())
    assert.matches("Lowest new bid: 2g 0s 75c", w.detailBody:GetText())
    assert.matches("Current bid: 1g 95s 0c %(not yours%)", w.detailBody:GetText())
    local c = v.controls
    assert.same({ "2", "0", "75" }, { c.boxes[1]:GetText(), c.boxes[2]:GetText(), c.boxes[3]:GetText() })
    assert.equal("Bid again", c.bid:GetText())
    assert.equal("Buy out for 2g 10s 0c", c.buy:GetText())
    c.boxes[3]:SetText("70")
    c.bid:Click()
    assert.equal(0, #env.bids, "below the lowest new bid nothing is sent")
    assert.matches("lowest you can bid is 2g 0s 75c", c.note:GetText())
    c.boxes[3]:SetText("80")
    c.bid:Click()
    assert.same({ auctionID = 201, amount = 20080 }, env.bids[1])
    assert.equal("Bidding...", c.note:GetText())
    env.runTimers(5)
    assert.equal(20080, v:store()[201].bid, "what we bid is remembered")
    assert.matches("Bid 2g 0s 80c sent on Gryphon Mail Belt", c.note:GetText())
    assert.equal(2, #env.bidQueries, "the list is asked for again, once")
  end)

  it("can't bid on a bid that is already the highest, but can buy it out", function()
    local env, _, _, v = open()
    v.rows[1].button:Click() -- only the bracers are listed: nothing was asked for by id
    local c = v.controls
    assert.equal("You're the highest bidder", c.bid:GetText())
    assert.is_false(c.bid:IsEnabled())
    assert.is_true(c.buy:IsEnabled())
    c.buy:Click()
    assert.same({ auctionID = 202, amount = 890 }, env.bids[1])
    env.runTimers()
    assert.matches("Bought Ridgeback Bracers for 8s 90c", c.note:GetText())
    assert.is_nil(v:store()[202], "a bought auction is forgotten")
  end)

  it("keeps the bids per character in saved variables", function()
    local env, _, ns = open({ tracker = true })
    local key = ns.CharacterTracker.characterKey(env)
    assert.is_table(ns.bidSettings.characters[key][202])
    assert.equal(750, ns.bidSettings.characters[key][202].bid)
    assert.is_nil(next(ns.myBidsAPI.session))
  end)

  it("tracks a bid placed in Browse, even with My bids never opened, and lists it once outbid", function()
    local env, w, ns = setup()
    bids(env)
    env.openAuctionHouse()
    env.runTimers()
    ns.myBidsAPI:placed(201, 18000) -- as Browse's Place bid does once the bid went
    env.fire("BID_ADDED", 203)
    assert.same({ bid = 18000, at = env.now, misses = 0 }, ns.myBidsAPI.session[201])
    assert.is_table(ns.myBidsAPI.session[203])
    sidebarButton(w, "bids"):Click()
    env.runTimers()
    local q = env.bidQueries[1]
    table.sort(q)
    assert.same({ 201, 203 }, q)
    assert.equal(3, #w.myBidsView.shown)
  end)

  it("stops waiting when a query gets no answer", function()
    local env, _, _, v = open(nil, function(e) e.bidsSilent = true end)
    assert.equal("Reading your bids...", v.status:GetText())
    assert.is_false(v.refreshButton:IsEnabled())
    env.runTimers(11)
    assert.is_nil(v.asking)
    assert.is_true(v.refreshButton:IsEnabled())
    assert.matches("didn't answer", v.controls.note:GetText())
  end)

  it("waits for the auction house when it is busy, and asks by itself once it is ready (#204)", function()
    local env, _, _, v = open(nil, function(e) e.throttled = true end)
    assert.equal(0, #env.bidQueries)
    assert.equal("Waiting for the auction house to finish a search...", v.status:GetText())
    env.runTimers(3)
    assert.equal(0, #env.bidQueries)
    env.throttled = false
    env.runTimers(2)
    assert.equal(1, #env.bidQueries, "sent by itself")
    assert.is_nil(v.waiting)
    assert.matches("highest on 1", v.footer:GetText())
  end)

  it("leaves it to Refresh when the auction house stays busy (#204)", function()
    local env, _, _, v = open(nil, function(e) e.throttled = true end)
    env.runTimers(40)
    assert.equal(0, #env.bidQueries)
    assert.is_nil(v.waiting)
    assert.equal("Click Refresh to read your bids.", v.status:GetText())
    assert.matches("still busy", v.controls.note:GetText())
    assert.is_true(v.refreshButton:IsEnabled())
    env.throttled = false
    v.refreshButton:Click()
    env.runTimers()
    assert.equal(1, #env.bidQueries)
    assert.is_false(v.controls.note:IsShown(), "the busy note goes once the query is sent")
  end)

  it("stops waiting when another view is opened, and asks again on coming back (#204)", function()
    local env, w, _, v = open(nil, function(e) e.throttled = true end)
    sidebarButton(w, "browse"):Click()
    env.throttled = false
    env.runTimers(3)
    assert.equal(0, #env.bidQueries, "no retry while My bids is hidden")
    sidebarButton(w, "bids"):Click()
    env.runTimers()
    assert.equal(1, #env.bidQueries)
    assert.matches("highest on 1", v.footer:GetText())
  end)

  it("says so when the query can't be sent (#204)", function()
    local env, _, _, v = open(nil, function(e)
      e.C_AuctionHouse.QueryBids = function() error("nope") end
    end)
    assert.is_nil(v.waiting)
    assert.equal("Click Refresh to read your bids.", v.status:GetText())
    assert.matches("Couldn't ask", v.controls.note:GetText())
    assert.equal(0, #env.bidQueries)
  end)

  it("starts afresh when the auction house closes, and clears the outbid count", function()
    local env, w, _, v = open(nil, function(_, ns) ns.myBidsAPI.session[201] = { misses = 0 } end)
    assert.matches("My bids.*1", sidebarButton(w, "bids"):GetText())
    env.CloseAuctionHouse()
    env.runTimers()
    assert.is_nil(v.visit)
    assert.is_nil(v.bids)
    assert.is_false(v.controls.buy:IsShown())
    assert.equal("My bids", sidebarButton(w, "bids"):GetText())
  end)
end)

describe("Browse layout, tidied (#213)", function()
  local function browse()
    local env, w, ns = setup()
    env.openAuctionHouse()
    w:select("browse")
    env.itemNames = { [1] = "Ridgeback Bracers" }
    env.browseResults = { { itemKey = { itemID = 1, itemLevel = 28 }, totalQuantity = 3, minPrice = 890 } }
    return env, w, ns, w.browseView, w.browseView.filterBar
  end

  it("puts Search beside the box and the level range on the filter row, after Rarity", function()
    local _, _, _, view, bar = browse()
    assert.same({ "TOPRIGHT", view.panel, "TOPRIGHT", -4, -1 }, { unpack(view.searchButton.point, 1, 5) })
    assert.equal("Item name or ID, or shift-click an item", view.searchHint:GetText())
    assert.equal(bar.rarityButton, view.levelLabel.point[2], "Level follows Rarity")
    assert.equal(bar.categoryButton, bar.rarityButton.point[2])
    assert.equal(view.maxLevel, bar.usableCheck.point[2], "the check boxes follow the level range")
    assert.equal(view.listWidth - 98, view.searchBox.width, "the box takes the row, less Search")
  end)

  it("shows Clear filters beside Search only once a filter is set, and gives it room", function()
    local _, _, _, view, bar = browse()
    local full = view.searchBox.width
    assert.is_false(bar.clearButton:IsShown())
    bar.usableCheck:Click()
    assert.is_true(bar.clearButton:IsShown())
    assert.equal(view.searchButton, bar.clearButton.point[2])
    assert.equal(full - 84 - 6, view.searchBox.width)
    bar.clearButton:Click()
    assert.is_false(bar.clearButton:IsShown())
    assert.equal(full, view.searchBox.width)
  end)

  it("says what to do in the middle of the empty list, until the first search", function()
    local env, _, _, view = browse()
    assert.is_true(view.emptyTitle:IsShown())
    assert.equal("Search the auction house", view.emptyTitle:GetText())
    assert.matches("press Enter", view.emptyHint:GetText())
    assert.equal("", view.status:GetText(), "the hint isn't repeated at the bottom")
    view.searchButton:Click()
    assert.is_false(view.emptyTitle:IsShown())
    env.runTimers()
    assert.is_false(view.emptyHint:IsShown())
    assert.matches("Ridgeback Bracers", view.rows[1][1]:GetText())
  end)

  it("draws the divider as a thin line", function()
    local _, _, _, view = browse()
    assert.same({ 0.24, 0.19, 0.13, 1 }, view.divider.line.color, "dark, not the old gold grip")
  end)
end)

describe("Resizable detail panel (#236)", function()
  local function open(panes)
    local env, w, ns = setup({ panes = panes })
    env.openAuctionHouse()
    env.uiScale = 1
    w.frame:SetScale(1)
    return env, w, ns
  end
  local function drag(env, d, from, to)
    env.cursorX, env.mouseDown = from, true
    d.scripts.OnMouseDown(d, "LeftButton")
    env.cursorX = to
    d.scripts.OnUpdate(d, 0.01)
  end

  it("shows the divider on Prices and Alts, and not on Settings or a placeholder", function()
    local _, w = open()
    sidebarButton(w, "prices"):Click()
    assert.is_true(w.paneDivider:IsShown())
    sidebarButton(w, "alts"):Click()
    assert.is_true(w.paneDivider:IsShown())
    sidebarButton(w, "settings"):Click()
    assert.is_false(w.paneDivider:IsShown())
    assert.equal(300, w.detailPanel:GetWidth())
  end)

  it("hides the divider on a view not laid out for other widths yet", function()
    local _, w, ns = open({ ledger = 400, disenchant = 400 })
    -- Every resizable view lays itself out now: take Ledger's away to check the gate.
    local layout = ns.LedgerView.layoutPanes
    ns.LedgerView.layoutPanes = nil
    sidebarButton(w, "ledger"):Click()
    ns.LedgerView.layoutPanes = layout
    assert.is_false(w.paneDivider:IsShown())
    assert.equal(300, w.detailPanel:GetWidth(), "a saved width doesn't apply to it")
    sidebarButton(w, "disenchant"):Click()
    assert.is_false(w.paneDivider:IsShown())
    assert.equal(300, w.detailPanel:GetWidth(), "Disenchant snipe keeps its fixed panel")
  end)

  it("saves nothing for a click without a drag", function()
    local env, w, ns = open()
    sidebarButton(w, "prices"):Click()
    drag(env, w.paneDivider, 500, 500)
    env.mouseDown = false
    w.paneDivider.scripts.OnMouseUp(w.paneDivider, "LeftButton")
    assert.is_nil(ns.paneSettings.prices)
  end)

  it("saves a drag to the view it began in", function()
    local env, w, ns = open()
    sidebarButton(w, "prices"):Click()
    drag(env, w.paneDivider, 500, 450)
    sidebarButton(w, "alts"):Click() -- by a key binding, say, with the mouse still held
    assert.is_nil(w.paneDivider.dragging, "the drag ends with the view")
    assert.is_nil(w.paneDivider.scripts.OnUpdate)
    env.mouseDown = false
    w.paneDivider.scripts.OnMouseUp(w.paneDivider, "LeftButton")
    assert.equal(350, ns.paneSettings.prices)
    assert.is_nil(ns.paneSettings.alts)
    assert.equal(300, w.detailPanel:GetWidth())
  end)

  it("drags the Prices detail panel wider, laying the list out for the room left, and saves on release", function()
    local env, w, ns = open()
    sidebarButton(w, "prices"):Click()
    drag(env, w.paneDivider, 500, 440) -- 60 px left: the panel gets wider
    assert.equal(360, w.detailPanel:GetWidth())
    assert.equal(336, w.detailBody.width)
    assert.equal(480, w.pricesPanel:GetWidth())
    assert.equal(-(360 + 10), w.mainPanel.points.BOTTOMRIGHT.x, "the main panel ends at the detail panel")
    local last = w.rows[1][5]
    assert.is_true(last.points.LEFT.x + last.width <= 480 - 22, "the last column stays clear of the scroll bar")
    assert.is_nil(ns.paneSettings.prices, "saved only when the drag ends")
    env.mouseDown = false
    w.paneDivider.scripts.OnMouseUp(w.paneDivider, "LeftButton")
    assert.equal(360, ns.paneSettings.prices)
  end)

  it("keeps the panel between 240 and 420", function()
    local env, w = open()
    sidebarButton(w, "alts"):Click()
    drag(env, w.paneDivider, 500, 0)
    assert.equal(420, w.detailPanel:GetWidth())
    env.cursorX = 2000
    w.paneDivider.scripts.OnUpdate(w.paneDivider, 0.01)
    assert.equal(240, w.detailPanel:GetWidth())
    assert.equal(600, w.altsPanel:GetWidth())
    assert.equal(600, w.altsStatus.width)
  end)

  it("keeps one width per view, and the default on Settings", function()
    local env, w, ns = open({ alts = 250 })
    sidebarButton(w, "prices"):Click()
    assert.equal(300, w.detailPanel:GetWidth())
    drag(env, w.paneDivider, 500, 400)
    env.mouseDown = false
    w.paneDivider.scripts.OnMouseUp(w.paneDivider, "LeftButton")
    sidebarButton(w, "alts"):Click()
    assert.equal(250, w.detailPanel:GetWidth())
    assert.equal(590, w.altsPanel:GetWidth())
    sidebarButton(w, "settings"):Click()
    assert.equal(300, w.detailPanel:GetWidth())
    sidebarButton(w, "prices"):Click()
    assert.equal(400, w.detailPanel:GetWidth())
    assert.equal(400, ns.paneSettings.prices)
  end)

  it("resets to the default on double-click and forgets the saved width", function()
    local _, w, ns = open({ prices = 400 })
    sidebarButton(w, "prices"):Click()
    assert.equal(400, w.detailPanel:GetWidth())
    w.paneDivider.scripts.OnDoubleClick(w.paneDivider)
    assert.equal(300, w.detailPanel:GetWidth())
    assert.equal(540, w.pricesPanel:GetWidth())
    assert.is_nil(ns.paneSettings.prices)
  end)

  it("lays the Prices columns out at the default as they were built", function()
    local _, w = open({ prices = 420 })
    sidebarButton(w, "prices"):Click()
    w.paneDivider.scripts.OnDoubleClick(w.paneDivider)
    -- Built for 540 with a scroll bar: scaled by 518/540, as buildRows placed them.
    assert.equal(math.floor(196 * 518 / 540 + 0.5), w.rows[1][2].points.LEFT.x)
    assert.equal(math.floor(190 * 518 / 540), w.rows[1][1].width)
  end)

  it("lays Post out for the width: list, rows, Post button and the sell time line (#239)", function()
    local env, w, ns = open()
    sidebarButton(w, "post"):Click()
    assert.is_true(w.paneDivider:IsShown())
    local v = w.postView
    drag(env, w.paneDivider, 500, 2000) -- as narrow as it goes
    assert.equal(240, w.detailPanel:GetWidth())
    assert.equal(600, v.panel:GetWidth())
    assert.equal(600, v.list:GetWidth())
    assert.equal(504, v.postButton.width)
    assert.equal(216, v.sellTimeLine:GetWidth())
    env.cursorX = 0
    w.paneDivider.scripts.OnUpdate(w.paneDivider, 0.01)
    assert.equal(420, w.detailPanel:GetWidth())
    assert.equal(420, v.panel:GetWidth())
    local last = v.rows[1][#ns.PostView.COLUMNS]
    assert.is_true(last.points.LEFT.x + last.width <= 420 - 22, "the last column stays clear of the scroll bar")
    assert.equal(396, v.sellTimeLine:GetWidth())
    v.loading:show(1, 4) -- "Checking prices: 1 of 4" beside its bar
    env.cursorX = 440
    w.paneDivider.scripts.OnUpdate(w.paneDivider, 0.01)
    assert.equal(360, w.detailPanel:GetWidth())
    assert.equal(480 - ns.PostView.REFRESH_ROOM - ns.Loading.BAR_WIDTH - 6, v.status.width,
      "the status line ends before Refresh (#378)")
    env.mouseDown = false
    w.paneDivider.scripts.OnMouseUp(w.paneDivider, "LeftButton")
    assert.equal(360, ns.paneSettings.post)
  end)

  local views = { { "auctions", "myAuctionsView", "MyAuctionsView" }, { "bids", "myBidsView", "MyBidsView" } }
  for _, case in ipairs(views) do
    it("lays " .. case[3] .. " out for the width (#240)", function()
      local env, w, ns = open()
      sidebarButton(w, case[1]):Click()
      assert.is_true(w.paneDivider:IsShown())
      local v = w[case[2]]
      local note = v.note or v.controls.note
      drag(env, w.paneDivider, 500, 2000)
      assert.equal(600, v.panel:GetWidth())
      assert.equal(600, v.list:GetWidth())
      assert.equal(576, v.footer.width)
      assert.equal(216, note.width)
      env.cursorX = 0
      w.paneDivider.scripts.OnUpdate(w.paneDivider, 0.01)
      assert.equal(420, v.panel:GetWidth())
      assert.equal(396, note.width)
      if v.filterButtons then
        local right
        for _, b in pairs(v.filterButtons) do
          right = math.max(right or 0, b.points.TOPLEFT.x + b.width)
        end
        assert.is_true(right <= 420 - 24 - 110, "the filters stay clear of Check prices")
      end
      local cols = ns[case[3]].COLUMNS
      local last = v.rows[1][#cols]
      assert.is_true(last.points.LEFT.x + last.width <= 420 - 22, "the last column stays clear of the scroll bar")
      env.mouseDown = false
      w.paneDivider.scripts.OnMouseUp(w.paneDivider, "LeftButton")
      assert.equal(420, ns.paneSettings[case[1]])
    end)
  end

  it("lays the Ledger out for the width, with the By day chart spread over it (#242)", function()
    local env, w, ns = open()
    sidebarButton(w, "ledger"):Click()
    assert.is_true(w.paneDivider:IsShown())
    local v = w.ledgerView
    drag(env, w.paneDivider, 500, 2000)
    assert.equal(600, v.panel:GetWidth())
    assert.equal(600, v.entryList:GetWidth())
    assert.equal(600, v.itemList:GetWidth())
    assert.equal(576, v.chart:GetWidth())
    assert.equal(576, v.footer.width)
    assert.equal(600, v.width, "the chart's days spread over the new width")
    env.cursorX = 0
    w.paneDivider.scripts.OnUpdate(w.paneDivider, 0.01)
    assert.equal(420, v.entryList:GetWidth())
    local lists = { { v.entryRows, ns.LedgerView.ENTRY_COLUMNS }, { v.itemRows, ns.LedgerView.ITEM_COLUMNS } }
    for _, pair in ipairs(lists) do
      local last = pair[1][1][#pair[2]]
      assert.is_true(last.points.LEFT.x + last.width <= 420 - 22, "the last column stays clear of the scroll bar")
    end
  end)

  it("opens Post at its saved width", function()
    local _, w = open({ post = 260 })
    sidebarButton(w, "prices"):Click()
    sidebarButton(w, "post"):Click()
    assert.equal(260, w.detailPanel:GetWidth())
    assert.equal(580, w.postView.panel:GetWidth())
  end)

  it("follows Browse: hidden on the results, at Browse's saved width on an item's page (#243)", function()
    local env, w, ns = open({ browse = 400 })
    sidebarButton(w, "browse"):Click()
    assert.is_false(w.paneDivider:IsShown(), "the results fill both panels")
    env.itemNames = { [10] = "Battleforge Shoulderpads" }
    env.browseResults = { { itemKey = { itemID = 10, itemLevel = 30 }, totalQuantity = 1, minPrice = 1250 } }
    env.listings[10] = { item = true, { auctionID = 5, buyoutAmount = 1250, minBid = 900, owners = { "Grukdar" } } }
    local view = w.browseView
    view.searchButton:Click()
    env.runTimers()
    view.rows[1].button:Click()
    env.runTimers()
    assert.is_true(w.paneDivider:IsShown())
    assert.equal(400, w.detailPanel:GetWidth())
    local item = view.item
    assert.equal(440, item.panel:GetWidth())
    assert.equal(130, item.nameText.width)
    assert.equal(376, item.messageText.width)
    local last = item.itemRows[1][#ns.BrowseItemView.ITEM_COLUMNS]
    assert.is_true(last.points.LEFT.x + last.width <= 440 - 22, "the last column stays clear of the scroll bar")
    assert.equal(376, item.commodityControls.confirmText.width)
    assert.equal(432 - ns.Loading.SPINNER - 6, item.status.width, "beside the spinner slot, inside the page")
    drag(env, w.paneDivider, 500, 600)
    assert.equal(300, w.detailPanel:GetWidth())
    assert.equal(540, item.panel:GetWidth())
    env.mouseDown = false
    w.paneDivider.scripts.OnMouseUp(w.paneDivider, "LeftButton")
    assert.equal(300, ns.paneSettings.browse)
    view:closeItem()
    assert.is_false(w.paneDivider:IsShown())
    assert.is_false(w.detailPanel:IsShown())
    assert.equal(-6, w.mainPanel.points.BOTTOMRIGHT.x)
  end)

  describe("Investments view", function()
    local DAY = 86400
    local function openView(prices)
      local env, w, ns = setup()
      env.date, env.time = os.date, os.time
      env.now = os.time({ year = 2026, month = 12, day = 3, hour = 2 })
      ns.investments = ns.Investments.new({})
      if prices ~= false then
        ns.prices:recordScan("/1/Horde", env.now - 240, {
          { item = "i:2452", name = "Swiftthistle", count = 1, buyout = 780 },
          { item = "i:3356", name = "Kingsblood", count = 1, buyout = 3000 },
        })
      end
      env.openAuctionHouse()
      env.runTimers()
      sidebarButton(w, "investments"):Click()
      return env, w, ns, w.investmentsView
    end
    local function fill(v, values)
      for k, text in pairs(values) do v.inputs[k]:SetText(text) end
    end

    it("is in the sidebar under Data, after Ledger", function()
      local _, w = setup()
      assert.equal("Investments", w.model:label("investments"))
    end)

    describe("price checks (#411)", function()
      local function withOld(env, ns)
        ns.investments:add({ name = "Swiftthistle", item = 2452, n = 174, cost = 574, low = 7000, high = 7000 })
        ns.prices:recordScan("/1/Horde", env.now - 9 * 3600,
          { { item = "i:2452", name = "Swiftthistle", count = 1, buyout = 1180 } })
        env.listings[2452] = { { unitPrice = 995, quantity = 40 }, { unitPrice = 1100, quantity = 5 } }
      end

      it("checks prices older than 15 minutes when the view opens", function()
        local env, w, ns = setup()
        env.date, env.time = os.date, os.time
        ns.investments = ns.Investments.new({})
        withOld(env, ns)
        env.openAuctionHouse()
        env.runTimers()
        sidebarButton(w, "investments"):Click()
        local v = w.investmentsView
        assert.matches("Checking prices: 1 of 1", v.totals:GetText())
        assert.is_false(v.refreshButton:IsEnabled(), "one check at a time")
        env.runTimers()
        assert.equal("9s 95c", v.rows[1][4]:GetText())
        assert.matches("Prices just now", v.totals:GetText())
        assert.is_true(v.refreshButton:IsEnabled())
        assert.same({ lowest = 995, quantity = 45, seen = env.now, listed = true },
          ns.prices:current("/1/Horde", "i:2452"))
      end)

      it("leaves fresh prices alone on opening, and Refresh checks them anyway", function()
        local env, w, ns, v = openView()
        ns.investments:add({ name = "Swiftthistle", item = 2452, n = 10, cost = 574, low = 7000, high = 7000 })
        env.listings[2452] = { { unitPrice = 500, quantity = 3 } }
        local before = #env.searches
        w:select("ledger")
        sidebarButton(w, "investments"):Click()
        env.runTimers()
        assert.equal(before, #env.searches, "the scan 4 min ago is fresh enough")
        assert.matches("Prices 4 min ago", v.totals:GetText())
        v.refreshButton:Click()
        env.runTimers()
        assert.equal(before + 1, #env.searches)
        assert.equal("5s 0c", v.rows[1][4]:GetText())
      end)

      it("ends a running check on close without redrawing per answer (#436)", function()
        local env, w, ns = setup()
        env.date, env.time = os.date, os.time
        ns.investments = ns.Investments.new({})
        withOld(env, ns)
        ns.investments:add({ name = "Peacebloom", item = 2447, n = 10, cost = 100, low = 500, high = 500 })
        ns.prices:recordScan("/1/Horde", env.now - 9 * 3600,
          { { item = "i:2447", name = "Peacebloom", count = 1, buyout = 300 } })
        env.searchSilent = true
        env.openAuctionHouse()
        env.runTimers()
        sidebarButton(w, "investments"):Click()
        local v = w.investmentsView
        assert.is_not_nil(v.checking)
        local render, draws = v.render, 0
        v.render = function(...) draws = draws + 1; return render(...) end
        env.CloseAuctionHouse()
        env.runTimers()
        assert.is_nil(v.checking)
        assert.is_true(draws <= 1, "redrawn " .. draws .. " times on close")
      end)

      it("says when a check got no answer, and doesn't search for it again on the next open", function()
        local env, w, ns = setup()
        env.date, env.time = os.date, os.time
        ns.investments = ns.Investments.new({})
        withOld(env, ns)
        env.searchSilent = true
        env.openAuctionHouse()
        env.runTimers()
        sidebarButton(w, "investments"):Click()
        local v = w.investmentsView
        env.runTimers(30)
        assert.matches("^|c%x+1 price not checked", v.totals:GetText())
        assert.matches("Couldn't check every price", v.footer:GetText())
        local before = #env.searches
        w:select("ledger")
        sidebarButton(w, "investments"):Click()
        env.runTimers(30)
        assert.equal(before, #env.searches)
      end)

      it("takes back its waiting searches when another view is shown", function()
        local env, w, ns = setup()
        env.date, env.time = os.date, os.time
        ns.investments = ns.Investments.new({})
        withOld(env, ns)
        ns.investments:add({ name = "Kingsblood", item = 3356, n = 5, cost = 100, low = 7000, high = 7000 })
        env.searchSilent = true
        env.openAuctionHouse()
        env.runTimers()
        sidebarButton(w, "investments"):Click()
        local v = w.investmentsView
        local before = #env.searches
        w:select("ledger")
        env.runTimers(30)
        assert.equal(before, #env.searches, "the second item's search never went out")
        assert.is_nil(v.checking)
        assert.equal("1 price not checked", v.checkNote.short, "only the search that ran and got no answer")
        assert.is_nil(v.checkedAt[3356], "the one taken back is checked on the next open")
      end)

      it("greys Refresh out with the auction house closed and hides it on Done", function()
        local env, _, ns, v = openView()
        ns.investments:add({ name = "Swiftthistle", item = 2452, n = 10, cost = 574, low = 7000, high = 7000 })
        env.CloseAuctionHouse()
        v:render() -- the window hides with the auction house, but its last state is greyed out
        assert.is_false(v.refreshButton:IsEnabled())
        assert.is_true(v.refreshButton:IsShown())
        v:setTab("done")
        assert.is_false(v.refreshButton:IsShown(), "nothing to check on Done")
      end)
    end)

    it("starts empty, with a New investment button", function()
      local _, w, _, v = openView()
      assert.is_true(w.investmentsPanel:IsShown())
      assert.equal("Open (0)", v.tabButtons.open:GetText())
      assert.matches("No open investments", v.empty:GetText())
      assert.is_false(v.rows[1].button:IsShown())
      assert.equal("Investments", w.detailTitle:GetText())
    end)

    it("adds an investment from the form and lists it with the price now", function()
      local env, w, ns, v = openView()
      v.newButton:Click()
      assert.equal("New investment", w.detailTitle:GetText())
      assert.is_true(v.form:IsShown())
      fill(v, { name = "swiftthistle", n = "200", cost = "5s 20c", low = "10s", high = "14s", sellBy = "Dec 21",
        note = "Raids open Dec 9" })
      v.renderPreview(v)
      assert.matches("Cost: 10g 40s", v.preview:GetText())
      assert.matches("At 10s 0c, after the cut: |c%x+%+8g 60s", v.preview:GetText())
      v.saveButton:Click()
      assert.is_false(v.form:IsShown())
      local inv = ns.investments:all()[1]
      assert.same({ "Swiftthistle", 2452, 200, 520, 1000, 1400 }, { inv.name, inv.item, inv.n, inv.cost, inv.low,
        inv.high })
      assert.equal(os.time({ year = 2026, month = 12, day = 21, hour = 23, min = 59, sec = 0 }), inv.sellBy)
      local row = v.rows[1]
      assert.equal("Swiftthistle", row[1]:GetText())
      assert.equal("200", row[2]:GetText())
      assert.equal("7s 80c", row[4]:GetText())
      assert.equal("Dec 21", row[6]:GetText())
      assert.matches("Waiting", row[7]:GetText())
      -- Profit as math (#545): sell now 200 x 7s 79c, less the 5% cut, less the cost.
      assert.matches("Profit |c%x+%+4g 40s 10c|r = sell now 15g 58s 0c %- cut 77s 90c %- cost 10g 40s 0c$",
        v.totals:GetText())
      local body = w.detailBody:GetText()
      assert.matches("Sell 200 x 7s 79c: |r15g 58s 0c", body)
      assert.matches("%- 5%% auction house cut: |r%-77s 90c", body)
      assert.matches("%- What you paid %(5s 20c each%): |r%-10g 40s 0c", body)
      assert.matches("= Profit now: |r|c%x+%+4g 40s 10c", body)
      assert.equal("Swiftthistle", w.detailTitle:GetText(), "the new investment is selected")
      assert.matches("Sell by: |r?Dec 21, 18 days", w.detailBody:GetText())
      assert.is_true(v.detailButtons:IsShown())
      assert.equal(env.now, inv.t)
    end)

    it("says what is wrong with the form and keeps it open", function()
      local _, _, ns, v = openView()
      v.newButton:Click()
      fill(v, { name = "Swiftthistle", n = "200", cost = "5s", low = "", sellBy = "" })
      v.saveButton:Click()
      assert.is_true(v.form:IsShown())
      assert.matches("price to start selling at", v.preview:GetText())
      fill(v, { low = "10s", sellBy = "someday" })
      v.saveButton:Click()
      assert.matches("date like Dec 21", v.preview:GetText())
      assert.same({}, ns.investments:all())
      v.cancelButton:Click()
      assert.is_false(v.form:IsShown())
    end)

    it("shows the status from the price now and the sell-by date", function()
      local env, _, ns, v = openView()
      ns.investments:add({ name = "Kingsblood", item = 3356, n = 80, cost = 2200, low = 3000, high = 3600,
        sellBy = env.now + 11 * DAY, t = env.now })
      ns.investments:add({ name = "Arthas' Tears", n = 60, cost = 1400, low = 2000, high = 2400,
        sellBy = env.now + 2 * DAY, t = env.now })
      v:render()
      assert.equal("Arthas' Tears", v.rows[1][1]:GetText(), "soonest sell-by first")
      assert.matches("Sell by soon", v.rows[1][7]:GetText())
      assert.matches("|c%x+%-", v.rows[1][4]:GetText(), "no price for an item no scan has seen")
      assert.matches("Start selling", v.rows[2][7]:GetText())
    end)

    it("edits and deletes the selected investment", function()
      local env, w, ns, v = openView()
      local inv = ns.investments:add({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000,
        high = 1400, t = env.now })
      v:render()
      v.rows[1].button:Click()
      v.editButton:Click()
      assert.equal("Edit investment", w.detailTitle:GetText())
      assert.equal("10s 0c", v.inputs.low:GetText())
      fill(v, { low = "11s" })
      v.saveButton:Click()
      assert.equal(1100, inv.low)
      v.deleteButton:Click()
      assert.equal("Sure?", v.deleteButton:GetText(), "asks once more")
      assert.equal(1, #ns.investments:all())
      v.deleteButton:Click()
      assert.same({}, ns.investments:all())
      assert.equal("Investments", w.detailTitle:GetText())
    end)

    it("keeps the sell-by date's year and the item through an edit, and drops the item on a rename", function()
      local env, _, ns, v = openView()
      local by = os.time({ year = 2026, month = 12, day = 21, hour = 23, min = 59, sec = 0 })
      local inv = ns.investments:add({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000,
        high = 1400, sellBy = by, t = env.now })
      v:render()
      v.rows[1].button:Click()
      v.editButton:Click()
      assert.equal("2026-12-21", v.inputs.sellBy:GetText())
      env.now = by + 2 * DAY -- the date has passed when the note is edited
      fill(v, { note = "Late" })
      v.saveButton:Click()
      assert.equal(by, inv.sellBy, "not moved to next year")
      assert.equal(2452, inv.item)
      v.editButton:Click() -- still selected after saving
      fill(v, { name = "Briarthorn" })
      v.saveButton:Click()
      assert.equal("Briarthorn", inv.name)
      assert.is_nil(inv.item, "no scan has seen it, so it has no price")
    end)

    it("refuses a quantity that isn't a whole number", function()
      local _, _, ns, v = openView()
      v.newButton:Click()
      fill(v, { name = "Swiftthistle", n = "nan", cost = "5s", low = "10s" })
      v.saveButton:Click()
      assert.same({}, ns.investments:all())
      assert.matches("how many you bought", v.preview:GetText())
    end)

    it("keeps the form open when a row is clicked", function()
      local env, _, ns, v = openView()
      ns.investments:add({ name = "Kingsblood", item = 3356, n = 80, cost = 2200, low = 3000, t = env.now })
      v:render()
      v.newButton:Click()
      fill(v, { name = "Swiftthistle" })
      v.rows[1].button:Click()
      assert.is_true(v.form:IsShown())
      assert.equal("Swiftthistle", v.inputs.name:GetText())
    end)

    it("keeps the form inside the narrowest detail pane", function()
      local _, _, ns = openView()
      assert.is_true(ns.InvestmentsView.FORM_WIDTH <= ns.DetailPane.MIN - 24)
    end)

    it("redraws after a scan", function()
      local env, w, ns, v = openView()
      ns.investments:add({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000, high = 1400,
        t = env.now })
      v:render()
      ns.prices:recordScan("/1/Horde", env.now,
        { { item = "i:2452", name = "Swiftthistle", count = 1, buyout = 1100 } })
      w:renderMaterials()
      assert.equal("11s 0c", v.rows[1][4]:GetText())
      assert.matches("Start selling", v.rows[1][7]:GetText())
    end)

    it("fills a new investment from Ledger buys picked in the form", function()
      local env, w, ns, v = openView()
      local now = env.now
      ns.ledger:buy({ t = now - 600, char = "Me", name = "Swiftthistle", item = 2452, n = 80, c = 40800,
        src = "Browse" })
      ns.ledger:buy({ t = now - 3000, char = "Alt", name = "Swiftthistle", n = 60, c = 31800, src = "mail" })
      ns.ledger:buy({ t = now - 10 * DAY, char = "Me", name = "Swiftthistle", n = 10, c = 8900, src = "mail" })
      ns.ledger:buy({ t = now - 900, char = "Me", name = "Kingsblood", n = 5, c = 11000, src = "mail" })
      v.newButton:Click()
      assert.same({ "Swiftthistle", "Kingsblood" }, fake.menuLabels(v.buysDrop))
      fake.pick(v.buysDrop, "Swiftthistle")
      assert.is_true(v.buyList:IsShown())
      assert.is_false(v.list:IsShown())
      assert.equal("Swiftthistle", v.inputs.name:GetText())
      assert.equal("140", v.inputs.n:GetText(), "the two buys from this week start ticked")
      assert.equal("5s 19c", v.inputs.cost:GetText())
      assert.equal("Alt", v.buyRows[2][3]:GetText():match("|c%x%x%x%x%x%x%x%x(.-)|r"))
      assert.equal("", v.buyRows[3][1]:GetText(), "the 10-day-old buy starts unticked")
      v.buyRows[3].button:Click()
      assert.equal("150", v.inputs.n:GetText())
      v.buyRows[3].button:Click()
      fill(v, { low = "10s", high = "14s" })
      v.saveButton:Click()
      assert.is_false(v.buyList:IsShown())
      local inv = ns.investments:all()[1]
      assert.same({ 140, 519, 2452 }, { inv.n, inv.cost, inv.item })
      assert.equal(now - 3000, inv.t, "it starts at the earliest ticked buy")
      assert.equal(2, #inv.buys)
      v.newButton:Click()
      fake.pick(v.buysDrop, "Swiftthistle")
      assert.equal("", v.inputs.n:GetText(), "buys the first investment has start unticked")
      assert.matches("Grey", v.totals:GetText())
      fake.pick(v.buysDrop, "Kingsblood")
      fill(v, { low = "40s" })
      v.saveButton:Click()
      assert.equal(3356, ns.investments:all()[2].item, "its own id, not Swiftthistle's")
      assert.equal("investments", w.model.view)
    end)

    it("saves a form opened for a buy order with no units yet, and tells the order its id", function()
      local _, _, ns, v = openView()
      local saved, calls = nil, 0
      v:newFrom({ item = 2452, name = "Swiftthistle" }, function(id) saved, calls = id, calls + 1 end)
      v.saveButton:Click()
      assert.equal(0, calls, "not on a form that can't save")
      fill(v, { low = "10s" })
      v.saveButton:Click()
      local inv = ns.investments:all()[1]
      assert.equal(inv.id, saved)
      assert.equal(1, calls)
      assert.equal(0, inv.n)
      assert.matches("Buying", v.rows[1][7]:GetText())
      v.editButton:Click()
      fill(v, { note = "For raids" })
      v.saveButton:Click()
      assert.equal("For raids", inv.note, "an investment with no units yet can be edited")
      assert.equal(1, calls, "not on an edit")
    end)

    it("shows Profit now and the tooltip's sell and buy rows for the units left (#472)", function()
      local env, w, ns, v = openView()
      ns.investments:add({ name = "Kingsblood", item = 3356, n = 80, cost = 2200, low = 3000, high = 3600,
        t = env.now - 3600 })
      ns.SellTimesData = { version = 1, generated = env.now, market = "/1/Horde", days = 26,
        items = { [3356] = { sold = 40, price = 3500, best = 163, low = 3400, sellDay = 7,
          hints = { 168, 2 * 16 + 2 * 4 + 2 }, buy = 27, buyDay = 2, buyLow = 2000 } },
        weekdays = { days = 31, items = 160, all = { 13, 12, 9, 8, -7, -24, -11 } } }
      v:render()
      v.rows[1].button:Click()
      local body = w.detailBody:GetText()
      local worth = ns.Outlook.afterCut(2999 * 80)
      assert.matches("Cheapest now: |r30s 0c|c%x+, 4 min ago", body)
      assert.matches("Profit now: |r|c%x+%+" .. ns.Money.format(worth - 2200 * 80) .. "|r\n", body)
      assert.matches("Sun vs now: |r", body)
      assert.matches("Tue vs now: |rPrice %-33%%", body)
      assert.is_nil(body:find("Left is worth", 1, true), "Profit now stands in for it")
      assert.is_nil(body:find("\n\n\n", 1, true), "no double gaps")
      assert.matches("\n|c%x+Sell|r\n", body)
      assert.matches("Best days: |rMon%-Thu %(avoid Sat%)", body)
      assert.matches("\n|c%x+Buy|r\n", body)
      assert.matches("Best day: |rTuesday", body)
      local atBest = ns.TooltipPrices.round(ns.Outlook.afterCut(3399 * 80) - 2000 * 80)
      assert.matches("Profit at best times: |r|c%x+%+" .. ns.Money.format(atBest) .. "|r", body)
      assert.matches("Advice: |r", body)
      ns.tooltipSettings = { sellTime = false }
      v:render()
      assert.is_nil(w.detailBody:GetText():find("Advice", 1, true), "follows the Best times setting")
      ns.tooltipSettings = nil
      ns.SellTimesData = nil
      env.now = env.now + 7200
      v:render()
      body = w.detailBody:GetText()
      assert.is_nil(body:find("Sell|r", 1, true), "no companion data: no Sell or Buy rows")
      assert.matches("= Profit now: |r|c%x+%+.-|r est%.", body, "a scan over an hour old: market value, est.")
    end)

    it("counts Ledger sales, shows realized and unrealized profit, and moves a sold-out one to Done", function()
      local env, w, ns, v = openView()
      local inv = ns.investments:add({ name = "Kingsblood", item = 3356, n = 80, cost = 2200, low = 3000,
        high = 3600, t = env.now - 3600 })
      ns.ledger:sale({ t = env.now - 60, char = "Alt", name = "Kingsblood", n = 40, money = 124000 - 6200,
        cut = 6200 })
      v:render()
      v.rows[1].button:Click()
      local body = w.detailBody:GetText()
      assert.equal("40", v.rows[1][2]:GetText())
      assert.matches("Sold: |r40 for 11g 78s", body)
      assert.matches("Realized: |r|c%x+%+2g 98s", body)
      assert.matches("= Profit now: |r|c%x+%+2g 59s", body)
      assert.matches("Profit: |r|c%x+%+5g 57s", body)
      assert.matches("Profit |c%x+%+5g 57s.- %+ realized 2g 98s 0c$", v.totals:GetText())
      ns.ledger:sale({ t = env.now - 30, char = "Me", name = "Kingsblood", n = 40, money = 124000 - 6200,
        cut = 6200 })
      v:render()
      assert.is_false(v.rows[1].button:IsShown(), "sold out")
      assert.equal("Done (1)", v.tabButtons.done:GetText())
      v.tabButtons.done:Click()
      assert.equal("Kingsblood", v.rows[1][1]:GetText())
      assert.matches("%+5g 96s", v.rows[1][7]:GetText(), "the final profit in place of the status")
      assert.equal(80, inv.sold.n)
    end)

    it("takes units used or moved off Left", function()
      local env, _, ns, v = openView()
      local inv = ns.investments:add({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000,
        t = env.now })
      v:render()
      v.rows[1].button:Click()
      v.usedButton:Click()
      assert.is_true(v.inputs.used:IsShown())
      assert.equal("0", v.inputs.used:GetText())
      fill(v, { used = "250" })
      v.saveButton:Click()
      assert.matches("up to the number not sold", v.preview:GetText())
      fill(v, { used = "50" })
      v.saveButton:Click()
      assert.equal(50, inv.used)
      assert.equal("150", v.rows[1][2]:GetText())
      v.newButton:Click()
      assert.is_false(v.inputs.used:IsShown(), "not on a new investment")
    end)

    it("says in chat when a scan reaches the target, once, and badges the sidebar until the view is seen", function()
      local env, w, ns, v = openView()
      env.chat = {}
      env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, line) env.chat[#env.chat + 1] = line end }
      ns.investments:add({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000, high = 1400,
        t = env.now })
      sidebarButton(w, "ledger"):Click()
      -- Prices already on hand (an older scan) never alert: not on a redraw, not when the window opens.
      ns.prices:recordScan("/1/Horde", env.now,
        { { item = "i:2452", name = "Swiftthistle", count = 1, buyout = 1020 } })
      w:renderMaterials()
      w:render()
      assert.equal(0, #env.chat)
      env.auctions = { { name = "Swiftthistle", count = 1, buyout = 1020, itemID = 2452 } }
      w:startScan()
      env.runTimers()
      assert.equal(1, #env.chat)
      assert.matches("Swiftthistle is 10s 20c: start selling %(target 10s to 14s, 200 left%)%.", env.chat[1])
      assert.matches("Investments  |c%x+1|r", sidebarButton(w, "investments"):GetText())
      w:priceAlerts()
      assert.equal(1, #env.chat, "only once")
      sidebarButton(w, "investments"):Click()
      assert.equal("Investments", sidebarButton(w, "investments"):GetText())
      assert.equal(0, ns.investments:unseen())
      assert.is_true(v.panel:IsShown())
    end)

    it("says in chat on login when the sell-by date is close", function()
      local env, w, ns = openView()
      env.chat = {}
      env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, line) env.chat[#env.chat + 1] = line end }
      ns.investments:add({ name = "Arthas' Tears", n = 60, cost = 1400, low = 2000, sellBy = env.now + 2 * DAY,
        t = env.now })
      env.fire("PLAYER_LOGIN")
      assert.equal(1, #env.chat)
      assert.matches("Arthas' Tears: sell by .+, 2 days left %(60 left%)%.", env.chat[1])
      assert.equal("investments", w.model.view)
    end)

    it("posts the units left from the detail pane, switching Post to All items (#313)", function()
      local env, w, ns, v = openView()
      ns.posting:setFilter("mats")
      env.containers[0] = {
        { itemID = 10940, count = 5, name = "Strange Dust" },
        { itemID = 2452, count = 200, name = "Swiftthistle" },
      }
      env.listings[2452], env.listings[10940] = {}, {}
      ns.investments:add({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000, high = 1400,
        t = env.now })
      v:render()
      v.rows[1].button:Click()
      assert.is_true(v.postButton:IsShown())
      assert.equal("Post 200", v.postButton:GetText())
      v.postButton:Click()
      env.runTimers()
      assert.equal("post", w.model.view)
      assert.equal("all", w.postView.queue.filter)
      assert.equal("mats", w.postView:filter(), "the saved filter stays")
      assert.equal("i:2452", w.postView.selected)
      assert.equal("Swiftthistle", w.detailTitle:GetText())
      assert.matches("^Post next: Swiftthistle,", w.postView.postButton:GetText())
      w.postView.postButton:Click()
      assert.same({ bag = 0, slot = 2 }, env.posts[1].loc, "the Swiftthistle stack")
    end)

    it("says so in Post when the investment's item isn't in the bags", function()
      local env, w, ns, v = openView()
      env.containers[0] = { { itemID = 10940, count = 5, name = "Strange Dust" } }
      env.listings[10940] = {}
      ns.investments:add({ name = "Swiftthistle", item = 2452, n = 200, cost = 520, low = 1000, high = 1400,
        t = env.now })
      v:render()
      v.rows[1].button:Click()
      v.postButton:Click()
      env.runTimers()
      assert.is_nil(w.postView.selected)
      assert.equal("Swiftthistle isn't in your bags.", w.postView.status:GetText())
      w.postView:focus(10940, "Strange Dust")
      w.postView:render()
      assert.equal("i:10940", w.postView.selected)
      assert.not_matches("isn't in your bags", w.postView.status:GetText())
    end)

    it("has no Post button without an item or units left", function()
      local env, _, ns, v = openView()
      ns.investments:add({ name = "Mystery Herb", n = 10, cost = 100, low = 200, high = 300, t = env.now })
      v:render()
      v.rows[1].button:Click()
      assert.is_false(v.postButton:IsShown(), "no item id")
      local sold = ns.investments:add({ name = "Swiftthistle", item = 2452, n = 10, cost = 100, low = 200,
        high = 300, t = env.now })
      ns.investments:update(sold.id, { used = 10 })
      v.tab = "done"
      v:render()
      v.rows[1].button:Click()
      assert.is_false(v.postButton:IsShown(), "nothing left")
    end)

    it("keeps the list's column headings on the list after laying it out (#323)", function()
      local _, _, _, v = openView()
      for _, pair in ipairs({ { v.rows, v.list }, { v.buyRows, v.buyList } }) do
        local rows, list = pair[1], pair[2]
        for c = 1, #rows.header do
          local point = rows.header[c].points.TOPLEFT
          assert.equal(list, point and point.rel, "heading " .. c)
          assert.is_nil(rows.header[c].points.LEFT, "not laid out as a row")
        end
        local last = rows[#rows]
        assert.equal(last.button, last[1].points.LEFT.rel, "the last row is laid out too")
      end
    end)

    it("puts the empty-list text below the column headings, and the headings below the totals", function()
      local _, _, _, v = openView()
      local heading = -v.list.points.TOPLEFT.y - v.rows.header[1].points.TOPLEFT.y
      assert.is_true(heading >= -v.totals.points.TOPLEFT.y + 14, "headings clear the totals line")
      assert.is_true(-v.empty.points.TOPLEFT.y >= heading + 14, "the empty text clears the headings")
    end)

    it("opens the form pre-filled from another view", function()
      local _, w, _, v = openView()
      sidebarButton(w, "ledger"):Click()
      v:newFrom({ item = 2452, name = "Swiftthistle", n = 40, cost = 510 })
      assert.equal("investments", w.model.view)
      assert.is_true(v.form:IsShown())
      assert.equal("40", v.inputs.n:GetText())
      assert.equal("5s 10c", v.inputs.cost:GetText())
    end)

    it("hides its form when another view is shown", function()
      local _, w, _, v = openView()
      v.newButton:Click()
      sidebarButton(w, "ledger"):Click()
      assert.is_false(v.form:IsShown())
      assert.is_false(v.saveButton:IsShown())
    end)
  end)

  describe("Buy orders view", function()
    local function openView()
      local env, w, ns = setup()
      env.date, env.time = os.date, os.time
      env.now = os.time({ year = 2026, month = 12, day = 3, hour = 8 })
      ns.buyOrders = ns.BuyOrders.new({})
      ns.prices:recordScan("/1/Horde", env.now - 240, {
        { item = "i:2452", name = "Swiftthistle", count = 1, buyout = 510 },
        { item = "i:3356", name = "Kingsblood", count = 1, buyout = 2400 },
      })
      env.openAuctionHouse()
      env.runTimers()
      sidebarButton(w, "orders"):Click()
      return env, w, ns, sessionView(w, w.buyOrdersView)
    end
    local function fill(v, values)
      for k, text in pairs(values) do v.inputs[k]:SetText(text) end
    end

    it("is Snipe's Orders tab, where Shopping lists was (#462)", function()
      local _, w = setup()
      assert.equal("Snipe", w.model:label("orders"))
      assert.is_nil(w.buttons.shopping)
    end)

    it("puts the headings just under the buttons and the empty-list text below the headings", function()
      local _, _, _, v = openView()
      local heading = -v.list.points.TOPLEFT.y - v.rows.header[1].points.TOPLEFT.y
      local buttons = -v.newButton.points.TOPRIGHT.y + v.newButton:GetHeight()
      assert.is_true(heading >= buttons + 8, "headings clear the buttons")
      assert.is_true(heading <= buttons + 16, "headings sit just under the buttons")
      assert.is_true(-v.empty.points.TOPLEFT.y >= heading + 14, "the empty text clears the headings")
    end)

    it("shows how often each order is checked, and gives that column up first in the narrowest list (#463)",
      function()
      local env, w, ns = openView()
      local v = w.buyOrdersView
      ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
      v:render()
      assert.matches("^%d+[sm]$", v.rows[1][8]:GetText(), "a ticked order: time between checks")
      assert.is_true(v.rows[1][8]:IsShown())
      assert.equal("Orders 1", w.snipeHub.buttons.orders:GetText(), "the tab counts it without a session")
      v:setOn(1, false)
      assert.equal("|cff9d9d9dOff|r", v.rows[1][8]:GetText())
      assert.equal("Orders", w.snipeHub.buttons.orders:GetText(), "unticking updates the tab")
      drag(env, w.paneDivider, 500, 0)
      local status = v.rows[1][7]
      assert.is_true(status.points.LEFT.x + status.width <= 420 - 22, "Status still fits the narrowest list")
      assert.is_false(v.rows[1][8]:IsShown(), "Every gives way")
      assert.is_false(v.rows.header[8]:IsShown())
      drag(env, w.paneDivider, 0, 500)
      assert.is_true(v.rows[1][8]:IsShown(), "and comes back when the pane is narrower")
    end)

    it("gives every heading room for one line, with the columns evenly 4 apart", function()
      local _, _, ns = openView()
      local columns = ns.BuyOrdersView.COLUMNS
      for i = 3, #columns do
        local col, before = columns[i], columns[i - 1]
        assert.is_true(col[3] >= 7 * #col[1], col[1] .. " fits on one line")
        assert.equal(before[2] + before[3] + 4, col[2], col[1] .. " sits 4 after " .. before[1])
      end
    end)

    it("keeps every row on one line, with room for gold amounts (#437)", function()
      local env, w, ns, v = openView()
      ns.buyOrders:add({ name = "Lesser Nether Essence", item = 11174, max = 457233, n = 20, budget = 9149900 })
      v:render()
      assert.equal("45g 72s", v.rows[1][3]:GetText(), "Max each drops copper once there is gold")
      assert.equal("0c / 914g 99s", v.rows[1][5]:GetText())
      -- About 6.2 per digit or letter and 2.5 per space in the row font ("0c / 30g 0s" is 57 on the #437 screenshot).
      local function width(text) local _, spaces = text:gsub(" ", ""); return (#text - spaces) * 6.2 + spaces * 2.5 end
      local columns = ns.BuyOrdersView.COLUMNS
      assert.is_true(columns[3][3] >= width("999g 99s"), "Max each")
      assert.is_true(columns[4][3] >= width("200/200"), "Bought")
      assert.is_true(columns[5][3] >= width("99g 99s / 999g 99s"), "Spent")
      assert.is_true(columns[6][3] >= width("999g 99s"), "Cheapest")
      assert.is_true(columns[7][3] >= width("200 ready"), "Status")
      for _, cells in ipairs(v.rows) do
        for i = 1, #columns do
          assert.is_false(cells[i].wordWrap, "cell " .. i .. " does not wrap")
        end
      end
      drag(env, w.paneDivider, 500, 0)
      local last = v.rows[1][7]
      assert.is_true(last.points.LEFT.x + last.width <= 420 - 22, "still fits the narrowest list")
    end)

    it("starts empty, with New order and Start", function()
      local _, w, _, v = openView()
      assert.is_true(w.buyOrdersPanel:IsShown())
      assert.is_true(v.empty:IsShown())
      assert.is_false(v.rows[1].button:IsShown())
      assert.equal("Buy orders", w.detailTitle:GetText())
      v.startButton:Click()
      assert.is_falsy(v.running)
      assert.matches("Tick a target, an item snipe, a buy order or the vendor sweep first",
        w.snipeEngine.status:GetText())
    end)

    it("adds an order from the form, with the limit that stops it first", function()
      local _, w, ns, v = openView()
      v.newButton:Click()
      assert.equal("New order", w.detailTitle:GetText())
      assert.is_true(v.form:IsShown())
      fill(v, { name = "swiftthistle", max = "5s 50c", n = "200", budget = "10g" })
      v:renderPreview()
      assert.matches("Cheapest 5s 10c", v.itemPrices:GetText())
      assert.matches("The budget stops it first: about 181 at 5s 50c", v.preview:GetText())
      v.saveButton:Click()
      assert.is_false(v.form:IsShown())
      local o = ns.buyOrders:list()[1]
      assert.same({ "Swiftthistle", 2452, 550, 200, 100000, true }, { o.name, o.item, o.max, o.n, o.budget, o.on })
      local row = v.rows[1]
      assert.equal("Swiftthistle", row[2]:GetText())
      assert.equal("5s 50c", row[3]:GetText())
      assert.equal("0/200", row[4]:GetText())
      assert.equal("5s 10c", row[6]:GetText())
      assert.matches("Waiting", row[7]:GetText())
      assert.is_true(row.check:GetChecked())
      assert.equal("Swiftthistle", w.detailTitle:GetText(), "the new order is selected")
      assert.matches("Bought: |r0 of 200", w.detailBody:GetText())
    end)

    it("says what is wrong with the form and keeps it open", function()
      local _, _, ns, v = openView()
      v.newButton:Click()
      fill(v, { name = "Peacebloom", max = "1s", n = "10", budget = "1g" })
      v.saveButton:Click()
      assert.is_true(v.form:IsShown())
      assert.matches("your scans have seen", v.preview:GetText())
      fill(v, { name = "Swiftthistle", max = "5s", n = "10", budget = "4s" })
      v.saveButton:Click()
      assert.matches("at least one at your max", v.preview:GetText())
      assert.same({}, ns.buyOrders:list())
      v.cancelButton:Click()
      assert.is_false(v.form:IsShown())
    end)

    it("ticks an order off and on", function()
      local _, _, ns, v = openView()
      local o = ns.buyOrders:add({ name = "Kingsblood", item = 3356, max = 2000, n = 80, budget = 160000 })
      v:render()
      v.rows[1].check:Click()
      assert.is_false(o.on)
      assert.matches("Off", v.rows[1][7]:GetText())
      v.rows[1].check:Click()
      assert.is_true(o.on)
    end)

    it("shows a filled order with what it cost, renews and deletes it", function()
      local env, w, ns, v = openView()
      local o = ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
      ns.buyOrders:bought(o.id, 188, 99640, env.now)
      v:render()
      assert.matches("Filled", v.rows[1][7]:GetText())
      v.rows[1].button:Click()
      assert.matches("Filled: budget reached", w.detailBody:GetText())
      assert.matches("Average each: |r5s 30c", w.detailBody:GetText())
      assert.matches("Buys: |rDec 3", w.detailBody:GetText())
      v.renewButton:Click()
      assert.same({ 0, 0 }, { o.bought, o.spent })
      v.deleteButton:Click()
      assert.equal("Sure?", v.deleteButton:GetText())
      v.deleteButton:Click()
      assert.same({}, ns.buyOrders:list())
    end)

    it("edits an order's limits but not its item once it has bought some", function()
      local env, _, ns, v = openView()
      local o = ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
      v:render()
      v.rows[1].button:Click()
      v.editButton:Click()
      assert.equal("5s 50c", v.inputs.max:GetText())
      fill(v, { max = "6s" })
      v.saveButton:Click()
      assert.equal(600, o.max)
      ns.buyOrders:bought(o.id, 10, 5000, env.now)
      v.editButton:Click()
      fill(v, { name = "Kingsblood" })
      v.saveButton:Click()
      assert.matches("Make a new order", v.preview:GetText())
      assert.equal(2452, o.item)
    end)

    it("refuses an edit to a name the scans don't know, instead of keeping the old item", function()
      local _, _, ns, v = openView()
      local o = ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
      v:render()
      v.rows[1].button:Click()
      v.editButton:Click()
      fill(v, { name = "Swiftthistel" })
      v.saveButton:Click()
      assert.matches("your scans have seen", v.preview:GetText())
      assert.same({ "Swiftthistle", 2452 }, { o.name, o.item })
    end)

    it("ticks the right order when the list is scrolled", function()
      local _, _, ns, v = openView()
      for i = 1, 26 do
        ns.buyOrders:add({ name = "Item " .. i, item = 3356, max = 100, n = 1, budget = 100 })
      end
      v:render()
      v:scroll(6)
      assert.equal("Item 7", v.rows[1][2]:GetText())
      v.rows[1].check:Click()
      assert.is_false(ns.buyOrders:list()[7].on)
      assert.is_true(ns.buyOrders:list()[1].on)
    end)

    it("shows new prices after a scan", function()
      local env, w, ns, v = openView()
      ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
      v:render()
      ns.prices:recordScan("/1/Horde", env.now, { { item = "i:2452", name = "Swiftthistle", count = 1, buyout = 480 } })
      w:renderMaterials()
      assert.equal("4s 80c", v.rows[1][6]:GetText())
    end)

    it("has a resizable detail pane, and lays the list out for it", function()
      local env, w, _, v = openView()
      assert.is_true(w.paneDivider:IsShown())
      drag(env, w.paneDivider, 500, 0)
      assert.equal(420, w.detailPanel:GetWidth())
      assert.equal(420, w.buyOrdersPanel:GetWidth())
      local last = v.rows[1][7]
      assert.is_true(last.points.LEFT.x + last.width <= 420 - 22, "the last column stays clear of the scroll bar")
    end)

    describe("buying", function()
      local function running(opts)
        opts = opts or {}
        local env, w, ns, v = openView()
        env.money = opts.money or 1000000
        local o = ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = opts.n or 200,
          budget = 100000 })
        env.listings[2452] = opts.listings or { { unitPrice = 510, quantity = 30 }, { unitPrice = 540, quantity = 10 },
          { unitPrice = 600, quantity = 99 } }
        -- The auction house's quote: cheapest first over what is listed now.
        env.quote = function(_, qty)
          local total, left = 0, qty
          for _, r in ipairs(env.listings[2452]) do
            local take = math.min(left, r.quantity)
            total, left = total + take * r.unitPrice, left - take
          end
          return math.floor(total / qty), total
        end
        v.startButton:Click()
        env.runTimers()
        return env, w, ns, v, o
      end

      it("checks the ticked orders and puts what is at or under max on the card", function()
        local _, w, _, v = running()
        assert.is_true(v.running)
        assert.equal("Stop", v.startButton:GetText())
        assert.matches("Checking 1 order%. Swiftthistle just now%.", v.status:GetText())
        assert.matches("40 ready", v.rows[1][7]:GetText())
        assert.equal("Next buy", w.detailTitle:GetText())
        assert.matches("40 units", v.cardText:GetText())
        assert.matches("Listed at: |r5s 10c to 5s 40c", v.cardText:GetText())
        assert.equal("Buy 40 for 2g 7s 0c", v.buyButton:GetText())
      end)

      it("buys the card when the quote matches, and books it", function()
        local env, _, ns, v, o = running()
        v.buyButton:Click()
        env.runTimers()
        assert.same({ { itemID = 2452, quantity = 40 } }, env.commodityBuys)
        assert.same({ 40, 20700 }, { o.bought, o.spent })
        assert.matches("Bought 40 Swiftthistle for 2g 7s 0c%.", v.logText:GetText())
        assert.equal("2g 7s 0c", v.spentText:GetText())
        assert.same({ unit = 518, units = 40 }, ns.purchases:paid("i:2452", nil, 40))
      end)

      it("cancels a quote that doesn't match the card, and checks again", function()
        local env, _, _, v, o = running()
        -- The planned rows sold; a cheap row and dearer ones took their place.
        env.listings[2452] = { { unitPrice = 100, quantity = 20 }, { unitPrice = 600, quantity = 99 } }
        v.buyButton:Click()
        env.runTimers()
        assert.same({}, env.commodityBuys)
        assert.equal(1, env.quoteCancelled)
        assert.equal(0, o.bought)
        assert.matches("Not bought: 40 Swiftthistle now cost 1g 40s 0c, not 2g 7s 0c%.", v.logText:GetText())
        env.runTimers(1)
        assert.matches("20 units", v.cardText:GetText(), "checked again: only the cheap row is under max")
      end)

      it("buys with a mouse wheel notch over the view", function()
        local env, _, _, v, o = running()
        v.panel.scripts.OnMouseWheel(v.panel, -1)
        env.runTimers()
        assert.equal(40, o.bought)
      end)

      it("never goes under the gold to keep", function()
        local _, _, ns, v = running({ money = 501000 + 1020 })
        ns.SnipeView.settings(ns).keep = 500000
        v:stop()
        v.startButton:Click()
        v.env.runTimers()
        assert.matches("3 units", v.cardText:GetText(), "1g 10s 20c above the floor buys 3 at 5s 10c")
      end)

      it("holds checks while the pointer is on the card", function()
        local env, _, _, v = running()
        local searches = #env.searches
        v.card.mouseOver = true
        env.runTimers(3)
        assert.equal(searches, #env.searches)
        v.card.mouseOver = false
        env.runTimers(1)
        assert.is_true(#env.searches > searches)
      end)

      it("works the card out again when the gold to keep changes", function()
        local _, _, _, v = running()
        v:setKeep("99g 89s 80c") -- 10s 20c above the floor
        assert.matches("2 units", v.cardText:GetText())
        assert.equal("Buy 2 for 10s 20c", v.buyButton:GetText())
      end)

      it("shows a card that changed instead of buying it", function()
        local env, _, _, v, o = running()
        env.money = 1020 -- spent elsewhere since the card came up
        v.buyButton:Click()
        env.runTimers()
        assert.same({}, env.commodityBuys)
        assert.is_nil(env.quoted)
        assert.equal(0, o.bought)
        assert.matches("The card changed", v.cardText:GetText())
        assert.equal("Buy 2 for 10s 20c", v.buyButton:GetText())
      end)

      it("drops the card when its order is unticked", function()
        local env, _, _, v = running()
        v:setOn(1, false)
        assert.is_nil(v.cardId)
        v.buyButton:Click()
        env.runTimers()
        assert.is_nil(env.quoted)
      end)

      it("waits on a buy with no answer, and books a late success once", function()
        local env, _, _, v, o = running()
        local confirm = env.C_AuctionHouse.ConfirmCommoditiesPurchase
        env.C_AuctionHouse.ConfirmCommoditiesPurchase = function(id, n)
          env.commodityBuys[#env.commodityBuys + 1] = { itemID = id, quantity = n } -- and no answer
        end
        v.buyButton:Click()
        env.runTimers(11)
        assert.equal(0, o.bought)
        assert.matches("No answer from the auction house", v.logText:GetText())
        assert.is_nil(v.cardId, "the order waits for the answer, so it has no card")
        v:buy()
        assert.equal(1, #env.commodityBuys)
        env.C_AuctionHouse.ConfirmCommoditiesPurchase = confirm
        env.fire("COMMODITY_PURCHASE_SUCCEEDED")
        env.runTimers(1)
        assert.equal(40, o.bought)
        assert.equal(20700, o.spent)
        assert.is_nil(v.unsure[o.id])
      end)

      -- The auction house's throttle closes once the quote is asked for, so the confirm waits.
      local function throttleOnQuote(env)
        local quote = env.quote
        env.quote = function(...)
          env.throttled = true
          return quote(...)
        end
      end

      it("cancels a quote whose new price no longer matches while its confirm waits", function()
        local env, _, _, v, o = running()
        throttleOnQuote(env)
        v.buyButton:Click()
        env.runTimers()
        assert.same({}, env.commodityBuys)
        env.fire("COMMODITY_PRICE_UPDATED", 700, 28000) -- dearer rows took the planned ones' place
        env.throttled = false
        env.runTimers(4)
        assert.same({}, env.commodityBuys)
        assert.equal(1, env.quoteCancelled)
        assert.equal(0, o.bought)
        assert.matches("now cost 2g 80s 0c, not 2g 7s 0c", v.logText:GetText())
      end)

      it("drops a quote not yet confirmed on Stop", function()
        local env, _, _, v, o = running()
        throttleOnQuote(env)
        v.buyButton:Click()
        env.runTimers()
        v.startButton:Click()
        env.throttled = false
        env.runTimers(4)
        assert.same({}, env.commodityBuys)
        assert.equal(1, env.quoteCancelled)
        assert.equal(0, o.bought)
      end)

      it("lets buying go on after a late refusal of a buy with no answer", function()
        local env, _, ns, v, o = running()
        local confirm = env.C_AuctionHouse.ConfirmCommoditiesPurchase
        env.C_AuctionHouse.ConfirmCommoditiesPurchase = function(id, n)
          env.commodityBuys[#env.commodityBuys + 1] = { itemID = id, quantity = n }
        end
        v.buyButton:Click()
        env.runTimers(11)
        assert.is_not_nil(ns.browseAPI.lateCommodity)
        env.fire("COMMODITY_PURCHASE_FAILED")
        assert.is_nil(ns.browseAPI.lateCommodity)
        env.C_AuctionHouse.ConfirmCommoditiesPurchase = confirm
        assert.equal(0, o.bought)
      end)

      it("scrolls instead of buying on a wheel notch while the form is open", function()
        local env, _, _, v, o = running()
        v.newButton:Click()
        v.panel.scripts.OnMouseWheel(v.panel, -1)
        env.runTimers()
        assert.equal(0, o.bought)
        assert.is_nil(env.quoted)
      end)

      it("holds checks while a full scan runs", function()
        local env, _, _, v = running()
        local searches = #env.searches
        v.addon.auctionAPI.pending = true
        env.runTimers(3)
        assert.equal(searches, #env.searches)
        v.addon.auctionAPI.pending = nil
        env.runTimers(1)
        assert.is_true(#env.searches > searches)
      end)

      it("stops once every ticked order is filled", function()
        local env, w, _, v, o = running({ n = 40 })
        v.buyButton:Click()
        env.runTimers(1)
        assert.is_true(o.bought == 40)
        assert.is_false(v.running)
        assert.matches("Nothing ticked is left to check", w.snipeEngine.status:GetText())
      end)

      it("stops when the auction house closes", function()
        local env, w, _, v = running()
        env.CloseAuctionHouse()
        assert.is_false(v.running)
        assert.matches("auction house closed", w.snipeEngine.status:GetText())
      end)
    end)

    describe("linked to an investment (#317)", function()
      local SWIFT = { name = "Swiftthistle", max = "5s 50c", n = "200", budget = "10g" }
      local function withInvestments()
        local env, w, ns, v = openView()
        ns.investments = ns.Investments.new({})
        local inv = ns.investments:add({ name = "Swiftthistle", item = 2452, n = 0, cost = 0, low = 1000,
          high = 1200, sellBy = env.now + 6 * 86400, t = env.now })
        assert(ns.investments:add({ name = "Kingsblood", item = 3356, n = 0, cost = 0, low = 3000, high = 3600,
          t = env.now }))
        return env, w, ns, v, inv
      end

      it("offers None, the item's open investments and New", function()
        local _, _, _, v = withInvestments()
        v.newButton:Click()
        assert.same({ "None" }, fake.menuLabels(v.investDrop), "no item yet: nothing to link")
        fill(v, SWIFT)
        v:renderPreview()
        local labels = fake.menuLabels(v.investDrop)
        assert.equal(3, #labels)
        assert.equal("None", labels[1])
        assert.matches("^Swiftthistle, sell by ", labels[2])
        assert.equal("New: Swiftthistle", labels[3])
      end)

      it("links the picked investment on save, and None unlinks", function()
        local _, w, ns, v, inv = withInvestments()
        v.newButton:Click()
        fill(v, SWIFT)
        v:renderPreview()
        fake.pick(v.investDrop, fake.menuLabels(v.investDrop)[2])
        v.saveButton:Click()
        local o = ns.buyOrders:list()[1]
        assert.equal(inv.id, o.investment)
        assert.is_true(v.investLink:IsShown())
        assert.matches("Investment: .*Swiftthistle, sell by ", v.investLink:GetText())
        v.investLink:Click()
        assert.equal("investments", w.model.view)
        assert.equal(inv.id, w.investmentsView.selected)
        sidebarButton(w, "orders"):Click()
        v:editSelected()
        fake.pick(v.investDrop, "None")
        v.saveButton:Click()
        assert.is_nil(o.investment)
        assert.is_false(v.investLink:IsShown())
      end)

      it("New saves the order, opens the Investments form, and links on its save only", function()
        local _, w, ns, v = withInvestments()
        v.newButton:Click()
        fill(v, SWIFT)
        v:renderPreview()
        fake.pick(v.investDrop, "New: Swiftthistle")
        v.saveButton:Click()
        local o = ns.buyOrders:list()[1]
        assert.is_not_nil(o)
        assert.is_nil(o.investment)
        assert.equal("investments", w.model.view)
        local iv = w.investmentsView
        assert.equal(2452, iv.editing.item)
        iv.cancelButton:Click()
        assert.is_nil(o.investment, "cancelling leaves it unlinked")
        -- Again, saved this time.
        sidebarButton(w, "orders"):Click()
        v.selected = o.id
        v:editSelected()
        fake.pick(v.investDrop, "New: Swiftthistle")
        v.saveButton:Click()
        iv.inputs.low:SetText("10s")
        iv.inputs.high:SetText("12s")
        iv.saveButton:Click()
        assert.is_nil(iv.message)
        assert.is_not_nil(o.investment)
        assert.equal("Swiftthistle", ns.investments:get(o.investment).name)
      end)

      it("drops a pick of another item when the item changes", function()
        local _, _, ns, v = withInvestments()
        v.newButton:Click()
        fill(v, SWIFT)
        v:renderPreview()
        fake.pick(v.investDrop, fake.menuLabels(v.investDrop)[2])
        fill(v, { name = "Kingsblood" })
        v:renderPreview()
        assert.equal("none", v.editing.investment)
        v.saveButton:Click()
        assert.is_nil(ns.buyOrders:list()[1].investment)
      end)

      it("adds each buy to the investment once, and unlinks when it was deleted", function()
        local env, _, ns, v, inv = withInvestments()
        local o = ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
        ns.buyOrders:link(o.id, inv.id)
        v:booked(o, 40, 20700)
        assert.equal(40, inv.n)
        assert.equal(518, inv.cost)
        assert.equal(1, #inv.buys)
        local ledgerBuys = ns.investments:buysOf(ns.ledger:entries(), "Swiftthistle")
        assert.equal(1, #ledgerBuys)
        assert.is_true(ledgerBuys[1].used, "the Ledger's record of the buy isn't offered again")
        ns.investments:remove(inv.id)
        v:booked(o, 10, 5100)
        assert.is_nil(o.investment)
        assert.matches("investment was deleted", table.concat(v.log, "\n"))
        assert.is_false(v.investLink:IsShown())
        env.runTimers()
      end)

      it("doesn't link an investment the New form saved for another item", function()
        local _, w, ns, v = withInvestments()
        v.newButton:Click()
        fill(v, SWIFT)
        v:renderPreview()
        fake.pick(v.investDrop, "New: Swiftthistle")
        v.saveButton:Click()
        local iv = w.investmentsView
        iv.inputs.name:SetText("Kingsblood")
        iv.editing.item = 3356
        iv.inputs.low:SetText("10s")
        iv.inputs.high:SetText("12s")
        iv.saveButton:Click()
        assert.is_nil(iv.message)
        assert.is_nil(ns.buyOrders:list()[1].investment)
      end)

      it("doesn't buy into an investment that sold out, and unlinks it", function()
        local _, _, ns, v, inv = withInvestments()
        local o = ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
        ns.buyOrders:link(o.id, inv.id)
        ns.investments:addBuy(inv.id, 10, 5000, v:now() - 120)
        -- All 10 sold since the last redraw: the buy syncs the sale first.
        ns.ledger:sale({ t = v:now() - 60, char = "Me", name = "Swiftthistle", n = 10, money = 12000, cut = 600 })
        v:booked(o, 5, 2500)
        assert.equal(10, inv.n)
        assert.is_nil(o.investment)
        assert.matches("sold out or for another item", table.concat(v.log, "\n"))
      end)

      it("unlinks when Investments refuses the buy", function()
        local _, _, ns, v, inv = withInvestments()
        local o = ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
        ns.buyOrders:link(o.id, inv.id)
        ns.investments.addBuy = function() return nil, "closed" end
        v:booked(o, 5, 2500)
        assert.is_nil(o.investment)
        assert.matches("sold out or for another item", table.concat(v.log, "\n"))
      end)

      it("keeps the link on an edit while the client can't name the item yet", function()
        local env, _, ns, v = withInvestments()
        local inv = ns.investments:add({ name = "Peacebloom", item = 2447, n = 0, cost = 0, low = 200, high = 300,
          t = env.now })
        local o = ns.buyOrders:add({ name = "Peacebloom", item = 2447, max = 100, n = 20, budget = 5000 })
        ns.buyOrders:link(o.id, inv.id)
        v.selected = o.id
        v:editSelected()
        v.inputs.max:SetText("1s 20c")
        v:renderPreview()
        v.saveButton:Click()
        assert.equal(120, o.max)
        assert.equal(inv.id, o.investment)
      end)

      it("doesn't offer New while an Investments form is open", function()
        local _, w, _, v = withInvestments()
        w.investmentsView:newFrom({ name = "Draft" })
        sidebarButton(w, "orders"):Click()
        v.newButton:Click()
        fill(v, SWIFT)
        v:renderPreview()
        local labels = fake.menuLabels(v.investDrop)
        assert.equal("None", labels[1])
        assert.is_not.equal("New: Swiftthistle", labels[#labels])
      end)

      it("hides the pick and the link without Investments", function()
        local _, w, ns, v = openView()
        ns.investments = nil
        w.investmentsView = nil
        v.newButton:Click()
        assert.is_false(v.investDrop:IsShown())
        fill(v, SWIFT)
        v.saveButton:Click()
        local o = ns.buyOrders:list()[1]
        assert.is_nil(o.investment)
        v:booked(o, 10, 5100)
        assert.equal(10, o.bought)
      end)
    end)

    it("clears the detail panel when another view is shown", function()
      local _, w, _, v = openView()
      v.newButton:Click()
      sidebarButton(w, "ledger"):Click()
      assert.is_false(v.form:IsShown())
      assert.is_false(v.saveButton:IsShown())
    end)
  end)
end)

describe("Crafting profit view (#426)", function()
  local LNE, DUST, SALVAGER = 279900, 279901, 279985
  local function salvager(fields)
    local r = { id = 1001, name = "Arcane Salvager", learned = true, item = SALVAGER, made = 1,
      reagents = { { item = LNE, n = 1 }, { item = DUST, n = 2 } } }
    for k, v in pairs(fields or {}) do r[k] = v end
    return r
  end
  local function openView(scanAge)
    local env, w, ns = setup()
    env.date, env.time = os.date, os.time
    env.now = os.time({ year = 2026, month = 12, day = 10, hour = 10 })
    ns.recipes = ns.Crafting.new({})
    ns.vendorPrices = ns.VendorPrices.new({})
    ns.recipes:setProfession("Alt-6841", "Enchanting", {
      salvager(),
      salvager({ id = 1002, name = "Lesser Eternal Wand", item = 249232, learned = false,
        reagents = { { item = LNE, n = 3 } } }),
    }, env.now)
    ns.prices:recordScan("/1/Horde", env.now - (scanAge or 240), {
      { item = "i:" .. LNE, name = "Lesser Nether Essence", count = 1, buyout = 8800 },
      { item = "i:" .. DUST, name = "Vision Dust", count = 1, buyout = 800 },
      { item = "i:" .. SALVAGER, name = "Arcane Salvager", count = 1, buyout = 12500 },
      { item = "i:249232", name = "Lesser Eternal Wand", count = 1, buyout = 20000 },
    })
    env.openAuctionHouse()
    env.runTimers()
    sidebarButton(w, "crafting"):Click()
    return env, w, ns, w.craftingView
  end

  it("lists recipes by profit per craft, with crafter, cost, sale and profit", function()
    local _, w, ns, v = openView()
    assert.equal("Crafting profit", w.heading:GetText())
    assert.is_false(w.placeholder:IsShown())
    assert.equal("Arcane Salvager", v.rows[1][1]:GetText())
    assert.equal("Alt", v.rows[1][2]:GetText())
    assert.equal("1g 4s 0c", v.rows[1][3]:GetText())
    -- Posted 1c under the cheapest listing, after the cut (#473): 12499 less 5%.
    assert.equal("1g 18s 74c", v.rows[1][4]:GetText())
    assert.matches("%+14s 74c", v.rows[1][5]:GetText())
    assert.equal("Profit now", ns.CraftingView.COLUMNS[5][1])
    assert.is_true(#ns.CraftingView.FOOTER <= 92, "the footer fits on one line (#488)")
    assert.is_true(#ns.InvestmentsView.FOOTER <= 92, "so does Investments' (#488)")
    assert.matches("^|c%x+Lesser Eternal Wand|r$", v.rows[2][1]:GetText(), "grey when not learned")
    assert.matches("%-74s 1c", v.rows[2][5]:GetText())
    assert.matches("Prices 4 min ago.-%. .-2 of 2 recipes shown%.", v.status:GetText())
  end)

  it("hides losing recipes with Profitable only, and filters by search", function()
    local _, _, _, v = openView()
    v.profitableBox:SetChecked(true)
    v.profitableBox:Click()
    -- Click toggles the box in the fake client; read back whatever state it settled on.
    v.filters.profitable = true
    v:render()
    assert.equal("Arcane Salvager", v.rows[1][1]:GetText())
    assert.equal("", v.rows[2][1]:GetText())
    v.filters.profitable = false
    v.search = "wand"
    v:render()
    assert.matches("Lesser Eternal Wand", v.rows[1][1]:GetText())
    assert.equal("", v.rows[2][1]:GetText())
  end)

  it("shows a recipe's reagents and warns when a price moved away from market value", function()
    local env, w, ns, v = openView()
    ns.prices:recordScan("/1/Horde", env.now - 3 * 86400, {
      { item = "i:" .. LNE, name = "Lesser Nether Essence", count = 1, buyout = 5500 },
    })
    ns.prices:recordSeen("/1/Horde", env.now - 60, { [ "i:" .. LNE ] = { lowest = 8800, quantity = 5 } })
    v:show()
    v:selectRow(1)
    assert.equal("Arcane Salvager", w.detailTitle:GetText())
    local body = w.detailBody:GetText()
    assert.matches("1 x .- 88s 0c", body)
    assert.matches("2 x .- 8s 0c", body)
    assert.matches("Sells for %(posted at 1g 24s 99c, less 5%%%): |r1g 18s 74c\n", body)
    assert.matches("Profit now: |r|c%x+%+14s 74c", body)
    assert.is_nil(body:find("best times", 1, true), "no companion data: no Profit at best times")
  end)

  it("prices the product at market value, est., without a fresh listing, and adds Profit at best times (#473)",
    function()
    local env, w, ns, v = openView(2 * 3600)
    ns.SellTimesData = { version = 1, generated = env.now, market = "/1/Horde", days = 26, items = {
      [SALVAGER] = { sold = 40, price = 13000, best = 163, low = 14000, hints = { 168, 2 * 16 + 2 * 4 + 2 } },
      [LNE] = { buy = 27, buyDay = 2, buyLow = 7000 } } }
    v:show()
    v:selectRow(1)
    local body = w.detailBody:GetText()
    local mv = ns.prices:marketValue("/1/Horde", "i:" .. SALVAGER, env.now)
    assert.matches("Sells for %(market value " .. ns.Money.format(mv) .. ", less 5%%%): |r.- est%.", body)
    assert.matches("Profit now: |r|c%x+.-|r est%.", body)
    assert.matches(" est%.", v.rows[1][4]:GetText(), "the list marks it too")
    assert.matches(" est%.", v.rows[1][5]:GetText())
    local best = ns.Outlook.afterCut(13999) - (7000 + 2 * 800)
    assert.matches("Profit at best times: |r|c%x+%+" .. ns.Money.format(ns.TooltipPrices.round(best)), body)
  end)

  it("says how to fill the list before any profession is read", function()
    local _, w, ns, v = openView()
    ns.recipes = ns.Crafting.new({})
    v:show()
    assert.is_true(v.empty:IsShown())
    assert.matches("Open a profession window", v.empty:GetText())
    assert.equal("Crafting profit", w.detailTitle:GetText())
  end)

  it("checks prices older than 30 minutes on opening; Refresh checks all; vendor items never", function()
    local env, w, ns = setup()
    env.date, env.time = os.date, os.time
    env.now = os.time({ year = 2026, month = 12, day = 10, hour = 10 })
    ns.recipes = ns.Crafting.new({})
    ns.vendorPrices = ns.VendorPrices.new({})
    ns.recipes:setProfession("Alt-6841", "Enchanting", { salvager({ reagents = { { item = LNE, n = 1 },
      { item = 14341, n = 1 } } }) }, env.now)
    ns.prices:recordScan("/1/Horde", env.now - 3600, {
      { item = "i:" .. LNE, name = "Lesser Nether Essence", count = 1, buyout = 8000 },
    })
    env.listings[LNE] = { { unitPrice = 8800, quantity = 4 } }
    env.listings[SALVAGER] = { { unitPrice = 12500, quantity = 2 } }
    env.openAuctionHouse()
    env.runTimers()
    local before = #env.searches
    sidebarButton(w, "crafting"):Click()
    local v = w.craftingView
    assert.matches("Checking prices: 1 of 2", v.status:GetText())
    assert.is_false(v.refreshButton:IsEnabled())
    env.runTimers()
    assert.equal(before + 2, #env.searches, "the product and the essence, not the vendor Rune Thread")
    assert.matches("Prices just now", v.status:GetText())
    assert.equal(8800, ns.prices:current("/1/Horde", "i:" .. LNE).lowest)
    w:select("ledger")
    sidebarButton(w, "crafting"):Click()
    env.runTimers()
    assert.equal(before + 2, #env.searches, "fresh now")
    v.refreshButton:Click()
    env.runTimers()
    assert.equal(before + 4, #env.searches)
  end)

  it("checks only the recipes the filters show, losing ones too, and dates prices by them (#528)", function()
    local env, w, ns = setup()
    env.date, env.time = os.date, os.time
    env.now = os.time({ year = 2026, month = 12, day = 10, hour = 10 })
    ns.recipes = ns.Crafting.new({})
    ns.vendorPrices = ns.VendorPrices.new({})
    ns.craftingSettings = { filters = { learned = true, profitable = true } }
    ns.recipes:setProfession("Alt-6841", "Enchanting", {
      salvager({ reagents = { { item = LNE, n = 1 } } }),
      salvager({ id = 1002, name = "Lesser Eternal Wand", item = 249232, learned = false,
        reagents = { { item = DUST, n = 3 } } }),
    }, env.now)
    ns.prices:recordScan("/1/Horde", env.now - 5 * 3600, {
      { item = "i:" .. LNE, name = "Lesser Nether Essence", count = 1, buyout = 8000 },
      { item = "i:" .. DUST, name = "Vision Dust", count = 1, buyout = 800 },
      { item = "i:249232", name = "Lesser Eternal Wand", count = 1, buyout = 20000 },
    })
    -- The Salvager loses money at these prices: Profitable only hides it, but its prices are still checked.
    env.listings[LNE] = { { unitPrice = 8800, quantity = 4 } }
    env.listings[SALVAGER] = { { unitPrice = 5000, quantity = 2 } }
    env.openAuctionHouse()
    env.runTimers()
    local before = #env.searches
    sidebarButton(w, "crafting"):Click()
    local v = w.craftingView
    assert.matches("Checking prices: 1 of 2", v.status:GetText())
    env.runTimers()
    assert.equal(before + 2, #env.searches, "the learned Salvager and its essence, not the unlearned wand's")
    assert.matches("Prices just now", v.status:GetText(), "the unlearned wand's old prices don't count")
    assert.is_true(v.refreshButton:IsEnabled())
    v.filters.learned = false
    v:render()
    assert.matches("Prices 5 h ago", v.status:GetText())
    v.refreshButton:Click()
    env.runTimers()
    assert.equal(before + 6, #env.searches, "Refresh checks all four items shown now")
  end)

  it("ends a running price check on close without working the list out again per answer (#436)", function()
    local env, w, ns = setup()
    env.date, env.time = os.date, os.time
    env.now = os.time({ year = 2026, month = 12, day = 10, hour = 10 })
    ns.recipes = ns.Crafting.new({})
    ns.vendorPrices = ns.VendorPrices.new({})
    ns.recipes:setProfession("Alt-6841", "Enchanting", { salvager({ reagents = { { item = LNE, n = 1 },
      { item = DUST, n = 1 } } }) }, env.now)
    env.openAuctionHouse()
    env.runTimers()
    env.searchSilent = true -- no answers: the check's searches wait in the queue
    sidebarButton(w, "crafting"):Click()
    local v = w.craftingView
    assert.is_not_nil(v.checking)
    local data, passes = v.data, 0
    v.data = function(...) passes = passes + 1; return data(...) end
    env.CloseAuctionHouse()
    env.runTimers()
    assert.is_nil(v.checking)
    assert.is_true(passes <= 1, "worked out " .. passes .. " times on close")
  end)

  it("reads each item's price once per pass over the recipes (#436)", function()
    local _, _, ns, v = openView()
    local reads = {}
    local market = ns.prices.marketValue
    ns.prices.marketValue = function(db, key, item, now)
      reads[item] = (reads[item] or 0) + 1
      return market(db, key, item, now)
    end
    v.dirty = true
    v:cached()
    ns.prices.marketValue = market
    for item, n in pairs(reads) do assert.equal(1, n, item .. " read " .. n .. " times") end
    assert.is_not_nil(next(reads))
  end)

  it("makes buy orders for a recipe's reagents, less what the characters hold (#427)", function()
    local env, w, ns, v = openView()
    ns.buyOrders = ns.BuyOrders.new({})
    ns.characters:setCharacter("Alt-6841", { name = "Alt", faction = "Horde" })
    ns.characters:setPlace("Alt-6841", "bags", { { item = "i:" .. DUST, count = 6 } }, env.now)
    v:show()
    v:selectRow(1)
    assert.is_true(v.buyBox:IsShown())
    v.craftsBox:SetText("20")
    v.makeButton:Click()
    local orders = ns.buyOrders:list()
    assert.equal(2, #orders)
    assert.same({ LNE, 20, 8800, 176000 }, { orders[1].item, orders[1].n, orders[1].max, orders[1].budget })
    assert.same({ DUST, 34, 800 }, { orders[2].item, orders[2].n, orders[2].max })
    assert.matches("2 buy orders made for 20 crafts", v.buyNote:GetText())
    assert.is_true(v.openOrdersButton:IsShown())
    v.openOrdersButton:Click()
    assert.equal("orders", w.model.view)
    sidebarButton(w, "crafting"):Click()
    assert.is_not_nil(v.selected, "the recipe stays selected")
    v.makeButton:Click()
    assert.equal(2, #ns.buyOrders:list(), "the open orders already cover these crafts")
    assert.matches("Held or ordered already", v.buyNote:GetText())
  end)

  it("remembers the filter ticks and drop-downs in the saved settings (#490)", function()
    local env, w, ns = setup()
    ns.recipes = ns.Crafting.new({})
    ns.vendorPrices = ns.VendorPrices.new({})
    ns.recipes:setProfession("Alt-6841", "Enchanting", { salvager(),
      salvager({ id = 1002, name = "Lesser Eternal Wand", item = 249232, learned = false,
        reagents = { { item = LNE, n = 3 } } }) }, 1)
    ns.craftingSettings = { filters = { profitable = false, learned = true, profession = "Enchanting" } }
    env.openAuctionHouse()
    env.runTimers()
    sidebarButton(w, "crafting"):Click()
    local v = w.craftingView
    assert.is_true(v.learnedBox:GetChecked(), "the saved tick shows")
    assert.is_false(v.profitableBox:GetChecked())
    assert.equal("Arcane Salvager", v.rows[1][1]:GetText())
    assert.equal("", v.rows[2][1]:GetText(), "the unlearned recipe stays hidden")
    v.profitableBox:SetChecked(true)
    v.profitableBox:GetScript("OnClick")(v.profitableBox)
    assert.is_true(ns.craftingSettings.filters.profitable, "a tick is saved at once")
    v.learnedBox:SetChecked(false)
    v.learnedBox:GetScript("OnClick")(v.learnedBox)
    assert.is_false(ns.craftingSettings.filters.learned)
    assert.equal("Enchanting", ns.craftingSettings.filters.profession)
    v.searchBox:SetText("wand")
    v.searchBox:GetScript("OnTextChanged")(v.searchBox)
    assert.is_nil(ns.craftingSettings.filters.search, "the search text isn't saved")
  end)

  it("hides unlearned recipes with Learned, and shows the crafted item's tooltip on hover (#433)", function()
    local env, _, _, v = openView()
    v.filters.learned = true
    v:render()
    assert.is_true(v.learnedBox:GetChecked())
    assert.equal("Arcane Salvager", v.rows[1][1]:GetText())
    assert.equal("", v.rows[2][1]:GetText())
    local link
    env.GameTooltip = { SetOwner = function() end, Show = function() end, Hide = function() end,
      SetHyperlink = function(_, l) link = l end }
    v.rows[1].button:GetScript("OnEnter")(v.rows[1].button)
    assert.equal("item:279985", link)
  end)

  it("narrows the filters with the list so the search box never overlaps them (#433, #435)", function()
    local _, _, _, v = openView()
    v:layoutPanes(540)
    assert.equal(140, v.drops[1]:GetWidth(), "the profession drop-down grows so its label fits (#435)")
    assert.equal(116, v.drops[2]:GetWidth())
    local wide = v.searchBox:GetWidth()
    assert.is_true(wide >= 80 and wide <= 110, "the search box keeps at least 80")
    v:layoutPanes(520)
    assert.is_true(v.drops[1]:GetWidth() < 140 and v.drops[1]:GetWidth() >= 116)
    assert.equal(80, v.searchBox:GetWidth(), "it gives up room only down to 80")
    v:layoutPanes(420)
    assert.equal(84, v.drops[1]:GetWidth())
    local labels = 0
    for _, l in ipairs(v.filterLabels) do labels = labels + l:GetStringWidth() end
    local used = 2 * 84 + 6 + 2 * 26 + labels + 24 + 8
    assert.is_true(v.searchBox:GetWidth() <= 420 - used, "search fits beside the boxes")
  end)
end)

describe("Item snipe (#443)", function()
  local function setupItem()
    local env, w, ns = setup()
    env.now = 1765400000
    ns.itemSnipes = ns.ItemSnipes.new({})
    ns.prices:recordScan(w:market() or "/1/Horde", env.now - 240, {
      { item = "i:10", name = "Battleforge Shoulderpads", count = 1, buyout = 2000 },
    })
    env.openAuctionHouse()
    w:select("browse")
    env.guid = "Player-1"
    env.itemNames = { [10] = "Battleforge Shoulderpads", [20] = "Strange Dust", [30] = "Bandit Cinch" }
    env.browseResults = {
      { itemKey = { itemID = 10, itemLevel = 30 }, totalQuantity = 3, minPrice = 1250 },
      { itemKey = { itemID = 20, itemLevel = 0 }, totalQuantity = 34, minPrice = 98 },
    }
    env.listings[10] = { item = true,
      { auctionID = 7, buyoutAmount = 1500, minBid = 1180, timeLeft = 2, owners = { "Mirelle" } },
      { auctionID = 5, buyoutAmount = 1250, minBid = 900, timeLeft = 3, owners = { "Grukdar" } },
    }
    env.listings[20] = { { unitPrice = 98, quantity = 6 } }
    local view = w.browseView
    view.searchButton:Click()
    env.runTimers()
    return env, w, ns, view
  end
  local function open(view, env, name)
    for _, cells in ipairs(view.rows) do
      if cells[1]:GetText() == name then cells.button:Click() break end
    end
    env.runTimers()
    return view.item
  end

  it("is Snipe's Items tab (#462)", function()
    local _, w = setup()
    assert.equal("Snipe", w.model:label("itemsnipe"))
    local ids = {}
    for _, e in ipairs(w.model.SECTIONS[2].entries) do ids[#ids + 1] = e.id end
    assert.same({ "browse", "bids", "snipe" }, ids)
  end)

  it("starts empty and says how to add a snipe", function()
    local env, w = setupItem()
    w:select("itemsnipe")
    env.runTimers()
    local v = w.itemSnipeView
    assert.is_true(w.itemSnipePanel:IsShown())
    assert.is_true(v.empty:IsShown())
    assert.matches("press Snipe", v.empty:GetText())
    assert.equal("Item snipe", w.detailTitle:GetText())
  end)

  it("adds an item from its Browse page at 80% of market value, then lists it", function()
    local env, w, ns, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    local value = item.row.value
    assert.is_number(value)
    item.snipeButton:Click()
    local form = item.snipeForm
    assert.is_true(form.box:IsShown())
    assert.equal("Snipe this item", w.detailTitle:GetText())
    assert.matches("Market value", w.detailBody:GetText())
    assert.is_false(item.itemControls.buy:IsShown(), "the buy controls make room for the form")
    assert.equal(ns.Money.format(ns.ItemSnipes.defaultMax(value)), form.inputs.max:GetText())
    assert.is_true(form.modeBoxes.fixed:GetChecked())
    assert.equal("Add snipe", form.saveButton:GetText())
    form.saveButton:Click()
    assert.is_false(form.box:IsShown())
    local s = ns.itemSnipes:list()[1]
    assert.same({ "Battleforge Shoulderpads", { itemID = 10, itemLevel = 30, itemSuffix = 0 }, "fixed",
      ns.ItemSnipes.defaultMax(value) }, { s.name, s.key, s.mode, s.max })
    assert.is_nil(s.n)
    assert.matches("Sniping Battleforge Shoulderpads", item.messageText:GetText())
    w:select("itemsnipe")
    local v = w.itemSnipeView
    assert.matches("Battleforge Shoulderpads", v.rows[1][2]:GetText())
    assert.equal("0", v.rows[1][4]:GetText())
    assert.matches("Waiting", v.rows[1][6]:GetText())
    assert.is_true(v.rows[1].check:GetChecked())
  end)

  it("saves a % of market or any-price snipe with a count, and says what is wrong", function()
    local env, _, ns, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.snipeButton:Click()
    local form = item.snipeForm
    form.modeBoxes.percent:Click()
    assert.is_true(form.modeBoxes.percent:GetChecked())
    assert.is_false(form.modeBoxes.fixed:GetChecked())
    form.inputs.pct:SetText("abc")
    form.saveButton:Click()
    assert.matches("share of market value", form.hint:GetText())
    form.inputs.pct:SetText("70")
    form.inputs.n:SetText("2")
    form:render()
    assert.matches("today", form.todayText:GetText())
    form.saveButton:Click()
    local s = ns.itemSnipes:list()[1]
    assert.same({ "percent", 70, 2 }, { s.mode, s.pct, s.n })
    -- Snipe again on the same item edits it.
    item.snipeButton:Click()
    assert.equal("Edit snipe", item.window.detailTitle:GetText())
    assert.is_true(form.modeBoxes.percent:GetChecked())
    form.modeBoxes.any:Click()
    form.inputs.n:SetText("")
    form.saveButton:Click()
    assert.equal(1, #ns.itemSnipes:list())
    assert.same({ "any" }, { s.mode })
    assert.is_nil(s.n)
  end)

  it("makes a Buy order for a stackable item instead", function()
    local env, w, ns, view = setupItem()
    local item = open(view, env, "Strange Dust")
    item.snipeButton:Click()
    assert.equal("orders", w.model.view)
    local orders = w.buyOrdersView
    assert.is_true(orders.form:IsShown())
    assert.equal("Strange Dust", orders.inputs.name:GetText())
    assert.same({}, ns.itemSnipes:list())
  end)

  it("matches only the suffix you viewed", function()
    local env, w, ns, view = setupItem()
    env.browseResults = { { itemKey = { itemID = 30, itemLevel = 25, itemSuffix = 596 }, totalQuantity = 1,
      minPrice = 900 } }
    env.listings[30] = { item = true, { auctionID = 3, buyoutAmount = 900, minBid = 800, timeLeft = 2 } }
    view.searchButton:Click()
    env.runTimers()
    local item = open(view, env, "Bandit Cinch")
    item.snipeButton:Click()
    assert.matches("Only this version", item.snipeForm.hint:GetText())
    item.snipeForm.inputs.max:SetText("8s")
    item.snipeForm.saveButton:Click()
    assert.same({ itemID = 30, itemLevel = 25, itemSuffix = 596 }, ns.itemSnipes:list()[1].key)
    assert.is_false(item.snipeForm.box:IsShown(), "the form closed")
    assert.is_truthy(w)
  end)

  it("refuses a bad max on an edit instead of keeping the old one, and Cancel keeps the snipe", function()
    local env, w, ns = setupItem()
    local s = ns.itemSnipes:add({ name = "Battleforge Shoulderpads", key = { itemID = 10, itemLevel = 30 },
      mode = "fixed", max = 1500 })
    w:select("itemsnipe")
    local v = w.itemSnipeView
    v.rows[1].button:Click()
    v.editButton:Click()
    v.form.inputs.max:SetText("abc")
    v.form.saveButton:Click()
    assert.is_true(v.form.box:IsShown(), "the form stays open")
    assert.matches("most to pay", v.form.hint:GetText())
    assert.equal(1500, s.max)
    v.form.cancelButton:Click()
    assert.is_false(v.form.box:IsShown())
    assert.equal(1500, s.max)
    assert.is_truthy(env)
  end)

  it("saves into the snipe as it is now when the other form changed it", function()
    local env, w, ns, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.snipeButton:Click()
    item.snipeForm.saveButton:Click()
    item.snipeButton:Click()
    assert.equal("Edit snipe", w.detailTitle:GetText())
    -- Meanwhile the snipe is deleted in Item snipe.
    ns.itemSnipes:remove(ns.itemSnipes:list()[1].id)
    item:render()
    assert.equal("Snipe this item", w.detailTitle:GetText())
    item.snipeForm.saveButton:Click()
    assert.equal(1, #ns.itemSnipes:list(), "added again, not lost")
  end)

  it("says to wait while the item's auctions aren't looked up yet", function()
    local env, _, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.list, item.row.commodity = nil, nil
    item.snipeButton:Click()
    assert.matches("Wait until its auctions are looked up", item.messageText:GetText())
  end)

  it("ticks, edits, renews and deletes a snipe in the view", function()
    local env, w, ns = setupItem()
    local s = ns.itemSnipes:add({ name = "Battleforge Shoulderpads", key = { itemID = 10, itemLevel = 30 },
      quality = 2, mode = "fixed", max = 1500, n = 1 })
    ns.itemSnipes:bought(s.id, 1400, env.now)
    w:select("itemsnipe")
    local v = w.itemSnipeView
    assert.matches("Done", v.rows[1][6]:GetText())
    assert.equal("1/1", v.rows[1][4]:GetText())
    v.rows[1].check:Click()
    assert.is_false(s.on)
    v.rows[1].button:Click()
    assert.matches("Battleforge Shoulderpads", w.detailTitle:GetText())
    assert.matches("Spent: |r14s 0c", w.detailBody:GetText())
    v.editButton:Click()
    assert.equal("Edit snipe", w.detailTitle:GetText())
    v.form.inputs.max:SetText("20s")
    v.form.saveButton:Click()
    assert.equal(2000, s.max)
    assert.equal(1, s.bought, "progress stays")
    v.renewButton:Click()
    assert.same({ 0, 0, true }, { s.bought, s.spent, s.on })
    v.deleteButton:Click()
    assert.equal("Sure?", v.deleteButton:GetText())
    v.deleteButton:Click()
    assert.same({}, ns.itemSnipes:list())
  end)

  it("keeps the form off other views' detail panels", function()
    local env, w, _, view = setupItem()
    local item = open(view, env, "Battleforge Shoulderpads")
    item.snipeButton:Click()
    w:select("orders")
    assert.is_false(item.snipeForm.box:IsShown())
    assert.is_false(item.snipeForm.saveButton:IsShown())
  end)
end)

describe("Item snipe for items nobody lists (#448)", function()
  local function setupEmpty()
    local env, w, ns = setup()
    env.now = 1765400000
    ns.itemSnipes = ns.ItemSnipes.new({})
    ns.prices:recordScan(w:market() or "/1/Horde", env.now - 240, {
      { item = "i:40", name = "Runed Ring", count = 1, buyout = 50000 },
      { item = "i:20", name = "Strange Dust", count = 5, buyout = 500 },
    })
    env.openAuctionHouse()
    w:select("browse")
    env.guid = "Player-1"
    env.itemNames = { [40] = "Runed Ring", [20] = "Strange Dust", [41] = "Bandit Cinch" }
    env.listings[40] = { item = true }
    env.listings[41] = { item = true }
    env.browseResults = {}
    return env, w, ns, w.browseView
  end
  local function searchFor(env, view, text)
    view.searchBox:SetText(text)
    view.searchButton:Click()
    env.runTimers()
  end

  it("offers to snipe a shift-clicked item nobody lists, and opens the form in Item snipe", function()
    local env, w, ns, view = setupEmpty()
    view.searchBox:SetFocus()
    view:insertLink("|cff1eff00|Hitem:41::::::596:::20:::::|h[Bandit Cinch]|h|r")
    env.runTimers()
    assert.is_true(view.unlistedButton:IsShown())
    assert.equal("Snipe Bandit Cinch", view.unlistedButton:GetText())
    assert.matches("Nothing listed matches", view.unlistedText:GetText())
    view.unlistedButton:Click()
    assert.equal("itemsnipe", w.model.view)
    local form = w.itemSnipeView.form
    assert.is_true(form.box:IsShown())
    assert.equal("Snipe this item", w.detailTitle:GetText())
    form.modeBoxes.any:Click()
    form.saveButton:Click()
    local s = ns.itemSnipes:list()[1]
    assert.same({ "Bandit Cinch", { itemID = 41, itemLevel = 0, itemSuffix = 596 }, "any" },
      { s.name, s.key, s.mode })
  end)

  it("offers a scanned item by name, at 80% of its market value", function()
    local env, w, ns, view = setupEmpty()
    searchFor(env, view, "runed ring")
    assert.equal("Snipe Runed Ring", view.unlistedButton:GetText())
    view.unlistedButton:Click()
    local form = w.itemSnipeView.form
    local value = ns.prices:marketValue(w:market(), "i:40", env.now)
    assert.equal(ns.Money.format(ns.ItemSnipes.defaultMax(value)), form.inputs.max:GetText())
    form.saveButton:Click()
    assert.same({ itemID = 40, itemLevel = 0, itemSuffix = 0 }, ns.itemSnipes:list()[1].key)
  end)

  it("says to shift-click an item whose name it doesn't know", function()
    local env, _, _, view = setupEmpty()
    searchFor(env, view, "Thunderfury")
    assert.is_false(view.unlistedButton:IsShown())
    assert.is_true(view.unlistedText:IsShown())
    assert.matches("shift%-click", view.unlistedText:GetText())
  end)

  it("hides the offer when the search finds something", function()
    local env, _, _, view = setupEmpty()
    searchFor(env, view, "runed ring")
    assert.is_true(view.unlistedButton:IsShown())
    env.browseResults = { { itemKey = { itemID = 40, itemLevel = 30 }, totalQuantity = 1, minPrice = 40000 } }
    searchFor(env, view, "runed ring")
    assert.is_false(view.unlistedButton:IsShown())
    assert.is_false(view.unlistedText:IsShown())
  end)

  it("makes a Buy order for a stackable item instead", function()
    local env, w, ns, view = setupEmpty()
    searchFor(env, view, "strange dust")
    view.unlistedButton:Click()
    assert.equal("orders", w.model.view)
    assert.equal("Strange Dust", w.buyOrdersView.inputs.name:GetText())
    assert.same({}, ns.itemSnipes:list())
  end)

  it("asks to press again while the client loads the item", function()
    local env, w, ns, view = setupEmpty()
    searchFor(env, view, "runed ring")
    env.uncached[40] = true
    view.unlistedButton:Click()
    assert.equal("browse", w.model.view)
    assert.matches("Press Snipe again", view.unlistedText:GetText())
    env.runTimers()
    view.unlistedButton:Click()
    assert.equal("itemsnipe", w.model.view)
    assert.same({}, ns.itemSnipes:list())
  end)

  it("a level-0 snipe catches the listing at any level, and Snipe on it later edits the same snipe", function()
    local env, w, ns, view = setupEmpty()
    searchFor(env, view, "runed ring")
    view.unlistedButton:Click()
    w.itemSnipeView.form.saveButton:Click()
    assert.equal(1, #ns.itemSnipes:list())
    assert.is_truthy(ns.itemSnipes:forKey({ itemID = 40, itemLevel = 33, itemSuffix = 0 }))
    w:select("browse")
    env.browseResults = { { itemKey = { itemID = 40, itemLevel = 33 }, totalQuantity = 1, minPrice = 40000 } }
    env.listings[40] = { item = true, { auctionID = 9, buyoutAmount = 40000, minBid = 30000, timeLeft = 2 } }
    searchFor(env, view, "runed ring")
    view.rows[1].button:Click()
    env.runTimers()
    view.item.snipeButton:Click()
    assert.equal("Edit snipe", w.detailTitle:GetText())
  end)

  it("edits a snipe made at the item's level instead of adding a second", function()
    local env, w, ns, view = setupEmpty()
    ns.itemSnipes:add({ name = "Runed Ring", key = { itemID = 40, itemLevel = 33 }, mode = "fixed", max = 30000 })
    searchFor(env, view, "runed ring")
    view.unlistedButton:Click()
    assert.equal("Edit snipe", w.detailTitle:GetText())
    w.itemSnipeView.form.saveButton:Click()
    assert.equal(1, #ns.itemSnipes:list())
  end)

  it("drops the offer when a later search can't run", function()
    local env, _, _, view = setupEmpty()
    searchFor(env, view, "runed ring")
    assert.is_true(view.unlistedButton:IsShown())
    env.CloseAuctionHouse()
    view.searchBox:SetText("thunderfury")
    view:search()
    assert.is_false(view.unlistedButton:IsShown())
    assert.is_false(view.unlistedText:IsShown())
  end)

  it("keeps another snipe's open edit and says so", function()
    local env, w, ns, view = setupEmpty()
    ns.itemSnipes:add({ name = "Bandit Cinch", key = { itemID = 41, itemLevel = 25, itemSuffix = 596 },
      mode = "fixed", max = 900 })
    w:select("itemsnipe")
    local v = w.itemSnipeView
    v.rows[1].button:Click()
    v.editButton:Click()
    v.form.inputs.max:SetText("12s")
    w:select("browse")
    searchFor(env, view, "runed ring")
    view.unlistedButton:Click()
    assert.equal("itemsnipe", w.model.view)
    assert.equal("12s", v.form.inputs.max:GetText(), "the draft stays")
    assert.matches("Save or cancel this snipe first", v.form.hint:GetText())
    assert.equal(1, #ns.itemSnipes:list())
  end)

  it("searches a typed item ID by its name and offers to snipe it (#450)", function()
    local env, w, ns, view = setupEmpty()
    env.itemNames[279271] = "Felblood Soul Bag"
    env.listings[279271] = { item = true }
    searchFor(env, view, "279271")
    assert.equal("Felblood Soul Bag", view.searchBox:GetText())
    assert.equal("Felblood Soul Bag", env.browses[#env.browses].searchString)
    assert.equal("Snipe Felblood Soul Bag", view.unlistedButton:GetText())
    view.unlistedButton:Click()
    w.itemSnipeView.form.modeBoxes.any:Click()
    w.itemSnipeView.form.saveButton:Click()
    assert.same({ itemID = 279271, itemLevel = 0, itemSuffix = 0 }, ns.itemSnipes:list()[1].key)
  end)

  it("takes the ID from a pasted link and waits while the client loads it (#450)", function()
    local env, _, _, view = setupEmpty()
    env.itemNames[279271] = "Felblood Soul Bag"
    env.listings[279271] = { item = true }
    env.uncached[279271] = true
    local before = #env.browses
    searchFor(env, view, "https://www.wowhead.com/classic/item=279271/felblood-soul-bag")
    assert.equal(before, #env.browses, "no search yet")
    assert.matches("Search again in a moment", view.status:GetText() .. (view.message or ""))
    searchFor(env, view, "279271")
    assert.equal("Snipe Felblood Soul Bag", view.unlistedButton:GetText())
  end)

  it("offers any Forever item from the synced name list (#454)", function()
    local env, w, ns, view = setupEmpty()
    env.itemNames[279271] = "Felblood Soul Bag"
    env.listings[279271] = { item = true }
    ns.ItemNamesData = { version = 1, chunks = { function(t) t[279271] = "Felblood Soul Bag" end } }
    searchFor(env, view, "felblood soul bag")
    assert.equal("Snipe Felblood Soul Bag", view.unlistedButton:GetText())
    view.unlistedButton:Click()
    w.itemSnipeView.form.modeBoxes.any:Click()
    w.itemSnipeView.form.saveButton:Click()
    assert.equal(279271, ns.itemSnipes:list()[1].key.itemID)
  end)

  it("says when no item has the typed ID (#450)", function()
    local env, _, _, view = setupEmpty()
    env.C_Item.GetItemInfoInstant = function(id) if id == 40 then return 40 end end
    local before = #env.browses
    searchFor(env, view, "999999")
    assert.equal(before, #env.browses)
    assert.matches("No item has ID 999999", view.status:GetText())
  end)

  it("reads item IDs only from a number or item=<id>", function()
    local _, w = setupEmpty()
    local id = w.browseView.typedID
    assert.same({ 5, 5, 7, nil, nil }, { id(" 5 "), id("#5"), id("x.com/?item=7"), id("Runed Ring 2"), id("") })
  end)

  it("the runner finds a level-33 listing for a level-0 snipe", function()
    local env, w, ns = setupEmpty()
    ns.itemSnipes:add({ name = "Runed Ring", key = { itemID = 40, itemLevel = 0 }, mode = "any" })
    env.listings[40] = { item = true, { auctionID = 9, buyoutAmount = 40000, minBid = 30000, timeLeft = 2,
      owners = { "Mirelle" } } }
    env.listings[40].level = 33
    w:select("itemsnipe")
    local v = sessionView(w, w.itemSnipeView)
    v.startButton:Click()
    env.runTimers(2)
    local find = v:card()
    assert.is_truthy(find, "offered on the Next buy card")
    assert.equal(9, find.auctionID)
  end)
end)

describe("Item snipe running (#444)", function()
  local function running(opts)
    opts = opts or {}
    local env, w, ns = setup()
    env.date, env.time = os.date, os.time
    env.now = os.time({ year = 2026, month = 12, day = 10, hour = 16 })
    ns.itemSnipes = ns.ItemSnipes.new({})
    if not opts.noScan then
      ns.prices:recordScan("/1/Horde", env.now - 240, {
        { item = "i:10", name = "Battleforge Shoulderpads", count = 1, buyout = 2000 },
      })
    end
    env.openAuctionHouse()
    env.runTimers()
    env.money = opts.money or 1000000
    local s = ns.itemSnipes:add({ name = "Battleforge Shoulderpads", key = { itemID = 10, itemLevel = 30 },
      quality = 2, mode = opts.mode or "fixed", max = opts.max or 1500, pct = opts.pct, n = opts.n })
    env.listings[10] = opts.listings or { item = true,
      { auctionID = 7, buyoutAmount = 1450, minBid = 1180, timeLeft = 2, owners = { "Mirelle" } },
      { auctionID = 5, buyoutAmount = 1250, minBid = 900, timeLeft = 3, owners = { "Grukdar" } },
      { auctionID = 9, buyoutAmount = 1700, minBid = 1200, timeLeft = 3, owners = { "Other" } },
    }
    w:select("itemsnipe")
    local v = sessionView(w, w.itemSnipeView)
    v.startButton:Click()
    env.runTimers()
    -- The card has been on screen long enough to be bought (#267).
    env.runTimers(2)
    return env, w, ns, v, s
  end

  it("looks the ticked snipes up and puts the best listing under max on the card", function()
    local _, w, _, v = running()
    assert.is_true(v.running)
    assert.equal("Stop", v.startButton:GetText())
    assert.matches("Checking 1 snipe%. Battleforge Shoulderpads", v.status:GetText())
    assert.matches("2 ready", v.rows[1][6]:GetText())
    assert.equal("Next buy", w.detailTitle:GetText())
    assert.matches("Buyout: |r12s 50c", v.cardText:GetText())
    assert.matches("Your max: |r15s 0c %(fixed%)", v.cardText:GetText())
    assert.equal("Buy for 12s 50c", v.buyButton:GetText())
    assert.matches("1 more", v.cardLabel:GetText())
    assert.matches("Found Battleforge Shoulderpads at 12s 50c", v.logText:GetText())
  end)

  it("buys the card with a click and books it, then offers the next", function()
    local env, _, ns, v, s = running()
    v.buyButton:Click()
    env.runTimers()
    assert.same({ auctionID = 5, amount = 1250 }, env.bids[1])
    assert.same({ 1, 1250 }, { s.bought, s.spent })
    assert.matches("Bought Battleforge Shoulderpads for 12s 50c", v.logText:GetText())
    assert.equal("12s 50c", v.spentText:GetText())
    assert.is_truthy(ns.purchases:paid("i:10", nil, 1))
    assert.matches("Buy for 14s 50c", v.buyButton:GetText())
  end)

  it("buys with a mouse wheel notch, and is Done at Buy at most", function()
    local env, w, _, v, s = running({ n = 1 })
    v.panel.scripts.OnMouseWheel(v.panel, -1)
    env.runTimers()
    assert.equal(1, s.bought)
    assert.is_false(v.running, "no ticked snipe is left")
    assert.matches("Nothing ticked is left to check", w.snipeEngine.status:GetText())
    assert.matches("Done", v.rows[1][6]:GetText())
    assert.equal(1, #env.bids)
  end)

  it("skips a find dearer than Max per buy and says so once (#511)", function()
    local _, w, ns, v = running({ mode = "any", listings = { item = true,
      { auctionID = 7, buyoutAmount = 2000000, minBid = 1, timeLeft = 2, owners = { "Mirelle" } } } })
    assert.is_nil(w.snipeEngine:top())
    assert.matches("Skipped Battleforge Shoulderpads: 200g 0s 0c is over Max per buy %(10g 0s 0c%)",
      v.logText:GetText())
    assert.equal(ns.Money.format(100000), w.snipeEngine.maxInput:GetText())
  end)

  it("offers any listing for an any-price snipe", function()
    local _, _, _, v = running({ mode = "any" })
    assert.matches("Buy for 12s 50c", v.buyButton:GetText())
    assert.matches("3 ready", v.rows[1][6]:GetText())
    assert.matches("Your max: |rany price", v.cardText:GetText())
  end)

  it("follows a share of market value, and offers nothing without one", function()
    local _, _, _, v = running({ mode = "percent", pct = 70 })
    assert.matches("1 ready", v.rows[1][6]:GetText(), "70% of 20s is 14s: only the 12s 50c listing")
    local _, _, _, v2 = running({ mode = "percent", pct = 70, noScan = true })
    assert.is_nil(v2:card())
    assert.matches("No market value", v2.rows[1][6]:GetText())
  end)

  it("never goes under the gold to keep", function()
    local env, _, ns, v = running({ money = 501000 })
    ns.SnipeView.settings(ns).keep = 500000
    v.buyButton:Click()
    env.runTimers()
    assert.same({}, env.bids)
    assert.matches("under the gold you keep", v.cardText:GetText())
  end)

  it("drops a find that is gone and offers the next", function()
    local env, _, _, v, s = running()
    env.bidFails, env.bidError = true, 4
    v.buyButton:Click()
    table.remove(env.listings[10], 2) -- sold to someone else
    env.runTimers()
    env.bidFails = nil
    assert.equal(0, s.bought)
    assert.matches("Not bought: Battleforge Shoulderpads already gone", v.logText:GetText())
    env.runTimers(2)
    assert.matches("Buy for 14s 50c", v.buyButton:GetText(), "looked up again: the next one")
  end)

  it("holds checks while the pointer is on the card", function()
    local env, _, _, v = running()
    local searches = #env.searches
    v.cardFrame.mouseOver = true
    env.runTimers(3)
    assert.equal(searches, #env.searches)
    v.cardFrame.mouseOver = false
    env.runTimers(1)
    assert.is_true(#env.searches > searches)
  end)

  it("writes the Every column: Off, Done or Filled, seconds, then minutes (#463)", function()
    local _, _, ns = running()
    local text = ns.SnipeEngine.everyText
    assert.equal("|cff9d9d9dOff|r", text(30, false))
    assert.equal("|cff9d9d9dFilled|r", text(30, true, "Filled"))
    assert.equal("-", text(nil, true))
    assert.equal("4s", text(3.6, true))
    assert.equal("1s", text(0.2, true))
    assert.equal("2m", text(100, true))
  end)

  it("checks item snipes and buy orders in one session, the most profit on the one card (#462)", function()
    local env, w, ns, v = running()
    local e = w.snipeEngine
    ns.buyOrders = ns.BuyOrders.new({})
    ns.buyOrders:add({ name = "Swiftthistle", item = 2452, max = 550, n = 200, budget = 100000 })
    env.listings[2452] = { { unitPrice = 510, quantity = 30 } }
    env.runTimers(3)
    assert.is_true(w.buyOrdersView.running, "an order ticked while sniping runs joins the session")
    assert.is_not_nil(w.buyOrdersView.plans[1], "and is checked")
    assert.matches("^Sniping 1 item, 1 order", e.status:GetText())
    assert.matches("Item snipe", v.cardLabel:GetText(), "7s 50c under market beats an order with no market value")
    assert.matches("2 more", v.cardLabel:GetText())
    local hub = w.snipeHub
    assert.equal("Items 1", hub.buttons.items:GetText(), "tabs count their ticked rules (#463)")
    assert.equal("Orders 1", hub.buttons.orders:GetText())
    assert.equal("Targets", hub.buttons.targets:GetText(), "no count while nothing is ticked")
    assert.equal("Results", hub.buttons.results:GetText())
    assert.is_true(hub.buttons.items.dot:IsShown(), "a dot while item snipe finds wait")
    assert.is_true(hub.buttons.orders.dot:IsShown(), "and while an order's units wait")
    assert.is_false(hub.buttons.targets.dot:IsShown())
    assert.matches("^%d+s$", w.itemSnipeView.rows[1][7]:GetText(), "the Every column: seconds between checks")
    v.buyButton:Click()
    env.runTimers()
    assert.equal("12s 50c", v.spentText:GetText())
    local before = w.buyOrdersView.plans[1].n
    e:saveSetting("maxBuy", "6s")
    assert.equal(1, w.buyOrdersView.plans[1].n, "an order's buy fits Max per buy (#511): one unit at 5s 10c")
    assert.is_true(before > 1)
    e:saveSetting("maxBuy", "")
    e:saveSetting("cap", "15s")
    w.buyOrdersView:replanAll()
    assert.is_nil(w.buyOrdersView.plans[1], "the cap leaves 2s 50c: not one unit at 5s 10c")
    e:refresh()
    assert.equal("12s 50c", v.spentText:GetText())
        assert.matches("^spent of ", v.spentLabel:GetText(), "the cap beside it (#486)")
    v.buyButton:Click()
    assert.equal(1, #env.bids, "one cap for every kind")
    assert.matches("over your spend cap for this session", v.cardText:GetText())
    w.snipeHub.buttons.orders:Click()
    assert.is_true(e.box:IsShown(), "the same card on the Orders tab")
    assert.equal("Next buy", w.detailTitle:GetText())
    w.snipeHub.buttons.results:Click()
    assert.is_true(e.box:IsShown(), "and on Results")
    w.snipeHub.buttons.targets:Click()
    assert.is_true(e.box:IsShown(), "and on Targets")
  end)

  it("shows plainly that sniping runs, and what the session bought and missed (#486)", function()
    local env, w, _, v = running()
    local e = w.snipeEngine
    assert.equal("|cff8fe388SNIPING|r", e.badgeText:GetText())
    assert.same({ 0.09, 0.24, 0.09, 1 }, e.badgeBg.color, "a quiet green badge (#496)")
    assert.equal(7 + 7 + 5 + #"|cff8fe388SNIPING|r" * 6 + 9, e.badge:GetWidth(), "sized to its text")
    assert.equal("Better AH · Sniping", w.frame.title)
    assert.is_true(w.buttons.snipe.runDot:IsShown(), "a dot on the Snipe entry, seen from any view")
    assert.matches("^THIS SESSION", v.sessionHead:GetText())
    v.buyButton:Click()
    env.runTimers()
    assert.equal("|cff1eff001|r", v.boughtText:GetText())
    assert.equal("12s 50c", v.spentText:GetText())
    assert.equal("spent", e.spentLabel:GetText())
    -- The next buy is gone before the click lands.
    env.runTimers(2)
    env.bidFails, env.bidError = true, 4
    env.runTimers(2)
    v.buyButton:Click()
    env.runTimers()
    env.bidFails = nil
    assert.equal(1, e.missedCount, "a buy that didn't go through counts as missed")
    assert.equal("|cffff99331|r", v.missedText:GetText())
    v.startButton:Click()
    assert.equal("|cffbbbbbbNOT SNIPING|r", e.badgeText:GetText())
    assert.equal(7 + 7 + 5 + #"|cffbbbbbbNOT SNIPING|r" * 6 + 9, e.badge:GetWidth(), "the box follows the longer word")
    assert.equal("", v.cardLabel:GetText(), "one Next buy: the pane's heading")
    assert.equal("Better AH", w.frame.title)
    assert.is_false(w.buttons.snipe.runDot:IsShown())
    assert.is_true(e.box:IsShown(), "the last session stays on the pane")
    assert.matches("^LAST SESSION  ·  %d%d:%d%d TO %d%d:%d%d$", v.sessionHead:GetText())
    -- Stopped while another view shows: the title and the sidebar dot still follow.
    v.startButton:Click()
    env.runTimers()
    w:select("prices")
    env.fire("AUCTION_HOUSE_CLOSED")
    assert.equal("Better AH", w.frame.title)
    assert.is_false(w.buttons.snipe.runDot:IsShown())
  end)

  it("stops when the auction house closes", function()
    local env, w, _, v = running()
    env.fire("AUCTION_HOUSE_CLOSED")
    assert.is_false(v.running)
    assert.matches("auction house closed", w.snipeEngine.status:GetText())
  end)

  it("won't buy a find that only just took the card", function()
    local env, _, _, v, s = running()
    env.listings[10][#env.listings[10] + 1] = { auctionID = 3, buyoutAmount = 900, minBid = 800, timeLeft = 3,
      owners = { "New" } }
    env.runTimers(1) -- a check turns up the cheaper find
    assert.equal(3, v:card().auctionID)
    v.buyButton:Click()
    assert.same({}, env.bids, "the card changed just now")
    env.runTimers(2)
    v.buyButton:Click()
    env.runTimers()
    assert.same({ auctionID = 3, amount = 900 }, env.bids[1])
    assert.equal(1, s.bought)
  end)

  it("keeps a snipe out of buying after no answer, and books a late answer", function()
    local env, _, ns, v, s = running()
    local place = env.C_AuctionHouse.PlaceBid
    env.C_AuctionHouse.PlaceBid = function(id, amount) env.bids[#env.bids + 1] = { auctionID = id, amount = amount } end
    v.buyButton:Click()
    env.runTimers(5)
    assert.equal(0, s.bought)
    assert.matches("No answer from the auction house", v.logText:GetText())
    assert.is_nil(v:card(), "the snipe waits for the answer")
    env.C_AuctionHouse.PlaceBid = place
    env.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 5)
    assert.equal(1, s.bought, "the late answer is booked")
    env.runTimers(2)
    assert.is_truthy(v:card(), "and the snipe buys again")
    assert.is_truthy(ns)
  end)

  it("looks a find up again when a browse came after its lookup, then buys it", function()
    local env, _, _, v, s = running()
    -- Another addon's browse since the lookup (SnipeAPI counts them through a hook on SendBrowseQuery).
    local api = v:api()
    api.browses = api.browses + 1
    local bids = #env.bids
    v.buyButton:Click()
    assert.equal(bids, #env.bids, "not bought yet: read again first")
    env.runTimers()
    assert.matches("Ready: buy it now", v.cardText:GetText())
    v.buyButton:Click()
    env.runTimers()
    assert.equal(1, s.bought)
  end)

  it("drops the card when its snipe is unticked", function()
    local env, _, _, v = running()
    v:setOn(1, false)
    assert.is_nil(v:card())
    v.buyButton:Click()
    env.runTimers()
    assert.same({}, env.bids)
  end)
end)

describe("Snipe tabs follow the pane divider (#508)", function()
  it("widens the Next buy pane and lifts Start and the badge off the tabs in a narrow list", function()
    local env, w = setup()
    env.openAuctionHouse()
    w:select("vendorflip")
    local engine = w.snipeEngine
    w:setDetailWidth(420)
    assert.equal(396, engine.card:GetWidth())
    assert.equal(396, engine.logText:GetWidth())
    assert.is_true(engine.headerUp, "Start and the badge go up to the title line")
    w:setDetailWidth(300)
    assert.equal(276, engine.card:GetWidth())
    assert.is_false(engine.headerUp)
  end)
end)

describe("Snipe log look (#514)", function()
  it("dims the timestamp and colours each line by what happened", function()
    local _, _, ns = setup()
    local text = ns.SnipeEngine.logText({ "22:26 Bought Runecloth for 28s.", "22:25 Skipped Felcloth Bag: too dear.",
      "22:24 Vendor sweep of plate: 3100 items." })
    assert.equal("|cff8a7a5a22:26|r  |cff1eff00Bought Runecloth for 28s.|r\n"
      .. "|cff8a7a5a22:25|r  |cffff6060Skipped Felcloth Bag: too dear.|r\n"
      .. "|cff8a7a5a22:24|r  |cffb0b0b0Vendor sweep of plate: 3100 items.|r", text)
    assert.equal("|cffffd100Found |cff1eff00[Cloak]|r|cffffd100 at 12s.|r",
      ns.SnipeEngine.logText({ "Found |cff1eff00[Cloak]|r at 12s." }), "no stamp; a link keeps its colour")
  end)
end)
