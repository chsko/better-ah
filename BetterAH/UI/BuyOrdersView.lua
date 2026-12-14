-- The Buy orders view (#314, #315): commodities to buy up to a max price each, a quantity and a budget.
-- Layout follows the mockup linked from #314. This file only draws and wires; the rules live in
-- Core/BuyOrders.lua. Start (#316) checks the ticked orders' listings in turn through PostingAPI's search queue
-- and puts what can be bought on the Next buy card; Buy, or a mouse wheel notch over the view, asks for a
-- price quote (inside the click, as StartCommoditiesPurchase needs) and confirms it only when it matches the
-- plan (BuyOrders.quoteOk).
local _, ns = ...
ns = ns or {}

local BuyOrdersView = {}
BuyOrdersView.__index = BuyOrdersView

-- Item takes the change as the pane is dragged (flex 2); the rest fit beside the narrowest list (420), 4 apart,
-- each wide enough for its heading on one line. Spent holds two gold amounts on one line ("999g 99s / 999g 99s";
-- at 84 "15g 20s / 15g 20s" wrapped, #437). The room comes from Max each and Cheapest, which show gold and silver
-- only once there is gold ("45g 12s", Money.short), and from Bought ("200/200").
BuyOrdersView.COLUMNS = {
  { "", 4, 18, "LEFT" }, { "Item", 26, 160, "LEFT" }, { "Max each", 190, 56 }, { "Bought", 250, 44 },
  { "Spent", 298, 102 }, { "Cheapest", 404, 56 }, { "Status", 464, 54 },
}
-- The button row above the list; the column headings sit 32 below this, just under the buttons, with no status
-- line between (the status sits beside Start).
BuyOrdersView.TOP_ROWS = 4
-- Seconds between one check's end and the next (the auction house's own throttle sets the real pace, as for
-- sniping, #279), how often a held check looks again, and the session log's length.
BuyOrdersView.REST, BuyOrdersView.HOLD_POLL, BuyOrdersView.LOG_LINES = 0.05, 0.25, 8
BuyOrdersView.FORM_WIDTH = 216 -- fits the narrowest detail pane (DetailPane.MIN 240)
BuyOrdersView.COLORS = { dim = "ff9d9d9d", ready = "ff1eff00", filled = "ffffd100", bad = "ffff4040",
  hint = "ffffcc33", link = "ff71d5ff" }
BuyOrdersView.ERRORS = {
  item = "Type the name of an item your scans have seen, like Swiftthistle.",
  max = "Type the most to pay each, like 5s 50c.",
  quantity = "Type how many to buy, like 200.",
  budget = "Type a budget that buys at least one at your max, like 10g.",
  locked = "This order has bought some already. Make a new order for another item.",
}

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end

function BuyOrdersView.statusText(order, ready)
  local s = ns.BuyOrders.status(order, ready)
  local c = BuyOrdersView.COLORS
  if s == "Filled" then return color(c.filled, s) end
  if s == "Waiting" or s == "Off" then return color(c.dim, s) end
  return color(c.ready, s)
end

-- "The budget stops it first: about 181 at 5s 50c." or "Stops at 200: 11g at most."
function BuyOrdersView.hintText(order)
  local which, count = ns.BuyOrders.limitHint(order)
  if which == "budget" then
    return string.format("The budget stops it first: about %d at %s.", count, money(order.max))
  end
  return string.format("Stops at %d: %s at most.", count, money(count * order.max))
end

function BuyOrdersView.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, offset = 0, ready = {}, plans = {},
    listings = {}, unsure = {} }, BuyOrdersView)
end

-- The saved orders.
function BuyOrdersView:book()
  -- Init.lua makes it from BetterAHDB.buyOrders; this is for a client where that didn't happen.
  local addon = self.addon
  if not addon.buyOrders then addon.buyOrders = ns.BuyOrders.new({}) end
  return addon.buyOrders
end

function BuyOrdersView:now()
  local f = self.env.GetServerTime
  return type(f) == "function" and f() or 0
end

function BuyOrdersView:marketKey()
  return ns.AuctionAPI and ns.AuctionAPI.currentMarket and ns.AuctionAPI.currentMarket(self.env) or nil
end

-- The latest scan's cheapest per unit of an item, the scan's time, and the market value.
function BuyOrdersView:prices(item)
  local prices, key = self.addon.prices, self:marketKey()
  if not (prices and key and item) then return nil end
  local id = "i:" .. item
  local current = prices.current and prices:current(key, id)
  local value = prices.marketValue and prices:marketValue(key, id, self:now())
  return current and current.lowest, current and current.seen, value
end

-- The item id and its name as the scans know it, for a typed name, or nil. The last answer is kept, so typing
-- in the other fields doesn't walk every scanned item again.
function BuyOrdersView:itemFor(name)
  local wanted = name:lower()
  local last = self.lastItem
  if last and last.wanted == wanted then return last.item, last.name end
  local item, known = self:findItem(wanted)
  -- Only a hit is kept: a scan that finishes while the form is open may bring the item.
  self.lastItem = item and { wanted = wanted, item = item, name = known } or nil
  return item, known
end

function BuyOrdersView:findItem(wanted)
  local prices, key = self.addon.prices, self:marketKey()
  if not (prices and key and prices.items) then return nil end
  local api = self.addon.auctionAPI
  local nameOf = api and api.itemName and function(item) return api:itemName(item) end
  for _, it in ipairs(prices:items(key, nameOf)) do
    if it.name and it.name:lower() == wanted then
      return tonumber((tostring(it.item):match("^i:(%d+)$"))), it.name
    end
  end
  return nil
end

function BuyOrdersView:build(f, x, y, width, height)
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
  ns.Window.tooltip(env, start, "Start", "Checks your ticked orders in turn. What is listed at or under your max "
    .. "shows on the Next buy card: click Buy or turn the mouse wheel to buy it.")
  start:SetScript("OnClick", function() if self.running then self:stop() else self:start() end end)
  self.startButton = start
  local status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("LEFT", start, "RIGHT", 8, 0)
  status:SetJustifyH("LEFT")
  if status.SetWordWrap then status:SetWordWrap(false) end
  self.status = status
  local new = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  new:SetSize(100, 22)
  new:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -24, 0)
  new:SetText("New order")
  ns.Window.tooltip(env, new, "New order", "Buy an item up to a max price each, a quantity and a budget, "
    .. "cheapest first.")
  new:SetScript("OnClick", function() self:newOrder() end)
  self.newButton = new

  local list = env.CreateFrame("Frame", nil, panel)
  list:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -BuyOrdersView.TOP_ROWS)
  list:SetSize(width, height - BuyOrdersView.TOP_ROWS)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta) self:wheel(delta) end)
  self.list = list
  self.rows = w:buildRows(list, BuyOrdersView.COLUMNS, function(i) self:selectRow(i) end,
    function(offset) self.offset = offset; self:render() end)
  for r, cells in ipairs(self.rows) do
    -- One line per row: a long value is cut, never wrapped onto the next row (#437).
    for _, cell in ipairs(cells) do
      if cell.SetWordWrap then cell:SetWordWrap(false) end
    end
    local box = env.CreateFrame("CheckButton", nil, cells.button, "UICheckButtonTemplate")
    box:SetSize(18, 18)
    box:SetPoint("LEFT", cells.button, "LEFT", 2, 0)
    box:SetScript("OnClick", function(b) self:setOn(r + self.offset, b:GetChecked()) end)
    ns.Window.tooltip(env, box, "Buy this order", "Tick to buy this order while buying runs, untick to keep it "
      .. "without buying.")
    cells.check = box
  end

  local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  empty:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -BuyOrdersView.TOP_ROWS - 62) -- below the column headings
  empty:SetWidth(width - 40)
  empty:SetJustifyH("LEFT")
  empty:SetText("No buy orders yet. Press New order to buy an item up to a max price each.")
  self.empty = empty

  local footer = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  footer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 6)
  footer:SetWidth(width - 24)
  footer:SetJustifyH("LEFT")
  if footer.SetWordWrap then footer:SetWordWrap(false) end
  footer:SetText("Buys stop at the quantity, the budget or your gold to keep, whichever comes first.")
  self.footer = footer

  self:buildDetailButtons()
  self:buildForm()
  self:buildRun()
  return panel
