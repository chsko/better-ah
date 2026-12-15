-- Outlook (spec #467, #468): one rule for what an item sells for now and what that makes, read by every
-- screen that shows profit (tooltip, Investments, and the others as their tickets move over). Pure: the
-- caller passes the item's current listing (PriceDB:current), market value and the time. Specs in
-- spec/outlook_spec.lua.
--
-- Profit now (Christian, 2026-12-14): post 1c under the cheapest listing of a scan or lookup under an hour
-- old, take the auction house's cut, less what the units cost. Without such a listing, market value stands
-- in and the result is marked est. When the player's own auction is the cheapest (own, known only while the
-- auction house is open), it is matched instead of undercut, as Post does (#132). Without own, a scan can't
-- tell whose the cheapest listing is, so it may be undercut by 1c.
local _, ns = ...
ns = ns or {}

local Outlook = {}

Outlook.AH_CUT = 0.05 -- the auction house's cut of a sale, for the whole addon
Outlook.FRESH = 3600 -- seconds a scan's cheapest listing counts as now

-- What a sale of copper brings after the cut, rounded down to whole copper.
function Outlook.afterCut(copper)
  return math.floor((tonumber(copper) or 0) * (1 - Outlook.AH_CUT))
end

local function positive(v)
  v = tonumber(v)
  if v and v > 0 and v == v and v ~= math.huge then return v end
  return nil
end

-- The price to sell one unit at now, and whether it is estimated: 1c under the cheapest listing of a scan
-- under FRESH seconds old (current = { listed, lowest, seen }), or the player's own cheapest unit price when
-- that is at or under it (own, or nil when unknown); else market value (est = true). nil when neither is known.
function Outlook.sellPrice(current, value, now, own)
  local c = type(current) == "table" and current or nil
  local lowest = c and c.listed and positive(c.lowest)
  local seen = c and tonumber(c.seen)
  if lowest and seen and tonumber(now) and now - seen < Outlook.FRESH then
    own = positive(own)
    if own and own <= lowest then return math.floor(own), false end
    return math.max(1, math.floor(lowest) - 1), false
  end
  value = positive(value)
  if value then return value, true end
  return nil
end

-- Profit now on units that cost cost each: selling them now (sellPrice) after the cut, less their cost.
-- own as for sellPrice. Returns profit (copper) and est, or nil without a cost or a price.
function Outlook.profitNow(current, value, now, cost, units, own)
  cost = tonumber(cost)
  if not cost then return nil end
  units = math.max(0, math.floor(tonumber(units) or 1))
  local each, est = Outlook.sellPrice(current, value, now, own)
  if not each then return nil end
  return Outlook.afterCut(each * units) - math.floor(cost * units + 0.5), est
end

-- "Price -6%": a buy window's usual price against the cheapest listing now, as SellTimes words a change.
local function priceChange(thenPrice, nowPrice)
  local pct = math.floor(thenPrice * 100 / nowPrice + 0.5)
  if pct == 100 then return "Price same" end
  if ns.SellTimes then return "Price " .. ns.SellTimes.change(math.max(1, pct)) end
  return string.format("Price %+d%%", pct - 100)
end

-- Profit at best times on units: buy at the buy window's usual lowest price, sell 1c under the sell window's,
-- after the cut. nil unless both windows have a price.
local function bestProfit(st, buy, units)
  if not (st and st.low and buy and buy.low) then return nil end
  local sellEach = math.max(1, math.floor(st.low) - 1)
  return Outlook.afterCut(sellEach * units) - math.floor(buy.low * units + 0.5)
end

-- The timing rows every screen shows (spec #467, mockup https://claude.ai/artifact/Wb2A9opwtoXRjuMFGaMPQL),
-- in this order: a "Sell" heading with Best this week, Best days (#534) and "<Thu> vs now"; a "Buy" heading with the
-- same for buying; Profit at best times; Advice. a = {
--   sell     SellTimes.hint(...) (nil or { none = true } leaves the sell rows out)
--   buy      SellTimes.buy(...) or nil (leaves the buy rows out)
--   current  PriceDB:current for the buy side's "vs now" (only a scan under FRESH seconds old counts), or nil
--   now      the time
--   units    how many the money rows price (1, or the bag count while Shift is held)
--   held     true when the player has the item: the advice is when to sell (when to buy without sell data),
--            else when to buy, and Profit at best times goes first }
-- Returns rows: { line, heading = true } headings, { label, text } rows and { label, money, sign = true } for
-- Profit at best times (copper for units, rounded as the caller likes).
function Outlook.timingRows(a)
  local rows = {}
  local st = a.sell
  if st and st.none then st = nil end
  local buy = a.buy
  local units = math.max(1, math.floor(tonumber(a.units) or 1))
  local c = type(a.current) == "table" and a.current or nil
  local lowest = c and c.listed and positive(c.lowest)
  local fresh = lowest and tonumber(c.seen) and tonumber(a.now) and a.now - c.seen < Outlook.FRESH and lowest or nil
  local profit
  local best = bestProfit(st, buy, units)
  if best then profit = { label = "Profit at best times", sign = true, money = best } end
  -- Not held: what buying and reselling makes comes first (mockup C).
  if profit and not a.held then rows[#rows + 1] = profit end
  if st then
    rows[#rows + 1] = { line = "Sell", heading = true }
    rows[#rows + 1] = { label = "Best this week", text = st.window }
    -- The whole market's best days (#534): no single item has the weeks to show its own.
    if st.bestDays then rows[#rows + 1] = { label = "Best days", text = st.bestDays } end
    if st.compare then
      rows[#rows + 1] = { label = st.compareLabel, text = st.compare }
    elseif st.rating == 0 then
      rows[#rows + 1] = { label = "Now", text = "In the best hours" }
    end
  end
  local buyNow
  if buy then
    rows[#rows + 1] = { line = "Buy", heading = true }
    rows[#rows + 1] = { label = "Best this week", text = buy.window }
    if buy.day then rows[#rows + 1] = { label = "Best day", text = buy.day } end
    if buy.inWindow then
      rows[#rows + 1] = { label = "Now", text = "In the cheapest hours" }
    elseif fresh and buy.low then
      rows[#rows + 1] = { label = buy.compareLabel, text = priceChange(buy.low, fresh) }
    end
    -- Buy now when the cheapest listing is already at the usual price of the best hours, or in those hours
    -- unless a fresh listing says now is dearer than usual; otherwise wait for them.
    if fresh and buy.low then
      buyNow = fresh <= buy.low or (buy.inWindow and fresh <= buy.low * 1.03)
    else
      buyNow = buy.inWindow
    end
  end
  if profit and a.held then rows[#rows + 1] = profit end
  if a.held and st and st.todo then
    rows[#rows + 1] = { label = "Advice", text = st.todo }
  elseif buy and not (a.held and st) then
    local wait = buy.inWindow and "Wait for a cheaper listing" or ("Buy " .. buy.window)
    rows[#rows + 1] = { label = "Advice", text = buyNow and "Buy now" or wait }
  end
  return rows
end

-- The advice as a sentence for the Post line (#506): what posting now does against the week's best hours.
local function adviceSentence(st)
  if st.rating == 0 then return "Post 2h now." end
  if st.duration == 0 then return "Wait until then." end
  local hours = st.advice and st.advice:match("^post (%d+)h$")
  if hours then return "A " .. hours .. "h auction posted now is still up then." end
  if st.advice == "or post 2h now" then return "Posting 2h now is fine too." end
  return nil
end

-- The Post screen's line (#471, wording #506, mockup https://claude.ai/artifact/Q1kRFS2PamusATiQLwY7iJ): how
-- now rates, the week's best hours and day, and the advice, one idea per sentence; then what the player's own
-- units make: Profit now, and if sold in the best hours (1c under their usual lowest listing, after the cut).
-- Both need what the player paid; the buy-and-resell Profit at best times stays on the tooltip (Christian,
-- 2026-12-14: not wanted on Post). a = {
--   sell     SellTimes.hint(...), or { none = true } for too little data, or nil without a data file
--   current, value, now, own   as for profitNow
--   cost     what the player paid per unit (a purchase through Better AH, or the snipe cost), or nil }
-- Returns { lead, rating, rest } (lead coloured by rating, rest plain), none = true for too little data,
-- profitNow and est, ifSold and ifSoldAt ("Tue 21:00"), copper each; nil when there is nothing to show.
function Outlook.postLine(a)
  local st = a.sell
  local out = {}
  if st and st.none then
    out.none = true
  elseif st and st.window then
    out.rating = st.rating
    local advice = adviceSentence(st)
    -- The whole market's best days (#534).
    local days = st.bestDays and st.bestDays:gsub(" %(avoid ", ", avoid "):gsub("%)$", "")
    local day = days and (" (best days " .. days .. ")") or ""
    local week = "Best this week: " .. st.window .. day .. "."
    if st.rating == 0 then
      out.lead, out.rest = "Best time now.", " These are the week's best hours."
    elseif st.inToday and st.rating == 1 then
      out.lead, out.rest = "Good now:", " these are today's best hours. " .. week
    else
      out.lead, out.rest = (st.word or "") .. " now.", " " .. week
    end
    if advice then out.rest = out.rest .. " " .. advice end
    local cost = tonumber(a.cost)
    if st.low and st.low > 0 then
      -- The price and time even without a cost: the snipe sum works it out for the stack (#513).
      out.ifSoldPrice = math.max(1, math.floor(st.low) - 1)
      -- Inside the best hours already: if sold now.
      out.ifSoldAt = st.rating == 0 and "now" or (st.window:match("^(.-)%-") or st.window)
      if cost then out.ifSold = Outlook.afterCut(out.ifSoldPrice) - math.floor(cost + 0.5) end
    end
  end
  out.profitNow, out.est = Outlook.profitNow(a.current, a.value, a.now, a.cost, 1, a.own)
  if not (out.none or out.lead or out.profitNow) then return nil end
  return out
end

-- The Post chart's verdict (#513, mockup https://claude.ai/artifact/6PVApXqtXCGnvV19cjM19T): how now rates, at
-- nowLabel ("Mon 22:00"), the week's best hours and the advice. The window comes apart so the chart can colour it.
-- st is a SellTimes.hint. Returns { lead, rating, before, window, after }, or nil without a window.
function Outlook.chartLine(st, nowLabel)
  if not (st and st.window) then return nil end
  local at = nowLabel and (" (" .. nowLabel .. ")") or ""
  local advice = adviceSentence(st)
  local out = { rating = st.rating, window = st.window, after = "." .. (advice and (" " .. advice) or "") }
  if st.rating == 0 then
    out.lead, out.before = "Best time now" .. at .. ".", " These are the week's best hours: "
  else
    out.lead = (st.word or "") .. " now" .. at .. "."
    if st.inToday and st.rating == 1 then out.lead = out.lead:sub(1, -2) .. ":" end
    out.before = st.inToday and st.rating == 1 and " today's best hours. Best this week: " or " Best: "
  end
  return out
end

ns.Outlook = Outlook
return Outlook
