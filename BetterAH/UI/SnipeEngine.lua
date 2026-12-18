-- One snipe session for every kind of rule (#460, #462): disenchant targets, item snipes and buy orders.
-- One Start runs them all; SnipeQueue picks which rule is checked next (by expected profit, every ticked
-- rule at least once a minute) and ranks the finds of all kinds (most gold profit first, Any price on top)
-- for one Next buy card. One gold to keep and one optional spend cap count every kind's buys, and one log
-- holds the session. Layout follows the mockup linked from #460.
--
-- The three views stay the sources of their rules and finds. Each answers:
--   kind                                    "de", "item" or "order"
--   engineRules()                           { { key, weight, ... } } of its ticked rules that can be checked
--   engineBegin(run, engine), engineEnd()   the session starts and ends (sets the view's running and run)
--   engineCheck(rule, run, done, peek)      checks one rule, then calls done(problem) once
--   engineHold()                            why checks wait for the view (a buy out, a read, ...), or nil
--   engineBusy()                            whether a buy of the view waits for its answer
--   engineFinds()                           { { id, name, price, profit, any, at, ref } } it could buy now
--   engineFresh(find), engineFreshen(find)  whether a buy would be answered now; read the item again
--   engineBuy(find, how)                    buys inside a click or notch; the game call goes first (#130)
--   engineCard(find)                        { lines = { ... }, buy = "Buy for 9s" } for the card
--   enginePass(find)                        drops the find for the session
--   engineHeld()                            copper of buys with no answer yet that may have gone through
--   engineCount()                           its part of the status line, like "2 targets", or nil
-- and tells the engine what happened with engine:bought(copper, line), engine:say(line), engine:wantBuy()
-- and engine:note(text).
local _, ns = ...
ns = ns or {}

local Engine = {}
Engine.__index = Engine

-- Seconds between one check's end and the next (the auction house's throttle sets the real pace, #279), how
-- often held checks look again, how long a notch that found the auction house busy holds checks (#279), how
-- often a check still goes while the pointer rests on the card (#285), and how long Buy waits after a new
-- find took the top spot (#267).
Engine.REST, Engine.HOLD_POLL, Engine.BUY_INTENT, Engine.PEEK_EVERY, Engine.SWAP = 0.05, 0.25, 2, 5, 1.2
Engine.LOG_LINES = 14
Engine.WIDTH = 216 -- fits the narrowest detail pane (DetailPane.MIN 240)
-- The holds that come from buying; the disenchant source still looks up what a peek found during them.
Engine.POINTER = "your pointer is on the next buy"
Engine.READY = "the next buy is ready"
Engine.BUYING = "you're buying"
Engine.KINDS = { de = "Disenchant", item = "Item snipe", order = "Buy order", vendor = "Vendor flip" }
-- One height whether or not the quantity box shows, so the session block below never jumps (#551).
Engine.CARD_HEIGHT = 178
Engine.COLORS = { dim = "ff9d9d9d", good = "ff1eff00", bad = "ffff4040", hint = "ffffcc33", kind = "ffffd100",
  warn = "ffff9933" }

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end

function Engine.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, log = {}, spent = 0, passed = {},
    seen = {} }, Engine)
end

-- The views that feed the session, in the order their rules are listed.
function Engine:sources()
  local w, out = self.window, {}
  local de = w.disenchantView and w.disenchantView.snipe
  if de then out[#out + 1] = de end
  if w.itemSnipeView then out[#out + 1] = w.itemSnipeView end
  if w.buyOrdersView then out[#out + 1] = w.buyOrdersView end
  if w.vendorFlipView then out[#out + 1] = w.vendorFlipView end
  return out
end

-- Spend cap, gold to keep and the sound: one set for every kind (saved where Disenchant snipe kept it).
function Engine:settings()
  return ns.SnipeView.settings(self.addon)
end

function Engine:api() return self.addon.snipeAPI end

function Engine:now()
  local api = self.addon.auctionAPI
  return api and api:now() or 0
end

function Engine:fineTime()
  local t = self.env.GetTime and self.env.GetTime()
  return tonumber(t) or self:now()
end

function Engine:after(seconds, fn)
  local timer = self.env.C_Timer
  if timer and timer.After then timer.After(seconds, fn) end
end

-- Every ticked rule of every kind, each with its source (src).
function Engine:rules()
  local out = {}
  for _, src in ipairs(self:sources()) do
    for _, r in ipairs(src:engineRules()) do
      r.src = src
      out[#out + 1] = r
    end
  end
  return out
end

-- Every find that could be bought now, best first (SnipeQueue.rank); passed ones are left out. quick: inside a
-- click or notch, where sources skip any work that isn't needed to name the finds (#130).
function Engine:finds(quick)
  if not self.running then return {} end
  -- The full list (pruned) is kept until the next refresh or for at most a second: the card, the status, the tabs
  -- and the hold poll all read it, and building it with hundreds of finds waiting stuttered the game (#484).
  -- A click or notch (quick) always builds its own.
  local cache, now = self.findsCache, self:fineTime()
  if not quick and cache and now - cache.at < Engine.FINDS_FOR and now >= cache.at then return cache.list end
  local all, total = {}, 0
  local maxBuy = self:settings().maxBuy or 0
  self.overMax = self.overMax or {}
  for _, src in ipairs(self:sources()) do
    -- A source with many finds hands over its best few and how many it has in all (the disenchant one, #484).
    local list, count = src:engineFinds(quick)
    local kept = 0
    for _, f in ipairs(list) do
      -- A find dearer than Max per buy is left out, said once (#511): it would sit on the card unbuyable.
      local over = maxBuy > 0 and (tonumber(f.price) or 0) > maxBuy and not f.unread
      -- Said once per item and kind: an order's or a stack's id changes with its size and cost.
      local said = (f.kind or "") .. ":" .. tostring(f.name or f.id)
      if over and not self.overMax[said] then
        self.overMax[said] = true
        self:say(string.format("Skipped %s: %s is over Max per buy (%s).", f.name or "an item", money(f.price),
          money(maxBuy)))
      end
      if not self.passed[f.id] and not over then
        f.src, f.kind = src, src.kind
        all[#all + 1] = f
        kept = kept + 1
      end
    end
    total = total + kept + math.max(0, (count or #list) - #list)
  end
  self.findTotal = total
  ns.SnipeQueue.rank(all)
  if not quick then self.findsCache = { at = now, list = all } end
  return all
end

-- Seconds a built find list is reused (#484).
Engine.FINDS_FOR = 1

-- Forgets the built find list: something changed what can be bought.
function Engine:dirty()
  self.findsCache = nil
end

function Engine:top()
  return self:finds()[1]
end

-- Whether a buy of find keeps the session's limits: true, or false and why.
function Engine:canBuy(find)
  local s, api = self:settings(), self:api()
  local cash = api and api:money()
  local ok, why = ns.SnipeQueue.canBuy(find.price, cash, s.keep, s.cap, self.spent, s.maxBuy)
  if not ok then return ok, why end
  local held = 0
  for _, src in ipairs(self:sources()) do held = held + (src.engineHeld and src:engineHeld() or 0) end
  if s.cap > 0 and held > 0 and self.spent + held + find.price > s.cap then
    return false, "over your spend cap for this session if buys still waiting for an answer went through"
  end
  return true
end

-- The most copper a source may plan to spend now under the cap (nil: no cap).
function Engine:capLeft()
  local cap = self:settings().cap
  if cap <= 0 then return nil end
  local held = 0
  for _, src in ipairs(self:sources()) do held = held + (src.engineHeld and src:engineHeld() or 0) end
  return math.max(0, cap - self.spent - held)
end

function Engine:busy()
  for _, src in ipairs(self:sources()) do
    if src:engineBusy() then return true end
  end
  return false
end

-- Whether the pointer is on the Next buy card (its buttons included). IsVisible, not IsShown: sniping goes
-- on behind other views, and IsMouseOver tests only the rectangle.
function Engine:pointerOnCard()
  local card = self.card
  return card ~= nil and card:IsVisible() and card.IsMouseOver ~= nil and card:IsMouseOver() and true or false
end

function Engine:cardShown()
  return self.running and self.box ~= nil and self.box:IsVisible() and true or false
end

-- Why the next check waits (#96), or nil. Checks keep the auction house's one query pipe busy, and a buy sent
-- while it is busy gets no answer. Checks go on while a find waits, so a cheaper one can still turn up (#267),
-- but stop while a source's buy or read is out, a moment after a notch found the auction house busy, while
-- the pointer is on a card it can buy, and while a full or materials scan uses the pipe.
function Engine:holdReason()
  for _, src in ipairs(self:sources()) do
    local why = src:engineHold()
    if why then return why end
  end
  local top = self:top()
  if top and self.wantBuyAt and self:fineTime() - self.wantBuyAt < Engine.BUY_INTENT then return Engine.BUYING end
  if top and self:pointerOnCard() and self:canBuy(top) then return Engine.POINTER end
  local scan = self.addon.auctionAPI
  if scan and scan.pending then return "a full scan is running" end
  if self.window.materialScan then return "the materials scan is running" end
  return nil
end

-- Why sniping can't start now, or nil.
function Engine:cantStart()
  local api = self:api()
  if not (api and api:open()) then return "Open the auction house to snipe." end
  if #self:rules() == 0 then return "Tick a target, an item snipe, a buy order or the vendor sweep first." end
  return nil
end

function Engine:start()
  if self.running then return end
  local why = self:cantStart()
  if why then
    self.message = why
    return self:refresh()
  end
  self.running, self.run, self.message, self.problem = true, {}, nil, nil
  self.schedule = ns.SnipeQueue.Schedule.new()
  self.log, self.spent, self.passed, self.seen, self.overMax = {}, 0, {}, {}, {}
  -- What this session bought and missed, and when it ran (#486): shown on the pane, kept after Stop.
  self.boughtCount, self.missedCount, self.startedAt, self.endedAt = 0, 0, self:now(), nil
  self.shownId, self.swappedAt, self.wantBuyAt, self.cardNote = nil, nil, nil, nil
  self.checkedAt, self.lastCheck, self.checkSeconds, self.held, self.topId = nil, nil, nil, nil, nil
  self.topFind = nil
  for _, src in ipairs(self:sources()) do src:engineBegin(self.run, self) end
  self:say("Started sniping " .. self:ticked() .. ".")
  self:refresh()
  self:tick(self.run)
  self:clock(self.run)
end

function Engine:stop(why)
  if not self.running then return end
  self.running, self.run = false, nil
  self.endedAt = self:now()
  self:dirty()
  self.message = why
  for _, src in ipairs(self:sources()) do src:engineEnd() end
  self:refresh()
end

function Engine:toggle()
  if self.running then self:stop() else self:start() end
end

-- One check: the next rule SnipeQueue picks. The next check starts REST seconds after this one ends.
function Engine:tick(run)
  if not (self.running and self.run == run) then return end
  local rules = self:rules()
  if #rules == 0 then return self:stop("Nothing ticked is left to check, so sniping stopped.") end
  local hold = self:holdReason()
  -- A check now and then while the pointer rests on the card, so a more profitable find can take the top
  -- spot (#285). Counted from the end of the last check, so checks can't run back to back.
  local peek = hold == Engine.POINTER and (self.checkedAt == nil
    or self:fineTime() - self.checkedAt >= Engine.PEEK_EVERY)
  if peek then hold = nil end
  if hold ~= self.held then
    self.held = hold
    self:refresh()
  end
  if hold then
    -- The pointer is on the card: a find a browse has made stale is read again now, so Buy is ready (#273).
    local top = self:top()
    if top and hold == Engine.POINTER and not top.src:engineFresh(top) then top.src:engineFreshen(top) end
    return self:after(Engine.HOLD_POLL, function() self:tick(run) end)
  end
  local api = self:api()
  if not (api and api:open()) then return self:stop("The auction house closed, so sniping stopped.") end
  local rule = self.schedule:next(rules, self:now())
  -- A rule a source asked to check again next (a find gone, a buy made): it goes before the schedule's pick.
  local soon = self.soon
  self.soon = nil
  for _, r in ipairs(rules) do
    if soon and r.key == soon then rule = r end
  end
  local started, finished = self:fineTime(), false
  self.checkedAt, self.checking = started, rule
  rule.src:engineCheck(rule, run, function(problem)
    if finished or self.run ~= run then return end
    finished = true
    -- The next check is set first, so an error below can't stall the loop.
    self:after(Engine.REST, function() self:tick(run) end)
    local took = math.max(0.1, self:fineTime() - started)
    self.checkSeconds = self.checkSeconds and (self.checkSeconds * 0.8 + took * 0.2) or took
    self.schedule:checked(rule.key, self:rules(), self:now(), self.checkSeconds)
    self.checkedAt, self.lastCheck, self.problem, self.checking = self:fineTime(), self:now(), problem, nil
    self:refresh()
  end, peek)
  self:refresh()
end

-- Keeps "checked Xs ago" and the Buy button current while nothing else redraws: once a second, the status
-- line and the card alone.
function Engine:clock(run)
  if not (self.running and self.run == run) then return end
  self:after(1, function()
    if not (self.running and self.run == run) then return end
    self.pulse = not self.pulse
    self:renderHeader()
    if self.box and self.box:IsVisible() then self:showCard() end
    self:clock(run)
  end)
end

-- Seconds a check takes, for the Every column before the session has timed any (#279: about 3 with pages).
Engine.CHECK_GUESS = 3

-- About how many seconds go between two checks of each ticked rule (by key), from SnipeQueue.every: what the
-- Every column shows (#463). Uses the session's measured check time once it has one.
function Engine:everyByKey()
  return ns.SnipeQueue.every(self:rules(), self.checkSeconds or Engine.CHECK_GUESS)
end

-- An Every cell: "Off" for an unticked rule, done (like "Done" or "Filled") for one that is, else the time
-- between its checks, like "8s" or "2m".
function Engine.everyText(seconds, on, done)
  if not on then return "|cff9d9d9dOff|r" end
  if done then return "|cff9d9d9d" .. done .. "|r" end
  if not seconds then return "-" end
  if seconds < 60 then return string.format("%ds", math.max(1, math.floor(seconds + 0.5))) end
  return string.format("%dm", math.floor(seconds / 60 + 0.5))
end

-- Per kind ("de", "item", "order"): how many rules are ticked, and whether finds of the kind wait (#463).
function Engine:kindCounts()
  local counts, waiting = {}, {}
  for _, src in ipairs(self:sources()) do
    local n = 0
    for _, r in ipairs(src:engineRules()) do
      if not r.watch then n = n + 1 end
    end
    counts[src.kind] = n
  end
  for _, f in ipairs(self:finds()) do waiting[f.kind] = true end
  return counts, waiting
end

-- Checks a rule next (by key), ahead of the schedule.
function Engine:checkSoon(key)
  self.soon = key
end

-- A notch or click found the auction house busy: checks hold BUY_INTENT seconds so the next one finds it free.
function Engine:wantBuy()
  self.wantBuyAt = self:fineTime()
end

-- The log's look (#514, mockup approved 2026-12-14): a dim timestamp, then the line coloured by what happened.
-- { prefix, colour }, first match wins; anything else is grey.
Engine.LOG_COLORS = {
  { "Bought", "ff1eff00" }, { "Found", "ffffd100" },
  { "Not bought", "ffff6060" }, { "Not sent", "ffff6060" }, { "Can't buy", "ffff6060" }, { "Skipped", "ffff6060" },
  { "No answer", "ffff6060" }, { "Missed", "ffff6060" }, { "The game blocked", "ffff6060" },
  { "Started", "ffffffff" },
}
Engine.LOG_STAMP, Engine.LOG_INFO = "ff8a7a5a", "ffb0b0b0"

-- The log lines ("HH:MM text", newest first) as the pane shows them.
function Engine.logText(lines)
  local out = {}
  for i, line in ipairs(lines) do
    local stamp, text = line:match("^(%d%d:%d%d) (.*)$")
    if not stamp then stamp, text = nil, line end
    local c = Engine.LOG_INFO
    for _, pair in ipairs(Engine.LOG_COLORS) do
      if text:sub(1, #pair[1]) == pair[1] then c = pair[2] break end
    end
    -- An item link inside keeps its quality colour; the line's colour picks up again after it.
    text = text:gsub("|r", "|r|c" .. c)
    out[i] = (stamp and ("|c" .. Engine.LOG_STAMP .. stamp .. "|r  ") or "") .. "|c" .. c .. text .. "|r"
  end
  return table.concat(out, "\n")
end

function Engine:say(text)
  local stamp = type(self.env.date) == "function" and self.env.date("%H:%M", self:now()) or ""
  table.insert(self.log, 1, (stamp ~= "" and (stamp .. " ") or "") .. text)
  while #self.log > Engine.LOG_LINES do table.remove(self.log) end
end

-- A source's buy didn't go through (gone, no answer, refused): counted as missed on the pane (#486).
function Engine:missed()
  self.missedCount = (self.missedCount or 0) + 1
end

-- Whether the pane has a session to show: one runs, or one ran since the window opened (#486).
function Engine:hasSession()
  return self.running or self.endedAt ~= nil
end

function Engine:note(text)
  self.cardNote = text
end

-- A source booked a buy: it counts toward the spend cap. n: the items it bought (1 when not given).
function Engine:bought(copper, line, n)
  self.spent = self.spent + (tonumber(copper) or 0)
  self.boughtCount = (self.boughtCount or 0) + (tonumber(n) or 1)
  self:dirty()
  if line then self:say(line) end
end

-- Buys the card. Runs inside a click or a mouse wheel notch (how names which, for the log): nothing but these
-- checks goes before the source's game call (#130).
function Engine:buy(how)
  if not self:cardShown() or self:busy() then return end
  local top = self:finds(true)[1]
  if not top then return end
  -- Only what the card shows, and not in the moment it changed (#267): a click or notch meant for the find
  -- before never buys a new one unseen.
  if top.id ~= self.shownId or (self.swappedAt and self:fineTime() - self.swappedAt < Engine.SWAP) then
    return self:refresh()
  end
  -- A source that works its card out again from the gold of now (an order's plan) shows a changed card, not buys.
  if top.src.engineStill then
    local still, note = top.src:engineStill(top)
    if not still then
      self:dirty()
      self:watchTop()
      self.cardNote = note
      return self:refresh()
    end
  end
  local ok, why = self:canBuy(top)
  if not ok then
    self.cardNote = "Can't buy " .. top.name .. ": " .. why .. "."
    return self:refresh()
  end
  self.cardNote = nil
  top.src:engineBuy(top, how)
  self:dirty()
end

function Engine:pass()
  local top = self:top()
  if not top or self:busy() then return end
  self.passed[top.id] = true
  top.src:enginePass(top)
  self:refresh()
end

-- Notes a new top find: Buy waits SWAP seconds when it pushed a waiting one down, and a find not on top before
-- this session is logged with the find sound.
function Engine:watchTop()
  local finds = self:finds()
  local top = finds[1]
  local id = top and top.id
  if id == self.topId then return top end
  local before, beforeFind = self.topId, self.topFind
  self.topId, self.topFind = id, top
  if not top then return nil end
  self.cardNote = nil
  -- A new top while the one before still waits: a better find turned up under the pointer (#267). A source
  -- that hands over only its best finds (#484) says itself whether the one before still waits.
  local src = beforeFind and beforeFind.src
  if src and src.engineHolds then
    if src:engineHolds(beforeFind) and not self.passed[before] then self.swappedAt = self:fineTime() end
  else
    for _, f in ipairs(finds) do
      if before and f.id == before then self.swappedAt = self:fineTime() end
    end
  end
  -- A find still to be read (a vendor sweep's cheapest listing, #493) is announced once it can be bought: a
  -- bid-only or gone listing never is (#508).
  if not self.seen[id] and not top.unread then
    self.seen[id] = true
    self:say(string.format("Found %s at %s.", top.name, money(top.price)))
    local api = self:api()
    if self:settings().sound and api and api.alert then api:alert() end
  end
  return top
end

-- Whether Buy shows as ready (#277): off the card it shows its price; on it, "Wait..." until the auction house
-- is free and the find was read since the last browse. A find over a limit shows ready too: a click says why.
function Engine:buyShown(top)
  if not self:pointerOnCard() then return true end
  if not self:canBuy(top) then return true end
  local api = self:api()
  local swapped = self.swappedAt and self:fineTime() - self.swappedAt < Engine.SWAP
  return api ~= nil and api:ready() and not swapped and top.src:engineFresh(top)
end

-- Redraws the window's snipe view (when it shows one) and the status line.
function Engine:refresh()
  self:dirty()
  -- The last ticked rule done, filled or unticked: the session ends now, not at the next check.
  if self.running and #self:rules() == 0 then
    return self:stop("Nothing ticked is left to check, so sniping stopped.")
  end
  if self.running then self:watchTop() end
  local w = self.window
  local view = w.model and w.model.view
  if view == "disenchant" and w.disenchantView then w.disenchantView:render()
  elseif view == "itemsnipe" and w.itemSnipeView then w.itemSnipeView:render()
  elseif view == "orders" and w.buyOrdersView then w.buyOrdersView:render()
  elseif view == "vendorflip" and w.vendorFlipView then w.vendorFlipView:render() end
  if w.snipeHub then w.snipeHub:render() end
  -- The badge, the sidebar dot and the title also change while another view shows (a stop from AH close, #486).
  self:renderHeader()
end

-- What is ticked, like "2 targets, 1 item", or "nothing ticked".
function Engine:ticked()
  local parts = {}
  for _, src in ipairs(self:sources()) do
    local part = src:engineCount()
    if part then parts[#parts + 1] = part end
  end
  return #parts > 0 and table.concat(parts, ", ") or "nothing ticked"
end

-- The status line beside Start: what runs, and when it last checked or why it waits.
function Engine:statusText()
  local what = self:ticked()
  if not self.running then
    return self.message or ("Not sniping. Ticked: " .. what .. ".")
  end
  local ago = self.lastCheck and math.max(0, self:now() - self.lastCheck)
  local text = "Sniping " .. what .. (self.held and (", paused: " .. self.held)
    or ago and (ago < 1 and ", checked just now" or string.format(", checked %ds ago", ago)) or "")
  if self.problem then text = text .. ". Last check failed: " .. self.problem end
  return text
end

-- Start/Stop and the Sniping badge, on the Snipe tab row (built by SnipeHub). The status line sits on the
-- session block of the pane (#486): the tab row has no room for it beside the badge.
function Engine:buildHeader(row, x)
  local env = self.env
  local start = env.CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  start:SetSize(Engine.START_WIDTH, 22)
  start:SetPoint("TOPLEFT", row, "TOPLEFT", x, -2)
  start:SetScript("OnClick", function() self:toggle() end)
  ns.Window.tooltip(env, start, "Start sniping", "Checks your ticked targets, item snipes and buy orders in one "
    .. "session, the most profitable most often and each at least once a minute. The best find shows on the "
    .. "Next buy card: click Buy or turn the mouse wheel over the card to buy it.")
  self.startButton = start
  self.headerRow, self.headerX = row, x
  -- The badge: green SNIPING with a pulsing dot while a session runs, grey NOT SNIPING otherwise (#486).
  local badge = env.CreateFrame("Frame", nil, row)
  badge:SetSize(Engine.BADGE_WIDTH, 18)
  badge:SetPoint("LEFT", start, "RIGHT", 8, 0)
  badge:EnableMouse(true)
  local bg = badge:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(badge)
  local dot = badge:CreateTexture(nil, "ARTWORK")
  dot:SetSize(7, 7)
  dot:SetPoint("LEFT", badge, "LEFT", 7, 0)
  local text = badge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("LEFT", dot, "RIGHT", 5, 0)
  badge:SetScript("OnEnter", function()
    local tip = env.GameTooltip
    if not tip then return end
    tip:SetOwner(badge, "ANCHOR_BOTTOM")
    tip:SetText(self.running and "Sniping" or "Not sniping")
    if tip.AddLine then tip:AddLine(self:statusText(), 1, 1, 1, true) end
    tip:Show()
  end)
  badge:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
  self.badge, self.badgeBg, self.badgeDot, self.badgeText = badge, bg, dot, text
end

Engine.START_WIDTH = 70
Engine.BADGE_WIDTH = 92 -- before the text is measured; then the badge fits its text

-- Start/Stop and the badge after the tabs while they fit in the list's width; in a narrower list (the pane
-- dragged wider) they go up to the title line's right end, clear of the tabs (#508).
function Engine:placeHeader(listWidth)
  local row, start, badge = self.headerRow, self.startButton, self.badge
  if not (row and start and badge) then return end
  if listWidth then self.headerWidth = listWidth end
  local width = self.headerWidth or ns.DetailPane.LIST_WIDTH
  -- A fixed badge room (the wider NOT SNIPING), so Start doesn't move when it is clicked.
  local need = Engine.START_WIDTH + 8 + Engine.BADGE_WIDTH
  local up = self.headerX + need > width
  if up == self.headerUp and width == self.headerPlaced then return end
  self.headerUp, self.headerPlaced = up, width
  start:ClearAllPoints()
  if not up then
    start:SetPoint("TOPLEFT", row, "TOPLEFT", self.headerX, -2)
  else
    start:SetPoint("BOTTOMLEFT", row, "TOPLEFT", width - need - 4, 6)
  end
end

-- The Next buy pane laid out for its width (#508): the card, the session block and the settings use it all.
function Engine:layoutPane(detailWidth)
  if not self.card then return end
  local width = math.max(Engine.WIDTH, math.floor((tonumber(detailWidth) or 0) - 24))
  self.card:SetWidth(width)
  for _, t in ipairs({ self.cardLabel, self.cardName, self.cardText, self.sessionHead, self.status, self.logText }) do
    t:SetWidth(width)
  end
  self.cardHover:SetWidth(width)
  self.buyButton:SetWidth(width - 64)
  self.qtyRow:SetWidth(width)
  for _, e in ipairs({ self.maxInput, self.capInput, self.keepInput }) do
    e:ClearAllPoints()
    e:SetPoint("BOTTOMLEFT", self.box, "BOTTOMLEFT", width - 80, e.y)
  end
end
Engine.BADGE_ON, Engine.BADGE_OFF = { 0.09, 0.24, 0.09 }, { 0.2, 0.18, 0.15 }
Engine.DOT_ON, Engine.DOT_OFF = { 0.45, 0.85, 0.4 }, { 0.55, 0.55, 0.55 }
Engine.TITLE, Engine.TITLE_RUNNING = "Better AH", "Better AH · Sniping"

function Engine:renderHeader()
  if self.startButton then self.startButton:SetText(self.running and "Stop" or "Start") end
  if self.badge then
    -- A quiet dark green with light green text while it runs, dark grey when not (#496: bright green shouted).
    local on = self.running
    local bg, dot = on and Engine.BADGE_ON or Engine.BADGE_OFF, on and Engine.DOT_ON or Engine.DOT_OFF
    self.badgeBg:SetColorTexture(bg[1], bg[2], bg[3], 1)
    self.badgeDot:SetColorTexture(dot[1], dot[2], dot[3], 1)
    self.badgeDot:SetAlpha(on and self.pulse and 0.35 or 1)
    self.badgeText:SetText(on and "|cff8fe388SNIPING|r" or "|cffbbbbbbNOT SNIPING|r")
    -- The box follows its text: dot, gaps and the word (#496).
    local textWidth = self.badgeText.GetStringWidth and self.badgeText:GetStringWidth() or 0
    self.badge:SetWidth(math.max(40, math.floor(7 + 7 + 5 + (tonumber(textWidth) or 0) + 9 + 0.5)))
    self:placeHeader()
  end
  if self.status then self.status:SetText(self:statusText()) end
  -- Seen from any view: a green dot on the Snipe sidebar entry and the window title (#486).
  local w = self.window
  local entry = w.buttons and w.buttons.snipe
  if entry and self.env then
    if not entry.runDot then
      local dot = entry:CreateTexture(nil, "OVERLAY")
      dot:SetSize(7, 7)
      dot:SetPoint("RIGHT", entry, "RIGHT", -10, 0)
      dot:SetColorTexture(Engine.DOT_ON[1], Engine.DOT_ON[2], Engine.DOT_ON[3], 1)
      entry.runDot = dot
    end
    entry.runDot:SetShown(self.running and true or false)
    entry.runDot:SetAlpha(self.pulse and 0.35 or 1)
  end
  local frame = w.frame
  if frame and frame.SetTitle then
    local title = self.running and Engine.TITLE_RUNNING or Engine.TITLE
    if frame.engineTitle ~= title then
      frame.engineTitle = title
      frame:SetTitle(title)
    end
  end
end

-- The Next buy card, the session log, spend cap, gold to keep and the sound, on the detail panel. Every Snipe
-- tab shows it while sniping runs (unless a form is open there).
function Engine:buildCard()
  local env, w = self.env, self.window
  local width = Engine.WIDTH
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  box:SetPoint("BOTTOMRIGHT", w.detailLayer, "BOTTOMRIGHT", -12, 12)
  box:Hide()
  box:EnableMouseWheel(true)
  -- A mouse wheel turn is a hardware event, so it can buy: each notch buys the card.
  box:SetScript("OnMouseWheel", function() self:buy("the mouse wheel") end)
  self.box = box
  local card = env.CreateFrame("Frame", nil, box)
  card:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  card:SetSize(width, Engine.CARD_HEIGHT)
  card:EnableMouse(true)
  self.card = card
  -- The pointer coming onto the card or leaving it redraws at once: Buy shows "Wait..." only on the card, and
  -- a stale find is read again as soon as the pointer arrives, not at the next check's end (#273, #277).
  card:SetScript("OnUpdate", function()
    local on = self:pointerOnCard()
    if on == self.drawnPointer then return end
    self.drawnPointer = on
    if not self.running then return end
    local top = on and not self:busy() and self:top()
    if top and not top.src:engineFresh(top) then top.src:engineFreshen(top) end
    self:refresh()
  end)
  local label = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
  label:SetWidth(width)
  label:SetHeight(12) -- kept when empty, so the card doesn't jump a line (#496)
  label:SetJustifyH("LEFT")
  self.cardLabel = label
  local name = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  name:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -4)
  name:SetWidth(width)
  name:SetJustifyH("LEFT")
  if name.SetWordWrap then name:SetWordWrap(false) end
  self.cardName = name
  self.cardHover = self:hoverItem(card, function() return self.running and self:top() or nil end)
  self.cardHover:SetPoint("TOPLEFT", name, "TOPLEFT", 0, 0)
  self.cardHover:SetSize(width, 16)
  local text = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -4)
  text:SetWidth(width)
  text:SetJustifyH("LEFT")
  text:SetSpacing(3)
  self.cardText = text
  local buy = env.CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
  buy:SetSize(width - 64, 24)
  buy:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
  buy:SetScript("OnClick", function() self:buy("the Buy button") end)
  ns.Window.tooltip(env, buy, "Buy", "Buys the find on the card. A mouse wheel notch over the card does the same.")
  self.buyButton = buy
  local pass = env.CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
  pass:SetSize(60, 24)
  pass:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", 0, 0)
  pass:SetText("Pass")
  pass:SetScript("OnClick", function() self:pass() end)
  ns.Window.tooltip(env, pass, "Pass", "Skips this find for the rest of the session.")
  self.passButton = pass
  self:buildQuantity(card, width)
  -- The session block (#486): "This session · 4 min" (or "Last session · 20:24 to 20:28" after Stop), what
  -- the session does now, then what it bought, spent and missed.
  local head = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  head:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -10)
  head:SetWidth(width)
  head:SetJustifyH("LEFT")
  self.sessionHead = head
  local status = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -3)
  status:SetWidth(width)
  status:SetJustifyH("LEFT")
  if status.SetMaxLines then status:SetMaxLines(2) end
  status:SetSpacing(2) -- two lines ("Sniping ..., paused: ...") mustn't touch
  -- Always two lines tall: "checked just now" wraps where "checked 1s ago" does not, and the stats and log
  -- below mustn't jump with it (#551).
  status:SetHeight(26)
  status:SetJustifyV("TOP")
  self.status = status
  local x, stats = 0, {}
  for i, col in ipairs(Engine.STATS) do
    local value = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    value:SetPoint("TOPLEFT", status, "BOTTOMLEFT", x, -6)
    value:SetWidth(col[2])
    value:SetJustifyH("LEFT")
    if value.SetWordWrap then value:SetWordWrap(false) end
    local statLabel = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    statLabel:SetPoint("TOPLEFT", value, "BOTTOMLEFT", 0, -1)
    statLabel:SetWidth(col[2])
    statLabel:SetJustifyH("LEFT")
    statLabel:SetText(col[1])
    stats[i] = { value = value, label = statLabel }
    x = x + col[2] + 6
  end
  self.boughtText, self.spentText, self.missedText = stats[1].value, stats[2].value, stats[3].value
  self.spentLabel = stats[2].label
  local log = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  log:SetPoint("TOPLEFT", stats[1].label, "BOTTOMLEFT", 0, -8)
  -- Down to just above the spend cap: the newest lines are on top, so the oldest are cut, never the settings
  -- drawn over (#484).
  log:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, Engine.SETTINGS_HEIGHT)
  log:SetWidth(width)
  log:SetJustifyH("LEFT")
  log:SetJustifyV("TOP")
  log:SetSpacing(3)
  self.logText = log
  self:buildSettings(box, width)
end

-- The quantity box of a stackable vendor flip (#493): "Buy how many (N pay)", then - [n] +, above Buy. The
-- source keeps the number (engineSetQty) and the card shows what it costs.
function Engine:buildQuantity(card, width)
  local env = self.env
  local row = env.CreateFrame("Frame", nil, card)
  row:SetSize(width, 22)
  row:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 28)
  row:Hide()
  local label = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("LEFT", row, "LEFT", 0, 0)
  label:SetJustifyH("LEFT")
  local function step(text, by, tip)
    local b = env.CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    b:SetSize(22, 20)
    b:SetText(text)
    b:SetScript("OnClick", function() self:setQuantity((self.qtyShown or 1) + by) end)
    ns.Window.tooltip(env, b, tip, "Changes how many to buy. Buy and the mouse wheel buy that many.")
    return b
  end
  local plus = step("+", 1, "One more")
  plus:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  local box = env.CreateFrame("EditBox", nil, row, "InputBoxTemplate")
  box:SetSize(36, 20)
  box:SetPoint("RIGHT", plus, "LEFT", -4, 0)
  box:SetAutoFocus(false)
  box:SetNumeric(true)
  box:SetScript("OnEscapePressed", function(b) b.cancel = true; b:ClearFocus() end)
  box:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
  box:SetScript("OnEditFocusLost", function(b)
    local cancel = b.cancel
    b.cancel = nil
    if not cancel then self:setQuantity(tonumber(b:GetText())) else self:refresh() end
  end)
  local minus = step("-", -1, "One fewer")
  minus:SetPoint("RIGHT", box, "LEFT", -6, 0)
  self.qtyRow, self.qtyLabel, self.qtyBox = row, label, box
end

-- Sets the card's quantity (a stackable vendor flip) and shows what it costs now.
function Engine:setQuantity(n)
  local top = self.running and self:top()
  n = tonumber(n)
  if top and n and top.src.engineSetQty then top.src:engineSetQty(top, n) end
  self:dirty()
  self:refresh()
end

-- An invisible frame over a region that shows the item tooltip of what item() returns: a find with a link (an
-- auction's item link, which knows its random stats) or an itemKey. Nothing while it is nil.
function Engine:hoverItem(parent, item)
  local env = self.env
  local f = env.CreateFrame("Frame", nil, parent)
  f:EnableMouse(true)
  -- The tooltip API answers false (and hides the tooltip) when it has no data, so try each way in turn.
  local function try(tip, method, ...)
    if not tip[method] then return false end
    local ok, r = pcall(tip[method], tip, ...)
    return ok and r ~= false
  end
  function f.showTip()
    local tip, it = env.GameTooltip, item()
    if not tip then return end
    if not it then return tip:Hide() end
    tip:SetOwner(f, "ANCHOR_CURSOR")
    local key = it.itemKey
    local shown = (it.link and try(tip, "SetHyperlink", it.link))
      or (key and try(tip, "SetItemKey", key.itemID, key.itemLevel or 0, key.itemSuffix or 0))
      or (key and try(tip, "SetItemByID", key.itemID))
    if not shown then tip:Hide() end
  end
  f:SetScript("OnEnter", f.showTip)
  f:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
  return f
end

-- The session block's numbers: { label, width } (#486). 50 + 6 + 104 + 6 + 50 = the card's 216.
Engine.STATS = { { "bought", 50 }, { "spent", 104 }, { "missed", 50 } }

-- The max per buy, spend cap, gold to keep and sound rows at the bottom of the card's pane, with a gap above them.
Engine.SETTINGS_HEIGHT = 104

function Engine:buildSettings(box, width)
  local env = self.env
  local function field(label, y, key, tip)
    local l = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    l:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, y + 4)
    l:SetText(label)
    local e = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
    e:SetSize(80, 20)
    e:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", width - 80, y)
    e.y = y
    e:SetAutoFocus(false)
    e:SetScript("OnEscapePressed", function(b) b.cancel = true; b:ClearFocus() end)
    e:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
    e:SetScript("OnEditFocusLost", function(b)
      local cancel = b.cancel
      b.cancel = nil
      if not cancel then self:saveSetting(key, b:GetText()) end
      self:refresh()
    end)
    ns.Window.tooltip(env, e, label, tip)
    return e
  end
  self.maxInput = field("Max per buy", 72, "maxBuy", "The most one buy may cost, like 10g. Dearer finds are "
    .. "skipped and logged. Empty or 0 for no limit.")
  self.capInput = field("Spend cap", 48, "cap", "The most to spend in one sniping session, on every kind of "
    .. "find, like 50g. Empty or 0 for no cap.")
  self.keepInput = field("Gold to keep", 24, "keep", "Buying never takes you below this, like 20g. Empty or 0 "
    .. "for none.")
  local sound = env.CreateFrame("CheckButton", nil, box, "UICheckButtonTemplate")
  sound:SetSize(20, 20)
  sound:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", -2, 0)
  local label = sound.Text
  if not label then
    label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", sound, "RIGHT", 1, 0)
  end
  label:SetText("Sound on a find")
  if sound.SetHitRectInsets then sound:SetHitRectInsets(0, -90, 0, 0) end
  sound:SetScript("OnClick", function(b) self:settings().sound = b:GetChecked() and true or false end)
  self.soundBox = sound
end

function Engine:saveSetting(key, text)
  text = (text or ""):gsub("%s", "")
  local amount = text == "" and 0 or ns.Money.parse(text)
  if not amount then
    self.cardNote = "Type an amount like 5g or 20g 50s."
    return
  end
  self:settings()[key] = amount
  self.cardNote = nil
  -- Orders plan their buys within gold to keep and the cap: worked out again.
  local orders = self.window.buyOrdersView
  if orders and orders.running and orders.replanAll then orders:replanAll() end
end

-- Shows or hides the quantity box: qty = { n, max, label } from the source's card.
function Engine:showQuantity(qty)
  if not self.qtyRow then return end
  self.qtyRow:SetShown(qty ~= nil)
  self.qtyShown = qty and qty.n or nil
  if not qty then return end
  self.qtyLabel:SetText(qty.label or "Buy how many")
  if not (self.qtyBox.HasFocus and self.qtyBox:HasFocus()) then self.qtyBox:SetText(tostring(qty.n)) end
end

function Engine:hideCard()
  if self.box then self.box:Hide() end
end

-- Shows the card on the detail panel and draws it.
function Engine:showCard()
  local w = self.window
  if not self.box then return end
  self.box:Show()
  w.detailTitle:SetText("Next buy")
  w.detailBody:SetText("")
  local c, s = Engine.COLORS, self:settings()
  local top = self.running and self:watchTop() or nil
  self.shownId = top and top.id or nil
  if top then
    local shown = top.src:engineCard(top)
    local finds = self:finds()
    local more = math.max(#finds, self.findTotal or 0) - 1
    self.cardLabel:SetText(color(c.kind, Engine.KINDS[top.kind] or "Next buy")
      .. (shown.what and color(c.dim, "  ·  " .. shown.what) or "")
      .. (more > 0 and color(c.dim, string.format("  ·  %d more", more)) or ""))
    self.cardName:SetText(top.name)
    local lines = {}
    for _, line in ipairs(shown.lines or {}) do lines[#lines + 1] = line end
    lines[#lines + 1] = color(c.dim, "Profit: ") .. (top.any and top.profit <= 0 and color(c.hint, "any price")
      or color(top.profit >= 0 and c.good or c.bad, (top.profit >= 0 and "+" or "-") .. money(math.abs(top.profit))))
    if self.held == nil and not self:busy() then lines[#lines + 1] = color(c.dim, "Still looking for cheaper.") end
    if self.cardNote then lines[#lines + 1] = color(c.hint, self.cardNote) end
    self.cardText:SetText(table.concat(lines, "\n"))
    local busy = self:busy()
    local ready = self:buyShown(top)
    self.buyButton:SetText(busy and "Buying..." or not ready and "Wait..." or shown.buy)
    self.buyButton:SetEnabled(not busy and ready)
    self.passButton:SetEnabled(not busy)
    self:showQuantity(shown.qty)
  else
    self:showQuantity(nil)
    -- The pane's heading already says Next buy (#496).
    self.cardLabel:SetText("")
    self.cardName:SetText(self.running and "Nothing at or under your max yet" or "Press Start to snipe")
    self.cardText:SetText(self.cardNote and color(c.hint, self.cardNote) or "")
    self.buyButton:SetText("Buy")
    self.buyButton:Disable()
    self.passButton:Disable()
  end
  self:showSession()
  self.logText:SetText(#self.log > 0 and Engine.logText(self.log) or color(c.dim, "Nothing found yet."))
  local function fill(box, amount)
    if not (box.HasFocus and box:HasFocus()) then box:SetText(amount > 0 and money(amount) or "") end
  end
  fill(self.maxInput, s.maxBuy)
  fill(self.capInput, s.cap)
  fill(self.keepInput, s.keep)
  self.soundBox:SetChecked(s.sound)
  -- The find under the pointer may have changed (a buy, a new check): its tooltip follows.
  local tip = self.env.GameTooltip
  if tip and tip.IsOwned and tip:IsOwned(self.cardHover) then self.cardHover.showTip() end
end

-- The session block (#486): heading, status, and bought / spent (of the cap) / missed.
function Engine:showSession()
  local s, c = self:settings(), Engine.COLORS
  local function clock(t) return type(self.env.date) == "function" and t and self.env.date("%H:%M", t) or "" end
  if self.running then
    local minutes = math.floor(math.max(0, self:now() - (self.startedAt or self:now())) / 60)
    self.sessionHead:SetText(string.format("THIS SESSION  ·  %d MIN", minutes))
  elseif self.endedAt then
    self.sessionHead:SetText(string.format("LAST SESSION  ·  %s TO %s", clock(self.startedAt), clock(self.endedAt)))
  else
    self.sessionHead:SetText("")
  end
  self.status:SetText(self:statusText())
  local bought, missed = self.boughtCount or 0, self.missedCount or 0
  self.boughtText:SetText(color(bought > 0 and c.good or c.dim, tostring(bought)))
  self.spentText:SetText(money(self.spent or 0))
  self.spentLabel:SetText(s.cap > 0 and ("spent of " .. ns.Money.short(s.cap)) or "spent")
  self.missedText:SetText(missed > 0 and color(c.warn or c.hint, tostring(missed)) or color(c.dim, "0"))
end

ns.SnipeEngine = Engine
return Engine
