-- The Disenchant view, in tabs. Targets (#47, merged with Values in #386): one row per green item level
-- band and class (armor, weapons), each a potential target; ticking one makes it a target the sniper buys
-- for. A row shows what one green of its band is worth disenchanted on this market after the auction house
-- cut (#45), the most to pay and the best listing now (#246). The right pane edits the selected row or shows
-- its band's daily value and materials (#106, #52). Snipe (#12) and Results (#258) follow. The rules live
-- in Core/Disenchant.lua and Core/Targets.lua; this file only draws them. Layout follows the mockup linked
-- from #386.
local _, ns = ...
ns = ns or {}

local DisenchantView = {}
DisenchantView.__index = DisenchantView

-- Laid out to fit beside the scroll bar (518 px): the names keep their room, the money columns give it up.
-- The target name already says its item types ("Armor, ilvl 26-30"), so the list has no column for them.
-- Cheapest and Profit now are the target's best listing right now (#246). Target profit, the profit the
-- target asks for, sits right beside Profit now so the two compare at a glance (#283). Every is about how
-- often the snipe session checks the target (#463).
DisenchantView.TARGET_COLUMNS = {
  { "", 4, 18 }, { "Target", 26, 140, "LEFT" }, { "Worth", 168, 58 }, { "Max price", 228, 62 },
  { "Cheapest", 292, 62 }, { "Target profit", 356, 64 }, { "Profit now", 422, 60 }, { "Every", 484, 34 },
}
-- Profit now's colour and row tint per Targets.best status: green the sniper buys it, yellow some profit
-- but less than the target asks, red a loss.
DisenchantView.NOW_COLORS = { buy = { 0.12, 1, 0 }, short = { 1, 0.8, 0.2 }, loss = { 1, 0.29, 0.23 } }
DisenchantView.NOW_TINT = 0.12
DisenchantView.INFO_RETRIES = 10 -- re-draws, a second apart, while item details for Profit now load
local TAB_HEIGHT = 28 -- the tab row above each tab's own panel (Snipe's, UI/SnipeHub.lua)
DisenchantView.TAB_HEIGHT = TAB_HEIGHT

-- The filters above the target list (#386), saved in BetterAHDB.disenchant.filter.
DisenchantView.CLASS_FILTERS = { { "all", "Armor and weapons" }, { "armor", "Armor" }, { "weapon", "Weapons" } }
DisenchantView.TICK_FILTERS = { { "all", "All targets" }, { "ticked", "Ticked" }, { "unticked", "Unticked" } }
-- The right pane's two pages for the selected row, saved in BetterAHDB.disenchant.pane.
DisenchantView.PANES = { { "target", "Target" }, { "materials", "Materials" } }

-- The view's settings, saved in BetterAHDB.disenchant and shared with Settings (#301).
function DisenchantView.options(addon)
  return ns.Disenchant.options(addon and addon.disenchant)
end

-- "26-30", or "61+" for the open-ended top band (open: that band's item level max).
local function range(min, max, open)
  if (open or max) >= 99 then return min .. "+" end
  return min .. "-" .. max
end
DisenchantView.range = range

-- One row per green band: { band, armor = { value, net, breakdown, missing, change }, weapon = {...}, priced,
-- mats, oldest }. priceOf(materialID) gives a material price or nil; dayOf(materialID), if given, the last day a
-- scan or check saw the material, and oldest is the oldest of those among the priced materials.
-- basePriceOf, if given, prices the materials as an earlier scan saw them (ValueHistory.baseline): change is
-- then the after-cut value now minus then, and each breakdown line gets change, its price now minus then
-- (nil where either has no price). Pure, so the numbers are tested without frames.
function DisenchantView.rows(priceOf, opts, dayOf, basePriceOf)
  local out = {}
  for _, band in ipairs(ns.Disenchant.greenBands()) do
    local row = { band = band }
    local seen, mats, priced = {}, 0, 0
    for _, class in ipairs({ "armor", "weapon" }) do
      local value, breakdown, missing = ns.Disenchant.value({ quality = ns.Disenchant.UNCOMMON, class = class,
        level = band.min }, priceOf, opts)
      row[class] = { value = value, net = ns.Disenchant.net(value), breakdown = breakdown, missing = missing }
      if basePriceOf then
        local base, baseBreakdown = ns.Disenchant.value({ quality = ns.Disenchant.UNCOMMON, class = class,
          level = band.min }, basePriceOf, opts)
        local then_, same = {}, true
        for _, y in ipairs(baseBreakdown or {}) do then_[y.id] = y.price end
        for _, y in ipairs(breakdown or {}) do
          if y.price and then_[y.id] then y.change = y.price - then_[y.id] end
          -- A material priced in only one of the two scans would show up as a change that isn't one.
          if (y.price ~= nil) ~= (then_[y.id] ~= nil) then same = false end
        end
        local net = row[class].net
        if net and base and same then row[class].change = net - ns.Disenchant.net(base) end
      end
      for _, y in ipairs(breakdown or {}) do
        if not seen[y.id] then
          seen[y.id] = true
          mats = mats + 1
          if y.price then
            priced = priced + 1
            local day = dayOf and dayOf(y.id)
            if day and (not row.oldest or day < row.oldest) then row.oldest = day end
          end
        end
      end
    end
    row.priced, row.mats = priced, mats
    out[#out + 1] = row
  end
  return out
end

-- The "Prices from" cell: how many materials have a price, or how old the oldest price is.
function DisenchantView.ageText(row, today)
  if row.priced < row.mats then return string.format("%d of %d priced", row.priced, row.mats) end
  if not (row.oldest and today) then return "all priced" end
  local age = today - row.oldest
  if age <= 0 then return "today" end
  if age == 1 then return "yesterday" end
  return age .. " days ago"
end

DisenchantView.UP, DisenchantView.DOWN = "|cff1eff00", "|cffff4a3a"

-- A change in green (+) or red (-), like "|cff1eff00+38c|r"; nil without one. short: Money.short.
function DisenchantView.changeText(delta, short)
  if not delta or delta == 0 then return nil end
  local money = short and ns.Money.short or ns.Money.format
  if delta > 0 then return DisenchantView.UP .. "+" .. money(delta) .. "|r" end
  return DisenchantView.DOWN .. "-" .. money(-delta) .. "|r"
end


DisenchantView.CLASSES = { { "armor", "Armor", "What armor gives" }, { "weapon", "Weapons", "What weapons give" } }
DisenchantView.MATERIAL_LINES = 3 -- a green gives at most three materials
DisenchantView.MATERIAL_PITCH = 42 -- px from one material's two lines to the next (#366, #370)
DisenchantView.DETAIL_WIDTH = 276 -- the band detail, across the detail panel
DisenchantView.CHART_DAYS = { 7, 30 }

-- A material's chance as the player reads it: "75%", "2.5%".
function DisenchantView.chanceText(chance)
  return (string.format("%.1f", chance * 100):gsub("%.0$", "")) .. "%"
end

-- The band detail for one class ({ value, net, breakdown, missing } from rows): the big after-cut value,
-- the value before the cut, and one line per material with its share of the value (0 to 1). A line's
-- adds and change keep their copper ("1g 24s 87c"): the table gives them a line each (#366).
function DisenchantView.classDetail(class)
  local money = ns.Money.short
  local out = { value = class.net and money(class.net) or "-",
    before = class.value and (money(class.value) .. "\nbefore the cut") or "No prices\nyet", lines = {} }
  for _, y in ipairs(class.breakdown or {}) do
    -- Shortened to fit the material column; fullName keeps the whole name.
    local name = y.name:gsub(" Essence$", " Ess."):gsub("^Small ", "Sm. "):gsub("^Large ", "Lg. ")
    out.lines[#out.lines + 1] = { name = name, fullName = y.name,
      chance = DisenchantView.chanceText(y.chance),
      count = y.min == y.max and tostring(y.min) or (y.min .. "-" .. y.max),
      adds = y.value and ns.Money.format(y.value) or "none",
      change = DisenchantView.changeText(y.change) or (y.change == 0 and "same" or ""),
      share = (y.value and class.value and class.value > 0) and math.min(1, y.value / class.value) or 0 }
  end
  return out
end

-- What a target's items are worth after the cut, from its band's row: the lower of its classes' values
-- (armor and weapons differ), and whether a material price was missing.
function DisenchantView.targetWorth(target, row)
  if not row then return nil, false end
  local worth, missing
  local classes = target.class and { [target.class] = true } or ns.Targets.classes(target)
  for class in pairs(classes) do
    local v = row[class]
    if v.net and (not worth or v.net < worth) then worth = v.net end
    if (v.missing or 0) > 0 then missing = true end
  end
  return worth, missing == true
end

-- A target's name: its class and its item level band, like "Armor, ilvl 26-30" (#283, #386). The band is
-- item level; the usual required level is in the row's tooltip and the editor.
function DisenchantView.targetName(target, row)
  local kind = target.class == "weapon" and "Weapons" or target.class == "armor" and "Armor"
    or ns.Targets.typesText(target)
  local band = row and row.band
  if not band then return kind end
  return kind .. ", ilvl " .. range(band.min, band.max)
end

-- Target profit's cell (#283): the profit the target asks of one green, in gold so it compares with Profit
-- now. A percent profit without a worth to take it of stays a percent.
function DisenchantView.targetProfitText(target, worth)
  local p = target.profit or {}
  if p.kind == "percent" and not worth then return ns.Targets.profitText(target) end
  return ns.Money.format(ns.Targets.profitOf(target, worth or 0))
end

-- The saved snapshots of material prices (ValueHistory), per market.
local function snapshots(addon, create)
  local saved = addon and addon.disenchant
  if create and addon then
    addon.disenchant = addon.disenchant or {}
    saved = addon.disenchant
    saved.snapshots = saved.snapshots or {}
  end
  return saved and saved.snapshots
end

-- What Targets and the sniper price a material at on a market (#250, #368): the lower of its market
-- value and the latest scan's cheapest (Disenchant.buyPriceOf).
function DisenchantView.priceOf(prices, key, now)
  local marketOf = function(id)
    return key and prices and (prices:marketValue(key, "i:" .. id, now))
  end
  local currentOf = key and prices and prices.current and function(id) return prices:current(key, "i:" .. id) end
  return ns.Disenchant.buyPriceOf(marketOf, currentOf, now)
end

-- Saves the materials' prices on a market now, as Targets shows them, when a materials scan or full scan has
-- finished. kind: "full" or "materials", which the status line names (#143). buy marks a snapshot taken at
-- the lower price (#368); older ones are at market value alone.
function DisenchantView.snapshot(addon, key, now, kind)
  if not (key and addon and addon.prices) then return end
  local snapshot = ns.ValueHistory.record(snapshots(addon, true), key, now,
    DisenchantView.priceOf(addon.prices, key, now), ns.Disenchant.MATERIALS, kind)
  snapshot.buy = true
end

-- The snapshot the shown changes are measured against, or nil. One at market value alone, from before
-- worth took the lower price (#368), would show a drop that is only the change of price, so it doesn't count.
function DisenchantView.baseline(addon, key)
  local base = ns.ValueHistory.baseline(snapshots(addon), key)
  return base and base.buy and base or nil
end

-- The snapshot the shown prices come from, or nil.
function DisenchantView.latest(addon, key)
  return ns.ValueHistory.latest(snapshots(addon), key)
end

function DisenchantView.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, tab = "targets" }, DisenchantView)
end

local function subPanel(env, parent, width, height)
  local p = env.CreateFrame("Frame", nil, parent)
  p:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -TAB_HEIGHT)
  p:SetSize(width, height - TAB_HEIGHT)
  return p
end

function DisenchantView:build(f, x, y, width, height)
  local env = self.env
  local panel = env.CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  panel:SetSize(width, height)
  self.panel = panel

  -- The tabs are Snipe's tab row (UI/SnipeHub.lua, #462), drawn over this view's top TAB_HEIGHT.

  self:buildTargets(subPanel(env, panel, width, height), width)
  -- The disenchant source of the one snipe session (SnipeEngine, #462).
  self.snipe = ns.SnipeView.new(self)
  self:buildEditors()
  -- What each target really earned (#258), built after the editors so its detail box sits with theirs.
  self.results = ns.ResultsView.new(self)
  self.resultsPanel = subPanel(env, panel, width, height)
  self.results:build(self.resultsPanel, width)
  return panel
end

-- While sniping runs, ticking a target or changing a ticked one changes what the sniper buys at once (#206).
-- Shown at the end of the filter line (#212, #386).
DisenchantView.TARGETS_LIVE_HINT = "|cffffd100Sniping:|r ticks and changes act at once."

DisenchantView.LIST_TOP = 20 -- how far the target list moves down for the filter line (#386)
DisenchantView.TARGET_ROWS = 18 -- rows that fit under the filter line (Start sniping was below them until #462)

-- The filters ({ class, ticked }), saved with the view's settings.
function DisenchantView:filter()
  local addon = self.addon
  addon.disenchant = addon.disenchant or {}
  addon.disenchant.filter = addon.disenchant.filter or {}
  return addon.disenchant.filter
end

function DisenchantView:setFilter(key, value)
  self:filter()[key] = value ~= "all" and value or nil
  self.targetOffset = 0
  self:render()
end

-- Room for the Arcane Salvager label right of its checkbox ("Arcane Salvager" in GameFontNormalSmall).
DisenchantView.SALVAGER_LABEL = 88

function DisenchantView:buildTargets(p, width)
  local env = self.env
  self.targetsPanel = p
  local mats = env.CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  mats:SetSize(120, 22)
  mats:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)
  mats:SetText("Scan materials")
  mats:SetScript("OnClick", function() self.window:scanMaterials() end)
  ns.Window.tooltip(env, mats, "Scan materials",
    "Look up the 24 disenchant materials only. A full scan updates these values too; this is for fresh "
      .. "prices between full scans, which the auction house allows once every 15 minutes.")
  self.materialsButton = mats

  local salvager = env.CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
  salvager:SetSize(24, 24)
  -- Right-aligned on the Scan materials row, the label to its right (the tab row above holds Start and the
  -- session status, #483).
  salvager:SetPoint("RIGHT", p, "TOPRIGHT", -DisenchantView.SALVAGER_LABEL, -11)
  salvager:SetScript("OnClick", function(b) self:setSalvager(b:GetChecked() and true or false) end)
  ns.Window.tooltip(env, salvager, "Arcane Salvager",
    "Count the Arcane Salvager's 50% chance of one extra dust or essence per disenchant.")
  -- The template's own label, so clicking the words toggles it too; a plain one if the template has none.
  local label = salvager.Text
  if not label then
    label = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", salvager, "RIGHT", 2, 0)
  end
  label:SetText("Arcane Salvager")
  if salvager.SetHitRectInsets then salvager:SetHitRectInsets(0, -DisenchantView.SALVAGER_LABEL + 4, 0, 0) end
  self.salvagerButton, self.salvagerLabel = salvager, label

  local status = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("LEFT", mats, "RIGHT", 10, 0)
  status:SetPoint("RIGHT", salvager, "LEFT", -6, 0)
  status:SetJustifyH("LEFT")
  if status.SetMaxLines then status:SetMaxLines(2) end -- two lines still clear the filters below
  self.status = status
  self.loading = ns.Loading.attach(env, p, status, { "LEFT", mats, "RIGHT", 10, 0 })

  self.classDrop = ns.Dropdown.radio(env, p, { width = 150, height = 20, options = DisenchantView.CLASS_FILTERS,
    get = function() return self:filter().class or "all" end,
    set = function(v) self:setFilter("class", v) end, title = "Show",
    tip = "Show armor, weapons or both." })
  self.classDrop:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -27)
  self.tickDrop = ns.Dropdown.radio(env, p, { width = 110, height = 20, options = DisenchantView.TICK_FILTERS,
    get = function() return self:filter().ticked or "all" end,
    set = function(v) self:setFilter("ticked", v) end, title = "Show",
    tip = "Show every target, only ticked ones (sniped) or only unticked ones." })
  self.tickDrop:SetPoint("LEFT", self.classDrop, "RIGHT", 8, 0)
  local count = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  count:SetPoint("LEFT", self.tickDrop, "RIGHT", 10, 0)
  count:SetPoint("RIGHT", p, "RIGHT", 0, 0)
  count:SetJustifyH("RIGHT")
  if count.SetMaxLines then count:SetMaxLines(1) end
  self.targetsCount = count

  -- The list sits lower than on the other tabs, to leave room for the filter line.
  local list = env.CreateFrame("Frame", nil, p)
  list:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -DisenchantView.LIST_TOP)
  list:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
  self.targetOffset = 0
  self.targetRows = self.window:buildRows(list, DisenchantView.TARGET_COLUMNS,
    function(r) self:selectTarget(self:rowIndex(r)) end,
    function(offset) self.targetOffset = offset; self:render() end, nil, DisenchantView.TARGET_ROWS)
  p:EnableMouseWheel(true)
  p:SetScript("OnMouseWheel", function(_, delta) self.targetOffset = self.targetOffset - delta * 3; self:render() end)
  for r, cells in ipairs(self.targetRows) do
    local box = env.CreateFrame("CheckButton", nil, cells.button, "UICheckButtonTemplate")
    box:SetSize(18, 18)
    box:SetPoint("LEFT", cells.button, "LEFT", 2, 0)
    box:SetScript("OnClick", function(b) self:setEnabled(self:rowIndex(r), b:GetChecked()) end)
    ns.Window.tooltip(env, box, "Snipe this target", "Tick to snipe this target, untick to stop. Unticking "
      .. "keeps its settings. While sniping runs, this takes effect right away.")
    cells.check = box
    local tint = cells.button:CreateTexture(nil, "BACKGROUND")
    tint:SetAllPoints(cells.button)
    tint:SetColorTexture(1, 1, 1, 0)
    tint:Hide()
    cells.tint = tint
    cells.button:SetScript("OnEnter", function(b) self:showNowTip(b, self:rowIndex(r)) end)
    cells.button:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
  end
  self.targetsEmpty = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.targetsEmpty:SetPoint("TOPLEFT", p, "TOPLEFT", 4, -56 - DisenchantView.LIST_TOP)
  self.targetsEmpty:SetWidth(width - 8)
  self.targetsEmpty:SetJustifyH("LEFT")
  self.targetsEmpty:SetText("No targets match these filters.")
end

-- The saved list's index of the r-th row on screen, through the filters and the scroll offset, or nil.
function DisenchantView:rowIndex(r)
  return self.shown and self.shown[r + self.targetOffset]
end

-- The trend under the chart: "Trend +1s 20c over 12 days" in green or red, or why there is none. span is
-- how many days the trend covers: from the series' first day to its last.
function DisenchantView.trendText(change, points, span)
  if points == 0 then return "" end
  if not change then return "One day of prices so far: no trend yet." end
  local over = span == 1 and "over 1 day" or string.format("over %d days", span)
  if change == 0 then return "Trend flat " .. over end
  return "Trend " .. DisenchantView.changeText(change) .. " " .. over
end

-- The band detail (#52), the right pane's Materials page (#386): both classes' after-cut values side by
-- side, a chart of the chosen class's daily value with its trend (#106), and its materials as a table with
-- a bar for each one's share.
function DisenchantView:buildBandDetail()
  local env, w = self.env, self.window
  local W = DisenchantView.DETAIL_WIDTH
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailLayer, "TOPLEFT", 12, -DisenchantView.PANE_TOP)
  box:SetSize(W, 390)
  box:Hide()
  self.bandDetail = box
  local function text(parent, font, x, y, width, justify)
    local t = parent:CreateFontString(nil, "OVERLAY", font)
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    t:SetWidth(width)
    t:SetJustifyH(justify or "LEFT")
    if t.SetWordWrap then t:SetWordWrap(false) end
    return t
  end
  self.bandRequired = text(box, "GameFontDisableSmall", 0, 0, W)
  self.classBoxes = {}
  local boxWidth = math.floor((W - 6) / 2)
  for i, c in ipairs(DisenchantView.CLASSES) do
    local b = env.CreateFrame("Button", nil, box)
    b:SetPoint("TOPLEFT", box, "TOPLEFT", (i - 1) * (boxWidth + 6), -18)
    b:SetSize(boxWidth, 66)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(b)
    b.bg = bg
    local hover = b:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints(b)
    hover:SetColorTexture(1, 1, 1, 0.08)
    b.label = text(b, "GameFontNormalSmall", 6, -6, 60)
    b.label:SetText(c[2])
    b.change = text(b, "GameFontHighlightSmall", boxWidth - 76, -6, 70, "RIGHT")
    b.value = text(b, "GameFontHighlightLarge", 6, -20, boxWidth - 12)
    b.before = text(b, "GameFontDisableSmall", 6, -38, boxWidth - 12)
    b.before:SetWordWrap(true)
    b:SetScript("OnClick", function() self.detailClass = c[1]; self:render() end)
    ns.Window.tooltip(env, b, c[2], "What one green of this band is worth disenchanted, after the 5% auction "
      .. "house cut. Green or red: what the latest scan changed. Click to see its history and materials.")
    self.classBoxes[c[1]] = b
  end

  self.chartTitle = text(box, "GameFontNormalSmall", 0, -94, 180)
  self.chartButtons = {}
  for i, days in ipairs(DisenchantView.CHART_DAYS) do
    local b = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    b:SetSize(38, 18)
    b:SetPoint("TOPLEFT", box, "TOPLEFT", W - (#DisenchantView.CHART_DAYS - i + 1) * 40 + 2, -90)
    b:SetText(days .. "d")
    b:SetScript("OnClick", function() self:setChartDays(days) end)
    ns.Window.tooltip(env, b, "Last " .. days .. " days", "Chart the value over the last " .. days .. " days.")
    self.chartButtons[days] = b
  end
  self.chart = ns.ValueChart.new(env, box, W, 56)
  self.chart.frame:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -110)
  ns.Window.tooltip(env, self.chart.frame, "Daily value", "What one green was worth each day after the cut, "
    .. "from that day's material prices (the average of its scans). The straight line is the trend.")
  self.trendText = text(box, "GameFontHighlightSmall", 0, -170, W)

  local top = -206 -- the materials table's header
  self.materialsTitle = text(box, "GameFontNormalSmall", 0, top + 16, W)
  -- Two lines per material (#366), so money keeps its copper at 276 px: the name and what it adds, then
  -- its chance and count in grey with what the latest scan changed. Names are shortened ("Lg. Glimmering
  -- Shard"); the left texts get 170 px, the money 106 px (wider than "1g 24s 87c" or "+1g 2s 50c").
  local LEFT, MONEY = 170, W - 170
  text(box, "GameFontDisableSmall", 0, top, LEFT):SetText("Material")
  text(box, "GameFontDisableSmall", LEFT, top, MONEY, "RIGHT"):SetText("Adds / change")
  self.materialLines = {}
  for i = 1, DisenchantView.MATERIAL_LINES do
    local y = top - 18 - (i - 1) * DisenchantView.MATERIAL_PITCH
    local line = {}
    line.material = text(box, "GameFontHighlightSmall", 0, y, LEFT)
    line.adds = text(box, "GameFontHighlightSmall", LEFT, y, MONEY, "RIGHT")
    line.detail = text(box, "GameFontDisableSmall", 0, y - 13, LEFT)
    line.change = text(box, "GameFontHighlightSmall", LEFT, y - 13, MONEY, "RIGHT")
    local track = box:CreateTexture(nil, "ARTWORK")
    track:SetColorTexture(0, 0, 0, 0.5)
    track:SetPoint("TOPLEFT", box, "TOPLEFT", 0, y - 27)
    track:SetSize(W, 3)
    local fill = box:CreateTexture(nil, "OVERLAY")
    fill:SetColorTexture(0.79, 0.64, 0.23, 1)
    fill:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0)
    fill:SetSize(1, 3)
    line.track, line.fill = track, fill
    self.materialLines[i] = line
  end
  self.materialsNote = text(box, "GameFontDisableSmall", 0,
    top - 18 - DisenchantView.MATERIAL_LINES * DisenchantView.MATERIAL_PITCH - 2, W)
  if self.materialsNote.SetWordWrap then self.materialsNote:SetWordWrap(true) end
  self.salvagerNote = w.detailLayer:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.salvagerNote:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  self.salvagerNote:SetWidth(W)
  self.salvagerNote:SetJustifyH("LEFT")
  self.salvagerNote:Hide()
end

-- The chart's range in days (7 or 30), saved with the view's settings.
function DisenchantView:chartDays()
  local saved = self.addon.disenchant and self.addon.disenchant.chartDays
  return saved == 7 and 7 or 30
end

function DisenchantView:setChartDays(days)
  local addon = self.addon
  addon.disenchant = addon.disenchant or {}
  addon.disenchant.chartDays = days
  self:render()
end

-- Fills the band detail for a row and the chosen class. historyOf(materialID) gives its daily history.
function DisenchantView:renderBandDetail(row, opts, historyOf)
  local band = row.band
  self.bandRequired:SetText("Usually required level " .. range(band.required.min, band.required.max, band.max))
  local chosen = self.detailClass or "armor"
  local W = DisenchantView.DETAIL_WIDTH
  for _, c in ipairs(DisenchantView.CLASSES) do
    local b, d = self.classBoxes[c[1]], DisenchantView.classDetail(row[c[1]])
    b.value:SetText(d.value .. (((row[c[1]].missing or 0) > 0 and row[c[1]].net) and "*" or ""))
    b.change:SetText(DisenchantView.changeText(row[c[1]].change, true) or "")
    b.before:SetText(d.before)
    if c[1] == chosen then b.bg:SetColorTexture(0.79, 0.64, 0.23, 0.3) else b.bg:SetColorTexture(0, 0, 0, 0.35) end
    b.selected = c[1] == chosen
    if c[1] == chosen then
      self.materialsTitle:SetText(c[3])
      for i, line in ipairs(self.materialLines) do
        local m = d.lines[i]
        line.material:SetText(m and m.name or "")
        line.adds:SetText(m and m.adds or "")
        line.detail:SetText(m and (m.chance .. " chance of " .. m.count) or "")
        line.change:SetText(m and m.change or "")
        line.track:SetShown(m ~= nil)
        line.fill:SetShown(m ~= nil and m.share > 0)
        line.fill:SetWidth(math.max(1, math.floor(W * (m and m.share or 0) + 0.5)))
        line.name = m and m.fullName
        line.share = m and m.share or 0
      end
      self.materialsNote:SetText((row[c[1]].missing or 0) > 0
        and "* A material has no price yet and counts as nothing. Scan materials to price it." or "")
    end
  end
  local days = self:chartDays()
  for d, b in pairs(self.chartButtons) do
    if d == days then b:LockHighlight() else b:UnlockHighlight() end
  end
  local className = chosen == "weapon" and "Weapons" or "Armor"
  self.chartTitle:SetText(className .. ": daily value")
  local series = historyOf and ns.ValueHistory.bandSeries(band, chosen, historyOf, opts, self.today, days) or {}
  local layout = ns.ValueHistory.layout(series, self.today, days)
  local _, change = ns.ValueHistory.trend(series)
  self.chart:draw(layout, change, "No prices in the last " .. days .. " days yet.")
  self.chartSeries = series
  local span = #series > 1 and series[#series].day - series[1].day or 0
  self.trendText:SetText(DisenchantView.trendText(change, #series, span))
  self.salvagerNote:SetText(opts.salvager and "Counts the Arcane Salvager's 50% chance of one extra dust or essence."
    or "Without an Arcane Salvager.")
  self.bandDetail:Show()
  self.salvagerNote:Show()
end

DisenchantView.PANE_TOP = 58 -- where the Target and Materials pages start, under their two buttons

-- The right pane's page (#386): "target" (the editor) or "materials" (the band detail), remembered.
function DisenchantView:pane()
  local saved = self.addon.disenchant and self.addon.disenchant.pane
  return saved == "materials" and "materials" or "target"
end

function DisenchantView:setPane(pane)
  self:dropFocus()
  local addon = self.addon
  addon.disenchant = addon.disenchant or {}
  addon.disenchant.pane = pane
  local t = self:current()
  if t then self.detailClass = t.class end
  self:render()
end

-- Controls on the detail panel: the Target / Materials buttons, the target editor and the band detail.
function DisenchantView:buildEditors()
  local env, w = self.env, self.window
  self.paneButtons = {}
  for i, pane in ipairs(DisenchantView.PANES) do
    local b = ns.Window.entryButton(env, w.detailLayer, 90)
    b:SetPoint("TOPLEFT", w.detailLayer, "TOPLEFT", 12 + (i - 1) * 94, -32)
    b:SetText(pane[2])
    b:SetScript("OnClick", function() self:setPane(pane[1]) end)
    b:Hide()
    self.paneButtons[pane[1]] = b
  end
  ns.Window.tooltip(env, self.paneButtons.target, "Target", "Item types and profit for this target.")
  ns.Window.tooltip(env, self.paneButtons.materials, "Materials",
    "What this band is worth day by day, and what each material adds.")
  self:buildBandDetail()

  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailLayer, "TOPLEFT", 12, -DisenchantView.PANE_TOP - 2)
  box:SetSize(196, 300)
  box:Hide()
  self.editor = box
  local function label(text, y)
    local l = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    l:SetPoint("TOPLEFT", box, "TOPLEFT", 0, y)
    l:SetText(text)
    return l
  end
  local function button(text, width, y, x, onClick)
    local b = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    b:SetSize(width, 20)
    b:SetPoint("TOPLEFT", box, "TOPLEFT", x, y)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
  end

  label("Item types", 0)
  -- Only the row's class's types show (#386); render places them.
  self.typeBoxes = {}
  for _, t in ipairs(ns.Targets.TYPES) do
    local c = env.CreateFrame("CheckButton", nil, box, "UICheckButtonTemplate")
    c:SetSize(20, 20)
    local text = c.Text
    if not text then
      text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      text:SetPoint("LEFT", c, "RIGHT", 1, 0)
    end
    text:SetText(t.label)
    c.label = text
    if c.SetHitRectInsets then c:SetHitRectInsets(0, -70, 0, 0) end
    c:SetScript("OnClick", function(b) self:setType(t.id, b:GetChecked()) end)
    self.typeBoxes[t.id] = c
  end

  self.bandText = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.bandText:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -78)
  self.bandText:SetWidth(DisenchantView.DETAIL_WIDTH)
  self.bandText:SetJustifyH("LEFT")

  label("Target profit", -100)
  local profit = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
  profit:SetSize(70, 20)
  profit:SetPoint("TOPLEFT", box, "TOPLEFT", 6, -116)
  profit:SetAutoFocus(false)
  -- What is typed belongs to the target (and unit) that had the box when typing started, whatever is
  -- selected by the time focus goes. Escape drops it.
  profit:SetScript("OnEditFocusGained", function()
    local t = self:current()
    self.editing = t and { target = t, kind = t.profit and t.profit.kind or "percent" } or nil
  end)
  profit:SetScript("OnEscapePressed", function(e)
    self.editing = nil
    e:ClearFocus()
    self:render() -- back to the saved profit
  end)
  profit:SetScript("OnEnterPressed", function(e) e:ClearFocus() end)
  profit:SetScript("OnEditFocusLost", function(e)
    if type(env.EditBox_ClearHighlight) == "function" then pcall(env.EditBox_ClearHighlight, e) end
    self:saveProfit()
  end)
  self.profitInput = profit
  self.goldButton = button("Gold", 50, -116, 84, function() self:setProfitKind("gold") end)
  self.percentButton = button("%", 40, -116, 136, function() self:setProfitKind("percent") end)
  ns.Window.tooltip(env, self.percentButton, "Profit as a percent",
    "The share of what the item is worth disenchanted that you want to keep.")

  self.worthText = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  self.worthText:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -146)
  self.worthText:SetWidth(196)
  self.worthText:SetJustifyH("LEFT")
  label("Most it buys at", -172)
  self.maxText = box:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  self.maxText:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -188)
  -- The best listing right now and its profit (#246), in Profit now's colour.
  self.nowText = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  self.nowText:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -210)
  self.nowText:SetWidth(196)
  self.nowText:SetJustifyH("LEFT")
  self.editorStatus = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.editorStatus:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -226)
  self.editorStatus:SetWidth(196)
  self.editorStatus:SetJustifyH("LEFT")
  self:buildBestTime(box)
end

DisenchantView.BEST_TOP = -258 -- the Best time to buy block (#415), under the Target page's status line
DisenchantView.BAR_COLOR = { 0.42, 0.35, 0.16 }
DisenchantView.BEST_COLOR = { 1, 0.82, 0 }

-- The Best time to buy block (#415, mockup on #412): the best window and day, 24 hour bars, 7 day bars.
function DisenchantView:buildBestTime(editor)
  local W = DisenchantView.DETAIL_WIDTH
  local block = self.env.CreateFrame("Frame", nil, editor)
  block:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, DisenchantView.BEST_TOP)
  block:SetSize(W, 190)
  block:Hide()
  self.bestBlock = block
  local function text(font, x, y, width, justify)
    local t = block:CreateFontString(nil, "OVERLAY", font)
    t:SetPoint("TOPLEFT", block, "TOPLEFT", x, y)
    t:SetWidth(width)
    t:SetJustifyH(justify or "LEFT")
    return t
  end
  local rule = block:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", block, "TOPLEFT", 0, 0)
  rule:SetSize(W, 1)
  rule:SetColorTexture(0.2, 0.2, 0.2, 1)
  text("GameFontNormalSmall", 0, -8, W):SetText("Best time to buy")
  self.bestLine = text("GameFontHighlightSmall", 0, -22, W)
  -- 24 hour bars, 42 px tall at most, bottoms on one line.
  local barW = (W - 23 * 2) / 24
  self.hourBars = {}
  for h = 1, 24 do
    local bar = block:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("BOTTOMLEFT", block, "TOPLEFT", (h - 1) * (barW + 2), -80)
    bar:SetSize(barW, 1)
    self.hourBars[h] = bar
  end
  for i, label in ipairs({ "00", "06", "12", "18", "24" }) do
    local x = math.min((i - 1) * 6 * (barW + 2), W - 14)
    text("GameFontDisableSmall", x, -82, 20):SetText(label)
  end
  -- 7 day columns, 30 px tall at most, with their names under them.
  local dayW = (W - 6 * 6) / 7
  self.dayBars, self.dayLabels = {}, {}
  for d = 1, 7 do
    local bar = block:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("BOTTOMLEFT", block, "TOPLEFT", (d - 1) * (dayW + 6), -130)
    bar:SetSize(dayW, 1)
    self.dayBars[d] = bar
    local label = text("GameFontDisableSmall", (d - 1) * (dayW + 6), -132, dayW, "CENTER")
    label:SetText(ns.SnipeTimes.SHORT_DAYS[d])
    self.dayLabels[d] = label
  end
  self.bestCaption = text("GameFontDisableSmall", 0, -148, W)
end

-- Local time minus UTC in seconds at time t, from the client's date(); 0 without it.
function DisenchantView:localOffset(t)
  local date = self.env.date
  if type(date) ~= "function" or not ns.SellTimes then return 0 end
  local okL, l = pcall(date, "*t", t)
  local okU, u = pcall(date, "!*t", t)
  return ns.SellTimes.offset(okL and l or nil, okU and u or nil)
end

-- When the target's greens are cheapest (#415), from the companion's SnipeTimes.lua, or nil.
function DisenchantView:bestTime(t, row)
  if not (ns.SnipeTimes and row and row.band) then return nil end
  local max = ns.Targets.maxPrice(t, (DisenchantView.targetWorth(t, row)))
  local api = self.addon.auctionAPI
  local now = api and api:now()
  if not now then return nil end
  return ns.SnipeTimes.forTarget(self.addon.SnipeTimesData or ns.SnipeTimesData, self.window:market(), now,
    self:localOffset(now), row.band, t.types, max)
end

function DisenchantView:renderBestTime(best, max)
  local block = self.bestBlock
  if not best then block:Hide(); return end
  block:Show()
  self.bestLine:SetText(string.format("Cheapest |cffffd100%s|r, best day |cffffd100%s|r", best.window, best.day))
  local function paint(bar, on)
    local c = on and DisenchantView.BEST_COLOR or DisenchantView.BAR_COLOR
    bar:SetColorTexture(c[1], c[2], c[3], 1)
  end
  local top = 0
  for h = 1, 24 do top = math.max(top, best.hours[h]) end
  for h = 1, 24 do
    local bar = self.hourBars[h]
    bar:SetHeight(math.max(1, top > 0 and math.floor(42 * best.hours[h] / top + 0.5) or 1))
    paint(bar, (h - 1 - best.best) % 24 < ns.SnipeTimes.WINDOW)
  end
  top = 0
  for d = 1, 7 do top = math.max(top, best.days[d]) end
  for d = 1, 7 do
    self.dayBars[d]:SetHeight(math.max(1, top > 0 and math.floor(30 * best.days[d] / top + 0.5) or 1))
    paint(self.dayBars[d], d == best.bestDay)
    local c = d == best.bestDay and DisenchantView.BEST_COLOR or { 0.62, 0.62, 0.62 }
    self.dayLabels[d]:SetTextColor(c[1], c[2], c[3])
  end
  self.bestCaption:SetText(string.format("Greens listed under %s by hour and weekday, last 30 days, "
    .. "your local time.", ns.Money.format(max)))
end

-- Lays out the editor's item type boxes for a class: only that class's types, two to a line.
function DisenchantView:placeTypeBoxes(class)
  local i = 0
  for _, t in ipairs(ns.Targets.TYPES) do
    local c = self.typeBoxes[t.id]
    if t.class == class then
      c:ClearAllPoints()
      c:SetPoint("TOPLEFT", self.editor, "TOPLEFT", (i % 2) * 98, -14 - math.floor(i / 2) * 20)
      c:Show()
      i = i + 1
    else
      c:Hide()
    end
  end
end

-- The saved targets: one per green band and class, in that order (#386). Saved lists from before the merge
-- are rewritten on first use (Targets.normalize); after that it keeps every table where it is.
function DisenchantView:targets()
  local addon = self.addon
  addon.disenchant = addon.disenchant or {}
  addon.disenchant.targets = addon.disenchant.targets or {}
  local saved = addon.disenchant.targets
  ns.Targets.normalize(saved, ns.Disenchant.greenBands())
  return ns.Targets.new(saved)
end

-- Ends typing in the profit box (saving it for its target) before the selection moves on.
function DisenchantView:dropFocus()
  local box = self.profitInput
  if box and box.HasFocus and box:HasFocus() then box:ClearFocus() end
end

function DisenchantView:hideEditors()
  self:dropFocus()
  if self.window.snipeEngine then self.window.snipeEngine:hideCard() end
  if self.editor then self.editor:Hide() end
  if self.paneButtons then for _, b in pairs(self.paneButtons) do b:Hide() end end
  if self.bandDetail then self.bandDetail:Hide(); self.salvagerNote:Hide() end
  if self.results then self.results:hide() end
end

function DisenchantView:selectTab(tab)
  self:dropFocus()
  self.tab = tab
  self.message = nil
  if tab == "targets" then self.infoTries = 0 end
  self:render()
end

function DisenchantView:setSalvager(on)
  local addon = self.addon
  addon.disenchant = addon.disenchant or {}
  addon.disenchant.salvager = on
  self:render()
end

function DisenchantView:selectTarget(index)
  self:dropFocus()
  local t = index and self:targets():list()[index]
  if not t then return end
  -- While sniping runs, clicking the selected target again shows the Next buy card (#462).
  local engine = self.window.snipeEngine
  if engine and engine.running and index == self.target then
    self.target, self.message = nil, nil
    return self:render()
  end
  self.target, self.message, self.detailClass = index, nil, t.class
  self:render()
end

function DisenchantView:current()
  return self.target and self:targets():list()[self.target]
end

function DisenchantView:setEnabled(index, on)
  local t = self:targets():list()[index]
  if t then t.enabled = on and true or false end
  self:render()
end

function DisenchantView:setType(id, on)
  local t = self:current()
  local kind = ns.Targets.BY_ID[id]
  if not (t and kind and kind.class == t.class) then return end
  t.types = t.types or {}
  t.types[id] = on and true or nil
  self.message = nil
  self:render()
end

-- A band's row, for targets and the sniper.
function DisenchantView:rowFor(band)
  for _, row in ipairs(self.list or {}) do
    if row.band.min == band then return row end
  end
  return nil
end

-- Switching between gold and percent keeps the max price where it was when the target has a worth
-- (a gold profit above the worth becomes 99%). Without a worth it starts from 10% or 2s.
function DisenchantView:setProfitKind(kind)
  local t = self:current()
  if not t or (t.profit and t.profit.kind == kind) then return end
  local worth = DisenchantView.targetWorth(t, self:rowFor(t.band))
  local profit = ns.Targets.profitOf(t, worth or 0)
  if kind == "percent" then
    t.profit = { kind = "percent", amount = worth and worth > 0 and math.min(99, math.floor(profit * 100 / worth
      + 0.5)) or 10 }
  else
    t.profit = { kind = "gold", amount = worth and profit or 200 }
  end
  self.message = nil
  self:render()
end

function DisenchantView:saveProfit()
  local editing = self.editing
  self.editing = nil
  if not editing then return end
  local t, kind = editing.target, editing.kind
  local still = false
  for _, other in ipairs(self:targets():list()) do still = still or other == t end
  if not still then return end
  local text = self.profitInput:GetText() or ""
  if text == (kind == "percent" and tostring(t.profit and t.profit.amount) or ns.Targets.profitText(t)) then
    return -- unchanged
  end
  local amount
  if kind == "percent" then
    amount = tonumber((text:gsub("%%", ""):gsub("%s", "")))
    if not (amount and amount >= 0 and amount < 100) then
      self.message = "Type a percent from 0 to 99, like 20."
      return self:render()
    end
  else
    amount = ns.Money.parse(text)
    if not amount then
      self.message = "Type an amount like 3s or 1g 5s."
      return self:render()
    end
  end
  t.profit = { kind = kind, amount = amount }
  self.message = nil
  self:render()
end

function DisenchantView:render()
  if not self.panel then return end
  local addon, w = self.addon, self.window
  local key = w:market()
  local now = addon.auctionAPI and addon.auctionAPI:now() or 0
  local opts = DisenchantView.options(addon)
  local prices = addon.prices
  local dayOf = function(id)
    local history = key and prices and prices:history(key, "i:" .. id) or {}
    return history[#history] and history[#history].day
  end
  local base = DisenchantView.baseline(addon, key)
  -- Targets and the sniper price by the lower of market value and the latest scan's cheapest (#250, #368).
  self.list = DisenchantView.rows(DisenchantView.priceOf(prices, key, now), opts, dayOf,
    base and ns.ValueHistory.priceLookup(base))
  -- A target deleted or edited while sniping takes its finds with it at once (#206).
  if self.snipe and self.snipe.running then self.snipe:prune() end
  -- What this view shows may have changed the finds: the session builds its list again (#484).
  if self.window.snipeEngine then self.window.snipeEngine:dirty() end
  self.base = base
  self.newest = DisenchantView.latest(addon, key)
  self.now = now
  self.today = ns.MarketValue.day(now)
  self.salvagerButton:SetChecked(opts.salvager)
  if self.window.snipeHub then self.window.snipeHub:render() end
  -- The Snipe tab went into the one session's card (#462): its old name opens Targets.
  if self.tab ~= "targets" and self.tab ~= "results" then self.tab = "targets" end
  self.targetsPanel:SetShown(self.tab == "targets")
  self.resultsPanel:SetShown(self.tab == "results")
  if self.tab ~= "results" then self.results:hide() end
  -- Only hidden when it goes away: hiding the editor would take focus from the profit box.
  if self.tab ~= "targets" then
    self.editor:Hide()
    self.bandDetail:Hide()
    self.salvagerNote:Hide()
    for _, b in pairs(self.paneButtons) do b:Hide() end
  end
  if self.tab == "targets" then
    self:renderTargets(key, opts)
  elseif self.tab == "results" then
    self.results:render()
  end
end

-- The line beside Scan materials: which scan the prices come from and what the green and red compare with
-- (#143, #197). A materials scan's own message shows while it runs, and after it only when something failed
-- or it found nothing; then the line still names the scan the prices come from.
function DisenchantView:renderStatus(key)
  local addon, w = self.addon, self.window
  local scanning = (addon.auctionAPI and addon.auctionAPI.pending) or w.materialScan
  if scanning then self.materialsButton:Disable() else self.materialsButton:Enable() end
  w:showProgress(self.loading)
  local own = w.materialStatus and w.materialMarket == key
  local alone = own and (w.materialScan ~= nil or w.materialStatus == ns.Window.MATERIALS_WAIT)
  own = own and not alone and not w.materialQuiet
  local source = ns.ValueHistory.sourceText(self.newest, self.base, self.now,
    { skipSource = own and self.newest and self.newest.kind == "materials" })
  local text
  if alone then
    text = w.materialStatus
  elseif own then
    text = w.materialStatus .. (source ~= "" and (" " .. source) or "")
  elseif source ~= "" then
    text = source
  elseif key then
    text = "Prices from " .. ns.MarketKey.describe(key) .. "."
  else
    text = "Open the auction house to see prices."
  end
  self.status:SetText(text)
end

-- Money that can be negative: "-45s 0c" for a loss.
function DisenchantView.signedMoney(copper)
  if copper < 0 then return "-" .. ns.Money.format(-copper) end
  return ns.Money.format(copper)
end

-- Profit now's cell (#246): the profit on the target's best listing, "-" for nothing listed (or no worth),
-- "..." while item details load.
function DisenchantView.nowText(now)
  if now.best then return DisenchantView.signedMoney(now.best.profit) end
  return now.loading and "..." or "-"
end

-- The tooltip's line for Target profit (#283): "Target profit: 19s (20% of worth)", or "Target profit: 30s".
function DisenchantView.targetProfitLine(target, worth)
  local text = "Target profit: " .. DisenchantView.targetProfitText(target, worth)
  local p = target.profit or {}
  if p.kind == "percent" and worth then text = text .. " (" .. tostring(p.amount or 0) .. "% of worth)" end
  return text
end

-- The editor's line for the best listing right now.
function DisenchantView.nowLine(now)
  local b = now.best
  if not b then return now.loading and "Now: loading item details..." or "Now: nothing listed." end
  return string.format("Now %s: %s profit", ns.Money.format(b.price), DisenchantView.signedMoney(b.profit))
end

-- Item details for Profit now: from the cache, else the client's, else asked for (once) and nil.
function DisenchantView:gearInfo(item)
  self.infoCache = self.infoCache or {}
  local info = self.infoCache[item]
  if info then return info end
  local api = self.addon.auctionAPI
  info = api and api:itemInfo(item)
  if info and info.classID then
    self.infoCache[item] = info
    return info
  end
  self.asked = self.asked or {}
  local load = self.env.C_Item and self.env.C_Item.RequestLoadItemDataByID
  local id = tonumber(item:match("^i:(%d+)$"))
  if id and type(load) == "function" and not self.asked[item] then
    self.asked[item] = true
    pcall(load, id)
  end
  return nil
end

-- An item's target type (Targets.typeOf) from GetItemInfoInstant, which answers at once, or nil.
function DisenchantView:typeOf(item)
  local api = self.addon.auctionAPI
  return ns.Targets.typeOf(api and api:itemType(item))
end

-- The gear the price database has for a market, as { item, type } with a target item type, worked out
-- again after each full scan.
function DisenchantView:gearItems(key, prices)
  local last = prices:lastScan(key)
  local g = self.gear
  if g and g.key == key and g.last == last then return g.items end
  local items = {}
  for _, e in ipairs(prices:items(key)) do
    local typeID = self:typeOf(e.item)
    if typeID then items[#items + 1] = { item = e.item, type = typeID } end
  end
  self.gear, self.infoTries = { key = key, last = last, items = items }, 0
  return items
end

-- The last full scan's cheapest listing of every green it saw, as Targets.best takes them, the scan's
-- time, and the item types with item details still loading (a set). Once per draw.
function DisenchantView:scanListings()
  if self.scanCache then return self.scanCache end
  local key, prices = self.window:market(), self.addon.prices
  local out = { listings = {}, time = nil, pending = {} }
  if key and prices and prices:lastScan(key) then
    out.time = prices:lastScan(key)
    for _, g in ipairs(self:gearItems(key, prices)) do
      local item = g.item
      local cur = prices:current(key, item)
      if cur and cur.lowest and cur.lowest > 0 then
        local info = self:gearInfo(item)
        if not info then
          out.pending[g.type] = true
        elseif tonumber(info.quality) == 2 then
          out.listings[#out.listings + 1] = { item = item, price = cur.lowest, info = info }
        end
      end
    end
  end
  self.scanCache = out
  return out
end

-- A target's best listing right now (#246): { best (Targets.best), source ("check" or "scan"), time,
-- loading }. The sniper's last check of the target wins while it is from this market, at least as new as
-- the full scan, and the target still asks the same query; otherwise the full scan. loading: an item of
-- one of the target's types has no details yet. Cached per draw.
function DisenchantView:targetNow(t, row)
  self.nowCache = self.nowCache or {}
  if self.nowCache[t] then return self.nowCache[t] end
  local band = row and row.band
  local worthOf = function(class) return row and row[class] and row[class].net end
  local scan = self:scanListings()
  local live = self.snipe and self.snipe.listed and self.snipe.listed[t]
  local out
  local function wanted(pending)
    for id in pairs(pending) do
      if t.types and t.types[id] then return true end
    end
    return false
  end
  if live and live.market == self.window:market() and live.signature == ns.Targets.signature(t)
    and live.time >= (scan.time or 0) then
    local listings, pending = {}, {}
    for _, l in ipairs(live.listings) do
      local info = self:gearInfo(l.item)
      if info then
        listings[#listings + 1] = { item = l.item, price = l.price, info = info }
      else
        local typeID = self:typeOf(l.item)
        if typeID then pending[typeID] = true end
      end
    end
    out = { best = ns.Targets.best(t, band, listings, worthOf), source = "check", time = live.time,
      loading = wanted(pending) }
  else
    out = { best = ns.Targets.best(t, band, scan.listings, worthOf), source = scan.time and "scan" or nil,
      time = scan.time, loading = wanted(scan.pending) }
  end
  if out.loading then self:retryInfo() end
  self.nowCache[t] = out
  return out
end

-- Draws Targets again in a second while item details load, at most INFO_RETRIES times per full scan or
-- visit to the tab.
function DisenchantView:retryInfo()
  local timer = self.env.C_Timer
  if self.infoTimer or not (timer and timer.After) then return end
  self.infoTries = (self.infoTries or 0) + 1
  if self.infoTries > DisenchantView.INFO_RETRIES then return end
  self.infoTimer = true
  timer.After(1, function()
    self.infoTimer = nil
    if self.tab == "targets" and self.panel and self.panel:IsShown() then self:render() end
  end)
end

-- The tooltip over a target's row: its best listing now, what it makes, and where the price comes from.
function DisenchantView:showNowTip(owner, index)
  local tip = self.env.GameTooltip
  local t = self:targets():list()[index]
  if not (tip and t) then return end
  local row = self:rowFor(t.band)
  local now = self:targetNow(t, row)
  local money = ns.Money.format
  tip:SetOwner(owner, "ANCHOR_RIGHT")
  tip:SetText(DisenchantView.targetName(t, row), 1, 1, 1)
  local b = now.best
  if b then
    local api = self.addon.auctionAPI
    local name = api and api:itemName(b.item)
    if name then tip:AddLine(name, 0.12, 1, 0) end
    tip:AddLine(string.format("%s, worth %s after the cut", money(b.price), money(b.worth)), 1, 1, 1)
    local c = DisenchantView.NOW_COLORS[b.status]
    local verdict
    if b.status == "buy" then
      verdict = string.format("%s profit: the sniper buys it", money(b.profit))
    elseif b.status == "short" then
      verdict = string.format("%s profit, under your target profit", money(b.profit))
    else
      verdict = string.format("%s: costs more than it's worth", DisenchantView.signedMoney(b.profit))
    end
    tip:AddLine(verdict, c[1], c[2], c[3])
  else
    tip:AddLine(now.loading and "Loading item details..." or "Nothing listed that this target takes.", 1, 1, 1)
  end
  tip:AddLine(DisenchantView.targetProfitLine(t, DisenchantView.targetWorth(t, row)), 1, 1, 1)
  local best = self:bestTime(t, row)
  if best then
    tip:AddLine(best.line, 1, 0.82, 0)
  else
    tip:AddLine(ns.SnipeTimes and ns.SnipeTimes.NOT_ENOUGH or "", 0.62, 0.62, 0.62)
  end
  -- What Values showed in its own columns before the merge (#386): the last scan's change and the oldest price.
  local change = row and row[t.class] and DisenchantView.changeText(row[t.class].change)
  if change then tip:AddLine("Worth changed " .. change .. " since the scan before", 0.62, 0.62, 0.62) end
  if row then tip:AddLine("Material prices: " .. DisenchantView.ageText(row, self.today), 0.62, 0.62, 0.62) end
  local _, missing = DisenchantView.targetWorth(t, row)
  if missing then tip:AddLine("* A material has no price yet, so worth is too low.", 1, 0.82, 0) end
  if row and row.band then
    local band = row.band
    tip:AddLine(string.format("Item level %s, usually required level %s", range(band.min, band.max),
      range(band.required.min, band.required.max, band.max)), 0.62, 0.62, 0.62)
  end
  local clock = self.addon.auctionAPI and self.addon.auctionAPI:now()
  if now.source == "check" then
    tip:AddLine("From the sniper's check " .. ns.Time.ago(now.time, clock), 0.62, 0.62, 0.62)
  elseif now.source == "scan" then
    tip:AddLine("From the full scan " .. ns.Time.ago(now.time, clock), 0.62, 0.62, 0.62)
  else
    tip:AddLine("No full scan yet.", 0.62, 0.62, 0.62)
  end
  tip:Show()
end

function DisenchantView:renderTargets(key, opts)
  local w = self.window
  self:renderStatus(key)
  self.classDrop.refresh()
  self.tickDrop.refresh()
  local list = self:targets():list()
  self.nowCache, self.scanCache = {}, nil
  if self.target and not list[self.target] then self.target = nil end
  local shown = ns.Targets.visible(list, self:filter())
  self.shown = shown
  local snipeEngine = self.window.snipeEngine
  local every = snipeEngine and snipeEngine:everyByKey() or {}
  local money = ns.Money.format
  self.targetOffset = math.max(0, math.min(self.targetOffset, #shown - #self.targetRows))
  ns.Window.syncScrollBar(self.targetRows.scrollBar, self.targetOffset, #shown)
  for r, cells in ipairs(self.targetRows) do
    local index = shown[r + self.targetOffset]
    local t = index and list[index]
    if t then
      local row = self:rowFor(t.band)
      local worth, missing = DisenchantView.targetWorth(t, row)
      local max = ns.Targets.maxPrice(t, worth)
      local now = self:targetNow(t, row)
      cells[2]:SetText(DisenchantView.targetName(t, row))
      if t.enabled then cells[2]:SetTextColor(1, 1, 1) else cells[2]:SetTextColor(0.62, 0.62, 0.62) end
      cells[3]:SetText(worth and (money(worth) .. (missing and " *" or "")) or "-")
      -- What the last scan changed, in green or red (#106); the amount is in the row's tooltip.
      local change = row and row[t.class] and row[t.class].change
      if change and change > 0 then
        cells[3]:SetTextColor(0.12, 1, 0)
      elseif change and change < 0 then
        cells[3]:SetTextColor(1, 0.29, 0.23)
      else
        cells[3]:SetTextColor(1, 1, 1)
      end
      cells[4]:SetText(max and money(max) or "-")
      cells[5]:SetText(now.best and money(now.best.price) or "-")
      cells[6]:SetText(DisenchantView.targetProfitText(t, worth))
      cells[7]:SetText(DisenchantView.nowText(now))
      cells[8]:SetText(ns.SnipeEngine and ns.SnipeEngine.everyText(every["de:" .. tostring(t)], t.enabled)
        or "")
      local color = now.best and DisenchantView.NOW_COLORS[now.best.status]
      if color then cells[7]:SetTextColor(color[1], color[2], color[3]) else cells[7]:SetTextColor(0.62, 0.62, 0.62) end
      local tint = t.enabled and now.best and now.best.status ~= "loss" and color
      if tint then
        cells.tint:SetColorTexture(tint[1], tint[2], tint[3], DisenchantView.NOW_TINT)
        cells.tint:Show()
      else
        cells.tint:Hide()
      end
      cells.check:SetChecked(t.enabled)
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.tint:Hide()
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(t ~= nil and index == self.target)
  end
  self.targetsEmpty:SetShown(#shown == 0)
  if self.snipe.running then
    self.targetsCount:SetText(DisenchantView.TARGETS_LIVE_HINT)
  else
    local on = 0
    for _, x in ipairs(list) do if x.enabled then on = on + 1 end end
    local text = #shown == #list and string.format("%d rows, %d ticked", #list, on)
      or string.format("%d of %d rows", #shown, #list)
    self.targetsCount:SetText(text)
  end

  local t = self:current()
  if not t then
    self:dropFocus()
    self.editor:Hide()
    self.bandDetail:Hide()
    self.salvagerNote:Hide()
    for _, b in pairs(self.paneButtons) do b:Hide() end
    -- While sniping runs, the detail panel is the Next buy card (#462) until a target is selected.
    local engine = w.snipeEngine
    if engine and engine:hasSession() then return engine:showCard() end
    if engine then engine:hideCard() end
    w.detailTitle:SetText("")
    w.detailBody:SetText("Select a target to change it or see its materials.")
    return
  end
  if w.snipeEngine then w.snipeEngine:hideCard() end
  local row = self:rowFor(t.band)
  w.detailTitle:SetText(DisenchantView.targetName(t, row))
  w.detailBody:SetText("")
  local pane = self:pane()
  for id, b in pairs(self.paneButtons) do
    b:Show()
    ns.Window.markSelected(b, id == pane)
  end
  if pane == "materials" then
    self:dropFocus()
    self.editor:Hide()
    if row then
      local prices = self.addon.prices
      self:renderBandDetail(row, opts, key and prices and function(id) return prices:history(key, "i:" .. id) end)
    else
      self.bandDetail:Hide()
      self.salvagerNote:Hide()
    end
    return
  end
  self.bandDetail:Hide()
  self.salvagerNote:Hide()
  self.editor:Show()
  self:placeTypeBoxes(t.class)
  for id, c in pairs(self.typeBoxes) do c:SetChecked(t.types and t.types[id] == true) end
  local band = row and row.band
  self.bandText:SetText(band and string.format("Item level %s, usually required level %s", range(band.min, band.max),
    range(band.required.min, band.required.max, band.max)) or "")
  local percent = t.profit and t.profit.kind == "percent"
  if percent then
    self.percentButton:LockHighlight(); self.goldButton:UnlockHighlight()
  else
    self.goldButton:LockHighlight(); self.percentButton:UnlockHighlight()
  end
  -- Never rewrite the box while the player is typing in it.
  if not (self.profitInput.HasFocus and self.profitInput:HasFocus()) then
    self.profitInput:SetText(percent and tostring(t.profit.amount) or ns.Targets.profitText(t))
  end
  local worth, missing = DisenchantView.targetWorth(t, row)
  local max = ns.Targets.maxPrice(t, worth)
  self.worthText:SetText(worth and ("Worth " .. money(worth) .. " after the cut")
    or "No worth yet: press Scan materials.")
  self.maxText:SetText(max and money(max) or "-")
  local now = self:targetNow(t, row)
  self.nowText:SetText(DisenchantView.nowLine(now))
  local color = now.best and DisenchantView.NOW_COLORS[now.best.status]
  if color then self.nowText:SetTextColor(color[1], color[2], color[3]) else self.nowText:SetTextColor(1, 1, 1) end
  local note = self.message
  if not note and not next(t.types or {}) then note = "Pick at least one item type to snipe." end
  if not note and missing then note = "A material has no price yet, so this is too low. Press Scan materials." end
  if not note and max == 0 then note = "The profit is more than the item is worth, so nothing would be bought." end
  self.editorStatus:SetText(note or "Updates as material prices change.")
  self:renderBestTime(self:bestTime(t, row), max)
end

ns.DisenchantView = DisenchantView
return DisenchantView
