-- The Snipe view's tab row (#460, #462): one sidebar entry, Snipe, in place of Disenchant snipe, Item snipe,
-- Buy orders and Deals below market. Each tab shows a view that was an entry of its own: Targets and Results
-- are the Disenchant view's tabs, Items the Item snipe view, Orders the Buy orders view, Vendor the vendor
-- flipping view (#493).
-- The row also holds the one Start/Stop and status line of the
-- snipe session (SnipeEngine), which runs every kind at once. Layout follows the mockup linked
-- from #460.
local _, ns = ...
ns = ns or {}

local SnipeHub = {}
SnipeHub.__index = SnipeHub

-- { tab id, label, window view, Disenchant view tab (for its views) }
SnipeHub.TABS = {
  { "targets", "Targets", "disenchant", "targets", "de" },
  { "items", "Items", "itemsnipe", nil, "item" },
  { "orders", "Orders", "orders", nil, "order" },
  { "vendor", "Vendor", "vendorflip", nil, "vendor" },
  { "results", "Results", "disenchant", "results" },
}
-- Five tabs, Start and the badge share the 540 list (#493: narrowed from 64/68 to fit Vendor).
SnipeHub.TAB_WIDTH, SnipeHub.TAB_STEP = 58, 61
-- The tab row's height: the tabs' views start this far below its top. The Disenchant view leaves the same room.
SnipeHub.HEIGHT = ns.DisenchantView and ns.DisenchantView.TAB_HEIGHT or 28

function SnipeHub.new(window)
  return setmetatable({ window = window, env = window.env, buttons = {} }, SnipeHub)
end

function SnipeHub:build(f, x, y, width)
  local env = self.env
  local row = env.CreateFrame("Frame", nil, f)
  row:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  local header = #SnipeHub.TABS * SnipeHub.TAB_STEP + 8
  width = width or (header + 78 + 200)
  row:SetSize(width, SnipeHub.HEIGHT)
  row:Hide()
  self.row = row
  for i, tab in ipairs(SnipeHub.TABS) do
    local b = ns.Window.entryButton(env, row, SnipeHub.TAB_WIDTH)
    b:SetPoint("TOPLEFT", row, "TOPLEFT", (i - 1) * SnipeHub.TAB_STEP, 0)
    b:SetText(tab[2])
    b:SetScript("OnClick", function() self:select(tab[1]) end)
    -- A gold dot when the tab's kind has finds waiting on the Next buy card (#463).
    local dot = b:CreateTexture(nil, "OVERLAY")
    dot:SetSize(5, 5)
    dot:SetPoint("TOPRIGHT", b, "TOPRIGHT", -4, -4)
    dot:SetColorTexture(1, 0.82, 0, 1)
    dot:Hide()
    b.dot = dot
    self.buttons[tab[1]] = b
  end
  -- The Disenchant view's tabs, by its own names, are these buttons.
  local dview = self.window.disenchantView
  if dview then
    dview.tabButtons = { targets = self.buttons.targets, results = self.buttons.results }
  end
  local engine = self.window.snipeEngine
  if engine then engine:buildHeader(row, header, width - header - 78) end
  return row
end

-- The row laid out for the list's width (the pane divider moved, #508).
function SnipeHub:layout(listWidth)
  self.row:SetWidth(listWidth)
  local engine = self.window.snipeEngine
  if engine and engine.placeHeader then engine:placeHeader(listWidth) end
end

-- The tab the window shows now, or nil when it shows no snipe view.
function SnipeHub:current()
  local w = self.window
  local view = w.model and w.model.view
  local dtab = w.disenchantView and w.disenchantView.tab
  for _, tab in ipairs(SnipeHub.TABS) do
    if tab[3] == view and (tab[4] == nil or tab[4] == dtab) then return tab[1] end
  end
  return nil
end

-- Shows a tab: its view, and the Disenchant view's tab for Targets and Results.
function SnipeHub:select(id)
  local w = self.window
  for _, tab in ipairs(SnipeHub.TABS) do
    if tab[1] == id then
      if tab[4] and w.disenchantView then w.disenchantView.tab = tab[4] end
      if w.model.view ~= tab[3] then w:select(tab[3]) end
      -- selectTab draws the Disenchant view and this row, and clears its editor's message and focus.
      if tab[4] and w.disenchantView then w.disenchantView:selectTab(tab[4]) else self:render() end
      return true
    end
  end
  return false
end

function SnipeHub:render()
  local current = self:current()
  self.row:SetShown(current ~= nil)
  for id, b in pairs(self.buttons) do ns.Window.markSelected(b, id == current) end
  local engine = self.window.snipeEngine
  if not (engine and current) then return end
  engine:renderHeader()
  -- Labels with the ticked count, like "Targets 4", and the dot when finds of the kind wait (#463).
  local counts, waiting = engine:kindCounts()
  for _, tab in ipairs(SnipeHub.TABS) do
    local b, n = self.buttons[tab[1]], tab[5] and counts[tab[5]] or 0
    b:SetText(tab[2] .. (n > 0 and (" " .. n) or ""))
    b.dot:SetShown(tab[5] ~= nil and waiting[tab[5]] == true)
  end
end

ns.SnipeHub = SnipeHub
return SnipeHub
