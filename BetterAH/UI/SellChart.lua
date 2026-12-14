-- The Best time to sell chart (#503, mockup https://claude.ai/artifact/LSJsznA8tAqNMAyVKJrffd): the sniper's
-- Best time to buy chart (DisenchantView:buildBestTime) turned around for selling. A title, the best window and
-- day, 24 hour bars and 7 weekday bars with the best ones in gold, and a caption. Hovering a bar shows its usual
-- lowest listing, about, and its sales against the best hours. Data from SellTimes.chart.
local _, ns = ...

local SellChart = {}
SellChart.__index = SellChart

SellChart.HEIGHT = 196 -- the block's height, caption included (two lines at the narrowest pane)
SellChart.HOUR_TOP, SellChart.HOUR_MAX = -80, 42 -- the hour bars' bottom line and tallest bar
SellChart.DAY_TOP, SellChart.DAY_MAX = -130, 30
SellChart.BAR_COLOR = { 0.42, 0.35, 0.16 }
SellChart.BEST_COLOR = { 1, 0.82, 0 }
SellChart.DAY_NAMES = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
SellChart.FULL_DAYS = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }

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
  block:SetSize(width, SellChart.HEIGHT)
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
  self.line = text("GameFontHighlightSmall")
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
    self:showTip(f, string.format("%02d:00-%02d:00", i - 1, i % 24), "hours", i)
  end)
  self.dayBars = bars(7, function(f, i) self:showTip(f, SellChart.FULL_DAYS[i], "days", i) end)
  self.dayLabels = {}
  for d = 1, 7 do
    self.dayLabels[d] = text("GameFontDisableSmall", "CENTER")
    self.dayLabels[d]:SetText(SellChart.DAY_NAMES[d])
  end
  self.caption = text("GameFontDisableSmall")
  if self.caption.SetWordWrap then self.caption:SetWordWrap(true) end
  self:setWidth(width)
  block:Hide()
  return self
end

function SellChart:frame() return self.block end

-- Lays the bars out for a width, as the detail pane is dragged wider or narrower.
function SellChart:setWidth(W)
  self.width = W
  self.block:SetWidth(W)
  local function place(f, x, y, w)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", self.block, "TOPLEFT", x, y)
    if w then f:SetWidth(w) end
  end
  self.rule:ClearAllPoints()
  self.rule:SetPoint("TOPLEFT", self.block, "TOPLEFT", 0, 0)
  self.rule:SetSize(W, 1)
  place(self.title, 0, -8, W)
  place(self.line, 0, -22, W)
  local barW = (W - 23 * 2) / 24
  self.barW = barW
  for h, b in ipairs(self.hourBars) do
    b.tex:ClearAllPoints()
    b.tex:SetPoint("BOTTOMLEFT", self.block, "TOPLEFT", (h - 1) * (barW + 2), SellChart.HOUR_TOP)
    b.tex:SetWidth(barW)
    -- The hover area is the bar's whole column, so a short bar is as easy to point at as a tall one.
    b.hit:ClearAllPoints()
    b.hit:SetPoint("BOTTOMLEFT", self.block, "TOPLEFT", (h - 1) * (barW + 2), SellChart.HOUR_TOP)
    b.hit:SetSize(barW + 2, SellChart.HOUR_MAX)
  end
  for i, l in ipairs(self.hourLabels) do
    place(l, math.min((i - 1) * 6 * (barW + 2), W - 20), SellChart.HOUR_TOP - 2, 20)
  end
  local dayW = (W - 6 * 6) / 7
  for d, b in ipairs(self.dayBars) do
    local x = (d - 1) * (dayW + 6)
    b.tex:ClearAllPoints()
    b.tex:SetPoint("BOTTOMLEFT", self.block, "TOPLEFT", x, SellChart.DAY_TOP)
    b.tex:SetWidth(dayW)
    b.hit:ClearAllPoints()
    b.hit:SetPoint("BOTTOMLEFT", self.block, "TOPLEFT", x, SellChart.DAY_TOP)
    b.hit:SetSize(dayW, SellChart.DAY_MAX)
    place(self.dayLabels[d], x, SellChart.DAY_TOP - 2, dayW)
  end
  place(self.caption, 0, SellChart.DAY_TOP - 18, W)
end

function SellChart:showTip(f, title, list, i)
  local tip, c = self.env.GameTooltip, self.chart
  if not (tip and c) then return end
  tip:SetOwner(f, "ANCHOR_RIGHT")
  tip:SetText(title, 1, 1, 1)
  for _, l in ipairs(SellChart.barLines(c[list][i], ns.Money.format)) do tip:AddLine(l, nil, nil, nil, true) end
  tip:Show()
end

-- Shows chart (SellTimes.chart) with days of data, or hides the block for nil. Returns the height it takes.
-- Only items without a suffix get a chart: SellTimes.lua is per item ID.
function SellChart:render(chart, days)
  self.chart = chart
  self.block:SetShown(chart ~= nil)
  if not chart then return 0 end
  self.line:SetText("Best |cffffd100" .. chart.window .. "|r"
    .. (chart.day and (", best day |cffffd100" .. chart.day .. "|r") or ""))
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
  heights(chart.days, self.dayBars, SellChart.DAY_MAX, function(d) return d == chart.bestDay end)
  for d, l in ipairs(self.dayLabels) do
    local col = d == chart.bestDay and SellChart.BEST_COLOR or { 0.62, 0.62, 0.62 }
    l:SetTextColor(col[1], col[2], col[3])
  end
  local span = days and (", last " .. (days == 1 and "day" or (days .. " days"))) or ""
  self.caption:SetText("How good each hour and day is to sell, from price and sales" .. span
    .. ", your local time. Hover a bar for its usual price.")
  -- As tall as the caption wraps to, so its last line is never past the scroll area's end.
  local captionH = tonumber(self.caption:GetStringHeight()) or 0
  return math.max(SellChart.HEIGHT, -(SellChart.DAY_TOP - 18) + captionH + 4)
end

ns.SellChart = SellChart
return SellChart
