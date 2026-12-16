-- The Investments view (#307): stock bought to sell later, with a target range and a sell-by date. Layout
-- follows the mockup linked from #307. This file only draws and wires; the rules live in
-- Core/Investments.lua. Prices come from the latest scan (PriceDB:current) for the realm's market.
local _, ns = ...
ns = ns or {}

local InvestmentsView = {}
InvestmentsView.__index = InvestmentsView

InvestmentsView.TABS = { { "open", "Open" }, { "done", "Done" } }
InvestmentsView.COLUMNS = {
  { "Item", 4, 150, "LEFT" }, { "Left", 158, 34 }, { "Avg cost", 196, 56 }, { "Now", 256, 56 },
  { "Target", 316, 74 }, { "Sell by", 394, 44 }, { "Status", 442, 76 },
}
-- The New investment form's list of Ledger buys (#310), in the list's place.
InvestmentsView.BUY_COLUMNS = {
  { "", 4, 20, "LEFT" }, { "When", 28, 100, "LEFT" }, { "Character", 132, 130, "LEFT" }, { "Qty", 266, 50 },
  { "Each", 320, 80 }, { "Paid", 404, 110 },
}
InvestmentsView.BUY_DAYS = 30 -- how far back the form's Ledger buys go
InvestmentsView.TICK_DAYS = 7 -- buys this recent start ticked, unless an investment has them
InvestmentsView.TICK = "|TInterface\\Buttons\\UI-CheckBox-Check:16:16:0:0|t"
-- The tab row and the totals line above the list, as in the Ledger; the column headings sit 32 below.
InvestmentsView.TOP_ROWS = 30
InvestmentsView.ROWS = 19 -- one fewer than other lists, for the totals line
InvestmentsView.REFRESH_WIDTH = 80 -- as Post's Refresh (#378)
-- One line at the narrowest list (#488), like the 92-character footers before #468.
InvestmentsView.FOOTER = "Now = cheapest listing. Sell now = 1c under it; the AH keeps 5%. est. = market value."
InvestmentsView.FORM_WIDTH = 216 -- fits the narrowest detail pane (DetailPane.MIN 240)
InvestmentsView.COLORS = { up = "ff1eff00", down = "ffff4040", dim = "ff9d9d9d", head = "ffffd100",
  low = "ffffcc33", high = "ff1eff00", sellby = "ffff9933", buying = "ff8fd0ff" }
InvestmentsView.STATUS = { waiting = "Waiting", low = "Start selling", high = "Sell the rest",
  sellby = "Sell by soon", done = "Done", buying = "Buying" }
InvestmentsView.MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
InvestmentsView.ERRORS = {
  item = "Type the item's name.",
  quantity = "Type how many you bought, like 200.",
  cost = "Type what each cost, like 5s 20c.",
  target = "Type the price to start selling at, like 10s.",
  sellBy = "Type a date like Dec 21, or leave it empty.",
  used = "Type how many you used or moved, up to the number not sold.",
}

local function color(code, text) return "|c" .. code .. text .. "|r" end
local function money(c) return ns.Money.format(c) end

-- A signed amount: "+4g 42s" green, "-1g 28s" red, "0c" plain.
function InvestmentsView.signed(c)
  if not c then return color(InvestmentsView.COLORS.dim, "-") end
  if c > 0 then return color(InvestmentsView.COLORS.up, "+" .. money(c)) end
  if c < 0 then return color(InvestmentsView.COLORS.down, "-" .. money(-c)) end
  return "0c"
end

function InvestmentsView.statusText(status)
  local text = InvestmentsView.STATUS[status] or status
  local code = InvestmentsView.COLORS[status] or InvestmentsView.COLORS.dim
  return color(code, text)
end

function InvestmentsView.targetText(inv)
  if inv.low == inv.high then return money(inv.low) end
  return money(inv.low) .. "-" .. money(inv.high)
end

-- A sell-by date, short: "Dec 21".
function InvestmentsView.dayText(env, t)
  if not t or type(env.date) ~= "function" then return "" end
  local d = env.date("*t", t)
  return InvestmentsView.MONTHS[d.month] .. " " .. d.day
end

function InvestmentsView.new(window, addon)
  return setmetatable({ window = window, env = window.env, addon = addon, tab = "open", offset = 0 },
    InvestmentsView)
end

-- The saved investments.
function InvestmentsView:book()
  -- Init.lua makes it from BetterAHDB.investments; this is for a client where that didn't happen.
  local addon = self.addon
  if not addon.investments then addon.investments = ns.Investments.new({}) end
  return addon.investments
end

function InvestmentsView:now()
  local f = self.env.GetServerTime
  return type(f) == "function" and f() or 0
end

function InvestmentsView:marketKey()
  return ns.AuctionAPI and ns.AuctionAPI.currentMarket and ns.AuctionAPI.currentMarket(self.env) or nil
end

-- The latest scan's cheapest per unit for an investment's item, the scan's time, and the market value.
function InvestmentsView:prices(inv)
  local prices, key = self.addon.prices, self:marketKey()
  if not (prices and key and inv.item) then return nil end
  local item = "i:" .. inv.item
  local current = prices.current and prices:current(key, item)
  local value = prices.marketValue and prices:marketValue(key, item, self:now())
  return current and current.lowest, current and current.seen, value
end

-- The item id for a typed name, from the items the scans have seen on this market, or nil.
function InvestmentsView:itemFor(name)
  local prices, key = self.addon.prices, self:marketKey()
  if not (prices and key and prices.items) then return nil end
  local wanted = name:lower()
  local api = self.addon.auctionAPI
  local nameOf = api and api.itemName and function(item) return api:itemName(item) end
  for _, it in ipairs(prices:items(key, nameOf)) do
    if it.name and it.name:lower() == wanted then
      return tonumber((tostring(it.item):match("^i:(%d+)$"))), it.name
    end
  end
  return nil
end

function InvestmentsView:build(f, x, y, width, height)
  local env, w = self.env, self.window
  local panel = env.CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
  panel:SetSize(width, height)
  panel:EnableMouseWheel(true)
  panel:SetScript("OnMouseWheel", function(_, delta) self:scroll(-delta * 3) end)
  self.panel, self.width = panel, width

  self.tabButtons = {}
  for i, tab in ipairs(InvestmentsView.TABS) do
    local b = ns.Window.entryButton(env, panel, 100)
    b:SetPoint("TOPLEFT", panel, "TOPLEFT", (i - 1) * 104, 0)
    b:SetScript("OnClick", function() self:setTab(tab[1]) end)
    self.tabButtons[tab[1]] = b
  end
  local new = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  new:SetSize(130, 22)
  new:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -24, 0)
  new:SetText("New investment")
  ns.Window.tooltip(env, new, "New investment", "Track stock you bought to sell later, with a target price "
    .. "and a sell-by date.")
  new:SetScript("OnClick", function() self:newFrom(nil) end)
  self.newButton = new

  local totals = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  totals:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -28)
  totals:SetWidth(width - 24 - InvestmentsView.REFRESH_WIDTH - 8)
  totals:SetJustifyH("LEFT")
  if totals.SetWordWrap then totals:SetWordWrap(false) end
  self.totals = totals

  -- Refresh (#411): looks up each open investment's item now, as Post's Refresh does (not a full scan).
  local refresh = env.CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  refresh:SetSize(InvestmentsView.REFRESH_WIDTH, 20)
  refresh:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -24, -24)
  refresh:SetText("Refresh")
  refresh:SetScript("OnClick", function() self:checkPrices() end)
  ns.Window.tooltip(env, refresh, "Refresh", "Check the auction house's prices of your open investments now. "
    .. "Needs the auction house open.")
  self.refreshButton = refresh

  local list = env.CreateFrame("Frame", nil, panel)
  list:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -InvestmentsView.TOP_ROWS)
  list:SetSize(width, height - InvestmentsView.TOP_ROWS)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta) self:scroll(-delta * 3) end)
  self.list = list
  self.rows = w:buildRows(list, InvestmentsView.COLUMNS, function(i) self:selectRow(i) end,
    function(offset) self.offset = offset; self:render() end, nil, InvestmentsView.ROWS)
  local buyList = env.CreateFrame("Frame", nil, panel)
  buyList:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -InvestmentsView.TOP_ROWS)
  buyList:SetSize(width, height - InvestmentsView.TOP_ROWS)
  buyList:EnableMouseWheel(true)
  buyList:SetScript("OnMouseWheel", function(_, delta) self:scrollBuys(-delta * 3) end)
  buyList:Hide()
  self.buyList, self.buyOffset = buyList, 0
  self.buyRows = w:buildRows(buyList, InvestmentsView.BUY_COLUMNS, function(i) self:toggleBuy(i) end,
    function(offset) self.buyOffset = offset; self:render() end, nil, InvestmentsView.ROWS)

  local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  empty:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -InvestmentsView.TOP_ROWS - 62) -- below the column headings
  empty:SetWidth(width - 40)
  empty:SetJustifyH("LEFT")
  self.empty = empty

  local footer = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  footer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 0, 6)
  footer:SetWidth(width - 24)
  footer:SetJustifyH("LEFT")
  if footer.SetWordWrap then footer:SetWordWrap(false) end
  footer:SetText(InvestmentsView.FOOTER)
  self.footer = footer

  self:buildDetailButtons()
  self:buildForm()
  w:setBadge("investments", self:book():unseen())
  return panel
