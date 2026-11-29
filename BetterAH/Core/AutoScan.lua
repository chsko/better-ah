-- When to scan the auction house by itself (#30): pure rules, no WoW API.
-- A scan runs when the auction house is open and the last full scan of the market is INTERVAL old (or
-- there is none). A failed scan tries again after RETRIES[1], then RETRIES[2], and so on. Never within
-- THROTTLE of the last full scan request or answer of any addon (#114): the server answers one per 15
-- minutes per account and ignores the rest, so asking sooner only ends in a timeout. A request whose
-- answer never shows (the auction house closed, a /reload, a timeout) spends the 15 minutes too: in the
-- debug log of #274 every request within 15 minutes of an interrupted one went unanswered. Both
-- times are in saved variables, so the wait survives a reload; the failure count below does not.
local _, ns = ...
ns = ns or {}

local AutoScan = {}

AutoScan.INTERVAL = 15 * 60
AutoScan.RETRIES = { 2 * 60, 5 * 60, 15 * 60 }
AutoScan.THROTTLE = 15 * 60
-- Seconds after the auction house opens before a due scan starts (Blizzard's window opens first), how
-- long a scan waits behind a post or a buy, and how often the title's countdown is redrawn.
AutoScan.FIRST_DELAY, AutoScan.BUSY_DELAY, AutoScan.TICK = 2, 10, 30

-- Seconds until the next scan is due (0: now). lastScan: when the last full scan finished (nil: never).
-- failures: scans failed in a row since the last good one, the last at failedAt.
-- askedAt: when any addon last asked the server for a full scan; answeredAt: when the server last answered
-- one (nil: not known). The later of the two starts the server's 15 minutes.
function AutoScan.wait(lastScan, now, failures, failedAt, askedAt, answeredAt)
  return math.max(AutoScan.ownWait(lastScan, now, failures, failedAt), AutoScan.throttleWait(now,
    AutoScan.windowFrom(askedAt, answeredAt)))
end

-- When the server's 15 minutes started: the later of the last request and the last answer, or nil.
function AutoScan.windowFrom(askedAt, answeredAt)
  if askedAt and answeredAt then return math.max(askedAt, answeredAt) end
  return askedAt or answeredAt
end

function AutoScan.ownWait(lastScan, now, failures, failedAt)
  if failures and failures > 0 then
    local retry = AutoScan.RETRIES[math.min(failures, #AutoScan.RETRIES)]
    return math.max(0, (failedAt or now) + retry - now)
  end
  if not lastScan then return 0 end
  return math.max(0, lastScan + AutoScan.INTERVAL - now)
end

-- Seconds until the server answers a full scan again. Never more than THROTTLE: a time from the future
-- (a clock that jumped, a hand-edited saved variable) must not stop scans for longer.
function AutoScan.throttleWait(now, from)
  if not from then return 0 end
  return math.min(AutoScan.THROTTLE, math.max(0, from + AutoScan.THROTTLE - now))
end

-- "in 11 min", "in a moment" (under a minute).
function AutoScan.within(seconds)
  if seconds < 60 then return "in a moment" end
  return "in " .. math.ceil(seconds / 60) .. " min"
end

-- The scan state for the title bar. s = { open, scanning, lastScan, now, failures, failedAt, why, held,
-- askedAt, askedBy, answeredAt }. held: a due scan waits for something else (sniping) to finish.
-- askedAt/askedBy: the last full scan request, "us" or "other"; answeredAt: the server's last answer.
function AutoScan.status(s)
  if s.scanning then return "Scanning the auction house..." end
  local last = s.lastScan and ("Scanned " .. ns.Time.ago(s.lastScan, s.now) .. ".") or "Not scanned yet."
  if not s.open then return last .. " Open the auction house to scan." end
  local due = AutoScan.wait(s.lastScan, s.now, s.failures, s.failedAt, s.askedAt, s.answeredAt)
  if s.held and due == 0 then return last .. " Next scan when sniping stops." end
  local wait = AutoScan.within(due)
  if s.failures and s.failures > 0 then
    return string.format("Scan failed: %s. Trying again %s.", s.why or "no answer", wait)
  end
  -- Held back by a request, not by our own last scan: say so, or the wait looks wrong.
  if s.askedAt and due > AutoScan.ownWait(s.lastScan, s.now) then
    if s.askedBy == "other" then
      return string.format("%s Another addon ran a full scan %s. Next scan %s.", last,
        ns.Time.ago(s.askedAt, s.now), wait)
    end
    if s.askedBy == "us" and not (s.answeredAt and s.answeredAt >= s.askedAt) then
      return string.format("%s Last request (%s) got no answer. Next scan %s.", last,
        ns.Time.ago(s.askedAt, s.now), wait)
    end
  end
  return last .. " Next scan " .. wait .. "."
end

ns.AutoScan = AutoScan
return AutoScan
