-- The Disenchant view, in tabs. Values (issue #45): what one green of each item level band is worth
-- disenchanted on this market, after the auction house cut, worked out live from the materials' market
-- values; it replaces the spreadsheet step of disenchant sniping. Targets (#47): the greens to buy and
-- the most to pay for each. Snipe (#12) comes next. The rules live in Core/Disenchant.lua and
-- Core/Targets.lua; this file only draws them. Layout follows the mockup linked from #47. Price history
-- (#106): Values marks what the last scan changed in green or red, and the band detail charts a band's
-- daily value with its trend (Core/ValueHistory.lua).
local _, ns = ...
ns = ns or {}

local DisenchantView = {}
DisenchantView.__index = DisenchantView

DisenchantView.TABS = { { "values", "Values" }, { "targets", "Targets" }, { "snipe", "Snipe" },
  { "results", "Results" } }
-- Laid out to fit beside the scroll bar (518 px): the names keep their room, the money columns give it up.
-- The target name already says its item types ("Armor, ilvl 26-30"), so the list has no column for them.
-- Cheapest and Profit now are the target's best listing right now (#246). Target profit, the profit the
-- target asks for, sits right beside Profit now so the two compare at a glance (#283).
DisenchantView.TARGET_COLUMNS = {
  { "", 4, 18 }, { "Target", 26, 140, "LEFT" }, { "Worth", 168, 64 }, { "Max price", 234, 68 },
  { "Cheapest", 304, 68 }, { "Target profit", 374, 68 }, { "Profit now", 444, 70 },
}
-- Profit now's colour and row tint per Targets.best status: green the sniper buys it, yellow some profit
-- but less than the target asks, red a loss.
DisenchantView.NOW_COLORS = { buy = { 0.12, 1, 0 }, short = { 1, 0.8, 0.2 }, loss = { 1, 0.29, 0.23 } }
DisenchantView.NOW_TINT = 0.12
DisenchantView.INFO_RETRIES = 10 -- re-draws, a second apart, while item details for Profit now load
local TAB_HEIGHT = 28 -- the tab row above each tab's own panel

-- Bands are item level, which is all a green's disenchant depends on; the band detail names the usual
-- required level (#283).
DisenchantView.COLUMNS = {
  { "Item level", 4, 90 }, { "Armor", 100, 155 }, { "Weapon", 260, 155 }, { "Oldest price", 420, 115 },
}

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
-- mats, oldest }. priceOf(materialID) gives a market value or nil; dayOf(materialID), if given, the last day a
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

-- Money for the narrowest columns: as Money.short, and without copper from 10s up ("12s").
function DisenchantView.tightMoney(copper)
  if copper >= 1000 and copper < 10000 then return math.floor(copper / 100) .. "s" end
  return ns.Money.short(copper)
end

-- Money for a change in the materials table (#366): copper under a silver ("38c"), else only its largest
-- coin, rounded down ("9s", "1g"), so a change never spills into the Adds column before it.
function DisenchantView.tinyMoney(copper)
  if copper >= 10000 then return math.floor(copper / 10000) .. "g" end
  if copper >= 100 then return math.floor(copper / 100) .. "s" end
  return ns.Money.format(copper)
end

-- A change in green (+) or red (-), like "|cff1eff00+38c|r"; nil without one. short: Money.short;
-- "tiny": DisenchantView.tinyMoney.
function DisenchantView.changeText(delta, short)
  if not delta or delta == 0 then return nil end
  local money = short == "tiny" and DisenchantView.tinyMoney or short and ns.Money.short or ns.Money.format
  if delta > 0 then return DisenchantView.UP .. "+" .. money(delta) .. "|r" end
  return DisenchantView.DOWN .. "-" .. money(-delta) .. "|r"
end

-- A value cell: the value after the cut, marked * when some material had no price, or - with none, then
-- what the last scan changed.
function DisenchantView.cellText(class)
  if not class.net then return "-" end
  local change = DisenchantView.changeText(class.change, true)
  return ns.Money.format(class.net) .. ((class.missing or 0) > 0 and " *" or "") .. (change and (" " .. change) or "")
end

DisenchantView.CLASSES = { { "armor", "Armor", "What armor gives" }, { "weapon", "Weapons", "What weapons give" } }
DisenchantView.MATERIAL_LINES = 3 -- a green gives at most three materials
DisenchantView.DETAIL_WIDTH = 276 -- the band detail, across the detail panel
DisenchantView.CHART_DAYS = { 7, 30 }

-- A material's chance as the player reads it: "75%", "2.5%".
function DisenchantView.chanceText(chance)
  return (string.format("%.1f", chance * 100):gsub("%.0$", "")) .. "%"
end

-- The band detail for one class ({ value, net, breakdown, missing } from rows): the big after-cut value,
-- the value before the cut, and one line per material with its share of the value (0 to 1).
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
      adds = y.value and DisenchantView.tightMoney(y.value) or "none",
      change = DisenchantView.changeText(y.change, "tiny") or (y.change == 0 and "same" or ""),
      share = (y.value and class.value and class.value > 0) and math.min(1, y.value / class.value) or 0 }
  end
  return out
end

-- What a target's items are worth after the cut, from its band's row: the lower of its classes' values
-- (armor and weapons differ), and whether a material price was missing.
function DisenchantView.targetWorth(target, row)
  if not row then return nil, false end
  local worth, missing
  for class in pairs(ns.Targets.classes(target)) do
    local v = row[class]
    if v.net and (not worth or v.net < worth) then worth = v.net end
    if (v.missing or 0) > 0 then missing = true end
  end
  return worth, missing == true
end

-- A target's name: its types and its item level band, like "Armor, ilvl 26-30" (#283). The band is item
-- level; the usual required level is in the row's tooltip and the band drop-down.
function DisenchantView.targetName(target, row)
  local band = row and row.band
  if not band then return ns.Targets.typesText(target) end
  return ns.Targets.typesText(target) .. ", ilvl " .. range(band.min, band.max)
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

-- Saves the materials' market values on a market now, when a materials scan or full scan has finished.
-- kind: "full" or "materials", which the status line names (#143).
function DisenchantView.snapshot(addon, key, now, kind)
  if not (key and addon and addon.prices) then return end
  local prices = addon.prices
  ns.ValueHistory.record(snapshots(addon, true), key, now, function(id)
    return (prices:marketValue(key, "i:" .. id, now))
  end, ns.Disenchant.MATERIALS, kind)
end

-- The snapshot the shown changes are measured against, or nil.
function DisenchantView.baseline(addon, key)
  return ns.ValueHistory.baseline(snapshots(addon), key)
end

-- The snapshot the shown prices come from, or nil.
function DisenchantView.latest(addon, key)
  return ns.ValueHistory.latest(snapshots(addon), key)
end

function DisenchantView.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, tab = "values" }, DisenchantView)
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

  self.tabButtons = {}
  for i, tab in ipairs(DisenchantView.TABS) do
    local b = ns.Window.entryButton(env, panel, 90)
    b:SetPoint("TOPLEFT", panel, "TOPLEFT", (i - 1) * 94, 0)
    b:SetText(tab[2])
    b:SetScript("OnClick", function() self:selectTab(tab[1]) end)
    self.tabButtons[tab[1]] = b
  end

  local salvager = env.CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
  salvager:SetSize(24, 24)
  salvager:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -112, 2)
  salvager:SetScript("OnClick", function(b) self:setSalvager(b:GetChecked() and true or false) end)
  ns.Window.tooltip(env, salvager, "Arcane Salvager",
    "Count the Arcane Salvager's 50% chance of one extra dust or essence per disenchant.")
  -- The template's own label, so clicking the words toggles it too; a plain one if the template has none.
  local label = salvager.Text
  if not label then
    label = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", salvager, "RIGHT", 2, 0)
  end
  label:SetText("Arcane Salvager")
  if salvager.SetHitRectInsets then salvager:SetHitRectInsets(0, -84, 0, 0) end
  self.salvagerButton, self.salvagerLabel = salvager, label

  self:buildValues(subPanel(env, panel, width, height), width)
  self:buildTargets(subPanel(env, panel, width, height), width)
  self.snipe = ns.SnipeView.new(self)
  self.snipePanel = subPanel(env, panel, width, height)
  self.snipe:build(self.snipePanel, width)
  self:buildEditors()
  -- What each target really earned (#258), built after the editors so its detail box sits with theirs.
  self.results = ns.ResultsView.new(self)
  self.resultsPanel = subPanel(env, panel, width, height)
  self.results:build(self.resultsPanel, width)
  return panel
end

function DisenchantView:buildValues(p, width)
  local env = self.env
  self.valuesPanel = p
  local mats = env.CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  mats:SetSize(120, 22)
  mats:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)
  mats:SetText("Scan materials")
  mats:SetScript("OnClick", function() self.window:scanMaterials() end)
  ns.Window.tooltip(env, mats, "Scan materials",
    "Look up the 24 disenchant materials only. A full scan updates these values too; this is for fresh "
      .. "prices between full scans, which the auction house allows once every 15 minutes.")
  self.materialsButton = mats

  local status = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("LEFT", mats, "RIGHT", 10, 0)
  status:SetPoint("RIGHT", p, "RIGHT", 0, 0)
  status:SetJustifyH("LEFT")
  if status.SetMaxLines then status:SetMaxLines(2) end -- clear of the column headers below
  self.status = status
  self.loading = ns.Loading.attach(env, p, status, { "LEFT", mats, "RIGHT", 10, 0 })

  self.rows = self.window:buildRows(p, DisenchantView.COLUMNS, function(index) self:selectRow(index) end)

  local note = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("TOPLEFT", p, "TOPLEFT", 4, -32 - (#ns.Disenchant.greenBands() + 1) * 18 - 8)
  note:SetWidth(width - 8)
  note:SetJustifyH("LEFT")
  note:SetText("One green's value disenchanted, after the 5% cut, by item level. * A material has no "
    .. "price yet.")
  self.note = note
end

DisenchantView.TARGETS_HINT = "Greens to buy for disenchanting. A target's max price is what its band is "
  .. "worth after the cut, minus its target profit."
-- While sniping runs, ticking a target or changing a ticked one changes what the sniper buys at once (#206).
-- Shown on its own line under New target (#212).
DisenchantView.TARGETS_LIVE_HINT = "|cffffd100Sniping is running.|r Ticking a target, or changing a ticked "
  .. "one, takes effect right away."

DisenchantView.LIVE_ROOM = 16 -- how far the target list moves down for the "Sniping is running" line
DisenchantView.TARGET_ROWS = 19 -- one row fewer than other lists, so the moved list clears Start sniping

function DisenchantView:buildTargets(p, width)
  local env = self.env
  self.targetsPanel = p
  local new = env.CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  new:SetSize(100, 22)
  new:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)
  new:SetText("New target")
  new:SetScript("OnClick", function() self:newTarget(self.selected or 26) end)
  ns.Window.tooltip(env, new, "New target", "Add a target for green armor, in the band selected on Values "
    .. "(item level 26-30 if none). Change its item types, band and profit on the right.")
  self.newButton = new
  local hint = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hint:SetPoint("LEFT", new, "RIGHT", 10, 0)
  hint:SetPoint("RIGHT", p, "RIGHT", 0, 0)
  hint:SetJustifyH("LEFT")
  if hint.SetMaxLines then hint:SetMaxLines(2) end
  hint:SetText(DisenchantView.TARGETS_HINT)
  self.targetsHint = hint
  local live = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  live:SetPoint("TOPLEFT", new, "BOTTOMLEFT", 2, -5)
  live:SetPoint("RIGHT", p, "RIGHT", 0, 0)
  live:SetJustifyH("LEFT")
  if live.SetMaxLines then live:SetMaxLines(1) end
  live:SetText(DisenchantView.TARGETS_LIVE_HINT)
  live:Hide()
  self.targetsLive = live

  -- The list sits a line lower than on the other tabs, to leave room for the line above (#212).
  local list = env.CreateFrame("Frame", nil, p)
  list:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -DisenchantView.LIVE_ROOM)
  list:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
  self.targetOffset = 0
  self.targetRows = self.window:buildRows(list, DisenchantView.TARGET_COLUMNS,
    function(index) self:selectTarget(index + self.targetOffset) end,
    function(offset) self.targetOffset = offset; self:render() end, nil, DisenchantView.TARGET_ROWS)
  p:EnableMouseWheel(true)
  p:SetScript("OnMouseWheel", function(_, delta) self.targetOffset = self.targetOffset - delta * 3; self:render() end)
  for r, cells in ipairs(self.targetRows) do
    local box = env.CreateFrame("CheckButton", nil, cells.button, "UICheckButtonTemplate")
    box:SetSize(18, 18)
    box:SetPoint("LEFT", cells.button, "LEFT", 2, 0)
    box:SetScript("OnClick", function(b) self:setEnabled(r + self.targetOffset, b:GetChecked()) end)
    ns.Window.tooltip(env, box, "Snipe this target", "Tick to snipe this target, untick to keep it without "
      .. "sniping it. While sniping runs, this takes effect right away.")
    cells.check = box
    local tint = cells.button:CreateTexture(nil, "BACKGROUND")
    tint:SetAllPoints(cells.button)
    tint:SetColorTexture(1, 1, 1, 0)
    tint:Hide()
    cells.tint = tint
    cells.button:SetScript("OnEnter", function(b) self:showNowTip(b, r + self.targetOffset) end)
    cells.button:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
  end
  local start = env.CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  start:SetSize(width, 26)
  start:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 0, 0)
  start:SetScript("OnClick", function()
    self:selectTab("snipe")
    if not self.snipe.running then self.snipe:start() end
  end)
  self.startButton = start
  self.targetsEmpty = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.targetsEmpty:SetPoint("TOPLEFT", p, "TOPLEFT", 4, -56 - DisenchantView.LIVE_ROOM)
  self.targetsEmpty:SetWidth(width - 8)
  self.targetsEmpty:SetJustifyH("LEFT")
  self.targetsEmpty:SetText("No targets yet. Press New target, or pick a band on Values and make one from it.")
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

-- The Values tab's band detail (#52): both classes' after-cut values side by side, a chart of the chosen
-- class's daily value with its trend (#106), and its materials as a table with a bar for each one's share.
function DisenchantView:buildBandDetail()
  local env, w = self.env, self.window
  local W = DisenchantView.DETAIL_WIDTH
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailLayer, "TOPLEFT", 12, -30)
  box:SetSize(W, 330)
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
  -- Widths from the client's small font (#115, #366): { header, x, width, justify }. A right-aligned value
  -- wider than its column spills left into the one before, so each column keeps a gap of at least 6 px
  -- for its header ("Chance" 39, "Count" 33, "Adds" 28, "Change" 29) and its widest value ("2.5%" 26,
  -- "2-5" 16, "9s 99c" 40, "-99s" 26). Names are shortened ("Lg. Glimmering Shard"); the name may run
  -- under Chance's empty left part. Adds drops copper from 10s up; Change shows only its largest coin.
  local cols = { { "Material", 0, 120, "LEFT" }, { "Chance", 110, 40, "RIGHT" }, { "Count", 150, 40, "RIGHT" },
    { "Adds", 190, 46, "RIGHT" }, { "Change", 236, 40, "RIGHT" } }
  for _, col in ipairs(cols) do text(box, "GameFontDisableSmall", col[2], top, col[3], col[4]):SetText(col[1]) end
  self.materialLines = {}
  for i = 1, DisenchantView.MATERIAL_LINES do
    local y = top - i * 20
    local line = {}
    for c, col in ipairs(cols) do line[c] = text(box, "GameFontHighlightSmall", col[2], y, col[3], col[4]) end
    local track = box:CreateTexture(nil, "ARTWORK")
    track:SetColorTexture(0, 0, 0, 0.5)
    track:SetPoint("TOPLEFT", box, "TOPLEFT", 0, y - 13)
    track:SetSize(W, 3)
    local fill = box:CreateTexture(nil, "OVERLAY")
    fill:SetColorTexture(0.79, 0.64, 0.23, 1)
    fill:SetPoint("TOPLEFT", track, "TOPLEFT", 0, 0)
    fill:SetSize(1, 3)
    line.track, line.fill = track, fill
    self.materialLines[i] = line
  end
  self.materialsNote = text(box, "GameFontDisableSmall", 0, top - (DisenchantView.MATERIAL_LINES + 1) * 20 + 4, W)
  if self.materialsNote.SetWordWrap then self.materialsNote:SetWordWrap(true) end
  self.salvagerNote = w.detailLayer:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.salvagerNote:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 42)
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
        line[1]:SetText(m and m.name or "")
        line[2]:SetText(m and m.chance or "")
        line[3]:SetText(m and m.count or "")
        line[4]:SetText(m and m.adds or "")
        line[5]:SetText(m and m.change or "")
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

-- Controls on the detail panel: the Values tab's "make a target" button and the target editor.
function DisenchantView:buildEditors()
  local env, w = self.env, self.window
  local make = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  make:SetSize(DisenchantView.DETAIL_WIDTH, 22)
  make:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  make:SetText("Make a target")
  ns.Window.tooltip(env, make, "Make a target", "Add a target for the greens shown above (armor or weapons) "
    .. "in this band, then change it on Targets.")
  make:SetScript("OnClick", function()
    if self.selected then self:newTarget(self.selected, self.detailClass) end
  end)
  make:Hide()
  self.makeButton = make
  self:buildBandDetail()

  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  -- Under the title, which can take two lines.
  box:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  box:SetSize(196, 360)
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
  self.typeBoxes = {}
  for i, t in ipairs(ns.Targets.TYPES) do
    local c = env.CreateFrame("CheckButton", nil, box, "UICheckButtonTemplate")
    c:SetSize(20, 20)
    c:SetPoint("TOPLEFT", box, "TOPLEFT", ((i - 1) % 2) * 98, -14 - math.floor((i - 1) / 2) * 20)
    local text = c.Text
    if not text then
      text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      text:SetPoint("LEFT", c, "RIGHT", 1, 0)
    end
    text:SetText(t.label)
    if c.SetHitRectInsets then c:SetHitRectInsets(0, -70, 0, 0) end
    c:SetScript("OnClick", function(b) self:setType(t.id, b:GetChecked()) end)
    self.typeBoxes[t.id] = c
  end

  label("Level band", -122)
  self.bandDrop = ns.Dropdown.radio(env, box, { width = 196, height = 20, options = DisenchantView.bandOptions,
    get = function()
      local t = self:current()
      return t and t.band
    end,
    set = function(min) self:setBand(min) end, empty = "-", title = "Level band",
    tip = "The item level of the greens this target snipes, and the required level they usually have." })
  self.bandDrop:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -139)

  label("Target profit", -168)
  local profit = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
  profit:SetSize(70, 20)
  profit:SetPoint("TOPLEFT", box, "TOPLEFT", 6, -184)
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
  self.goldButton = button("Gold", 50, -184, 84, function() self:setProfitKind("gold") end)
  self.percentButton = button("%", 40, -184, 136, function() self:setProfitKind("percent") end)
  ns.Window.tooltip(env, self.percentButton, "Profit as a percent",
    "The share of what the item is worth disenchanted that you want to keep.")

  self.worthText = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  self.worthText:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -214)
  self.worthText:SetWidth(196)
  self.worthText:SetJustifyH("LEFT")
  label("Most it buys at", -240)
  self.maxText = box:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  self.maxText:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -256)
  -- The best listing right now and its profit (#246), in Profit now's colour.
  self.nowText = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  self.nowText:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -278)
  self.nowText:SetWidth(196)
  self.nowText:SetJustifyH("LEFT")
  self.editorStatus = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.editorStatus:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -294)
  self.editorStatus:SetWidth(196)
  self.editorStatus:SetJustifyH("LEFT")
  self.deleteButton = button("Delete target", 110, -336, 0, function() self:deleteTarget() end)
