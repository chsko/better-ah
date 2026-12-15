-- The Crafting profit view (#426): recipes of every profession window opened on any character, with what
-- the reagents cost now, what the craft sells for and the profit per craft. Layout follows the mockup linked
-- from #423. This file only draws and wires; the rules live in Core/Crafting.lua.
local _, ns = ...
ns = ns or {}

local CraftingView = {}
CraftingView.__index = CraftingView

-- Money columns wide enough for "299g 94s 81c" and "-484g 8s 30c" on one line (the in-game screenshot on
-- #426 had them wrapping); the profession is left to the filter and the detail pane.
CraftingView.COLUMNS = {
  { "Recipe", 4, 160, "LEFT" }, { "Crafter", 168, 52, "LEFT" }, { "Cost", 224, 88 }, { "Sells for", 316, 104 },
  { "Profit now", 424, 92 },
}
-- The filter row and the status line above the list; the column headings sit 32 below.
CraftingView.TOP_ROWS = 30
CraftingView.ROWS = 19
CraftingView.REFRESH_WIDTH = 80
-- One line at the narrowest list (#488): no longer than the 92 characters of the footer before #473.
CraftingView.FOOTER = "Crafts priced 1c under the cheapest listing, after the 5% cut; est. = market value."
CraftingView.COLORS = { up = "ff1eff00", down = "ffff4040", dim = "ff9d9d9d", warn = "ffff9933" }

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end

function CraftingView.signed(c)
  if not c then return color(CraftingView.COLORS.dim, "-") end
  if c > 0 then return color(CraftingView.COLORS.up, "+" .. money(c)) end
  if c < 0 then return color(CraftingView.COLORS.down, "-" .. money(-c)) end
  return "0c"
end

-- A character key ("Name-6841") as shown: the name.
function CraftingView.charName(key)
  return (tostring(key):match("^(.-)%-%d+$")) or tostring(key)
end

local function keyOf(r) return r.char .. "/" .. r.profession .. "/" .. r.id end

function CraftingView.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, offset = 0,
    filters = ns.Crafting.savedFilters(addon and addon.craftingSettings) }, CraftingView)
end

function CraftingView:book()
  local addon = self.addon
  if not addon.recipes then addon.recipes = ns.Crafting.new({}) end
  return addon.recipes
end

function CraftingView:now()
  local f = self.env.GetServerTime
  return type(f) == "function" and f() or 0
end

function CraftingView:marketKey()
  return ns.AuctionAPI and ns.AuctionAPI.currentMarket and ns.AuctionAPI.currentMarket(self.env) or nil
end

function CraftingView:searchAPI()
  local api = self.addon.postingAPI
  return api and api.open and self.window.model.mode == "better" and api or nil
end

-- The price functions for the current market: market value, the latest scan's or lookup's cheapest
-- (PriceDB:current) and vendor prices, by item ID.
function CraftingView:sources()
  local prices, key, now = self.addon.prices, self:marketKey(), self:now()
  local function marketOf(id)
    return prices and key and prices.marketValue and prices:marketValue(key, "i:" .. id, now) or nil
  end
  local function currentOf(id)
    return prices and key and prices.current and prices:current(key, "i:" .. id) or nil
  end
  local vendor = self.addon.vendorPrices
  local function vendorOf(id) return vendor and vendor:price(id) or nil end
  return marketOf, currentOf, vendorOf
end

-- What Disenchant needs to know about a crafted item (with bind), or nil while it isn't in the client's cache.
function CraftingView:itemInfo(id)
  local api = self.addon.auctionAPI
  return api and api.itemInfo and api:itemInfo("i:" .. id) or nil
end

-- The disenchant materials of a crafted item (and the greater essence a lesser one combines into), by ID.
function CraftingView:matsOf(id)
  local info = self:itemInfo(id)
  local yields = info and ns.Disenchant.yields(info, ns.Disenchant.options(self.addon.disenchant))
  if not yields then return nil end
  local out = {}
  for _, y in ipairs(yields) do
    out[#out + 1] = y.id
    if ns.Disenchant.GREATER[y.id] then out[#out + 1] = ns.Disenchant.GREATER[y.id] end
  end
  return out
end

-- What a crafted item brings in: the price to sell it at now (sellOf: Outlook's rule, #473), its disenchant
-- value after the cut (materials priced the same way as reagents, Arcane Salvager per the Disenchant setting)
-- and whether it is soulbound.
function CraftingView:productOf(priceOf, sellOf)
  local opts = ns.Disenchant.options(self.addon.disenchant)
  return function(id)
    local lowest, est = sellOf(id)
    local info = self:itemInfo(id)
    local de
    if info then
      local value = ns.Disenchant.value(info, function(mat) return (priceOf(mat)) end, opts)
      de = value and ns.Disenchant.net(value) or nil
      if de and de <= 0 then de = nil end
    end
    return { lowest = lowest, est = est, de = de, bound = info ~= nil and info.bind == 1 }
  end
end

-- Every stored recipe with its numbers, each with the oldest price time among its items (row.seen, #528).
-- A function that answers each argument once and keeps the answer (nil included), for one pass of data().
local function memo(fn)
  local seen, none = {}, {}
  return function(id)
    local v = seen[id]
    if v == nil then
      v = fn(id)
      seen[id] = v == nil and none or v
      return v
    end
    if v == none then return nil end
    return v
  end
end

-- The companion's sell hint and buy window by item ID (TooltipHook.timing), read once per pass; nil while the
-- "Best times to buy and sell" setting is off, as on the tooltip.
function CraftingView:timingOf(now)
  local opts = ns.TooltipPrices and ns.TooltipPrices.options(self.addon.tooltipSettings) or {}
  local key = self:marketKey()
  if not (opts.show and opts.sellTime and key and ns.TooltipHook) then return nil end
  local seen = {}
  return function(id)
    local t = seen[id]
    if not t then
      local hint, buy = ns.TooltipHook.timing(self.env, self.addon, id, key, now)
      t = { hint, buy }
      seen[id] = t
    end
    return t[1], t[2]
  end
end

function CraftingView:data()
  -- Each item is asked for many times in one pass (a reagent of many recipes, a material of many crafts); its
  -- market value decodes its price history every time, so each is read once per pass (#436).
  local marketOf, currentOf, vendorOf = self:sources()
  marketOf, currentOf, vendorOf = memo(marketOf), memo(currentOf), memo(vendorOf)
  local priceOf = ns.Crafting.priceOf(marketOf, currentOf, vendorOf)
  local ahPrice = ns.Crafting.priceOf(marketOf, currentOf, nil)
  local function ahOf(id)
    local each, source = ahPrice(id)
    return source == "ah" and each or nil
  end
  -- The product sells as Profit now prices it (#473): 1c under a cheapest listing under an hour old (not a
  -- troll price), else market value marked est.
  local now = self:now()
  local function sellOf(id)
    local c, lowest = currentOf(id), ahOf(id)
    local current = lowest and { listed = true, lowest = lowest, seen = c and c.seen } or nil
    return ns.Outlook.sellPrice(current, marketOf(id), now)
  end
  local productOf = self:productOf(priceOf, sellOf)
  local timingOf = self:timingOf(now)
  self.priceOf = priceOf
  local rows = {}
  local function saw(r, id)
    local c = currentOf(id)
    if c and c.seen and not vendorOf(id) and (not r.seen or c.seen < r.seen) then r.seen = c.seen end
  end
  for _, r in ipairs(self:book():list()) do
    local n = ns.Crafting.row(r, priceOf, productOf)
    for k, v in pairs(n) do r[k] = v end
    r.market = {}
    for _, part in ipairs(r.parts) do
      local _, _, value = priceOf(part.item)
      r.market[part.item] = value
    end
    local _, _, productValue = ahPrice(r.item)
    r.productValue = productValue
    r.productLowest = ahOf(r.item)
    r.productSell = sellOf(r.item)
    r.bestProfit = timingOf and not r.missing and ns.Crafting.bestTimes(r, r.parts, {
      buyLowOf = function(id) local _, buy = timingOf(id) return buy and buy.low end,
      sellLowOf = function(id) local hint = timingOf(id) return hint and not hint.none and hint.low or nil end,
      sale = r.sale, saleSource = r.saleSource, est = r.est }) or nil
    if r.saleSource == "de" then
      for _, m in ipairs(self:matsOf(r.item) or {}) do saw(r, m) end
    else
      saw(r, r.item)
    end
    for _, g in ipairs(r.reagents) do saw(r, g.item) end
    rows[#rows + 1] = r
  end
  return rows, vendorOf
end

function CraftingView:build(f, x, y, width, height)
  local env, w = self.env, self.window
  local panel = env.CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  panel:SetSize(width, height)
  panel:EnableMouseWheel(true)
  panel:SetScript("OnMouseWheel", function(_, delta) self:scroll(-delta * 3) end)
  self.panel, self.width = panel, width

  local filters = self.filters
  self.drops = {}
  local prof = ns.Dropdown.radio(env, panel, { width = 116, title = "Profession",
    tip = "Show one profession's recipes.", empty = "All professions",
    options = function() return self:options("profession", "All professions") end,
    get = function() return filters.profession or false end,
    set = function(v) filters.profession = v or nil; self.offset = 0; self:render() end })
  prof:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
  local char = ns.Dropdown.radio(env, panel, { width = 116, title = "Character",
    tip = "Show one character's recipes.", empty = "All characters",
    options = function() return self:options("char", "All characters") end,
    get = function() return filters.char or false end,
    set = function(v) filters.char = v or nil; self.offset = 0; self:render() end })
  char:SetPoint("LEFT", prof, "RIGHT", 6, 0)
  self.drops = { prof, char }

  -- Two filter boxes with short labels, so the row stays one line beside the search box.
  local function box(field, text, anchor, gap, title, tip)
    local b = env.CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    b:SetSize(22, 22)
    b:SetPoint("LEFT", anchor, "RIGHT", gap, 0)
    b:SetScript("OnClick", function(cb)
      filters[field] = cb:GetChecked() and true or false
      self.offset = 0
      self:render()
    end)
    ns.Window.tooltip(env, b, title, tip)
    local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", b, "RIGHT", 0, 0)
    label:SetText(text)
    return b, label
  end
  local profitable, label = box("profitable", "Profitable", char, 4, "Profitable only",
    "Hide recipes that lose money or have no price.")
  self.profitableBox = profitable
  local learnedLabel
  self.learnedBox, learnedLabel = box("learned", "Learned", label, 4, "Learned only",
    "Hide recipes the character hasn't learned yet.")
  self.filterLabels = { label, learnedLabel }

  local search = env.CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  search:SetSize(88, 20)
  search:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -24, -1)
  search:SetAutoFocus(false)
  search:SetScript("OnTextChanged", function(e)
    -- Kept on the view, not in the saved filters (#490): the box starts empty after a reload.
    self.search = e:GetText()
    self.offset = 0
    self:render()
  end)
  search:SetScript("OnEscapePressed", function(e) e:ClearFocus() end)
  search:SetScript("OnEnterPressed", function(e) e:ClearFocus() end)
  ns.Window.tooltip(env, search, "Search", "Show recipes whose name has this text.")
  self.searchBox = search
  self:layoutFilters(width)

  local status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -28)
  status:SetWidth(width - 24 - CraftingView.REFRESH_WIDTH - 8)
  status:SetJustifyH("LEFT")
  if status.SetWordWrap then status:SetWordWrap(false) end
  self.status = status

  local refresh = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  refresh:SetSize(CraftingView.REFRESH_WIDTH, 20)
  refresh:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -24, -24)
  refresh:SetText("Refresh")
  refresh:SetScript("OnClick", function() self:checkPrices() end)
  -- Its tooltip says why it is greyed out, so it must answer the mouse while disabled.
  if refresh.SetMotionScriptsWhileDisabled then refresh:SetMotionScriptsWhileDisabled(true) end
  ns.Window.tooltip(env, refresh, "Refresh", "Check the auction house's prices of the reagents and crafted "
    .. "items of the recipes shown, losing ones too. Needs the auction house open; greyed out while a check runs.")
  self.refreshButton = refresh

  local list = env.CreateFrame("Frame", nil, panel)
  list:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -CraftingView.TOP_ROWS)
  list:SetSize(width, height - CraftingView.TOP_ROWS)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta) self:scroll(-delta * 3) end)
  self.list = list
  self.rows = w:buildRows(list, CraftingView.COLUMNS, function(i) self:selectRow(i) end,
    function(offset) self.offset = offset; self:render() end, nil, CraftingView.ROWS)
  -- One line per row: a long name is cut, never wrapped onto the next row.
  for r = 1, CraftingView.ROWS do
    for _, cell in ipairs(self.rows[r]) do
      if cell.SetWordWrap then cell:SetWordWrap(false) end
    end
    -- The crafted item's own tooltip over its row (#433), as in Browse.
    local index = r
    self.rows[r].button:SetScript("OnEnter", function(b) self:showTooltip(b, index) end)
    self.rows[r].button:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
  end

  local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  empty:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -CraftingView.TOP_ROWS - 62)
  empty:SetWidth(width - 40)
  empty:SetJustifyH("LEFT")
  self.empty = empty

  local footer = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  footer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 6)
  footer:SetWidth(width - 24)
  footer:SetJustifyH("LEFT")
  if footer.SetWordWrap then footer:SetWordWrap(false) end
  footer:SetText(CraftingView.FOOTER)
  self.footer = footer
  self:buildBuyBox()
  return panel
