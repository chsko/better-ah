-- Price history (#333, spec #331): one item's prices over the last 7 or 30 days, for the Browse item
-- page's Price history tab. Pure: callers pass the data in.
--
-- Two sources:
--   * The companion's data file (PriceHistory.lua at the addon root, ns.PriceHistoryData, written by
--     better-ah-companion collect; format in companion/core/src/history.rs): every item on the market
--     it tracks, one point per hour for 7 days and per Oslo day for 30, with units listed and an
--     estimate of units sold. Used when it is for this market, fresh, and has the item.
--   * Otherwise the player's own scans (PriceDB:history): one point per UTC day scanned, holding that
--     day's market value, without supply or sales.
-- The market value line is MarketValue.smooth over the source's daily points, as of each point.
local _, ns = ...
ns = ns or {}

local PriceHistory = {}

PriceHistory.VERSION = 1
-- Older companion data than this is left unused, as for sell times.
PriceHistory.STALE = 3 * 86400
PriceHistory.RANGES = { [7] = true, [30] = true }
PriceHistory.DAY = 86400

local MarketValue = function() return ns.MarketValue end

local function num(s)
  if s == nil or s == "" then return nil end
  return tonumber(s, 36)
end

-- The fields of one entry, split on ",": up to three strings ("" when left out).
local function fields(entry)
  local a, b, c = entry:match("^([^,]*),?([^,]*),?([^,]*)$")
  return a or "", b or "", c or ""
end

