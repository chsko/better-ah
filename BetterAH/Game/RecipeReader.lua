-- Recipe reader (#424): when the player opens a profession window, reads every recipe in it (learned or not)
-- and stores them on the character in addon.recipes (Core/Crafting.lua). Thin on purpose.
--
-- Forever has the modern C_TradeSkillUI (api.json 70790), not GetTradeSkillInfo/GetCraftInfo:
--   GetAllRecipeIDs() -> recipe IDs of the open profession, GetRecipeInfo(id) -> { name, learned, ... },
--   GetRecipeSchematic(id, false) -> { outputItemID, quantityMin, quantityMax, reagentSlotSchematics =
--   { { reagentType, quantityRequired, reagents = { { itemID } } } } }, GetBaseProfessionInfo() ->
--   { professionName }. Whether unlearned recipes come with a schematic on Forever is not checked in game yet:
-- a recipe without one is skipped. Reads go to the debug log (/bah debug on).
local _, ns = ...
ns = ns or {}

local RecipeReader = {}
RecipeReader.__index = RecipeReader

-- Enum.CraftingReagentType.Basic: the reagents every craft needs (optional and finishing ones are left out).
RecipeReader.BASIC = 1
-- Enum.TradeskillRecipeType.Item: recipes that make an item (not enchants, salvage or recrafts).
RecipeReader.ITEM = 1
-- Seconds to wait after the first event of a burst before reading: the list fires many updates.
RecipeReader.DELAY = 0.5

local function try(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b = pcall(fn, ...)
  if ok then return a, b end
  return nil
end

local function log(text, ...)
  if ns.debugLog then ns.debugLog:add("crafting", text, ...) end
end

local function enum(env, name, key, default)
  local e = type(env.Enum) == "table" and env.Enum[name]
  return type(e) == "table" and tonumber(e[key]) or default
end

-- One recipe as Crafting stores it, or nil when it makes no item, its schematic isn't there or one of its
-- basic reagents can't be read (a recipe missing a reagent would look cheaper than it is).
local function recipeOf(api, id, basicType, itemType)
  local info = try(api.GetRecipeInfo, id)
  local s = try(api.GetRecipeSchematic, id, false)
  if type(info) ~= "table" or type(s) ~= "table" then return nil end
  local item = tonumber(s.outputItemID)
  if not item or item <= 0 then return nil end
  if s.recipeType ~= nil and tonumber(s.recipeType) ~= itemType then return nil end
  local reagents = {}
  for _, slot in ipairs(type(s.reagentSlotSchematics) == "table" and s.reagentSlotSchematics or {}) do
    local kind = tonumber(slot.reagentType)
    local first = type(slot.reagents) == "table" and slot.reagents[1]
    local reagent = type(first) == "table" and tonumber(first.itemID)
    local n = tonumber(slot.quantityRequired)
    if kind == nil or kind == basicType then
      if not (reagent and n and n > 0) then return nil end
      reagents[#reagents + 1] = { item = reagent, n = n }
    end
  end
  if #reagents == 0 then return nil end
  local min, max = tonumber(s.quantityMin) or 1, tonumber(s.quantityMax) or 1
  if min < 1 then min = 1 end
  if max < min then max = min end
  return { id = tonumber(id), name = info.name or s.name, learned = info.learned ~= false, item = item,
    made = (min + max) / 2, reagents = reagents }
end

-- The open profession's name and recipes, or nil and why not.
function RecipeReader.read(env)
  local api = env.C_TradeSkillUI
  if type(api) ~= "table" then return nil, "no C_TradeSkillUI" end
  if try(api.IsTradeSkillLinked) or try(api.IsTradeSkillGuild) or try(api.IsNPCCrafting) then
    return nil, "not yours"
  end
  -- While the list loads it can be partial; a later TRADE_SKILL_LIST_UPDATE reads it again.
  if type(api.IsTradeSkillReady) == "function" and not try(api.IsTradeSkillReady) then return nil, "not ready" end
  if try(api.IsDataSourceChanging) then return nil, "not ready" end
  local prof = try(api.GetBaseProfessionInfo)
  local name = type(prof) == "table" and prof.professionName
  if type(name) ~= "string" or name == "" then return nil, "no profession" end
  local ids = try(api.GetAllRecipeIDs)
  local out = {}
  local basicType = enum(env, "CraftingReagentType", "Basic", RecipeReader.BASIC)
  local itemType = enum(env, "TradeskillRecipeType", "Item", RecipeReader.ITEM)
  for _, id in ipairs(type(ids) == "table" and ids or {}) do
    out[#out + 1] = recipeOf(api, id, basicType, itemType)
  end
  return name, out, type(ids) == "table" and #ids or 0
end

function RecipeReader.new(env, addon)
  return setmetatable({ env = env, addon = addon }, RecipeReader)
end

-- Reads the open profession now and stores it on the character.
function RecipeReader:store()
  self.pending = false
  local env, addon = self.env, self.addon
  local name, recipes, total = RecipeReader.read(env)
  if not name then
    log("profession not read: %s", tostring(recipes))
    return false
  end
  local tracker = addon.CharacterTracker
  local char = tracker and tracker.characterKey and tracker.characterKey(env)
  local book = addon.recipes
  if not (char and book) then return false end
  local stored = book:setProfession(char, name, recipes, try(env.GetServerTime) or 0)
  log("%s: %d of %d recipes make an item and have reagents", name, #recipes, total or 0)
  if stored and self.onChange then pcall(self.onChange) end
  return stored
end

function RecipeReader:onEvent()
  if self.pending then return end
  self.pending = true
  local timer = self.env.C_Timer
  if timer and type(timer.After) == "function" then
    timer.After(RecipeReader.DELAY, function() self:store() end)
  else
    self:store()
  end
end

RecipeReader.EVENTS = { "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE" }

-- The calls this file uses, for /bah selftest.
RecipeReader.CALLS = { "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeInfo",
  "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.GetBaseProfessionInfo",
  "C_TradeSkillUI.IsTradeSkillLinked", "C_TradeSkillUI.IsTradeSkillGuild", "C_TradeSkillUI.IsNPCCrafting" }

function RecipeReader.missing(env)
  local out = {}
  for _, name in ipairs(RecipeReader.CALLS) do
    local space, fn = name:match("^(.-)%.(.+)$")
    local v = type(env[space]) == "table" and env[space][fn]
    if type(v) ~= "function" then out[#out + 1] = name end
  end
  return out
end

function RecipeReader.install(env, addon)
  local reader = RecipeReader.new(env, addon)
  local events = env.CreateFrame("Frame")
  for _, event in ipairs(RecipeReader.EVENTS) do pcall(events.RegisterEvent, events, event) end
  events:SetScript("OnEvent", function() reader:onEvent() end)
  addon.recipeReader = reader
  if addon.Probes then
    addon.Probes.suite():add("Recipe reader", function()
      local missing = RecipeReader.missing(env)
      if #missing == 0 then return "pass", "every trade skill call it uses is there" end
      return "info", "missing: " .. table.concat(missing, ", ")
    end)
  end
  return reader
end

ns.RecipeReader = RecipeReader
if CreateFrame then RecipeReader.install(_G, ns) end
return RecipeReader