end

-- Lays the list out for a width, as the divider beside the detail panel is dragged.
function BuyOrdersView:layoutPanes(listWidth)
  self.width = listWidth
  self.panel:SetWidth(listWidth)
  self.list:SetWidth(listWidth)
  ns.Window.layoutRows(self.rows, self.list, ns.Window.fitColumns(BuyOrdersView.COLUMNS, listWidth, true, 2),
    listWidth)
  self.empty:SetWidth(listWidth - 40)
  self.footer:SetWidth(listWidth - 24)
end

-- Renew, Edit and Delete under a selected order's details.
function BuyOrdersView:buildDetailButtons()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  box:SetSize(BuyOrdersView.FORM_WIDTH, 22)
  box:Hide()
  self.detailButtons = box
  local third = math.floor((BuyOrdersView.FORM_WIDTH - 8) / 3)
  local renew = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  renew:SetSize(third, 22)
  renew:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 0)
  renew:SetText("Renew")
  ns.Window.tooltip(env, renew, "Renew", "Start this order over with the same limits: bought and spent go back "
    .. "to 0, and it is ticked to buy again.")
  renew:SetScript("OnClick", function() self:renewSelected() end)
  self.renewButton = renew
  local edit = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  edit:SetSize(third, 22)
  edit:SetPoint("LEFT", renew, "RIGHT", 4, 0)
  edit:SetText("Edit")
  ns.Window.tooltip(env, edit, "Edit", "Change the max each, quantity or budget. Bought and spent stay.")
  edit:SetScript("OnClick", function() self:editSelected() end)
  self.editButton = edit
  local delete = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  delete:SetSize(third, 22)
  delete:SetPoint("LEFT", edit, "RIGHT", 4, 0)
  delete:SetText("Delete")
  ns.Window.tooltip(env, delete, "Delete", "Remove this order. Your Ledger keeps its buys.")
  delete:SetScript("OnClick", function() self:deleteSelected() end)
  self.deleteButton = delete

  -- "Investment: <name>, sell by <date>" under the order's details: a click opens it in Investments (#317).
  local link = env.CreateFrame("Button", nil, w.detailLayer)
  link:SetPoint("TOPLEFT", w.detailBody, "BOTTOMLEFT", 0, -10)
  link:SetSize(BuyOrdersView.FORM_WIDTH, 16)
  local text = link:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("LEFT", link, "LEFT", 0, 0)
  text:SetWidth(BuyOrdersView.FORM_WIDTH)
  text:SetJustifyH("LEFT")
  if text.SetWordWrap then text:SetWordWrap(false) end
  link:SetFontString(text)
  link:SetScript("OnClick", function() self:openInvestment() end)
  ns.Window.tooltip(env, link, "Investment", "This order's buys go into this investment. Click to open it in "
    .. "Investments.")
  link:Hide()
  self.investLink = link
end

