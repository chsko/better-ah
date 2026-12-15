-- Sell times (#221, spec #215): the "best time to sell" hint for an item, from the data file the companion
-- app downloads (SellTimes.lua at the addon root, ns.SellTimesData, format in companion/core/src/export.rs).
-- Pure: everything is precomputed there; this only picks the entry for the current UTC weekday-hour and
-- words it in local time. Wording follows the mockup linked from #221. Specs in spec/sell_times_spec.lua.
local _, ns = ...
ns = ns or {}

local SellTimes = {}

SellTimes.VERSION = 1
SellTimes.WEEK = 168
-- Older data than this is left unused: the addon then behaves as without the file.
SellTimes.STALE = 3 * 86400
SellTimes.WORDS = { [0] = "Best", "Good", "Average", "Slow" }
SellTimes.DURATIONS = { [0] = 0, 2, 8, 24 }
SellTimes.DAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
SellTimes.FULL_DAYS = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }
SellTimes.NOT_ENOUGH = "Not enough sales yet for a sell time."
SellTimes.NOTE = "Sales are estimated from listings that vanish early. Cancelled auctions count as sales."

-- The weekday-hour of a time: 0 is Monday 00:00 UTC, 167 Sunday 23:00 UTC (1970-01-01 was a Thursday).
function SellTimes.weekHour(unix)
  local h = math.floor(unix / 3600)
  return ((math.floor(h / 24) + 3) % 7) * 24 + h % 24
end

-- A hint code: betterBy * 16 + advice * 4 + rating. betterBy is nil for 1000 ("no sales expected now").
function SellTimes.decode(code)
  local rating = code % 4
  local advice = math.floor(code / 4) % 4
  local betterBy = math.floor(code / 16)
  if betterBy >= 1000 then betterBy = nil end
  return rating, advice, betterBy
end

-- A split code (#374): price * 10000 + sales, the best window as a percentage of now. nil, nil for 0 (no
-- sales expected now) or no code.
function SellTimes.decodeSplit(code)
  if type(code) ~= "number" or code <= 0 then return nil end
  local sales = code % 10000
  local price = math.floor(code / 10000)
  if price <= 0 or sales <= 0 then return nil end
  return price, sales
end

-- A percentage of now as a change: "+40%", "-10%", "same", or "2.6x" from twice as much up.
function SellTimes.change(pct)
  if pct >= 995 then return string.format("%dx", math.floor(pct / 100 + 0.5)) end
  if pct >= 200 then return string.format("%.1fx", pct / 100) end
  if pct == 100 then return "same" end
  return (pct > 100 and "+" or "") .. (pct - 100) .. "%"
end

