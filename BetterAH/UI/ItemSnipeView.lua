-- The Item snipe view (#441, #443): items you searched for in Browse, each with a max and an optional
-- "Buy at most". Layout follows the mockup linked from #441. This file only draws and wires; the rules live
-- in Core/ItemSnipes.lua. Snipes are added from the Browse item page (Snipe) and edited here with the same
-- form (UI/ItemSnipeForm.lua). Start (#444) looks up each ticked snipe in turn with SnipeAPI's item search and
-- puts the best listing at or under a max on the Next buy card; Buy, or a mouse wheel notch over the view, buys
-- it with PlaceBid inside that click or notch, as Disenchant snipe does.
local _, ns = ...
ns = ns or {}

local View = {}
View.__index = View

-- Item takes the change as the pane is dragged (flex 2); the rest fit beside the narrowest list (420), 4 apart.
-- Max each holds "70% of 999g 99s" (a % snipe shows its share and today's max).
View.COLUMNS = {
  { "", 4, 18, "LEFT" }, { "Item", 26, 172, "LEFT" }, { "Max each", 202, 104 }, { "Bought", 310, 44 },
  { "Cheapest", 358, 60 }, { "Status", 422, 96 },
}
View.TOP_ROWS = 4
View.FORM_WIDTH = 216
View.COLORS = { dim = "ff9d9d9d", ready = "ff1eff00", done = "ffffd100", bad = "ffff4040", hint = "ffffcc33" }
-- Seconds between one check's end and the next (the auction house's throttle sets the real pace), how often a
-- held check looks again, and the session log's length.
View.REST, View.HOLD_POLL, View.LOG_LINES = 0.05, 0.25, 8
-- As for Disenchant snipe: a notch that finds the auction house busy holds checks BUY_INTENT seconds so the
-- next notch goes through (#277); a read that made the card buyable holds them READY_HOLD seconds (#273); a new
-- top find can't be bought for SWAP seconds, so a click meant for the card before doesn't buy it unseen (#267).
View.BUY_INTENT, View.READY_HOLD, View.SWAP = 2, 3, 1.2
-- Item quality colours (ITEM_QUALITY_COLORS), for a client that doesn't give them.
View.QUALITY = { [0] = "ff9d9d9d", "ffffffff", "ff1eff00", "ff0070dd", "ffa335ee", "ffff8000", "ffe6cc80" }

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end

function View.new(window, addon)
  local self = setmetatable({ window = window, env = window.env, addon = addon, offset = 0, ready = {},
    finds = {}, unsure = {} }, View)
  self.form = ns.ItemSnipeForm.new(window, addon, function(saved) self:formClosed(saved) end)
  return self
end

function View:book()
  local addon = self.addon
  if not addon.itemSnipes then addon.itemSnipes = ns.ItemSnipes.new({}) end
  return addon.itemSnipes
end

function View:now()
  local f = self.env.GetServerTime
  return type(f) == "function" and f() or 0
end

function View:marketKey()
  return ns.AuctionAPI and ns.AuctionAPI.currentMarket and ns.AuctionAPI.currentMarket(self.env) or nil
end

-- The latest cheapest of a snipe's item (only for items without a suffix: prices are kept per item, and a
-- suffix's own cheapest would be another suffix's), and its market value.
function View:prices(s)
  local prices, key = self.addon.prices, self:marketKey()
  if not (prices and key and s) then return nil end
  local id = "i:" .. s.key.itemID
  local current = prices.current and prices:current(key, id)
  local value = prices.marketValue and prices:marketValue(key, id, self:now())
  local cheapest = (s.key.itemSuffix or 0) == 0 and current and current.lowest or nil
  return cheapest, value
end

-- The item's name in its quality's colour.
function View.nameText(s)
  local code = s.quality and View.QUALITY[s.quality] or "ffffffff"
  return color(code, s.name)
end

-- "45g", "70% of 9g 20s" (today's market value), "70% (no market value)" or "Any price".
function View.maxText(s, value)
  if s.mode == "fixed" then return ns.Money.short(s.max) end
  if s.mode == "percent" then
    if not ns.ItemSnipes.maxFor(s, value) then return s.pct .. "% (no value)" end
    return s.pct .. "% of " .. ns.Money.short(value)
  end
  return "Any price"
end

function View.statusText(s, ready, value)
  local st = ns.ItemSnipes.status(s, ready, value)
  local c = View.COLORS
  if st == "Done" then return color(c.done, st) end
  if st == "No market value" then return color(c.bad, st) end
  if st == "Waiting" or st == "Off" then return color(c.dim, st) end
  return color(c.ready, st)
end

function View:build(f, x, y, width, height)
  local env, w = self.env, self.window
  local panel = env.CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  panel:SetSize(width, height)
  panel:EnableMouseWheel(true)
  panel:SetScript("OnMouseWheel", function(_, delta) self:wheel(delta) end)
  self.panel, self.width = panel, width

  local start = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  start:SetSize(80, 22)
  start:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
  start:SetText("Start")
  ns.Window.tooltip(env, start, "Start", "Looks up your ticked snipes in turn. A listing at or under your max "
    .. "shows on the Next buy card: click Buy or turn the mouse wheel to buy it.")
  start:SetScript("OnClick", function() if self.running then self:stop() else self:start() end end)
  self.startButton = start
  local status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("LEFT", start, "RIGHT", 8, 0)
  status:SetWidth(width - 112)
  status:SetJustifyH("LEFT")
  if status.SetWordWrap then status:SetWordWrap(false) end
  self.status = status

  local list = env.CreateFrame("Frame", nil, panel)
  list:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -View.TOP_ROWS)
  list:SetSize(width, height - View.TOP_ROWS)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta) self:wheel(delta) end)
  self.list = list
  self.rows = w:buildRows(list, View.COLUMNS, function(i) self:selectRow(i) end,
    function(offset) self.offset = offset; self:render() end)
  for r, cells in ipairs(self.rows) do
    for _, cell in ipairs(cells) do
      if cell.SetWordWrap then cell:SetWordWrap(false) end
    end
    local box = env.CreateFrame("CheckButton", nil, cells.button, "UICheckButtonTemplate")
    box:SetSize(18, 18)
    box:SetPoint("LEFT", cells.button, "LEFT", 2, 0)
    box:SetScript("OnClick", function(b) self:setOn(r + self.offset, b:GetChecked()) end)
    ns.Window.tooltip(env, box, "Snipe this item", "Tick to snipe this item while sniping runs, untick to "
      .. "keep it without sniping.")
    cells.check = box
  end

  local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  empty:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -View.TOP_ROWS - 62)
  empty:SetWidth(width - 40)
  empty:SetJustifyH("LEFT")
  empty:SetText("No item snipes yet. Search an item in Browse, open it and press Snipe.")
  self.empty = empty

  local footer = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  footer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 6)
  footer:SetWidth(width - 24)
  footer:SetJustifyH("LEFT")
  if footer.SetWordWrap then footer:SetWordWrap(false) end
  footer:SetText("Add an item from Browse: search it, open it, press Snipe.")
  self.footer = footer

  self:buildDetailButtons()
  self.form:build()
  self:buildRun()
  return panel