-- The linked investment's line under an order's details.
function BuyOrdersView:renderInvestLink(o)
  local inv = self:investment(o)
  if not inv then return self.investLink:Hide() end
  local by = inv.sellBy and ns.InvestmentsView and ns.InvestmentsView.dayText(self.env, inv.sellBy) or ""
  self.investLink:SetText(color(BuyOrdersView.COLORS.dim, "Investment: ")
    .. color(BuyOrdersView.COLORS.link, inv.name .. (by ~= "" and (", sell by " .. by) or "")))
  self.investLink:Show()
end

-- Opens the selected order's investment in Investments.
function BuyOrdersView:openInvestment()
  local inv = self:investment(self.selected and self:book():get(self.selected))
  local view = self.window.investmentsView
  if not (inv and view) then return end
  -- An open Investments form keeps its panel: the view is shown as it is, so the draft isn't lost.
  if not view.editing then view.tab, view.selected, view.offset = "open", inv.id, 0 end
  self.window:select("investments")
end

-- The New order / Edit form, on the detail panel.
function BuyOrdersView:buildForm()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  box:SetSize(BuyOrdersView.FORM_WIDTH, 300)
  box:Hide()
  self.form = box
  local half = math.floor((BuyOrdersView.FORM_WIDTH - 12) / 2)
  self.inputs = {}
  local function field(key, label, x, y, width, tip)
    local l = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    l:SetPoint("TOPLEFT", box, "TOPLEFT", x, y)
    l:SetText(label)
    local e = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
    e:SetSize(width - 6, 20)
    e:SetPoint("TOPLEFT", box, "TOPLEFT", x + 6, y - 14)
    e:SetAutoFocus(false)
    e:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(b) b:ClearFocus() end)
    e:SetScript("OnTextChanged", function(_, user) if user then self:renderPreview() end end)
    if tip then ns.Window.tooltip(env, e, label, tip) end
    self.inputs[key] = e
    return e
  end
  field("name", "Item", 0, 0, BuyOrdersView.FORM_WIDTH)
  local prices = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  prices:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -38)
  prices:SetWidth(BuyOrdersView.FORM_WIDTH)
  prices:SetJustifyH("LEFT")
  self.itemPrices = prices
  field("max", "Max each", 0, -56, half, "The most to pay for one. Listings above it are never bought.")
  field("n", "Quantity", half + 12, -56, half, "How many to buy in all.")
  field("budget", "Budget", 0, -96, half, "The most to spend in all.")

  -- The investment its buys fill (#317), when Investments is there.
  local investLabel = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  investLabel:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -136)
  investLabel:SetText("Investment")
  self.investLabel = investLabel
  local drop = ns.Dropdown.radio(env, box, { width = BuyOrdersView.FORM_WIDTH, title = "Investment",
    tip = "The investment this order's buys go into: their units and cost add to it. None keeps the order "
      .. "on its own.",
    options = function() return self.investOptions or { { "none", "None" } } end,
    get = function() return self.editing and self.editing.investment or "none" end,
    set = function(value) if self.editing then self.editing.investment = value end end })
  drop:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -150)
  self.investDrop = drop

  local preview = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  preview:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -184)
  preview:SetWidth(BuyOrdersView.FORM_WIDTH)
  preview:SetJustifyH("LEFT")
  preview:SetSpacing(3)
  self.preview = preview

  local save = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  save:SetSize(100, 22)
  save:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  save:SetText("Save order")
  save:SetScript("OnClick", function() self:save() end)
  save:Hide()
  self.saveButton = save
  local cancel = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  cancel:SetSize(100, 22)
  cancel:SetPoint("LEFT", save, "RIGHT", 6, 0)
  cancel:SetText("Cancel")
  cancel:SetScript("OnClick", function() self:closeForm() end)
  cancel:Hide()
  self.cancelButton = cancel
end

function BuyOrdersView:show()
  self:render()
end

-- Hides what this view put on the shared detail panel, when another view is shown.
function BuyOrdersView:hide()
  self:dropFocus()
  self.confirmDelete = nil
  if self.form then self.form:Hide() end
  if self.saveButton then self.saveButton:Hide(); self.cancelButton:Hide() end
  if self.detailButtons then self.detailButtons:Hide() end
  if self.investLink then self.investLink:Hide() end
  if self.runBox then self.runBox:Hide() end
end

function BuyOrdersView:dropFocus()
  for _, e in pairs(self.inputs or {}) do
    if e.HasFocus and e:HasFocus() then e:ClearFocus() end
  end
end

function BuyOrdersView:scroll(by)
  self.offset = math.max(0, self.offset + by)
  self:render()
end

function BuyOrdersView:selectRow(r)
  local order = self.shown and self.shown[r + self.offset]
  -- While the form is open it keeps the detail panel: Save or Cancel first, so a draft isn't lost.
  if not order or self.editing then return end
  self.confirmDelete = nil
  self.selected = (self.selected ~= order.id) and order.id or nil
  self:render()
end

function BuyOrdersView:setOn(index, on)
  local order = self.shown and self.shown[index]
  if order then self:book():tick(order.id, on) end
  -- An unticked order leaves the card at once, even while checks wait for the pointer on it.
  if self.running then self:replanAll() end
  self:render()
end

-- Counts the latest Ledger sales against the investments once as the form opens, so a sold-out one isn't
-- offered (it walks the Ledger, too much for every keystroke).
function BuyOrdersView:syncInvestments()
  local view = self.window.investmentsView
  if view and view.syncSales and self.addon.investments then view:syncSales() end
end

function BuyOrdersView:newOrder()
  -- An open form keeps the detail panel until Save or Cancel, so a draft isn't lost.
  if self.editing then return end
  self.lastItem = nil
  self.editing = { id = nil, investment = "none" }
  self:syncInvestments()
  self.message, self.confirmDelete = nil, nil
  for _, e in pairs(self.inputs) do e:SetText("") end
  self:render()