end

-- Buy reagents (#427): a crafts count and Make buy orders, at the foot of the detail pane.
CraftingView.BUY_WIDTH = 216
CraftingView.CRAFTS = 20 -- the count it starts at
function CraftingView:buildBuyBox()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  box:SetSize(CraftingView.BUY_WIDTH, 66)
  box:Hide()
  self.buyBox = box
  local label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -4)
  label:SetText("Buy reagents for")
  local count = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
  count:SetSize(34, 20)
  count:SetPoint("LEFT", label, "RIGHT", 8, 0)
  count:SetAutoFocus(false)
  if count.SetNumeric then count:SetNumeric(true) end
  if count.SetMaxLetters then count:SetMaxLetters(4) end
  count:SetText(tostring(CraftingView.CRAFTS))
  count:SetScript("OnEnterPressed", function(e) e:ClearFocus() end)
  count:SetScript("OnTextChanged", function(_, user)
    if user and self.made then
      self.made = nil
      self:renderBuyBox(self.selectedRow)
    end
  end)
  count:SetScript("OnEscapePressed", function(e) e:ClearFocus() end)
  self.craftsBox = count
  local crafts = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  crafts:SetPoint("LEFT", count, "RIGHT", 4, 0)
  crafts:SetText("crafts")
  local make = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  make:SetSize(CraftingView.BUY_WIDTH, 22)
  make:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -26)
  make:SetText("Make buy orders")
  ns.Window.tooltip(env, make, "Make buy orders", "Adds a buy order for each reagent: enough for these crafts, "
    .. "less what your characters hold and open buy orders still want. Each buys at most at the price used above, "
    .. "so it may fill only part way until prices drop.")
  make:SetScript("OnClick", function() self:makeOrders() end)
  self.makeButton = make
  local open = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  open:SetSize(CraftingView.BUY_WIDTH, 22)
  open:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -26)
  open:SetText("Open buy orders")
  open:SetScript("OnClick", function() self.made = nil; self.window:select("orders") end)
  open:Hide()
  self.openOrdersButton = open
  local note = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  note:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -52)
  note:SetWidth(CraftingView.BUY_WIDTH)
  note:SetJustifyH("LEFT")
  self.buyNote = note
