-- The Vendor tab of Snipe (#493, spec #489): vendor flipping. A source of the one snipe session (SnipeEngine):
-- its rule, "Sweep the whole AH", browses every item's cheapest listing (one browse per group of item classes,
-- so other rules aren't held for the whole sweep) and keeps the items whose cheapest listing is under what a
-- merchant pays by at least the min profit %. The best one is looked up (its listings read) before it can be
-- bought: a single item is bought with PlaceBid, a stackable as a commodity purchase of the quantity chosen on
-- the Next buy card. The rules live in Core/VendorFlip.lua; this file draws and wires. Layout follows the
-- mockup linked from #489.
local _, ns = ...
ns = ns or {}

local View = {}
View.__index = View
View.kind = "vendor"

-- The sweep's browses: groups of item classes and subclasses (Enum.ItemClass), gear first. A group is one rule
-- of the session. Gear is split by kind so each browse finishes within MAX_PAGES: one gear browse stopped at
-- 41 pages and never read the dearest (#509).
local function of(classID, ...)
  local subs, out = { ... }, {}
  if #subs == 0 then return { { classID = classID } } end
  for _, sub in ipairs(subs) do out[#out + 1] = { classID = classID, subClassID = sub } end
  return out
end
local function join(...)
  local out = {}
  for _, list in ipairs({ ... }) do
    for _, f in ipairs(list) do out[#out + 1] = f end
  end
  return out
end
View.GROUPS = {
  { name = "weapons", filters = of(2) },
  { name = "cloth", filters = of(4, 1) },
  { name = "leather", filters = of(4, 2) },
  { name = "mail", filters = of(4, 3) },
  { name = "plate", filters = of(4, 4) },
  { name = "other armor", filters = of(4, 0, 5, 6, 7, 8, 9, 10, 11) }, -- jewelry, shields, relics
  { name = "trade goods", filters = join(of(7), of(5), of(3)) }, -- Trade Goods, Reagent, Gem
  { name = "other items", filters = join(of(0), of(1), of(6), of(9), of(11), of(12), of(13), of(15)) },
}
-- Item and Status take the change as the pane is dragged (flex 1 and 5).
View.COLUMNS = {
  { "Item", 4, 170, "LEFT" }, { "Buyout", 178, 62 }, { "Vendor pays", 244, 70 }, { "Profit %", 318, 56 },
  { "Vendor price", 382, 130, "LEFT", "optional" },
}
View.TOP_ROWS = 24 -- below the tick box; the list's header (32 px into it) sits right under the heading
View.FINDS_SHOWN = 40 -- the best this many go to the session; the rest are counted (#484)
View.MAX_PAGES = 40 -- a sweep reads up to 20,000 rows per group (the default browse stops at 10 pages)
View.READY_HOLD = 3 -- seconds a lookup that made the card buyable holds checks (#273)
View.COLORS = { dim = "ff9d9d9d", good = "ff1eff00", bad = "ffff4040", hint = "ffffcc33", warn = "ffff9933",
  new = "ff7fb2ff" }
View.QUALITY = { [0] = "ff9d9d9d", "ffffffff", "ff1eff00", "ff0070dd", "ffa335ee", "ffff8000", "ffe6cc80" }
View.PRICE_SORT = { { sortOrder = 0, reverseSort = false }, { sortOrder = 1, reverseSort = false } }
View.CONFIRM_WAIT, View.CONFIRM_POLL = 12, 0.25

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end
local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g, h, i, j, k = pcall(fn, ...)
  if not ok then return nil end
  return a, b, c, d, e, f, g, h, i, j, k
end
local function keyText(key)
  return string.format("%s:%s:%s", tostring(key.itemID), tostring(key.itemLevel or 0), tostring(key.itemSuffix or 0))
end

function View.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, offset = 0, candidates = {},
    looked = {}, qty = {}, dropped = {}, passed = {}, capped = {}, sweeps = {}, tested = {} }, View)
end

function View:flip()
  local addon = self.addon
  if not addon.vendorFlip then addon.vendorFlip = ns.VendorFlip.new({}, ns.VendorSellData) end
  return addon.vendorFlip
end

function View:api() return self.addon.snipeAPI end
function View:browseAPI() return self.addon.browseAPI end
function View:postingAPI() return self.addon.postingAPI end

function View:now()
  local f = self.env.GetServerTime
  return type(f) == "function" and f() or 0
end

function View:fineTime()
  local t = self.env.GetTime and self.env.GetTime()
  return tonumber(t) or self:now()
end

-- The client's own sell price (C_Item.GetItemInfo's 11th value), for an item the list doesn't have.
function View:clientPrice(id)
  local items = self.env.C_Item
  local get = items and items.GetItemInfo or self.env.GetItemInfo
  local r = { try(get, id) }
  return r[11]
end

-- Vendor price each and status, the shape VendorFlip.finds takes.
function View:valueOf(id)
  local flip = self:flip()
  if flip:listPrice(id) == nil then return flip:valueOf(id, self:clientPrice(id)) end
  return flip:valueOf(id)
end

-- The item's name and quality, from the auction house's key info or the item name list.
function View:nameOf(key)
  local ah = self.env.C_AuctionHouse
  local info = ah and try(ah.GetItemKeyInfo, key)
  if type(info) == "table" and info.itemName then return info.itemName, info.quality, info.isCommodity end
  local items = self.env.C_Item
  local name = items and try(items.GetItemNameByID, key.itemID)
  return name or ("item " .. tostring(key.itemID)), nil, nil
end

-- Browse query for one group: every item of its classes, cheapest first.
function View.query(group)
  return { searchString = "", filters = {}, itemClassFilters = group.filters, sorts = View.PRICE_SORT }
end

-- Building ----------------------------------------------------------------------------------------------------

function View:build(f, x, y, width, height)
  local env, w = self.env, self.window
  local panel = env.CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  panel:SetSize(width, height)
  panel:EnableMouseWheel(true)
  panel:SetScript("OnMouseWheel", function(_, delta) self:wheel(delta) end)
  self.panel, self.width = panel, width

  local box = env.CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
  box:SetSize(20, 20)
  box:SetPoint("TOPLEFT", panel, "TOPLEFT", -2, -4)
  box:SetScript("OnClick", function(b) self:setOn(b:GetChecked()) end)
  ns.Window.tooltip(env, box, "Sweep the whole AH", "While sniping runs, browse every item's cheapest listing "
    .. "and show the ones under what a merchant pays.")
  local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("LEFT", box, "RIGHT", 2, 0)
  label:SetText("Sweep the whole AH")
  self.onBox = box

  local pctLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  pctLabel:SetPoint("LEFT", label, "RIGHT", 16, 0)
  pctLabel:SetText("Min profit %")
  local pct = env.CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  pct:SetSize(36, 20)
  pct:SetPoint("LEFT", pctLabel, "RIGHT", 8, 0)
  pct:SetAutoFocus(false)
  pct:SetScript("OnEscapePressed", function(b) b.cancel = true; b:ClearFocus() end)
  pct:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
  pct:SetScript("OnEditFocusLost", function(b)
    local cancel = b.cancel
    b.cancel = nil
    if not cancel then self:setMinPct(b:GetText()) end
    self:render()
  end)
  ns.Window.tooltip(env, pct, "Min profit %", "Only flips that make at least this much, as a % of what you pay. "
    .. "20 means a 1g buy must sell to a vendor for 1g 20s or more.")
  self.pctInput = pct

  -- On the heading's line, right end: the top row has no room beside Min profit % in a narrow list (#508).
  local sweep = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sweep:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -24, -34)
  sweep:SetJustifyH("RIGHT")
  self.sweepText = sweep

  local heading = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  heading:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -34)
  heading:SetText("UNDER VENDOR PRICE, LAST SWEEP")

  local list = env.CreateFrame("Frame", nil, panel)
  list:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -View.TOP_ROWS)
  list:SetSize(width, height - View.TOP_ROWS - 24)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta) self:wheel(delta) end)
  self.list = list
  self.rows = w:buildRows(list, View.COLUMNS, function() end,
    function(offset) self.offset = offset; self:render() end, nil, 16)
  for _, cells in ipairs(self.rows) do
    for _, cell in ipairs(cells) do
      if cell.SetWordWrap then cell:SetWordWrap(false) end
    end
  end

  local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  empty:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -View.TOP_ROWS - 62) -- under the header row, as in other views
  empty:SetWidth(width - 40)
  empty:SetJustifyH("LEFT")
  self.empty = empty

  local footer = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  footer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 6)
  footer:SetWidth(width - 24)
  footer:SetJustifyH("LEFT")
  footer:SetText(color(View.COLORS.dim, "Vendor pays: Better AH's vendor price list. Proven: a merchant paid it. "
    .. "Once one pays less, the item is skipped."))
  self.footer = footer
  return panel
