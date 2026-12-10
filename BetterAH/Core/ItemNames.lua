local _, ns = ...

-- Finds any Forever item by its name (#454, spec #452), from the item name list the companion app
-- syncs (ItemNames.lua, ns.ItemNamesData: { version = 1, chunks = { function(t) t[id] = name ... end } }).
-- No WoW API: the data is passed in. The first lookup builds a lowercase index and keeps it on the data
-- table (dropping the chunks, which are then no longer needed).
local ItemNames = {}
ItemNames.VERSION = 1

-- { [lowercase name] = { id, name } } for the data, built once; nil without usable data.
function ItemNames.index(data)
  if type(data) ~= "table" or data.version ~= ItemNames.VERSION then return nil end
  if data.index then return data.index end
  local names = {}
  for _, chunk in ipairs(type(data.chunks) == "table" and data.chunks or {}) do
    if type(chunk) == "function" then pcall(chunk, names) end
  end
  local index = {}
  for id, name in pairs(names) do
    if type(name) == "string" and type(id) == "number" then
      local key = name:lower()
      local had = index[key]
      -- Several items of one name: the lowest ID wins.
      if not had or id < had[1] then index[key] = { id, name } end
    end
  end
  data.index, data.chunks = index, nil
  return index
end

-- The item ID and name of the item called `name` (case ignored, outer spaces trimmed), or nil.
function ItemNames.find(data, name)
  local wanted = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  if wanted == "" then return nil end
  local index = ItemNames.index(data)
  local hit = index and index[wanted]
  if hit then return hit[1], hit[2] end
  return nil
end

ns.ItemNames = ItemNames
