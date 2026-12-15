-- The Best time to sell chart (#503, mockup https://claude.ai/artifact/LSJsznA8tAqNMAyVKJrffd; clearer #513,
-- mockup https://claude.ai/artifact/6PVApXqtXCGnvV19cjM19T): the sniper's Best time to buy chart
-- (DisenchantView:buildBestTime) turned around for selling. A title, the profit rows, how now rates against the
-- best window, 24 hour bars with now marked and the best ones in gold, the whole market's best days (#534,
-- mockup https://claude.ai/artifact/EbRa8Q6sWU5fAHMXiM2X1V) and a caption. Hovering a bar shows its usual
-- lowest listing, about, and its sales against the best hours. Data from SellTimes.chart.
local _, ns = ...

local SellChart = {}
SellChart.__index = SellChart

SellChart.ROW = 16 -- a profit row's height (#513)
SellChart.HOUR_MAX = 42 -- the tallest hour bar
SellChart.BAR_COLOR = { 0.42, 0.35, 0.16 }
SellChart.BEST_COLOR = { 1, 0.82, 0 }
SellChart.NOW_COLOR = { 1, 1, 1 }
SellChart.DAY_NAMES = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
SellChart.GOOD_COLOR = { 0.24, 0.88, 0.29 } -- a best day (#534)
SellChart.AVOID_COLOR = { 1, 0.6, 0.18 } -- a day to avoid
SellChart.PLAIN_COLOR = { 0.62, 0.62, 0.62 }
SellChart.RATING_COLORS = { [0] = "|cff3ce04a", "|cff3ce04a", "|cffffd100", "|cffff8a3a" } -- the tooltip's

-- The verdict line (#513) for an Outlook.chartLine: the rating coloured, the window in gold. "" for nil.
function SellChart.verdictText(v)
  if not v then return "" end
  return (SellChart.RATING_COLORS[v.rating] or "") .. v.lead .. "|r" .. v.before .. "|cffffd100" .. v.window .. "|r"
    .. v.after
end

-- The hover lines for one bar: its usual lowest listing (about) and sales against the best hours.
function SellChart.barLines(bar, money)
  local lines = {}
  if bar.price then lines[#lines + 1] = "Lowest listing usually about " .. money(bar.price) .. " each." end
  if bar.sales then
    lines[#lines + 1] = bar.sales == 0 and "Sales about the same as in the best hours."
      or string.format("Sales %s%d%% against the best hours.", bar.sales > 0 and "+" or "", bar.sales)
  end
  if #lines == 0 then lines[1] = "No price or sales split for this time yet." end
  return lines
end

-- Builds the block on parent, top-left at (0, 0) of its own frame; place it with :frame():SetPoint.
function SellChart.new(env, parent, width)
  local self = setmetatable({ env = env }, SellChart)
  local block = env.CreateFrame("Frame", nil, parent)
  block:SetSize(width, 200)
  self.block = block
  local function text(font, justify)
    local t = block:CreateFontString(nil, "OVERLAY", font)
    t:SetJustifyH(justify or "LEFT")
    return t
  end
  self.rule = block:CreateTexture(nil, "ARTWORK")
  self.rule:SetColorTexture(0.2, 0.2, 0.2, 1)
  self.title = text("GameFontNormalSmall")
  self.title:SetText("Best time to sell")
  -- Profit now and if sold in the best hours, per unit, for items the snipe block doesn't cover (#513).
  self.rows = {}
  for i = 1, 2 do
    self.rows[i] = { left = text("GameFontHighlightSmall"), right = text("GameFontHighlightSmall", "RIGHT") }
  end
  self.line = text("GameFontHighlightSmall")
  if self.line.SetWordWrap then self.line:SetWordWrap(true) end
  -- Hovering the verdict says what it is based on (self.onVerdict gives the lines).
  self.lineHit = env.CreateFrame("Frame", nil, block)
  if self.lineHit.EnableMouse then self.lineHit:EnableMouse(true) end
  self.lineHit:SetScript("OnEnter", function(f)
    local tip, lines = env.GameTooltip, self.onVerdict and self.onVerdict()
    if not (tip and lines) then return end
    tip:SetOwner(f, "ANCHOR_RIGHT")
    tip:SetText("Best time to sell", 1, 1, 1)
    for _, l in ipairs(lines) do tip:AddLine(l, nil, nil, nil, true) end
    tip:Show()
  end)
  self.lineHit:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
  -- Now on the hour bars (#513): a white tick under the current hour, and "now" over it.
  self.nowTick = block:CreateTexture(nil, "OVERLAY")
  self.nowTick:SetColorTexture(SellChart.NOW_COLOR[1], SellChart.NOW_COLOR[2], SellChart.NOW_COLOR[3], 1)
  self.nowLabel = text("GameFontHighlightSmall", "CENTER")
  self.nowLabel:SetText("now")
  self.hourLabels = {}
  for i, label in ipairs({ "00", "06", "12", "18", "24" }) do
    self.hourLabels[i] = text("GameFontDisableSmall")
    self.hourLabels[i]:SetText(label)
  end
  local function bars(n, onEnter)
    local list = {}
    for i = 1, n do
      local tex = block:CreateTexture(nil, "ARTWORK")
      local hit = env.CreateFrame("Frame", nil, block)
      if hit.EnableMouse then hit:EnableMouse(true) end
      hit:SetScript("OnEnter", function(f) onEnter(f, i) end)
      hit:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
      list[i] = { tex = tex, hit = hit }
    end
    return list
  end
  self.hourBars = bars(24, function(f, i)
    self:showTip(f, string.format("%02d:00-%02d:00", i - 1, i % 24), i)
  end)
  -- The whole market's best days (#534): a sentence, then the week with each day's usual price difference.
  self.daySentence = text("GameFontHighlightSmall")
  if self.daySentence.SetWordWrap then self.daySentence:SetWordWrap(true) end
  self.dayLabels, self.dayPcts = {}, {}
  for d = 1, 7 do
    self.dayLabels[d] = text("GameFontNormalSmall", "CENTER")
    self.dayLabels[d]:SetText(SellChart.DAY_NAMES[d])
    self.dayPcts[d] = text("GameFontHighlightSmall", "CENTER")
  end
  self.caption = text("GameFontDisableSmall")
  if self.caption.SetWordWrap then self.caption:SetWordWrap(true) end
  self:setWidth(width)
  block:Hide()
  return self
end

function SellChart:frame() return self.block end

-- Lays the block out for a width, as the detail pane is dragged wider or narrower.
function SellChart:setWidth(W)
  self.width = W
  self.block:SetWidth(W)
  return self:layout()
end

-- Places everything top to bottom: the rows, the verdict (as tall as it wraps to), the hour bars, the days and
-- the caption. Returns the block's height.
function SellChart:layout()
  local W, block = self.width, self.block
  local function place(f, x, y, w)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", block, "TOPLEFT", x, y)
    if w then f:SetWidth(w) end
  end
  local function height(f) return math.max(15, tonumber(f:GetStringHeight()) or 0) end
  self.rule:ClearAllPoints()
  self.rule:SetPoint("TOPLEFT", block, "TOPLEFT", 0, 0)
  self.rule:SetSize(W, 1)
  place(self.title, 0, -8, W)
  local y = -24
  for _, r in ipairs(self.rows) do
    r.right:ClearAllPoints()
    r.right:SetPoint("TOPRIGHT", block, "TOPLEFT", W, y)
    r.left:ClearAllPoints()
    r.left:SetPoint("TOPLEFT", block, "TOPLEFT", 0, y)
    r.left:SetPoint("TOPRIGHT", r.right, "TOPLEFT", -6, 0) -- a long label shortens instead of running into it
    if (r.left:GetText() or "") ~= "" then y = y - SellChart.ROW end
  end
  place(self.line, 0, y, W)
  local lineH = height(self.line)
  self.lineHit:ClearAllPoints()
  self.lineHit:SetPoint("TOPLEFT", block, "TOPLEFT", 0, y)
  self.lineHit:SetSize(W, lineH)
  y = y - lineH - 6
  -- "now" over the hour bars, then the bars on a line HOUR_MAX under it.
  local labelY = y
  local base = y - 12 - SellChart.HOUR_MAX
  local barW = (W - 23 * 2) / 24
  self.barW = barW
  for h, b in ipairs(self.hourBars) do
    b.tex:ClearAllPoints()
    b.tex:SetPoint("BOTTOMLEFT", block, "TOPLEFT", (h - 1) * (barW + 2), base)
    b.tex:SetWidth(barW)
    -- The hover area is the bar's whole column, so a short bar is as easy to point at as a tall one.
    b.hit:ClearAllPoints()
    b.hit:SetPoint("BOTTOMLEFT", block, "TOPLEFT", (h - 1) * (barW + 2), base)
    b.hit:SetSize(barW + 2, SellChart.HOUR_MAX)
  end
  local nowX = (self.nowHour or 0) * (barW + 2)
  self.nowTick:ClearAllPoints()
  self.nowTick:SetPoint("TOPLEFT", block, "TOPLEFT", nowX, base - 1)
  self.nowTick:SetSize(math.max(2, barW), 2)
  place(self.nowLabel, math.max(0, math.min(W - 30, nowX + barW / 2 - 15)), labelY, 30)
  for i, l in ipairs(self.hourLabels) do
    place(l, math.min((i - 1) * 6 * (barW + 2), W - 20), base - 4, 20)
  end
  y = base - 20
  if self.hasDays then
    place(self.daySentence, 0, y, W)
    y = y - height(self.daySentence) - 4
    local dayW = W / 7
    for d = 1, 7 do
      place(self.dayLabels[d], (d - 1) * dayW, y, dayW)
      place(self.dayPcts[d], (d - 1) * dayW, y - 13, dayW)
    end
    y = y - 32
  end
  place(self.caption, 0, y, W)
  -- As tall as the caption wraps to, so its last line is never past the scroll area's end.
  local total = -y + height(self.caption) + 4
  block:SetHeight(total)
  return total
end

function SellChart:showTip(f, title, i)
  local tip, c = self.env.GameTooltip, self.chart
  if not (tip and c) then return end
  tip:SetOwner(f, "ANCHOR_RIGHT")
  tip:SetText(title, 1, 1, 1)
  for _, l in ipairs(SellChart.barLines(c.hours[i], ns.Money.format)) do tip:AddLine(l, nil, nil, nil, true) end
  tip:Show()
end

-- Shows chart (SellTimes.chart) with days of data, or hides the block for nil. extra = { verdict =
-- Outlook.chartLine, rows = { { label, amount }, ... } (at most 2) }. Returns the height it takes. Only items
-- without a suffix get a chart: SellTimes.lua is per item ID.
function SellChart:render(chart, days, extra)
  self.chart = chart
  self.block:SetShown(chart ~= nil)
  if not chart then return 0 end
  extra = extra or {}
  self.line:SetText(extra.verdict and SellChart.verdictText(extra.verdict)
    or ("Best |cffffd100" .. chart.window .. "|r"))
  for i, r in ipairs(self.rows) do
    local row = extra.rows and extra.rows[i]
    r.left:SetText(row and row.label or "")
    r.right:SetText(row and row.amount or "")
    r.left:SetShown(row ~= nil)
    r.right:SetShown(row ~= nil)
  end
  local function paint(tex, on)
    local col = on and SellChart.BEST_COLOR or SellChart.BAR_COLOR
    tex:SetColorTexture(col[1], col[2], col[3], 1)
  end
  local function heights(list, bars, max, best)
    local top = 0
    for _, b in ipairs(list) do top = math.max(top, b.score) end
    for i, b in ipairs(list) do
      bars[i].tex:SetHeight(math.max(1, top > 0 and math.floor(max * b.score / top + 0.5) or 1))
      paint(bars[i].tex, best(i))
    end
  end
  heights(chart.hours, self.hourBars, SellChart.HOUR_MAX, function(h) return (h - 1 - chart.best) % 24 < 3 end)
  self.nowHour = chart.nowHour
  self.nowTick:SetShown(chart.nowHour ~= nil)
  self.nowLabel:SetShown(chart.nowHour ~= nil)
  -- The whole market's best days (#534), or nothing without them.
  local week = chart.weekdays
  self.hasDays = week ~= nil
  self.daySentence:SetShown(self.hasDays)
  for d = 1, 7 do
    self.dayLabels[d]:SetShown(self.hasDays)
    self.dayPcts[d]:SetShown(self.hasDays)
  end
  if week then
    self.daySentence:SetText(week.sentence)
    local role = {}
    for _, d in ipairs(week.best or {}) do role[d] = SellChart.GOOD_COLOR end
    for _, d in ipairs(week.avoid or {}) do role[d] = SellChart.AVOID_COLOR end
    for d = 1, 7 do
      local col = role[d] or SellChart.PLAIN_COLOR
      local p = math.floor(week.pct[d] + 0.5)
      self.dayLabels[d]:SetTextColor(col[1], col[2], col[3])
      self.dayPcts[d]:SetTextColor(col[1], col[2], col[3])
      self.dayPcts[d]:SetText((p > 0 and "+" or "") .. p .. "%")
    end
  end
  local function last(n) return n and (", last " .. (n == 1 and "day" or (n .. " days"))) or "" end
  self.caption:SetText("Hours: this item, your local time" .. last(days) .. "."
    .. (week and (" Days: the whole auction house, Oslo days" .. last(week.days) .. ".") or "")
    .. " Hover a bar for its usual price.")
  return self:layout()
end

ns.SellChart = SellChart
return SellChart