end

-- Adds the buy orders for the selected recipe's reagents.
function CraftingView:makeOrders()
  local row = self.selectedRow
  local orders = self.addon.buyOrders
  if not (row and orders and self.priceOf) then return end
  local crafts = tonumber(self.craftsBox:GetText())
  local chars = self.addon.characters
  -- Held: what the characters have, plus what open buy orders for the item still mean to buy, so pressing
  -- twice (or for the same recipe on another character) doesn't order the same reagents again.
  local list, skipped = ns.Crafting.shopping(row, crafts, function(id)
    local held = chars and (chars:count("i:" .. id)) or 0
    for _, o in ipairs(orders:list()) do
      if o.item == id and o.on ~= false and not ns.BuyOrders.filled(o) then held = held + (ns.BuyOrders.left(o)) end
    end
    return held
  end, self.priceOf)
  if not list then
    self.made = { key = keyOf(row), text = "Type how many crafts, like 20." }
    return self:render()
  end
  local n = 0
  for _, it in ipairs(list) do
    if orders:add({ name = self:itemName(it.item), item = it.item, max = it.max, n = it.n, budget = it.n * it.max,
      t = self:now() }) then
      n = n + 1
    end
  end
  local unpriced = 0
  for _, sk in ipairs(skipped) do
    if sk.why == "price" then unpriced = unpriced + 1 end
  end
  local text
  if n > 0 then
    text = string.format("%d buy order%s made for %d crafts.", n, n == 1 and "" or "s", crafts)
    if unpriced > 0 then text = text .. string.format(" %d without a price left out.", unpriced) end
  elseif unpriced > 0 then
    text = "No price to order at. Press Refresh first."
  else
    text = "Held or ordered already, or sold by vendors."
  end
  self.made = { key = keyOf(row), text = text, ok = n > 0 }
  self:render()
