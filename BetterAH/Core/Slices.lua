-- Slices: spreads long work over frames, so the game never stops drawing (#549). work() does one
-- small slice and returns true when everything is done. Each frame runs slices until BUDGET
-- milliseconds have passed (debugprofilestop), at least one, then waits for the next frame
-- (C_Timer.After(0)). A full scan's 350k listings read in one frame froze the game for seconds.
local _, ns = ...
ns = ns or {}

local Slices = {}

-- Milliseconds of work per frame: at 60 fps a frame is 16 ms, so the game keeps a usable frame rate.
Slices.BUDGET = 8
-- Slices per frame where debugprofilestop is missing.
Slices.PER_FRAME = 4

local Job = {}
Job.__index = Job

function Job:cancel()
  self.cancelled = true
end

-- env: the game's globals (C_Timer, debugprofilestop). onDone() runs once, right after the last slice.
-- opts.budget (ms) and opts.perFrame override the defaults; opts.later starts on the next frame, for
-- work that follows other work in the same frame. Returns a job with :cancel() and
-- frames, the number of frames it has run in. An error in work() or onDone ends the job (#553): opts.onError(message)
-- is called instead of onDone, so whoever waits for it isn't left waiting. Without opts.onError the
-- error is raised as before.
function Slices.run(env, work, onDone, opts)
  local job = setmetatable({}, Job)
  local timer = env.C_Timer
  local now = env.debugprofilestop
  local budget = opts and opts.budget or Slices.BUDGET
  local perFrame = opts and opts.perFrame or Slices.PER_FRAME
  job.frames = 0
  local function frame()
    if job.cancelled then return end
    job.frames = job.frames + 1
    local started, count = now and now(), 0
    repeat
      count = count + 1
      local ok, finished = pcall(work)
      if not ok then
        job.cancelled, job.error = true, finished
        if opts and opts.onError then return opts.onError(tostring(finished)) end
        error(finished, 0)
      end
      if finished then
        job.done = true
        if onDone then
          -- onDone's own error goes to onError too: whoever waits mustn't be left waiting.
          local doneOk, err = pcall(onDone)
          if not doneOk then
            job.error = err
            if opts and opts.onError then return opts.onError(tostring(err)) end
            error(err, 0)
          end
        end
        return
      end
      if job.cancelled then return end
      local spent
      if now then spent = now() - started >= budget else spent = count >= perFrame end
    until spent and timer and timer.After
    timer.After(0, frame)
  end
  if opts and opts.later and timer and timer.After then timer.After(0, frame) else frame() end
  return job
end

ns.Slices = Slices
return Slices
