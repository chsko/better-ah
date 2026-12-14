-- Outlook (spec #467, #468): one rule for what an item sells for now and what that makes, read by every
-- screen that shows profit (tooltip, Investments, and the others as their tickets move over). Pure: the
-- caller passes the item's current listing (PriceDB:current), market value and the time. Specs in
-- spec/outlook_spec.lua.
--
-- Profit now (Christian, 2026-12-14): post 1c under the cheapest listing of a scan or lookup under an hour
-- old, take the auction house's cut, less what the units cost. Without such a listing, market value stands
-- in and the result is marked est. When the player's own auction is the cheapest (own, known only while the
-- auction house is open), it is matched instead of undercut, as Post does (#132). Without own, a scan can't
-- tell whose the cheapest listing is, so it may be undercut by 1c.
local _, ns = ...
ns = ns or {}

local Outlook = {}

Outlook.AH_CUT = 0.05 -- the auction house's cut of a sale, for the whole addon
Outlook.FRESH = 3600 -- seconds a scan's cheapest listing counts as now

-- What a sale of copper brings after the cut, rounded down to whole copper.
function Outlook.afterCut(copper)
  return math.floor((tonumber(copper) or 0) * (1 - Outlook.AH_CUT))
end

local function positive(v)
  v = tonumber(v)
  if v and v > 0 and v == v and v ~= math.huge then return v end
  return nil
end

-- The price to sell one unit at now, and whether it is estimated: 1c under the cheapest listing of a scan
-- under FRESH seconds old (current = { listed, lowest, seen }), or the player's own cheapest unit price when
-- that is at or under it (own, or nil when unknown); else market value (est = true). nil when neither is known.
function Outlook.sellPrice(current, value, now, own)
  local c = type(current) == "table" and current or nil
  local lowest = c and c.listed and positive(c.lowest)
  local seen = c and tonumber(c.seen)
  if lowest and seen and tonumber(now) and now - seen < Outlook.FRESH then
    own = positive(own)
    if own and own <= lowest then return math.floor(own), false end
    return math.max(1, math.floor(lowest) - 1), false
  end
  value = positive(value)
  if value then return value, true end
  return nil
end

-- Profit now on units that cost cost each: selling them now (sellPrice) after the cut, less their cost.
-- own as for sellPrice. Returns profit (copper) and est, or nil without a cost or a price.
function Outlook.profitNow(current, value, now, cost, units, own)
  cost = tonumber(cost)
  if not cost then return nil end
  units = math.max(0, math.floor(tonumber(units) or 1))
  local each, est = Outlook.sellPrice(current, value, now, own)
  if not each then return nil end
  return Outlook.afterCut(each * units) - math.floor(cost * units + 0.5), est
end

ns.Outlook = Outlook
return Outlook