end

function View:layoutPanes(listWidth)
  self.width = listWidth
  self.panel:SetWidth(listWidth)
  self.list:SetWidth(listWidth)
  ns.Window.layoutRows(self.rows, self.list, ns.Window.fitColumns(View.COLUMNS, listWidth, true, 1), listWidth)
  self.empty:SetWidth(listWidth - 40)
  self.footer:SetWidth(listWidth - 24)
end

function View:show() self:render() end

function View:hide()
  local engine = self.window.snipeEngine
  if engine then engine:hideCard() end
end

function View:wheel(delta)
  local engine = self.window.snipeEngine
  if engine and engine:cardShown() and engine:top() then return engine:buy("the mouse wheel") end
  self.offset = math.max(0, self.offset - delta * 3)
  self:render()
end

function View:setOn(on)
  self:flip().store.on = on and true or false
  if not on then self.candidates, self.looked = {}, {} end
  local engine = self.window.snipeEngine
  if engine then engine:refresh() else self:render() end
end

function View:setMinPct(text)
  local ok = self:flip():setMinPct((tostring(text or ""):gsub("[%s%%]", "")))
  if ok then
    -- A new min: what was found before is sorted again at the next sweep; finds under it leave now.
    self:prune()
    if self.window.snipeEngine then self.window.snipeEngine:refresh() end
  end
