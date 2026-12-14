-- The Settings view (#87): settings that apply to every character and market. The first is the default
-- posting duration, kept by Posting.Settings in BetterAHDB.posting. Layout follows the mockup linked
-- from issue #87. This file only draws and wires; the rules live in Core/Posting.lua.
local _, ns = ...
ns = ns or {}

local SettingsView = {}
SettingsView.__index = SettingsView

SettingsView.DETAIL = {
  title = "Default duration",
  body = "How long a new item's auctions run, until you give the item its own duration in the Post view.\n\n"
    .. "Items you gave their own duration keep it. Changing this doesn't change them.\n\n"
    .. "The Post view's duration buttons start on this value for an item without a profile.",
}

function SettingsView.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon }, SettingsView)
end

function SettingsView:build(f, x, y, width, height)
  local env = self.env
  local panel = env.CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  panel:SetSize(width, height)
  self.panel = panel

  local note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  note:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
  note:SetText("These apply to every character and market.")
  self.note = note

  local group = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  group:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -24)
  group:SetText("Posting")
  self.groupLabel = group

  local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  label:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -52)
  label:SetText("Default duration")
  self.durationLabel = label

  local durations = {}
  for i in ipairs(ns.Posting.DURATIONS) do durations[i] = { i, ns.PostView.durationLabel(env, i) } end
  self.durationDrop = ns.Dropdown.radio(env, panel, { width = 140, options = durations,
    get = function() return self.addon.posting and self.addon.posting:defaultDuration() end,
    set = function(i) self:setDuration(i) end, title = "Default duration",
    tip = "How long new items post for, unless they have their own duration." })
  self.durationDrop:SetPoint("TOPLEFT", panel, "TOPLEFT", 150, -47)

  self:buildDebug(panel)
  self:buildDisenchant(panel)
  self:buildTooltips(panel)
  self:buildMail(panel)

  -- On the shared detail panel, so shown only while this view is.
  local w = self.window
  local reset = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  reset:SetHeight(22)
  reset:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  reset:SetPoint("BOTTOMRIGHT", w.detailLayer, "BOTTOMRIGHT", -12, 12)
  local default = ns.PostView.durationLabel(env, ns.Posting.DEFAULT_DURATION)
  reset:SetText("Reset to " .. default)
  reset:SetScript("OnClick", function() self:setDuration(ns.Posting.DEFAULT_DURATION) end)
  ns.Window.tooltip(env, reset, "Reset to " .. default, "Go back to the default duration of " .. default .. ".")
  reset:Hide()
  self.resetButton = reset
  return panel
end

-- The debug log (#99): off or on, in the same style as the duration drop-down.
SettingsView.DEBUG_NOTE = "Keeps a log of what you do in Better AH and what the auction house answers, "
  .. "for bug reports. It's saved on /reload or logout. Type /bah mark and a note to flag a moment."

function SettingsView:buildDebug(panel)
  local env = self.env
  local group = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  group:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -88)
  group:SetText("Debugging")
  self.debugGroupLabel = group

  local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  label:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -116)
  label:SetText("Debug log")
  self.debugLabel = label

  self.debugDrop = ns.Dropdown.radio(env, panel, { width = 140, options = { { false, "Off" }, { true, "On" } },
    get = function() return ns.debugLog ~= nil and ns.debugLog:isOn() end,
    set = function(on) self:setDebug(on) end, title = "Debug log",
    tip = "On: log what you do and what the auction house answers, for bug reports." })
  self.debugDrop:SetPoint("TOPLEFT", panel, "TOPLEFT", 150, -111)

  local note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  note:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -142)
  note:SetWidth(380)
  note:SetJustifyH("LEFT")
  note:SetText(SettingsView.DEBUG_NOTE)
  self.debugNote = note
end