end

-- Lays the list out for a width, as the divider beside the detail panel is dragged.
function InvestmentsView:layoutPanes(listWidth)
  self.width = listWidth
  self.panel:SetWidth(listWidth)
  self.list:SetWidth(listWidth)
  ns.Window.layoutRows(self.rows, self.list, ns.Window.fitColumns(InvestmentsView.COLUMNS, listWidth, true, 1),
    listWidth)
  self.buyList:SetWidth(listWidth)
  ns.Window.layoutRows(self.buyRows, self.buyList,
    ns.Window.fitColumns(InvestmentsView.BUY_COLUMNS, listWidth, true, 3), listWidth)
  self.totals:SetWidth(listWidth - 24 - InvestmentsView.REFRESH_WIDTH - 8)
  self.empty:SetWidth(listWidth - 40)
  self.footer:SetWidth(listWidth - 24)
end

-- Post, Edit, Used or moved and Delete under a selected investment's details.
function InvestmentsView:buildDetailButtons()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  box:SetSize(InvestmentsView.FORM_WIDTH, 48)
  box:Hide()
  self.detailButtons = box
  local post = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  post:SetSize(InvestmentsView.FORM_WIDTH, 22)
  post:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  ns.Window.tooltip(env, post, "Post", "Open Post with this item selected, to post "
    .. "it next. Post works out how many to put up from what is in your bags.")
  post:SetScript("OnClick", function() self:postSelected() end)
  self.postButton = post
  local edit = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  edit:SetSize(50, 22)
  edit:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 0)
  edit:SetText("Edit")
  edit:SetScript("OnClick", function() self:editSelected() end)
  self.editButton = edit
  local used = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  used:SetSize(108, 22)
  used:SetPoint("LEFT", edit, "RIGHT", 4, 0)
  used:SetText("Used or moved")
  ns.Window.tooltip(env, used, "Used or moved", "Units that left another way: crafted with, sent to a character "
    .. "you don't track, or sold outside the auction house. They come off Left without counting as a sale.")
  used:SetScript("OnClick", function() self:editSelected("used") end)
  self.usedButton = used
  local delete = env.CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
  delete:SetSize(50, 22)
  delete:SetPoint("LEFT", used, "RIGHT", 4, 0)
  delete:SetText("Delete")
  ns.Window.tooltip(env, delete, "Delete", "Stop tracking this investment. Your Ledger keeps its buys and sales.")
  delete:SetScript("OnClick", function() self:deleteSelected() end)
  self.deleteButton = delete
