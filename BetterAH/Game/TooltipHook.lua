-- Tooltip hook (#119): puts Core/TooltipPrices.lua's lines on item tooltips. Thin on purpose: it gathers
-- what the pure modules need from the client and draws their answer. Checked in game (see #119): a
-- sniped green, a stack with and without Shift, an item never scanned, and each setting in the Settings
-- tab.
--
-- Forever has TooltipDataProcessor (Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua), like retail;
-- OnTooltipSetItem is the fallback for a client without it.
local _, ns = ...
ns = ns or {}

local TooltipHook = {}

TooltipHook.SALES_DAYS = 7
TooltipHook.TITLE_COLOR = { 0.38, 0.77, 1 }
TooltipHook.LABEL_COLOR = { 0.91, 0.91, 0.91 }
TooltipHook.DIM_COLOR = { 0.62, 0.62, 0.62 }
-- Rows under the line above (disenchant materials, #301) start this far in.
TooltipHook.INDENT = "   "
function TooltipHook.indented(row, text)
  return row.indent and (TooltipHook.INDENT .. text) or text
end
TooltipHook.DIM = "|cff9d9d9d"
TooltipHook.GAIN = { 0.24, 0.88, 0.29 }
TooltipHook.LOSS = { 1, 0.35, 0.29 }
-- The Sell and Buy headings of the outlook rows (#470), in the gold of the mockup.
TooltipHook.HEADING_COLOR = { 1, 0.82, 0 }
-- Sell time ratings (#221): best and good green, average yellow, slow orange, as in the mockup.
TooltipHook.RATING = { [0] = { 0.24, 0.88, 0.29 }, { 0.24, 0.88, 0.29 }, { 1, 0.82, 0 }, { 1, 0.54, 0.23 } }
-- C_Item.GetItemInfo's bindType: 1 binds on pickup, 4 is a quest item. Neither can be on the auction house.
TooltipHook.UNSELLABLE = { [1] = true, [4] = true }

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g, h, i, j, k, l, m, n = pcall(fn, ...)
  if ok then return a, b, c, d, e, f, g, h, i, j, k, l, m, n end
  return nil
end

function TooltipHook.new(env, addon)
  return setmetatable({ env = env, addon = addon }, { __index = TooltipHook })
end

function TooltipHook:options()
  return ns.TooltipPrices.options(self.addon.tooltipSettings)
end

-- Forever has no global GetCoinTextureString (#153): it is C_CurrencyInfo's. The global is for older clients.
function TooltipHook:moneyText(copper)
  local n, currency = math.abs(copper), self.env.C_CurrencyInfo
  return (currency and try(currency.GetCoinTextureString, n)) or try(self.env.GetCoinTextureString, n)
    or (ns.Money and ns.Money.format(n)) or tostring(n)
end

-- C_Item.GetItemInfo's returns for link: Forever has no global GetItemInfo (#153). Nothing until it is cached.
function TooltipHook:itemInfo(link)
  local items = self.env.C_Item
  if items and type(items.GetItemInfo) == "function" then return try(items.GetItemInfo, link) end
  return try(self.env.GetItemInfo, link)
end

function TooltipHook:bagCount(itemID)
  local env = self.env
  local count = env.C_Item and try(env.C_Item.GetItemCount, itemID) or try(env.GetItemCount, itemID)
  return tonumber(count) or 0
end

-- Local time minus UTC, in seconds, from the client's date(); 0 (UTC) without it.
function TooltipHook.localOffset(env, now)
  if type(env.date) ~= "function" then return 0 end
  return ns.SellTimes.offset(try(env.date, "*t", now), try(env.date, "!*t", now))
end

-- The sell time hint (#221) for an item ID on the current market, or nil.
function TooltipHook.sellTime(env, addon, id, key, now)
  if not (ns.SellTimes and id) then return nil end
  return ns.SellTimes.hint(addon.SellTimesData or ns.SellTimesData, id, key, now,
    function(t) return TooltipHook.localOffset(env, t) end)
end

-- The item's sell hint and buy window from the companion's data, for every screen that shows the outlook
-- (tooltip, Post, Investments): SellTimes.hint and SellTimes.buy in the player's local time.
function TooltipHook.timing(env, addon, id, key, now)
  if not (ns.SellTimes and id and key) then return nil, nil end
  local data = addon.SellTimesData or ns.SellTimesData
  local function offset(t) return TooltipHook.localOffset(env, t) end
  return ns.SellTimes.hint(data, id, key, now, offset), ns.SellTimes.buy(data, id, key, now, offset)
end

-- What the pure module needs about the item behind link, or nil when the link isn't an item or the
-- item can never be on the auction house and has no price.
-- The player's cheapest active buyout per unit of itemID while the auction house is open (#468), so Profit
-- now matches their own auction instead of undercutting it; nil when unknown or none.
function TooltipHook.ownLowest(env, addon, itemID)
  local api = addon.myAuctionsAPI
  if not (api and api.open and ns.MyAuctionsAPI) then return nil end
  local lowest
  for _, a in ipairs(ns.MyAuctionsAPI.readOwned(env) or {}) do
    if a.itemID == itemID and not a.sold and a.unit and (not lowest or a.unit < lowest) then lowest = a.unit end
  end
  return lowest
end

function TooltipHook:gather(link, opts, main)
  local env, addon = self.env, self.addon
  local id, suffix = ns.Purchases.parseLink(link)
  if not id then return nil end
  local key = ns.AuctionAPI and ns.AuctionAPI.currentMarket(env)
  local now = try(env.GetServerTime) or 0
  local prices = addon.prices
  local function priceOf(itemID)
    return key and prices and (prices:marketValue(key, "i:" .. itemID, now)) or nil
  end
  local item = { value = priceOf(id), bags = self:bagCount(id), now = now }
  -- The cheapest listing shows as Min buyout and prices Profit now (#468).
  if (opts.lowest or opts.paid) and key and prices and prices.current then
    item.current = prices:current(key, "i:" .. id)
  end
  if opts.sellTime and key then
    item.sellTime, item.buyTime = TooltipHook.timing(env, addon, id, key, now)
  end
  -- The cheapest listing also tells the buy side how now compares (#470).
  if opts.sellTime and not item.current and key and prices and prices.current then
    item.current = prices:current(key, "i:" .. id)
  end
  if opts.sales and addon.ledger and addon.ledger.soldAndPosted then
    local sold, posted = addon.ledger:soldAndPosted(id, link, now - TooltipHook.SALES_DAYS * 86400)
    item.sales = { sold = sold, posted = posted }
  end
  -- Shift totals and their hint only on the main tooltip: Shift redraws only that one.
  item.shift = main and opts.shift and try(env.IsShiftKeyDown) and true or false
  if not main then item.bags = math.min(item.bags, 1) end
  local _, _, quality, level, _, _, _, maxStack, equip, _, _, classID, _, bindType = self:itemInfo(link)
  -- Not cached yet: draw what we have, but don't keep it (linesFor), so the next redraw gets the full block.
  item.loading = quality == nil
  item.stackable = (tonumber(maxStack) or 1) > 1
  if (opts.disenchant or opts.materials) and quality and ns.Disenchant then
    local deOpts = ns.Disenchant.options(addon.disenchant)
    local info = { id = id, quality = quality, classID = classID, level = level, equip = equip }
    if opts.disenchant then item.disenchant = ns.Disenchant.value(info, priceOf, deOpts) end
    local yields = opts.materials and ns.Disenchant.yields(info, deOpts)
    if yields then
      item.materials = { mats = yields, salvager = deOpts.salvager and ns.Disenchant.salvagerAdds(yields) }
    end
  end
  -- Bound gear never sells: no "no price" message, and no block at all unless it disenchants (#301).
  item.unsellable = not item.value and TooltipHook.UNSELLABLE[bindType] or nil
  if item.unsellable and not (item.disenchant or item.materials) then return nil end
  -- Paid and profit only for the player's own copies: not on another seller's listing or a chat link.
  if opts.paid and addon.purchases and item.bags > 0 then
    item.paid = addon.purchases:paid("i:" .. id, suffix, item.bags)
    if item.paid then item.own = TooltipHook.ownLowest(env, addon, id) end
  end
  return item
end

function TooltipHook:draw(tooltip, out)
  local t, l, d, dim = TooltipHook.TITLE_COLOR, TooltipHook.LABEL_COLOR, TooltipHook.DIM_COLOR, TooltipHook.DIM
  tooltip:AddLine(" ")
  tooltip:AddLine(out.title .. (out.note and (" " .. dim .. out.note .. "|r") or ""), t[1], t[2], t[3])
  if out.message then tooltip:AddLine(out.message, d[1], d[2], d[3], true) end
  for _, row in ipairs(out.rows) do
    if row.line then
      local c = row.dim and d or (row.heading and TooltipHook.HEADING_COLOR) or l
      tooltip:AddLine(TooltipHook.indented(row, row.line), c[1], c[2], c[3])
    else
      self:drawRow(tooltip, row)
    end
  end
  if out.hint then tooltip:AddLine(out.hint, d[1], d[2], d[3]) end
  tooltip:Show()
end

-- One label and value pair; an indented row (a disenchant material, #301) sits under the line above.
function TooltipHook:drawRow(tooltip, row)
  local l = TooltipHook.LABEL_COLOR
  local text, c = row.text or self:moneyText(row.money), { 1, 1, 1 }
  if row.dim then
    c = TooltipHook.DIM_COLOR
  elseif row.rating then
    c = TooltipHook.RATING[row.rating] or c
  elseif row.sign then
    text = (row.money < 0 and "-" or "+") .. text .. (row.est and " est." or "")
    c = row.money < 0 and TooltipHook.LOSS or TooltipHook.GAIN
  end
  tooltip:AddDoubleLine(TooltipHook.indented(row, row.label), text, l[1], l[2], l[3], c[1], c[2], c[3])
end

-- Only the main tooltip and a clicked link's: the comparison tooltips would repeat the block.
function TooltipHook:wanted(tooltip)
  local env = self.env
  return tooltip ~= nil and (tooltip == env.GameTooltip or tooltip == env.ItemRefTooltip)
end

-- The lines for link, kept for a second: a bag item's tooltip is drawn again several times a second.
function TooltipHook:linesFor(link, opts, main)
  local env, prices = self.env, self.addon.prices
  local stamp = table.concat({ link, tostring(try(env.GetServerTime) or 0), tostring(main),
    tostring(try(env.IsShiftKeyDown) and true or false), tostring(self:bagCount(link)),
    tostring(prices and prices.version and prices:version(ns.AuctionAPI and ns.AuctionAPI.currentMarket(env))),
    tostring(opts.show), tostring(opts.disenchant), tostring(opts.materials),
    tostring(ns.Disenchant and ns.Disenchant.options(self.addon.disenchant).salvager),
    tostring(opts.paid), tostring(opts.shift),
    tostring(opts.lowest), tostring(opts.sales), tostring(opts.sellTime) }, "\31")
  local cache = self.cache
  if cache and cache.stamp == stamp then return cache.out end
  local item = self:gather(link, opts, main)
  local out = item and ns.TooltipPrices.lines(item, opts)
  self.cache = not (item and item.loading) and { stamp = stamp, out = out } or nil
  return out
end

function TooltipHook:onItem(tooltip)
  if not self:wanted(tooltip) or tooltip.GetItem == nil then return end
  -- A bug here must never break the game's tooltips: it costs only Better AH's lines.
  local ok, err = pcall(function()
    local opts = self:options()
    if not opts.show then return end
    local _, link = tooltip:GetItem()
    if not link then return end
    local out = self:linesFor(link, opts, tooltip == self.env.GameTooltip)
    if out then self:draw(tooltip, out) end
  end)
  if not ok and ns.debugLog and ns.debugLog.add then
    pcall(ns.debugLog.add, ns.debugLog, "tooltip", "error: %s", tostring(err))
  end
end

-- Shift pressed or let go over an item: draw the tooltip again, with or without the bag totals.
function TooltipHook:refresh()
  local tip = self.env.GameTooltip
  if not (tip and tip:IsShown() and tip.GetItem and tip:GetItem()) then return end
  local opts = self:options()
  if not (opts.show and opts.shift) then return end
  if tip.RefreshData then
    try(tip.RefreshData, tip)
    return
  end
  local owner = tip.GetOwner and tip:GetOwner()
  local enter = owner and owner.GetScript and owner:GetScript("OnEnter")
  if enter then try(enter, owner) end
end

function TooltipHook.install(env, addon)
  local hook = TooltipHook.new(env, addon)
  addon.tooltipHook = hook
  local processor, kinds = env.TooltipDataProcessor, env.Enum and env.Enum.TooltipDataType
  if processor and processor.AddTooltipPostCall and kinds and kinds.Item then
    processor.AddTooltipPostCall(kinds.Item, function(tooltip) hook:onItem(tooltip) end)
  elseif env.GameTooltip and env.GameTooltip.HookScript then
    for _, tip in ipairs({ env.GameTooltip, env.ItemRefTooltip }) do
      if tip then tip:HookScript("OnTooltipSetItem", function(t) hook:onItem(t) end) end
    end
  end
  local events = env.CreateFrame("Frame")
  pcall(events.RegisterEvent, events, "MODIFIER_STATE_CHANGED")
  pcall(events.RegisterEvent, events, "PLAYER_ENTERING_WORLD")
  events:SetScript("OnEvent", function(_, event, key)
    if event == "MODIFIER_STATE_CHANGED" then
      if key == "LSHIFT" or key == "RSHIFT" then hook:refresh() end
    elseif event == "PLAYER_ENTERING_WORLD" then
      if addon.purchases then addon.purchases:prune(try(env.GetServerTime) or 0) end
      if addon.snipeProfit then addon.snipeProfit:prune(try(env.GetServerTime) or 0) end
    end
  end)
  return hook
end

ns.TooltipHook = TooltipHook
if CreateFrame then TooltipHook.install(_G, ns) end
return TooltipHook
