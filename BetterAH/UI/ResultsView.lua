-- Disenchant > Results (#258): what each target really earned, from the greens it sniped, their
-- disenchants and the Ledger's mat sales (Core/SnipeProfit.lua does the sums). Layout follows the mockup
-- linked from #258: one row per target and band, then Not sniped and a total; the detail panel shows the
-- picked row's mats.
local _, ns = ...
ns = ns or {}

local ResultsView = {}
ResultsView.__index = ResultsView

ResultsView.PERIODS = { { "today", "Today" }, { "7d", "7 days" }, { "30d", "30 days" }, { "all", "All time" } }
-- Laid out to fit beside the scroll bar (518 px), as Targets.
ResultsView.COLUMNS = {
  { "Target", 4, 100, "LEFT" }, { "Greens", 106, 40 }, { "Spent", 148, 60 }, { "Sales", 210, 60 },
  { "Not sold", 272, 60 }, { "Used", 334, 56 }, { "Waiting", 392, 44 }, { "Earned", 438, 76 },
}
ResultsView.MAT_ROWS = 8
ResultsView.UP, ResultsView.DOWN = { 0.31, 0.82, 0.42 }, { 1, 0.35, 0.31 }
ResultsView.GREEN, ResultsView.GREY = { 0.12, 1, 0 }, { 0.7, 0.7, 0.7 }

function ResultsView.new(dview)
  return setmetatable({ dview = dview, window = dview.window, env = dview.env, addon = dview.addon,
    period = "30d", offset = 0 }, ResultsView)
end

-- "+8g 65s" or "-80s": a signed amount, short.
function ResultsView.signed(copper)
  copper = copper or 0
  if copper == 0 then return "0" end
  return (copper > 0 and "+" or "-") .. ns.Money.short(math.abs(copper))
end

local function money(copper)
  if not copper or copper == 0 then return "0" end
  return ns.Money.short(copper)
end

-- A row's name as the list shows it: "Armor 21-25", or "Not sniped".
function ResultsView.rowName(row)
  if row.other or not row.min then return row.name end
  local max = row.max
  if not max then return row.name .. " " .. row.min .. "+" end
  return row.name .. " " .. ns.DisenchantView.range(row.min, max)
end

-- A flip's name; the Ledger keeps "?" when the game hadn't told it.
function ResultsView.flipName(row)
  return (row.name and row.name ~= "?") and row.name or ("Item " .. tostring(row.id))
end

-- The cells of one list row, as text: name, greens, spent, Sales (row.earned), not sold, used, waiting,
-- Earned (row.profit, #474).
function ResultsView.cells(row)
  if row.vendorHead then return { "VENDOR FLIPS", "Bought", "Spent", "Sold", "Held", "", "", "Earned" } end
  if row.vendor then
    -- Nothing sold yet: the flips are still in the bags, so Earned would only read as their cost.
    local earned = (row.sold == 0 and row.heldN == row.n) and "held" or ResultsView.signed(row.earned)
    return { ResultsView.flipName(row), tostring(row.n), money(row.spent), money(row.sales), money(row.held),
      "", "", earned }
  end
  if row.noGreens then
    return { row.name, "", money(row.spent), money(row.earned), money(row.unsold), "", "",
      ResultsView.signed(row.profit) }
  end
  return { ResultsView.rowName(row), tostring(row.greens), money(row.spent), money(row.earned),
    money(row.unsold), money(row.used), tostring(row.waiting.n), ResultsView.signed(row.profit) }
end

function ResultsView:build(p, width)
  local env = self.env
  self.panel = p
  local status = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -4)
  status:SetWidth(width - 140)
  status:SetJustifyH("LEFT")
  if status.SetMaxLines then status:SetMaxLines(1) end
  self.status = status
  self.periodDrop = ns.Dropdown.radio(env, p, { width = 110, options = ResultsView.PERIODS,
    get = function() return self.period end, set = function(v) self:setPeriod(v) end, title = "Period",
    tip = "Greens bought in these days. Their mats count whenever they sold." })
  self.periodDrop:SetPoint("TOPRIGHT", p, "TOPRIGHT", -4, 0)
  self.rows = self.window:buildRows(p, ResultsView.COLUMNS, function(index) self:select(index + self.offset) end,
    function(offset) self:scroll(offset) end)
  p:EnableMouseWheel(true)
  p:SetScript("OnMouseWheel", function(_, delta) self:scroll(self.offset - delta * 3) end)
  -- An open Period menu goes with the tab, as Ledger's do.
  p:SetScript("OnHide", function() self:closeMenu() end)
  local tips = {
    [2] = { "Greens", "Greens bought in the period, disenchanted or not." },
    [4] = { "Sales", "What the mats from these greens sold for, after the 5% cut. A sale counts once its gold "
      .. "is taken from the mail. Essences count whether you sold them lesser or greater." },
    [5] = { "Not sold", "Mats from these greens you still hold, at market value after the cut." },
    [6] = { "Used", "Mats from these greens your characters no longer own and didn't sell (used for "
      .. "enchanting or crafting), oldest first, valued like Not sold. Mats in the mail, sold mats whose gold "
      .. "you haven't taken yet, and characters you haven't logged in to lately can count here for a while." },
    [7] = { "Waiting", "Greens not disenchanted yet. Their price is in Spent; their expected worth is not in "
      .. "Earned." },
    -- Past results are "Earned" (#474), so they never read as a forecast like Profit now.
    [8] = { "Earned", "Sales + Not sold + Used - Spent: what these greens made so far, counting mats "
      .. "you still hold or used at market value." },
  }
  for c, tip in pairs(tips) do
    local cell = self.rows.header[c]
    local hit = env.CreateFrame("Frame", nil, p)
    hit:SetAllPoints(cell)
    if hit.EnableMouse then hit:EnableMouse(true) end
    ns.Window.tooltip(env, hit, tip[1], tip[2])
  end
  self.empty = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.empty:SetPoint("TOPLEFT", p, "TOPLEFT", 4, -56)
  self.empty:SetWidth(width - 8)
  self.empty:SetJustifyH("LEFT")
  self.empty:SetText("No greens bought in this period yet. Snipe some, disenchant them, and their mats show here.")
  self:buildDetail()
end

function ResultsView:buildDetail()
  local env, w = self.env, self.window
  local W = ns.Window.DETAIL - 24
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  box:SetSize(W, 340)
  box:Hide()
  self.detail = box
  local function text(parent, font, x, y, width, justify)
    local t = parent:CreateFontString(nil, "OVERLAY", font)
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    t:SetWidth(width)
    t:SetJustifyH(justify or "LEFT")
    if t.SetWordWrap then t:SetWordWrap(false) end
    return t
  end
  self.sub = text(box, "GameFontDisableSmall", 0, 0, W)
  self.facts = {}
  local labels = { "Bought", "Disenchanted", "Waiting", "Earned" }
  for i, l in ipairs(labels) do
    local y = -18 - (i - 1) * 15
    text(box, "GameFontNormalSmall", 0, y, 90):SetText(l)
    self.facts[i] = text(box, "GameFontHighlightSmall", 90, y, W - 90, "RIGHT")
  end
  local top = -88
  local cols = { { "Mat", 0, 108, "LEFT" }, { "Got", 110, 28 }, { "Sold", 140, 28 }, { "Used", 170, 28 },
    { "Held", 200, 28 }, { "Sales", 230, W - 230 } }
  for _, c in ipairs(cols) do
    text(box, "GameFontNormalSmall", c[2], top, c[3], c[4] or "RIGHT"):SetText(c[1])
  end
  self.matRows = {}
  for r = 1, ResultsView.MAT_ROWS do
    local row = {}
    for i, c in ipairs(cols) do
      row[i] = text(box, "GameFontHighlightSmall", c[2], top - r * 15, c[3], c[4] or "RIGHT")
    end
    self.matRows[r] = row
  end
  self.held = text(box, "GameFontDisableSmall", 0, top - (ResultsView.MAT_ROWS + 1) * 15 - 4, W)
  if self.held.SetWordWrap then self.held:SetWordWrap(true) end -- held and used can take two lines
end

function ResultsView:closeMenu()
  if self.periodDrop and self.periodDrop.CloseMenu then self.periodDrop:CloseMenu() end
end

function ResultsView:setPeriod(period)
  self.period, self.offset, self.selected = period, 0, nil
  self:render()
end

-- Clicking the picked row again lets it go, as on Ledger.
function ResultsView:select(index)
  self:closeMenu()
  local row = self.shown and self.shown[index]
  if not row or row.vendorHead then return end
  local key = ResultsView.key(row)
  self.selected = self.selected ~= key and key or nil
  self:draw()
end

-- Scrolling redraws the rows already worked out, without adding everything up again.
function ResultsView:scroll(offset)
  self:closeMenu()
  self.offset = offset
  self:draw()
end

function ResultsView.key(row)
  if row.vendor then return "vendor:" .. tostring(row.id) end
  if row.vendorHead then return "vendorHead" end
  return row.total and "total" or (tostring(row.name) .. ":" .. tostring(row.min) .. ":" .. tostring(row.max))
end

function ResultsView:hide()
  if self.detail then self.detail:Hide() end
end

-- What one unit of a mat brings when sold now, after the cut: its market value on this market.
function ResultsView:valueOf(key, now)
  local prices = self.addon.prices
  return function(id)
    local v = key and prices and (prices:marketValue(key, "i:" .. id, now))
    if not v then return nil end
    return ns.Outlook.afterCut(v)
  end
end

-- How many of a mat the characters own now (bags, bank, auctions), or nil while no character's bags have
-- been seen (then nothing counts as used).
function ResultsView:owned()
  local records = self.addon.characters
  if not records then return nil end
  local seen = false
  for _, c in pairs(records.store.chars or {}) do
    if c.seen and c.seen.bags then seen = true end
  end
  if not seen then return nil end
  return function(id) return (records:count("i:" .. id)) end
end

-- When the chosen period starts (nil for all time).
function ResultsView:from(now)
  local offset = ns.LedgerView and ns.LedgerView.utcOffset(self.env, now) or 0
  return ns.Ledger.periodStart(self.period, now, offset)
end

-- The results for the chosen period, or nil when there is nothing to add up yet.
function ResultsView:results(now)
  local profit = self.addon.snipeProfit
  if not profit then return nil end
  local from = self:from(now)
  local ledger = self.addon.ledger
  local sales = ledger and ledger.store and ledger.store.entries or {}
  return profit:results(from or 0, sales, self:valueOf(self.window:market(), now), self:owned())
end

-- Vendor flips bought or sold in the chosen period (#516): Core/VendorFlip.lua adds them up from the Ledger.
function ResultsView:vendorResults(now)
  local ledger, flip = self.addon.ledger, self.addon.vendorFlip
  local entries = ledger and ledger.store and ledger.store.entries
  if not entries or not ns.VendorFlip then return nil end
  local heldOf = flip and function(id) return flip:held(id) end
  return ns.VendorFlip.results(entries, self:from(now) or 0, heldOf)
end

-- The status line: how many disenchants are recorded and when the last was.
function ResultsView:statusText(now)
  local profit = self.addon.snipeProfit
  local n, last = 0, nil
  for _, g in ipairs(profit and profit.store.greens or {}) do
    if g.de then
      n = n + 1
      if not last or (g.de.t or 0) > last then last = g.de.t end
    end
  end
  if n == 0 then return "No disenchants recorded yet." end
  return string.format("%d disenchant%s recorded. Last %s.", n, n == 1 and "" or "s", ns.Time.ago(last, now))
end

local function color(cell, rgb) cell:SetTextColor(rgb[1], rgb[2], rgb[3]) end

function ResultsView:render()
  if not self.panel then return end
  local now = self.addon.auctionAPI and self.addon.auctionAPI:now() or 0
  self.periodDrop.refresh()
  self.status:SetText(self:statusText(now))
  local r = self:results(now)
  local shown = {}
  local total
  if r and #r.rows > 0 then
    for _, row in ipairs(r.rows) do shown[#shown + 1] = row end
    total = {}
    for k, v in pairs(r.total) do total[k] = v end
  end
  -- Vendor flips (#516): their own heading and rows under the targets, counted in the one Total.
  local v = self:vendorResults(now)
  if v and #v.rows > 0 then
    shown[#shown + 1] = { vendorHead = true }
    for _, row in ipairs(v.rows) do
      row.vendor = true
      shown[#shown + 1] = row
    end
    total = total or { name = "Total", greens = 0, spent = 0, earned = 0, unsold = 0, used = 0, waiting = { n = 0 },
      profit = 0, noGreens = true }
    total.greensProfit, total.flips = total.profit, v.total
    total.spent = total.spent + v.total.spent
    total.earned = total.earned + v.total.sales
    total.unsold = total.unsold + v.total.held
    total.profit = total.profit + v.total.earned
  end
  if total then
    total.total = true
    shown[#shown + 1] = total
  end
  self.shown = shown
  self:draw()
end

function ResultsView:draw()
  local shown = self.shown or {}
  local count = #self.rows
  self.offset = math.max(0, math.min(self.offset, #shown - count))
  for i, cells in ipairs(self.rows) do
    local row = shown[i + self.offset]
    if row then
      local texts = ResultsView.cells(row)
      for c = 1, #ResultsView.COLUMNS do cells[c]:SetText(texts[c]) end
      local gold = { 1, 0.82, 0 }
      for c = 2, 7 do color(cells[c], row.vendorHead and gold or { 1, 1, 1 }) end
      if row.vendorHead then
        color(cells[1], gold)
        color(cells[8], gold)
      else
        color(cells[1], row.total and gold or (row.other or row.vendor) and ResultsView.GREY or ResultsView.GREEN)
        local held = row.vendor and row.sold == 0 and row.heldN == row.n
        color(cells[8], held and ResultsView.GREY or ((row.profit or row.earned) < 0 and ResultsView.DOWN
          or ResultsView.UP))
      end
      cells.button:Show()
      cells.button.selectedTexture:SetShown(ResultsView.key(row) == self.selected)
    else
      cells.button:Hide()
    end
  end
  ns.Window.syncScrollBar(self.rows.scrollBar, self.offset, #shown)
  self.empty:SetShown(#shown == 0)
  self:renderDetail()
end

function ResultsView:renderDetail()
  local w = self.window
  local row
  for _, x in ipairs(self.shown or {}) do
    if ResultsView.key(x) == self.selected then row = x end
  end
  -- While sniping runs, the detail panel is the session's Next buy card (#462) until a row is selected.
  local engine = w.snipeEngine
  if not row and engine and engine:hasSession() then
    self.detail:Hide()
    return engine:showCard()
  end
  if engine then engine:hideCard() end
  if not row then
    self.detail:Hide()
    w.detailTitle:SetText("")
    w.detailBody:SetText(#(self.shown or {}) > 0 and "Select a row to see its mats." or "")
    return
  end
  if row.vendor then return self:renderVendor(row) end
  if row.flips then return self:renderTotal(row) end
  w.detailTitle:SetText(row.total and "All greens" or ResultsView.rowName(row))
  w.detailBody:SetText("")
  local periodName = ""
  for _, p in ipairs(ResultsView.PERIODS) do if p[1] == self.period then periodName = p[2] end end
  local sub = row.targetProfit and ("Target profit " .. row.targetProfit .. ". ") or ""
  self.sub:SetText(sub .. (self.period == "all" and "All time." or ("Last " .. periodName:lower() .. ".")))
  if self.period == "today" then self.sub:SetText(sub .. "Today.") end
  local each = function(total, n) return n > 0 and money(math.floor(total / n + 0.5)) or "0" end
  self.facts[1]:SetText(string.format("%d greens, %s each", row.greens, each(row.spent, row.greens)))
  self.facts[2]:SetText(string.format("%d, back %s each", row.disenchanted,
    each(row.earned + row.unsold + row.used, row.disenchanted)))
  self.facts[3]:SetText(row.waiting.n > 0 and string.format("%d, worth about %s", row.waiting.n,
    money(row.waiting.worth)) or "none")
  self.facts[4]:SetText(ResultsView.signed(row.profit))
  color(self.facts[4], row.profit < 0 and ResultsView.DOWN or ResultsView.UP)
  local mats = {}
  for id, m in pairs(row.mats) do mats[#mats + 1] = { id = id, m = m } end
  table.sort(mats, function(a, b)
    if a.m.got ~= b.m.got then return a.m.got > b.m.got end
    return a.id < b.id
  end)
  for i, cells in ipairs(self.matRows) do
    local e = mats[i]
    local m = e and e.m
    local mat = e and ns.Disenchant.BY_ID[e.id]
    local texts = e and { mat and mat.name or ("Item " .. e.id), tostring(m.got), tostring(m.sold), tostring(m.used),
      tostring(m.held), money(m.earned) } or { "", "", "", "", "", "" }
    for c, cell in ipairs(cells) do cell:SetText(texts[c]) end
  end
  local more = #mats - ResultsView.MAT_ROWS
  local held = row.unsold > 0 and ("Held mats: " .. money(row.unsold) .. " at market value.") or ""
  if row.used > 0 then
    held = (held ~= "" and held .. " " or "") .. "Used mats: " .. money(row.used) .. " at market value."
  end
  if more > 0 then held = string.format("%d more mat%s. %s", more, more == 1 and "" or "s", held) end
  self.held:SetText(held)
  self.detail:Show()
end

-- The Total's detail once vendor flips count in it (#516): what greens and flips each earned.
function ResultsView:renderTotal(row)
  local w, f = self.window, row.flips
  self.detail:Hide()
  w.detailTitle:SetText("All results")
  local lines = {}
  if not row.noGreens then
    lines[#lines + 1] = string.format("Greens: %d, earned %s", row.greens, ResultsView.signed(row.greensProfit))
  end
  lines[#lines + 1] = string.format("Vendor flips: %d bought, earned %s", f.n, ResultsView.signed(f.earned))
  lines[#lines + 1] = "Total earned: " .. ResultsView.signed(row.profit)
  lines[#lines + 1] = ""
  lines[#lines + 1] = "Not sold counts held mats at market value and held flips at what they cost."
  w.detailBody:SetText(table.concat(lines, "\n"))
end

-- A vendor flip row's detail (#516): what was bought, sold to merchants and is still held.
function ResultsView:renderVendor(row)
  local w = self.window
  self.detail:Hide()
  w.detailTitle:SetText(ResultsView.flipName(row))
  local lines = {
    string.format("Bought: %d for %s", row.n, money(row.spent)),
    string.format("Sold to merchants: %d for %s", row.sold, money(row.sales)),
    string.format("Held: %d, cost %s", row.heldN, money(row.held)),
    "Earned: " .. ResultsView.signed(row.earned),
    "",
    "Held flips count at what they cost. Sell them with Sell flips at a merchant.",
  }
  w.detailBody:SetText(table.concat(lines, "\n"))
end

ns.ResultsView = ResultsView
return ResultsView
