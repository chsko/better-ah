local helper = require("spec.helper")

-- A fake frame clock: timers queued with After(0) run on the next "frame"; debugprofilestop gives ms.
local function clock()
  local env = { ms = 0, queued = {}, frames = 0 }
  env.debugprofilestop = function() return env.ms end
  env.C_Timer = { After = function(_, fn) env.queued[#env.queued + 1] = fn end }
  env.nextFrame = function()
    local q = env.queued
    env.queued = {}
    env.frames = env.frames + 1
    for _, fn in ipairs(q) do fn() end
    return #q > 0
  end
  env.runAll = function() while env.nextFrame() do end end
  return env
end

describe("Slices (#549)", function()
  local Slices
  before_each(function() Slices = helper.load("BetterAH/Core/Slices.lua").Slices end)

  it("does work in the first call's frame until the budget is spent, then goes on next frame", function()
    local env, calls, done = clock(), 0, false
    Slices.run(env, function()
      calls = calls + 1
      env.ms = env.ms + 3 -- each slice takes 3 ms
      return calls == 10
    end, function() done = true end, { budget = 8 })
    assert.equal(3, calls, "3 ms + 3 ms + 3 ms passes the 8 ms budget")
    assert.is_false(done)
    env.nextFrame()
    assert.equal(6, calls)
    env.runAll()
    assert.equal(10, calls)
    assert.is_true(done)
  end)

  it("always does at least one slice a frame, however slow", function()
    local env, calls = clock(), 0
    Slices.run(env, function()
      calls = calls + 1
      env.ms = env.ms + 50
      return calls == 3
    end, function() end, { budget = 8 })
    assert.equal(1, calls)
    env.nextFrame()
    assert.equal(2, calls)
  end)

  it("calls onDone once, in the frame the last slice ran", function()
    local env, done = clock(), 0
    Slices.run(env, function() return true end, function() done = done + 1 end)
    assert.equal(1, done)
    env.runAll()
    assert.equal(1, done)
  end)

  it("stops for good when cancelled", function()
    local env, calls, done = clock(), 0, false
    local job = Slices.run(env, function()
      calls = calls + 1
      env.ms = env.ms + 100
      return false
    end, function() done = true end)
    job:cancel()
    env.runAll()
    assert.equal(1, calls)
    assert.is_false(done)
  end)

  it("does a fixed number of slices a frame without debugprofilestop", function()
    local env, calls = clock(), 0
    env.debugprofilestop = nil
    Slices.run(env, function()
      calls = calls + 1
      return calls == 5
    end, function() end, { perFrame = 2 })
    assert.equal(2, calls)
    env.nextFrame()
    assert.equal(4, calls)
  end)

  it("runs everything at once without C_Timer", function()
    local calls, done = 0, false
    Slices.run({}, function()
      calls = calls + 1
      return calls == 4
    end, function() done = true end)
    assert.equal(4, calls)
    assert.is_true(done)
  end)

  it("starts on the next frame when asked to", function()
    local env, calls = clock(), 0
    Slices.run(env, function()
      calls = calls + 1
      return true
    end, function() end, { later = true })
    assert.equal(0, calls)
    env.nextFrame()
    assert.equal(1, calls)
  end)

  it("ends the job and calls onError when a slice throws (#553)", function()
    local env, calls, done, failed = clock(), 0, false, nil
    local job = Slices.run(env, function()
      calls = calls + 1
      if calls == 2 then error("broken", 0) end
      return false
    end, function() done = true end, { onError = function(message) failed = message end, perFrame = 1 })
    env.debugprofilestop = nil
    env.runAll()
    assert.equal("broken", failed)
    assert.equal(2, calls)
    assert.is_false(done)
    assert.is_true(job.cancelled)
  end)

  it("raises a slice's error without onError", function()
    local env = clock()
    assert.has_error(function() Slices.run(env, function() error("broken", 0) end) end, "broken")
  end)

  it("sends an error in onDone to onError too (#553)", function()
    local env, failed = clock(), nil
    Slices.run(env, function() return true end, function() error("late", 0) end,
      { onError = function(message) failed = message end })
    assert.equal("late", failed)
  end)
end)