-- A daily string as { day, low, supply, sold } for each day with data, oldest first. low is nil when
-- the item wasn't listed that day.
function PriceHistory.decodeDaily(str, day0)
  local out = {}
  if type(str) ~= "string" or type(day0) ~= "number" then return out end
  local i = 0
  for entry in str:gmatch("([^;]*);") do
    if entry ~= "" then
      local low, supply, sold = fields(entry)
      low = num(low) or 0
      out[#out + 1] = { day = day0 + i, low = low > 0 and low or nil, supply = num(supply) or 0, sold = num(sold) or 0 }
    end
    i = i + 1
  end
  return out
end

-- An hourly string as { hour, low, supply, sold } for each hour with a row, oldest first. An empty
-- low or supply repeats the entry before; low is nil when the item wasn't listed that hour.
function PriceHistory.decodeHourly(str, hour0)
  local out = {}
  if type(str) ~= "string" or type(hour0) ~= "number" then return out end
  local hour, low, supply = hour0 - 1, 0, 0
  for entry in str:gmatch("([^;]*);") do
    local skip, rest = entry:match("^(%w*)~(.*)$")
    if skip then entry = rest end
    hour = hour + 1 + (num(skip) or 0)
    local l, s, sold = fields(entry)
    low = num(l) or low
    supply = num(s) or supply
    out[#out + 1] = { hour = hour, low = low > 0 and low or nil, supply = supply, sold = num(sold) or 0 }
  end
  return out
end

-- An item id as a number, from a number or a PriceDB item key ("i:2589").
function PriceHistory.itemID(id)
  if type(id) == "number" then return id end
  if type(id) == "string" then return tonumber(id:match("^i:(%d+)$") or id) end
  return nil
end

-- The companion's entry for an item, or nil when the data doesn't apply: missing, another format,
-- another market or stale.
function PriceHistory.companion(data, id, market, now)
  if type(data) ~= "table" or data.version ~= PriceHistory.VERSION then return nil end
  if not market or data.market ~= market then return nil end
  if type(now) ~= "number" or type(data.generated) ~= "number"
    or math.abs(now - data.generated) > PriceHistory.STALE then return nil end
  id = PriceHistory.itemID(id)
  local entry = id and type(data.items) == "table" and data.items[id]
  if type(entry) ~= "table" then return nil end
  return entry
end

local function hasPrice(points)
  for _, p in ipairs(points) do
    if p.low then return true end
  end
  return false
end

-- The series to chart for one item.
--   source = { data = ns.PriceHistoryData, id = item id (or "i:<id>"), market = market key,
--              history = PriceDB:history of the item on this market (oldest UTC day first: { day, value }) }
--   range = 7 or 30 (days), now = time.
-- Returns { source = "companion" | "scans" | nil, range, hourly = true when points are hours,
--   start, slots = the chart's first slot (hour or day number) and how many slots it spans,
--   points = { { slot, t = start time, low, mv, supply, sold } } oldest first,
--   generated = time of the companion data, or of the latest scan for own scans }.
-- A daily point's t is midnight UTC of its calendar day (an Oslo day for companion data), for labels.
-- low is the lowest price (companion) or, for own scans, that day's market value (PriceDB keeps no
-- daily lowest). mv is the market value as of each point: MarketValue.smooth over own scans' daily
-- market values when there are any, else over the companion's daily lows. An hourly point uses the
-- days before its own, so it never counts later hours of its day. supply and sold are nil for own
-- scans. source is nil (and points empty) when nothing is known.
function PriceHistory.series(source, range, now)
  range = PriceHistory.RANGES[range] and range or 30
  local result = { range = range, points = {} }
  if type(source) ~= "table" or type(now) ~= "number" then return result end
  local history = type(source.history) == "table" and source.history or {}
  local scanned = {}
  for _, h in ipairs(history) do
    if type(h) == "table" and h.day and h.value then scanned[#scanned + 1] = h end
  end
  local entry = PriceHistory.companion(source.data, source.id, source.market, now)
  if entry then
    local data = source.data
    local days = PriceHistory.decodeDaily(entry[1], data.day0)
    local values = scanned
    if #values == 0 then
      values = {}
      for _, d in ipairs(days) do
        if d.low then values[#values + 1] = { day = d.day, value = d.low } end
      end
    end
    local points = {}
    if range == 7 then
      result.start, result.slots = data.hour0 or 0, data.hours or 168
      for _, h in ipairs(PriceHistory.decodeHourly(entry[2], data.hour0)) do
        if h.hour < result.start + result.slots then
          local t = h.hour * 3600
          local asOf = (math.floor(t / PriceHistory.DAY) - 1) * PriceHistory.DAY
          points[#points + 1] = { slot = h.hour, t = t, low = h.low, mv = MarketValue().smooth(values, asOf),
            supply = h.supply, sold = h.sold }
        end
      end
    else
      result.start, result.slots = (data.day0 or 0) + (data.days or 30) - range, range
      for _, d in ipairs(days) do
        if d.day >= result.start then
          local t = d.day * PriceHistory.DAY
          points[#points + 1] = { slot = d.day, t = t, low = d.low, mv = MarketValue().smooth(values, t),
            supply = d.supply, sold = d.sold }
        end
      end
    end
    if hasPrice(points) then
      result.points, result.source, result.generated = points, "companion", data.generated
      result.hourly = range == 7 or nil
      return result
    end
  end
  local today = MarketValue().day(now)
  result.start, result.slots = today - range + 1, range
  for _, h in ipairs(scanned) do
    if h.day >= result.start and h.day <= today then
      local t = h.day * PriceHistory.DAY
      result.points[#result.points + 1] = { slot = h.day, t = t, low = h.value,
        mv = MarketValue().smooth(scanned, t) }
    end
  end
  if #result.points > 0 then
    result.source = "scans"
    result.generated = result.points[#result.points].t
  end
  return result
end

-- The numbers beside the chart, from a series:
--   { now = lowest price in the latest slot (nil when the item had no price then), latest = the last
--     point with a price, cheapest = point, dearest = point, change = % from the first to the last
--     price, soldPerDay (over the days the data covers), supplyNow (0 when not listed in the latest
--     slot), usualSupply }
-- Any of them is nil when the series doesn't have it (own scans have no supply or sales).
function PriceHistory.summary(series)
  local out = {}
  if type(series) ~= "table" or type(series.points) ~= "table" then return out end
  local points = series.points
  local first, last
  local soldTotal, hasSold, supplySum, supplyN = 0, false, 0, 0
  for _, p in ipairs(points) do
    if p.low then
      first = first or p
      last = p
      if not out.cheapest or p.low < out.cheapest.low then out.cheapest = p end
      if not out.dearest or p.low > out.dearest.low then out.dearest = p end
    end
    if p.sold then
      soldTotal = soldTotal + p.sold
      hasSold = true
    end
    if p.supply and p.low then
      supplySum = supplySum + p.supply
      supplyN = supplyN + 1
    end
  end
  local endSlot = (series.start or 0) + (series.slots or 0) - 1
  local latest = points[#points]
  local current = latest and latest.slot == endSlot and latest or nil
  if last then
    out.latest = last
    if current and current.low then out.now = current.low end
    if first ~= last then out.change = (last.low - first.low) / first.low * 100 end
  end
  if latest and latest.supply then out.supplyNow = current and current.low and current.supply or 0 end
  if supplyN > 0 then out.usualSupply = math.floor(supplySum / supplyN + 0.5) end
  if hasSold and points[1] then
    local span = endSlot - points[1].slot + 1
    local days = series.hourly and span / 24 or span
    out.soldPerDay = soldTotal / math.max(series.hourly and 1 / 24 or 1, days)
  end
  return out
end

-- Where things go on the chart, in fractions of its plot area (x 0 left to 1 right, y 0 bottom to 1
-- top), from a series:
--   { low, high = the price scale, lows = { runs of { x, y } }, mvs = { runs },
--     bars = { { x, width, height } }, supplyMax, points = { { x, point } }, ticks = { { x, t } } }
-- Companion lines break where the item wasn't listed; own scans join the days scanned. A point's or
-- bar's x is its slot's centre; bars are units listed (height over supplyMax). ticks mark days: every
-- day for 7 days and every 5th day back from the latest for 30, at the day's centre; for hourly points
-- the first hour of each local day, at its left edge (offset = local time minus UTC in seconds, or a
-- function of the time giving it, for a DST change in the window). Returns nil without prices.
function PriceHistory.layout(series, offset)
  if not (series and series.points and #series.points > 0) then return nil end
  local low, high, supplyMax = math.huge, -math.huge, 0
  for _, p in ipairs(series.points) do
    for _, v in ipairs({ p.low or false, p.mv or false }) do
      if v then low, high = math.min(low, v), math.max(high, v) end
    end
    if p.supply and p.supply > supplyMax then supplyMax = p.supply end
  end
  if low == math.huge then return nil end
  local pad = (high - low) * 0.08
  if pad == 0 then pad = math.max(1, low * 0.05) end
  low, high = math.max(0, low - pad), high + pad
  local slots = math.max(1, series.slots or 1)
  local function x(slot) return (slot - series.start + 0.5) / slots end
  local function y(v) return (v - low) / (high - low) end
  local out = { low = low, high = high, supplyMax = supplyMax, lows = {}, mvs = {}, bars = {}, points = {},
    ticks = {} }
  local function addTo(runs, p, v, prev)
    if not v then return end
    local run = runs[#runs]
    if not run or not prev or (series.source ~= "scans" and prev.slot ~= p.slot - 1) then
      run = {}
      runs[#runs + 1] = run
    end
    run[#run + 1] = { x = x(p.slot), y = y(v) }
  end
  local prevLow, prevMv
  for _, p in ipairs(series.points) do
    addTo(out.lows, p, p.low, prevLow)
    addTo(out.mvs, p, p.mv, prevMv)
    prevLow = p.low and p or nil
    prevMv = p.mv and p or nil
    if supplyMax > 0 and p.supply and p.supply > 0 then
      out.bars[#out.bars + 1] = { x = x(p.slot), width = 1 / slots, height = p.supply / supplyMax }
    end
    out.points[#out.points + 1] = { x = x(p.slot), point = p }
  end
  if series.hourly then
    local function off(t) return type(offset) == "function" and (offset(t) or 0) or (offset or 0) end
    local function localDay(slot) return math.floor((slot * 3600 + off(slot * 3600)) / PriceHistory.DAY) end
    for slot = series.start + 1, series.start + slots - 1 do
      if localDay(slot) ~= localDay(slot - 1) then
        out.ticks[#out.ticks + 1] = { x = x(slot) - 0.5 / slots, t = slot * 3600 }
      end
    end
  else
    local every = slots > 7 and 5 or 1
    for slot = series.start + slots - 1, series.start, -every do
      table.insert(out.ticks, 1, { x = x(slot), t = slot * PriceHistory.DAY })
    end
  end
  return out
end

-- The point nearest to x (a fraction of the plot width) on a layout, or nil.
function PriceHistory.nearest(layout, x)
  local best, gap
  for _, p in ipairs(layout and layout.points or {}) do
    local d = math.abs(p.x - x)
    if not gap or d < gap then best, gap = p.point, d end
  end
  return best
end

-- What a look at an item's auctions says about now (#525): { low = the lowest buyout per item (nil when
-- none has one), units = units listed }, or nil without a list. list is an item's raw results (buyoutAmount
-- per item, quantity) or a commodity's { unit, count } rows (list.commodity true). Own auctions count:
-- they are on the market like any other.
function PriceHistory.live(list)
  if type(list) ~= "table" then return nil end
  local out = { units = 0 }
  for _, r in ipairs(list) do
    local unit, count
    if list.commodity then unit, count = r.unit, r.count or 0
    else unit, count = r.buyoutAmount, math.max(1, r.quantity or 1) end
    out.units = out.units + count
    if unit and unit > 0 and (not out.low or unit < out.low) then out.low = unit end
  end
  return out
end

-- What the detail pane says beside the chart: a title and its lines. summary from PriceHistory.summary;
-- when(point) names a point's time ("Tue 1 Dec 14:00" or "1 Dec"). Money is copper (ns.Money). live from
-- PriceHistory.live, when the page has a complete look at the item's auctions: then "now" is those
-- auctions, not the companion's latest point, which is up to an hour old (#525).
function PriceHistory.detail(series, summary, when, live)
  local money = ns.Money.format
  local title = "Last " .. ((series and series.range) or 30) .. " days"
  if not (series and series.source) then
    return title, { "No price history for this item yet." }
  end
  local scans = series.source == "scans"
  local lines = {}
  local function add(label, text) lines[#lines + 1] = label .. ": " .. text end
  local liveLow = live and (live.low and money(live.low) or live.units > 0 and "no buyout" or "none listed")
  if scans then
    if summary.now then
      add("Market value now", money(summary.now))
    elseif summary.latest then
      add("Market value now", "not scanned today (" .. money(summary.latest.low) .. ", " .. when(summary.latest) .. ")")
    end
    if live then add("Lowest price now", liveLow) end
  elseif live then
    add("Lowest price now", liveLow)
  elseif summary.now then
    add("Lowest price at last update", money(summary.now))
  elseif summary.latest then
    add("Lowest price at last update", "not listed (last " .. money(summary.latest.low) .. ", "
      .. when(summary.latest) .. ")")
  end
  local function at(p) return money(p.low) .. " (" .. when(p) .. ")" end
  if summary.cheapest then add(scans and "Lowest" or "Cheapest", at(summary.cheapest)) end
  if summary.dearest then add(scans and "Highest" or "Dearest", at(summary.dearest)) end
  if summary.change then
    local pct = math.floor(math.abs(summary.change) + 0.5)
    add("Change", (pct == 0 and "about the same" or ((summary.change > 0 and "+" or "-") .. pct .. "%")))
  end
  if summary.soldPerDay then
    local n = summary.soldPerDay
    add("Sold a day", "about " .. (n >= 10 and math.floor(n + 0.5) or math.floor(n * 10 + 0.5) / 10)
      .. " (estimate)")
  end
  local usual = summary.usualSupply and (" (usually " .. summary.usualSupply .. ")") or ""
  if live then
    add("Listed now", live.units .. usual)
  elseif summary.supplyNow then
    add("Listed at last update", summary.supplyNow .. usual)
  end
  return title, lines
end

-- The line under the chart: where the points come from and how fresh they are. marketName is the
-- market's name for players ("Horde Normal").
function PriceHistory.sourceText(series, marketName, now)
  if not (series and series.source) then
    return "Scan the auction house to start a history. On Horde Normal the companion app keeps one too."
  end
  if series.source == "scans" then
    -- generated is midnight UTC of the latest scan day, so say which day, not how many hours ago.
    local days = math.floor((now or 0) / 86400) - math.floor((series.generated or 0) / 86400)
    local day = days <= 0 and "today" or days == 1 and "yesterday" or (days .. " days ago")
    return "From your own scans: each day's market value. Latest scan: " .. day .. "."
  end
  local ago = ns.Time.ago(series.generated, now)
  return string.format("%s, from the companion app: one point per %s. Updated %s.", marketName or "",
    series.hourly and "hour" or "day", ago)
end

-- The hover tip for one point: a title and lines.
function PriceHistory.tip(point, series, when)
  local money = ns.Money.format
  local lines = {}
  if series.source == "scans" then
    lines[1] = "Market value: " .. (point.low and money(point.low) or "-")
  else
    lines[1] = "Lowest price: " .. (point.low and money(point.low) or "not listed")
    if point.mv then lines[#lines + 1] = "Market value: " .. money(point.mv) end
    lines[#lines + 1] = string.format("Listed: %d   Sold: %d", point.supply or 0, point.sold or 0)
  end
  return when(point), lines
end

ns.PriceHistory = PriceHistory
return PriceHistory
