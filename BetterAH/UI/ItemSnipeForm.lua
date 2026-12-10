-- The Snipe form (#441, #443): one item's max (a fixed price, a % of market value or any price) and its
-- optional "Buy at most", on the detail panel. The Browse item page opens it to add a snipe, the Item snipe
-- view to edit one; each owner builds its own. Layout follows the mockup linked from #441. The rules live in
-- Core/ItemSnipes.lua.
local _, ns = ...
ns = ns or {}

local Form = {}
Form.__index = Form

Form.WIDTH = 216 -- fits the narrowest detail pane (DetailPane.MIN 240)
Form.COLORS = { dim = "ff9d9d9d", bad = "ffff4040", hint = "ffffcc33" }
Form.MODES = {
  { "fixed", "Fixed price", "Buy at or under this price." },
  { "percent", "% of market", "Buy at or under this share of the item's market value; the max moves with it." },
  { "any", "Any price", "Offer every listing of it, for scarce items. Nothing is bought without your click." },
}
Form.ERRORS = {
  item = "Open an item in Browse to snipe it.",
  mode = "Pick how to set the max.",
  max = "Type the most to pay, like 45g.",
  percent = "Type a share of market value, like 80.",
  quantity = "Type how many to buy at most, like 1, or leave it empty.",
}

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end

-- owner: { window, env, addon, onClose = function(saved snipe or nil) }.
function Form.new(window, addon, onClose)
  return setmetatable({ window = window, env = window.env, addon = addon, onClose = onClose }, Form)
end

function Form:book()
  local addon = self.addon
  if not addon.itemSnipes then addon.itemSnipes = ns.ItemSnipes.new({}) end
  return addon.itemSnipes
end

function Form:build()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailBody, "BOTTOMLEFT", 0, -10)
  box:SetSize(Form.WIDTH, 220)
  box:Hide()
  self.box = box
  local heading = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  heading:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  heading:SetText("Max each")
  self.modeBoxes, self.inputs = {}, {}
  local function input(width, tip, title)
    local e = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
    e:SetSize(width, 20)
    e:SetAutoFocus(false)
    e:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(b) b:ClearFocus() end)
    e:SetScript("OnTextChanged", function(_, user) if user then self:render() end end)
    ns.Window.tooltip(env, e, title, tip)
    return e
  end
  for i, m in ipairs(Form.MODES) do
    -- A tick box that acts as a radio button: one of the three is always ticked.
    local b = env.CreateFrame("CheckButton", nil, box, "UICheckButtonTemplate")
    b:SetSize(20, 20)
    b:SetPoint("TOPLEFT", box, "TOPLEFT", -2, -14 - (i - 1) * 24)
    b:SetScript("OnClick", function() self:setMode(m[1]) end)
    ns.Window.tooltip(env, b, m[2], m[3])
    local label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", b, "RIGHT", 2, 0)
    label:SetText(m[1] == "any" and "Any price (for scarce items)" or m[2])
    self.modeBoxes[m[1]] = b
  end
  local fixed = input(80, "The most to pay for one, like 45g or 7g 36s.", "Fixed price")
  fixed:SetPoint("TOPLEFT", box, "TOPLEFT", 108, -14)
  self.inputs.max = fixed
  local pct = input(36, "A share of market value, like 80 for 80%.", "% of market")
  pct:SetPoint("TOPLEFT", box, "TOPLEFT", 108, -38)
  self.inputs.pct = pct
  local today = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  today:SetPoint("LEFT", pct, "RIGHT", 4, 0)
  today:SetWidth(Form.WIDTH - 152)
  today:SetJustifyH("LEFT")
  if today.SetWordWrap then today:SetWordWrap(false) end
  self.todayText = today
  local nLabel = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  nLabel:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -96)
  nLabel:SetText("Buy at most")
  local n = input(60, "How many to buy before this snipe is Done. Empty keeps sniping until you remove it.",
    "Buy at most")
  n:SetPoint("TOPLEFT", box, "TOPLEFT", 108, -92)
  self.inputs.n = n
  local hint = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hint:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -118)
  hint:SetWidth(Form.WIDTH)
  hint:SetJustifyH("LEFT")
  hint:SetSpacing(3)
  self.hint = hint

  local save = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  save:SetSize(100, 22)
  save:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  save:SetScript("OnClick", function() self:save() end)
  save:Hide()
  self.saveButton = save
  local cancel = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  cancel:SetSize(100, 22)
  cancel:SetPoint("LEFT", save, "RIGHT", 6, 0)
  cancel:SetText("Cancel")
  cancel:SetScript("OnClick", function() self:close() end)
  cancel:Hide()
  self.cancelButton = cancel
end