-- Disenchanting (#301): the Arcane Salvager, right of Posting. The same setting as the Disenchant view's box
-- (BetterAHDB.disenchant.salvager), so Snipe, disenchant values and tooltips always agree.
SettingsView.DISENCHANT_LEFT = 310
SettingsView.SALVAGER = { label = "Count the Arcane Salvager",
  tip = "Its 50% chance of one extra dust or essence per disenchant. Used by Snipe's Targets and the sniper, "
    .. "and tooltips." }

function SettingsView:buildDisenchant(panel)
  local env, left = self.env, SettingsView.DISENCHANT_LEFT
  local group = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  group:SetPoint("TOPLEFT", panel, "TOPLEFT", left, -24)
  group:SetText("Disenchanting")
  self.disenchantGroupLabel = group
  local b = env.CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
  b:SetSize(24, 24)
  b:SetPoint("TOPLEFT", panel, "TOPLEFT", left + 4, -44)
  b:SetScript("OnClick", function(c) self:setSalvager(c:GetChecked() and true or false) end)
  ns.Window.tooltip(env, b, SettingsView.SALVAGER.label, SettingsView.SALVAGER.tip)
  local label = b.Text
  if not label then
    label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", b, "RIGHT", 2, 0)
  end
  label:SetText(SettingsView.SALVAGER.label)
  if b.SetHitRectInsets then b:SetHitRectInsets(0, -170, 0, 0) end
  b.label = label
  self.salvagerCheck = b
end

-- Saved as the Disenchant view saves it: true or false.
function SettingsView:setSalvager(on)
  local addon = self.addon
  addon.disenchant = addon.disenchant or {}
  addon.disenchant.salvager = on
  self:render()
end

-- Tooltips (#119): what Better AH adds to item tooltips, each part on unless turned off.
SettingsView.TOOLTIPS_TOP = -192
SettingsView.CHECK_STEP = 22 -- one check box below the other
SettingsView.SUB_COLUMNS = { 28, 196, 364 } -- the parts sit in three columns under the main box, to fit above Mail

function SettingsView:buildTooltips(panel)
  local env = self.env
  local group = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  group:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, SettingsView.TOOLTIPS_TOP)
  group:SetText("Tooltips")
  self.tooltipGroupLabel = group

  self.tooltipChecks = {}
  local subs = 0
  for i, s in ipairs(ns.TooltipPrices.SETTINGS) do
    local b = env.CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    b:SetSize(24, 24)
    local x, row = 4, 0
    if s.sub then
      local cols = SettingsView.SUB_COLUMNS
      x, row = cols[subs % #cols + 1], 1 + math.floor(subs / #cols)
      subs = subs + 1
    end
    local top = SettingsView.TOOLTIPS_TOP - 20 - row * SettingsView.CHECK_STEP
    b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, top)
    b:SetScript("OnClick", function(c) self:setTooltip(s.key, c:GetChecked() and true or false) end)
    ns.Window.tooltip(env, b, s.label, s.tip)
    local label = b.Text
    if not label then
      label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      label:SetPoint("LEFT", b, "RIGHT", 2, 0)
    end
    label:SetText(s.label)
    -- Clickable over its label, short of the next column.
    if b.SetHitRectInsets then b:SetHitRectInsets(0, s.sub and -140 or -300, 0, 0) end
    b.settingKey, b.label = s.key, label
    self.tooltipChecks[i] = b
  end
end

-- Mail (#154): the Mailbox window replaces Blizzard's mail frame unless this is off.
SettingsView.MAIL_TOP = -308 -- its check box ends 12 above the panel bottom
SettingsView.MAIL = { label = "Replace Blizzard's mail frame with the Better AH Mailbox",
  tip = "Off: mailboxes open Blizzard's own mail frame again. Takes effect the next time you open a mailbox." }

function SettingsView:buildMail(panel)
  local env = self.env
  local group = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  group:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, SettingsView.MAIL_TOP)
  group:SetText("Mail")
  self.mailGroupLabel = group
  local b = env.CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
  b:SetSize(24, 24)
  b:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, SettingsView.MAIL_TOP - 16)
  b:SetScript("OnClick", function(c) self:setMailReplace(c:GetChecked() and true or false) end)
  ns.Window.tooltip(env, b, SettingsView.MAIL.label, SettingsView.MAIL.tip)
  local label = b.Text
  if not label then
    label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", b, "RIGHT", 2, 0)
  end
  label:SetText(SettingsView.MAIL.label)
  if b.SetHitRectInsets then b:SetHitRectInsets(0, -320, 0, 0) end
  self.mailCheck = b
end

-- Stored as replace = false only when off, so a missing value means on.
function SettingsView:setMailReplace(on)
  local saved = self.addon.mailSettings
  if type(saved) == "table" then
    if on then saved.replace = nil else saved.replace = false end
  end
  self:render()
end

function SettingsView:setTooltip(key, on)
  local saved = self.addon.tooltipSettings
  if saved then ns.TooltipPrices.set(saved, key, on) end
  self:render()
end

function SettingsView:setDebug(on)
  if ns.DebugHooks then ns.DebugHooks.setOn(self.env, on) end
  self:render()
end

function SettingsView:setDuration(index)
  local settings = self.addon.posting
  if settings and settings:setDefaultDuration(index) then self:render() end
end

function SettingsView:hide()
  if self.resetButton then self.resetButton:Hide() end
  if self.durationDrop then self.durationDrop:CloseMenu() end
  if self.debugDrop then self.debugDrop:CloseMenu() end
end

function SettingsView:render()
  if not (self.panel and self.panel:IsShown()) then return end
  local w, settings = self.window, self.addon.posting
  w.detailTitle:SetText(SettingsView.DETAIL.title)
  w.detailBody:SetText(settings and SettingsView.DETAIL.body or "Settings aren't loaded yet.")
  local current = settings and settings:defaultDuration()
  self.durationDrop.refresh()
  self.durationDrop:SetEnabled(settings ~= nil)
  self.debugDrop.refresh()
  self.debugDrop:SetEnabled(ns.debugLog ~= nil)
  local saved = self.addon.tooltipSettings
  local opts = ns.TooltipPrices.options(saved)
  for _, b in ipairs(self.tooltipChecks or {}) do
    b:SetChecked(opts[b.settingKey])
    -- The parts only matter while the tooltip block is on.
    local usable = saved ~= nil and (b.settingKey == "show" or opts.show)
    if usable then b:Enable() else b:Disable() end
    -- Disable() doesn't grey a check button's label: grey it here, so a part that waits looks it.
    if b.label and b.label.SetTextColor then
      if usable then b.label:SetTextColor(1, 1, 1) else b.label:SetTextColor(0.5, 0.5, 0.5) end
    end
  end
  if self.salvagerCheck then
    self.salvagerCheck:SetChecked(ns.Disenchant.options(self.addon.disenchant).salvager)
  end
  if self.mailCheck then
    local mail = self.addon.mailSettings
    self.mailCheck:SetChecked(not (type(mail) == "table" and mail.replace == false))
    if type(mail) == "table" then self.mailCheck:Enable() else self.mailCheck:Disable() end
  end
  self.resetButton:SetShown(settings ~= nil)
  if current and current ~= ns.Posting.DEFAULT_DURATION then self.resetButton:Enable()
  else self.resetButton:Disable() end
end

ns.SettingsView = SettingsView
return SettingsView