end

-- The drop-down choices for a field ("profession" or "char") among the recipes, "All" first.
function CraftingView:options(field, all)
  local seen, out = {}, { { false, all } }
  local values = {}
  for _, r in ipairs(self.cache and self.cache.rows or {}) do
    if not seen[r[field]] then
      seen[r[field]] = true
      values[#values + 1] = r[field]
    end
  end
  table.sort(values)
  for _, v in ipairs(values) do
    out[#out + 1] = { v, field == "char" and CraftingView.charName(v) or v }
  end
  return out
end

-- Fits the filter row to a list width (the detail pane can be dragged wider): the drop-downs narrow first,
-- then the search box takes what is left, so nothing overlaps. With room to spare the profession drop-down
-- grows (#435).
CraftingView.DROP_WIDE, CraftingView.DROP_NARROW = 116, 84
CraftingView.SEARCH_MAX, CraftingView.SEARCH_MIN = 110, 50
CraftingView.PROF_EXTRA = 24 -- the most the profession drop-down grows past DROP_WIDE
CraftingView.SEARCH_KEEP = 80 -- the search box width kept before the profession drop-down grows
function CraftingView:layoutFilters(listWidth)
  local labels = 0
  for _, l in ipairs(self.filterLabels or {}) do
    labels = labels + (l.GetStringWidth and l:GetStringWidth() or 0)
  end
  if labels <= 0 then labels = 84 end -- "Profitable" and "Learned" in GameFontHighlightSmall
  local boxes = 2 * (4 + 22) + labels
  local function room(drop, extra) return listWidth - 24 - (2 * drop + (extra or 0) + 6 + boxes) - 8 end
  local drop = room(CraftingView.DROP_WIDE) >= 70 and CraftingView.DROP_WIDE or CraftingView.DROP_NARROW
  -- The profession drop-down grows first, so "All professions" fits (#435), while the search box keeps
  -- SEARCH_KEEP; the box gets the rest up to SEARCH_MAX.
  local extra = drop == CraftingView.DROP_WIDE
    and math.max(0, math.min(CraftingView.PROF_EXTRA, room(drop) - CraftingView.SEARCH_KEEP)) or 0
  for i, d in ipairs(self.drops or {}) do d:SetWidth(i == 1 and drop + extra or drop) end
  self.searchBox:SetWidth(math.max(CraftingView.SEARCH_MIN, math.min(CraftingView.SEARCH_MAX, room(drop, extra))))
end

function CraftingView:layoutPanes(listWidth)
  self.width = listWidth
  self:layoutFilters(listWidth)
  self.panel:SetWidth(listWidth)
  self.list:SetWidth(listWidth)
  ns.Window.layoutRows(self.rows, self.list, ns.Window.fitColumns(CraftingView.COLUMNS, listWidth, true, 1),
    listWidth)
  self.status:SetWidth(listWidth - 24 - CraftingView.REFRESH_WIDTH - 8)
  self.empty:SetWidth(listWidth - 40)
  self.footer:SetWidth(listWidth - 24)
end

function CraftingView:show()
  self.dirty = true
  self:render()
  self:checkPrices(ns.Crafting.STALE)
end

function CraftingView:hide()
  if self.env.GameTooltip then self.env.GameTooltip:Hide() end
  if self.buyBox then self.buyBox:Hide() end
  if self.craftsBox then self.craftsBox:ClearFocus() end
  local api = self.addon.postingAPI
  if self.checking and api and api.drop then api:drop(self) end
  for _, d in ipairs(self.drops or {}) do d:CloseMenu() end
  if self.searchBox then self.searchBox:ClearFocus() end
end

function CraftingView:reset()
  self.checking, self.checkNote, self.checkedAt, self.dirty = nil, nil, nil, true
end

-- The rows with their numbers, worked out again only when prices may have changed (opening the view, a
-- price check answering): filtering, scrolling and selecting reuse them.
function CraftingView:cached()
  if self.dirty or not self.cache then
    self.cache, self.dirty = { rows = (self:data()) }, false
  end
  return self.cache.rows
end

-- The recipes a price check covers and "Prices N ago" describes (#528): those the filters and search show,
-- losing and unpriced ones too, in the order listed.
function CraftingView:scope()
  local f = self.filters
  return ns.Crafting.checkScope(self:cached(), { profession = f.profession, char = f.char, learned = f.learned,
    search = self.search })
end

-- Looks up the reagents and crafted items of the recipes shown (as Investments' Refresh, #411; scope #528):
-- with maxAge only those whose price is older; without, all of them.
function CraftingView:checkPrices(maxAge)
  local api = self:searchAPI()
  if self.checking or not api then return end
  local _, currentOf, vendorOf = self:sources()
  self.checkedAt = self.checkedAt or {}
  local items = ns.Crafting.toCheck(self:scope(), function(id)
    local c = currentOf(id)
    local seen, checked = c and c.seen, self.checkedAt[id]
    if checked and (not seen or checked > seen) then return checked end
    return seen
  end, self:now(), maxAge, function(id)
    local info = self:itemInfo(id)
    return vendorOf(id) ~= nil or (info ~= nil and info.bind == 1)
  end, function(id) return self:matsOf(id) end)
  if #items == 0 then return end
  local run = { done = 0, total = #items, failed = 0 }
  self.checking, self.checkNote = run, nil
  local itemsAPI = self.addon.auctionAPI
  for _, it in ipairs(items) do
    local name = itemsAPI and itemsAPI.itemName and itemsAPI:itemName("i:" .. it.item) or nil
    local entry = ns.PostingAPI.commodityEntry(self.env, it.item, name)
    entry.tag = self
    api:search(entry, function(listings, complete)
      if self.checking ~= run then return end
      -- The auction house closed: every waiting search answers at once, in one frame. The check is over;
      -- redrawing for each answer worked out every recipe again per answer and froze the game (#436).
      if not api.open then
        self.checking, self.dirty = nil, true
        return
      end
      run.done = run.done + 1
      if complete == "dropped" then
        run.dropped = true
      elseif listings and complete == true then
        self.checkedAt[it.item] = self:now()
        self.window:sawListings(entry, listings, name)
      else
        self.checkedAt[it.item] = self:now()
        run.failed, run.why = run.failed + 1, listings and "the auction house didn't send every listing" or complete
      end
      if run.done >= run.total then
        self.checking = nil
        if run.failed > 0 then
          self.checkNote = { short = run.failed == 1 and "1 price not checked"
            or string.format("%d prices not checked", run.failed), why = tostring(run.why) }
        end
      end
      self.dirty = true
      if self.window.model.view == "crafting" then self:render() end
    end)
  end
  self:render()
end

function CraftingView:showTooltip(button, index)
  local row = self.shown and self.shown[index + self.offset]
  local tip = self.env.GameTooltip
  if not (row and tip) then return end
  tip:SetOwner(button, "ANCHOR_RIGHT")
  tip:SetHyperlink("item:" .. row.item)
  tip:Show()
end

function CraftingView:scroll(by)
  self.offset = math.max(0, self.offset + by)
  self:render()
end


function CraftingView:selectRow(i)
  local row = self.shown and self.shown[i + self.offset]
  if not row then return end
  local key = keyOf(row)
  self.selected = (self.selected ~= key) and key or nil
  self:render()
end

function CraftingView:itemName(id)
  local api = self.addon.auctionAPI
  return api and api.itemName and api:itemName("i:" .. id) or ("item " .. id)
end

function CraftingView:render()
  if not self.panel then return end
  local all = self:cached()
  local now = self:now()
  local f = self.filters
  ns.Crafting.clearMissing(f, all)
  local list = ns.Crafting.filter(all, { profession = f.profession, char = f.char, profitable = f.profitable,
    learned = f.learned, search = self.search })
  self.shown = list
  self.profitableBox:SetChecked(self.filters.profitable == true)
  self.learnedBox:SetChecked(self.filters.learned == true)
  for _, d in ipairs(self.drops) do d.refresh() end
  local visible = CraftingView.ROWS
  self.offset = math.max(0, math.min(self.offset, math.max(0, #list - visible)))
  ns.Window.syncScrollBar(self.rows.scrollBar, self.offset, #list)
  local selected
  local dim = CraftingView.COLORS.dim
  for r = 1, visible do
    local cells, row = self.rows[r], list[r + self.offset]
    if row then
      -- Not learned: the name in grey (the detail pane says so); "(not learned)" made names wrap.
      cells[1]:SetText(row.learned and row.name or color(dim, row.name))
      cells[2]:SetText(CraftingView.charName(row.char))
      cells[3]:SetText(row.cost and row.cost > 0 and money(row.cost) or color(dim, "-"))
      -- est. as in the detail pane (#473): the craft priced at market value, without a listing under an hour old.
      local est = row.est and color(dim, " est.") or ""
      cells[4]:SetText(row.sale and (money(row.sale) .. (row.saleSource == "de" and color(dim, " DE") or est))
        or color(dim, "-"))
      cells[5]:SetText(row.missing and color(dim, "no price") or (CraftingView.signed(row.profit) .. est))
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(row ~= nil and keyOf(row) == self.selected)
  end
  for _, row in ipairs(list) do
    if keyOf(row) == self.selected then selected = row end
  end
  if not selected then self.selected = nil end

  local scope = self:scope()
  local oldest = ns.Crafting.oldest(scope)
  local check, parts = self.checking, {}
  if check then
    parts[1] = color(dim, string.format("Checking prices: %d of %d", math.min(check.done + 1, check.total),
      check.total))
  elseif self.checkNote then
    parts[1] = color(CraftingView.COLORS.warn, self.checkNote.short)
  elseif oldest then -- the recipes a check covers (#528), so it matches what Refresh looks up
    parts[1] = color(dim, "Prices " .. ns.Time.ago(oldest, now))
  end
  if #all > 0 then parts[#parts + 1] = color(dim, string.format("%d of %d recipes shown.", #list, #all)) end
  self.status:SetText(table.concat(parts, ". "))
  self.refreshButton:SetEnabled(self:searchAPI() ~= nil and not self.checking and #scope > 0)
  self.footer:SetText(self.checkNote and "Some prices weren't checked. Press Refresh to try again."
    or CraftingView.FOOTER)
  self.empty:SetShown(#list == 0)
  self.empty:SetText(#all == 0 and "No recipes yet.\nOpen a profession window on each character to add its recipes."
    or "No recipe matches these filters.")
  -- A row's tooltip follows what the row now shows (scrolled, filtered).
  local tip = self.env.GameTooltip
  if tip and tip.IsOwned then
    for r = 1, visible do
      local b = self.rows[r].button
      if tip:IsOwned(b) then
        if b:IsShown() then self:showTooltip(b, r) else tip:Hide() end
      end
    end
  end
  if self.window.model.view == "crafting" then self:renderDetail(selected) end
end

function CraftingView:renderDetail(row)
  local w = self.window
  self.selectedRow = row
  self:renderBuyBox(row)
  if not row then
    w.detailTitle:SetText("Crafting profit")
    w.detailBody:SetText("Select a recipe to see its reagents.\n\nRecipes come from each profession window "
      .. "you open, on every character.")
    return
  end
  local c = CraftingView.COLORS
  w.detailTitle:SetText(row.name)
  local lines = {}
  local function add(text) lines[#lines + 1] = text end
  add(color(c.dim, CraftingView.charName(row.char) .. ", " .. row.profession
    .. (row.learned and "" or ", not learned yet")))
  add("")
  local moved
  for _, part in ipairs(row.parts) do
    local value = row.market[part.item]
    local name = self:itemName(part.item)
    local each = part.each and money(part.each) or color(c.dim, "no price")
    local tail = ""
    if part.source == "vendor" then
      tail = color(c.dim, "  vendor")
    elseif value and part.each then
      local stale = ns.Crafting.moved(part.each, value)
      tail = color(stale and c.warn or c.dim, "  value " .. money(value))
      if stale and not moved then moved = name end
    end
    add(string.format("%d x %s  %s", part.n, name, each) .. tail)
  end
  add("")
  add(color(c.dim, "Reagents: ") .. (row.cost > 0 and money(row.cost) or "-"))
  local est = row.est and " est." or ""
  if row.sale then
    local how = row.saleSource == "de" and "disenchanted, after the 5% cut"
      or (row.est and ("market value " .. money(row.productSell or 0) .. ", less 5%")
        or ("posted at " .. money(row.productSell or 0) .. ", less 5%"))
    if (row.made or 1) ~= 1 then how = how .. string.format(", %s made", tostring(row.made)) end
    add(color(c.dim, "Sells for (" .. how .. "): ") .. money(row.sale) .. est)
  else
    add(color(c.dim, "Sells for: ") .. color(c.dim, "no price"))
  end
  if row.productValue and row.productLowest and ns.Crafting.moved(row.productLowest, row.productValue) then
    add(color(c.warn, "Market value " .. money(row.productValue) .. " is far from the cheapest listing."))
  end
  -- Profit now and Profit at best times (#473), the tooltip's names, per craft.
  add(color(c.dim, "Profit now: ") .. (row.missing and color(c.dim, "needs every price")
    or (CraftingView.signed(row.profit) .. est)))
  if row.bestProfit then
    add(color(c.dim, "Profit at best times: ") .. CraftingView.signed(ns.TooltipPrices
      and ns.TooltipPrices.round(row.bestProfit) or row.bestProfit))
  end
  if moved then
    add("")
    add(color(c.warn, moved .. "'s price moved away from its market value. Profit uses the cheapest listing."))
  end
  w.detailBody:SetText(table.concat(lines, "\n"))
end

-- The buy box under a selected recipe: Make buy orders, or what the last press did with Open buy orders.
function CraftingView:renderBuyBox(row)
  if not self.buyBox then return end
  local shown = row ~= nil and self.addon.buyOrders ~= nil
  self.buyBox:SetShown(shown)
  if not shown then return end
  local made = self.made and self.made.key == keyOf(row) and self.made or nil
  self.makeButton:SetShown(not (made and made.ok))
  self.openOrdersButton:SetShown(made ~= nil and made.ok == true)
  local c = CraftingView.COLORS
  self.buyNote:SetText(made and color(made.ok and c.up or c.warn, made.text)
    or color(c.dim, "Takes off what your characters hold."))
end

ns.CraftingView = CraftingView
return CraftingView