-- Opens the form for item = { key, name, quality, value = market value or nil }: with the snipe's values
-- when the item is sniped already, else a fixed max at 80% of market value and no count.
function Form:open(item)
  if not self.box then self:build() end
  local s = self:book():forKey(item.key)
  self.item, self.snipeId, self.message = item, s and s.id or nil, nil
  self.mode = s and s.mode or "fixed"
  local start = ns.ItemSnipes.defaultMax(item.value)
  self.inputs.max:SetText(s and s.max and money(s.max) or (start and money(start) or ""))
  self.inputs.pct:SetText(tostring(s and s.pct or ns.ItemSnipes.DEFAULT_PCT))
  self.inputs.n:SetText(s and s.n and tostring(s.n) or "")
  self:render()
end

function Form:isOpen()
  return self.item ~= nil
end

-- The title for the detail panel while the form is open.
function Form:title()
  return self.snipeId and "Edit snipe" or "Snipe this item"
end

function Form:setMode(mode)
  self.mode = mode
  self.message = nil
  self:render()
end

function Form:dropFocus()
  for _, e in pairs(self.inputs or {}) do
    if e.HasFocus and e:HasFocus() then e:ClearFocus() end
  end
end

-- Hides the form's frames, keeping what is open (another view is showing).
function Form:hide()
  self:dropFocus()
  if not self.box then return end
  self.box:Hide()
  self.saveButton:Hide()
  self.cancelButton:Hide()
end

-- Closes the form; saved is the snipe Save made, or nil.
function Form:close(saved)
  self:hide()
  self.item, self.snipeId, self.message = nil, nil, nil
  if self.onClose then self.onClose(saved) end
end

-- What the form holds, as ItemSnipes fields (a field that can't be read is nil, so ItemSnipes names it).
function Form:read()
  local i, it = self.inputs, self.item
  local count = (i.n:GetText() or ""):gsub("%s", "")
  local pct = (i.pct:GetText() or ""):gsub("[%s%%]", "")
  local n
  if count == "" then n = false elseif count:match("^%d+$") then n = tonumber(count) else n = 0 end
  -- A field the chosen mode needs that can't be read is 0, so ItemSnipes refuses it (nil would keep an edited
  -- snipe's old value and hide the typo).
  local max = ns.Money.parse(i.max:GetText() or "")
  pct = pct:match("^%d+$") and tonumber(pct) or nil
  if self.mode == "fixed" and not max then max = 0 end
  if self.mode == "percent" and not pct then pct = 0 end
  return { name = it.name, key = it.key, quality = it.quality, mode = self.mode, max = max, pct = pct, n = n }
end

function Form:save()
  if not self.item then return end
  self:dropFocus()
  local f, book = self:read(), self:book()
  local s, err
  -- The item's snipe as it is now: the other form (Browse or Item snipe) may have added or deleted it.
  local existing = book:forKey(self.item.key)
  self.snipeId = existing and existing.id or nil
  if existing then
    s, err = book:update(existing.id, f)
  else
    if f.n == false then f.n = nil end
    f.t = self.env.GetServerTime and self.env.GetServerTime() or 0
    s, err = book:add(f)
  end
  if not s then
    self.message = Form.ERRORS[err] or Form.ERRORS.item
    return self:render()
  end
  self:close(s)
end

function Form:render()
  if not (self.box and self.item) then return end
  local existing = self:book():forKey(self.item.key)
  self.snipeId = existing and existing.id or nil
  self.box:Show()
  self.saveButton:Show()
  self.cancelButton:Show()
  self.saveButton:SetText(self.snipeId and "Save snipe" or "Add snipe")
  for mode, b in pairs(self.modeBoxes) do b:SetChecked(mode == self.mode) end
  -- The box the mode doesn't use is greyed out (its text stays, for switching back).
  self.inputs.max:SetTextColor(1, 1, 1, self.mode == "fixed" and 1 or 0.4)
  self.inputs.pct:SetTextColor(1, 1, 1, self.mode == "percent" and 1 or 0.4)
  local c, value = Form.COLORS, self.item.value
  local f = self:read()
  local pctMax = f.pct and value and ns.ItemSnipes.maxFor({ mode = "percent", pct = f.pct }, value)
  self.todayText:SetText(color(c.dim, pctMax and ("= " .. ns.Money.short(pctMax) .. " today")
    or (value and "" or "no market value")))
  local lines = {}
  local key = self.item.key
  if key and (key.itemSuffix or 0) ~= 0 then
    lines[#lines + 1] = color(c.dim, "Only this version (" .. self.item.name .. ") is sniped.")
  end
  if f.n == false then
    lines[#lines + 1] = color(c.dim, "Empty keeps sniping until you remove it.")
  end
  if self.mode == "any" then
    lines[#lines + 1] = color(c.hint, "Every listing is offered; you decide with your click.")
  end
  if self.message then lines[#lines + 1] = color(c.bad, self.message) end
  self.hint:SetText(table.concat(lines, "\n"))
end

ns.ItemSnipeForm = Form
return Form
