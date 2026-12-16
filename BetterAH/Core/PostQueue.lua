-- Post queue (glossary): the items in your bags that are ready to be posted right now. Pure: the Post
-- view hands in what the bags hold and what each item's search found, and gets rows back.
--
-- Each row is one item with a state:
--   "checking"  its listings are being looked up
--   "ready"     it will post (plan is a Posting "post" plan)
--   "skipped"   it stays in your bags (plan.reason says why, or skipped = "you" when you skipped it, or
--               "kept" when the player already has its Post at most limit listed, or "waiting" while the
--               owned auctions list that limit counts against hasn't come yet)
--   "failed"    the lookup failed (reason says why)
local _, ns = ...
ns = ns or {}

local PostQueue = {}
PostQueue.__index = PostQueue

-- opts: { settings = Posting.Settings, key = market key, marketValue = function(item) -> copper or nil,
--         step = price step (1 or 100),
--         matFloor = function(item) -> a MatFloors.floor result for a disenchant material, or nil,
--         paid = function(entry) -> what the player paid per unit for the entry's units and where from
--           ("bought" or "snipe"), or nil (#547),
--         ownAuctions = function(entry) -> the player's auctions of the entry's item, { unit, quantity }
--           each, or nil (#132: Post matches the player's own cheapest auction instead of undercutting it),
--         listed = function(entry) -> units of the entry's item the player has listed right now (active
--           auctions, any price); false while the owned list hasn't come yet, nil when the client can't
--           read it at all (#364),
--         now = function() -> seconds, for how long a post the owned list doesn't show yet counts }
function PostQueue.new(opts)
  return setmetatable({
    settings = opts.settings, key = opts.key, marketValue = opts.marketValue or function() return nil end,
    matFloor = opts.matFloor or function() return nil end,
    paid = opts.paid or function() return nil end,
    ownAuctions = opts.ownAuctions or function() return nil end,
    listed = opts.listed or function() return nil end,
    now = opts.now or function() return 0 end,
    step = opts.step or 1, entries = {}, all = {}, found = {}, skipped = {}, posted = {}, postedAt = {}, unlisted = {},
    filter = "all",
  }, PostQueue)
end

local function shows(filter, e)
  return filter ~= "mats" or (ns.MatFloors and ns.MatFloors.material(e.item)) ~= nil
end

-- Which items the queue covers: "all" or "mats" (disenchant materials only). Rows, the next post and
-- the progress only count those. Returns the items that now need a lookup, as setEntries does.
function PostQueue:setFilter(filter)
  self.filter = filter == "mats" and "mats" or "all"
  return self:setEntries(self.all)
end

-- How many of the bags' items the filter shows, and how many there are.
function PostQueue:counts()
  local mats = 0
  for _, e in ipairs(self.all) do
    if shows("mats", e) then mats = mats + 1 end
  end
  return mats, #self.all
end

-- entries: from PostingAPI.readBags ({ item, name, have, maxStack, ... }). Listings already found for an
-- item are kept; items that left the bags drop out. Returns the items that still need a lookup,
-- including ones whose lookup failed (so they are tried again).
function PostQueue:setEntries(entries)
  self.all = entries or {}
  self.entries = {}
  local need = {}
  for _, e in ipairs(self.all) do
    if shows(self.filter, e) then
      self.entries[#self.entries + 1] = e
      local found = self.found[e.item]
      if not found or found.failed then need[#need + 1] = e end
    end
  end
  -- What was found stays for the visit even when a bag read misses an item for a moment (#82): a post
  -- forgets its item's listings itself.
  return need
end

-- Forget every item's listings (Refresh, #378): the next setEntries looks them all up again.
function PostQueue:forgetAll()
  self.found = {}
end

-- What an item's lookup found: listings, or nil and the reason it failed.
function PostQueue:setListings(item, listings, reason)
  self.found[item] = listings and { listings = listings } or { failed = reason or "lookup failed" }
end

-- Forget an item's listings, so the next setEntries looks it up again (after posting it, for example).
function PostQueue:forget(item)
  self.found[item] = nil
end

-- How long a post the owned list doesn't show yet keeps counting toward the limit, at most (#364): a sale
-- read in the same list can hide it, and it is better to hold the limit than to post over it.
PostQueue.UNLISTED_TTL = 60

-- Units of an item the player has listed by the owned list, or nil when it can't say yet.
function PostQueue:listedNow(item)
  -- The item may have left the bags with its last post.
  local e = self:entry(item) or { item = item, itemID = tonumber(item:match("^i:(%d+)")) }
  local units = self.listed(e)
  return type(units) == "number" and units or nil
end

-- Record that units of an item were posted this visit (negative to take back a post the auction house
-- refused). They count toward the item's Post at most limit until the owned auctions list shows them.
-- price: the unit price they went up at, so pricing knows they are the player's until the owned
-- auctions list has them (#132).
function PostQueue:sent(item, units, price)
  units = tonumber(units) or 0
  self.posted[item] = math.max(0, (self.posted[item] or 0) + units)
  local u = self.unlisted[item]
  if units > 0 then
    -- base: what the owned list said before these posts, so a later list shows them once it has grown by
    -- as many units, whatever other answers arrive in between.
    u = u or { units = 0, base = self:listedNow(item) }
    u.units, u.at = u.units + units, self.now()
    self.unlisted[item] = u
  elseif u then
    u.units = u.units + units
    if u.units <= 0 then self.unlisted[item] = nil end
  end
  price = tonumber(price)
  if price and price > 0 then
    local at = self.postedAt[item] or {}
    self.postedAt[item] = at
    at[price] = math.max(0, (at[price] or 0) + units)
  end
end

-- The owned auctions list was read again: it now holds what this visit posted (for pricing, #132). For
-- the limit, a post stops counting on its own once the list has grown by its units (an answer to an
-- older query may not hold it yet), or after UNLISTED_TTL.
function PostQueue:ownedRefreshed()
  self.postedAt = {}
  local now = self.now()
  for item, u in pairs(self.unlisted) do
    local listed = self:listedNow(item)
    if not u.base or (listed and listed - u.base >= u.units) or now - (u.at or now) > PostQueue.UNLISTED_TTL then
      self.unlisted[item] = nil
    end
  end
end

-- Units of an entry's item that count toward its Post at most limit (#364): what the player has listed
-- right now plus posts the owned list doesn't show yet, so units that sell, expire or are cancelled make
-- room again. false while the owned list hasn't come yet; the units posted this visit when the client
-- can't read it at all.
function PostQueue:onAuction(e)
  local listed = self.listed(e)
  if listed == false then return false end
  listed = tonumber(listed)
  if not listed then return self.posted[e.item] or 0 end
  local u = self.unlisted[e.item]
  -- Past UNLISTED_TTL a post stops counting even without a new list, so the room comes back (#364).
  local held = u and self.now() - (u.at or 0) <= PostQueue.UNLISTED_TTL and u.units or 0
  return math.max(0, listed) + held
end

-- The player's auctions of an entry's item for pricing: the owned list's, plus units posted this visit
-- that it may not hold yet.
function PostQueue:own(e)
  local list = self.ownAuctions(e)
  local at = self.postedAt[e.item]
  if not (list or at) then return nil end
  local out = {}
  for _, a in ipairs(list or {}) do out[#out + 1] = a end
  for price, units in pairs(at or {}) do
    if units > 0 then out[#out + 1] = { unit = price, quantity = units } end
  end
  return out
end

-- Leave an item in the bags for this visit to the auction house.
function PostQueue:skip(item)
  self.skipped[item] = true
end

-- The counts of the entry's bag stacks, in bag order, or nil when readBags didn't list them.
local function stacks(e)
  local out = {}
  for _, slot in ipairs(e.slots or {}) do
    if slot.count and slot.count > 0 then out[#out + 1] = slot.count end
  end
  return #out > 0 and out or nil
end

function PostQueue:row(e)
  local row = { item = e.item, name = e.name, have = e.have, entry = e }
  local found = self.found[e.item]
  if not found then
    row.state = "checking"
    return row
  end
  if found.failed then
    row.state, row.reason = "failed", found.failed
    return row
  end
  local settings = self.settings
  local own = settings and settings:floor(self.key, e.item)
  row.own = own
  row.matFloor = self.matFloor(e.item)
  row.paid, row.paidFrom = self.paid(e)
  local profile = settings and settings:profile(e.item)
  local onAuction = self:onAuction(e)
  local waiting = onAuction == false and ns.Posting.limit(profile and profile.limit) ~= nil
  row.plan = ns.Posting.plan({
    have = e.have, listings = found.listings, marketValue = self.marketValue(e.item),
    floor = own, ruleFloor = row.matFloor and row.matFloor.floor, profile = profile,
    costFloor = ns.Posting.breakEven(row.paid),
    commodity = e.commodity, stacks = stacks(e), maxStack = e.maxStack, posted = onAuction or 0,
    step = self.step, defaultDuration = settings and settings:defaultDuration(), own = self:own(e),
  })
  row.swap = self:swap(e, row.plan)
  if self.skipped[e.item] then
    row.state, row.skipped = "skipped", "you"
  elseif waiting and row.plan.action == "post" then
    -- Until the owned list says what is listed, a limited item could go over its limit (#364).
    row.state, row.skipped = "skipped", "waiting"
  elseif row.plan.reason == "limit" then
    row.state, row.skipped = "skipped", "kept"
  elseif row.plan.action == "post" then
    row.state = "ready"
  else
    row.state = "skipped"
  end
  return row
end

-- The entry of an item in the bags, or nil.
function PostQueue:entry(item)
  for _, e in ipairs(self.all) do
    if e.item == item then return e end
  end
  return nil
end

-- The other forms of the essences the queue shows that aren't in the bags and still need a lookup
-- (#234): not looked up yet, or the lookup failed, and only for an essence with enough to convert. An
-- other form in the bags is looked up as itself. Its listings stay for the visit, like a bag item's.
function PostQueue:counterparts()
  local out, seen = {}, {}
  if not ns.EssenceSwap then return out end
  for _, e in ipairs(self.entries) do
    local other, direction = ns.EssenceSwap.counterpart(e.item)
    local found = other and self.found[other]
    -- Only when there is something to convert: two lessers make no greater.
    local enough = other and ns.EssenceSwap.converted(direction, e.have) > 0
    if enough and not seen[other] and not self:entry(other) and (not found or found.failed) then
      seen[other] = true
      out[#out + 1] = other
    end
  end
  return out
end

-- Posting an essence as is against converting it to its other form (#234): an EssenceSwap.compare
-- result, or nil. The other form is priced as Post would post it, from its own lookup: the units
-- converting gives, its floor, and the player's own auctions of it.
function PostQueue:swap(e, plan)
  if not (ns.EssenceSwap and plan and plan.price) then return nil end
  local other, direction = ns.EssenceSwap.counterpart(e.item)
  local found = other and self.found[other]
  if not (found and found.listings) then return nil end
  local units = ns.EssenceSwap.converted(direction, e.have)
  if units <= 0 then return nil end
  local otherEntry = self:entry(other)
    or { item = other, itemID = tonumber(other:match("%d+")), commodity = true }
  local own = self.settings and self.settings:floor(self.key, other)
  local mf = self.matFloor(other)
  -- What was paid carries over (#547): three lesser cost what one greater did.
  local paid = self.paid(e)
  if paid then paid = direction == "split" and paid / ns.EssenceSwap.RATIO or paid * ns.EssenceSwap.RATIO end
  local otherPlan = ns.Posting.plan({
    have = units, listings = found.listings, marketValue = self.marketValue(other), floor = own,
    ruleFloor = mf and mf.floor, costFloor = ns.Posting.breakEven(paid), commodity = true, step = self.step,
    defaultDuration = self.settings and self.settings:defaultDuration(), own = self:own(otherEntry),
  })
  return ns.EssenceSwap.compare({ item = e.item, have = e.have, price = plan.price,
    otherPrice = otherPlan.price, otherPosts = otherPlan.action == "post", otherReason = otherPlan.reason })
end

-- Every item, in bag order (sorted by name), as rows.
function PostQueue:rows()
  local out = {}
  for _, e in ipairs(self.entries) do out[#out + 1] = self:row(e) end
  return out
end

-- The row the Post button posts next: the first ready one, or nil.
function PostQueue:nextPost()
  for _, e in ipairs(self.entries) do
    local row = self:row(e)
    if row.state == "ready" then return row end
  end
  return nil
end

-- How many items are still being looked up, and how many there are.
function PostQueue:progress()
  local checking = 0
  for _, e in ipairs(self.entries) do
    local found = self.found[e.item]
    if not found then checking = checking + 1 end
  end
  return #self.entries - checking, #self.entries
end

ns.PostQueue = PostQueue
return PostQueue