end

-- The saved targets.
function DisenchantView:targets()
  local addon = self.addon
  addon.disenchant = addon.disenchant or {}
  addon.disenchant.targets = addon.disenchant.targets or {}
  return ns.Targets.new(addon.disenchant.targets)
end

-- Ends typing in the profit box (saving it for its target) before the selection moves on.
function DisenchantView:dropFocus()
  local box = self.profitInput
  if box and box.HasFocus and box:HasFocus() then box:ClearFocus() end
end

function DisenchantView:hideEditors()
  self:dropFocus()
  if self.snipe then self.snipe:hide() end
  if self.editor then self.editor:Hide() end
  if self.makeButton then self.makeButton:Hide() end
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

function DisenchantView:selectRow(index)
  local row = self.list and self.list[index]
  if not row then return end
  self.selected = row.band.min
  self:render()
end

function DisenchantView:selectTarget(index)
  self:dropFocus()
  if not self:targets():list()[index] then return end
  self.target, self.message = index, nil
  self:render()
end

function DisenchantView:current()
  return self.target and self:targets():list()[self.target]
end

-- class: "weapon" for a target of the three weapon types, else the four armor types.
function DisenchantView:newTarget(band, class)
  self:dropFocus()
  local target, index = self:targets():add(band)
  if class == "weapon" then
    target.types = {}
    for _, t in ipairs(ns.Targets.TYPES) do if t.class == "weapon" then target.types[t.id] = true end end
  end
  self.tab, self.target, self.message = "targets", index, nil
  self:render()