end

-- The New investment / Edit form, on the detail panel.
function InvestmentsView:buildForm()
  local env, w = self.env, self.window
  local box = env.CreateFrame("Frame", nil, w.detailLayer)
  box:SetPoint("TOPLEFT", w.detailTitle, "BOTTOMLEFT", 0, -8)
  box:SetSize(InvestmentsView.FORM_WIDTH, 360)
  box:Hide()
  self.form = box
  local half = math.floor((InvestmentsView.FORM_WIDTH - 12) / 2)
  self.inputs, self.labels = {}, {}
  local function field(key, label, x, y, width)
    local l = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    self.labels[key] = l
    l:SetPoint("TOPLEFT", box, "TOPLEFT", x, y)
    l:SetText(label)
    local e = env.CreateFrame("EditBox", nil, box, "InputBoxTemplate")
    e:SetSize(width - 6, 20)
    e:SetPoint("TOPLEFT", box, "TOPLEFT", x + 6, y - 14)
    e:SetAutoFocus(false)
    e:SetScript("OnEnterPressed", function(b) b:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(b) b:ClearFocus() end)
    e:SetScript("OnTextChanged", function(_, user) if user then self:renderPreview() end end)
    self.inputs[key] = e
    return e
  end
  -- Items bought in the last 30 days (#310): picking one fills the item and lists its buys to tick.
  local from = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  from:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  from:SetText("From your buys")
  self.buysLabel = from
  self.buysDrop = ns.Dropdown.radio(env, box, { width = InvestmentsView.FORM_WIDTH, height = 20,
    options = function() return self:boughtOptions() end,
    get = function() return self.editing and self.editing.buysName end,
    set = function(name) self:pickBought(name) end, empty = "Pick an item you bought",
    title = "From your buys", tip = "Items you bought in the last 30 days, on any character. Pick one to tick "
      .. "the buys that make up this investment." })
  self.buysDrop:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -14)
  -- In an edit, units used or moved (#311) take the drop-down's place.
  field("used", "Used or moved", 0, 0, half)
  local top = -40
  field("name", "Item", 0, top, InvestmentsView.FORM_WIDTH)
  field("n", "Quantity", 0, top - 40, half)
  field("cost", "Cost each", half + 12, top - 40, half)
  field("low", "Start selling at", 0, top - 80, half)
  field("high", "Sell the rest at", half + 12, top - 80, half)
  field("sellBy", "Sell by", 0, top - 120, half)
  field("note", "Note", half + 12, top - 120, half)

  local preview = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  preview:SetPoint("TOPLEFT", box, "TOPLEFT", 0, top - 168)
  preview:SetWidth(InvestmentsView.FORM_WIDTH)
  preview:SetJustifyH("LEFT")
  preview:SetSpacing(3)
  self.preview = preview

  local save = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  save:SetSize(100, 22)
  save:SetPoint("BOTTOMLEFT", w.detailLayer, "BOTTOMLEFT", 12, 12)
  save:SetText("Save")
  save:SetScript("OnClick", function() self:save() end)
  save:Hide()
  self.saveButton = save
  local cancel = env.CreateFrame("Button", nil, w.detailLayer, "UIPanelButtonTemplate")
  cancel:SetSize(100, 22)
  cancel:SetPoint("LEFT", save, "RIGHT", 6, 0)
  cancel:SetText("Cancel")
  cancel:SetScript("OnClick", function() self:closeForm() end)
  cancel:Hide()
  self.cancelButton = cancel
end

function InvestmentsView:show()
  -- Seeing the view sees its alerts.
  self:book():markSeen()
  self.window:setBadge("investments", 0)
  self:render()
  self:checkPrices(ns.Investments.STALE)
end

-- The search queue, while the auction house is open in Better AH's window (not Blizzard's, whose searches
-- ours would replace; the window hears the close first, so it is asked too).
function InvestmentsView:searchAPI()
  local api = self.addon.postingAPI
  return api and api.open and self.window.model.mode == "better" and api or nil
end

