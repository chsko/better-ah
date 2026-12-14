-- The Item snipe view (#441, #443): items you searched for in Browse, each with a max and an optional
-- "Buy at most". Layout follows the mockup linked from #441. This file only draws and wires; the rules live
-- in Core/ItemSnipes.lua. Snipes are added from the Browse item page (Snipe) and edited here with the same
-- form (UI/ItemSnipeForm.lua). It is Snipe's Items tab and a source of the one snipe session (SnipeEngine,
-- #462): each check looks up one ticked snipe with SnipeAPI's item search, and the listings at or under its max
-- go to the session's Next buy card; Buy, or a mouse wheel notch, buys one with PlaceBid inside that click or
-- notch (#444).
local _, ns = ...
ns = ns or {}

local View = {}
View.__index = View
View.kind = "item"

-- Item takes the change as the pane is dragged (flex 2); the rest fit beside the narrowest list (420), 4 apart.
-- Max each holds "70% of 999g 99s" (a % snipe shows its share and today's max); Status "No market value".
-- Every is about how often the snipe session checks the snipe (#463).
View.COLUMNS = {
  { "", 4, 18, "LEFT" }, { "Item", 26, 160, "LEFT" }, { "Max each", 190, 88 }, { "Bought", 282, 44 },
  { "Cheapest", 330, 60 }, { "Status", 394, 86 }, { "Every", 484, 32 },
}
View.TOP_ROWS = 4
View.FORM_WIDTH = 216
View.COLORS = { dim = "ff9d9d9d", ready = "ff1eff00", done = "ffffd100", bad = "ffff4040", hint = "ffffcc33" }
-- A read that made the card buyable holds checks READY_HOLD seconds (#273).
View.READY_HOLD = 3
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

  local status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  -- The one Start is on Snipe's tab row (#462): this line says what this tab has ticked.
  status:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -6)
  status:SetWidth(width - 24)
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
  return panel
end

function View:layoutPanes(listWidth)
  self.width = listWidth
  self.panel:SetWidth(listWidth)
  self.list:SetWidth(listWidth)
  ns.Window.layoutRows(self.rows, self.list, ns.Window.fitColumns(View.COLUMNS, listWidth, true, 2), listWidth)
  self.empty:SetWidth(listWidth - 40)
  self.footer:SetWidth(listWidth - 24)
  self.status:SetWidth(listWidth - 24)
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
  local engine = self.window.snipeEngine
  if engine then engine:hideCard() end
end

-- While sniping runs and its card is on screen, a notch buys it (as over the card); else it scrolls.
function View:wheel(delta)
  local engine = self.window.snipeEngine
  if engine and engine:cardShown() and engine:top() then return engine:buy("the mouse wheel") end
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
  -- What this view shows may have changed the finds: the session builds its list again (#484).
  if self.window.snipeEngine then self.window.snipeEngine:dirty() end
  local snipes = self:book():list()
  local engine = self.window.snipeEngine
  local every = engine and engine:everyByKey() or {}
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
      cells[7]:SetText(ns.SnipeEngine and ns.SnipeEngine.everyText(every["item:" .. s.id], s.on,
        ns.ItemSnipes.done(s) and "Done" or nil) or "")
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
    self.status:SetText(#snipes == 0 and "" or color(View.COLORS.dim,
      string.format("%d of %d snipe%s ticked to snipe.", live, #snipes, #snipes == 1 and "" or "s")))
  end
  self.empty:SetShown(#snipes == 0)
  if self.window.model.view == "itemsnipe" then self:renderDetail(selected) end
  -- Ticking, deleting or saving changes the tab's count, also while no session runs (#463).
  if self.window.snipeHub then self.window.snipeHub:render() end
end

function View:renderDetail(s)
  local w = self.window
  -- While sniping runs, the detail panel is the session's Next buy card (mockup, #462); the form still wins.
  local engine = w.snipeEngine
  if engine and (engine.running or (engine:hasSession() and not s)) and not self.form:isOpen() then
    self.form:hide()
    self.detailButtons:Hide()
    return engine:showCard()
  end
  if engine then engine:hideCard() end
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

-- In the snipe session (#444, #462) ---------------------------------------------------------------------------

function View:settings()
  return ns.SnipeView.settings(self.addon)
end

function View:api()
  return self.addon.snipeAPI
end

function View:fineTime()
  local t = self.env.GetTime and self.env.GetTime()
  return tonumber(t) or self:now()
end

-- Whether a snipe still buys: ticked, not done, and its last buy not waiting for an answer.
function View:live(s)
  return s ~= nil and s.on and not ns.ItemSnipes.done(s) and not self.unsure[s.id]
end

-- The session's rules of this kind: one per ticked snipe that isn't done, weighted by the gold a find makes
-- under its max (SnipeQueue.weight).
function View:engineRules()
  local out = {}
  for _, s in ipairs(self:book():list()) do
    if s.on and not ns.ItemSnipes.done(s) then
      local _, value = self:prices(s)
      out[#out + 1] = { key = "item:" .. s.id, snipe = s, weight = ns.SnipeQueue.weight({ kind = "item",
        mode = s.mode, value = value, max = ns.ItemSnipes.maxFor(s, value) }) }
    end
  end
  return out
end

function View:engineCount()
  local n = #self:engineRules()
  if n == 0 then return nil end
  return string.format("%d item%s", n, n == 1 and "" or "s")
end

function View:engineBegin(run, engine)
  if self.form:isOpen() then self.form:close() end
  self.engine, self.run, self.running = engine, run, true
  self.finds, self.readyAt, self.freshening = {}, nil, nil
  -- Snipes whose last buy got no answer (it may have gone through) stay out of buying until its answer comes;
  -- a new Start, after checking the mail, lets them buy again.
  self.unsure = {}
  self.lastChecked, self.checkedAt = nil, nil
end

function View:engineEnd()
  if not self.running then return end
  self.running, self.run = false, nil
  self.finds = {}
end

function View:engineBusy()
  return self.buying ~= nil
end

function View.engineHeld()
  return 0 -- a snipe whose buy has no answer stays out of buying instead
end

function View:engineHold()
  if not self.running then return nil end
  if self.buying then return "a buy waits for its answer" end
  if self.freshening then return "reading the next buy's item again" end
  if self.readyAt and self:fineTime() - self.readyAt < View.READY_HOLD then return ns.SnipeView.READY end
  return nil
end

-- Looks up one snipe's auctions.
function View:engineCheck(rule, run, done)
  local s = rule.snipe
  local api = self:api()
  api:auctions(s.key, function(listings)
    if not self.running or self.run ~= run then return end
    self.lastChecked, self.checkedAt = s.id, self:now()
    if listings then self:found(s, listings) end
    done(not listings and "no answer from the auction house" or nil)
  end)
end

-- Keeps a check's finds for a snipe (a snipe deleted or edited meanwhile is skipped).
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
end

-- The finds of every snipe that may buy now, for the card.
function View:engineFinds()
  local out = {}
  if not self.running then return out end
  for id, list in pairs(self.finds) do
    local s = self:book():get(id)
    if self:live(s) then
      local _, value = self:prices(s)
      for i, f in ipairs(list) do
        out[#out + 1] = { id = "item:" .. f.auctionID, name = f.name, price = f.price, any = s.mode == "any",
          at = i, ref = f, link = f.link, itemKey = f.key,
          profit = ns.SnipeQueue.profitOf({ kind = "item", value = value, price = f.price }) }
      end
    end
  end
  return out
end

function View:engineFresh(find)
  local api = self:api()
  return not (api and api.fresh) or api:fresh(find.ref.key)
end

function View:engineFreshen(find)
  return self:freshen(find.ref)
end

function View:say(text)
  local engine = self.engine or self.window.snipeEngine
  if engine then engine:say(text) end
end

-- Drops one find (bought, gone, passed or refused).
function View:drop(find)
  local list = self.finds[find.snipe]
  if list then
    for i, f in ipairs(list) do
      if f.auctionID == find.auctionID then table.remove(list, i) break end
    end
    if #list == 0 then self.finds[find.snipe] = nil end
  end
end

function View:enginePass(find)
  self:drop(find.ref)
  self:say(string.format("Passed %s.", find.name))
end

function View:engineCard(find)
  local f, c = find.ref, View.COLORS
  local s = self:book():get(f.snipe)
  if not s then return { buy = "Buy for " .. money(f.price), lines = {} } end
  local _, value = self:prices(s)
  local max = ns.ItemSnipes.maxFor(s, value)
  local maxText = s.mode == "any" and "any price" or (money(max) .. (s.mode == "percent"
    and (" (" .. s.pct .. "% of market)") or " (fixed)"))
  local after = s.n and (s.bought + 1 >= s.n and string.format("%d of %d bought, snipe Done", s.n, s.n)
    or string.format("%d of %d bought", s.bought + 1, s.n)) or string.format("%d bought", s.bought + 1)
  return { what = s.key.itemLevel and s.key.itemLevel > 0 and ("ilvl " .. s.key.itemLevel) or nil,
    buy = "Buy for " .. money(f.price), lines = {
      color(c.dim, "Buyout: ") .. money(f.price),
      color(c.dim, "Your max: ") .. maxText,
      color(c.dim, "Market value: ") .. (value and (money(value) .. ", this is " .. color(
        (f.ofMarket or 100) < 100 and c.ready or c.bad, (f.ofMarket or "?") .. "%")) or "none yet"),
      color(c.dim, "After this: ") .. after,
    } }
end

-- Reads the card's item again (a browse since its lookup would make PlaceBid go unanswered, #273). The card is
-- bought by the next click or notch.
function View:freshen(find)
  if self.freshening then return end
  local s = self:book():get(find.snipe)
  local api = self:api()
  if not (s and api) then return end
  self.freshening = find.auctionID
  if self.engine then self.engine:note("Looking it up again first...") end
  local run, engine = self.run, self.engine
  api:auctions(s.key, function(listings)
    self.freshening = nil
    if not self.running or self.run ~= run then return end
    if listings then self:found(s, listings) end
    for _, f in ipairs(self.finds[s.id] or {}) do
      if f.auctionID == find.auctionID then
        self.readyAt = self:fineTime()
        if engine then engine:note("Ready: buy it now.") end
      end
    end
    if engine then engine:refresh() end
  end, true)
  if engine then engine:refresh() end
end

-- Buys a find. Runs inside a click or a mouse wheel notch (source names which, for the log); the engine checked
-- the card and the limits. Nothing but the checks goes before PlaceBid (#130).
function View:engineBuy(top, source)
  local find, api, engine = top.ref, self:api(), self.engine
  if not (self.running and api) or self.buying then return end
  -- The max as it is now: a % snipe's market value may have fallen since the check.
  local s = self:book():get(find.snipe)
  local _, value = self:prices(s)
  local max = s and ns.ItemSnipes.maxFor(s, value)
  if not max or find.price > max then
    self:say(string.format("Not bought: %s is now over your max.", find.name))
    self:drop(find)
    return engine and engine:refresh()
  end
  if not api:fresh(find.key) then return self:freshen(find) end
  if not api:ready() then
    -- Checks hold a moment, so the next notch finds the auction house free (#277).
    if engine then
      engine:wantBuy()
      engine:note("Wait: the auction house is still answering.")
      engine:refresh()
    end
    return
  end
  self.buying = find
  api:buy(find.auctionID, find.price, function(bought, why, kind)
    if self.buying == find then self.buying = nil end
    if bought then
      self:booked(find)
    elseif kind == "unknown" then
      self.unsure[find.snipe] = true
      self:say("No answer from the auction house. It may have gone through: check your mail. " .. find.name
        .. " waits for the answer.")
    elseif kind == "unsent" then
      if engine then engine:note("Not sent: " .. tostring(why) .. ".") end
      self:say(string.format("Not sent: %s, %s.", find.name, tostring(why)))
    else
      if engine then engine:missed() end
      self:say(string.format("Not bought: %s %s.", find.name, tostring(why)))
      -- Gone: others from the same lookup may be gone too (#130); the snipe is checked again next.
      if kind == "gone" then
        self.finds[find.snipe] = nil
        if engine and self.running then engine:checkSoon("item:" .. find.snipe) end
      else
        self:drop(find)
      end
    end
    if engine then engine:refresh() end
  end, source)
  if engine then engine:refresh() end
end

-- Records a buy on the snipe, Purchases (tooltip paid price) and the Ledger, as Disenchant snipe does.
function View:booked(find)
  local now = self:now()
  -- A late answer after "no answer" lets the snipe buy again.
  self.unsure[find.snipe] = nil
  local s, done = self:book():bought(find.snipe, find.price, now)
  if self.addon.purchases then self.addon.purchases:bought(find.key.itemID, find.link, 1, find.price, now) end
  if self.addon.ledgerAPI then self.addon.ledgerAPI:bought(find.key.itemID, find.name, 1, find.price, "Item snipe") end
  local line = string.format("Bought %s for %s.", find.name, money(find.price))
  if self.engine then self.engine:bought(find.price, line) end
  if s and done then
    self.finds[s.id] = nil
    self:say(s.name .. " is done.")
  end
  self:drop(find)
end

ns.ItemSnipeView = View
return View
