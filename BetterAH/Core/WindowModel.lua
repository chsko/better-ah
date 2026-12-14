-- What the Better AH window shows, without any frames. The Window adapter
-- renders this state; specs drive it directly.
local _, ns = ...
ns = ns or {}

local SECTIONS = {
  { title = "Sell", entries = {
    { id = "post", label = "Post" },
    { id = "auctions", label = "My auctions" },
  } },
  { title = "Buy", entries = {
    { id = "browse", label = "Browse" },
    { id = "bids", label = "My bids" },
    { id = "snipe", label = "Snipe" },
  } },
  { title = "Make", entries = {
    { id = "crafting", label = "Crafting profit" },
  } },
  { title = "Data", entries = {
    { id = "ledger", label = "Ledger" },
    { id = "investments", label = "Investments" },
    { id = "prices", label = "Prices and history" },
    { id = "alts", label = "Alts and inventory" },
  } },
  { title = "Addon", entries = {
    { id = "settings", label = "Settings" },
  } },
}

-- The Snipe entry (#460, #462) has tabs, each one of these views: disenchant targets (and Results), item
-- snipes, buy orders and vendor flipping (#493). They aren't in the sidebar, but each is a view of its own,
-- so the views' code and what draws them stay as they were.
local SNIPE = { disenchant = true, itemsnipe = true, orders = true, vendorflip = true }

local known = {}
for _, section in ipairs(SECTIONS) do
  for _, entry in ipairs(section.entries) do known[entry.id] = entry end
end
for id in pairs(SNIPE) do known[id] = { id = id, label = "Snipe" } end

local WindowModel = { SECTIONS = SECTIONS, known = known, SNIPE = SNIPE }
WindowModel.__index = WindowModel

-- mode is "closed" (no auction house), "better" (our window) or "blizzard".
function WindowModel.new()
  return setmetatable({ view = SECTIONS[1].entries[1].id, mode = "closed" }, WindowModel)
end

function WindowModel:sections()
  return self.SECTIONS
end

function WindowModel:label(id)
  return self.known[id] and self.known[id].label
end

-- Selecting Snipe shows the snipe view used last (the targets at first).
function WindowModel:select(id)
  if id == "snipe" then id = self.snipeView or "disenchant" end
  if not self.known[id] then return false end
  self.view = id
  if SNIPE[id] then self.snipeView = id end
  return true
end

-- Whether a view is one of Snipe's tabs.
function WindowModel.isSnipe(id)
  return SNIPE[id] == true
end

-- The sidebar entry that shows as selected for the view.
function WindowModel:entry()
  return SNIPE[self.view] and "snipe" or self.view
end

function WindowModel:auctionOpened()
  self.mode = "better"
end

function WindowModel:auctionClosed()
  self.mode = "closed"
end

function WindowModel:toggle()
  if self.mode == "better" then
    self.mode = "blizzard"
  elseif self.mode == "blizzard" then
    self.mode = "better"
  end
end

ns.WindowModel = WindowModel
return WindowModel