-- Looks up each open investment's item (#411) and records what it saw as the item's price now, so Now,
-- Worth now and Profit use it (and every other view: Window:sawListings). With maxAge (opening the view),
-- only items whose price is older than that. One check at a time; needs the auction house open.
function InvestmentsView:checkPrices(maxAge)
  local api = self:searchAPI()
  if self.checking or not api then return end
  local open = {}
  for _, inv in ipairs(self:book():all()) do
    if ns.Investments.isOpen(inv) then open[#open + 1] = inv end
  end
  -- An item checked this visit counts as fresh even when the check found nothing or failed, so opening
  -- the view again doesn't search for it again; Refresh still does.
  self.checkedAt = self.checkedAt or {}
  local items = ns.Investments.toCheck(open, function(id)
    local _, seen = self:prices({ item = id })
    local checked = self.checkedAt[id]
    if checked and (not seen or checked > seen) then return checked end
    return seen
  end, self:now(), maxAge)
  if #items == 0 then return end
  local run = { done = 0, total = #items, failed = 0 }
  self.checking, self.checkNote = run, nil
  for _, it in ipairs(items) do
    local entry = ns.PostingAPI.commodityEntry(self.env, it.item, it.name)
    entry.tag = self
    api:search(entry, function(listings, complete)
      if self.checking ~= run then return end
      -- The auction house closed: every waiting search answers at once; the check is over, no redraw each (#436).
      if not api.open then
        self.checking = nil
        return
      end
      run.done = run.done + 1
      if complete == "dropped" then
        run.dropped = true -- left the view: checked when it shows again, not a failure
      elseif listings and complete == true then
        self.checkedAt[it.item] = self:now()
        self.window:sawListings(entry, listings, it.name)
      else
        self.checkedAt[it.item] = self:now()
        run.failed, run.why = run.failed + 1, listings and "the auction house didn't send every listing" or complete
      end
      if run.done >= run.total then
        self.checking = nil
        if run.failed > 0 then
          self.checkNote = { short = run.failed == 1 and "1 price not checked"
            or string.format("%d prices not checked", run.failed), why = tostring(run.why) }
        end
      end
      if self.window.model.view == "investments" then self:render() end
    end)
  end
  self:render()
end

-- The auction house closed: a check still running has ended (its searches answer "closed"), and the next
-- visit checks again.
function InvestmentsView:reset()
  self.checking, self.checkNote, self.checkedAt = nil, nil, nil
end

-- Hides what this view put on the shared detail panel, when another view is shown.
function InvestmentsView:hide()
  -- Searches still waiting give way to the view shown next (Post's, the sniper's), as My auctions' do.
  local api = self.addon.postingAPI
  if self.checking and api and api.drop then api:drop(self) end
  self:dropFocus()
  self.confirmDelete = nil
  if self.form then self.form:Hide() end
  if self.saveButton then self.saveButton:Hide(); self.cancelButton:Hide() end
  if self.detailButtons then self.detailButtons:Hide() end
end

function InvestmentsView:dropFocus()
  for _, e in pairs(self.inputs or {}) do
    if e.HasFocus and e:HasFocus() then e:ClearFocus() end
  end
end

function InvestmentsView:setTab(tab)
  self.tab, self.offset, self.selected, self.confirmDelete = tab, 0, nil, nil
  self:render()
end

function InvestmentsView:scroll(by)
  self.offset = math.max(0, self.offset + by)
  self:render()
end

function InvestmentsView:selectRow(r)
  local row = self.shown and self.shown[r + self.offset]
  -- While the form is open it keeps the detail panel: Save or Cancel first, so a draft isn't lost.
  if not row or self.editing then return end
  self.confirmDelete = nil
  self.selected = (self.selected ~= row.inv.id) and row.inv.id or nil
  self:render()
end

local function moneyText(c) return c and c > 0 and money(c) or "" end

-- Opens the New investment form, filled from f = { item, name, n, cost } when given (another view's hand-off,
-- such as a filled buy order), and switches to this view.
-- onSaved(id), when given, is called once after Save (a buy order keeps the link); such a form may be saved
-- with no units yet, for the order to fill.
function InvestmentsView:newFrom(f, onSaved)
  f = f or {}
  self.editing = { id = nil, name = f.name, onSaved = onSaved, ticked = {} }
  self.buyOffset = 0
  self.message, self.confirmDelete = nil, nil
  self.tab = "open"
  local values = { name = f.name or "", n = f.n and tostring(f.n) or "", cost = moneyText(f.cost), low = "",
    high = "", sellBy = "", note = "" }
  self.editing.item = tonumber(f.item)
  for k, e in pairs(self.inputs) do e:SetText(values[k] or "") end
  if self.window.model.view ~= "investments" then
    self.window:select("investments")
  else
    self:render()
  end
end

-- focus = "used" puts the cursor in Used or moved (the detail panel's button).
function InvestmentsView:editSelected(focus)
  local inv = self.selected and self:book():get(self.selected)
  if not inv then return end
  -- A buy order's investment may have no units yet: it can be edited without making some up.
  self.editing = { id = inv.id, item = inv.item, name = inv.name, ticked = {}, allowEmpty = inv.n == 0 }
  self.message, self.confirmDelete = nil, nil
  -- The sell-by date with its year, so saving keeps it the same day.
  local sellBy = inv.sellBy and type(self.env.date) == "function" and self.env.date("%Y-%m-%d", inv.sellBy) or ""
  local values = { name = inv.name, n = tostring(inv.n), cost = money(inv.cost), low = money(inv.low),
    high = inv.high ~= inv.low and money(inv.high) or "", sellBy = sellBy,
    note = inv.note or "", used = tostring(inv.used or 0) }
  for k, e in pairs(self.inputs) do e:SetText(values[k] or "") end
  self:render()
  if focus and self.inputs[focus].SetFocus then
    self.inputs[focus]:SetFocus()
    if self.inputs[focus].HighlightText then self.inputs[focus]:HighlightText() end
  end
end

function InvestmentsView:deleteSelected()
  local inv = self.selected and self:book():get(self.selected)
  if not inv then return end
  if self.confirmDelete ~= inv.id then
    self.confirmDelete = inv.id
    return self:render()
  end
  self:book():remove(inv.id)
  self.selected, self.confirmDelete = nil, nil
  self:render()
end

function InvestmentsView:closeForm()
  self:dropFocus()
  self.editing, self.message, self.confirmDelete = nil, nil, nil
  self:render()
end

-- The end of the typed sell-by day, as a time, or false for none, or nil when it can't be read.
function InvestmentsView:sellByTime(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return false end
  local env = self.env
  if type(env.date) ~= "function" or type(env.time) ~= "function" then return nil end
  local today = env.date("*t", self:now())
  local d = ns.Investments.parseDay(text, today)
  if not d then return nil end
  return env.time({ year = d.year, month = d.month, day = d.day, hour = 23, min = 59, sec = 0 })
end

-- What the form holds, as Investments fields, or nil and what is wrong.
function InvestmentsView:readForm()
  local i = self.inputs
  local name = (i.name:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then return nil, "item" end
  local editing = self.editing
  -- A buy order fills it: it may start with no units, and then no cost.
  local empty = editing and (editing.onSaved ~= nil or editing.allowEmpty)
  local count = (i.n:GetText() or ""):gsub("%s", "")
  if empty and count == "" then count = "0" end
  local n = count:match("^%d+$") and tonumber(count)
  if not n or n < (empty and 0 or 1) then return nil, "quantity" end
  local costText = (i.cost:GetText() or ""):gsub("%s", "")
  local cost = (n == 0 and costText == "") and 0 or ns.Money.parse(costText)
  if not cost then return nil, "cost" end
  local low = ns.Money.parse(i.low:GetText() or "")
  if not low or low <= 0 then return nil, "target" end
  local highText = (i.high:GetText() or ""):gsub("%s", "")
  local high = highText == "" and low or ns.Money.parse(highText)
  if not high or high <= 0 then return nil, "target" end
  local sellBy = self:sellByTime(i.sellBy:GetText())
  if sellBy == nil then return nil, "sellBy" end
  local note = (i.note:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
  -- Up to the units not sold: used units come off before sales are counted.
  local used
  if editing and editing.id then
    local usedText = (i.used:GetText() or ""):gsub("%s", "")
    if usedText == "" then usedText = "0" end
    used = usedText:match("^%d+$") and tonumber(usedText)
    local inv = self:book():get(editing.id)
    local sold = inv and type(inv.sold) == "table" and inv.sold.n or 0
    if not used or used > n - sold then return nil, "used" end
  end
  -- The item id from the scans; else the one the form was opened with, while the name is still its name.
  -- A renamed item with no scan has no id (false clears it on update).
  local item, known = self:itemFor(name)
  if not item and editing and editing.item and editing.name and editing.name:lower() == name:lower() then
    item = editing.item
  end
  return { name = known or name, item = item or false, n = n, cost = cost, low = low, high = high, sellBy = sellBy,
    note = note ~= "" and note or false, used = used }
end

function InvestmentsView:save()
  local editing = self.editing
  if not editing then return end
  self:dropFocus()
  local f, err = self:readForm()
  local inv
  if f then
    if editing.id then
      inv, err = self:book():update(editing.id, f)
    else
      -- From ticked Ledger buys: it starts at the earliest, so later sales count, and keeps them.
      -- Only while the item is still the one picked: a retyped item has none of those buys.
      local ticked = editing.buysName and editing.buysName:lower() == f.name:lower() and self:tickedBuys() or {}
      local _, _, first = ns.Investments.sum(ticked)
      f.t = first or self:now()
      f.buys = {}
      for _, e in ipairs(ticked) do f.buys[#f.buys + 1] = { t = e.t, n = e.n, c = e.c } end
      if f.item == false then f.item = nil end
      if f.sellBy == false then f.sellBy = nil end
      if f.note == false then f.note = nil end
      inv, err = self:book():add(f)
    end
  end
  if not inv then
    self.message = InvestmentsView.ERRORS[err] or InvestmentsView.ERRORS.item
    return self:render()
  end
  self.editing, self.message = nil, nil
  self.tab, self.selected = "open", inv.id
  self:render()
  if editing.onSaved and not editing.id then
    local ok, why = pcall(editing.onSaved, inv.id)
    if not ok and ns.debugLog then ns.debugLog:add("investments", "onSaved failed: %s", tostring(why)) end
  end
end

-- The Ledger entries the form's buys come from: the last BUY_DAYS days, every character.
-- Read once per open form: the drop-down and the buy list redraw on every tick.
function InvestmentsView:ledgerEntries()
  local editing = self.editing
  if editing and editing.entries then return editing.entries end
  local ledger = self.addon.ledger
  local entries = ledger and ledger:entries(self:now() - InvestmentsView.BUY_DAYS * ns.Investments.DAY) or {}
  if editing then editing.entries = entries end
  return entries
end

function InvestmentsView:boughtOptions()
  local out = {}
  for _, it in ipairs(ns.Investments.boughtItems(self:ledgerEntries())) do out[#out + 1] = { it.name, it.name } end
  return out
end

-- Picks an item from the buys drop-down: fills the item and ticks its recent buys no investment has.
function InvestmentsView:pickBought(name)
  local editing = self.editing
  if not editing then return end
  editing.buysName, editing.ticked, self.buyOffset = name, {}, 0
  editing.item = nil -- a new item: the id comes from its own buys or the scans
  local since = self:now() - InvestmentsView.TICK_DAYS * ns.Investments.DAY
  for _, b in ipairs(self:book():buysOf(self:ledgerEntries(), name)) do
    if not b.used and b.entry.t >= since then editing.ticked[b.entry] = true end
    if not editing.item and b.entry.item then editing.item = b.entry.item end
  end
  editing.name = name
  self.inputs.name:SetText(name)
  self:applyTicks()
end

-- The ticked buys, oldest first.
function InvestmentsView:tickedBuys()
  local out = {}
  local editing = self.editing
  if not (editing and editing.ticked) then return out end
  for e in pairs(editing.ticked) do out[#out + 1] = e end
  table.sort(out, function(a, b) return a.t < b.t end)
  return out
end

-- Quantity and cost each from the ticked buys (typed values stay until the ticks change).
function InvestmentsView:applyTicks()
  local n, each = ns.Investments.sum(self:tickedBuys())
  self.inputs.n:SetText(n > 0 and tostring(n) or "")
  self.inputs.cost:SetText(n > 0 and money(each) or "")
  self:render()
end

function InvestmentsView:toggleBuy(r)
  local editing = self.editing
  local b = self.buys and self.buys[r + self.buyOffset]
  if not (editing and b) then return end
  editing.ticked[b.entry] = not editing.ticked[b.entry] or nil
  self:applyTicks()
end

function InvestmentsView:scrollBuys(by)
  self.buyOffset = math.max(0, self.buyOffset + by)
  self:render()
end

function InvestmentsView:charName(key)
  local chars = self.addon.characters and self.addon.characters.store and self.addon.characters.store.chars
  local c = chars and key and chars[key]
  return c and c.name or key or "?"
end

-- The form's list of the picked item's Ledger buys, in the main list's place.
function InvestmentsView:renderBuys()
  local editing = self.editing
  local buys = self:book():buysOf(self:ledgerEntries(), editing.buysName)
  self.buys = buys
  local visible = InvestmentsView.ROWS
  self.buyOffset = math.max(0, math.min(self.buyOffset, math.max(0, #buys - visible)))
  ns.Window.syncScrollBar(self.buyRows.scrollBar, self.buyOffset, #buys)
  local now = self:now()
  local offset = ns.LedgerView and ns.LedgerView.utcOffset(self.env, now) or 0
  for r = 1, visible do
    local cells, b = self.buyRows[r], buys[r + self.buyOffset]
    if b then
      local e, dim = b.entry, b.used and InvestmentsView.COLORS.dim or "ffffffff"
      cells[1]:SetText(editing.ticked[e] and InvestmentsView.TICK or "")
      cells[2]:SetText(color(dim, ns.LedgerView and ns.LedgerView.when(self.env, e.t, now, offset) or ""))
      cells[3]:SetText(color(dim, self:charName(e.char)))
      cells[4]:SetText(color(dim, tostring(e.n)))
      cells[5]:SetText(color(dim, money(math.floor(e.c / e.n + 0.5))))
      cells[6]:SetText(color(dim, money(e.c)))
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(false)
  end
  self.totals:SetText("Your buys of " .. editing.buysName .. ". Ticked buys make up the investment. "
    .. color(InvestmentsView.COLORS.dim, "Grey: another investment has it."))
  self.empty:SetText(#buys == 0 and "No buys of this item in the last 30 days." or "")
  self.empty:SetShown(#buys == 0)
end

-- Every investment of the tab with its position, soonest sell-by first, then by name.
-- Counts Ledger sales against the investments (#311): every sale since the oldest one started.
-- Walks the Ledger's store for sales only, without copying and sorting it (this runs on every redraw).
function InvestmentsView:syncSales()
  InvestmentsView.syncSalesOf(self.addon)
end

function InvestmentsView.syncSalesOf(addon)
  if not addon.investments then addon.investments = ns.Investments.new({}) end
  local book, ledger = addon.investments, addon.ledger
  local first
  for _, inv in ipairs(book:all()) do
    if not first or inv.t < first then first = inv.t end
  end
  local sales = {}
  local list = ledger and ledger.store and ledger.store.entries
  if first and list then
    for _, e in ipairs(list) do
      if e.k == "sale" and not e.src and e.t >= first then sales[#sales + 1] = e end
    end
  end
  book:sync(sales)
end

function InvestmentsView:data()
  self:syncSales()
  local now, list = self:now(), {}
  for _, inv in ipairs(self:book():all()) do
    local price, seen, value = self:prices(inv)
    -- What the units sell for now (#468): 1c under a cheapest listing under an hour old, else market value.
    local current = price and { listed = true, lowest = price, seen = seen } or nil
    local p = ns.Investments.position(inv, price, now, ns.Outlook.sellPrice(current, value, now))
    if (self.tab == "done") == not ns.Investments.isOpen(inv) then
      list[#list + 1] = { inv = inv, pos = p, price = price, seen = seen, value = value }
    end
  end
  table.sort(list, function(a, b)
    local sa, sb = a.inv.sellBy or math.huge, b.inv.sellBy or math.huge
    if sa ~= sb then return sa < sb end
    return a.inv.name:lower() < b.inv.name:lower()
  end)
  return list, now
end

function InvestmentsView:render()
  if not self.panel then return end
  local list, now = self:data()
  self.shown = list
  for _, t in ipairs(InvestmentsView.TABS) do
    local b = self.tabButtons[t[1]]
    local count = 0
    for _, inv in ipairs(self:book():all()) do
      if (t[1] == "done") == not ns.Investments.isOpen(inv) then count = count + 1 end
    end
    b:SetText(string.format("%s (%d)", t[2], count))
    ns.Window.markSelected(b, t[1] == self.tab)
  end
  local visible = InvestmentsView.ROWS
  self.offset = math.max(0, math.min(self.offset, math.max(0, #list - visible)))
  ns.Window.syncScrollBar(self.rows.scrollBar, self.offset, #list)
  local selected, positions = nil, {}
  for _, row in ipairs(list) do
    positions[#positions + 1] = row.pos
    if row.inv.id == self.selected then selected = row end
  end
  local oldest = ns.Investments.oldestSeen(list)
  for r = 1, visible do
    local cells, row = self.rows[r], list[r + self.offset]
    if row then
      local inv, p = row.inv, row.pos
      local dim = InvestmentsView.COLORS.dim
      cells[1]:SetText(inv.name)
      cells[2]:SetText(tostring(p.left))
      cells[3]:SetText(money(inv.cost))
      cells[4]:SetText(row.price and money(row.price) or color(dim, "-"))
      cells[5]:SetText(InvestmentsView.targetText(inv))
      local by = InvestmentsView.dayText(self.env, inv.sellBy)
      cells[6]:SetText(by ~= "" and (p.status == "sellby" and color(InvestmentsView.COLORS.sellby, by) or by)
        or color(dim, "-"))
      cells[7]:SetText(p.status == "done" and InvestmentsView.signed(p.profit)
        or InvestmentsView.statusText(p.status))
      cells.button:Show()
    else
      for _, cell in ipairs(cells) do cell:SetText("") end
      cells.button:Hide()
    end
    cells.button.selectedTexture:SetShown(row ~= nil and row.inv.id == self.selected)
  end
  if not selected then self.selected = nil end

  local t = ns.Investments.totals(positions)
  if #list == 0 then
    self.totals:SetText("")
  elseif self.tab == "done" then
    self.totals:SetText("Profit " .. InvestmentsView.signed(t.profit))
  else
    -- The price status goes first: the line doesn't wrap, and the money parts are long.
    local parts = {}
    local check = self.checking
    if check then
      parts[1] = color(InvestmentsView.COLORS.dim,
        string.format("Checking prices: %d of %d", math.min(check.done + 1, check.total), check.total))
    elseif self.checkNote then
      parts[1] = color(InvestmentsView.COLORS.sellby, self.checkNote.short)
    elseif oldest then
      parts[1] = color(InvestmentsView.COLORS.dim, "Prices " .. ns.Time.ago(oldest, now))
    end
    -- Profit as math (#545): profit = Sell now - cut - cost (+ realized), over the rows with a price. The
    -- answer comes right after the short price status, so a long line that gets cut off loses only the
    -- breakdown's end.
    local priced = t.priced > 0
    local est = t.est and " est." or ""
    local sum = {}
    if priced then
      sum[1] = "sell now " .. money(t.gross) .. est
      sum[2] = "- cut " .. money(t.cut)
      sum[3] = "- cost " .. money(t.pricedCost)
    end
    if t.realized ~= 0 then
      sum[#sum + 1] = (t.realized > 0 and "+ realized " or "- realized ") .. money(math.abs(t.realized))
    end
    if #sum > 0 then
      local unpriced = priced and t.unpriced > 0
        and color(InvestmentsView.COLORS.dim, string.format(" (%d unpriced)", t.unpriced)) or ""
      parts[#parts + 1] = "Profit " .. InvestmentsView.signed(t.profit) .. " = " .. table.concat(sum, " ")
        .. unpriced
    else
      parts[#parts + 1] = "Cost " .. money(t.cost)
    end
    self.totals:SetText(table.concat(parts, "   "))
  end
  local picking = self.editing ~= nil and self.editing.buysName ~= nil
  self.refreshButton:SetShown(self.tab == "open" and not picking)
  local checkable = false
  for _, row in ipairs(list) do
    if row.inv.item then checkable = true end
  end
  self.refreshButton:SetEnabled(self:searchAPI() ~= nil and not self.checking and checkable)
  -- Why the last check missed some prices goes on the footer, which has the room.
  self.footer:SetText(self.checkNote and self.tab == "open" and ("Couldn't check every price: " .. self.checkNote.why
    .. ". Press Refresh to try again.") or InvestmentsView.FOOTER)
  self.list:SetShown(not picking)
  self.buyList:SetShown(picking)
  local empty = #list == 0
  self.empty:SetText(empty and (self.tab == "open" and "No open investments. Press New investment to "
    .. "track stock you bought to sell later." or "Investments you have sold out of show here.") or "")
  self.empty:SetShown(empty)
  if picking then self:renderBuys() end
  if self.window.model.view == "investments" then self:renderDetail(selected, now) end
end

-- What the form would make at each end of the target, after the cut.
function InvestmentsView:renderPreview()
  if not self.editing then return end
  local i = self.inputs
  local count = (i.n:GetText() or ""):gsub("%s", "")
  local n = count:match("^%d+$") and tonumber(count)
  local cost = ns.Money.parse(i.cost:GetText() or "")
  local low = ns.Money.parse(i.low:GetText() or "")
  local high = ns.Money.parse((i.high:GetText() or ""):gsub("%s", "")) or low
  local lines = {}
  if n and n >= 1 and cost then
    lines[#lines + 1] = "Cost: " .. money(n * cost)
    if low then
      lines[#lines + 1] = string.format("At %s, after the cut: %s", money(low),
        InvestmentsView.signed(ns.MyAuctions.net(n * low) - n * cost))
    end
    if high and high ~= low then
      lines[#lines + 1] = string.format("At %s, after the cut: %s", money(high),
        InvestmentsView.signed(ns.MyAuctions.net(n * high) - n * cost))
    end
  end
  if self.message then
    lines[#lines + 1] = ""
    lines[#lines + 1] = color(InvestmentsView.COLORS.down, self.message)
  end
  self.preview:SetText(table.concat(lines, "\n"))
end

function InvestmentsView:renderDetail(selected, now)
  local w = self.window
  local editing = self.editing ~= nil
  self.form:SetShown(editing)
  self.saveButton:SetShown(editing)
  self.cancelButton:SetShown(editing)
  self.detailButtons:SetShown(not editing and selected ~= nil)
  if editing then
    w.detailTitle:SetText(self.editing.id and "Edit investment" or "New investment")
    w.detailBody:SetText("")
    -- Buys are picked for a new investment only; an edit changes its numbers directly.
    local new = self.editing.id == nil
    self.buysLabel:SetShown(new)
    self.buysDrop:SetShown(new)
    self.labels.used:SetShown(not new)
    self.inputs.used:SetShown(not new)
    if new then self.buysDrop.refresh() end
    self:renderPreview()
    return
  end
  if not selected then
    w.detailTitle:SetText("Investments")
    w.detailBody:SetText("Click an investment to see it.\n\nAn investment is stock you bought to sell later. "
      .. "Set a price to start selling at, one to sell the rest at, and a date to sell by.")
    return
  end
  local inv, p, c = selected.inv, selected.pos, InvestmentsView.COLORS
  w.detailTitle:SetText(inv.name)
  local lines = {}
  local function add(text) lines[#lines + 1] = text end
  local function kv(label, value) add(color(c.dim, label .. ": ") .. value) end
  add(InvestmentsView.statusText(p.status) .. "  " .. color(c.dim, "target " .. InvestmentsView.targetText(inv)))
  add("")
  kv("Bought", string.format("%d at %s each", inv.n, money(inv.cost)))
  if p.sold > 0 then kv("Sold", string.format("%d for %s", p.sold, money(p.soldNet))) end
  if (inv.used or 0) > 0 then kv("Used or moved", tostring(inv.used)) end
  kv("Left", tostring(p.left))
  -- The mockup's order (#472): Cheapest now, Profit now, Sell and Buy rows, Profit at best times, Advice. Kept
  -- short, as the pane doesn't scroll: the scan's age and market value share Cheapest now's line, and Profit
  -- now (the units left) stands in for Left is worth and Unrealized.
  local est = p.est and " est." or ""
  if p.left > 0 then
    add("")
    local ago = selected.seen and color(c.dim, ", " .. ns.Time.ago(selected.seen, now)) or ""
    kv("Cheapest now", selected.price and (money(selected.price) .. ago)
      or ("none in your latest scan" .. (selected.value and (", market value " .. money(selected.value)) or "")))
    if p.gross then
      -- Profit now as math (#545), as Post's snipe target sum does it.
      kv(string.format("Sell %d x %s", p.left, money(p.sell)), money(p.gross) .. est)
      kv("- 5% auction house cut", "-" .. money(p.cut))
      kv(string.format("- What you paid (%s each)", money(inv.cost)), "-" .. money(p.cost))
      kv("= Profit now", InvestmentsView.signed(p.unrealized) .. est)
    else
      kv("Profit now", InvestmentsView.signed(p.unrealized))
    end
    self:addOutlook(add, kv, selected, now)
  end
  -- The whole investment's profit, when it says more than Profit now: after sales, or with nothing left.
  if p.sold > 0 or p.left == 0 then
    add("")
    if p.sold > 0 then kv("Realized", InvestmentsView.signed(p.realized)) end
    kv("Profit", InvestmentsView.signed(p.profit) .. est)
  end
  if inv.sellBy or inv.note then add("") end
  if inv.sellBy then
    local days = p.daysLeft
    local left = days < 0 and "passed" or (days == 0 and "today" or (days == 1 and "1 day" or (days .. " days")))
    kv("Sell by", InvestmentsView.dayText(self.env, inv.sellBy) .. ", " .. left)
  end
  if inv.note then kv("Note", inv.note) end
  if not inv.item then
    add("")
    add(color(c.dim, "No scan has seen this item on this realm yet, so it has no price."))
  end
  w.detailBody:SetText(table.concat(lines, "\n"))
  self.deleteButton:SetText(self.confirmDelete == inv.id and "Sure?" or "Delete")
  self.usedButton:SetShown(p.status ~= "done" and inv.n > 0)
  local canPost = inv.item ~= nil and p.status ~= "done" and p.left > 0
  self.postButton:SetShown(canPost)
  if canPost then self.postButton:SetText(string.format("Post %d", p.left)) end
end

-- The tooltip's Sell and Buy rows, Profit at best times and Advice for an investment's units left (#472, mockup
-- https://claude.ai/artifact/Wb2A9opwtoXRjuMFGaMPQL), when the companion's data has the item. Follows the
-- "Best times to buy and sell" setting, as the tooltip and Post do.
function InvestmentsView:addOutlook(add, kv, selected, now)
  local inv, addon = selected.inv, self.addon
  local opts = ns.TooltipPrices and ns.TooltipPrices.options(addon.tooltipSettings) or {}
  if not (opts.show and opts.sellTime and inv.item and ns.TooltipHook and ns.Outlook) then return end
  local hint, buy = ns.TooltipHook.timing(self.env, addon, inv.item, self:marketKey(), now)
  local current = selected.price and { listed = true, lowest = selected.price, seen = selected.seen } or nil
  local rows = ns.Outlook.timingRows({ sell = hint, buy = buy, current = current, now = now,
    units = selected.pos.left, held = true })
  local c = InvestmentsView.COLORS
  for _, r in ipairs(rows) do
    -- No blank lines: the gold headings part the blocks, and the pane doesn't scroll.
    if r.heading then
      add(color(c.head, r.line))
    elseif r.money then
      -- Rounded as the tooltip rounds it, so both show the same figure.
      local m = ns.TooltipPrices and ns.TooltipPrices.round(r.money) or r.money
      kv(r.label, InvestmentsView.signed(m))
    else
      kv(r.label, r.text)
    end
  end
end

-- Hands the selected investment's item to the Post view (#313).
function InvestmentsView:postSelected()
  local inv = self.selected and self:book():get(self.selected)
  local w = self.window
  if not (inv and inv.item and w.postView) then return end
  w.postView:focus(inv.item, inv.name)
  w:select("post")
end

-- Money for a chat line: only the parts that aren't zero ("10s", "10s 20c", "1g 5c").
function InvestmentsView.plainMoney(c)
  local g, s, cc = ns.Money.split(c)
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if cc > 0 or #parts == 0 then parts[#parts + 1] = cc .. "c" end
  return table.concat(parts, " ")
end

-- The alerts (#312), with or without the window: after a scan (which = "price"), on login ("date") or when
-- the auction house opens ("date": prices from an older scan never alert). New alerts go to chat; the
-- sidebar badge counts the ones not seen, unless the Investments view is on screen.
function InvestmentsView.checkAlerts(env, addon, which)
  local book = addon.investments
  if not book or #book:all() == 0 then return {} end
  InvestmentsView.syncSalesOf(addon)
  local now = type(env.GetServerTime) == "function" and env.GetServerTime() or 0
  local key = ns.AuctionAPI and ns.AuctionAPI.currentMarket and ns.AuctionAPI.currentMarket(env)
  local prices = addon.prices
  local rows = {}
  for _, inv in ipairs(book:all()) do
    local price
    if key and prices and prices.current and inv.item then
      local current = prices:current(key, "i:" .. inv.item)
      price = current and current.lowest
    end
    rows[#rows + 1] = { inv = inv, pos = ns.Investments.position(inv, price, now), price = price }
  end
  local fired = book:checkAlerts(rows, which)
  local chat = env.DEFAULT_CHAT_FRAME
  for _, a in ipairs(fired) do
    local text = ns.Investments.alertText(a, InvestmentsView.plainMoney,
      function(t) return InvestmentsView.dayText(env, t) end)
    if chat then chat:AddMessage("|cfff2c94cBetter AH|r " .. text:gsub("|", "||")) end
  end
  local w = addon.window
  if w then
    if w.model.view == "investments" and w.frame and w.frame:IsShown() then book:markSeen() end
    w:setBadge("investments", book:unseen())
  end
  return fired
end

ns.InvestmentsView = InvestmentsView
return InvestmentsView
