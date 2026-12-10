local helper = require("spec.helper")

describe("RecipeReader (#424)", function()
  local SALVAGER, WAND, ENCHANT = 1001, 1003, 1005

  local function fakeEnv()
    local env = { linked = false, server = 5000, timers = {} }
    env.recipes = {
      [SALVAGER] = { info = { recipeID = SALVAGER, name = "Arcane Salvager", learned = false },
        schematic = { recipeID = SALVAGER, outputItemID = 279985, quantityMin = 1, quantityMax = 1,
          reagentSlotSchematics = {
            { reagentType = 1, quantityRequired = 1, reagents = { { itemID = 279900 } } },
            { reagentType = 1, quantityRequired = 2, reagents = { { itemID = 279901 } } },
            -- An optional (modifying) reagent is not part of the cost.
            { reagentType = 0, quantityRequired = 1, reagents = { { itemID = 5 } } },
          } } },
      [WAND] = { info = { recipeID = WAND, name = "Dreambough Wand", learned = true },
        schematic = { recipeID = WAND, outputItemID = 249234, quantityMin = 2, quantityMax = 3,
          reagentSlotSchematics = { { reagentType = 1, quantityRequired = 2, reagents = { { itemID = 279900 } } } } } },
      -- An enchant on gear makes no item.
      [ENCHANT] = { info = { recipeID = ENCHANT, name = "Enchant Bracer - Stamina", learned = true },
        schematic = { recipeID = ENCHANT, quantityMin = 0, quantityMax = 0,
          reagentSlotSchematics = { { reagentType = 1, quantityRequired = 1, reagents = { { itemID = 10940 } } } } } },
    }
    env.ids = { SALVAGER, WAND, ENCHANT }
    env.C_TradeSkillUI = {
      GetAllRecipeIDs = function() return env.ids end,
      GetRecipeInfo = function(id) return env.recipes[id] and env.recipes[id].info end,
      GetRecipeSchematic = function(id) return env.recipes[id] and env.recipes[id].schematic end,
      GetBaseProfessionInfo = function() return { professionID = 333, professionName = "Enchanting" } end,
      IsTradeSkillLinked = function() return env.linked end,
      IsTradeSkillGuild = function() return false end,
      IsNPCCrafting = function() return false end,
    }
    env.UnitName = function() return "Alt" end
    env.UnitGUID = function() return "Player-6841-0A1B2C3D" end
    env.GetServerTime = function() return env.server end
    env.C_Timer = { After = function(_, fn) env.timers[#env.timers + 1] = fn end }
    env.CreateFrame = function()
      local frame = { events = {} }
      function frame:RegisterEvent(e) self.events[e] = true end
      function frame:SetScript(_, fn) self.onEvent = fn end
      env.frame = frame
      return frame
    end
    return env
  end

  local function load()
    local ns = helper.load("BetterAH/Core/Crafting.lua")
    helper.load("BetterAH/Game/CharacterTracker.lua", ns)
    helper.load("BetterAH/Game/RecipeReader.lua", ns)
    ns.recipes = ns.Crafting.new({})
    return ns
  end

  it("reads every recipe that makes an item, learned or not, with its basic reagents", function()
    local ns, env = load(), fakeEnv()
    local profession, recipes = ns.RecipeReader.read(env)
    assert.equal("Enchanting", profession)
    assert.equal(2, #recipes)
    assert.same({ id = SALVAGER, name = "Arcane Salvager", learned = false, item = 279985, made = 1,
      reagents = { { item = 279900, n = 1 }, { item = 279901, n = 2 } } }, recipes[1])
    assert.equal(2.5, recipes[2].made)
  end)

  it("reads nothing from another player's linked profession", function()
    local ns, env = load(), fakeEnv()
    env.linked = true
    local profession, why = ns.RecipeReader.read(env)
    assert.is_nil(profession)
    assert.equal("not yours", why)
  end)

  it("skips a recipe with no schematic (unlearned recipes may give none)", function()
    local ns, env = load(), fakeEnv()
    env.recipes[SALVAGER].schematic = nil
    local _, recipes = ns.RecipeReader.read(env)
    assert.equal(1, #recipes)
    assert.equal("Dreambough Wand", recipes[1].name)
  end)

  it("skips a recipe with a basic reagent it can't read, and enchants that name a scroll", function()
    local ns, env = load(), fakeEnv()
    env.recipes[SALVAGER].schematic.reagentSlotSchematics[2].reagents = {}
    env.recipes[WAND].schematic.recipeType = 3
    local _, recipes = ns.RecipeReader.read(env)
    assert.same({}, recipes)
  end)

  it("waits while the profession list is still loading", function()
    local ns, env = load(), fakeEnv()
    env.C_TradeSkillUI.IsTradeSkillReady = function() return false end
    assert.same({ nil, "not ready" }, { ns.RecipeReader.read(env) })
    env.C_TradeSkillUI.IsTradeSkillReady = function() return true end
    env.C_TradeSkillUI.IsDataSourceChanging = function() return true end
    assert.same({ nil, "not ready" }, { ns.RecipeReader.read(env) })
  end)

  it("stores the read on the character when the profession window shows, once per burst of updates", function()
    local ns, env = load(), fakeEnv()
    local reader = ns.RecipeReader.install(env, ns)
    assert.is_true(env.frame.events.TRADE_SKILL_SHOW)
    assert.is_true(env.frame.events.TRADE_SKILL_LIST_UPDATE)
    env.frame.onEvent(env.frame, "TRADE_SKILL_SHOW")
    env.frame.onEvent(env.frame, "TRADE_SKILL_LIST_UPDATE")
    assert.equal(1, #env.timers)
    env.timers[1]()
    local list = ns.recipes:list()
    assert.equal(2, #list)
    assert.equal("Alt-6841", list[1].char)
    assert.equal(5000, ns.recipes:seen("Alt-6841", "Enchanting"))
    env.frame.onEvent(env.frame, "TRADE_SKILL_LIST_UPDATE")
    assert.equal(2, #env.timers)
    assert.truthy(reader)
  end)

  it("lists the trade skill calls the client lacks, for /bah selftest", function()
    local ns, env = load(), fakeEnv()
    assert.same({}, ns.RecipeReader.missing(env))
    env.C_TradeSkillUI.GetRecipeSchematic = nil
    assert.same({ "C_TradeSkillUI.GetRecipeSchematic" }, ns.RecipeReader.missing(env))
  end)
end)
