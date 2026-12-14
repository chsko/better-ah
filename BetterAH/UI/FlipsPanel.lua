-- The Flips panel (#494): beside the merchant window while flips (items vendor sniping bought, #493) are in the
-- bags. "Sell N flips" sells only bag slots holding flips, never more units of an item than were bought, inside
-- the click. What the merchant paid is learned (VendorFlip:sold records it): an item paid less than its list
-- price is skipped by the Vendor sweep from then on. The sale goes to the Ledger as income.
-- Pure parts (sell plan, payouts) are in Core/VendorFlip.lua. Needs the real client to verify.
local _, ns = ...
ns = ns or {}

local Panel = {}
Panel.__index = Panel

Panel.EVENTS = { "MERCHANT_SHOW", "MERCHANT_CLOSED", "BAG_UPDATE_DELAYED", "UI_ERROR_MESSAGE" }
Panel.BAGS = 4 -- backpack (0) and bags 1-4
Panel.WIDTH = 300
Panel.ROWS = 8
Panel.ROW_HEIGHT = 16
Panel.LINES = 6 -- result lines kept from the last sale
Panel.POLL = 0.2 -- seconds between checks of a slot's sale
Panel.WAIT = 3 -- seconds one slot's sale may take; still in the bags then, it is left unsold
Panel.COLUMNS = { { "Item", 8, 118, "LEFT" }, { "Paid", 128, 52 }, { "Vendor pays", 182, 60 }, { "Profit", 244, 48 } }
Panel.COLORS = { dim = "ff9d9d9d", good = "ff1eff00", bad = "ffff4040", gold = "ffffd100" }
Panel.NOTE = "Only items vendor sniping bought."

local function money(copper) return ns.Money.format(copper or 0) end
-- A profit or loss: Money.format shows "0c" for anything under 1c.
local function signed(copper)
  copper = copper or 0
  if copper < 0 then return "-" .. money(-copper) end
  return money(copper)
end
local function color(c, text) return "|c" .. c .. text .. "|r" end

function Panel.new(env, addon)
  return setmetatable({ env = env, addon = addon, lines = {} }, Panel)
end

function Panel:flip() return self.addon.vendorFlip end

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g, h, i, j, k = pcall(fn, ...)
  if ok then return a, b, c, d, e, f, g, h, i, j, k end
  return nil
end

function Panel:clientPrice(id)
  local item = self.env.C_Item
  return item and select(11, try(item.GetItemInfo, id)) or nil
end

function Panel:priceOf(id)
  local flip = self:flip()
  return flip and flip:sellEach(id, self:clientPrice(id))
end

-- The item's name, or nil while the client hasn't loaded it.
function Panel:rawName(id)
  local item = self.env.C_Item
  return item and try(item.GetItemNameByID, id) or nil
end

function Panel:nameOf(id)
  return self:rawName(id) or ("item " .. tostring(id))
end

-- One bag slot: item ID and count, or nil.
function Panel:slotInfo(bag, slot)
  local c = self.env.C_Container
  local info = c and try(c.GetContainerItemInfo, bag, slot)
  if type(info) ~= "table" or not info.itemID then return nil end
  return info.itemID, info.stackCount or 1
end

-- Every slot holding an item vendor sniping bought: { { bag, slot, id, count } }.
function Panel:bags()
  local c, flip, out = self.env.C_Container, self:flip(), {}
  if not (c and flip) then return out end
  local held = flip:heldAll()
  for bag = 0, Panel.BAGS do
    for slot = 1, try(c.GetContainerNumSlots, bag) or 0 do
      local id, count = self:slotInfo(bag, slot)
      if id and held[id] then out[#out + 1] = { bag = bag, slot = slot, id = id, count = count } end
    end
  end
  return out
end

function Panel:plan()
  local flip = self:flip()
  if not flip then return { slots = {}, items = {}, n = 0, paid = 0, vendor = 0, profit = 0 } end
  return flip:sellPlan(self:bags(), function(id) return self:priceOf(id) end)
end

function Panel:money()
  return try(self.env.GetMoney) or 0
end

-- Drawing ------------------------------------------------------------------------------------------------------

function Panel.text(_, parent, x, y, width, justify, font)
  local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  t:SetWidth(width)
  t:SetJustifyH(justify or "RIGHT")
  t:SetWordWrap(false)
  return t
end

function Panel:build()
  if self.frame then return self.frame end
  local env = self.env
  local parent = env.MerchantFrame or env.UIParent
  local f = env.CreateFrame("Frame", "BetterAHFlipsFrame", parent, "InsetFrameTemplate")
  self.frame = f
  f:SetSize(Panel.WIDTH, 120)
  f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 4, -24)
  f:Hide()
  self:text(f, 8, -8, 180, "LEFT", "GameFontNormal"):SetText("Better AH · Flips")
  self:text(f, 190, -10, 102, "RIGHT"):SetText(color(Panel.COLORS.dim, "in your bags"))
  self.heads = {}
  for c, col in ipairs(Panel.COLUMNS) do
    self.heads[c] = self:text(f, col[2], -30, col[3], col[4])
    self.heads[c]:SetText(color(Panel.COLORS.dim, col[1]))
  end
  self.rows = {}
  for i = 1, Panel.ROWS do
    local y, cells = -30 - i * Panel.ROW_HEIGHT, {}
    for c, col in ipairs(Panel.COLUMNS) do cells[c] = self:text(f, col[2], y, col[3], col[4]) end
    self.rows[i] = cells
  end
  self.totals = {}
  for c, col in ipairs(Panel.COLUMNS) do self.totals[c] = self:text(f, col[2], 0, col[3], col[4]) end
  local b = env.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  b:SetSize(Panel.WIDTH - 16, 24)
  b:SetScript("OnClick", function() self:sell() end)
  self.sellButton = b
  self.note = self:text(f, 8, 0, Panel.WIDTH - 16, "LEFT")
  self.note:SetText(color(Panel.COLORS.dim, Panel.NOTE))
  self.lastHead = self:text(f, 8, 0, Panel.WIDTH - 16, "LEFT")
  self.lastHead:SetText(color(Panel.COLORS.dim, "LAST SALE"))
  self.lastLines = {}
  self.more = self:text(f, 8, 0, Panel.WIDTH - 16, "LEFT")
  for i = 1, Panel.LINES do
    local t = self:text(f, 8, 0, Panel.WIDTH - 16, "LEFT")
    t:SetWordWrap(true)
    self.lastLines[i] = t
  end
  return f
end

local function place(region, f, y)
  region:ClearAllPoints()
  region:SetPoint("TOPLEFT", f, "TOPLEFT", region.x or 8, y)
end

function Panel:render()
  local f = self:build()
  if not self.atMerchant then return f:Hide() end
  -- A sale by hand (#523) keeps no item list: the bags show what is left.
  local plan = self.selling and not self.selling.manual and self.selling.plan or self:plan()
  self.shown = plan
  if plan.n == 0 and #self.lines == 0 then return f:Hide() end
  local shown = math.min(#plan.items, Panel.ROWS)
  for i, cells in ipairs(self.rows) do
    local item = i <= shown and plan.items[i]
    if item then
      local name = self:nameOf(item.id) .. (item.n > 1 and (" ×" .. item.n) or "")
      cells[1]:SetText(name)
      cells[2]:SetText(money(item.paid))
      cells[3]:SetText(money(item.vendor))
      cells[4]:SetText(color(item.profit >= 0 and Panel.COLORS.good or Panel.COLORS.bad, signed(item.profit)))
    end
    for _, cell in ipairs(cells) do
      if item then cell:Show() else cell:Hide() end
    end
  end
  for _, h in ipairs(self.heads) do
    if shown > 0 then h:Show() else h:Hide() end
  end
  local y = -30 - (shown + 1) * Panel.ROW_HEIGHT - 4
  if #plan.items > shown then
    place(self.more, f, y + 4)
    self.more:SetText(color(Panel.COLORS.dim, string.format("+%d more", #plan.items - shown)))
    self.more:Show()
    y = y - Panel.ROW_HEIGHT
  else
    self.more:Hide()
  end
  if shown == 0 then y = -30 end
  for c, col in ipairs(Panel.COLUMNS) do
    local t = self.totals[c]
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", f, "TOPLEFT", col[2], y)
    if plan.n > 0 then t:Show() else t:Hide() end
  end
  self.totals[1]:SetText(string.format("%d flip%s", plan.n, plan.n == 1 and "" or "s"))
  self.totals[2]:SetText(money(plan.paid))
  self.totals[3]:SetText(money(plan.vendor))
  self.totals[4]:SetText(color(plan.profit >= 0 and Panel.COLORS.good or Panel.COLORS.bad, signed(plan.profit)))
  y = y - Panel.ROW_HEIGHT - 4
  local b = self.sellButton
  if plan.n > 0 then
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", f, "TOPLEFT", 8, y)
    b:SetText(self.selling and "Selling..." or string.format("Sell %d flip%s for %s", plan.n,
      plan.n == 1 and "" or "s", money(plan.vendor)))
    b:SetEnabled(not self.selling)
    b:Show()
    y = y - 28
    place(self.note, f, y)
    self.note:Show()
    y = y - Panel.ROW_HEIGHT - 4
  else
    b:Hide()
    self.note:Hide()
  end
  if #self.lines > 0 then
    place(self.lastHead, f, y)
    self.lastHead:Show()
    y = y - Panel.ROW_HEIGHT
  else
    self.lastHead:Hide()
  end
  for i, t in ipairs(self.lastLines) do
    local line = self.lines[i]
    if line then
      t:SetText(line)
      place(t, f, y)
      t:Show()
      y = y - math.max(Panel.ROW_HEIGHT, (t:GetStringHeight() or 0) + 2)
    else
      t:Hide()
    end
  end
  f:SetHeight(-y + 8)
  f:Show()
end

-- Selling ------------------------------------------------------------------------------------------------------
-- One slot at a time: each sale's money is the change seen between its sell and its slot emptying, so what the
-- merchant paid is pinned to that item. A slot still in the bags is refused only when the game said so
-- (UI_ERROR_MESSAGE); a slot with no answer, or the merchant closed, is just not sold.

-- Why selling can't start now, or nil.
function Panel:cantSell()
  local env = self.env
  if not (env.C_Container and env.C_Container.UseContainerItem and env.C_Timer) then return "no bag API" end
  if try(env.SpellIsTargeting) then return "a spell is waiting for a target" end
  if try(env.CursorHasItem) then return "an item is on the cursor" end
  return nil
end

-- The click: the first flip goes to the merchant now, the rest one by one.
function Panel:sell()
  if self.selling or not self.atMerchant then return end
  local why = self:cantSell()
  if why then
    self.lines = { "Not sold: " .. why .. "." }
    return self:render()
  end
  local plan = self:plan()
  if plan.n == 0 then return self:render() end
  self.selling = { plan = plan, i = 0, done = {} }
  self:sellNext()
  self:render()
end

function Panel:after(seconds, fn)
  self.env.C_Timer.After(seconds, fn)
end

function Panel:sellNext()
  local s = self.selling
  if not s then return end
  s.i = s.i + 1
  local slot = s.plan.slots[s.i]
  if not slot or s.closed then return self:finish() end
  if s.manual then
    -- Sold by hand: the click already went to the merchant; only its answer is watched.
    slot.done = true
    s.cur = { slot = slot, before = slot.before, tries = 0, each = self:priceOf(slot.id) or 0 }
    return self:poll(s, s.cur)
  end
  local id, count = self:slotInfo(slot.bag, slot.slot)
  if id ~= slot.id or count ~= slot.count then
    s.done[#s.done + 1] = { slot = slot, result = "moved" }
    return self:sellNext()
  end
  s.cur = { slot = slot, before = self:money(), tries = 0, each = self:priceOf(slot.id) or 0 }
  pcall(self.env.C_Container.UseContainerItem, slot.bag, slot.slot)
  self:poll(s, s.cur)
end

function Panel:poll(s, cur)
  self:after(Panel.POLL, function()
    if self.selling ~= s or s.cur ~= cur then return end
    cur.tries = cur.tries + 1
    local slot = cur.slot
    local id, count = self:slotInfo(slot.bag, slot.slot)
    local gone = id ~= slot.id or (count or 0) < slot.count
    local gain = self:money() - cur.before
    local late = cur.tries * Panel.POLL >= Panel.WAIT
    local result
    if gone and gain > 0 then
      result = "sold"
    elseif gone and late then
      result = "unpaid"
    elseif not gone and cur.refused then
      result = "refused"
    elseif not gone and late then
      result = "unanswered"
    end
    if not result then return self:poll(s, cur) end
    s.done[#s.done + 1] = { slot = slot, result = result, gain = math.max(0, gain), each = cur.each }
    s.cur = nil
    self:sellNext()
  end)
end

-- The sale is over: what each item brought is recorded, its profit logged and put in the Ledger.
function Panel:finish()
  local s, flip = self.selling, self:flip()
  self.selling = nil
  if not (s and flip) then return self:render() end
  local items, order = {}, {}
  local function item(id)
    if not items[id] then
      items[id] = { id = id, n = 0, paid = 0, learn = true, refused = false, missed = 0, unpaid = 0 }
      order[#order + 1] = items[id]
    end
    return items[id]
  end
  for _, d in ipairs(s.done) do
    local it, slot = item(d.slot.id), d.slot
    if d.result == "sold" then
      -- A slot sold by hand (#523) may hold more units than vendor sniping bought: only the flips' share counts.
      local units = slot.units or slot.count
      local expected = (d.each or 0) * units
      -- More than the slot can bring is someone else's money too (another sale, a trade): capped, not learned.
      local paid = math.floor((d.gain or 0) * units / slot.count)
      if paid > expected then it.learn = false end
      it.n, it.paid = it.n + units, it.paid + math.min(paid, expected)
    elseif d.result == "unpaid" then
      -- Left the bags with no money (used or moved, not sold): still held, said below.
      it.unpaid = it.unpaid + slot.count
    elseif d.result == "refused" then
      it.refused = true
    elseif d.result == "unanswered" then
      it.missed = it.missed + slot.count
    end
  end
  local lines, n, paid, profit, missed, unpaid = {}, 0, 0, 0, 0, 0
  for _, it in ipairs(order) do
    local expected = self:priceOf(it.id)
    local name = self:nameOf(it.id)
    if it.n > 0 then
      local p = flip:sold(it.id, it.n, it.paid, it.learn)
      if p then
        n, paid, profit = n + it.n, paid + it.paid, profit + p
        local ledger = self.addon.ledgerAPI
        if ledger and ledger.vendorSold then ledger:vendorSold(it.id, self:rawName(it.id), it.n, it.paid) end
        local each = math.floor(it.paid / it.n + 0.5)
        if it.learn and expected and each < expected then
          lines[#lines + 1] = string.format("%s: merchant paid %s, not %s. Skipped from now on.", name,
            money(each), money(expected))
        end
      end
    elseif it.refused then
      flip:record(it.id, 0)
      lines[#lines + 1] = string.format("%s: the merchant won't buy it. Skipped from now on.", name)
    end
    missed, unpaid = missed + it.missed, unpaid + it.unpaid
  end
  local stamp = type(self.env.date) == "function" and (self.env.date("%H:%M") .. " ") or ""
  if n > 0 then
    local summary = string.format("Sold %d flip%s for %s, profit %s", n, n == 1 and "" or "s", money(paid),
      signed(profit))
    table.insert(lines, 1, stamp .. summary)
    -- Also in chat: the panel's lines go when the merchant closes.
    if type(self.env.print) == "function" then pcall(self.env.print, "Better AH: " .. summary .. ".") end
  end
  if unpaid > 0 then
    lines[#lines + 1] = string.format("%d left the bags with no money from the merchant: not counted.", unpaid)
  end
  if missed > 0 then lines[#lines + 1] = string.format("%d not sold: no answer from the merchant.", missed) end
  if s.closed and s.i <= #s.plan.slots then lines[#lines + 1] = "The merchant closed: the rest wasn't sold." end
  while #lines > Panel.LINES do table.remove(lines) end
  self.lines = lines
  self:render()
end

function Panel:onEvent(event, ...)
  if event == "MERCHANT_SHOW" then
    self.atMerchant = true
    if not self.selling then self.lines = {} end
    self:render()
  elseif event == "MERCHANT_CLOSED" then
    self.atMerchant = false
    if self.selling then self.selling.closed = true end
    if self.frame then self.frame:Hide() end
  elseif event == "UI_ERROR_MESSAGE" then
    -- Only the merchant's own refusal; any other error (out of range, bags full) is left to the timeout.
    local cur, message = self.selling and self.selling.cur, select(2, ...)
    local refusal = self.env.ERR_VENDOR_DOESNT_BUY
    if cur and refusal and message == refusal then cur.refused = true end
  elseif event == "BAG_UPDATE_DELAYED" then
    if self.atMerchant and not self.selling then self:render() end
  end
end

-- A slot used at a merchant without Sell flips (a right-click sale goes through C_Container.UseContainerItem,
-- docs/reference/forever-api.md): when it holds flips, its sale is watched and recorded as Sell flips does (#523).
-- The hook runs after the call; the slot still holds the item then, since the merchant answers later.
-- Clicks made while one is watched queue up behind it, each with the money seen at its click.
function Panel:onUse(bag, slot)
  local s = self.selling
  if not self.atMerchant or (s and not s.manual) then return end
  local flip = self:flip()
  local id, count = self:slotInfo(bag, slot)
  if not (flip and id and count) then return end
  -- Units already queued for this item aren't held any more by the time this one sells.
  local held = flip:held(id)
  for _, q in ipairs(s and s.plan.slots or {}) do
    if q.id == id and not q.done then held = held - q.units end
  end
  if held <= 0 then return end
  local units = math.min(count, held)
  local entry = { bag = bag, slot = slot, id = id, count = count, units = units, before = self:money() }
  if s then
    s.plan.slots[#s.plan.slots + 1] = entry
    s.plan.n = s.plan.n + units
    return
  end
  s = { plan = { slots = { entry }, n = units }, i = 0, done = {}, manual = true }
  self.selling = s
  self:sellNext()
  self:render()
end

function Panel.install(env, addon)
  local p = Panel.new(env, addon)
  local c = env.C_Container
  if c and type(c.UseContainerItem) == "function" and type(env.hooksecurefunc) == "function" then
    pcall(env.hooksecurefunc, c, "UseContainerItem", function(bag, slot) p:onUse(bag, slot) end)
  end
  local events = env.CreateFrame("Frame")
  for _, e in ipairs(Panel.EVENTS) do pcall(events.RegisterEvent, events, e) end
  events:SetScript("OnEvent", function(_, event, ...) p:onEvent(event, ...) end)
  addon.flipsPanel = p
  return p
end

ns.FlipsPanel = Panel
if CreateFrame then Panel.install(_G, ns) end
return Panel