end

-- Drawing -----------------------------------------------------------------------------------------------------

-- The rows: every candidate of the last sweeps, most profit % first.
function View:rowsShown()
  local out = {}
  for k, c in pairs(self.candidates) do
    if not self.dropped[k] then out[#out + 1] = c end
  end
  table.sort(out, function(a, b)
    if a.pct ~= b.pct then return a.pct > b.pct end
    return a.id < b.id
  end)
  return out
end

function View.statusText(status, looked)
  local c = View.COLORS
  if status == "skipped" then return color(c.warn, "skipped: a merchant paid less") end
  if status == "proven" then return color(c.good, "proven") end
  return color(c.new, looked and "new: not sold yet" or "new")
end

function View:render()
  if not self.panel then return end
  local engine = self.window.snipeEngine
  if engine then engine:dirty() end
  local flip = self:flip()
  self.onBox:SetChecked(flip.store.on and true or false)
  if not (self.pctInput.HasFocus and self.pctInput:HasFocus()) then
    self.pctInput:SetText(tostring(flip:minPct()))
  end
  local rows = self:rowsShown()
  local visible = #self.rows
  self.offset = math.max(0, math.min(self.offset, math.max(0, #rows - visible)))
  ns.Window.syncScrollBar(self.rows.scrollBar, self.offset, #rows)
  for r = 1, visible do
    local cells, c = self.rows[r], rows[r + self.offset]
    if c then
      cells[1]:SetText(color(c.quality and View.QUALITY[c.quality] or "ffffffff", c.name)
        .. (c.quantity > 1 and color(View.COLORS.dim, " x" .. c.quantity) or ""))
      cells[2]:SetText(ns.Money.short(c.price))
      cells[3]:SetText(ns.Money.short(c.vendor))
      cells[4]:SetText(color(View.COLORS.good, string.format("+%d%%", math.floor(c.pct))))
      cells[5]:SetText(View.statusText(c.status, self.looked[keyText(c.itemKey)] ~= nil))
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.button:Hide()
    end
  end
  local every = engine and engine:everyByKey() or {}
  local last = self.lastSweep
  self.sweepText:SetText(color(View.COLORS.dim, (flip.store.on and every["vendor:1"]
    and ("Every " .. ns.SnipeEngine.everyText(every["vendor:1"], true) .. "  ·  ") or "")
    .. (last and string.format("last %s items", last.items) or "not swept yet")))
  self.empty:SetShown(#rows == 0)
  self.empty:SetText(not flip.store.on and "Tick Sweep the whole AH, then press Start."
    or self.running and "Nothing under vendor price yet." or "Press Start to sweep the auction house.")
  if self.window.model.view == "vendorflip" then self:renderDetail() end
  if self.window.snipeHub then self.window.snipeHub:render() end
end

function View:renderDetail()
  local w = self.window
  local engine = w.snipeEngine
  if engine and (engine.running or engine:hasSession()) then return engine:showCard() end
  if engine then engine:hideCard() end
  w.detailTitle:SetText("Vendor flipping")
  w.detailBody:SetText("Buys auctions priced under what a merchant pays. Sell them at any merchant with the "
    .. "Flips panel.\n\nPress Start to sweep.")
end

-- In the snipe session (#493) ---------------------------------------------------------------------------------

-- One rule per group of item classes while the sweep is ticked. Only the first counts on the tab ("Vendor 1"):
-- the groups are one sweep to the player. Weight: the profit the group's last sweep found, at least 1.
function View:engineRules()
  local out = {}
  if not self:flip().store.on then return out end
  for i, g in ipairs(View.GROUPS) do
    local found = self.sweeps[i] and self.sweeps[i].profit or 0
    out[#out + 1] = { key = "vendor:" .. i, group = g, index = i, watch = i > 1,
      weight = ns.SnipeQueue.weight({ kind = "vendor", profit = found }) }
  end
  return out
end

function View:engineCount()
  if not self:flip().store.on then return nil end
  return "the vendor sweep"
end

function View:engineBegin(run, engine)
  self.engine, self.run, self.running = engine, run, true
  self.candidates, self.looked, self.qty, self.dropped, self.sweeps = {}, {}, {}, {}, {}
  self.passed, self.capped = {}, {}
  self.readyAt, self.freshening, self.buying, self.quoting = nil, nil, nil, nil
end

function View:engineEnd()
  if not self.running then return end
  self.running, self.run = false, nil
  -- A quote still out is cancelled: Stop must not buy, and a quote left open blocks every AH buy.
  local api = self:browseAPI()
  if api and (self.quoting or self.buying) then api:cancelCommodity() end
  self.quoting, self.buying = nil, nil
  self.looked = {}
end

function View:engineBusy()
  return self.buying ~= nil or self.quoting ~= nil
end

function View.engineHeld()
  return 0
end

function View:engineHold()
  if not self.running then return nil end
  if self.buying or self.quoting then return "a buy waits for its answer" end
  if self.freshening then return "reading the next buy's item again" end
  if self.readyAt and self:fineTime() - self.readyAt < View.READY_HOLD then return ns.SnipeView.READY end
  return nil
end

-- One group's sweep: every page of its browse, then the finds under vendor price.
function View:engineCheck(rule, run, done)
  local api = self:api()
  if not (api and api.browse) then return done("the auction house closed") end
  api:browse(View.query(rule.group), function(results, why, pages)
    if not self.running or self.run ~= run then return end
    if not results then return done(why or "no answer from the auction house") end
    self:swept(rule.index, results, pages)
    if pages and pages >= View.MAX_PAGES and not self.capped[rule.index] then
      self.capped[rule.index] = true
      self:say(string.format("Vendor sweep of %s stopped at %d pages: the dearest items weren't read.",
        View.GROUPS[rule.index].name, pages))
    end
    done(nil)
    -- The best find not read yet is looked up now, so it is ready to buy by the time you look.
    local top = self:bestUnread()
    if top then self:freshen(top) end
  end, nil, View.MAX_PAGES)
end

-- Keeps a group's finds (replacing its last ones) and what the sweep read.
function View:swept(index, results, pages)
  local flip = self:flip()
  local found = ns.VendorFlip.finds(results, function(id) return self:valueOf(id) end, flip:minPct())
  for k, c in pairs(self.candidates) do
    if c.group == index then
      self.candidates[k], self.looked[k] = nil, nil
      -- A new sweep may show new cheap listings: only a Pass lasts the session.
      if not self.passed[k] then self.dropped[k] = nil end
    end
  end
  local profit = 0
  for _, f in ipairs(found) do
    local k = keyText(f.itemKey)
    f.group, f.at = index, self:now()
    f.name, f.quality, f.commodity = self:nameOf(f.itemKey)
    self.candidates[k] = f
    profit = math.max(profit, f.profit)
  end
  self.sweeps[index] = { items = #results, pages = pages, finds = #found, profit = profit, at = self:now() }
  local items = 0
  for _, s in pairs(self.sweeps) do items = items + s.items end
  self.lastSweep = { items = items, at = self:now() }
  if self.engine and #found > 0 then
    self.engine:say(string.format("Vendor sweep of %s: %d items, %d under vendor price.", View.GROUPS[index].name,
      #results, #found))
  end
end

-- Drops candidates and lookups the min % no longer lets through.
function View:prune()
  local minPct = self:flip():minPct()
  for k, c in pairs(self.candidates) do
    if c.profit * 100 < minPct * c.price then self.candidates[k], self.looked[k] = nil, nil end
  end
end

-- The best candidate whose listings haven't been read, or nil.
function View:bestUnread()
  local best
  for k, c in pairs(self.candidates) do
    -- By gold profit, as the session ranks the card (SnipeQueue.rank): the card's top is read first (#509).
    if not self.looked[k] and not self.dropped[k] and (not best or c.profit > best.profit) then best = c end
  end
  return best
end

-- The quantity to buy of a stackable: what was chosen, kept within the units that pay.
function View:quantityOf(id, pays)
  local n = tonumber(self.qty[id]) or pays
  return math.max(1, math.min(pays, n))
end

-- Test buy (#519): until a merchant has paid for an item, one unit (or one auction) of it is bought, so a
-- wrong vendor price costs one unit and not a stack.
function View:testing(id)
  local _, status = self:valueOf(id)
  return status ~= "proven"
end

-- A test unit is still waiting to be sold (or a test buy got no answer and may have gone through): nothing
-- more of the item until a merchant has paid for it.
function View:waitingTest(id)
  return self:testing(id) and (self:flip():held(id) > 0 or self.tested[id] == true)
end

-- An item a merchant paid less for: not bought at all.
function View:skipped(id)
  local _, status = self:valueOf(id)
  return status == "skipped"
end

-- The units of a read stackable one buy may take: those that pay, within Max per buy (#511), 1 while testing.
function View:limitOf(look, id)
  local maxBuy = ns.SnipeView and ns.SnipeView.settings(self.addon).maxBuy or 0
  local n = look.pays
  if id and self:testing(id) then n = math.min(n, 1) end
  if maxBuy > 0 then
    while n > 0 and (ns.VendorFlip.costOf(look.listings, n) or 0) > maxBuy do n = n - 1 end
  end
  return n
end

-- Finds: a looked-up single item gives one find per auction that pays; a looked-up stackable one find of the
-- chosen quantity; a candidate not read yet one find at its browse price (bought after a read).
function View:engineFinds()
  local out = {}
  if not self.running then return out, 0 end
  local flip = self:flip()
  local minPct = flip:minPct()
  for k, c in pairs(self.candidates) do
    local look = self.looked[k]
    if not self.dropped[k] and not self:skipped(c.id) and not self:waitingTest(c.id) then
      local testing = self:testing(c.id)
      if look and look.commodity then
        -- Units that pay at today's min % (the min may have been raised since the read).
        look.pays = ns.VendorFlip.unitsThatPay(look.listings, c.vendor, minPct)
        look.limit = self:limitOf(look, c.id)
        if look.limit > 0 then
          local n = self:quantityOf(c.id, look.limit)
          local cost = ns.VendorFlip.costOf(look.listings, n)
          if cost then
            -- The id carries n and cost: a card that changed is shown again, never bought unseen (#267).
            local id = string.format("vendor:c:%d:%d:%d", c.id, n, cost)
            out[#out + 1] = { id = id, name = c.name, price = cost, at = c.at, ref = c, n = n,
              itemKey = c.itemKey, profit = ns.SnipeQueue.profitOf({ kind = "vendor", vendor = c.vendor,
                price = cost, count = n }) }
          end
        end
      elseif look then
        local auctions = look.auctions
        if testing then
          -- The test buy takes the cheapest auction.
          auctions = {}
          for i, a in ipairs(look.auctions) do auctions[i] = a end
          table.sort(auctions, function(x, y) return x.unit < y.unit end)
        end
        for _, a in ipairs(auctions) do
          if a.unit < c.vendor and (c.vendor - a.unit) * 100 >= minPct * a.unit then
            out[#out + 1] = { id = "vendor:a:" .. a.auctionID, name = c.name, price = a.unit, at = c.at, ref = c,
              auction = a, itemKey = look.itemKey or c.itemKey, link = a.link,
              profit = ns.SnipeQueue.profitOf({ kind = "vendor", vendor = c.vendor, price = a.unit }) }
            if testing then break end
          end
        end
      else
        out[#out + 1] = { id = "vendor:k:" .. k, name = c.name, price = c.price, at = c.at, ref = c, unread = true,
          itemKey = c.itemKey,
          profit = ns.SnipeQueue.profitOf({ kind = "vendor", vendor = c.vendor, price = c.price }) }
      end
    end
  end
  local total = #out
  if #out > View.FINDS_SHOWN then
    ns.SnipeQueue.rank(out)
    for i = #out, View.FINDS_SHOWN + 1, -1 do out[i] = nil end
  end
  return out, total
end

function View:engineFresh(find)
  if find.unread then return false end
  if find.n then return true end -- a commodity buy quotes first
  local api = self:api()
  return not (api and api.fresh) or api:fresh(find.itemKey)
end

function View:engineFreshen(find)
  return self:freshen(find.ref)
end

-- A stackable's card still costs what it shows; else it is shown again, not bought.
function View:engineStill(find)
  if not find.n then return true end
  local look = self.looked[keyText(find.ref.itemKey)]
  local n = look and self:quantityOf(find.ref.id, look.limit or look.pays)
  local cost = look and n and ns.VendorFlip.costOf(look.listings, n)
  if cost == find.price and n == find.n then return true end
  return false, "The card changed. Check it, then buy."
end

-- Reads a candidate's listings: whether it is a stackable, and what pays.
function View:freshen(c)
  if self.freshening or not c then return end
  local api = self:api()
  if not (api and api.auctions) then return end
  local k = keyText(c.itemKey)
  self.freshening = k
  if self.engine then self.engine:note("Looking it up...") end
  local run, engine = self.run, self.engine
  api:auctions(c.itemKey, function(listings, why)
    self.freshening = nil
    if not self.running or self.run ~= run then return end
    if not listings then
      if engine then engine:note("Not read: " .. tostring(why or "no answer") .. ".") end
    else
      self:read(k, c, listings)
    end
    if engine then engine:refresh() end
  end, true, true)
  if engine then engine:refresh() end
end

-- Keeps what a read found: { commodity, listings, pays } for a stackable, { auctions } for single items. A read
-- that finds nothing paying drops the candidate.
function View:read(k, c, listings)
  local minPct = self:flip():minPct()
  local commodity = #listings > 0 and listings[1].auctionID == nil
  if commodity then
    local rows = {}
    for _, l in ipairs(listings) do
      rows[#rows + 1] = { unitPrice = l.unit, quantity = math.max(0, (l.count or 0) - (l.ownCount or 0)) }
    end
    local pays = ns.VendorFlip.unitsThatPay(rows, c.vendor, minPct)
    self.looked[k] = { commodity = true, listings = rows, pays = pays }
    if pays == 0 then self.dropped[k] = true end
  else
    local auctions = {}
    for _, l in ipairs(listings) do
      if l.auctionID and (l.ownCount or 0) == 0 and l.unit < c.vendor
        and (c.vendor - l.unit) * 100 >= minPct * l.unit then
        auctions[#auctions + 1] = { auctionID = l.auctionID, unit = l.unit, link = l.link }
      end
    end
    self.looked[k] = { auctions = auctions }
    if #auctions == 0 then self.dropped[k] = true end
  end
  if not self.dropped[k] then self.readyAt = self:fineTime() end
end

function View:say(text)
  local engine = self.engine or self.window.snipeEngine
  if engine then engine:say(text) end
end

function View:enginePass(find)
  local k = keyText(find.ref.itemKey)
  self.dropped[k], self.passed[k] = true, true
  self:say(string.format("Passed %s.", find.name))
end

-- The card: buyout, vendor pays, profit %; a stackable adds the quantity box (qty). A test buy says so (#519).
function View:engineCard(find)
  local card = self:cardOf(find)
  if card and card.what == "new" then
    card.lines[#card.lines + 1] = color(View.COLORS.hint, "Test buy: just 1 until a merchant pays for it.")
  end
  return card
end

function View:cardOf(find)
  local c, col = find.ref, View.COLORS
  local _, status = self:valueOf(c.id)
  local what = status == "proven" and "proven" or "new"
  if find.unread then
    return { what = what, buy = "Buy for " .. money(find.price), lines = {
      color(col.dim, "Cheapest: ") .. money(find.price) .. (c.quantity > 1 and " each" or ""),
      color(col.dim, "Vendor pays: ") .. money(c.vendor) .. (c.quantity > 1 and " each" or ""),
      color(col.hint, "Looking it up before it can be bought."),
    } }
  end
  if find.n then
    local look = self.looked[keyText(c.itemKey)]
    local _, pct = ns.VendorFlip.profit(find.price, find.n, c.vendor)
    return { what = what, buy = string.format("Buy %d for %s", find.n, money(find.price)),
      qty = { n = find.n, max = look and (look.limit or look.pays) or find.n,
        label = string.format("Buy how many (%d pay)", look and look.pays or find.n) }, lines = {
        color(col.dim, "Buyout: ") .. money(find.price) .. color(col.dim, string.format(" (%d)", find.n)),
        color(col.dim, "Vendor pays: ") .. money(c.vendor * find.n),
        color(col.dim, "Profit %: ") .. color(col.good, string.format("+%d%%", math.floor(pct or 0))),
      } }
  end
  local _, pct = ns.VendorFlip.profit(find.price, 1, c.vendor)
  return { what = what, buy = "Buy for " .. money(find.price), lines = {
    color(col.dim, "Buyout: ") .. money(find.price),
    color(col.dim, "Vendor pays: ") .. money(c.vendor),
    color(col.dim, "Profit %: ") .. color(col.good, string.format("+%d%%", math.floor(pct or 0))),
  } }
end

-- The quantity box changed: within 1 and the units that pay.
function View:engineSetQty(find, n)
  local look = find.ref and self.looked[keyText(find.ref.itemKey)]
  if not (look and look.commodity) then return end
  n = tonumber(n)
  if not n then return end
  self.qty[find.ref.id] = math.max(1, math.min(look.limit or look.pays, math.floor(n)))
end

function View:after(seconds, fn)
  local timer = self.env.C_Timer
  if timer and timer.After then timer.After(seconds, fn) end
end

-- Buys a find inside a click or notch: the game call goes first (#130).
function View:engineBuy(find, how)
  if not self.running or self:engineBusy() then return end
  if find.unread then return self:freshen(find.ref) end
  if find.n then return self:buyCommodity(find) end
  return self:buyItem(find, how)
end

function View:buyItem(find, how)
  local api, engine = self:api(), self.engine
  if not api then return end
  if not api:fresh(find.itemKey) then return self:freshen(find.ref) end
  if not api:ready() then
    if engine then
      engine:wantBuy()
      engine:note("Wait: the auction house is still answering.")
      engine:refresh()
    end
    return
  end
  local k = keyText(find.ref.itemKey)
  self.buying = find
  api:buy(find.auction.auctionID, find.price, function(bought, why, kind)
    if self.buying == find then self.buying = nil end
    if bought then
      self:booked(find.ref, 1, find.price, find.link)
      self:dropAuction(k, find.auction.auctionID)
    elseif kind == "unknown" then
      self:say("No answer from the auction house. It may have gone through: check your mail.")
      if self:testing(find.ref.id) then self.tested[find.ref.id] = true end
      self:dropAuction(k, find.auction.auctionID)
    elseif kind == "unsent" then
      if engine then engine:note("Not sent: " .. tostring(why) .. ".") end
    else
      if engine then engine:missed() end
      self:say(string.format("Not bought: %s %s.", find.name, tostring(why)))
      if kind == "gone" then self.looked[k] = nil else self:dropAuction(k, find.auction.auctionID) end
    end
    if engine then engine:refresh() end
  end, how)
  if engine then engine:refresh() end
end

function View:dropAuction(k, auctionID)
  local look = self.looked[k]
  if not (look and look.auctions) then return end
  for i, a in ipairs(look.auctions) do
    if a.auctionID == auctionID then table.remove(look.auctions, i) break end
  end
  if #look.auctions == 0 then self.dropped[k] = true end
end

function View:buyCommodity(find)
  local api, engine, posting = self:browseAPI(), self.engine, self:postingAPI()
  if not api then return end
  if posting and posting.ready and not posting:ready() then
    if engine then
      engine:wantBuy()
      engine:note("Wait: the auction house is still answering.")
      engine:refresh()
    end
    return
  end
  local why = api:blocked() or (api.lateCommodity and "the last buy's answer hasn't come yet")
  if why then
    if engine then
      engine:note("Not sent: " .. why .. ".")
      engine:refresh()
    end
    return
  end
  local c, n, planned = find.ref, find.n, find.price
  local k, run, token = keyText(c.itemKey), self.run, {}
  self.quoting = token
  -- Within the planned total and every unit under what a merchant pays.
  local function fine(unit, total)
    return unit and tonumber(total) and total <= planned and (tonumber(unit) or 0) < c.vendor
  end
  api:quoteCommodity(c.id, n, function(unit, total)
    if self.buying == token then
      if fine(unit, total) then token.total = total return end
      self.buying = nil
      api:cancelCommodity()
      self:say(string.format("Not bought: %d %s now cost %s, not %s.", n, c.name, money(total or 0), money(planned)))
      self.looked[k] = nil
      return self:refreshEngine()
    end
    if self.quoting ~= token then
      -- Stopped (or started again) while the quote was out: nothing may be bought on it.
      if self.buying ~= token then api:cancelCommodity() end
      return
    end
    self.quoting = nil
    if not unit then
      self:say(string.format("Not bought: %s.", tostring(total)))
      self.looked[k] = nil
      return self:refreshEngine()
    end
    if not fine(unit, total) then
      api:cancelCommodity()
      self:say(string.format("Not bought: %d %s now cost %s, not %s.", n, c.name, money(total), money(planned)))
      self.looked[k] = nil
      return self:refreshEngine()
    end
    self.buying = token
    self:refreshEngine()
    self:confirmWhenReady(api, token, function(bought, reason)
      if self.buying == token then self.buying = nil end
      if bought then
        self:booked(c, n, token.total or total)
      elseif reason == "no answer from the auction house" then
        self:say("No answer from the auction house. It may have gone through: check your mail.")
        if self:testing(c.id) then self.tested[c.id] = true end
      else
        if self.engine then self.engine:missed() end
        self:say("Not bought: " .. tostring(reason) .. ".")
      end
      -- Read again before the next buy of this item: what is left changed.
      self.looked[k] = nil
      if self.running and self.run == run and not self:waitingTest(c.id) then self:freshen(c) end
      self:refreshEngine()
    end, 0)
  end, "Vendor flip")
  self:refreshEngine()
end

function View:refreshEngine()
  if self.engine then self.engine:refresh() end
end

function View:confirmWhenReady(api, token, done, tries)
  if self.buying ~= token then return end
  local posting = self:postingAPI()
  if posting and not posting:ready() then
    if tries >= View.CONFIRM_WAIT then
      api:cancelCommodity()
      return done(false, "the auction house stayed busy")
    end
    return self:after(View.CONFIRM_POLL, function() self:confirmWhenReady(api, token, done, tries + 1) end)
  end
  api:confirmCommodity(done)
end

-- Records a buy as flips held (sold at a merchant with the Flips panel), in Purchases and the Ledger.
function View:booked(c, n, total, link)
  local now = self:now()
  self:flip():bought(c.id, n, total)
  if self.addon.purchases then self.addon.purchases:bought(c.id, link, n, total, now) end
  if self.addon.ledgerAPI then self.addon.ledgerAPI:bought(c.id, c.name, n, total, "Vendor flip") end
  local line = n > 1 and string.format("Bought %d %s for %s (vendor %s).", n, c.name, money(total),
    money(c.vendor * n)) or string.format("Bought %s for %s (vendor %s).", c.name, money(total), money(c.vendor))
  if self.engine then self.engine:bought(total, line, n) end
end

ns.VendorFlipView = View
return View
