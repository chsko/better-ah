-- The Item snipe view (#441, #443): items you searched for in Browse, each with a max and an optional
-- "Buy at most". Layout follows the mockup linked from #441. This file only draws and wires; the rules live
-- in Core/ItemSnipes.lua. Snipes are added from the Browse item page (Snipe) and edited here with the same
-- form (UI/ItemSnipeForm.lua).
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
View.COLORS = { dim = "ff9d9d9d", ready = "ff1eff00", done = "ffffd100", bad = "ffff4040" }
-- Item quality colours (ITEM_QUALITY_COLORS), for a client that doesn't give them.
View.QUALITY = { [0] = "ff9d9d9d", "ffffffff", "ff1eff00", "ff0070dd", "ffa335ee", "ffff8000", "ffe6cc80" }

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end

function View.new(window, addon)
  local self = setmetatable({ window = window, env = window.env, addon = addon, offset = 0, ready = {} }, View)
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
    ns.Window.tooltip(env, box, "Snipe this item", "Tick to snipe this item while Item snipe runs, untick to "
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
end

function View:wheel(delta)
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
  self.selected, self.confirmDelete = nil, nil
  self:render()
end

function View:formClosed(saved)
  if saved then self.selected = saved.id end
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
      cells[6]:SetText(View.statusText(s, self.ready[s.id], value))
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
  self.status:SetText(#snipes == 0 and "" or color(View.COLORS.dim,
    string.format("%d of %d snipe%s ticked to snipe.", live, #snipes, #snipes == 1 and "" or "s")))
  self.empty:SetShown(#snipes == 0)
  if self.window.model.view == "itemsnipe" then self:renderDetail(selected) end
end

function View:renderDetail(s)
  local w = self.window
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
  add(View.statusText(s, self.ready[s.id], value))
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

ns.ItemSnipeView = View
return View