end

function View:layoutPanes(listWidth)
  self.width = listWidth
  self.panel:SetWidth(listWidth)
  self.list:SetWidth(listWidth)
  ns.Window.layoutRows(self.rows, self.list, ns.Window.fitColumns(View.COLUMNS, listWidth, true, 2), listWidth)
  self.empty:SetWidth(listWidth - 40)
  self.footer:SetWidth(listWidth - 24)
  self.status:SetWidth(listWidth - 112)
end

-- Renew, Edit and Delete under a selected snipe's details.
function View:buildDetailButtons()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  box:SetSize(View.FORM_WIDTH, 22)
  box:Hide()
  self.detailButtons = box
  local third = math.floor((View.FORM_WIDTH - 8) / 3)
  local function button(text, tip, onClick, anchor)
    local b = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    b:SetSize(third, 22)
    if anchor then b:SetPoint("LEFT", anchor, "RIGHT", 4, 0) else b:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 0) end
    b:SetText(text)
    ns.Window.tooltip(env, b, text, tip)
    b:SetScript("OnClick", onClick)
    return b
  end
  self.renewButton = button("Renew", "Start this snipe over: bought and spent go back to 0, and it is ticked "
    .. "to snipe again.", function() self:renewSelected() end)
  self.editButton = button("Edit", "Change the max or Buy at most. Bought and spent stay.",
    function() self:editSelected() end, self.renewButton)
  self.deleteButton = button("Delete", "Remove this snipe. Your Ledger keeps its buys.",
    function() self:deleteSelected() end, self.editButton)
