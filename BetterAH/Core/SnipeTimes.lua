-- Snipe times (#415, spec #412): when a Disenchant target's greens are cheapest, from the data file the
-- companion app downloads (SnipeTimes.lua at the addon root, ns.SnipeTimesData, format in
-- companion/core/src/snipe.rs). "Cheapest" means the most of the target's greens listed at or under its
-- max price, on average. Pure: data, market, time and local offset come in. Specs in spec/snipe_times_spec.lua.
local _, ns = ...
ns = ns or {}

local SnipeTimes = {}

SnipeTimes.VERSION = 1
SnipeTimes.WEEK = 168
SnipeTimes.WINDOW = 3
-- Older data than this is left unused, as without the file.
SnipeTimes.STALE = 3 * 86400
-- Under this many greens at or under the max, on average, in the best window: not enough to say.
SnipeTimes.MIN_GREENS = 1
SnipeTimes.DAYS = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }
SnipeTimes.SHORT_DAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
SnipeTimes.NOT_ENOUGH = "Best time to buy: not enough data yet"

local LOG2 = math.log(2)

-- A base-36 entry list ("a;b;...;", 168 entries) as an array of 168 strings, or nil if the count is off.
local function entries(s)
  if type(s) ~= "string" then return nil end
  local out = {}
  for e in s:gmatch("([^;]*);") do out[#out + 1] = e end
  if #out ~= SnipeTimes.WEEK then return nil end
  return out
end

-- The collected hours per UTC weekday-hour (index 1 = Monday 00 UTC), or nil.
function SnipeTimes.hours(data)
  local list = entries(data and data.hours)
  if not list then return nil end
  for i, e in ipairs(list) do list[i] = tonumber(e, 36) or 0 end
  return list
end

-- One band and type's string decoded: per weekday-hour a list { bucket, count, bucket, count, ... }.
local cache = setmetatable({}, { __mode = "k" })
function SnipeTimes.decode(s)
  local list = entries(s)
  if not list then return nil end
  for i, e in ipairs(list) do
    local pairsOut = {}
    for b, c in e:gmatch("(%w+):(%w+)") do
      pairsOut[#pairsOut + 1] = tonumber(b, 36)
      pairsOut[#pairsOut + 1] = tonumber(c, 36)
    end
    list[i] = pairsOut
  end
  return list
end

local function decoded(data, s)
  if type(s) ~= "string" then return nil end
  local byData = cache[data]
  if not byData then byData = {}; cache[data] = byData end
  local d = byData[s]
  if d == nil then d = SnipeTimes.decode(s) or false; byData[s] = d end
  return d or nil
end

-- How much of bucket b's count is at or under max copper: 1 for a bucket wholly under it, 0 for one
-- wholly over, and the share of the bucket's log-width under max for the bucket max falls in.
function SnipeTimes.share(b, step, max)
  if max <= 0 then return 0 end
  local part = math.log(max) / LOG2 * step - b
  if part >= 1 then return 1 end
  if part <= 0 then return 0 end
  return part
end

-- The 168 UTC weekday-hour averages of greens at or under max for a band and a set of item types
-- ({ cloth = true, ... }), and the hours; nil when the data has nothing for them.
function SnipeTimes.week(data, band, types, max)
  local hours = SnipeTimes.hours(data)
  local bands = type(data.bands) == "table" and data.bands[band]
  local step = tonumber(data.step) or 0
  if not (hours and step > 0 and type(types) == "table") then return nil end
  local totals = {}
  for i = 1, SnipeTimes.WEEK do totals[i] = 0 end
  for kind, on in pairs(types) do
    local list = on and type(bands) == "table" and decoded(data, bands[kind])
    if list then
      for i = 1, SnipeTimes.WEEK do
        local e = list[i]
        for j = 1, #e - 1, 2 do
          totals[i] = totals[i] + e[j + 1] * SnipeTimes.share(e[j], step, max)
        end
      end
    end
  end
  local out = {}
  for i = 1, SnipeTimes.WEEK do
    if hours[i] > 0 then out[i] = totals[i] / hours[i] end
  end
  return out, hours
end

-- data:   ns.SnipeTimesData (or nil)
-- market: the current market key; data for another market says nothing about this one
-- now:    the server time
-- offset: local time minus UTC in seconds
-- band:   the target's band ({ min, max }); types: its item types; max: its max price in copper
-- Hours are local hours starting at the zone's minutes past the hour (19:30 at UTC+5:30).
-- Returns nil when there is not enough data (no, stale or other-market file, an hour of the day never
-- collected, or under MIN_GREENS in the best window), else:
--   hours[1..24] average greens at or under max per local hour of the day (index 1 = 00:00),
--   days[1..7] average per local weekday hour (index 1 = Monday), best (local start hour of the
--   best 3-hour window, 0-23), bestDay (1-7), window ("22:00-01:00"), day ("Tuesday"), line (the tooltip's).
function SnipeTimes.forTarget(data, market, now, offset, band, types, max)
  if type(data) ~= "table" or data.version ~= SnipeTimes.VERSION then return nil end
  if not market or data.market ~= market then return nil end
  if type(now) ~= "number" or type(data.generated) ~= "number" then return nil end
  if math.abs(now - data.generated) > SnipeTimes.STALE then return nil end
  if not (type(band) == "table" and type(max) == "number" and max > 0) then return nil end
  local week = SnipeTimes.week(data, band.min, types, max)
  if not week then return nil end
  -- Whole hours shift the week; the minutes of a half-hour zone only move the labels.
  offset = tonumber(offset) or 0
  local shift = math.floor(offset / 3600)
  local minutes = math.floor((offset % 3600) / 60)
  local hourSum, hourN, daySum, dayN = {}, {}, {}, {}
  for h = 1, 24 do hourSum[h], hourN[h] = 0, 0 end
  for d = 1, 7 do daySum[d], dayN[d] = 0, 0 end
  for i = 1, SnipeTimes.WEEK do
    local v = week[i]
    if v then
      local l = (i - 1 + shift) % SnipeTimes.WEEK
      local h, d = l % 24 + 1, math.floor(l / 24) + 1
      hourSum[h], hourN[h] = hourSum[h] + v, hourN[h] + 1
      daySum[d], dayN[d] = daySum[d] + v, dayN[d] + 1
    end
  end
  local out = { hours = {}, days = {} }
  for h = 1, 24 do
    if hourN[h] == 0 then return nil end
    out.hours[h] = hourSum[h] / hourN[h]
  end
  local bestDay, bestDayValue
  for d = 1, 7 do
    out.days[d] = dayN[d] > 0 and daySum[d] / dayN[d] or 0
    if dayN[d] > 0 and (not bestDayValue or out.days[d] > bestDayValue) then bestDay, bestDayValue = d, out.days[d] end
  end
  local best, bestSum
  for h = 0, 23 do
    local sum = 0
    for k = 0, SnipeTimes.WINDOW - 1 do sum = sum + out.hours[(h + k) % 24 + 1] end
    if not bestSum or sum > bestSum + 1e-9 then best, bestSum = h, sum end
  end
  if bestSum / SnipeTimes.WINDOW < SnipeTimes.MIN_GREENS then return nil end
  out.best, out.bestDay = best, bestDay
  out.window = string.format("%02d:%02d-%02d:%02d", best, minutes, (best + SnipeTimes.WINDOW) % 24, minutes)
  out.day = SnipeTimes.DAYS[bestDay]
  out.line = string.format("Cheapest %s, best day %s", out.window, out.day)
  return out
end

ns.SnipeTimes = SnipeTimes
return SnipeTimes