end

function BuyOrdersView:editSelected()
  local o = self.selected and self:book():get(self.selected)
  if not o then return end
  self.lastItem = nil
  self.editing = { id = o.id, investment = self:investment(o) and o.investment or "none" }
  self:syncInvestments()
  self.message, self.confirmDelete = nil, nil
  local values = { name = o.name, max = money(o.max), n = tostring(o.n), budget = money(o.budget) }
  for k, e in pairs(self.inputs) do e:SetText(values[k] or "") end
  self:render()
end

function BuyOrdersView:renewSelected()
  local o = self.selected and self:book():get(self.selected)
  if not o then return end
  self:book():renew(o.id)
  self.confirmDelete = nil
  self:render()
end

function BuyOrdersView:deleteSelected()
  local o = self.selected and self:book():get(self.selected)
  if not o then return end
  if self.confirmDelete ~= o.id then
    self.confirmDelete = o.id
    return self:render()
  end
  self:book():remove(o.id)
  self.selected, self.confirmDelete = nil, nil
  self:render()
end

function BuyOrdersView:closeForm()
  self:dropFocus()
  self.editing, self.message = nil, nil
  self:render()
end

-- What the form holds, as BuyOrders fields (a field that can't be read is nil, so BuyOrders names it).
function BuyOrdersView:readForm()
  local i = self.inputs
  local name = (i.name:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local item, known = nil, nil
  if name ~= "" then item, known = self:itemFor(name) end
  local count = (i.n:GetText() or ""):gsub("%s", "")
  return { name = known or name, item = item, max = ns.Money.parse(i.max:GetText() or ""),
    n = count:match("^%d+$") and tonumber(count) or nil, budget = ns.Money.parse(i.budget:GetText() or "") }
end

-- Whether an investment can take an order's buys: the same item, and still open (one that sold out is
-- closed, and buys into it would never be counted as sold).
function BuyOrdersView.fits(inv, item)
  return inv ~= nil and inv.item ~= nil and inv.item == item and not inv.closed
    and (not ns.Investments or ns.Investments.isOpen(inv))
end

-- The investment an order is linked to, or nil (none, Investments isn't there, or it no longer fits).
function BuyOrdersView:investment(o)
  local book = self.addon.investments
  local inv = o and o.investment and book and book.get and book:get(o.investment) or nil
  return BuyOrdersView.fits(inv, o and o.item) and inv or nil
end

-- The item the form's Investment choices are for: the typed one, or the edited order's while its name is
-- unchanged (the client may not know the name yet after login).
function BuyOrdersView:formItem()
  local f = self:readForm()
  if f.item then return f.item, f.name end
  local o = self.editing and self.editing.id and self:book():get(self.editing.id)
  if o and f.name:lower() == o.name:lower() then return o.item, o.name end
  return nil, f.name
end

-- The form's Investment choices: None, the open investments of the form's item, and New for that item
-- (not while Investments' own form is open: it would replace that draft). { { value, label }, ... }.
function BuyOrdersView:investmentOptions()
  local out = { { "none", "None" } }
  local book = self.addon.investments
  local item, name = nil, nil
  if self.editing then item, name = self:formItem() end
  if not (book and book.openFor and item) then return out end
  for _, inv in ipairs(book:openFor(item)) do
    if BuyOrdersView.fits(inv, item) then
      local by = inv.sellBy and ns.InvestmentsView and ns.InvestmentsView.dayText(self.env, inv.sellBy) or ""
      out[#out + 1] = { inv.id, by ~= "" and (inv.name .. ", sell by " .. by) or inv.name }
    end
  end
  local view = self.window.investmentsView
  if view and view.newFrom and not view.editing then out[#out + 1] = { "new", "New: " .. name } end
  return out
end

-- Links a saved order to the form's pick: an open investment of its item, or none. New opens Investments'
-- form for the item, and only its Save links the order, to what was saved if it fits the order's item (Cancel
-- keeps the link it had). Without Investments the link is kept as it is.
function BuyOrdersView:linkSaved(o, pick)
  local book, investments = self:book(), self.addon.investments
  if not (investments and investments.get) then return end
  if pick == "new" then
    local view = self.window.investmentsView
    if not view then return end
    local id = o.id
    view:newFrom({ item = o.item, name = o.name, n = 0, cost = 0 }, function(invId)
      local order = book:get(id)
      if not order then return end
      if BuyOrdersView.fits(investments:get(invId), order.item) then
        book:link(id, invId)
      else
        self:say(order.name .. " isn't linked: the new investment is for another item.")
      end
    end)
    return
  end
  local inv = type(pick) == "number" and investments:get(pick) or nil
  book:link(o.id, BuyOrdersView.fits(inv, o.item) and pick or nil)
end

function BuyOrdersView:save()
  local editing = self.editing
  if not editing then return end
  self:dropFocus()
  local f = self:readForm()
  local o, err
  local book = self:book()
  if editing.id then
    local old = book:get(editing.id)
    -- A name the scans don't know keeps no item: refused, rather than the old item under a new name.
    if old and not f.item and f.name:lower() ~= old.name:lower() then
      err = old.bought > 0 and "locked" or "item"
    else
      o, err = book:update(editing.id, f)
      if not o and err == "item" and old and f.item and f.item ~= old.item and old.bought > 0 then err = "locked" end
    end
  else
    f.t = self:now()
    o, err = book:add(f)
  end
  if not o then
    self.message = BuyOrdersView.ERRORS[err] or BuyOrdersView.ERRORS.item
    return self:render()
  end
  self.editing, self.message, self.selected = nil, nil, o.id
  self:linkSaved(o, editing.investment)
  if self.running then
    -- New limits or a new item: what was seen for the order before no longer plans it.
    if editing.id then self.listings[o.id] = nil end
    self:replanAll()
  end
  self:render()
end

function BuyOrdersView:render()
  if not self.panel then return end
  local orders = self:book():list()
  self.shown = orders
  local visible = #self.rows
  self.offset = math.max(0, math.min(self.offset, math.max(0, #orders - visible)))
  ns.Window.syncScrollBar(self.rows.scrollBar, self.offset, #orders)
  local selected
  for r = 1, visible do
    local cells, o = self.rows[r], orders[r + self.offset]
    if o then
      local filled = ns.BuyOrders.filled(o)
      local price = self:prices(o.item)
      cells[1]:SetText("")
      cells[2]:SetText(o.on and not filled and o.name or color(BuyOrdersView.COLORS.dim, o.name))
      cells[3]:SetText(ns.Money.short(o.max))
      cells[4]:SetText(string.format("%d/%d", o.bought, o.n))
      cells[5]:SetText(string.format("%s / %s", ns.Money.short(o.spent), ns.Money.short(o.budget)))
      cells[6]:SetText(price and ns.Money.short(price) or color(BuyOrdersView.COLORS.dim, "-"))
      cells[7]:SetText(BuyOrdersView.statusText(o, self.ready[o.id]))
      cells.check:SetChecked(o.on)
      cells.check:Show()
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.check:Hide()
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(o ~= nil and o.id == self.selected)
  end
  for _, o in ipairs(orders) do
    if o.id == self.selected then selected = o end
  end
  if not selected then self.selected = nil end
  local running = 0
  for _, o in ipairs(orders) do
    if o.on and not ns.BuyOrders.filled(o) then running = running + 1 end
  end
  if self.running then
    local checked = self.lastChecked and self:book():get(self.lastChecked)
    self.status:SetText(string.format("Checking %d order%s.%s", running, running == 1 and "" or "s",
      checked and (" " .. checked.name .. " " .. ns.Time.ago(self.checkedAt, self:now()) .. ".") or ""))
  else
    self.status:SetText(self.runMessage or (#orders == 0 and "" or color(BuyOrdersView.COLORS.dim,
      string.format("%d of %d order%s still buying.", running, #orders, #orders == 1 and "" or "s"))))
  end
  self.startButton:SetText(self.running and "Stop" or "Start")
  self.empty:SetShown(#orders == 0)
  self.newButton:SetEnabled(self.editing == nil)
  if self.window.model.view == "orders" then self:renderDetail(selected) end
end

-- Under the form: the item's prices, which limit stops the order first, and what is wrong.
function BuyOrdersView:renderPreview()
  if not self.editing then return end
  self:renderInvestDrop()
  local f = self:readForm()
  local c = BuyOrdersView.COLORS
  if f.item then
    local price, _, value = self:prices(f.item)
    local parts = {}
    parts[#parts + 1] = "Cheapest " .. (price and money(price) or "not in your latest scan")
    if value then parts[#parts + 1] = "market value " .. money(value) end
    self.itemPrices:SetText(color(c.dim, table.concat(parts, ", ")))
  else
    self.itemPrices:SetText("")
  end
  local lines = {}
  if f.max and f.max > 0 and f.n and f.n > 0 and f.budget and f.budget >= f.max then
    lines[#lines + 1] = color(c.hint, BuyOrdersView.hintText(f))
  end
  if self.message then
    lines[#lines + 1] = ""
    lines[#lines + 1] = color(c.bad, self.message)
  end
  self.preview:SetText(table.concat(lines, "\n"))
end

-- Shows the Investment pick when Investments is there, and drops a pick the item no longer has.
function BuyOrdersView:renderInvestDrop()
  local on = self.addon.investments ~= nil and self.window.investmentsView ~= nil
  self.investLabel:SetShown(on)
  self.investDrop:SetShown(on)
  if not on then return end
  -- Worked out once here; the drop-down reads this list.
  self.investOptions = self:investmentOptions()
  local pick, found = self.editing.investment, false
  for _, option in ipairs(self.investOptions) do
    if option[1] == pick then found = true end
  end
  -- Only an item that is known drops a pick: while the name is being typed it stays (Save checks it again).
  if not found and self:formItem() then self.editing.investment = "none" end
  self.investDrop.refresh()
end

function BuyOrdersView:renderDetail(o)
  local w = self.window
  local editing = self.editing ~= nil
  -- While buying runs, the detail panel is the Next buy card and the session (mockup); the form still wins.
  local run = self.running and not editing
  self.runBox:SetShown(run)
  if run then
    self.form:Hide(); self.saveButton:Hide(); self.cancelButton:Hide(); self.detailButtons:Hide()
    self.investLink:Hide()
    return self:renderRun()
  end
  self.form:SetShown(editing)
  self.saveButton:SetShown(editing)
  self.cancelButton:SetShown(editing)
  self.detailButtons:SetShown(not editing and o ~= nil)
  if editing or not o then self.investLink:Hide() end
  if editing then
    w.detailTitle:SetText(self.editing.id and "Edit order" or "New order")
    w.detailBody:SetText("")
    self:renderPreview()
    return
  end
  if not o then
    w.detailTitle:SetText("Buy orders")
    w.detailBody:SetText("Click an order to see it.\n\nA buy order buys an item, cheapest first, up to a max "
      .. "price each, a quantity and a budget.")
    return
  end
  local c = BuyOrdersView.COLORS
  w.detailTitle:SetText(o.name)
  local lines = {}
  local function add(text) lines[#lines + 1] = text end
  local function kv(label, value) add(color(c.dim, label .. ": ") .. value) end
  local filled = ns.BuyOrders.filled(o)
  if filled then
    local units = ns.BuyOrders.left(o)
    add(color(c.filled, units <= 0 and "Filled: quantity reached" or "Filled: budget reached"))
  else
    add(BuyOrdersView.statusText(o, self.ready[o.id]))
  end
  add("")
  kv("Bought", string.format("%d of %d", o.bought, o.n))
  kv("Spent", string.format("%s of %s", money(o.spent), money(o.budget)))
  local average = ns.BuyOrders.average(o)
  if average then kv("Average each", money(average)) end
  kv("Max each", money(o.max))
  if o.first then
    local day = function(t) return ns.InvestmentsView and ns.InvestmentsView.dayText(self.env, t) or "" end
    local first, last = day(o.first), day(o.last)
    if first ~= "" then kv("Buys", first == last and first or (first .. " to " .. last)) end
  end
  if not filled then
    local price, seen, value = self:prices(o.item)
    add("")
    kv("Cheapest now", price and money(price) or "not in your latest scan")
    if value then kv("Market value", money(value)) end
    if seen then kv("Scanned", ns.Time.ago(seen, self:now())) end
  end
  w.detailBody:SetText(table.concat(lines, "\n"))
  self:renderInvestLink(o)
  self.renewButton:SetEnabled(o.bought > 0 or o.spent > 0)
  self.deleteButton:SetText(self.confirmDelete == o.id and "Sure?" or "Delete")
end

-- The Next buy card, the session log and gold to keep, on the detail panel while buying runs.
function BuyOrdersView:buildRun()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  box:SetPoint("BOTTOMRIGHT", w.detailLayer, "BOTTOMRIGHT", -12, 12)
  box:Hide()
  self.runBox = box
  box:EnableMouseWheel(true)
  box:SetScript("OnMouseWheel", function(_, delta) self:wheel(delta) end)
  local width = BuyOrdersView.FORM_WIDTH
  local card = env.CreateFrame("Frame", nil, box)
  card:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  card:SetSize(width, 96)
  card:EnableMouse(true)
  self.card = card
  local text = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
  text:SetWidth(width)
  text:SetJustifyH("LEFT")
  text:SetSpacing(3)
  self.cardText = text
  local buy = env.CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
  buy:SetSize(width, 24)
  buy:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
  buy:SetScript("OnClick", function() self:buy() end)
  ns.Window.tooltip(env, buy, "Buy", "Buys the units on the card, cheapest first, only if the auction house's "
    .. "price matches what the card shows. A mouse wheel notch over the view does the same.")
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

function BuyOrdersView:settings()
  return ns.SnipeView.settings(self.addon)
end

function BuyOrdersView:setKeep(text)
  local c = ns.Money.parse(text or "")
  if c then self:settings().keep = c end
  if self.running then self:replanAll() end
  self:render()
end

function BuyOrdersView:browseAPI() return self.addon.browseAPI end
function BuyOrdersView:postingAPI() return self.addon.postingAPI end

-- Why buying can't start now, or nil.
function BuyOrdersView:cantStart()
  local posting = self:postingAPI()
  if not (posting and posting.open and self:browseAPI()) then return "Open the auction house to buy." end
  local snipe = self.window.disenchantView and self.window.disenchantView.snipe
  if snipe and snipe.running then return "Stop the disenchant sniper on the Snipe tab first: both use "
    .. "the same searches." end
  local items = self.window.itemSnipeView
  if items and items.running then return "Stop sniping on the Items tab first: both use the same searches." end
  if not ns.BuyOrders.nextToCheck(self:book():list()) then return "Tick an order that isn't filled first." end
  return nil
end

function BuyOrdersView:start()
  local why = self:cantStart()
  if why then
    self.runMessage = color(BuyOrdersView.COLORS.bad, why)
    return self:render()
  end
  self:dropFocus()
  self.editing, self.message = nil, nil
  self.running, self.runMessage, self.run = true, nil, {}
  self.plans, self.ready, self.listings, self.log, self.spent = {}, {}, {}, {}, 0
  -- Orders whose last buy got no answer (it may have gone through) stay out of buying until its answer
  -- comes; a new Start, after checking the mail, lets them buy again.
  self.unsure = {}
  self.lastChecked, self.checkedAt, self.cardId, self.cardNote = nil, nil, nil, nil
  self:render()
  self:check(self.run)
end

function BuyOrdersView:stop(why)
  if not self.running then return end
  self.running, self.run, self.cardId = false, nil, nil
  self.plans, self.ready, self.listings = {}, {}, {}
  self.runMessage = why and color(BuyOrdersView.COLORS.dim, why) or nil
  local api = self:browseAPI()
  -- A quote not yet confirmed is dropped; a confirm already sent can't be, and is still booked.
  if api and (self.quoting or self.buying) then api:cancelCommodity() end
  self.quoting, self.buying = nil, nil
  self:render()
end

-- Whether checks wait: a buy is out, or the pointer rests on the card (so a click finds the search queue
-- free, as for sniping, #267).
function BuyOrdersView:held()
  if self.buying or self.quoting then return true end
  -- A full or materials scan owns the query pipe; a search on top of it can lose its answer (#96, #114).
  local scan = self.addon.auctionAPI
  if (scan and scan.pending) or self.window.materialScan then return true end
  local card = self.card
  return card:IsVisible() and card.IsMouseOver ~= nil and card:IsMouseOver() and true or false
end

function BuyOrdersView:after(seconds, fn)
  local timer = self.env.C_Timer
  if timer and timer.After then timer.After(seconds, fn) end
end

-- Checks the next ticked order's listings, then the one after, until stopped.
function BuyOrdersView:check(run)
  if not self.running or self.run ~= run then return end
  if self:held() then return self:after(BuyOrdersView.HOLD_POLL, function() self:check(run) end) end
  local o = ns.BuyOrders.nextToCheck(self:book():list(), self.lastChecked)
  if not o then return self:stop("No ticked order is left to buy.") end
  local posting = self:postingAPI()
  if not (posting and posting.open) then return self:stop("The auction house closed, so buying stopped.") end
  posting:search(ns.PostingAPI.commodityEntry(self.env, o.item, o.name), function(listings)
    if not self.running or self.run ~= run then return end
    -- The next check is set first, so an error below can't stall the loop.
    self:after(BuyOrdersView.REST, function() self:check(run) end)
    self.lastChecked, self.checkedAt = o.id, self:now()
    self.listings[o.id] = listings
    self:replan(o, listings)
    self:render()
  end)
end

-- What an order can buy from listings now; listings nil (a failed search) keeps nothing.
function BuyOrdersView:freshPlan(o, listings)
  local api = self:browseAPI()
  if not listings or self.unsure[o.id] then return nil end
  return ns.BuyOrders.plan(o, listings, api and api:money() or 0, self:settings().keep)
end

-- Every order's plan again from its last listings, after money, gold to keep or a tick changed.
function BuyOrdersView:replanAll()
  for _, o in ipairs(self:book():list()) do
    local plan = self:freshPlan(o, self.listings[o.id])
    self.plans[o.id], self.ready[o.id] = plan, plan and plan.n or nil
  end
  self:pickCard()
end

function BuyOrdersView:replan(o, listings)
  local plan = self:freshPlan(o, listings)
  self.plans[o.id], self.ready[o.id] = plan, plan and plan.n or nil
  self:pickCard()
end

-- The card shows the first order in the list with something to buy; a new card plays the find sound.
function BuyOrdersView:pickCard()
  local before = self.cardId
  self.cardId = nil
  for _, o in ipairs(self:book():list()) do
    if self.plans[o.id] and o.on and not ns.BuyOrders.filled(o) then
      self.cardId = o.id
      break
    end
  end
  if self.cardId and self.cardId ~= before and self:settings().sound then
    local snipe = self.addon.snipeAPI
    if snipe and snipe.alert then snipe:alert() end
  end
end

-- While buying runs and a card is on screen, a notch buys (as for sniping); else it scrolls the list.
function BuyOrdersView:wheel(delta)
  if self:cardShown() and self.cardId then return self:buy() end
  self:scroll(-delta * 3)
end

function BuyOrdersView:cardShown()
  return self.running and self.runBox:IsVisible() and true or false
end

function BuyOrdersView:say(text)
  local stamp = type(self.env.date) == "function" and self.env.date("%H:%M", self:now()) or ""
  self.log = self.log or {}
  table.insert(self.log, 1, (stamp ~= "" and (stamp .. " ") or "") .. text)
  while #self.log > BuyOrdersView.LOG_LINES do table.remove(self.log) end
end

-- Buys the card. Runs inside a click or wheel notch: StartCommoditiesPurchase is sent first, before any
-- redraw (#120), and the quote is confirmed from its event only when it matches the plan.
function BuyOrdersView:buy()
  local o = self.cardId and self:book():get(self.cardId)
  local plan = o and self.plans[o.id]
  local api = self:browseAPI()
  if not (plan and api and self:cardShown()) or self.buying or self.quoting then return end
  -- The card is worked out again from its listings with the gold, gold to keep and limits of now: a card
  -- that changed is shown, not bought, so a click never buys what it didn't show.
  local fresh = self:freshPlan(o, self.listings[o.id])
  if not fresh or fresh.n ~= plan.n or fresh.total ~= plan.total then
    self.plans[o.id], self.ready[o.id] = fresh, fresh and fresh.n or nil
    self:pickCard()
    self.cardNote = "The card changed. Check it, then buy."
    return self:render()
  end
  local why = api:blocked() or (api.lateCommodity and "the last buy's answer hasn't come yet")
  if why then
    self.cardNote = "Not sent: " .. why .. "."
    return self:render()
  end
  self.cardNote = nil
  local run, token = self.run, {}
  self.quoting = token
  api:quoteCommodity(o.item, plan.n, function(unit, total)
    -- A new price for the quote while its confirm waits for the throttle: one that no longer matches the
    -- card is cancelled before the confirm goes, as the first one would have been.
    if self.buying == token then
      if unit and ns.BuyOrders.quoteOk(plan, total) and (tonumber(unit) or 0) <= o.max then return end
      self.buying = nil
      api:cancelCommodity()
      self:say(string.format("Not bought: %d %s now cost %s, not %s.", plan.n, o.name, money(total or 0),
        money(plan.total)))
      return self:recheck(o, run)
    end
    if self.quoting ~= token then return end
    self.quoting = nil
    if not unit then
      self:say(string.format("Not bought: %s.", tostring(total)))
      return self:recheck(o, run)
    end
    -- The unit price is an average: over max means some unit is over max, whatever the total.
    if not ns.BuyOrders.quoteOk(plan, total) or (tonumber(unit) or 0) > o.max then
      api:cancelCommodity()
      self:say(string.format("Not bought: %d %s now cost %s, not %s.", plan.n, o.name, money(total),
        money(plan.total)))
      return self:recheck(o, run)
    end
    self.buying = token
    self:render()
    self:confirmWhenReady(api, token, function(bought, reason)
      if self.buying == token then self.buying = nil end
      if bought then
        -- Also a late success after "no answer": it is booked then, and the order may buy again.
        if self.unsure then self.unsure[o.id] = nil end
        self:booked(o, plan.n, total)
      elseif reason == "no answer from the auction house" then
        if self.unsure then self.unsure[o.id] = true end
        self:say("No answer from the auction house. It may have gone through: check your mail. "
          .. o.name .. " waits for the answer.")
      else
        self:say("Not bought: " .. tostring(reason) .. ".")
      end
      self:recheck(o, run)
    end, 0)
  end, "Buy orders")
  self:render()
end

BuyOrdersView.CONFIRM_WAIT = 12 -- polls (of HOLD_POLL seconds) a confirm waits for the throttle to allow it

-- Confirms the quote once the auction house takes a new message (IsThrottledMessageSystemReady): the quote
-- comes back fast, and a confirm sent over the throttle can be dropped. Gives up (cancelling the quote)
-- after CONFIRM_WAIT polls.
function BuyOrdersView:confirmWhenReady(api, token, done, tries)
  if self.buying ~= token then return end
  local posting = self:postingAPI()
  if posting and not posting:ready() then
    if tries >= BuyOrdersView.CONFIRM_WAIT then
      api:cancelCommodity()
      return done(false, "the auction house stayed busy")
    end
    return self:after(BuyOrdersView.HOLD_POLL, function() self:confirmWhenReady(api, token, done, tries + 1) end)
  end
  api:confirmCommodity(done)
end

-- Records a buy on the order, Purchases (tooltip paid price) and the Ledger, as Browse does.
function BuyOrdersView:booked(o, n, total)
  local now = self:now()
  local _, filled = self:book():bought(o.id, n, total, now)
  filled = filled == true -- a deleted order answers "missing"
  local purchases = self.addon.purchases
  if purchases then purchases:bought(o.item, nil, n, total, now) end
  local ledger = self.addon.ledgerAPI
  if ledger then ledger:bought(o.item, o.name, n, total, "Buy orders") end
  self:addToInvestment(o, n, total, now)
  self.spent = (self.spent or 0) + total
  self:say(string.format("Bought %d %s for %s.", n, o.name, money(total)))
  if filled then self:say(o.name .. " is filled.") end
  -- Less gold now: every other card is worked out again.
  if self.running then self:replanAll() end
end

-- Adds a buy to the order's investment (#317), once: Investments keeps it so the Ledger's record of the same
-- buy isn't counted again. An investment that was deleted unlinks the order.
function BuyOrdersView:addToInvestment(o, n, total, now)
  local book = self.addon.investments
  if not (o.investment and book and book.addBuy and book.get) then return end
  -- Sales since the last redraw first, so one that sold out just now is caught.
  self:syncInvestments()
  local linked = book:get(o.investment)
  if not linked then
    self:book():link(o.id, nil)
    return self:say(o.name .. "'s investment was deleted, so the order is no longer linked.")
  end
  if not BuyOrdersView.fits(linked, o.item) then
    self:book():link(o.id, nil)
    return self:say(o.name .. "'s investment is sold out or for another item now, so the order is no longer "
      .. "linked and this buy isn't in it.")
  end
  -- Investments refuses a sold-out one itself ("closed", #346): the same as above.
  local inv = book:addBuy(o.investment, n, total, now)
  if not inv then
    self:book():link(o.id, nil)
    self:say(o.name .. "'s investment is sold out or for another item now, so the order is no longer linked and "
      .. "this buy isn't in it.")
  end
end

-- Drops an order's plan after a buy or a miss, and checks it again next.
function BuyOrdersView:recheck(o, run)
  self.plans[o.id], self.ready[o.id] = nil, nil
  self:pickCard()
  if self.running and self.run == run then
    -- The order before it was checked last, so the next check is this one again.
    local list, prev = self:book():list(), nil
    for i, x in ipairs(list) do
      if x.id == o.id then prev = list[i - 1] or list[#list] end
    end
    self.lastChecked = prev and prev.id or nil
  end
  self:render()
end

function BuyOrdersView:renderRun()
  local w, c = self.window, BuyOrdersView.COLORS
  w.detailTitle:SetText("Next buy")
  w.detailBody:SetText("")
  local o = self.cardId and self:book():get(self.cardId)
  local plan = o and self.plans[o.id]
  if plan then
    local units, copper = ns.BuyOrders.left(o)
    local lines = {
      o.name .. "  " .. color(c.ready, plan.n .. " units"),
      color(c.dim, "Listed at: ") .. (plan.low == plan.high and money(plan.low)
        or (money(plan.low) .. " to " .. money(plan.high))),
      color(c.dim, "Costs: ") .. money(plan.total),
      color(c.dim, "After this: ") .. string.format("%d left, %s budget left", units - plan.n,
        money(copper - plan.total)),
    }
    self.cardText:SetText(table.concat(lines, "\n"))
    local waiting = self.quoting or self.buying
    self.buyButton:SetText(waiting and "Buying..." or string.format("Buy %d for %s", plan.n, money(plan.total)))
    self.buyButton:SetEnabled(not waiting)
    self.buyButton:Show()
    if self.cardNote then
      self.cardText:SetText(self.cardText:GetText() .. "\n" .. color(c.hint, self.cardNote))
    end
  else
    self.cardText:SetText(color(c.dim, "Nothing at or under your max yet."))
    self.buyButton:Hide()
  end
  local lines = { color(c.dim, "Spent this session: ") .. money(self.spent or 0) }
  for _, line in ipairs(self.log or {}) do lines[#lines + 1] = line end
  self.logText:SetText(table.concat(lines, "\n"))
  if not (self.keepInput.HasFocus and self.keepInput:HasFocus()) then
    self.keepInput:SetText(money(self:settings().keep))
  end
end

ns.BuyOrdersView = BuyOrdersView
return BuyOrdersView