end

function View:show()
  self:render()
end

-- Hides what this view put on the shared detail panel, when another view is shown.
function View:hide()
  self.confirmDelete = nil
  self.form:hide()
  if self.detailButtons then self.detailButtons:Hide() end
  if self.runBox then self.runBox:Hide() end
end

-- While sniping runs and a card is on screen, a notch buys (as for Disenchant snipe); else it scrolls.
function View:wheel(delta)
  if self:cardShown() and self:card() then return self:buy("mouse wheel") end
  self:scroll(-delta * 3)
end

function View:scroll(by)
  self.offset = math.max(0, self.offset + by)
  self:render()
end

function View:selectRow(r)
  local s = self.shown and self.shown[r + self.offset]
  -- While the form is open it keeps the detail panel: Save or Cancel first, so a draft isn't lost.
  if not s or self.form:isOpen() then return end
  self.confirmDelete = nil
  self.selected = (self.selected ~= s.id) and s.id or nil
  self:render()
end

function View:setOn(index, on)
  local s = self.shown and self.shown[index]
  if s then self:book():tick(s.id, on) end
  -- An unticked snipe leaves the card at once.
  if s and not on then self.finds[s.id] = nil end
  self:render()
end

function View:editSelected()
  local s = self.selected and self:book():get(self.selected)
  if not s then return end
  local _, value = self:prices(s)
  self.confirmDelete = nil
  self.form:open({ key = s.key, name = s.name, quality = s.quality, value = value })
  self:render()
end

function View:renewSelected()
  local s = self.selected and self:book():get(self.selected)
  if not s then return end
  self:book():renew(s.id)
  -- A buy still waiting for its answer keeps the snipe out of buying until it comes (or a new Start).
  if not self.running then self.unsure[s.id] = nil end
  self.confirmDelete = nil
  self:render()
end

function View:deleteSelected()
  local s = self.selected and self:book():get(self.selected)
  if not s then return end
  if self.confirmDelete ~= s.id then
    self.confirmDelete = s.id
    return self:render()
  end
  self:book():remove(s.id)
  self.finds[s.id], self.unsure[s.id] = nil, nil
  self.selected, self.confirmDelete = nil, nil
  self:render()
end

