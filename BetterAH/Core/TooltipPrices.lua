-- Tooltip prices (#119): the lines Better AH adds to an item's tooltip. Pure: the caller passes what
-- is known about the item (market value, disenchant value, what was paid, how many are in the bags)
-- and gets lines back; Game/TooltipHook.lua puts them on the tooltip. Layout follows the mockup linked
-- from #119. Specs in spec/tooltip_prices_spec.lua.
local _, ns = ...
ns = ns or {}

local TooltipPrices = {}

TooltipPrices.AH_CUT = ns.Outlook.AH_CUT
TooltipPrices.TITLE = "Better AH"
TooltipPrices.NO_PRICE = "No price yet. It wasn't on the auction house in your scans."

-- The settings, kept in BetterAHDB.tooltip as what is turned off, so everything starts on.
TooltipPrices.SETTINGS = {
  { key = "show", label = "Show Better AH prices on item tooltips",
    tip = "Add market value and more to the tooltip of any item." },
  { key = "disenchant", label = "Disenchant value", sub = true,
    tip = "What disenchanting a green, blue or purple brings, from its materials' market values." },
  { key = "materials", label = "Disenchant materials", sub = true,
    tip = "What the item disenchants into: each material's chance and how many drop, per disenchant." },
  { key = "paid", label = "What you paid, and profit", sub = true,
    tip = "Only for items bought through Better AH (Snipe or Browse). Profit now is posting 1c under the cheapest "
      .. "listing (matching your own), after the 5% cut, less what you paid; est. when it uses market value." },
  { key = "shift", label = "Hold Shift for bag totals", sub = true,
    tip = "With Shift held, show the value of every one of the item in your bags." },
  { key = "lowest", label = "Min buyout", sub = true,
    tip = "The cheapest buyout in your latest scan, and how old that scan is. With Shift held, for all in your bags." },
  { key = "sales", label = "Sold, past 7 days", sub = true,
    tip = "How many you sold, of how many you posted, on all your characters in the last 7 days (from the Ledger)." },
  { key = "sellTime", label = "Best time to sell", sub = true,
    tip = "How good now is for selling the item, and its best 3 hours of the week, on the tooltip and the Post "
      .. "screen. Needs the companion app's data file (see docs/setup/companion.md)." },
}

function TooltipPrices.options(saved)
  local off = saved or {}
  local out = {}
  for _, s in ipairs(TooltipPrices.SETTINGS) do out[s.key] = off[s.key] ~= false end
  return out
end

function TooltipPrices.set(saved, key, on)
  if on == false then saved[key] = false else saved[key] = nil end
end

TooltipPrices.MATERIALS_TITLE = "Disenchants into"
TooltipPrices.SALVAGER_LINE = "+ Arcane Salvager: 50% for 1 extra dust or essence"

-- A chance as a percentage: whole when it is, else one decimal (Nexus Crystal's 0.5%).
function TooltipPrices.percent(chance)
  local p = chance * 100
  if math.abs(p - math.floor(p + 0.5)) < 1e-9 then return string.format("%d%%", math.floor(p + 0.5)) end
  return string.format("%.1f%%", p)
end

-- "75% · 1-2": a material's chance per disenchant and how many drop.
function TooltipPrices.materialText(mat)
  local count = mat.min == mat.max and tostring(mat.min) or (mat.min .. "-" .. mat.max)
  return TooltipPrices.percent(mat.chance) .. " · " .. count
end

-- What selling brings after the auction house cut, in copper (Outlook's rule, #468).
function TooltipPrices.afterCut(copper)
  return ns.Outlook.afterCut(copper)
end

-- Money on a tooltip: from 1 gold up, rounded down to the silver, so lines don't end in copper noise.
function TooltipPrices.round(copper)
  local n = math.floor(math.abs(copper) + 0.5)
  if n >= 10000 then n = n - n % 100 end
  return copper < 0 and -n or n
end

-- item: {
--   value      market value per unit, or nil
--   disenchant disenchant value per unit, or nil (nil also when the item doesn't disenchant)
--   paid       { unit, units } from Purchases:paid, or nil
--   stackable  true when the item stacks (prices then say "each")
--   bags       how many are in the player's bags (0 for an item that isn't theirs)
--   shift      true while Shift is held
--   current    { lowest, listed, seen } from PriceDB:current, or nil (never in a scan); also prices Profit now
--   now        the time, for how old the scan is
--   own        the player's cheapest own buyout per unit while the auction house is open, or nil (#468)
--   sales      { sold, posted } over the past 7 days from Ledger:soldAndPosted, or nil
--   sellTime   SellTimes.hint(...) for the item, or nil
--   materials  { mats = { { name, chance, min, max } }, salvager = true when the Arcane Salvager is counted
--              and adds to these } from Disenchant.yields, or nil when the item doesn't disenchant (#301)
--   unsellable true for bound gear without a price: no "no price yet" message
-- }
-- opts: TooltipPrices.options(...).
-- Returns nil when nothing should be added, else { title, note, message, rows, hint }: note is dim text
-- after the title, message a dim line under it when the item has no market value, each row
-- { label, money (copper, rounded), sign = true for a profit (shown with + or -), est = true when Profit now
-- fell back to market value (shown with "est.") } or
-- { label, text, dim = true for "nothing there", rating = 0-3 to colour a sell time, indent = true under
-- the line above } or { line, dim = true } (one text across the tooltip), and hint a dim line
-- at the end. note, message and hint may be nil.
function TooltipPrices.lines(item, opts)
  opts = opts or TooltipPrices.options()
  if not opts.show then return nil end
  local value = item.value and item.value > 0 and item.value or nil
  local de = opts.disenchant and item.disenchant and item.disenchant > 0 and item.disenchant or nil
  local paid = opts.paid and item.paid or nil
  local bags = math.max(0, math.floor(tonumber(item.bags) or 0))
  local total = opts.shift and item.shift and bags > 1

  local out = { title = TooltipPrices.TITLE, rows = {} }
  local rows = out.rows
  local function money(label, copper, sign)
    rows[#rows + 1] = { label = label, money = TooltipPrices.round(copper), sign = sign }
  end
  -- Profit now on k of the paid units (#468): what posting them now brings, less what they cost.
  local function profitNow(label, k)
    local p, est = ns.Outlook.profitNow(item.current, value, item.now, paid.unit, k, item.own)
    if not p then return end
    money(label, p, true)
    rows[#rows].est = est or nil
  end

  -- count: how many it prices (the bag count while Shift is held, #210), like the other lines.
  local function lowest(count)
    -- Not without a market value: a scan that old says nothing about today, and the "no price" line says why.
    local c = opts.lowest and value and item.current
    if not c then return end
    local age = ns.Time and (" (" .. ns.Time.ago(c.seen, item.now) .. ")") or ""
    if c.listed and c.lowest and c.lowest > 0 then
      money("Min buyout" .. age, c.lowest * count)
    else
      rows[#rows + 1] = { label = "Min buyout" .. age, text = "none listed", dim = true }
    end
  end
  -- What it disenchants into (#301): per disenchant, so the same while Shift is held.
  local function materials()
    local m = opts.materials and item.materials
    if not (m and m.mats and #m.mats > 0) then return end
    -- The rows sit under "Disenchant value"; without that line they get their own heading.
    if not de then rows[#rows + 1] = { line = TooltipPrices.MATERIALS_TITLE } end
    for _, mat in ipairs(m.mats) do
      rows[#rows + 1] = { label = mat.name, text = TooltipPrices.materialText(mat), indent = true }
    end
    if m.salvager then rows[#rows + 1] = { line = TooltipPrices.SALVAGER_LINE, dim = true, indent = true } end
  end
  -- Your own sale rate: only once there is something to say.
  local function sales()
    local s = opts.sales and item.sales
    if not (s and (s.sold > 0 or s.posted > 0)) then return end
    -- Not "x of y": a sale counts when its gold is taken, so it can be of an auction posted before the week.
    rows[#rows + 1] = { label = "Sold, past 7 days", text = string.format("%d sold, %d posted", s.sold, s.posted) }
  end

  if total then
    out.note = "(" .. bags .. " in bags)"
    if value then money("Market value", value * bags) end
    lowest(bags)
    sales()
    if de then money("Disenchant value", de * bags) end
    materials()
    if paid then
      local k = math.min(paid.units, bags)
      local part = k < bags and string.format(" (%d of %d)", k, bags) or ""
      money("You paid" .. part, paid.unit * k)
      local those = k < bags and string.format(" (those %d)", k) or ""
      profitNow("Profit now" .. those, k)
      if de then
        money("Profit if disenchanted" .. those, TooltipPrices.afterCut(de * k) - paid.unit * k, true)
      end
    end
  else
    if item.stackable then out.note = "(each)" end
    if value then money("Market value", value) end
    lowest(1)
    sales()
    if de then money("Disenchant value", de) end
    materials()
    if paid then
      money(paid.units > 1 and "You paid, average" or "You paid", paid.unit)
      profitNow("Profit now", 1)
      if de then money("Profit if disenchanted", TooltipPrices.afterCut(de) - paid.unit, true) end
    end
    if opts.shift and bags > 1 then out.hint = "Hold Shift for all " .. bags .. " in your bags" end
  end
  -- Best time to sell (#221, #263, #374): how good now is, today's and the week's best 3 hours, how the
  -- week's best compares with now, and the advice. Every row has a label: a double line with an empty one
  -- gets no height in the game and is drawn over the row above (#374).
  local st = opts.sellTime and item.sellTime
  if st and not st.none then
    rows[#rows + 1] = { label = "Sell now", text = st.word, rating = st.rating }
    if st.today then rows[#rows + 1] = { label = "Best today", text = st.today } end
    rows[#rows + 1] = { label = st.today and "Best this week" or "Best time", text = st.window }
    if st.compare then rows[#rows + 1] = { label = st.compareLabel, text = st.compare } end
    if st.todo then rows[#rows + 1] = { label = "Advice", text = st.todo } end
  end
  if not value and not item.unsellable then
    out.message = TooltipPrices.NO_PRICE
  end
  return out
end

ns.TooltipPrices = TooltipPrices
return TooltipPrices