-- The 168 codes of an entry's run-length encoded hints ({count, code, ...}), or nil if they don't add up.
function SellTimes.codes(hints)
  if type(hints) ~= "table" then return nil end
  local out = {}
  for i = 1, #hints - 1, 2 do
    local n, code = hints[i], hints[i + 1]
    if type(n) ~= "number" or type(code) ~= "number" or n < 0 or #out + n > SellTimes.WEEK then return nil end
    for _ = 1, n do out[#out + 1] = code end
  end
  if #out ~= SellTimes.WEEK then return nil end
  return out
end

-- "Sun 20:00" for a UTC weekday-hour plus the local offset in seconds (minutes kept for half-hour zones).
local function at(week, offset)
  local s = (week * 3600 + offset) % (SellTimes.WEEK * 3600)
  local day = math.floor(s / 86400)
  local h = math.floor(s / 3600) % 24
  local m = math.floor(s / 60) % 60
  return SellTimes.DAYS[day + 1], h, m
end

-- The best window in local time: long "Sun 20:00-23:00", short "Sun 20-23" ("Sun 19:30-22:30" with minutes).
function SellTimes.window(best, offset)
  local day, h, m = at(best, offset)
  local _, eh, em = at((best + 3) % SellTimes.WEEK, offset)
  local long = string.format("%s %02d:%02d-%02d:%02d", day, h, m, eh, em)
  if m ~= 0 then return long, long end
  return long, string.format("%s %d-%d", day, h, eh == 0 and 24 or eh)
end

-- A day's best window as hours only, in local time: long "19:00-22:00", short "19-22".
function SellTimes.hours(start, offset)
  local _, h, m = at(start, offset)
  local _, eh, em = at((start + 3) % SellTimes.WEEK, offset)
  local long = string.format("%02d:%02d-%02d:%02d", h, m, eh, em)
  if m ~= 0 then return long, long end
  return long, string.format("%d-%d", h, eh == 0 and 24 or eh)
end

-- Local time minus UTC in seconds, from date("*t", t) and date("!*t", t) for the same moment.
function SellTimes.offset(localT, utcT)
  if type(localT) ~= "table" or type(utcT) ~= "table" then return 0 end
  local days = (localT.yday or 0) - (utcT.yday or 0)
  if days > 1 then days = -1 elseif days < -1 then days = 1 end -- across New Year
  return ((days * 24 + (localT.hour or 0) - (utcT.hour or 0)) * 60 + (localT.min or 0) - (utcT.min or 0)) * 60
end

-- "Horde Normal" for the market key "/Normal/Horde" (ADR 0005).
function SellTimes.marketName(key)
  local ruleset, faction = tostring(key or ""):match("^/([^/]+)/([^/]+)$")
  return ruleset and (faction .. " " .. ruleset) or tostring(key or "")
end

-- "17:00" today, "tomorrow", the weekday ("Thu") or "next Thu" a week ahead: how the tooltip names a window
-- starting at UTC weekday-hour start, by local day, so a weekday never reads as today (#374). offset is a
-- number or a function(time); returns the anchor and the local offset at the window's start.
local function anchorOf(start, now, offset)
  local nowWeek = SellTimes.weekHour(now)
  local untilStart = (start - nowWeek) % SellTimes.WEEK
  local offsetNow = offset
  if type(offset) == "function" then
    offsetNow = offset(now)
    offset = offset(now - now % 3600 + untilStart * 3600)
  end
  offset, offsetNow = tonumber(offset) or 0, tonumber(offsetNow) or 0
  local day, h, m = at(start, offset)
  local startAt = now - now % 3600 + untilStart * 3600
  local days = math.floor((startAt + offset) / 86400) - math.floor((now + offsetNow) / 86400)
  local anchor
  if days <= 0 then
    anchor = string.format("%02d:%02d", h, m)
  elseif days == 1 then
    anchor = "tomorrow"
  elseif days >= 7 then
    anchor = "next " .. day
  else
    anchor = day
  end
  return anchor, offset, offsetNow
end

-- The data file's entry for an item, or nil when the file can't be used (no or stale data, another market).
local function entryOf(data, id, market, now)
  if type(data) ~= "table" or data.version ~= SellTimes.VERSION or type(data.items) ~= "table" then return nil end
  if not market or data.market ~= market then return nil end
  if type(now) ~= "number" or now <= 0 or type(data.generated) ~= "number" then return nil end
  if math.abs(now - data.generated) > SellTimes.STALE then return nil end
  return data.items[id] or false
end

-- When an item is cheapest to buy (#469), from the companion's buy fields; nil when the file can't be used or
-- has none for the item. Arguments as for hint. Returns { window, short (the cheapest 3 hours of the week in
-- local time, as hint's), day ("Tuesday", the weekday with the lowest prices, by the companion's local day),
-- low (usual lowest listed unit price then, copper), compareLabel ("Tue vs now", "05:00 vs now"; "Now" while
-- in the window), inWindow }.
function SellTimes.buy(data, id, market, now, offset)
  local entry = entryOf(data, id, market, now)
  if not entry then return nil end
  local start, day = entry.buy, entry.buyDay
  if type(start) ~= "number" or start < 0 or start >= SellTimes.WEEK then return nil end
  local anchor, at0 = anchorOf(start, now, offset)
  local window, short = SellTimes.window(start, at0)
  local inWindow = (SellTimes.weekHour(now) - start) % SellTimes.WEEK < 3
  return { window = window, short = short, day = type(day) == "number" and SellTimes.FULL_DAYS[day] or nil,
    low = type(entry.buyLow) == "number" and entry.buyLow > 0 and entry.buyLow or nil, inWindow = inWindow,
    compareLabel = inWindow and "Now" or (anchor:sub(1, 1):upper() .. anchor:sub(2) .. " vs now") }
end

-- Lists weekday indexes (1 = Monday) as words: a run of three or more as "Mon to Thu" ("Mon-Thu" short),
-- two as "Wed and Thu" ("Wed, Thu"), one as "Saturday" ("Sat"), others joined.
local function dayList(list, short)
  local names = SellTimes.DAYS
  if #list == 1 then return short and names[list[1]] or SellTimes.FULL_DAYS[list[1]] end
  local run = list[#list] - list[1] == #list - 1
  if run and #list >= 3 then
    return names[list[1]] .. (short and "-" or " to ") .. names[list[#list]]
  end
  local parts = {}
  for i, d in ipairs(list) do parts[i] = names[d] end
  if short then return table.concat(parts, ", ") end
  return table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]
end

SellTimes.FLAT_DAYS = "No weekday stands out right now."

-- The best days to sell from the whole market (#534, mockup https://claude.ai/artifact/EbRa8Q6sWU5fAHMXiM2X1V),
-- for item id: the companion pools every item's price by local weekday (trend removed), and herbs apart when
-- they differ. nil without that data. Else { pct (7 percents, Monday first), herbs (true for the herbs'
-- rule), days (how many days it spans), flat = true when no day stands out (under 2 points between the
-- highest and lowest), or best and avoid (weekday lists: at least half the highest and 0.5%, at most half
-- the lowest and -1.5%), cheaper (whole percent, the avoid days under the best), short ("Mon-Thu (avoid
-- Sat)") and sentence }.
function SellTimes.weekdays(data, id)
  local w = type(data) == "table" and type(data.weekdays) == "table" and data.weekdays or nil
  if not w then return nil end
  local herb = false
  if type(w.herbs) == "table" and type(w.herbItems) == "table" then
    for _, h in ipairs(w.herbItems) do
      if h == id then herb = true break end
    end
  end
  local list = herb and w.herbs or w.all
  if type(list) ~= "table" or #list ~= 7 then
    herb, list = false, w.all
    if type(list) ~= "table" or #list ~= 7 then return nil end
  end
  local out = { pct = {}, herbs = herb, days = tonumber(w.days) }
  local top, bottom = -math.huge, math.huge
  for d = 1, 7 do
    local p = (tonumber(list[d]) or 0) / 10
    out.pct[d] = p
    top, bottom = math.max(top, p), math.min(bottom, p)
  end
  if top - bottom < 2 then
    out.flat, out.sentence = true, SellTimes.FLAT_DAYS
    return out
  end
  local best, avoid, sumBest, sumAvoid = {}, {}, 0, 0
  for d, p in ipairs(out.pct) do
    if p >= math.max(0.5, top / 2) then best[#best + 1], sumBest = d, sumBest + p end
    if p <= math.min(-1.5, bottom / 2) then avoid[#avoid + 1], sumAvoid = d, sumAvoid + p end
  end
  if #best == 0 then
    -- Under half a percent at best: the highest day alone.
    for d, p in ipairs(out.pct) do if p == top then best[1], sumBest = d, p break end end
  end
  out.best, out.avoid = best, avoid
  local label = herb and "Best days for herbs: " or "Best days: "
  out.sentence = label .. dayList(best) .. "."
  out.short = dayList(best, true)
  if #avoid > 0 then
    out.cheaper = math.floor(sumBest / #best - sumAvoid / #avoid + 0.5)
    out.sentence = out.sentence .. string.format(" Avoid %s, usually about %d%% cheaper.", dayList(avoid), out.cheaper)
    out.short = out.short .. " (avoid " .. dayList(avoid, true) .. ")"
  end
  return out
end

-- data:   ns.SellTimesData (or nil)
-- id:     the item ID (a number)
-- market: the current market key; data for another market says nothing about this one
-- now:    the server time
-- offset: local time minus UTC in seconds, or a function(time) giving it at a time, so a best window
--         across a daylight saving change is shown in the time it will be then
-- Returns nil when there is nothing to say (no or stale data, another market), { none = true } when the
-- data is there but the item has too few sales, else the hint:
--   rating 0-3 and word ("Best", "Good", "Average", "Slow"), betterBy (percent or nil), duration (0 = wait,
--   else 2, 8 or 24 hours), window and short (the week's best window in local time), today and todayShort
--   (today's best 3 hours in local time, #263, or nil), inToday (now is in them), line (the Post screen's
--   sentence) and lead (its coloured start), better and advice (the parts of its tail), compareLabel and
--   compare (the tooltip's "Thu vs now" row, nil in the best window) and todo (its Advice row), low
--   (lowest listed unit price in the best window, copper, #380; nil in older data files), price and sold
--   (estimated sale price and item-wide units, both counting cancelled listings), days, market (name),
--   bestDays (the whole market's best days, "Mon-Thu (avoid Sat)", #534; nil without them or when no day
--   stands out).
function SellTimes.hint(data, id, market, now, offset)
  local entry = entryOf(data, id, market, now)
  if entry == nil then return nil end
  local codes = entry and SellTimes.codes(entry.hints)
  local best = entry and entry.best
  if not (codes and type(best) == "number" and best >= 0 and best < SellTimes.WEEK) then return { none = true } end
  local nowWeek = SellTimes.weekHour(now)
  local untilBest = (best - nowWeek) % SellTimes.WEEK
  -- What the tooltip calls the best time (#374), by local day: its start time today, "tomorrow", its weekday,
  -- or "next Mon" a week ahead, so a weekday never reads as today.
  local anchor, offsetNow
  anchor, offset, offsetNow = anchorOf(best, now, offset)
  local rating, advice, betterBy = SellTimes.decode(codes[nowWeek + 1])
  local duration = SellTimes.DURATIONS[advice]
  local window, short = SellTimes.window(best, offset)
  local out = { rating = rating, word = SellTimes.WORDS[rating], betterBy = betterBy, duration = duration,
    window = window, short = short, price = entry.price, sold = entry.sold, days = data.days,
    low = type(entry.low) == "number" and entry.low or nil,
    market = SellTimes.marketName(data.market), generated = data.generated }
  local week = SellTimes.weekdays(data, id)
  out.bestDays = week and week.short
  -- Today's best 3 hours (#263): dayBest holds one UTC weekday-hour per day, Monday first, with days
  -- as the companion cut them (data.utcOffset hours east of UTC: Oslo). Shown in the player's local time.
  local dayOffset = type(data.utcOffset) == "number" and data.utcOffset * 3600 or offsetNow
  local day = (math.floor((now + dayOffset) / 86400) + 3) % 7
  local todayStart = type(entry.dayBest) == "table" and entry.dayBest[day + 1]
  if type(todayStart) == "number" and todayStart >= 0 and todayStart < SellTimes.WEEK then
    out.today, out.todayShort = SellTimes.hours(todayStart, offsetNow)
    out.inToday = (nowWeek - todayStart) % SellTimes.WEEK < 3
  end

  if rating == 0 then
    out.better, out.advice = "now", "post 2h now"
    out.todo = "Post 2h now"
    out.lead = "Best time now."
    out.line = "Best time now. Post 2h."
    out.explain = "Now is in the best 3 hours of the week, so a 2h auction sells while it lasts."
    return out
  end
  -- The tooltip's comparison row (#374): the week's best 3 hours against the next 3, split into price and
  -- expected sales when the data file has the split for this hour, else the blended price-equivalent of the
  -- score (rank.rs).
  out.compareLabel = anchor:sub(1, 1):upper() .. anchor:sub(2) .. " vs now"
  local split = SellTimes.codes(entry.split)
  local price, sales = SellTimes.decodeSplit(split and split[nowWeek + 1])
  if betterBy == nil then
    out.better = "no sales expected now"
    out.compareLabel, out.compare = "Sales now", "None expected"
  elseif betterBy == 0 then
    out.better = "about as good as now"
  else
    out.better = betterBy .. "% better"
  end
  if betterBy ~= nil then
    if price then
      out.compare = "Price " .. SellTimes.change(price) .. ", sales " .. SellTimes.change(sales)
    elseif betterBy == 0 then
      out.compare = "About the same"
    else
      -- No split (a data file from before #374, or one that would not add up): the blended figure.
      out.compare = "+" .. betterBy .. "% price and sales"
    end
  end
  if duration == 0 then
    out.advice = "wait until then"
    out.todo = "Wait until " .. anchor
    out.explain = "Even a 24h auction posted now would end before then."
  elseif untilBest < duration then
    out.advice = "post " .. duration .. "h"
    out.todo = "Post " .. duration .. "h now"
    out.explain = string.format("A %dh auction posted now is still up when the best time starts.", duration)
  else
    -- A "good" hour far from the best window: nearly as good, so posting now is fine.
    out.advice = "or post 2h now"
    out.todo = "Post 2h now"
    out.explain = "Now is nearly as good as the best time, so a 2h auction now is fine too."
  end
  -- The Post line, as in the mockups (#221, #263): the advice when there is one, else how much better the
  -- best time is.
  local tail = (duration == 0 or untilBest < duration) and out.advice or out.better
  if out.inToday and rating == 1 then
    out.lead = "Best time today."
    out.line = string.format("%s This week's best is %s, %s.", out.lead, short, tail)
  elseif out.today and todayStart == best then
    out.lead = out.word .. " now."
    out.line = string.format("%s Best today %s, the best of the week, %s.", out.lead, out.todayShort, tail)
  elseif out.today then
    out.lead = out.word .. " now."
    out.line = string.format("%s Best today %s, this week %s, %s.", out.lead, out.todayShort, short, tail)
  else
    out.lead = out.word .. " now."
    out.line = string.format("%s Best %s, %s.", out.lead, short, tail)
  end
  return out
end

-- The Best time to sell chart (#503): how good each local hour of the day and each local weekday is to sell,
-- with the same score as Best this week (1 in the best window, 100 / (100 + betterBy) elsewhere, 0 with no
-- sales expected), averaged over the week's hours that fall on it. Arguments as for hint. Returns nil without
-- a usable hint, else { hours = 24 bars (index 1 = 00:00, local time) of { score, price (the usual lowest
-- listing then, about: the best window's low over the hour's price split, nil without either), sales (percent
-- against the best hours, nil without a split) }, best (the best window's local start hour), window, nowHour,
-- nowLabel, weekdays (SellTimes.weekdays: the whole market's best days, #534, or nil) }.
function SellTimes.chart(data, id, market, now, offset)
  local h = SellTimes.hint(data, id, market, now, offset)
  if not h or h.none then return nil end
  local entry = data.items[id]
  local codes = SellTimes.codes(entry.hints)
  local split = SellTimes.codes(entry.split)
  local off = type(offset) == "function" and offset(now) or offset
  off = tonumber(off) or 0
  local function bars(n)
    local out = {}
    for i = 1, n do out[i] = { score = 0, n = 0, price = 0, pn = 0, sales = 0, sn = 0 } end
    return out
  end
  local hours = bars(24)
  local low = type(entry.low) == "number" and entry.low > 0 and entry.low or nil
  for w = 0, SellTimes.WEEK - 1 do
    local _, _, betterBy = SellTimes.decode(codes[w + 1])
    local score = betterBy and 100 / (100 + betterBy) or 0
    local price, sales = SellTimes.decodeSplit(split and split[w + 1])
    local lw = math.floor((w * 3600 + off) / 3600) % SellTimes.WEEK
    local b = hours[lw % 24 + 1]
    b.score, b.n = b.score + score, b.n + 1
    if price and low then b.price, b.pn = b.price + low * 100 / price, b.pn + 1 end
    if sales then b.sales, b.sn = b.sales + 100 * 100 / sales, b.sn + 1 end
  end
  local function finish(list)
    for i, b in ipairs(list) do
      list[i] = { score = b.n > 0 and b.score / b.n or 0,
        price = b.pn > 0 and math.floor(b.price / b.pn + 0.5) or nil,
        sales = b.sn > 0 and (math.floor(b.sales / b.sn + 0.5) - 100) or nil }
    end
    return list
  end
  hours = finish(hours)
  -- The gold hours start where the line's window does (its offset is the one at the window's start, across a
  -- daylight saving change). Days come from the whole market (#534): no single item has the weeks to show its own.
  local best = tonumber(h.window:match("(%d%d):")) or math.floor((entry.best * 3600 + off) / 3600) % 24
  -- Now on the local clock (#513), for the chart's marker and the verdict's "(Mon 22:00)".
  -- From now's UTC hour, as the bars bucket hours, so a half-hour zone marks the bar the verdict rates.
  local nowWeek = math.floor((SellTimes.weekHour(now) * 3600 + off) / 3600) % SellTimes.WEEK
  local nowHour = nowWeek % 24
  return { hours = hours, best = best, window = h.window, weekdays = SellTimes.weekdays(data, id), nowHour = nowHour,
    nowLabel = string.format("%s %02d:00", SellTimes.FULL_DAYS[math.floor(nowWeek / 24) + 1]:sub(1, 3), nowHour) }
end

-- The hover text under the Post screen's line: what the hint is based on. money formats copper.
function SellTimes.details(h, money)
  if h.none then
    return { "Better AH needs about a week of regular sales of an item before it can say when it sells best.",
      SellTimes.NOTE }
  end
  local lines = {
    string.format("%s, last %s.", h.market, h.days == 1 and "day" or ((h.days or 0) .. " days")),
    h.today and ("Best today: " .. h.today .. ".") or false,
    "Best this week: " .. h.window .. ".",
    -- How now compares (#471): the tooltip's "<Thu> vs now" row, so the Post line can leave it to hover.
    h.compare and ((h.compareLabel or "Then vs now") .. ": " .. h.compare .. ".") or false,
    -- The lowest listing in those hours, the price a post then undercuts (#380). Not the old estimated
    -- sale price or item-wide sold count: both counted cancelled listings and didn't match Post.
    h.low and h.low > 0 and money and ("Lowest listing then: " .. money(h.low) .. " each.") or false,
    h.explain,
    SellTimes.NOTE,
  }
  local out = {}
  for _, l in ipairs(lines) do
    if l then out[#out + 1] = l end
  end
  return out
end

ns.SellTimes = SellTimes
return SellTimes