-- Opens Buy orders with a new order for a stackable item (#443): Buy orders buy those cheapest first. An
-- open order form keeps its draft and says so.
function View.toBuyOrder(window, name)
  local orders = window.buyOrdersView
  if not orders then return end
  window:select("orders")
  if orders.editing then
    orders.message = "Save or cancel this order first, then press Snipe on " .. (name or "the item") .. " again."
    return orders:render()
  end
  orders:newOrder()
  orders.inputs.name:SetText(name or "")
  orders:render()
end

-- Opens this view with the Snipe form for item = { key, name, quality, value } (#448: an item nobody has
-- listed, picked from Browse's empty result).
function View:openForm(item)
  local form = self.form
  if form:isOpen() and not ns.ItemSnipes.looseKey(form.item.key, item.key) then
    -- Another snipe's edit is still open here: keep its draft.
    self.window:select("itemsnipe")
    form.message = "Save or cancel this snipe first, then press Snipe on " .. (item.name or "the item") .. " again."
    return self:render()
  end
  form:open(item)
  self.window:select("itemsnipe")
  self:render()
end

function View:formClosed(saved)
  if saved then
    self.selected = saved.id
    -- A new max: what was found for it before no longer counts.
    self.finds[saved.id] = nil
  end
  self:render()
end

function View:render()
  if not self.panel then return end
  local snipes = self:book():list()
  self.shown = snipes
  local visible = #self.rows
  self.offset = math.max(0, math.min(self.offset, math.max(0, #snipes - visible)))
  ns.Window.syncScrollBar(self.rows.scrollBar, self.offset, #snipes)
  local selected
  for r = 1, visible do
    local cells, s = self.rows[r], snipes[r + self.offset]
    if s then
      local cheapest, value = self:prices(s)
      local live = s.on and not ns.ItemSnipes.done(s)
      cells[1]:SetText("")
      cells[2]:SetText(live and View.nameText(s) or color(View.COLORS.dim, s.name))
      cells[3]:SetText(View.maxText(s, value))
      cells[4]:SetText(s.n and string.format("%d/%d", s.bought, s.n) or tostring(s.bought))
      cells[5]:SetText(cheapest and ns.Money.short(cheapest) or color(View.COLORS.dim, "-"))
      cells[6]:SetText(View.statusText(s, self.finds[s.id] and #self.finds[s.id] or 0, value))
      cells.check:SetChecked(s.on)
      cells.check:Show()
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.check:Hide()
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(s ~= nil and s.id == self.selected)
  end
  for _, s in ipairs(snipes) do
    if s.id == self.selected then selected = s end
  end
  if not selected then self.selected = nil end
  local live = 0
  for _, s in ipairs(snipes) do
    if s.on and not ns.ItemSnipes.done(s) then live = live + 1 end
  end
  if self.running then
    local checked = self.lastChecked and self:book():get(self.lastChecked)
    self.status:SetText(string.format("Checking %d snipe%s.%s", live, live == 1 and "" or "s",
      checked and (" " .. checked.name .. " " .. ns.Time.ago(self.checkedAt, self:now()) .. ".") or ""))
  else
    self.status:SetText(self.runMessage or (#snipes == 0 and "" or color(View.COLORS.dim,
      string.format("%d of %d snipe%s ticked to snipe.", live, #snipes, #snipes == 1 and "" or "s"))))
  end
  self.startButton:SetText(self.running and "Stop" or "Start")
  self.empty:SetShown(#snipes == 0)
  if self.window.model.view == "itemsnipe" then self:renderDetail(selected) end
end

function View:renderDetail(s)
  local w = self.window
  -- While sniping runs, the detail panel is the Next buy card and the session (mockup); the form still wins.
  local run = self.running and not self.form:isOpen()
  self.runBox:SetShown(run)
  if run then
    self.form:hide()
    self.detailButtons:Hide()
    return self:renderRun()
  end
  if self.form:isOpen() then
    self.detailButtons:Hide()
    self.form:render()
    w.detailTitle:SetText(self.form:title())
    w.detailBody:SetText(self.form.item.name)
    return
  end
  self.form:hide()
  self.detailButtons:SetShown(s ~= nil)
  if not s then
    w.detailTitle:SetText("Item snipe")
    w.detailBody:SetText("Click a snipe to see it.\n\nAn item snipe watches one item and offers each listing "
      .. "at or under your max to buy.")
    return
  end
  local c = View.COLORS
  w.detailTitle:SetText(View.nameText(s))
  local lines = {}
  local function add(text) lines[#lines + 1] = text end
  local function kv(label, value) add(color(c.dim, label .. ": ") .. value) end
  local cheapest, value = self:prices(s)
  add(View.statusText(s, self.finds[s.id] and #self.finds[s.id] or 0, value))
  add("")
  if s.mode == "fixed" then
    kv("Max each", money(s.max))
  elseif s.mode == "percent" then
    local max = ns.ItemSnipes.maxFor(s, value)
    kv("Max each", s.pct .. "% of market value" .. (max and (", " .. money(max) .. " today") or ""))
  else
    kv("Max each", "any price")
  end
  kv("Buy at most", s.n and tostring(s.n) or "no limit")
  kv("Bought", s.n and string.format("%d of %d", s.bought, s.n) or tostring(s.bought))
  if s.spent > 0 then kv("Spent", money(s.spent)) end
  if (s.key.itemSuffix or 0) ~= 0 then add(color(c.dim, "Only this version is sniped.")) end
  add("")
  if cheapest then kv("Cheapest now", money(cheapest)) end
  kv("Market value", value and money(value) or "none yet")
  w.detailBody:SetText(table.concat(lines, "\n"))
  self.renewButton:SetEnabled(s.bought > 0 or s.spent > 0)
  self.deleteButton:SetText(self.confirmDelete == s.id and "Sure?" or "Delete")
end

-- Running (#444) ------------------------------------------------------------------------------------------

function View:settings()
  return ns.SnipeView.settings(self.addon)
end

function View:api()
  return self.addon.snipeAPI
end

-- The Next buy card, the session log and gold to keep, on the detail panel while sniping runs.
function View:buildRun()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  box:SetPoint("BOTTOMRIGHT", w.detailLayer, "BOTTOMRIGHT", -12, 12)
  box:Hide()
  self.runBox = box
  box:EnableMouseWheel(true)
  box:SetScript("OnMouseWheel", function(_, delta) self:wheel(delta) end)
  local width = View.FORM_WIDTH
  local card = env.CreateFrame("Frame", nil, box)
  card:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  card:SetSize(width, 120)
  card:EnableMouse(true)
  self.cardFrame = card
  local text = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
  text:SetWidth(width)
  text:SetJustifyH("LEFT")
  text:SetSpacing(3)
  self.cardText = text
  local buy = env.CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
  buy:SetSize(width, 24)
  buy:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
  buy:SetScript("OnClick", function() self:buy("Buy button") end)
  ns.Window.tooltip(env, buy, "Buy", "Buys the listing on the card at its buyout. A mouse wheel notch over the "
    .. "view does the same.")
  self.buyButton = buy
  local log = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  log:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -12)
  log:SetWidth(width)
  log:SetJustifyH("LEFT")
  log:SetSpacing(2)
  self.logText = log
  local keepLabel = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  keepLabel:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 6)
  keepLabel:SetText("Gold to keep")
  local keep = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
  keep:SetSize(80, 20)
  keep:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 2)
  keep:SetAutoFocus(false)
  keep:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
  keep:SetScript("OnEscapePressed", function(b) b:ClearFocus() end)
  keep:SetScript("OnEditFocusLost", function(b) self:setKeep(b:GetText()) end)
  ns.Window.tooltip(env, keep, "Gold to keep", "Buying never takes you below this. The same setting on "
    .. "every Snipe tab.")
  self.keepInput = keep
end

function View:setKeep(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local c = text == "" and 0 or ns.Money.parse(text)
  if c then self:settings().keep = c end
  self:render()
end

-- Why sniping can't start now, or nil.
function View:cantStart()
  local api = self:api()
  if not (api and api:open()) then return "Open the auction house to snipe." end
  local snipe = self.window.disenchantView and self.window.disenchantView.snipe
  if snipe and snipe.running then return "Stop the disenchant sniper on the Snipe tab first: both use "
    .. "the same searches." end
  local orders = self.window.buyOrdersView
  if orders and orders.running then return "Stop buying on the Orders tab first: both use the same searches." end
  if not ns.ItemSnipes.nextToCheck(self:book():list()) then return "Tick a snipe that isn't done first." end
  return nil
end

function View:start()
  local why = self:cantStart()
  if why then
    self.runMessage = color(View.COLORS.bad, why)
    return self:render()
  end
  if self.form:isOpen() then self.form:close() end
  self.running, self.runMessage, self.run = true, nil, {}
  self.finds, self.log, self.spent, self.cardId, self.cardNote = {}, {}, 0, nil, nil
  self.seen, self.shownId, self.swappedAt, self.wantBuyAt, self.readyAt = {}, nil, nil, nil, nil
  -- Snipes whose last buy got no answer (it may have gone through) stay out of buying until its answer
  -- comes; a new Start, after checking the mail, lets them buy again.
  self.unsure = {}
  self.lastChecked, self.checkedAt = nil, nil
  self:say(string.format("Started, %d snipe%s ticked.", self:liveCount(), self:liveCount() == 1 and "" or "s"))
  self:render()
  self:check(self.run)
end

function View:liveCount()
  local n = 0
  for _, s in ipairs(self:book():list()) do
    if s.on and not ns.ItemSnipes.done(s) then n = n + 1 end
  end
  return n
end

function View:stop(why)
  if not self.running then return end
  self.running, self.run, self.cardId = false, nil, nil
  self.finds = {}
  self.runMessage = why and color(View.COLORS.dim, why) or nil
  self:render()
end

-- Whether checks wait: a buy is out, a full or materials scan owns the query pipe, or the pointer rests on the
-- card (so a click finds the search queue free, as for Disenchant snipe, #267).
function View:fineTime()
  local t = self.env.GetTime and self.env.GetTime()
  return tonumber(t) or self:now()
end

-- Whether checks wait: a buy is out, a full or materials scan owns the query pipe, a notch just found the
-- auction house busy, a read just made the card buyable, or the pointer rests on a card with a find (so a click
-- finds the search queue free, as for Disenchant snipe, #267). An empty card holds nothing.
function View:held()
  if self.buying or self.freshening then return true end
  local scan = self.addon.auctionAPI
  if (scan and scan.pending) or self.window.materialScan then return true end
  local t = self:fineTime()
  if self.wantBuyAt and t - self.wantBuyAt < View.BUY_INTENT then return true end
  if self.readyAt and t - self.readyAt < View.READY_HOLD then return true end
  if not self:card() then return false end
  local card = self.cardFrame
  return card:IsVisible() and card.IsMouseOver ~= nil and card:IsMouseOver() and true or false
end

function View:after(seconds, fn)
  local timer = self.env.C_Timer
  if timer and timer.After then timer.After(seconds, fn) end
end

-- Looks up the next ticked snipe's auctions, then the one after, until stopped.
function View:check(run)
  if not self.running or self.run ~= run then return end
  if self:held() then return self:after(View.HOLD_POLL, function() self:check(run) end) end
  local s = ns.ItemSnipes.nextToCheck(self:book():list(), self.lastChecked)
  if not s then return self:stop("No ticked snipe is left: every one is done or unticked.") end
  local api = self:api()
  if not (api and api:open()) then return self:stop("The auction house closed, so sniping stopped.") end
  api:auctions(s.key, function(listings)
    if not self.running or self.run ~= run then return end
    -- The next check is set first, so an error below can't stall the loop.
    self:after(View.REST, function() self:check(run) end)
    self.lastChecked, self.checkedAt = s.id, self:now()
    if listings then self:found(s, listings) end
    self:render()
  end)
end

-- Makes snipe id the next one checked.
function View:checkNext(id)
  local list, prev = self:book():list(), nil
  for i, x in ipairs(list) do
    if x.id == id then prev = list[i - 1] or list[#list] end
  end
  self.lastChecked = prev and prev.id or nil
end

-- Keeps a check's finds for a snipe (a snipe deleted or edited meanwhile is skipped) and picks the card.
function View:found(s, listings)
  if self:book():get(s.id) ~= s then return end
  local _, value = self:prices(s)
  local finds = ns.ItemSnipes.finds(s, listings, value)
  for _, f in ipairs(finds) do
    f.name, f.key, f.link = s.name, s.key, nil
  end
  -- The listing's link, for Purchases (it carries the random suffix).
  for _, l in ipairs(listings) do
    for _, f in ipairs(finds) do
      if f.auctionID == l.auctionID then f.link = l.link end
    end
  end
  self.finds[s.id] = #finds > 0 and finds or nil
  self:pickCard()
end

-- The best find of all snipes that may buy now (not unsure, ticked, not done), or nil.
function View:card()
  local all = {}
  for id, list in pairs(self.finds) do
    local s = self:book():get(id)
    if s and s.on and not ns.ItemSnipes.done(s) and not self.unsure[id] then
      for _, f in ipairs(list) do all[#all + 1] = f end
    end
  end
  if #all == 0 then return nil end
  ns.ItemSnipes.sort(all)
  return all[1]
end

-- Picks the card; a new top find plays the find sound.
function View:pickCard()
  local before = self.cardId
  local top = self:card()
  self.cardId = top and top.auctionID or nil
  if not top or self.cardId == before then return end
  self.cardNote = nil
  self.swappedAt = self:fineTime()
  -- Only a find not on the card before this session is news: the next one in line after a buy isn't.
  self.seen = self.seen or {}
  if self.seen[top.auctionID] then return end
  self.seen[top.auctionID] = true
  self:say(string.format("Found %s at %s.", top.name, money(top.price)))
  if self:settings().sound then
    local api = self:api()
    if api and api.alert then api:alert() end
  end
end

function View:cardShown()
  return self.running and self.runBox:IsVisible() and true or false
end

function View:say(text)
  local stamp = type(self.env.date) == "function" and self.env.date("%H:%M", self:now()) or ""
  self.log = self.log or {}
  table.insert(self.log, 1, (stamp ~= "" and (stamp .. " ") or "") .. text)
  while #self.log > View.LOG_LINES do table.remove(self.log) end
end

-- Drops one find (bought, gone or refused) and picks the card again.
function View:drop(find)
  local list = self.finds[find.snipe]
  if list then
    for i, f in ipairs(list) do
      if f.auctionID == find.auctionID then table.remove(list, i) break end
    end
    if #list == 0 then self.finds[find.snipe] = nil end
  end
  self:pickCard()
end

-- Reads the card's item again (a browse since its lookup would make PlaceBid go unanswered, #273). The card
-- is bought by the next click or notch.
function View:freshen(find)
  if self.freshening then return end
  local s = self:book():get(find.snipe)
  local api = self:api()
  if not (s and api) then return end
  self.freshening = find.auctionID
  self.cardNote = "Looking it up again first..."
  local run = self.run
  api:auctions(s.key, function(listings)
    self.freshening = nil
    if not self.running or self.run ~= run then return end
    if listings then self:found(s, listings) end
    local top = self:card()
    if top and top.auctionID == find.auctionID then
      self.cardNote, self.readyAt = "Ready: buy it now.", self:fineTime()
    end
    self:render()
  end, true)
  self:render()
end

-- Buys the card. Runs inside a click or a mouse wheel notch (source names which, for the log). Nothing but
-- the checks goes before PlaceBid (#130): the view is redrawn after it.
function View:buy(source)
  local find = self:card()
  local api = self:api()
  if not (find and api and self:cardShown()) or self.buying then return end
  -- Only what the card shows, and not in the moment it changed (#267): a click or notch meant for the find
  -- before never buys a new one unseen.
  if find.auctionID ~= self.shownId or (self.swappedAt and self:fineTime() - self.swappedAt < View.SWAP) then
    return self:render()
  end
  -- The max as it is now: a % snipe's market value may have fallen since the check.
  local s = self:book():get(find.snipe)
  local _, value = self:prices(s)
  local max = s and ns.ItemSnipes.maxFor(s, value)
  if not max or find.price > max then
    self:say(string.format("Not bought: %s is now over your max.", find.name))
    self:drop(find)
    return self:render()
  end
  local money_ = api:money() or 0
  local keep = self:settings().keep or 0
  if find.price > money_ - keep then
    self.cardNote = money_ < find.price and "Not enough gold." or "It would take you below your gold to keep."
    return self:render()
  end
  if not api:fresh(find.key) then return self:freshen(find) end
  if not api:ready() then
    -- Checks hold a moment, so the next notch finds the auction house free (#277).
    self.wantBuyAt = self:fineTime()
    self.cardNote = "Wait: the auction house is still answering."
    return self:render()
  end
  self.buying = find
  local run = self.run
  api:buy(find.auctionID, find.price, function(bought, why, kind)
    if self.buying == find then self.buying = nil end
    if bought then
      self:booked(find)
    elseif kind == "unknown" then
      self.unsure[find.snipe] = true
      self:say("No answer from the auction house. It may have gone through: check your mail. " .. find.name
        .. " waits for the answer.")
    elseif kind == "unsent" then
      self.cardNote = "Not sent: " .. tostring(why) .. "."
      self:say(string.format("Not sent: %s, %s.", find.name, tostring(why)))
    else
      self:say(string.format("Not bought: %s %s.", find.name, tostring(why)))
      if kind == "gone" then
        -- Others from the same lookup may be gone too (#130): the item is looked up again next.
        self.finds[find.snipe] = nil
        self:pickCard()
        if self.running and self.run == run then self:checkNext(find.snipe) end
      else
        self:drop(find)
      end
    end
    self:render()
  end, source)
  self:render()
end

-- Records a buy on the snipe, Purchases (tooltip paid price) and the Ledger, as Disenchant snipe does.
function View:booked(find)
  local now = self:now()
  -- A late answer after "no answer" lets the snipe buy again.
  self.unsure[find.snipe] = nil
  local s, done = self:book():bought(find.snipe, find.price, now)
  if self.addon.purchases then self.addon.purchases:bought(find.key.itemID, find.link, 1, find.price, now) end
  if self.addon.ledgerAPI then self.addon.ledgerAPI:bought(find.key.itemID, find.name, 1, find.price, "Item snipe") end
  self.spent = (self.spent or 0) + find.price
  self:say(string.format("Bought %s for %s.", find.name, money(find.price)))
  if s and done then
    self.finds[s.id] = nil
    self:say(s.name .. " is done.")
  end
  self:drop(find)
  if self.running and not ns.ItemSnipes.nextToCheck(self:book():list()) then
    self:stop("Every snipe is done or unticked, so sniping stopped.")
  end
end

function View:renderRun()
  local w, c = self.window, View.COLORS
  w.detailTitle:SetText("Next buy")
  w.detailBody:SetText("")
  local find = self:card()
  local s = find and self:book():get(find.snipe)
  self.shownId = find and s and find.auctionID or nil
  if find and s then
    local _, value = self:prices(s)
    local max = ns.ItemSnipes.maxFor(s, value)
    local maxText = s.mode == "any" and "any price" or (money(max) .. (s.mode == "percent"
      and (" (" .. s.pct .. "% of market)") or " (fixed)"))
    local after = s.n and (s.bought + 1 >= s.n and string.format("%d of %d bought, snipe Done", s.n, s.n)
      or string.format("%d of %d bought", s.bought + 1, s.n)) or string.format("%d bought", s.bought + 1)
    local lines = {
      View.nameText(s) .. (s.key.itemLevel and s.key.itemLevel > 0 and color(c.dim, "  ilvl " .. s.key.itemLevel)
        or ""),
      color(c.dim, "Buyout: ") .. money(find.price),
      color(c.dim, "Your max: ") .. maxText,
      color(c.dim, "Market value: ") .. (value and (money(value) .. ", this is " .. color(
        (find.ofMarket or 100) < 100 and c.ready or c.bad, (find.ofMarket or "?") .. "%")) or "none yet"),
      color(c.dim, "After this: ") .. after,
    }
    if self.cardNote then lines[#lines + 1] = color(c.hint, self.cardNote) end
    self.cardText:SetText(table.concat(lines, "\n"))
    self.buyButton:SetText(self.buying and "Buying..." or ("Buy for " .. money(find.price)))
    self.buyButton:SetEnabled(not self.buying)
    self.buyButton:Show()
  else
    self.cardText:SetText(color(c.dim, "Nothing at or under your max yet."))
    self.buyButton:Hide()
  end
  local waiting = 0
  for id, list in pairs(self.finds) do
    local x = self:book():get(id)
    if x and x.on and not ns.ItemSnipes.done(x) and not self.unsure[id] then waiting = waiting + #list end
  end
  if find then waiting = waiting - 1 end
  local lines = {}
  if waiting > 0 then
    lines[#lines + 1] = color(c.dim, string.format("Or turn the mouse wheel over the window. %d more find%s "
      .. "waiting.", waiting, waiting == 1 and "" or "s"))
  end
  lines[#lines + 1] = color(c.dim, "Spent this session: ") .. money(self.spent or 0)
  for _, line in ipairs(self.log or {}) do lines[#lines + 1] = line end
  self.logText:SetText(table.concat(lines, "\n"))
  if not (self.keepInput.HasFocus and self.keepInput:HasFocus()) then
    self.keepInput:SetText(money(self:settings().keep))
  end
end

ns.ItemSnipeView = View
return View