end

function DisenchantView:deleteTarget()
  self:dropFocus()
  if not self:current() then return end
  self:targets():remove(self.target)
  self.target = nil
  self:render()
end

function DisenchantView:setEnabled(index, on)
  local t = self:targets():list()[index]
  if t then t.enabled = on and true or false end
  self:render()
end

function DisenchantView:setType(id, on)
  local t = self:current()
  if not t then return end
  t.types = t.types or {}
  t.types[id] = on and true or nil
  self.message = nil
  self:render()
end

-- The level band drop-down's entries: { band.min, "ilvl 26-30 (req. 21-25)" } per green band.
function DisenchantView.bandOptions()
  local out = {}
  for _, band in ipairs(ns.Disenchant.greenBands()) do
    out[#out + 1] = { band.min, string.format("ilvl %s (req. %s)", range(band.min, band.max),
      range(band.required.min, band.required.max, band.max)) }
  end
  return out
end

function DisenchantView:setBand(min)
  local t = self:current()
  if not t then return end
  t.band = min
  self.message = nil
  self:render()
end

-- A band's row priced for buying (targetList), for targets and the sniper.
function DisenchantView:rowFor(band)
  for _, row in ipairs(self.targetList or self.list or {}) do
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
  local priceOf = function(id)
    return key and prices and (prices:marketValue(key, "i:" .. id, now))
  end
  local dayOf = function(id)
    local history = key and prices and prices:history(key, "i:" .. id) or {}
    return history[#history] and history[#history].day
  end
  local base = DisenchantView.baseline(addon, key)
  self.list = DisenchantView.rows(priceOf, opts, dayOf, base and ns.ValueHistory.priceLookup(base))
  -- Targets and the sniper pay by the lower of market value and the latest scan's cheapest (#250); Values
  -- keeps showing market value.
  local currentOf = key and prices and prices.current and function(id) return prices:current(key, "i:" .. id) end
  self.targetList = DisenchantView.rows(ns.Disenchant.buyPriceOf(priceOf, currentOf, now), opts)
  -- A target deleted or edited while sniping takes its finds with it at once (#206).
  if self.snipe and self.snipe.running then self.snipe:prune() end
  self.base = base
  self.newest = DisenchantView.latest(addon, key)
  self.now = now
  self.today = ns.MarketValue.day(now)
  self.salvagerButton:SetChecked(opts.salvager)
  for id, b in pairs(self.tabButtons) do ns.Window.markSelected(b, id == self.tab) end
  self.valuesPanel:SetShown(self.tab == "values")
  self.targetsPanel:SetShown(self.tab == "targets")
  self.snipePanel:SetShown(self.tab == "snipe")
  if self.tab ~= "snipe" then self.snipe:hide() end
  self.resultsPanel:SetShown(self.tab == "results")
  if self.tab ~= "results" then self.results:hide() end
  -- Only hidden when it goes away: hiding the editor would take focus from the profit box.
  if self.tab ~= "targets" then self.editor:Hide() end
  if self.tab ~= "values" then
    self.makeButton:Hide()
    self.bandDetail:Hide()
    self.salvagerNote:Hide()
  end
  if self.tab == "targets" then
    self:renderTargets()
  elseif self.tab == "snipe" then
    self.snipe:render()
  elseif self.tab == "results" then
    self.results:render()
  else
    self:renderValues(key, opts)
  end
end

function DisenchantView:renderValues(key, opts)
  local addon, w = self.addon, self.window
  local scanning = (addon.auctionAPI and addon.auctionAPI.pending) or w.materialScan
  if scanning then self.materialsButton:Disable() else self.materialsButton:Enable() end
  w:showProgress(self.loading)
  -- One short line (#143, #197): which scan the prices come from and what the green and red compare with.
  -- A materials scan's own message shows while it runs, and after it only when something failed or it
  -- found nothing; then the line still names the scan the prices come from.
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

  local chosen
  for r, cells in ipairs(self.rows) do
    local row = self.list[r]
    if row then
      cells[1]:SetText(range(row.band.min, row.band.max))
      cells[2]:SetText(DisenchantView.cellText(row.armor))
      cells[3]:SetText(DisenchantView.cellText(row.weapon))
      cells[4]:SetText(DisenchantView.ageText(row, self.today))
      cells.button:Show()
      if row.band.min == self.selected then chosen = row end
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(row ~= nil and row.band.min == self.selected)
  end
  if chosen then
    w.detailTitle:SetText(string.format("Greens of item level %s", range(chosen.band.min, chosen.band.max)))
    w.detailBody:SetText("")
    local prices = addon.prices
    self:renderBandDetail(chosen, opts, key and prices and function(id) return prices:history(key, "i:" .. id) end)
    self.makeButton:Show()
  else
    w.detailTitle:SetText("")
    w.detailBody:SetText("Select a band to see what each material adds.")
    self.bandDetail:Hide()
    self.salvagerNote:Hide()
  end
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
  tip:SetText("Profit now", 1, 1, 1)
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

function DisenchantView:renderTargets()
  local w = self.window
  local list = self:targets():list()
  self.nowCache, self.scanCache = {}, nil
  if self.target and not list[self.target] then self.target = nil end
  local money = ns.Money.format
  self.targetOffset = math.max(0, math.min(self.targetOffset, #list - #self.targetRows))
  ns.Window.syncScrollBar(self.targetRows.scrollBar, self.targetOffset, #list)
  for r, cells in ipairs(self.targetRows) do
    local index = r + self.targetOffset
    local t = list[index]
    if t then
      local row = self:rowFor(t.band)
      local worth, missing = DisenchantView.targetWorth(t, row)
      local max = ns.Targets.maxPrice(t, worth)
      local now = self:targetNow(t, row)
      cells[2]:SetText(DisenchantView.targetName(t, row))
      cells[3]:SetText(worth and (money(worth) .. (missing and " *" or "")) or "-")
      cells[4]:SetText(max and money(max) or "-")
      cells[5]:SetText(now.best and money(now.best.price) or "-")
      cells[6]:SetText(DisenchantView.targetProfitText(t, worth))
      cells[7]:SetText(DisenchantView.nowText(now))
      local color = now.best and DisenchantView.NOW_COLORS[now.best.status]
      if color then cells[7]:SetTextColor(color[1], color[2], color[3]) else cells[7]:SetTextColor(0.62, 0.62, 0.62) end
      local tint = now.best and now.best.status ~= "loss" and color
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
  self.targetsEmpty:SetShown(#list == 0)
  local ticked = #self.snipe:runnable()
  self.targetsLive:SetShown(self.snipe.running and true or false)
  if self.snipe.running then
    self.startButton:SetText("Sniping: show it")
  else
    self.startButton:SetText(ticked > 0 and string.format("Start sniping %d target%s", ticked,
      ticked == 1 and "" or "s") or "Tick a target to snipe it")
  end
  if ticked > 0 or self.snipe.running then self.startButton:Enable() else self.startButton:Disable() end

  local t = self:current()
  if not t then
    self.bandDrop:CloseMenu()
    self.editor:Hide()
    w.detailTitle:SetText("")
    w.detailBody:SetText(#list > 0 and "Select a target to change it." or "")
    return
  end
  local row = self:rowFor(t.band)
  w.detailTitle:SetText(DisenchantView.targetName(t, row))
  w.detailBody:SetText("")
  self.editor:Show()
  for id, c in pairs(self.typeBoxes) do c:SetChecked(t.types and t.types[id] == true) end
  self.bandDrop.refresh()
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
    or "No worth yet: scan materials on Values.")
  self.maxText:SetText(max and money(max) or "-")
  local now = self:targetNow(t, row)
  self.nowText:SetText(DisenchantView.nowLine(now))
  local color = now.best and DisenchantView.NOW_COLORS[now.best.status]
  if color then self.nowText:SetTextColor(color[1], color[2], color[3]) else self.nowText:SetTextColor(1, 1, 1) end
  local note = self.message
  if not note and not next(ns.Targets.classes(t)) then note = "Pick at least one item type to snipe." end
  if not note and missing then note = "A material has no price yet, so this is too low. Scan materials on Values." end
  if not note and max == 0 then note = "The profit is more than the item is worth, so nothing would be bought." end
  self.editorStatus:SetText(note or "Updates as material prices change.")
end

ns.DisenchantView = DisenchantView
return DisenchantView
