-- The price history chart on Browse's item page (#334, spec #331, mockup artboard A): lowest price and
-- market value lines over units-listed bars, price labels on the left, day labels below, and a tip for
-- the point under the pointer. Draws a PriceHistory.layout; lines use the client's Frame:CreateLine, or
-- dots without it (as ValueChart does).
local _, ns = ...
ns = ns or {}

local PriceChart = {}
PriceChart.__index = PriceChart

PriceChart.LOW_COLOR = { 1, 0.82, 0, 1 }
PriceChart.MV_COLOR = { 0.5, 0.7, 1, 0.9 }
PriceChart.BAR_COLOR = { 0.35, 0.27, 0.17, 0.9 }
PriceChart.GRID_COLOR = { 0.25, 0.2, 0.13, 0.8 }
PriceChart.LEFT = 54 -- room for the price labels
PriceChart.BOTTOM = 14 -- room for the day labels
PriceChart.BARS = 0.24 -- share of the plot height the supply bars use, under the lines
local DOT_STEP = 3

function PriceChart.new(env, parent, width, height)
  local f = env.CreateFrame("Frame", nil, parent)
  f:SetSize(width, height)
  f:EnableMouse(true)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(f)
  bg:SetColorTexture(0, 0, 0, 0.45)
  local self = setmetatable({ env = env, frame = f, width = width, height = height,
    pools = { line = {}, dot = {}, bar = {}, grid = {}, label = {} },
    used = { line = 0, dot = 0, bar = 0, grid = 0, label = 0 } }, PriceChart)
  self.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.empty:SetPoint("CENTER", f, "CENTER", 0, 0)
  self.empty:SetWidth(width - 40)
  self.cursor = f:CreateTexture(nil, "OVERLAY")
  self.cursor:SetColorTexture(0.79, 0.64, 0.23, 0.8)
  self.cursor:SetWidth(1)
  self.cursor:Hide()
  f:SetScript("OnEnter", function() self.hovering = true end)
  f:SetScript("OnLeave", function() self:leave() end)
  f:SetScript("OnHide", function() self:leave() end)
  f:SetScript("OnUpdate", function() if self.hovering then self:hover() end end)
  return self
end

function PriceChart:setSize(width, height)
  self.width, self.height = width, height
  self.frame:SetSize(width, height)
  self.empty:SetWidth(width - 40)
  -- Drawn in pixels: redraw at the new size (the pane divider was dragged).
  if self.drawn then self:draw(unpack(self.drawn, 1, 4)) end
end

local function take(self, kind)
  local pool = self.pools[kind]
  self.used[kind] = self.used[kind] + 1
  local item = pool[self.used[kind]]
  if not item then
    if kind == "line" then
      item = self.frame:CreateLine(nil, "ARTWORK")
    elseif kind == "label" then
      item = self.frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    else
      item = self.frame:CreateTexture(nil, kind == "dot" and "ARTWORK" or "BORDER")
    end
    pool[self.used[kind]] = item
  end
  item:Show()
  return item
end

-- The plot area in pixels from the frame's bottom left: x0, y0, width, height.
function PriceChart:plot()
  return PriceChart.LEFT, PriceChart.BOTTOM, self.width - PriceChart.LEFT - 4, self.height - PriceChart.BOTTOM - 6
end

function PriceChart:segment(x1, y1, x2, y2, color, thickness)
  if self.frame.CreateLine then
    local line = take(self, "line")
    line:SetStartPoint("BOTTOMLEFT", self.frame, x1, y1)
    line:SetEndPoint("BOTTOMLEFT", self.frame, x2, y2)
    if line.SetThickness then line:SetThickness(thickness) end
    line:SetColorTexture(color[1], color[2], color[3], color[4])
    return
  end
  local length = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
  local steps = math.max(1, math.floor(length / DOT_STEP))
  for i = 0, steps do
    self:dot(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps, color, thickness + 0.5)
  end
end

function PriceChart:dot(x, y, color, size)
  local d = take(self, "dot")
  d:SetSize(size, size)
  d:ClearAllPoints()
  d:SetPoint("CENTER", self.frame, "BOTTOMLEFT", x, y)
  d:SetColorTexture(color[1], color[2], color[3], color[4])
end

function PriceChart:label(text, x, y, justify)
  local l = take(self, "label")
  l:ClearAllPoints()
  l:SetPoint(justify == "RIGHT" and "RIGHT" or "CENTER", self.frame, "BOTTOMLEFT", x, y)
  l:SetText(text)
  return l
end

