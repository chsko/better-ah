-- The Post view (spec #8): the post queue, the one-click Post button, and the detail panel that explains
-- each item's price and edits its posting profile and floor price. The rules live in Core/Posting.lua and
-- Core/PostQueue.lua, the game calls in Game/PostingAPI.lua; this file only draws and wires them.
-- Layout follows the mockup linked from issue #8.
local _, ns = ...
ns = ns or {}

local PostView = {}
PostView.__index = PostView

PostView.COLUMNS = {
  { "Item", 4, 186 }, { "In bags", 192, 56 }, { "Post at", 250, 92 }, { "Floor", 344, 92 }, { "Status", 440, 96 },
}
PostView.FILTERS = { { "all", "All items" }, { "mats", "Disenchant mats" } }
PostView.FILTER_HEIGHT = 26
PostView.REFRESH_WIDTH = 80
PostView.REFRESH_ROOM = PostView.REFRESH_WIDTH + 30 -- the status line's width given up for Refresh
local DURATION_LABELS = { "AUCTION_DURATION_ONE", "AUCTION_DURATION_TWO", "AUCTION_DURATION_THREE" }
local DURATION_FALLBACK = { "2 hours", "8 hours", "24 hours" } -- Forever's, if the client gives no labels

local function money(copper)
  return copper and ns.Money.format(copper) or "-"
end

function PostView.durationLabel(env, index)
  local label = env[DURATION_LABELS[index] or ""]
  return type(label) == "string" and label ~= "" and label or DURATION_FALLBACK[index] or tostring(index)
end

-- The Status column for a row.
-- A gain where room is tight: whole gold from 10g, gold and silver, only silver, or copper under a silver.
function PostView.gainText(copper)
  local g, s, c = ns.Money.split(copper)
  if g >= 10 then return string.format("%dg", g) end
  if g > 0 then return string.format("%dg %ds", g, s) end
  if s > 0 then return string.format("%ds", s) end
  return string.format("%dc", c)
end

local SWAP_VERB = { combine = "Combine", split = "Split" }

-- Whether the row shows the essence swap advice (#234): converting earns more, and the item would
-- otherwise post or stay in the bags below its floor.
local function advised(row)
  local swap, plan = row.swap, row.plan or {}
  return swap and swap.better and not row.skipped and (row.state == "ready" or plan.reason == "below-floor")
end

function PostView.statusText(row)
  local plan = row.plan
  if row.state == "checking" then return "Checking..." end
  if row.state == "failed" then return "Not checked" end
  if advised(row) then
    return string.format("|cffffd100%s +%s|r", SWAP_VERB[row.swap.direction], PostView.gainText(row.swap.gain))
  end
  if row.state == "ready" then
    if plan.posts == 1 then return string.format("Ready: %d", plan.quantity) end
    return string.format("Ready: %d x %d", plan.posts, plan.quantity)
  end
  if row.skipped == "you" then return "Skipped" end
  if row.skipped == "kept" then return "At limit" end
  if row.skipped == "waiting" then return "Checking auctions" end
  if plan.reason == "below-floor" then return "Below floor" end
  if plan.reason == "no-floor" then return "No market value" end
  return "None left"
end

local function matName(id)
  local m = ns.Disenchant and ns.Disenchant.BY_ID[id]
  return m and m.name or ("item " .. tostring(id))
end

-- What to call a row's item: its name, or while that loads a disenchant material's known name or
-- "item <id>", never a blank (#375).
local function rowName(row)
  if row.name and row.name ~= "" then return row.name end
  return matName(tonumber(tostring(row.item):match("%d+")))
end

local function percent(share)
  return string.format("%d%%", math.floor(share * 100 + 0.5))
end

-- Where a disenchant material's floor came from (a MatFloors.floor result).
function PostView.matFloorSource(mf)
  if mf.convert then
    local c = mf.convert
    if c.ratio < 1 then
      return string.format("a third of %s's floor of %s, since three of these make one", matName(c.id),
        money(c.floor))
    end
    return string.format("three times %s's floor of %s, since this splits into three", matName(c.id),
      money(c.floor))
  end
  if mf.source == "breakeven" then
    -- Selling at this, after the cut, gets back the most a snipe target pays for these mats.
    if percent(mf.profit) == "0%" then
      return string.format("the least that covers a snipe at its max price, the %s market value",
        money(mf.marketValue))
    end
    return string.format("the least that covers a snipe at its max price, %s under the %s market value",
      percent(mf.profit), money(mf.marketValue))
  end
  return string.format("%s of the %s market value, the floor rule for all mats", percent(mf.share),
    money(mf.marketValue))
end

local function marketFloorSource(marketValue, matFloor)
  if matFloor then return PostView.matFloorSource(matFloor) end
  return string.format("%d%% of the %s market value", ns.Posting.FLOOR_SHARE * 100, money(marketValue))
end

local function floorSource(ownFloor, marketValue, matFloor, floorBy)
  if ownFloor then return "your own floor" end
  if floorBy == "paid" then return "break-even on what you paid" end
  return marketFloorSource(marketValue, matFloor)
end

-- The essence swap comparison for the detail panel (#234): both totals and which earns more.
function PostView.swapLines(row)
  local swap = row.swap
  local plan = row.plan or {}
  if not swap or row.skipped or not (row.state == "ready" or plan.reason == "below-floor") then return nil end
  local verb = SWAP_VERB[swap.direction]
  local into = swap.direction == "combine" and string.format("%s into %d %s%s", verb, swap.units, swap.otherName,
    swap.left > 0 and string.format(", %d left", swap.left) or "")
    or string.format("%s into %d %s", verb, swap.units, swap.otherName)
  local lines = {
    "|cffffd100" .. verb .. " or post as is|r",
    string.format("Post %d as is: %s", row.have, ns.Money.short(swap.asIs)),
    string.format("%s: %s", into, ns.Money.short(swap.convert)),
  }
  local verbing = swap.direction == "combine" and "Combining" or "Splitting"
  if swap.better then
    lines[#lines + 1] = string.format("%s earns %s more, after the 5%% cut.", verbing, ns.Money.format(swap.gain))
  elseif swap.gain > 0 and swap.otherReason == "no-floor" then
    lines[#lines + 1] = string.format("%s earns %s more, but %s has no market value to set its floor from.",
      verbing, ns.Money.format(swap.gain), swap.otherName)
  elseif swap.gain > 0 and swap.otherPosts == false then
    lines[#lines + 1] = string.format("%s earns %s more, but %s would go below its floor.", verbing,
      ns.Money.format(swap.gain), swap.otherName)
  elseif swap.gain > 0 then
    lines[#lines + 1] = string.format("%s earns only %s more, after the 5%% cut.", verbing,
      ns.Money.format(swap.gain))
  else
    lines[#lines + 1] = string.format("Posting as is earns %s more, after the 5%% cut.",
      ns.Money.format(-swap.gain))
  end
  return lines
end

-- Post at's colour against the snipe target (#352): at or above it, short of it but in profit, a loss.
PostView.TARGET_COLOURS = { target = "ff4cd964", short = "ffff9a2e", loss = "ffff5a4a" }

-- The Post at cell: the price, coloured by how it does against the snipe target when the mats came from
-- snipes (outlook from SnipeProfit.outlook).
function PostView.priceText(price, outlook)
  local text = money(price)
  local colour = outlook and PostView.TARGET_COLOURS[outlook.status]
  return colour and ("|c" .. colour .. text .. "|r") or text
end

local function signed(copper)
  if copper < 0 then return "-" .. ns.Money.format(-copper) end
  return "+" .. ns.Money.format(copper)
end

-- The "Your snipe target" sum for the detail panel (#352), set out like a sum on paper: the sale, less
-- the cut and what the snipes paid, makes the profit; less the target profit, how far over or short of
-- the target it is. nil when the mats didn't come from snipes. Returns { title, rows = { { label, amount,
-- colour (or nil), total (a result line, drawn under a rule) } }, note }. later = { at = "Thu 00:00", price } adds
-- what the same units make if sold in the best hours instead, against the same target (#513), or nil.
function PostView.targetSum(outlook, later)
  if not outlook then return nil end
  local o = outlook
  local colour = PostView.TARGET_COLOURS[o.status]
  -- Part of a greater essence can come from snipes: thirds then, as three lesser make one.
  local units = math.floor(o.units) == o.units and tostring(o.units)
    or string.format("%d/3", math.floor(o.units * 3 + 0.5))
  local gap = o.profit - o.target
  local sum = {
    title = o.units < o.quantity and string.format("Your snipe target, %s of %d from snipes", units, o.quantity)
      or "Your snipe target",
    rows = {
      { label = string.format("Sell %s x %s", units, money(o.price)), amount = money(o.sale) },
      { label = "- 5% auction house cut", amount = "-" .. money(o.cut) },
      { label = string.format("- Snipe cost (%s each)", money(math.floor(o.paid / o.units + 0.5))),
        amount = "-" .. money(o.paid) },
      { label = "= Profit now", amount = signed(o.profit), colour = colour, total = true },
      { label = "- Target profit", amount = "-" .. money(o.target) },
      { label = gap >= 0 and "= Over your target" or "= Short of your target", amount = signed(gap),
        colour = colour, total = true },
    },
    note = string.format("Hits your target at %s each.", money(o.targetPrice)),
  }
  local then_ = later and ns.SnipeProfit and ns.SnipeProfit.at(o, later.price)
  if then_ then
    local c = PostView.TARGET_COLOURS[then_.status]
    local rows = sum.rows
    rows[#rows + 1] = { label = "If sold " .. later.at .. " instead", amount = signed(then_.profit), colour = c }
    rows[#rows + 1] = { label = "    vs your target", colour = c,
      amount = signed(then_.gap) .. (then_.gap >= 0 and ", hits it" or then_.status == "loss" and ", a loss"
        or ", short") }
  end
  return sum
end

-- The floor's math when what the player paid counts (#547): what they paid, over the 5% cut, is the
-- break-even, set beside the market-value floor; the higher one is the floor. nil without a cost, or with
-- their own floor.
function PostView.floorMath(row, ownFloor, marketValue)
  local paid = tonumber(row.paid)
  if ownFloor or not paid or paid <= 0 then return nil end
  local even = ns.Posting.breakEven(paid)
  local lines = {
    string.format("%s: %s each", row.paidFrom == "snipe" and "Snipe cost" or "What you paid", money(paid)),
    "+ the 5% auction house cut (divided by 0.95)",
    string.format("= Break-even: %s", money(even)),
  }
  local value = ns.Posting.floor(marketValue, nil, row.matFloor and row.matFloor.floor)
  if not value then return nil end
  do
    lines[#lines + 1] = string.format("Market-value floor: %s (%s)", money(value),
      marketFloorSource(marketValue, row.matFloor))
    lines[#lines + 1] = even > value and "Break-even is higher, so it is your floor."
      or "The market-value floor is higher, so it is your floor."
  end
  lines[#lines + 1] = "The deposit comes back when it sells, so it isn't added."
  return lines
end

-- The detail panel text for a row. ownFloor and marketValue explain where the floor came from; step is
-- the client's price step (100 when prices go in whole silver).
function PostView.detailText(row, ownFloor, marketValue, step)
  local plan = row.plan
  if row.state == "checking" then return "Looking up the current listings..." end
  if row.state == "failed" then return "Couldn't check the price: " .. tostring(row.reason) .. "." end
  local lines = {}
  local function add(text) lines[#lines + 1] = text end
  local under = step and step >= 100 and "a silver" or "1 copper"
  if row.skipped == "you" then
    add("You skipped this item. It stays in your bags until you next open the auction house.")
  elseif row.skipped == "waiting" then
    add("Checking how many you already have listed, so this doesn't post over your Post at most limit. If "
      .. "this doesn't clear, close and reopen the auction house.")
  elseif row.skipped == "kept" then
    add(string.format("You already have your Post at most limit of %d listed, so the rest stay in your bags "
      .. "until some of them sell, expire or are cancelled.", row.plan and row.plan.limit or 0))
  elseif plan.reason == "none-left" then
    add("None left in your bags.")
  elseif plan.reason == "no-floor" then
    add("There is no market value for this item yet: "
      .. (plan.price and "too few other listings to judge a price from" or "nobody else has it listed")
      .. ", and no scan has seen it in the last 14 days. So there is no floor price to protect you. "
      .. "Set a floor price below to post it.")
  elseif plan.reason == "below-floor" then
    add(string.format("Posting under the cheapest other listing would take it to %s, below your floor of %s (%s), "
      .. "so it stays in your bags.", money(plan.price), money(plan.floor),
      floorSource(ownFloor, marketValue, row.matFloor, plan.floorBy)))
    local fm = PostView.floorMath(row, ownFloor, marketValue)
    if fm then
      add("")
      for _, l in ipairs(fm) do add(l) end
    end
    -- Combining doesn't help when what was paid sets the floor (#547).
    local c = not ownFloor and plan.floorBy ~= "paid" and row.matFloor and row.matFloor.convert
    if c and c.ratio < 1 and (row.have or 0) >= 3 and not row.swap then
      add("")
      add(string.format("Combine them in threes into %s instead.", matName(c.id)))
    end
  else
    if plan.matched then
      add(string.format("Your own auction is the cheapest listing, at %s each, so this posts at %s "
        .. "instead of undercutting you%s.", money(math.ceil(plan.matched)), money(plan.price),
        plan.price > plan.matched and " (rounded up to the price step the auction house takes)" or ""))
    elseif plan.undercut and plan.price >= plan.undercut then
      -- At the lowest price step there is nothing below the competitor to go to.
      add(string.format("The cheapest other listing is %s each, the lowest price the auction house takes, so "
        .. "this posts at %s too.", money(math.ceil(plan.undercut)), money(plan.price)))
    elseif plan.undercut then
      local gap = math.ceil(plan.undercut) - plan.price
      add(string.format("The cheapest other listing is %s each, so this posts at %s, %s under it.",
        money(math.ceil(plan.undercut)), money(plan.price), gap == (step or 1) and under or money(gap)))
    else
      add(string.format("Nobody else is selling this, so it posts at %s.", money(plan.price)))
    end
    add(string.format("Your floor is %s (%s).", money(plan.floor),
      floorSource(ownFloor, marketValue, row.matFloor, plan.floorBy)))
    local fm = PostView.floorMath(row, ownFloor, marketValue)
    if fm then
      add("")
      for _, l in ipairs(fm) do add(l) end
    end
    if row.state == "ready" then
      add("")
      local total = row.have - plan.remainder
      if plan.posts == 1 then
        add(string.format("Posts %s in one go.", total == row.have and ("all " .. total) or tostring(total)))
      else
        add(string.format("Posts %d in %d auctions.", total, plan.posts))
      end
      if plan.remainder > 0 then
        add(string.format("The other %d stay in your bags (Post at most %d%s).", plan.remainder, plan.limit,
          total < plan.limit and ", minus what you have listed" or ""))
      end
    end
  end
  local swap = PostView.swapLines(row)
  if swap then
    add("")
    for _, l in ipairs(swap) do add(l) end
  end
  return table.concat(lines, "\n")
end

-- window: the Window this view lives in (frame, detail panel, buildRows); addon: the namespace.
function PostView.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, offset = 0 }, PostView)
end

function PostView:build(f, x, y, width, height)
  local env = self.env
  local panel = env.CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  panel:SetSize(width, height)
  panel:EnableMouseWheel(true)
  panel:SetScript("OnMouseWheel", function(_, delta) self:scroll(-delta * 3) end)
  self.panel = panel

  -- Which items to show (#71): all of them, or the disenchant materials only.
  self.filterButtons = {}
  for i, filter in ipairs(PostView.FILTERS) do
    local b = ns.Window.entryButton(env, panel, 140)
    b:SetPoint("TOPLEFT", panel, "TOPLEFT", (i - 1) * 144, 0)
    b:SetScript("OnClick", function() self:setFilter(filter[1]) end)
    self.filterButtons[filter[1]] = b
  end
  ns.Window.tooltip(env, self.filterButtons.mats, "Disenchant mats",
    "Show and post only the 24 disenchant materials. Post next and Skip skip everything else.")
  local rule = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  rule:SetSize(110, 20)
  rule:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -24, 0)
  rule:SetText("Floor rule")
  rule:SetScript("OnClick", function() self:showRule() end)
  ns.Window.tooltip(env, rule, "Floor rule", "How the floor price of every disenchant material is worked out.")
  self.ruleButton = rule

  -- The list sits below the filter row, as the Disenchant view's tabs sit above theirs.
  local list = env.CreateFrame("Frame", nil, panel)
  list:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -PostView.FILTER_HEIGHT)
  list:SetSize(width, height - PostView.FILTER_HEIGHT)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta) self:scroll(-delta * 3) end)
  self.list = list

  local status = list:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -6)
  status:SetWidth(width - PostView.REFRESH_ROOM)
  status:SetJustifyH("LEFT")
  self.status = status
  -- Check every price again (#378), without closing and reopening the auction house: at the right end of
  -- the status line, where it never meets the tabs and Floor rule however narrow the list gets.
  local refresh = env.CreateFrame("Button", nil, list, "UIPanelButtonTemplate")
  refresh:SetSize(PostView.REFRESH_WIDTH, 20)
  refresh:SetPoint("TOPRIGHT", list, "TOPRIGHT", -24, -2)
  refresh:SetText("Refresh")
  refresh:SetScript("OnClick", function() self:recheck() end)
  ns.Window.tooltip(env, refresh, "Refresh", "Check the prices of what's in your bags again.")
  self.refreshButton = refresh
  self.loading = ns.Loading.attach(env, list, status,
    { "TOPLEFT", list, "TOPLEFT", 0, -6, width - PostView.REFRESH_ROOM })
  self.rows = self.window:buildRows(list, PostView.COLUMNS, function(index) self:selectRow(index) end,
    function(offset) self.offset = offset; self:render() end)

  local post = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  post:SetSize(width - 96, 26)
  post:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 0)
  post:SetScript("OnClick", function() self:postNext() end)
  self.postButton = post
  local skip = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  skip:SetSize(90, 26)
  skip:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", 0, 0)
  skip:SetText("Skip")
  skip:SetScript("OnClick", function() self:skipNext() end)
  ns.Window.tooltip(env, skip, "Skip", "Leave the item the Post button would post next in your bags until you next "
    .. "open the auction house.")
  self.skipButton = skip

  self:buildEditor()
  self:buildDetail()
  self.events = env.CreateFrame("Frame")
  self.events:SetScript("OnEvent", function(_, event, itemID)
    if event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
      -- Until the client answers the owned list again, an empty one may only mean nobody asked yet (#364).
      self.ownedFresh, self.owned = false, nil
      return
    end
    if event == "OWNED_AUCTIONS_UPDATED" then
      -- A fresh owned auctions list: read it again, and it now holds this visit's posts (#132) and no
      -- longer the ones that sold, so the Post at most limit has room again (#364).
      self.owned, self.ownedFresh = nil, true
      if self.queue then self.queue:ownedRefreshed() end
      return self:render()
    end
    if event ~= "ITEM_DATA_LOAD_RESULT" then return self:refresh() end
    -- Only items this view asked for, and one re-read for a burst of them: the event fires for every
    -- item load in the client, and can fire inside the request itself.
    if not (self.asked and self.asked[itemID]) or self.reread then return end
    self.reread = true
    local timer = self.env.C_Timer
    if not (timer and timer.After) then self.reread = nil return end
    timer.After(0, function()
      self.reread = nil
      self:refresh()
    end)
  end)
  pcall(self.events.RegisterEvent, self.events, "BAG_UPDATE_DELAYED")
  pcall(self.events.RegisterEvent, self.events, "OWNED_AUCTIONS_UPDATED")
  pcall(self.events.RegisterEvent, self.events, "AUCTION_HOUSE_SHOW")
  pcall(self.events.RegisterEvent, self.events, "AUCTION_HOUSE_CLOSED")
  -- An item's data arriving can bring an item into the list that a read left out (#82).
  pcall(self.events.RegisterEvent, self.events, "ITEM_DATA_LOAD_RESULT")
  return panel
end

-- Lays the view out for a list listWidth wide beside a detail panel detailWidth wide, as the divider
-- between them is dragged (#236, #239). The item column takes the change.
function PostView:layoutPanes(listWidth, detailWidth)
  self.panel:SetWidth(listWidth)
  self.list:SetWidth(listWidth)
  self.status:SetWidth(listWidth - PostView.REFRESH_ROOM)
  -- With a spinner or bar showing, the status line starts right of it: Loading places it.
  if self.loading and self.loading.at then
    self.loading.at[6] = listWidth - PostView.REFRESH_ROOM
    self.loading:reflow()
  end
  ns.Window.layoutRows(self.rows, self.list, ns.Window.fitColumns(PostView.COLUMNS, listWidth, true), listWidth)
  self.postButton:SetWidth(listWidth - 96)
  if self.sellTimeLine then
    self.sellTimeLine:SetWidth(detailWidth - 24)
    -- Its sentence may wrap to another line now: fit the detail area to it again.
    if self.editor and self.editor:IsShown() then self:renderSellTime(self:selectedRow()) end
  end
  if self.detailFrame then
    local width = detailWidth - 24 - 16 -- room on the right for the bar
    self.detailFrame:SetWidth(width)
    self.detailChild:SetWidth(width)
    self.detailText:SetWidth(width)
    if self.sumBox then self.sumBox:SetWidth(width) end
    if self.sellChart then
      -- The verdict and caption wrap again at the new width: the scroll area follows the chart's height.
      local height = self.sellChart:setWidth(width)
      if self.sellChart:frame():IsShown() then self.sumHeight = (self.sumPart or 0) + 12 + height end
    end
    if self.detailFrame:IsShown() then self:scrollDetail(self.detailScroll) end
  end
end

PostView.DETAIL_STEP = 30 -- pixels a mouse wheel notch scrolls the detail text
PostView.DETAIL_HEIGHT = 200 -- the scroll area's height until the client has laid it out

-- The selected item's explanation, in a scroll area between the panel title and the sell time line
-- above the posting profile, so a long one (snipe target, combine advice) never runs into the fields.
function PostView:buildDetail()
  local env, w = self.env, self.window
  local layer = w.detailLayer
  local width = ns.Window.DETAIL - 24 - 16 -- room on the right for the bar
  local frame = env.CreateFrame("ScrollFrame", nil, layer)
  frame:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  frame:SetPoint("BOTTOMLEFT", self.editor, "TOPLEFT", 0, 52)
  frame:SetWidth(width)
  frame:EnableMouseWheel(true)
  frame:SetScript("OnMouseWheel", function(_, delta)
    self:scrollDetail(self.detailScroll - delta * PostView.DETAIL_STEP)
  end)
  local child = env.CreateFrame("Frame", nil, frame)
  child:SetSize(width, 200)
  frame:SetScrollChild(child)
  local text = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("TOPLEFT", child, "TOPLEFT", 0, 0)
  text:SetWidth(width)
  text:SetJustifyH("LEFT")
  text:SetSpacing(3)
  self:buildSum(child, text, width)
  if ns.SellChart then
    self.sellChart = ns.SellChart.new(env, child, width)
    -- What the verdict is based on, as the line over the profile explained it on hover (#513).
    self.sellChart.onVerdict = function()
      return self.sellTimeHint and ns.SellTimes.details(self.sellTimeHint, ns.Money.format)
    end
  end
  local bar = env.CreateFrame("EventFrame", nil, layer, "MinimalScrollBar")
  bar:SetPoint("TOPLEFT", frame, "TOPRIGHT", 6, 0)
  bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", 6, 0)
  bar:SetHideIfUnscrollable(true)
  bar:RegisterCallback("OnScroll", function(_, percentage)
    if self.detailSyncing then return end
    self:scrollDetail(percentage * self:detailRange(), true)
  end, bar)
  -- The frame's height is known only once the client lays it out: sync the bar again then.
  frame:SetScript("OnSizeChanged", function(f)
    if f:IsShown() then self:scrollDetail(self.detailScroll) end
  end)
  frame:Hide()
  bar:Hide()
  self.detailFrame, self.detailChild, self.detailText, self.detailBar, self.detailScroll = frame, child, text, bar, 0
end

PostView.SUM_LINE = 16 -- pixels a line of the snipe target sum takes
PostView.SUM_ROWS = 8 -- the sum's most lines: six, and two for if sold in the best hours (#513)

-- The snipe target sum (#352) under the detail text: a title, label and amount lines with the amounts
-- right-aligned like a sum on paper, a rule over each result line, and a note.
function PostView:buildSum(child, text, width)
  local box = self.env.CreateFrame("Frame", nil, child)
  box:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -10)
  box:SetWidth(width)
  local function font(template, justify)
    local f = box:CreateFontString(nil, "OVERLAY", template)
    f:SetJustifyH(justify)
    return f
  end
  local title = font("GameFontNormalSmall", "LEFT")
  title:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  title:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, 0)
  local rows = {}
  for i = 1, PostView.SUM_ROWS do
    local y = -i * PostView.SUM_LINE
    local left, right = font("GameFontHighlightSmall", "LEFT"), font("GameFontHighlightSmall", "RIGHT")
    right:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, y)
    left:SetPoint("TOPLEFT", box, "TOPLEFT", 0, y)
    left:SetPoint("TOPRIGHT", right, "TOPLEFT", -6, 0) -- a long label shortens instead of running into the amount
    if left.SetWordWrap then left:SetWordWrap(false) end
    local rule = box:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(0.42, 0.31, 0.19, 1)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", box, "TOPLEFT", 0, y + 3)
    rule:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, y + 3)
    rows[i] = { left = left, right = right, rule = rule }
  end
  local note = font("GameFontDisableSmall", "LEFT")
  box:SetHeight(8 * PostView.SUM_LINE)
  box:Hide()
  self.sumBox, self.sumTitle, self.sumRows, self.sumNote = box, title, rows, note
end

-- Fills the sum box from PostView.targetSum, or hides it for nil. Returns the height it adds below the text.
function PostView:renderSum(sum)
  if not self.sumBox then return 0 end
  self.sumBox:SetShown(sum ~= nil)
  if not sum then return 0 end
  self.sumTitle:SetText(sum.title)
  for i, r in ipairs(self.sumRows) do
    local line = sum.rows[i]
    local colour = line and line.colour
    r.left:SetText(line and line.label or "")
    r.right:SetText(line and (colour and ("|c" .. colour .. line.amount .. "|r") or line.amount) or "")
    r.rule:SetShown(line ~= nil and line.total == true)
  end
  -- The note under the last line, and the box as tall as the lines it has.
  local n = math.min(#sum.rows, #self.sumRows)
  self.sumNote:ClearAllPoints()
  self.sumNote:SetPoint("TOPLEFT", self.sumBox, "TOPLEFT", 0, -(n + 1) * PostView.SUM_LINE - 2)
  self.sumNote:SetText(sum.note or "")
  self.sumBox:SetHeight((n + 2) * PostView.SUM_LINE)
  return 10 + self.sumBox:GetHeight()
end

-- How far the detail text can scroll: its height past the scroll area.
function PostView:detailRange()
  local visible = tonumber(self.detailFrame:GetHeight()) or 0
  if visible <= 0 then visible = PostView.DETAIL_HEIGHT end
  local height = (tonumber(self.detailText:GetStringHeight()) or 0) + (self.sumHeight or 0)
  return math.max(0, height - visible), visible, height
end

-- Scrolls the detail text to offset pixels from the top, kept in range, and moves the bar with it
-- (unless the bar itself moved it).
function PostView:scrollDetail(offset, fromBar)
  local range, visible, height = self:detailRange()
  offset = math.max(0, math.min(range, offset or 0))
  self.detailScroll = offset
  self.detailFrame:SetVerticalScroll(offset)
  self.detailChild:SetHeight(math.max(height, visible, 1))
  local bar = self.detailBar
  bar:SetShown(range > 0)
  self.detailSyncing = true
  local ok, err = pcall(function()
    bar:SetVisibleExtentPercentage(range > 0 and visible / height or 1)
    bar:SetPanExtentPercentage(range > 0 and PostView.DETAIL_STEP / range or 0)
    if not fromBar then bar:SetScrollPercentage(range > 0 and offset / range or 0) end
  end)
  self.detailSyncing = nil
  if not ok then error(err, 0) end
end

-- Shows text in the scroll area, with the snipe target sum under it (nil: none), or hides the area for
-- a nil text. It goes back to the top when the item changed. timing = { line = Outlook.postLine, hint } for the
-- chart's verdict and, without a sum, its profit rows (#513).
function PostView:setDetail(text, item, sum, timing)
  if not self.detailFrame then return end
  if text == nil then
    self.sumHeight = 0
    self:renderSum(nil)
    if self.sellChart then self.sellChart:render(nil) end
    self.detailFrame:Hide()
    self.detailBar:Hide()
    self.detailItem = nil
    return
  end
  self.window.detailBody:SetText("")
  self.detailText:SetText(text)
  self.sumHeight = self:renderSum(sum)
  self.sumPart = self.sumHeight
  -- The Best time to sell chart (#503) under the text and the sum, scrolling with them.
  if self.sellChart then
    local chart, days = self:chartFor(item)
    local frame = self.sellChart:frame()
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", self.detailText, "BOTTOMLEFT", 0, -(self.sumHeight + 12))
    timing = timing or {}
    local extra = chart and {
      verdict = ns.Outlook and ns.Outlook.chartLine(timing.hint, chart.nowLabel),
      rows = not sum and PostView.chartRows(timing.line) or nil,
    }
    local height = self.sellChart:render(chart, days, extra)
    if height > 0 then self.sumHeight = self.sumHeight + 12 + height end
  end
  self.detailFrame:Show()
  local top = item ~= self.detailItem
  self.detailItem = item
  self:scrollDetail(top and 0 or self.detailScroll)
end

PostView.GAIN, PostView.LOSS = "|cff3ce04a", "|cffff5a4a" -- the tooltip's profit colours

-- Signed, coloured money for the profit line: "+2s 10c" green, "-59c" red.
local function profitText(copper)
  if copper < 0 then return PostView.LOSS .. "-" .. ns.Money.format(-copper) .. "|r" end
  return PostView.GAIN .. "+" .. ns.Money.format(copper) .. "|r"
end

-- The chart's profit rows (#513) for an Outlook.postLine, per unit on what the player paid, when no snipe sum shows
-- them for the stack: Profit now, and if sold in the best hours (not when now is the best hours: that is now).
function PostView.chartRows(line)
  if not line then return nil end
  local rows = {}
  if line.profitNow then
    rows[#rows + 1] = { label = "Profit now" .. (line.est and " (est.)" or ""),
      amount = profitText(line.profitNow) .. " each" }
  end
  if line.ifSold and line.ifSoldAt ~= "now" then
    rows[#rows + 1] = { label = "If sold " .. line.ifSoldAt, amount = profitText(line.ifSold) .. " each" }
  end
  return #rows > 0 and rows or nil
end

-- The Best time to sell chart's data for item ("i:<id>", SellTimes.chart) and the data file's days, or nil
-- when the "Best times to buy and sell" setting is off or the companion's data has too little on the item.
function PostView:chartFor(item)
  local opts = ns.TooltipPrices and ns.TooltipPrices.options(self.addon.tooltipSettings) or {}
  local id = type(item) == "string" and tonumber(item:match("^i:(%d+)$"))
  if not (opts.show and opts.sellTime and id and ns.SellTimes and ns.TooltipHook) then return nil end
  local data = self.addon.SellTimesData or ns.SellTimesData
  local env = self.env
  local chart = ns.SellTimes.chart(data, id, self.key or self:market(), self:now(),
    function(t) return ns.TooltipHook.localOffset(env, t) end)
  return chart, chart and data.days
end

-- Posting profile and floor price fields, under the detail text.
function PostView:buildEditor()
  local env, w = self.env, self.window
  -- On the detail panel's text layer, so the fields draw above the panel art.
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  box:SetSize(196, 150)
  self.editor = box

  local function label(text, y)
    local l = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    l:SetPoint("TOPLEFT", box, "TOPLEFT", 0, y)
    l:SetText(text)
    return l
  end
  local function input(y, x)
    local e = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
    e:SetSize(70, 20)
    e:SetPoint("TOPLEFT", box, "TOPLEFT", x or 6, y)
    e:SetAutoFocus(false)
    e:SetScript("OnEscapePressed", function(edit) edit:ClearFocus() end)
    return e
  end
  local function button(text, width, y, x, onClick)
    local b = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    b:SetSize(width, 20)
    b:SetPoint("TOPLEFT", box, "TOPLEFT", x, y)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
  end

  self.profileLabel = label("Posting profile", 0)
  self.limitLabel = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  self.limitLabel:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -20)
  self.limitLabel:SetText("Post at most")
  self.limitInput = input(-16, 78)
  self.limitInput:SetNumeric(true)
  self.limitInput:SetScript("OnEnterPressed", function() self:saveProfile() end)
  ns.Window.tooltip(env, self.limitInput, "Post at most",
    "The most of this item to have listed at once; the rest stay in your bags until some sell. Leave it empty "
      .. "to post everything.")
  local durations = {}
  for i = 1, 3 do durations[i] = { i, PostView.durationLabel(env, i) } end
  self.durationDrop = ns.Dropdown.radio(env, box, { width = 130, height = 20, options = durations,
    get = function()
      local row = self:selectedRow()
      return self.duration or (row and self.addon.posting and self.addon.posting:durationFor(row.item))
    end,
    set = function(i)
      self.duration = i
      self:renderEditor()
    end, title = "Duration", tip = "How long this item's auctions run. Save keeps it for this item." })
  self.durationDrop:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -40)
  self.saveButton = button("Save", 64, -66, 0, function() self:saveProfile() end)
  ns.Window.tooltip(env, self.saveButton, "Save posting profile",
    "Remember this limit and duration for this item. You can change them later here.")

  self.floorLabel = label("Floor price", -96)
  self.floorInput = input(-112)
  self.floorInput:SetScript("OnEnterPressed", function() self:saveFloor() end)
  self.floorButton = button("Set floor", 80, -112, 84, function() self:saveFloor() end)
  ns.Window.tooltip(env, self.floorButton, "Set floor",
    "The lowest price per item you'll sell for on this market, like 20s or 1g 5s. Leave it empty to use "
    .. "80% of market value (for a disenchant material the floor rule for all mats), raised to break-even on "
    .. "what you paid.")
  self:buildSellTime(box)
  self:buildRuleEditor()
  self.editorStatus = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.editorStatus:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -136)
  self.editorStatus:SetWidth(196)
  self.editorStatus:SetJustifyH("LEFT")
  box:Hide()
end

-- Best time to sell (#221): one line above the posting profile, explained on hover (mockup B and C).
function PostView:buildSellTime(box)
  local env = self.env
  local line = env.CreateFrame("Frame", nil, box)
  line:SetSize(276, PostView.SELL_TIME_HEIGHT)
  line:SetPoint("BOTTOMLEFT", box, "TOPLEFT", 0, 6)
  local text = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetAllPoints(line)
  text:SetJustifyH("LEFT")
  if text.SetJustifyV then text:SetJustifyV("BOTTOM") end
  if text.SetWordWrap then text:SetWordWrap(true) end
  line.text = text
  if line.EnableMouse then line:EnableMouse(true) end
  line:SetScript("OnEnter", function(f)
    local tip, hint = env.GameTooltip, self.sellTimeHint
    if not (tip and hint) then return end
    tip:SetOwner(f, "ANCHOR_RIGHT")
    tip:SetText("Best time to sell", 1, 1, 1)
    for _, l in ipairs(ns.SellTimes.details(hint, ns.Money.format)) do tip:AddLine(l, nil, nil, nil, true) end
    tip:Show()
  end)
  line:SetScript("OnLeave", function() if env.GameTooltip then env.GameTooltip:Hide() end end)
  line:Hide()
  self.sellTimeLine = line
end

-- The colour codes for the rating word, like the tooltip's.
PostView.RATING_COLORS = { [0] = "|cff3ce04a", "|cff3ce04a", "|cffffd100", "|cffff8a3a" }

-- The Post screen's sell time text (#471) for an Outlook.postLine: the rating word coloured, the best window,
-- day and advice, then Profit now and if sold in the best hours on a second line (#506); grey with too
-- little data.
function PostView.sellTimeText(line)
  if not line then return nil end
  local parts = {}
  if line.none then
    parts[1] = "|cff9d9d9d" .. ns.SellTimes.NOT_ENOUGH .. "|r"
  elseif line.lead then
    parts[1] = (PostView.RATING_COLORS[line.rating] or "") .. line.lead .. "|r" .. line.rest
  end
  local profits = {}
  if line.profitNow then
    profits[#profits + 1] = "Profit now " .. profitText(line.profitNow) .. " each" .. (line.est and " est." or "")
  end
  if line.ifSold then
    profits[#profits + 1] = (line.profitNow and "if sold " or "Profit if sold ") .. line.ifSoldAt .. " "
      .. profitText(line.ifSold) .. " each"
  end
  if #profits > 0 then parts[#parts + 1] = table.concat(profits, " \194\183 ") end
  if #parts == 0 then return nil end
  return table.concat(parts, "\n")
end

PostView.SELL_TIME_HEIGHT = 80 -- the sell time text's most height: the sentence and profit line, wrapped

-- What Post feeds Outlook.postLine for row's item: its hint, cheapest listing, market value, what the player
-- paid for one (through Better AH, else the snipe cost of the sniped mats the post sells, #506; applied to
-- every unit, as the snipe target sum does) and their own cheapest auction.
function PostView:outlookLine(row)
  local opts = ns.TooltipPrices and ns.TooltipPrices.options(self.addon.tooltipSettings) or {}
  local id = row and row.entry and row.entry.itemID
  if not (opts.show and id and ns.Outlook) then return nil, nil end
  local env, addon, key, now = self.env, self.addon, self.key or self:market(), self:now()
  local hint
  -- Follows the tooltip block's switches too, like the Settings check boxes it sits under.
  if opts.sellTime and ns.TooltipHook then hint = ns.TooltipHook.timing(env, addon, id, key, now) end
  local item, prices = "i:" .. id, addon.prices
  -- Averaged over the units Post holds, as the tooltip averages over the bags.
  local paid = opts.paid and addon.purchases and addon.purchases:paid(item, nil, math.max(1, row.have or 1))
  local cost = paid and paid.unit
  -- Else the snipe cost of the sniped mats this post sells (#506), as the snipe target sum shows it.
  if opts.paid and not cost then
    local o = self:outlook(row)
    if o and o.units > 0 then cost = math.floor(o.paid / o.units + 0.5) end
  end
  local own
  for _, a in ipairs(self:ownAuctions(row.entry) or {}) do
    if a.unit and (not own or a.unit < own) then own = a.unit end
  end
  local line = ns.Outlook.postLine({ sell = hint, now = now, cost = cost, own = own,
    current = key and prices and prices.current and prices:current(key, item) or nil,
    value = key and prices and prices:marketValue(key, item, now) or nil })
  return line, hint
end

function PostView:renderSellTime(row)
  local frame = self.sellTimeLine
  if not frame then return end
  local line, hint = self:outlookLine(row)
  self.sellTimeHint = hint
  -- With the chart showing, it says all this (#513): the line is for items without one.
  local text = not (hint and row and self:chartFor(row.item)) and PostView.sellTimeText(line) or nil
  frame.text:SetText(text or "")
  frame:SetShown(text ~= nil)
  -- The detail text reaches down to the sell time's text itself, not the top of its slot.
  local most = PostView.SELL_TIME_HEIGHT
  local used = text and math.max(15, math.min(most, tonumber(frame.text:GetStringHeight()) or most)) or 0
  -- Only as tall as the text, so the empty part doesn't take the detail text's clicks and hover.
  if used > 0 then frame:SetHeight(used) end
  self:fitDetail(6 + used + 8)
end

-- Ends the detail scroll area gap pixels above the posting profile, and syncs its scroll bar.
function PostView:fitDetail(gap)
  local frame = self.detailFrame
  if not frame or self.detailGap == gap then return end
  self.detailGap = gap
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", self.window.detailTitle, "BOTTOMLEFT", 0, -8)
  frame:SetPoint("BOTTOMLEFT", self.editor, "TOPLEFT", 0, gap)
  if frame:IsShown() then self:scrollDetail(self.detailScroll) end
end

-- The floor rule for all disenchant materials (#71), on the detail panel when Floor rule is pressed.
function PostView:buildRuleEditor()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  box:SetSize(196, 110)
  self.ruleEditor = box
  local function check(y, text, onClick, tip)
    local c = env.CreateFrame("CheckButton", nil, box, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    c:SetPoint("TOPLEFT", box, "TOPLEFT", -4, y)
    c:SetScript("OnClick", onClick)
    local label = c.Text
    if not label then
      label = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      label:SetPoint("LEFT", c, "RIGHT", 2, 0)
    end
    label:SetWidth(170)
    label:SetJustifyH("LEFT")
    label:SetText(text)
    c.label = label
    ns.Window.tooltip(env, c, text, tip)
    return c
  end
  self.ruleBreakEven = check(0, "Break-even for my snipes", function() self:saveRule("kind", "breakeven") end,
    "Never sell a material for less than a snipe at its max price pays for it: the share of market value your "
    .. "smallest snipe profit leaves.")
  self.rulePercent = check(-26, "", function()
    -- A percent typed but not entered yet counts too.
    local typed = self.rulePercentInput:GetText()
    if typed ~= "" then self:saveRule("percent", typed) end
    self:saveRule("kind", "percent")
  end, "A fixed share of each material's market value.")
  ns.Window.tooltip(env, self.rulePercent, "Percent of market value", "A fixed share of each material's market value.")
  local input = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
  input:SetSize(40, 20)
  input:SetPoint("LEFT", self.rulePercent, "RIGHT", 6, 0)
  input:SetAutoFocus(false)
  input:SetNumeric(true)
  input:SetScript("OnEscapePressed", function(edit) edit:ClearFocus() end)
  input:SetScript("OnEnterPressed", function(edit)
    edit:ClearFocus()
    if self:saveRule("percent", edit:GetText()) then
      self:saveRule("kind", "percent")
      self.ruleStatus:SetText("")
    else
      self.ruleStatus:SetText("Type a whole percent from 1 to 1000.")
      self:render()
    end
  end)
  self.rulePercentInput = input
  local suffix = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  suffix:SetPoint("LEFT", input, "RIGHT", 4, 0)
  suffix:SetText("% of market value")
  self.ruleConvert = check(-56, "Never under what the essence converts to", function(c)
    self:saveRule("convert", c:GetChecked() and true or false)
  end, "Three lesser essences make a greater one, and a greater splits into three lesser. So a lesser never "
    .. "sells under a third of the greater's floor, and a greater never under three lessers'.")
  self.ruleStatus = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.ruleStatus:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -86)
  self.ruleStatus:SetWidth(196)
  self.ruleStatus:SetJustifyH("LEFT")
  self.ruleStatus:SetText("")
  box:Hide()
end

-- Saves part of the floor rule and redraws. Returns whether it took the value.
function PostView:saveRule(field, value)
  local settings = self.addon.posting
  if not (settings and settings.setMatRule) then return false end
  local ok = settings:setMatRule(field, value)
  if ok then self:dropConfirm() end
  self:render()
  return ok
end

-- Shows the floor rule on the detail panel, in place of an item.
function PostView:showRule()
  self.selected, self.ruleShown = nil, true
  self.ruleStatus:SetText("")
  self:render()
end

function PostView:setFilter(filter)
  local settings = self.addon.posting
  if settings and settings.setFilter then settings:setFilter(filter) end
  self.offset = 0
  self:dropConfirm()
  if self.queue then self.queue:setFilter(filter) end
  self:refresh()
  self:render()
end

function PostView:filter()
  local settings = self.addon.posting
  return settings and settings.filter and settings:filter() or "all"
end

-- The sniped targets and their bands' worth, for the break-even floor.
function PostView:targets()
  local d = self.addon.disenchant
  return d and d.targets or {}
end

-- What one green of the target's band is worth after the cut, from this market's prices. For the
-- break-even the highest of its classes counts: the snipe pays against each class's own worth, so
-- the class worth most leaves the smallest profit share. Band values are worked out once a second.
function PostView:targetWorth(target)
  local D = ns.DisenchantView
  if not (D and D.rows and D.options) then return nil end
  local now, key = self:now(), self.key
  if not (self.bands and self.bands.now == now and self.bands.key == key) then
    local list = D.rows(function(id) return self:marketValue("i:" .. id) end, D.options(self.addon))
    self.bands = { now = now, key = key, list = list }
  end
  for _, row in ipairs(self.bands.list) do
    if row.band.min == target.band then
      local worth
      for class in pairs(ns.Targets.classes(target)) do
        local net = row[class] and row[class].net
        if net and (not worth or net > worth) then worth = net end
      end
      return worth
    end
  end
  return nil
end

-- A disenchant material's floor from the rule (a MatFloors.floor result), or nil for other items.
function PostView:matFloor(item)
  local settings = self.addon.posting
  if not (ns.MatFloors and settings and settings.matRule) then return nil end
  return ns.MatFloors.floor(item, settings:matRule(), function(id) return self:marketValue("i:" .. id) end,
    self:targets(), function(t) return self:targetWorth(t) end)
end

-- The detail text while the floor rule shows.
function PostView:ruleText()
  local settings = self.addon.posting
  local rule = settings:matRule()
  local share, source, profit = ns.MatFloors.share(rule, self:targets(), function(t) return self:targetWorth(t) end)
  local lines = { "Every disenchant material's floor comes from this rule, unless you set the material's own." }
  lines[#lines + 1] = ""
  if rule.kind == "breakeven" and source == "breakeven" then
    lines[#lines + 1] = string.format("Your smallest snipe profit is %s, so your snipes break even when their "
      .. "materials sell for %s of market value. That is the floor.", percent(profit), percent(share))
  elseif rule.kind == "breakeven" then
    lines[#lines + 1] = string.format("No snipe target to break even on, so the floor is %s of market value.",
      percent(share))
  else
    lines[#lines + 1] = string.format("The floor is %s of market value.", percent(share))
  end
  return table.concat(lines, "\n")
end

function PostView:renderRule()
  local shown = self.ruleShown and not self.selected and self.addon.posting ~= nil and ns.MatFloors ~= nil
  self.ruleEditor:SetShown(shown and true or false)
  if not shown then return false end
  local rule = self.addon.posting:matRule()
  self.ruleBreakEven:SetChecked(rule.kind == "breakeven")
  self.rulePercent:SetChecked(rule.kind == "percent")
  local typing = self.rulePercentInput.HasFocus and self.rulePercentInput:HasFocus()
  if not typing and (self.ruleStatus:GetText() or "") == "" then
    self.rulePercentInput:SetText(tostring(rule.percent))
  end
  self.ruleConvert:SetChecked(rule.convert)
  local w = self.window
  w.detailTitle:SetText("Floor rule for all mats")
  w.detailBody:SetText(self:ruleText())
  return true
end

-- The market key and its parts (both, so no "and" here: that would keep only the key).
function PostView:market()
  if not ns.AuctionAPI then return nil end
  return ns.AuctionAPI.currentMarket(self.env)
end

function PostView:now()
  local api = self.addon.auctionAPI
  return api and api:now() or 0
end

function PostView:marketValue(item)
  local prices, key = self.addon.prices, self.key
  return prices and key and prices:marketValue(key, item, self:now()) or nil
end

PostView.OWNED_TTL = 1 -- seconds one read of the owned auctions list is reused across rows

-- The player's auctions of an entry's item, { unit, quantity } each, from the owned auctions list
-- (the one My auctions reads), so pricing can tell the player's units apart (#132). Sold auctions
-- and ones without a buyout don't count. nil when the client can't say.
-- Commodities only for now: an item auction's owned buyoutAmount isn't confirmed per unit in game
-- (Game/MyAuctionsAPI.lua), and a stack total could match another seller's single item.
function PostView:ownAuctions(entry)
  if not (ns.MyAuctionsAPI and entry and entry.commodity) then return nil end
  local auctions = self:ownedList()
  if not auctions then return nil end
  local out = {}
  for _, a in ipairs(auctions) do
    if a.itemID == entry.itemID and not a.sold and a.unit then
      out[#out + 1] = { unit = a.unit, quantity = a.quantity }
    end
  end
  return out
end

-- The owned auctions list (MyAuctionsAPI.readOwned), read at most once per OWNED_TTL, plus whether the
-- client has all of it.
function PostView:ownedList()
  local t = self.env.GetTime and self.env.GetTime()
  local cache = self.owned
  if not (cache and t and cache.time and t - cache.time < PostView.OWNED_TTL) then
    local auctions, complete = ns.MyAuctionsAPI.readOwned(self.env)
    cache = { time = t, auctions = auctions, complete = complete }
    self.owned = cache
  end
  return cache.auctions, cache.complete
end

-- Units of an entry's item the player has listed right now, items and commodities alike, for its Post at
-- most limit (#364). false until the client has answered the owned list since the auction house opened,
-- or while it holds only part of it; nil when the client can't read it at all.
function PostView:listed(entry)
  if not (ns.MyAuctionsAPI and entry) then return nil end
  local auctions, complete = self:ownedList()
  if not auctions then return nil end
  if not (self.ownedFresh and complete) then return false end
  local units = 0
  for _, a in ipairs(auctions) do
    if a.itemID == entry.itemID and not a.sold then units = units + (a.quantity or 0) end
  end
  return units
end

PostView.HELD_TTL = 10 -- seconds

-- The sniped mats still held (SnipeProfit:held). The Ledger's sales and
-- what the characters own decide which disenchanted units are left.
function PostView:snipeHeld()
  local profit = self.addon.snipeProfit
  if not (profit and profit.held) then return nil end
  -- Walking every green and sale is too much for each render: redo it when a green or sale is added, or
  -- after HELD_TTL for what the characters own.
  local now = self:now()
  local ledger = self.addon.ledger
  local sales = ledger and ledger.store and ledger.store.entries or {}
  local stamp = #profit.store.greens .. ":" .. #sales
  local h = self.held
  if h and h.stamp == stamp and now - h.now < PostView.HELD_TTL then return h.list end
  -- How many of a mat the characters own (bags, bank, auctions), once any character's bags were seen.
  local records, owned = self.addon.characters, nil
  for _, c in pairs(records and records.store.chars or {}) do
    if c.seen and c.seen.bags then owned = function(id) return (records:count("i:" .. id)) end end
  end
  self.held = { now = now, stamp = stamp, list = profit:held(sales, owned) }
  return self.held.list
end

-- How a ready disenchant mat's post does against the snipe targets that bought it (SnipeProfit.outlook),
-- or nil for other items and mats that didn't come from snipes.
function PostView:outlook(row)
  local plan = row and row.plan
  if not (plan and row.state == "ready" and plan.price and ns.MatFloors and ns.MatFloors.material(row.item)) then
    return nil
  end
  local held = self:snipeHeld()
  if not held then return nil end
  local listed = 0
  for _, a in ipairs(self:ownAuctions(row.entry) or {}) do listed = listed + (a.quantity or 0) end
  return ns.SnipeProfit.outlook(held, row.item:match("^i:(%d+)$"), row.have - (plan.remainder or 0), plan.price,
    listed, function(id) return self:marketValue("i:" .. id) end)
end

-- What the player paid per unit for the units of entry in the bags (#547), and where from: their Better AH
-- purchases of the item ("bought"), else the snipe cost of the sniped mats among them ("snipe"), as Post's
-- profit line counts it (#506; the green's cost shared out by the mats' market value). nil when neither is
-- on record (gathered or looted).
function PostView:paidFor(entry)
  local addon, id = self.addon, entry and entry.itemID
  if not id then return nil end
  local have = math.max(1, entry.have or 1)
  local paid = addon.purchases and addon.purchases:paid("i:" .. id, nil, have)
  if paid then return paid.unit, "bought" end
  local held = ns.MatFloors and ns.MatFloors.material(entry.item) and ns.SnipeProfit and self:snipeHeld()
  if not held then return nil end
  local listed = 0
  for _, a in ipairs(self:ownAuctions(entry) or {}) do listed = listed + (a.quantity or 0) end
  local o = ns.SnipeProfit.outlook(held, id, have, 1, listed, function(i) return self:marketValue("i:" .. i) end)
  if o and o.units > 0 then return math.floor(o.paid / o.units + 0.5), "snipe" end
  return nil
end

-- Called when the view is shown: a fresh queue for this visit, then look up each item.
function PostView:open()
  local key, parts = self:market()
  local api = self.addon.postingAPI
  self.key = key
  -- Floors set before rulesets had names were kept under the numbered key (ADR 0005).
  local settings = self.addon.posting
  if key and settings and type(parts) == "table" and not parts.ruleset:match("^%d+$") then
    settings:adoptFloors(ns.MarketKey.build({ realm = "", ruleset = "1", faction = parts.faction }), key)
  end
  self.queue = ns.PostQueue.new({
    settings = self.addon.posting, key = key, step = api and ns.PostingAPI.priceStep(self.env) or 1,
    marketValue = function(item) return self:marketValue(item) end,
    matFloor = function(item) return self:matFloor(item) end,
    paid = function(entry) return self:paidFor(entry) end,
    ownAuctions = function(entry) return self:ownAuctions(entry) end,
    listed = function(entry) return self:listed(entry) end,
    now = function() return self:now() end,
  })
  self.queue.filter = self:filter()
  self.ruleShown = nil
  self.selected, self.offset, self.message, self.searching, self.busy = nil, 0, nil, {}, nil
  self.unanswered, self.ownedAsked, self.ownedTries = nil, nil, nil
  self.recorded, self.known, self.asked, self.tries, self.pending, self.emptyTries = {}, {}, {}, {}, {}, nil
  self:dropConfirm()
  if api then
    api.onPosted = function(ok, _, event) self:posted(ok, event) end
    -- Blizzard's window shows its own confirmation popup too; ours is the Confirm button.
    api.onPostWarning = function()
      if self.confirming and type(self.env.StaticPopup_Hide) == "function" then
        pcall(self.env.StaticPopup_Hide, "AUCTION_HOUSE_POST_WARNING")
      end
    end
  end
  self:refresh()
end

-- Called whenever the view is shown: a new queue on the first showing of each auction house visit.
function PostView:show()
  if self.queue then self:refresh() else self:open() end
end

-- The auction house closed: the next visit starts a new queue (and forgets skipped items).
function PostView:reset()
  self:dropConfirm()
  self.queue, self.busy, self.pending, self.emptyTries, self.wanted, self.focused = nil, nil, {}, nil, nil, nil
  if self.editor then self.editor:Hide() end
  if self.ruleEditor then self.ruleEditor:Hide() end
  self:setDetail(nil)
end

-- Forget a post the client asked to confirm: the item, its price or the settings changed.
function PostView:dropConfirm()
  self.confirming = nil
  local api = self.addon.postingAPI
  if api then api.pending = nil end
end

-- Re-reads the bags and looks up any item not looked up yet (or whose lookup failed).
function PostView:refresh()
  if not (self.queue and self.panel and self.panel:IsShown()) then return end
  -- A post is done once the game took it and the bags show it gone.
  if self.busy and self.busy.posted then self.busy = nil end
  local api = self.addon.postingAPI
  -- Items whose data isn't loaded keep the kind an earlier read of this visit saw (#82).
  self.known = self.known or {}
  self.asked = self.asked or {}
  local entries, why = ns.PostingAPI.readBags(self.env, self.known, self.asked)
  for _, e in ipairs(entries or {}) do self.known[e.item] = e.commodity end
  self:logRead(entries, why)
  -- A read that suddenly finds nothing is taken as the bags being busy (#82): read again after 1, 2, 4
  -- and 8 seconds before believing it.
  local before = self.queue.all and #self.queue.all or 0
  if entries and #entries == 0 and before > 0 and (self.emptyTries or 0) < 4 then
    self.emptyTries = (self.emptyTries or 0) + 1
    self:later(2 ^ (self.emptyTries - 1), "reread")
    return self:render()
  end
  self.emptyTries = nil
  self.unavailable = not entries and why or nil
  local need = self.queue:setEntries(entries or {})
  if api then
    for _, e in ipairs(need) do self:lookup(api, e) end
    -- The other form of each essence too, so Post can say whether converting earns more (#234).
    for _, other in ipairs(self.queue:counterparts()) do
      local id = tonumber(other:match("%d+"))
      local mat = ns.Disenchant and ns.Disenchant.BY_ID[id]
      self:lookup(api, ns.PostingAPI.commodityEntry(self.env, id, mat and mat.name))
    end
  end
  self:render()
end

-- Refresh (#378): forget every price found this visit and look each item up again, as reopening the
-- auction house did. Skips stay until it closes. Not while prices are still being checked or a post is
-- under way.
function PostView:recheck()
  if not self.queue or self.busy then return end
  local done, total = self.queue:progress()
  if done < total then return end
  self:dropConfirm()
  self.queue:forgetAll()
  self.tries = {}
  -- An earlier message ("didn't take that post") is old news now. And the owned auctions list may be asked
  -- for again, as on opening, so an item held at its Post at most limit can free up (#364).
  self.message, self.ownedAsked, self.ownedTries = nil, nil, nil
  self:refresh()
end

-- Looks up an item's listings (once at a time, and a few tries per visit) and hands them to the queue.
function PostView:lookup(api, e)
  self.tries = self.tries or {}
  if self.searching[e.item] or (self.tries[e.item] or 0) > PostView.RETRIES then return end
  self.searching[e.item] = true
  local queue = self.queue
  api:search(e, function(listings, reason)
    if queue ~= self.queue then return end -- from an earlier visit
    self.searching[e.item] = nil
    -- The auction house closed: every waiting search answers at once; no retry or redraw for each (#436).
    if not api.open then return end
    -- What the search saw counts toward the item's market value (reason is true for full results).
    local prices = self.addon.prices
    -- Once per item per visit, so re-checks between posts don't outweigh the day's other points.
    -- Not for gear with a random suffix: its search sees one variant, but prices are per item ID.
    local variant = ns.PostingAPI.variant(e)
    if listings and reason == true and prices and self.key and not variant and not self.recorded[e.item] then
      -- Only once it counted, so a later check that sees more listings can still count.
      self.recorded[e.item] = prices:recordSearch(self.key, self:now(), e.item, listings, e.name) or nil
    end
    -- And it is the item's price now, everywhere (#410).
    if listings and reason == true and self.window then self.window:sawListings(e, listings, e.name) end
    if listings then
      queue:setListings(e.item, listings)
    else
      queue:setListings(e.item, nil, reason)
      -- Look it up again by itself a little later (#82), not only when the bags change; a few
      -- times per visit, as each try that gets no answer holds the search queue for a while.
      self.tries[e.item] = (self.tries[e.item] or 0) + 1
      if self.tries[e.item] <= PostView.RETRIES then self:later(PostView.RETRY, "retry") end
    end
    self:render()
  end)
end

PostView.RETRY = 15 -- seconds before failed price checks are tried again
PostView.RETRIES = 3 -- tries again per item per visit
PostView.LOG = 20 -- bag reads kept for /bah bags

-- Runs refresh after a delay, once for any number of calls with the same tag in the meantime.
function PostView:later(seconds, tag)
  local timer = self.env.C_Timer
  self.pending = self.pending or {}
  if self.pending[tag] or not (timer and timer.After) then return end
  self.pending[tag] = true
  local queue = self.queue
  timer.After(seconds, function()
    self.pending[tag] = nil
    if queue == self.queue then self:refresh() end
  end)
end

-- What the last bag reads found, for /bah bags (#82): when, how many items, and the failure if any.
function PostView:logRead(entries, why)
  self.reads = self.reads or {}
  local mats = 0
  for _, e in ipairs(entries or {}) do
    if ns.MatFloors and ns.MatFloors.material(e.item) then mats = mats + 1 end
  end
  local view = self.window.model and self.window.model.view
  table.insert(self.reads, 1, { at = self:now(), items = entries and #entries, mats = mats, why = why, view = view })
  self.reads[PostView.LOG + 1] = nil
end

-- Lines for /bah bags: the last bag reads, newest first, and the queue's rows.
function PostView:debugLines()
  local lines, now = {}, self:now()
  for _, r in ipairs(self.reads or {}) do
    lines[#lines + 1] = string.format("read %ds ago on %s: %s items, %d mats%s", now - r.at, tostring(r.view),
      tostring(r.items), r.mats, r.why and (" (" .. r.why .. ")") or "")
  end
  if self.queue then
    lines[#lines + 1] = "filter " .. self.queue.filter
    for _, row in ipairs(self.queue:rows()) do
      lines[#lines + 1] = string.format("%s: %s%s", rowName(row), row.state,
        row.reason and (" (" .. tostring(row.reason) .. ")") or "")
    end
  else
    lines[#lines + 1] = "no post queue (auction house closed?)"
  end
  return lines
end

-- A failed lookup that hasn't been tried again since the scan: a full scan just ended, try it now.
function PostView:scanEnded()
  self:refresh()
end

function PostView:scroll(by)
  self.offset = self.offset + by
  self:render()
end

-- Another view hands over an item to post (#313). Once the bags are read it is selected and is what the
-- Post button posts next, after showing All items for this visit if Disenchant mats would hide it.
function PostView:focus(itemID, name)
  self.wanted = { item = "i:" .. itemID, itemID = itemID, name = name }
  self.focused, self.message = nil, nil
end

-- Selects the handed-over item, scrolled into view, or says it isn't in the bags. Waits while the bags
-- are being reread or the item's data is still loading (it is left out of a read until then).
function PostView:takeWanted(rows)
  local wanted = self.wanted
  if not wanted or self.unavailable or (self.emptyTries or 0) > 0 then return false end
  if self.asked and self.asked[wanted.itemID] and self.known and self.known[wanted.item] == nil then
    return false
  end
  local mat = ns.Disenchant and ns.Disenchant.BY_ID and ns.Disenchant.BY_ID[wanted.itemID]
  if not mat and self.queue.filter == "mats" then
    -- Only this visit's list: the saved choice of filter stays as it is.
    self.queue:setFilter("all")
    self:dropConfirm()
    rows = self.queue:rows()
    self.shown = rows
  end
  self.wanted = nil
  for i, row in ipairs(rows) do
    if row.item == wanted.item then
      self.offset = math.max(0, math.min(i - 1, #rows - #self.rows))
      self:selectRow(i - self.offset)
      self.focused = wanted.item
      self:render()
      return true
    end
  end
  self.offset = 0
  self.message = string.format("%s isn't in your bags.", wanted.name or wanted.item)
  return false
end

-- The row the Post button posts next: the handed-over item while it is ready, else the queue's next.
function PostView:nextRow()
  if self.focused then
    for _, e in ipairs(self.queue.entries or {}) do
      if e.item == self.focused then
        local row = self.queue:row(e)
        if row.state == "ready" then return row end
      end
    end
  end
  return self.queue:nextPost()
end

function PostView:selectRow(r)
  local row = self.shown and self.shown[r + self.offset]
  if not row then return end
  if row.item ~= self.focused then self.focused = nil end
  self.selected = row.item
  self.ruleShown = nil
  self.duration = nil
  local profile = self.addon.posting and self.addon.posting:profile(row.item)
  self.limitInput:SetText(tostring(profile and profile.limit or ""))
  local floor = self.addon.posting and self.addon.posting:floor(self.key, row.item)
  self.floorInput:SetText(floor and ns.Money.format(floor) or "")
  self.editorStatus:SetText("")
  self:render()
end

function PostView:selectedRow()
  for _, row in ipairs(self.shown or {}) do
    if row.item == self.selected then return row end
  end
  return nil
end

function PostView:saveProfile()
  local row, settings = self:selectedRow(), self.addon.posting
  if not (row and settings) then return end
  -- Only a duration the player picked (now or before) is saved; otherwise the item keeps following the
  -- default duration from the Settings view (#87).
  local profile = settings:profile(row.item)
  local duration = self.duration or profile and ns.Posting.duration(profile.duration)
  if settings:setProfile(row.item, self.limitInput:GetText(), duration) then
    self:dropConfirm()
    self.limitInput:ClearFocus()
    self.editorStatus:SetText("Saved.")
  else
    self.editorStatus:SetText("Post at most must be a whole number of 1 or more, or empty for everything.")
  end
  self:render()
end

function PostView:saveFloor()
  local row, settings = self:selectedRow(), self.addon.posting
  if not (row and settings) then return end
  if not self.key then
    self.editorStatus:SetText("Can't tell which market this is yet, so the floor can't be saved.")
    return
  end
  local text = self.floorInput:GetText() or ""
  local copper = text:match("^%s*$") and 0 or ns.Money.parse(text)
  if copper and settings:setFloor(self.key, row.item, copper) then
    self:dropConfirm()
    self.floorInput:ClearFocus()
    self.floorInput:SetText(copper > 0 and ns.Money.format(copper) or "")
    local back = (ns.MatFloors and ns.MatFloors.material(row.item) and "the floor rule for all mats"
      or "80% of market value") .. " or break-even"
    self.editorStatus:SetText(copper == 0 and "Floor set back to " .. back .. "."
      or "Floor set to " .. ns.Money.format(copper) .. ".")
  else
    self.editorStatus:SetText("Type a price like 20s or 1g 5s, or leave it empty.")
  end
  self:render()
end

-- The Post button: post the next ready item (or confirm the post the client asked about). One click
-- is one auction, because the game needs a click for every post.
function PostView:postNext()
  local api = self.addon.postingAPI
  if not (api and self.queue) then return end
  if self.busy then return end
  local result, why, units, row
  if self.confirming then
    row = self.confirming
    result, why, units = api:confirm()
    self.confirming = nil
  else
    row = self:nextRow()
    if not row then return end
    result, why, units = api:post(row.entry, row.plan)
    if result == "confirm" then self.confirming = row end
  end
  if result == "sent" then
    self.message = nil
    -- Wait for the game and the bags before the next post, so it never posts from a stale row.
    local busy = { item = row.item, units = units or 0, price = row.plan and row.plan.price }
    self.busy, self.unanswered = busy, nil
    self.queue:sent(row.item, busy.units, row.plan and row.plan.price)
    local timer = self.env.C_Timer
    if timer and timer.After then
      timer.After(5, function()
        if self.busy == busy then
          -- No answer: take the units back, so they neither count toward Post at most nor make another
          -- seller's units at that price look like ours. A late answer that it went up counts them again.
          self.busy = nil
          self.unanswered = busy
          self.queue:sent(busy.item, -busy.units, busy.price)
          self.queue:forget(busy.item)
          api:giveUp()
          self.message = "No answer from the auction house for that post yet. Check My auctions before you "
            .. "post it again."
          self:refresh()
        end
      end)
    end
  elseif result ~= "confirm" then
    self.message = why
    self:refresh()
  end
  self:render()
end

function PostView:skipNext()
  local row = self.confirming or (self.queue and self:nextRow())
  if not row then return end
  self.confirming = nil
  self.queue:skip(row.item)
  self:render()
end

-- event names the error when ok is false: only a post error takes the post's units back, since
-- AUCTION_HOUSE_SHOW_ERROR can be about something else.
function PostView:posted(ok, event)
  self:dropConfirm()
  local late = self.unanswered
  self.unanswered = nil
  if ok and not self.busy and late and self.queue then
    -- The post that timed out went up after all.
    self.queue:sent(late.item, late.units, late.price)
    self.message = nil
    return self:refresh()
  end
  local busy = self.busy
  if busy and self.queue then
    -- Look the item up again before its next post: someone may have undercut it meanwhile.
    self.queue:forget(busy.item)
    busy.posted = true
  end
  if not ok then
    self.message = "The auction house didn't take that post. Check the chat for why."
    if busy and self.queue and event == "AUCTION_HOUSE_POST_ERROR" then
      self.queue:sent(busy.item, -busy.units, busy.price)
    end
    self.busy = nil
  end
  self:refresh()
end

function PostView:renderEditor(row)
  row = row or self:selectedRow()
  local editable = row and row.state ~= "checking" and row.state ~= "failed" and self.addon.posting
  self.editor:SetShown(editable and true or false)
  if not editable then return end
  self:renderSellTime(row)
  self.durationDrop.refresh()
end

PostView.OWNED_RETRY = 3 -- seconds between asks for the owned list while a limited item waits on it
PostView.OWNED_TRIES = 5 -- asks per visit, so a list that never comes doesn't keep the pipe busy

-- Asks the client for the owned auctions list while a limited item waits on it (#364): the character
-- tracker asks on opening, but the auction house can drop that answer when another message is out.
-- Never while a message is out, and at most once per OWNED_RETRY.
function PostView:askOwned(rows)
  local waiting
  for _, row in ipairs(rows) do
    if row.skipped == "waiting" then waiting = true end
  end
  local ah, t = self.env.C_AuctionHouse, self:now()
  if not (waiting and ah and ah.QueryOwnedAuctions) then return end
  if (self.ownedTries or 0) >= PostView.OWNED_TRIES then return end
  self:later(PostView.OWNED_RETRY, "owned")
  if self.ownedAsked and t - self.ownedAsked < PostView.OWNED_RETRY then return end
  local api = self.addon.postingAPI
  if self.busy or (api and not api:ready()) then return end
  self.ownedAsked, self.ownedTries = t, (self.ownedTries or 0) + 1
  pcall(ah.QueryOwnedAuctions, {})
end

function PostView:render()
  -- The detail panel is shared with the other views: draw only while the Post view is on screen.
  if not (self.panel and self.queue and self.panel:IsShown()) then return end
  local rows = self.queue:rows()
  self.shown = rows
  self:askOwned(rows)
  if self.wanted and self:takeWanted(rows) then return end
  local done, total = self.queue:progress()
  if not self.unavailable and done < total then self.loading:show(done, total) else self.loading:clear() end
  if self.unavailable then
    self.status:SetText("Posting isn't available on this client: " .. self.unavailable .. ".")
  elseif total == 0 then
    self.status:SetText(self.queue.filter == "mats" and "No disenchant materials in your bags."
      or "Nothing in your bags can be posted.")
  elseif done < total then
    self.status:SetText(string.format("Checking prices: %d of %d items", done, total))
  else
    local mats = self.queue.filter == "mats"
    self.status:SetText(self.message or string.format("%d %s in your bags.", total,
      mats and (total == 1 and "disenchant material" or "disenchant materials") or (total == 1 and "item" or "items")))
  end
  local mats, all = self.queue:counts()
  self.ruleButton:SetShown(self.queue.filter == "mats" and ns.MatFloors ~= nil)
  self.refreshButton:SetEnabled(not self.busy and not self.unavailable and total > 0 and done >= total)
  if self.queue.filter ~= "mats" then self.ruleShown = nil end
  for id, b in pairs(self.filterButtons) do
    ns.Window.markSelected(b, id == self.queue.filter)
    b:SetText(string.format("%s (%d)", id == "mats" and "Disenchant mats" or "All items", id == "mats" and mats or all))
  end
  local ROWS = #self.rows
  self.offset = math.max(0, math.min(self.offset, math.max(0, #rows - ROWS)))
  ns.Window.syncScrollBar(self.rows.scrollBar, self.offset, #rows)
  for r, cells in ipairs(self.rows) do
    local row = rows[r + self.offset]
    if row then
      local plan = row.plan or {}
      cells[1]:SetText(rowName(row))
      cells[2]:SetText(tostring(row.have))
      cells[3]:SetText(plan.price and row.state == "ready" and PostView.priceText(plan.price, self:outlook(row)) or "")
      cells[4]:SetText(plan.floor and money(plan.floor) or "")
      cells[5]:SetText(PostView.statusText(row))
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(row ~= nil and row.item == self.selected)
  end

  -- A confirmation only stands while the item still plans the same post.
  if self.confirming then
    local now = self.queue:row(self.confirming.entry)
    local a, b = self.confirming.plan, now.plan
    if now.state ~= "ready" or a.price ~= b.price or a.quantity ~= b.quantity or a.duration ~= b.duration then
      self:dropConfirm()
    end
  end
  local nextRow = self.confirming or self:nextRow()
  if self.busy then
    self.postButton:SetText("Posting...")
    self.postButton:Disable()
  elseif self.confirming then
    self.postButton:SetText(string.format("Confirm post: %s, %d for %s each", rowName(nextRow),
      nextRow.plan.quantity, money(nextRow.plan.price)))
    self.postButton:Enable()
  elseif nextRow then
    local plan = nextRow.plan
    self.postButton:SetText(string.format("Post next: %s, %d for %s each", rowName(nextRow),
      plan.quantity, money(plan.price)))
    self.postButton:Enable()
  else
    self.postButton:SetText(done < total and "Checking prices..." or "Nothing ready to post")
    self.postButton:Disable()
  end
  if nextRow then self.skipButton:Enable() else self.skipButton:Disable() end

  local w, selected = self.window, self:selectedRow()
  if not selected and self:renderRule() then
    self:setDetail(nil)
    self.editor:Hide()
    return
  end
  if selected then
    w.detailTitle:SetText(rowName(selected))
    local own = self.addon.posting and self.addon.posting:floor(self.key, selected.item)
    local line, hint = self:outlookLine(selected)
    -- The snipe sum's if sold in the best hours, for the whole stack (#513); not when now is the best hours.
    local later = line and line.ifSoldPrice and line.ifSoldAt ~= "now"
      and { at = line.ifSoldAt, price = line.ifSoldPrice } or nil
    self:setDetail(PostView.detailText(selected, own, self:marketValue(selected.item), self.queue.step),
      selected.item, PostView.targetSum(self:outlook(selected), later), { line = line, hint = hint })
    self.ruleEditor:Hide()
  else
    self.selected = nil
    self:setDetail(nil)
    w.detailTitle:SetText("")
    w.detailBody:SetText(total > 0 and "Select an item to see how its price was worked out, or to change its "
      .. "limit, duration and floor price." or "")
    self.ruleEditor:Hide()
  end
  self:renderEditor(selected)
end

ns.PostView = PostView
return PostView