-- Draws a layout (nil: emptyText instead). dayLabel(t) names a tick's day; tip(point) gives the hover
-- tip's title and lines.
function PriceChart:draw(layout, emptyText, dayLabel, tip)
  for kind in pairs(self.used) do self.used[kind] = 0 end
  self.drawn = { layout, emptyText, dayLabel, tip }
  self.layout, self.tip = layout, tip
  local x0, y0, w, h = self:plot()
  local barH = h * PriceChart.BARS
  local lineY0, lineH = y0 + barH + 4, h - barH - 4
  if layout then
    for i = 0, 2 do
      local y = lineY0 + lineH * i / 2
      local g = take(self, "grid")
      g:ClearAllPoints()
      g:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", x0, y)
      g:SetSize(w, 1)
      g:SetColorTexture(PriceChart.GRID_COLOR[1], PriceChart.GRID_COLOR[2], PriceChart.GRID_COLOR[3],
        PriceChart.GRID_COLOR[4])
      self:label(ns.Money.short(math.floor(layout.low + (layout.high - layout.low) * i / 2 + 0.5)), x0 - 4, y,
        "RIGHT")
    end
    for _, b in ipairs(layout.bars) do
      local bar = take(self, "bar")
      bar:ClearAllPoints()
      local bw = math.max(1, b.width * w * 0.7)
      bar:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", x0 + b.x * w - bw / 2, y0)
      bar:SetSize(bw, math.max(1, b.height * barH))
      bar:SetColorTexture(PriceChart.BAR_COLOR[1], PriceChart.BAR_COLOR[2], PriceChart.BAR_COLOR[3],
        PriceChart.BAR_COLOR[4])
    end
    local function runs(list, color, thickness)
      for _, run in ipairs(list) do
        if #run == 1 then
          self:dot(x0 + run[1].x * w, lineY0 + run[1].y * lineH, color, thickness + 2)
        end
        for i = 2, #run do
          self:segment(x0 + run[i - 1].x * w, lineY0 + run[i - 1].y * lineH, x0 + run[i].x * w,
            lineY0 + run[i].y * lineH, color, thickness)
        end
      end
    end
    runs(layout.mvs, PriceChart.MV_COLOR, 1)
    runs(layout.lows, PriceChart.LOW_COLOR, 1.5)
    for _, t in ipairs(layout.ticks) do
      self:label(dayLabel(t.t), x0 + t.x * w, PriceChart.BOTTOM / 2)
    end
    self.empty:SetText("")
  else
    self.empty:SetText(emptyText or "")
  end
  for kind, pool in pairs(self.pools) do
    for i = self.used[kind] + 1, #pool do pool[i]:Hide() end
  end
  self.cursor:Hide()
end

-- The point under the pointer, as a fraction of the plot width, from the client's cursor position.
function PriceChart:pointerX()
  local env, f = self.env, self.frame
  if not (env.GetCursorPosition and f.GetLeft and f:GetLeft()) then return nil end
  local x = env.GetCursorPosition()
  local scale = f.GetEffectiveScale and f:GetEffectiveScale() or 1
  local x0, _, w = self:plot()
  return (x / scale - f:GetLeft() - x0) / w
end

function PriceChart:hover()
  local fx = self:pointerX()
  local point = fx and ns.PriceHistory.nearest(self.layout, fx)
  local tip = self.env.GameTooltip
  if not point or fx < -0.02 or fx > 1.02 then
    self.cursor:Hide()
    if tip and self.shownPoint then tip:Hide() end
    self.shownPoint = nil
    return
  end
  local entry
  for _, p in ipairs(self.layout.points) do if p.point == point then entry = p end end
  local x0, y0, w, h = self:plot()
  self.cursor:ClearAllPoints()
  self.cursor:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", x0 + entry.x * w, y0)
  self.cursor:SetHeight(h)
  self.cursor:Show()
  if tip and self.tip and self.shownPoint ~= point then
    local title, lines = self.tip(point)
    tip:SetOwner(self.frame, "ANCHOR_CURSOR")
    tip:SetText(title, 1, 0.82, 0)
    for _, line in ipairs(lines) do tip:AddLine(line, 1, 1, 1) end
    tip:Show()
  end
  self.shownPoint = point
end

-- Hides the tip only if this chart showed it, so another frame's tooltip stays.
function PriceChart:leave()
  local shown = self.shownPoint
  self.hovering, self.shownPoint = false, nil
  self.cursor:Hide()
  if shown and self.env.GameTooltip then self.env.GameTooltip:Hide() end
end

ns.PriceChart = PriceChart
return PriceChart
