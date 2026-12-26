-- Grand Navigator core: namespace, job runner, positions, saved data, log.
-- Frame of every coordinate in this addon: the game's world frame (x north, y west), yards, as C_Map.GetWorldPosFromMapPos gives.

GrandNavigator = GrandNavigator or {}
local GN = GrandNavigator
local L = GN.L
GN.version = "1.2.0"
GN.API_VERSION = 1
GN.Mesh, GN.Anchors, GN.Floor, GN.Search, GN.Audit, GN.Overlay = {}, {}, {}, {}, {}, {}

local sqrt, floor, min, max = math.sqrt, math.floor, math.min, math.max
local clock = debugprofilestop or function() return (GetTime and GetTime() or os.clock()) * 1000 end
GN.clock = clock

-- The client's own globals (UnitClass, C_QuestLog, MenuUtil, DEFAULT_CHAT_FRAME...) are read through GN.Global and never assigned to. A global that an add-on
-- writes is tainted for the rest of the session even when the old value is put back, and the client's secure code (nameplates, health bars, the gamepad
-- interact target) that reads it afterwards runs tainted and fails. The automatic tests stand in for a client function by putting it in GN.fakes: a value
-- replaces the client's, false makes the name absent. Nothing in the client's tables is touched.
GN.fakes = {}
function GN.Global(name)
  local f = GN.fakes[name]
  if f ~= nil then
    if f == false then return nil end
    return f
  end
  return _G[name]
end

-- Whether routine chat messages are silenced (saved as opts.silent = true). Explicit interactive replies use GN.Say.
function GN.SilentOn()
  local db = GrandNavigatorDB
  return type(db) == "table" and type(db.opts) == "table" and db.opts.silent == true
end
function GN.SetSilent(on)
  local o = GN.DB().opts
  if on == true then o.silent = true else o.silent = nil end
  return GN.SilentOn()
end

-- Always writes a line to chat (used for explicit user queries such as /gn help, /gn status, /gn silent). fmt is given in English and translated here (GN.L);
-- words put in through the arguments are translated by the caller.
function GN.Say(fmt, ...)
  fmt = L[fmt]
  local text = select("#", ...) > 0 and format(fmt, ...) or fmt
  if GN.Debug and GN.Debug.on then GN.Debug.Add("print", (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))) end
  local chat = GN.Global("DEFAULT_CHAT_FRAME")
  if chat then chat:AddMessage("|cff66ccffGN:|r " .. text) else print("GN: " .. text) end
end

-- Routine addon chat message; suppressed when Silent Mode is on (still recorded when /gn debug is active). fmt is translated here, as in GN.Say.
function GN.Print(fmt, ...)
  fmt = L[fmt]
  local text = select("#", ...) > 0 and format(fmt, ...) or fmt
  if GN.Debug and GN.Debug.on then GN.Debug.Add("print", (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))) end
  if GN.SilentOn() then return end
  local chat = GN.Global("DEFAULT_CHAT_FRAME")
  if chat then chat:AddMessage("|cff66ccffGN:|r " .. text) else print("GN: " .. text) end
end

-- Writes one diagnostic line to chat, tagged, only while debug is on (`/gn debug`); nothing at all otherwise. The same line twice within 2 s is dropped, so a
-- value that is read every frame does not flood the chat. Returns true when a line was written.
local traced = {}
function GN.Trace(tag, fmt, ...)
  if not (GN.Debug and GN.Debug.on) then return false end
  local ok, text = pcall(format, fmt, ...)
  if not ok then return false end
  text = "[" .. tostring(tag) .. "] " .. text
  local now = GetTime and GetTime() or 0
  if traced[text] and now - traced[text] < 2 then return false end
  traced[text] = now
  local n = 0
  for _ in pairs(traced) do n = n + 1 end
  if n > 60 then traced = { [text] = now } end
  GN.Print(text)
  return true
end

-- Saved data ------------------------------------------------------------------------------------------------------
-- GrandNavigatorDB.log    ring of the last LOG_MAX audit records (routes, floor decisions, checks)
-- GrandNavigatorDB.walks  recorded walks: name -> { map, t0, samples = { {t, x, y, facing, floorGid, known}, ... } }
-- GrandNavigatorDB.paths  hand-made paths: name -> { map, points = { {x, y, z}, ... } }
-- GrandNavigatorDB.anchors  floor anchors the player added: { map, x, y, z, r }
-- GrandNavigatorDB.opts   switches and drafts (route options, noTransport[kind], the waypoint draft)
-- GrandNavigatorDB.dest   the destination of the route in progress, so a /reload carries on with it
-- GrandNavigatorDB.taxi   flight masters the player has opened the taxi map for (recorded by Transport.Refresh)
-- GrandNavigatorDB.graveyards  learned graveyard spawn spots per map (for loose background corpse-walk pre-caching)
-- GrandNavigatorDB.debug / .diag   text of the last /debug and /diag reports
local LOG_MAX = 80
function GN.DB()
  GrandNavigatorDB = GrandNavigatorDB or {}
  local db = GrandNavigatorDB
  db.log, db.walks, db.paths, db.anchors, db.opts = db.log or {}, db.walks or {}, db.paths or {}, db.anchors or {}, db.opts or {}
  return db
end

-- Adds one audit record; the saved file is read offline to check what the engine did.
function GN.Log(kind, record)
  local db = GN.DB()
  record.kind, record.at = kind, date and date("%Y-%m-%d %H:%M:%S") or "?"
  record.v = GN.version
  db.log[#db.log + 1] = record
  while #db.log > LOG_MAX do table.remove(db.log, 1) end
  if GN.OnLog then pcall(GN.OnLog, kind, record) end
  return record
end

-- Errors ----------------------------------------------------------------------------------------------------------
-- Code that runs on its own (a per-frame driver, an event handler, the callback of a finished job) is wrapped, so that a Lua error does not stop the
-- frame, the handlers after it or the client's error window. The error goes to chat (each different one at most once a minute, with a count), to GN.errors
-- (/gn errors) and into the saved file (GrandNavigatorDB.errors, the last ten, which /gn info adds to a report), and the add-on carries on.
GN.errors = {}           -- newest last: { key, name, msg, count, first, last, at }
GN.errorCount = 0        -- every error since the add-on loaded, shown or not
local ERR_MAX, ERR_QUIET, ERR_SAVED = 20, 60, 10
local errShown = {}      -- key -> when it was last put in chat
local function errNow() return GetTime and GetTime() or 0 end

-- Reports an error that something else caught (a pcall that failed, a wrapped handler). name says what was running. Never raises.
function GN.Fail(name, err)
  local ok = pcall(function()
    local msg = tostring(err)
    msg = msg:gsub("|", "||"):gsub("%c", " ")
    if #msg > 300 then msg = msg:sub(1, 300) .. "..." end
    name = tostring(name or "?")
    local now, key = errNow(), name .. "\n" .. msg
    local rec
    for _, e in ipairs(GN.errors) do if e.key == key then rec = e break end end
    if rec then
      rec.count, rec.last = rec.count + 1, now
    else
      rec = { key = key, name = name, msg = msg, count = 1, first = now, last = now, at = date and date("%H:%M:%S") or "?" }
      GN.errors[#GN.errors + 1] = rec
      while #GN.errors > ERR_MAX do errShown[GN.errors[1].key] = nil; table.remove(GN.errors, 1) end
    end
    GN.errorCount = GN.errorCount + 1
    if not errShown[key] or now - errShown[key] >= ERR_QUIET then
      errShown[key] = now
      GN.Print("error in %s: %s%s (/gn errors lists them)", name, msg, rec.count > 1 and format(" [x%d]", rec.count) or "")
      local saved = GN.DB().errors or {}
      GN.DB().errors = saved
      saved[#saved + 1] = { at = rec.at, name = name, msg = msg, count = rec.count, v = GN.version }
      while #saved > ERR_SAVED do table.remove(saved, 1) end
    end
  end)
  return ok
end

-- fn wrapped so that an error in it is reported with GN.Fail(name, ...) and the caller gets nothing back instead of an error. Results (up to four) pass through.
function GN.Guard(name, fn)
  return function(...)
    local ok, a, b, c, d = pcall(fn, ...)
    if ok then return a, b, c, d end
    GN.Fail(name, a)
  end
end

-- Jobs ------------------------------------------------------------------------------------------------------------
-- Long work (decoding a tile, a search) runs in a coroutine and gives the frame back every BUDGET milliseconds.
-- Run(fn, done) calls done(ok, ...) with fn's results; GN.Slice() is the yield point (no-op outside a job).
-- How much of a frame the jobs take. A search that takes longer is better than a game that stutters, so the share follows what the frame costs without us.
-- With the frame guard on (the default) the jobs together take GN.JobShare() of the frame as the player's own game runs it (40%), between GN.minBudget and GN.budget
-- ms: 2.5 ms at any rate from 150 fps down (a frame that is already long still gives the job that much, or it would never finish). Every loop of a job
-- calls GN.Slice often enough that the work between two calls stays well under a millisecond, so a frame runs over the budget by little. After a hitch (a frame
-- much longer than the game and the jobs together explain) the next budgets shrink to half (never lower) and come back in about a third of a second. With the guard off the older
-- rule holds: the jobs top the frame up to GN.targetFrame ms (20 = 50 fps), or take GN.shareOfFrame of a longer frame, and are held to GN.budget all the same. The base is measured every frame from the
-- length of the frame minus what the jobs used.
GN.budget = 2.5
GN.lowBudget = 0.5        -- ms cap for speculative low-priority background jobs (GN.RunLow)
GN.minBudget = 1
GN.targetFrame = 20
GN.shareOfFrame = 0.2
GN.JOB_SHARE, GN.JOB_SHARE_MIN, GN.JOB_SHARE_MAX = 0.4, 0.05, 1   -- the share of a frame the jobs may take: default, lowest and highest the setting accepts
GN.hitchMin = 0.5         -- the lowest the budget scale falls to after hitches
GN.hitchRecover = 0.03    -- how much of the scale comes back each frame (a third of a second from half to whole at 60 fps)
GN.hitchSlack = 6         -- ms a frame must run over what the game and the jobs explain to count as a hitch
GN.hitchFloor = 0.5       -- ms: the least a job gets while the scale is cut (below GN.minBudget, so a hitch can ease off the jobs completely for a moment)
GN.strainedFrame = 33     -- ms: a game that runs slower than this (30 fps) is under strain whatever the jobs do
GN.testBudget = nil       -- ms: while the automatic tests run a test that checks results and not frame cost, the jobs may take this much of a frame (nil otherwise)
local hitchScale, hitches = 1, 0
local frameBase = 16    -- ms a frame costs without the jobs (smoothed, never below the latest frame)

-- Whether the frame guard is on (default on). Saved as opts.frameGuard = false when off. Returns true or false.
function GN.GuardOn() return GN.DB().opts.frameGuard ~= false end
-- Turns the frame guard on or off (anything but true is off); the hitch scale starts over. Returns the new state.
function GN.SetGuard(on)
  local o = GN.DB().opts
  if on == true then o.frameGuard = nil else o.frameGuard = false end
  hitchScale = 1
  return GN.GuardOn()
end
-- The share of a frame the jobs may take, as a fraction (0.4 by default, saved as opts.jobShare). Returns a number.
function GN.JobShare()
  local v = GN.DB().opts.jobShare
  if GN.GoodNumber(v) and v >= GN.JOB_SHARE_MIN and v <= GN.JOB_SHARE_MAX then return v end
  return GN.JOB_SHARE
end
-- Sets the share (a fraction, clamped to GN.JOB_SHARE_MIN..GN.JOB_SHARE_MAX; the default is stored as nothing). Returns the share now in force and, for a bad value, a reason.
function GN.SetJobShare(v)
  v = tonumber(v)
  if not GN.GoodNumber(v) then return GN.JobShare(), "not a number" end
  v = math.max(GN.JOB_SHARE_MIN, math.min(GN.JOB_SHARE_MAX, v))
  if math.abs(v - GN.JOB_SHARE) < 1e-9 then GN.DB().opts.jobShare = nil else GN.DB().opts.jobShare = v end
  return GN.JobShare()
end
-- The milliseconds the jobs may use in a frame, given what the frame costs without them (`base`). Returns a number of milliseconds.
function GN.FrameBudget(base)
  base = base or 0
  local b
  if GN.GuardOn() then
    b = GN.JobShare() * base
  else
    -- top the frame up to the target; on a slow frame, where that leaves nothing, take a fifth of the frame instead (a fifth more of a 33 ms frame is not
    -- something the eye catches, and without it a long search would never finish on a client that already runs at 30 fps)
    b = GN.targetFrame - base
    local share = GN.shareOfFrame * base
    if share > b then b = share end
  end
  if b > GN.budget then b = GN.budget elseif b < GN.minBudget then b = GN.minBudget end
  if hitchScale < 1 then
    b = b * hitchScale
    if b < GN.hitchFloor then b = GN.hitchFloor end
  end
  return b
end
-- Whether the game is under strain: the guard is on and a frame ran far over what it should, a moment ago, or the game runs under 30 fps. Other work (the
-- redraws) puts off what can wait while this is true. Returns true or false.
function GN.Strained() return GN.GuardOn() and (hitchScale < 0.75 or frameBase > GN.strainedFrame) end
-- What the guard is doing, for reports: the budget scale (1 = whole), the hitches seen, the base frame cost in ms and the budget now. Returns four numbers.
function GN.GuardInfo() return hitchScale, hitches, frameBase, GN.FrameBudget(frameBase) end
local jobs, runner = {}, nil

-- Frame-time profile: what the jobs cost the frame, and which phase was running when a slice ended. GN.Mark("name") names the phase that follows (it
-- returns the previous name, to put back afterwards); step() files each slice under the phase active when the job gave the frame back or finished,
-- so a long slice names the stretch of code that did not yield soon enough. GN.Tally adds the cost of a per-frame handler. /gn auto prints it.
local SLICE_BOUNDS = { 2, 4, 8, 16, 33, 50, 100 }   -- ms
local FRAME_BOUNDS = { 17, 25, 34, 50, 100, 200 }   -- ms
local function newProf()
  local p = { slices = {}, labels = {}, worst = {}, handlers = {}, loads = {}, busy = {}, idle = {}, busyMs = 0, idleMs = 0, jobMs = 0 }
  for i = 1, #SLICE_BOUNDS + 1 do p.slices[i] = 0 end
  for i = 1, #FRAME_BOUNDS + 1 do p.busy[i], p.idle[i] = 0, 0 end
  return p
end
GN.prof = newProf()
GN.SLICE_BOUNDS, GN.FRAME_BOUNDS = SLICE_BOUNDS, FRAME_BOUNDS
function GN.ProfReset() GN.prof = newProf() end
local markName = "other"
function GN.Mark(name) local prev = markName; markName = name; return prev end
local function bucket(bounds, v) for i = 1, #bounds do if v < bounds[i] then return i end end return #bounds + 1 end
local function noteSlice(ms)
  local p = GN.prof
  p.slices[bucket(SLICE_BOUNDS, ms)] = p.slices[bucket(SLICE_BOUNDS, ms)] + 1
  p.jobMs = p.jobMs + ms
  local l = p.labels[markName]
  if not l then l = { n = 0, ms = 0, max = 0 }; p.labels[markName] = l end
  l.n, l.ms = l.n + 1, l.ms + ms
  if ms > l.max then l.max = ms end
  if ms >= 33 then l.slow = (l.slow or 0) + 1 end -- a slice this long is a dropped frame or more
  local w = p.worst
  if #w < 6 or ms > w[#w].ms then
    w[#w + 1] = { ms = ms, label = markName }
    table.sort(w, function(a, b) return a.ms > b.ms end)
    while #w > 6 do w[#w] = nil end
  end
end
local function noteFrame(dtMs, busy)
  local p = GN.prof
  local set = busy and p.busy or p.idle
  local i = bucket(FRAME_BOUNDS, dtMs)
  set[i] = set[i] + 1
  if busy then p.busyMs = p.busyMs + dtMs else p.idleMs = p.idleMs + dtMs end
end
-- The cost of one run of a per-frame handler (name: what it is); GN.Timed(name, fn) returns fn wrapped so every call is counted.
function GN.Tally(name, ms)
  local h = GN.prof.handlers[name]
  if not h then h = { n = 0, ms = 0, max = 0 }; GN.prof.handlers[name] = h end
  h.n, h.ms = h.n + 1, h.ms + ms
  if ms > h.max then h.max = ms end
end
function GN.Timed(name, fn)
  return function(...)
    local t0 = clock()
    local ok, err = pcall(fn, ...)
    GN.Tally(name, clock() - t0)
    if not ok then GN.Fail(name, err) end
  end
end
-- Loads a data addon and records how long the client took (a load cannot be split over frames, so it is one hitch); same results as pcall(LoadAddOn).
function GN.LoadAddon(name)
  local t0 = clock()
  local ok, a, b
  if C_AddOns and C_AddOns.LoadAddOn then ok, a, b = pcall(C_AddOns.LoadAddOn, name)
  elseif LoadAddOn then ok, a, b = pcall(LoadAddOn, name)
  else return nil end
  local ms = clock() - t0
  GN.prof.loads[#GN.prof.loads + 1] = { name = name, ms = ms }
  return ok, a, b
end
local sliceStart = 0
local sliceBudget = GN.budget
local current
local resumeAt = 0      -- when the running job was resumed
local lastJobMs = 0     -- what the jobs used in the frame before

-- The clock for limits on a job: the milliseconds of work it has done, not the wall time it spent waiting for its turn (a search slowed to a few
-- milliseconds a frame still has the same amount of work to do). Outside a job it is the plain clock. Differences are meaningful inside one job.
function GN.work()
  if current then return (current.cpu or 0) + (clock() - resumeAt) end
  return clock()
end

function GN.Slice()
  if current and clock() - sliceStart > sliceBudget then coroutine.yield() end
end

-- pcall that a job can yield through (Lua 5.1 cannot yield inside a plain pcall): fn runs in a coroutine of its own and each time it gives the frame
-- back, the job does too. Outside a job it is pcall. Use it where a job calls code that may call GN.Slice and must survive an error.
function GN.PCall(fn, ...)
  if not current then return pcall(fn, ...) end
  local co = coroutine.create(fn)
  local r = { coroutine.resume(co, ...) }
  while coroutine.status(co) == "suspended" do
    coroutine.yield()
    r = { coroutine.resume(co) }
  end
  return unpack(r)
end

function GN.InJob() return current ~= nil end
function GN.CurrentJob() return current end

-- Functions called with a job when it is over, whether it finished, was cancelled or died with an error: what the job took and did not give back
-- (Mesh's pinned tiles) is returned here, because a cancelled job's coroutine is never resumed again and cannot clean up after itself.
GN.jobEndHooks = {}
local function jobEnded(job)
  for _, fn in ipairs(GN.jobEndHooks) do
    local ok, err = pcall(fn, job)
    if not ok then GN.Fail("job end", err) end
  end
end

local rr = 1 -- the job that goes first this frame; it moves on every frame so a long search cannot starve the others (a route info report, a second search)
local function step(dt)
  sliceStart = clock()
  -- Foreground jobs always take priority over speculative background (job.low) jobs so background work never slows user routes.
  local hasFg = false
  for i = 1, #jobs do
    local j = jobs[i]
    if not j.cancelled and not j.low then hasFg = true break end
  end
  local inCombat = (InCombatLockdown and InCombatLockdown() == true) or (UnitAffectingCombat and UnitAffectingCombat("player") == true)
  local skipLow = hasFg or GN.Strained() or inCombat
  local tried, n = 0, #jobs
  while tried < n and #jobs > 0 do
    if rr > #jobs then rr = 1 end
    local job = jobs[rr]
    if job.cancelled then
      table.remove(jobs, rr)
      jobEnded(job)
    elseif job.low and skipLow then
      rr = rr + 1
    else
      current = job
      sliceBudget = GN.FrameBudget(frameBase)
      if job.low and not GN.testBudget and sliceBudget > GN.lowBudget then sliceBudget = GN.lowBudget end
      if GN.testBudget and GN.testBudget > sliceBudget then sliceBudget = GN.testBudget end
      resumeAt = clock()
      markName = job.mark or "other" -- each job carries its own phase from slice to slice, so one job's label is never put on another's
      local ok, a, b, c, d = coroutine.resume(job.co)
      local used = clock() - resumeAt
      job.mark = markName
      job.cpu, job.frames = (job.cpu or 0) + used, (job.frames or 0) + 1 -- what the job used of the frames it was given (the tests report it)
      if used > (job.maxSlice or 0) then job.maxSlice = used end
      lastJobMs = lastJobMs + used
      if not GN.testBudget then noteSlice(used) end -- (slices the tests widened on purpose are not a stutter to report)
      current = nil
      if not ok then
        job.dead = true
        table.remove(jobs, rr)
        jobEnded(job)
        GN.Fail("job", a)
        if job.done then
          local okDone, errDone = pcall(job.done, false, a)
          if not okDone then GN.Fail("job callback", errDone) end
        end
      elseif coroutine.status(job.co) == "dead" then
        table.remove(jobs, rr)
        jobEnded(job)
        if job.done then
          local t1 = clock()
          local okDone, errDone = pcall(job.done, true, a, b, c, d)
          GN.Tally("job callback", clock() - t1) -- what the caller does with the result (drawing a route, saving a record) is part of the frame too
          if not okDone then GN.Fail("job callback", errDone) end
        end
      else
        rr = rr + 1
      end
    end
    tried = tried + 1
    if clock() - sliceStart > sliceBudget * 1.5 then break end
  end
  sliceBudget = GN.budget
end

-- Takes in a frame just drawn: it lasted `ms` milliseconds, `jobsMs` of them the jobs'. Files its length in the profile, follows what the game costs without the jobs
-- (`frameBase`), and cuts the next budgets after a hitch: the frame ran well over what the game and the jobs usually take (GN.hitchSlack ms and half again), while the
-- jobs ran. The scale comes back a little each frame. A frame of a second or more (a loading screen) says nothing and is ignored.
function GN.AccountFrame(ms, jobsMs)
  if not GN.testBudget then noteFrame(ms, jobsMs >= 1) end -- a frame is busy when jobs used at least a millisecond of it (a waiting test is not busy); not counted while tests widen the budget
  local own = ms - jobsMs  -- what the frame cost without the jobs
  if own < 1 then own = 1 end
  if own >= 1000 then return end
  local expected = frameBase + jobsMs
  if jobsMs >= 0.5 and GN.GuardOn() and ms > expected * 1.5 and ms - expected > GN.hitchSlack then
    hitchScale = math.max(GN.hitchMin, hitchScale * 0.5)
    hitches = hitches + 1
    if own > frameBase * 2 then own = frameBase * 2 end -- (the spike does not raise the base by more than double, or the budget would grow just after a hitch)
  elseif hitchScale < 1 then
    hitchScale = math.min(1, hitchScale + GN.hitchRecover)
  end
  frameBase = own > frameBase and own or (frameBase * 0.9 + own * 0.1) -- up at once, down slowly
end

-- Abandons a job: it is dropped at the next frame and its done callback never runs.
function GN.Cancel(job)
  if type(job) == "table" then job.cancelled = true end
end

function GN.Run(fn, done)
  local job = { co = coroutine.create(fn), done = done, t0 = clock() }
  jobs[#jobs + 1] = job
  if CreateFrame and not runner then
    runner = CreateFrame("Frame")
    local ranLast = false
    runner:SetScript("OnUpdate", function(_, dt)
      if dt and dt > 0 and dt < 5 then GN.AccountFrame(dt * 1000, ranLast and lastJobMs or 0) end
      lastJobMs = 0
      ranLast = #jobs > 0
      if ranLast then step(dt) end
    end)
  end
  return job
end

-- Low-priority background job: yields completely whenever a foreground job is active, during combat, or under frame strain,
-- and caps each frame slice to GN.lowBudget (0.5 ms) so it stays invisible to FPS.
function GN.RunLow(fn, done)
  local job = GN.Run(fn, done)
  job.low = true
  return job
end

function GN.Busy()
  for i = 1, #jobs do
    local j = jobs[i]
    if not j.cancelled and not j.low then return true end
  end
  return false
end

-- For reports: how many jobs run and how long the oldest has run (seconds).
function GN.JobInfo()
  local oldest, names = 0, {}
  for _, j in ipairs(jobs) do
    local age = j.t0 and clock() - j.t0 or 0
    if age > oldest then oldest = age end
    names[#names + 1] = string.format("%s %.1f s", j.mark or "other", age / 1000)
  end
  return #jobs, oldest / 1000, table.concat(names, ", ") -- the third value: each job's phase and age
end

-- Runs fn to completion at once (tests, tools): no yielding.
function GN.RunSync(fn, ...)
  local saved = current
  current = nil
  local r = { fn(...) }
  current = saved
  return unpack(r)
end

-- The client's player state, read through GN.Env. The automatic tests replace these wrappers to simulate combat, instances and a flight; they must never
-- assign to the client's own globals (InCombatLockdown, issecretvalue, GetUnitSpeed...): a global written by an add-on is tainted for the rest of the
-- session, and the client's own secure code (nameplates, the action bars) that reads it afterwards runs tainted and fails.
GN.Env = {
  inCombat = function() if InCombatLockdown then return InCombatLockdown() end end,
  affecting = function() if UnitAffectingCombat then return UnitAffectingCombat("player") end end,
  inInstance = function() if IsInInstance then return IsInInstance() end end,
  secret = function(v) return issecretvalue ~= nil and issecretvalue(v) or false end,
  speed = function() local f = GN.Global("GetUnitSpeed"); if f then return (f("player")) end return 0 end,
  onTaxi = function() if UnitOnTaxi then return UnitOnTaxi("player") end end,
  falling = function() if IsFalling then return IsFalling() end end,
  indoors = function() local f = GN.Global("IsIndoors"); if f then local ok, v = pcall(f); return ok and v == true or false end return false end,
}

-- Positions -------------------------------------------------------------------------------------------------------
-- The client gives no player height (UnitPosition's third value is 0), so a position is x, y; the floor is Floor's job.
local function readable(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

-- A usable coordinate: a finite number inside the world (the 64 x 64 tile grid is about 34000 yd across). nil, text, NaN and infinity are not. A start at
-- minus infinity once sent Mesh.Candidates round a tile loop that never ends, and a saved destination like that would have done it again after every /reload.
-- The game client does not compare NaN the way plain Lua does (v - v == 0 and range checks let it through, and it prints as "-nan(ind)"), so the test is the
-- text of the number: a real one is digits, sign, point and exponent only; nan, -nan(ind), inf and the like all hold one of n, N, i, I.
local WORLD_EDGE = 40000
local function finite(v)
  if type(v) ~= "number" then return false end
  if issecretvalue and issecretvalue(v) then return false end
  return not tostring(v):find("[nNiI]")
end
GN.Finite = finite
function GN.GoodNumber(v) return finite(v) and v > -WORLD_EDGE and v < WORLD_EDGE end
function GN.GoodXY(x, y) return GN.GoodNumber(x) and GN.GoodNumber(y) end

-- Restricted: the client hides positions, speeds and more from addons in combat and inside dungeons, raids, battlegrounds and arenas (secret values), and
-- any comparison on them raises an error. Grand Navigator pauses everything that reads the player there: no planning, no tracking, nothing drawn. It
-- picks up again by itself, and the destination and the route are kept. Returns true and a short reason ("combat" / "instance").
function GN.Restricted()
  local E = GN.Env
  local c = E.inCombat()
  if c == true or (c ~= nil and E.secret(c)) then return true, "combat" end
  c = E.affecting()
  if c == true or (c ~= nil and E.secret(c)) then return true, "combat" end
  local inst, kind = E.inInstance()
  if E.secret(inst) or E.secret(kind) then return true, "instance" end
  if inst and kind and kind ~= "none" then return true, "instance" end
  return false
end

-- World point (instance map id, x, y) of a position on a UI map, or nil.
function GN.World(uiMap, u, v)
  if not (uiMap and u and v and C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, uiMap, CreateVector2D(u, v))
  if not (ok and cont and pos) then return nil end
  local ok2, x, y = pcall(pos.GetXY, pos)
  if not (ok2 and readable(x) and readable(y) and readable(cont)) then return nil end
  return cont, x, y
end

-- A world point as the in-game map coordinates (0 to 100, the numbers shown under the minimap), e.g. "64.2, 71.4"; nil when the client cannot say.
function GN.Zone(map, x, y)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and C_Map.GetBestMapForUnit and CreateVector2D and map and x and y) then return nil end
  local ui = C_Map.GetBestMapForUnit("player")
  if not ui then return nil end
  local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, map, CreateVector2D(x, y), ui)
  if not (ok and pos) then return nil end
  local ok2, u, v = pcall(pos.GetXY, pos)
  if not (ok2 and type(u) == "number" and type(v) == "number") then return nil end
  return string.format("%.1f, %.1f", u * 100, v * 100)
end
function GN.ZoneTag(map, x, y) local z = GN.Zone(map, x, y); return z and format(L[" (map %s)"], z) or "" end

-- The player's world position: map, x, y (nil when the client cannot place the player).
function GN.PlayerWorld()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
  local pm = C_Map.GetBestMapForUnit("player")
  local pos = pm and C_Map.GetPlayerMapPosition(pm, "player")
  if not pos then return nil end
  local u, v = pos:GetXY()
  if not (readable(u) and readable(v)) or (u == 0 and v == 0) then return nil end
  return GN.World(pm, u, v)
end

-- World position (instance map id, x, y) of another member of the group, read on the UI map the player is on or, when the client does not place the member
-- there (the member is in the zone around a city the player is in, say), on the maps above it. nil when no map places the member (another continent or
-- instance, out of range, hidden by the client).
function GN.UnitWorld(unit, uiMap)
  if not (uiMap and C_Map and C_Map.GetPlayerMapPosition) then return nil end
  local m = uiMap
  for _ = 1, 4 do
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, m, unit)
    if ok and pos then
      local ok2, u, v = pcall(pos.GetXY, pos)
      if ok2 and finite(u) and finite(v) and not (u == 0 and v == 0) then return GN.World(m, u, v) end
    end
    local info = C_Map.GetMapInfo and C_Map.GetMapInfo(m)
    m = info and info.parentMapID
    if not m or m == 0 then return nil end
  end
  return nil
end

-- Whether the player is a ghost: a boolean, false when the client does not say or hides the answer.
function GN.IsGhost()
  local f = GN.Global("UnitIsGhost")
  if not f then return false end
  local ok, v = pcall(f, "player")
  if not ok or (issecretvalue and issecretvalue(v)) then return false end
  return v == true or v == 1
end

-- The way the player faces, in radians (0 to 2 pi); nil when the client does not give it or hides it (a secret value).
function GN.Facing()
  if not GetPlayerFacing then return nil end
  local ok, f = pcall(GetPlayerFacing)
  if not ok or type(f) ~= "number" or not finite(f) then return nil end
  return f
end

-- UnitPosition's own answer, kept for comparison in /gn pos (the two sources have disagreed on axis order before).
function GN.UnitPositionRaw()
  if not UnitPosition then return nil end
  local a, b, c, d = UnitPosition("player")
  return a, b, c, d
end

-- Axis frame: how a world offset (dx, dy) becomes east and north. The first entry is x north, y west; Calibrate checks it
-- against the map's own east/north (two points 150+ yd apart) and keeps the best match.
local FRAMES = { { 2, -1, 1, 1 }, { 2, 1, 1, 1 }, { 2, -1, 1, -1 }, { 2, 1, 1, -1 }, { 1, 1, 2, 1 }, { 1, -1, 2, 1 }, { 1, 1, 2, -1 }, { 1, -1, 2, -1 } }
local frame, votes, calibrated = 1, 0, false
function GN.Vec(dx, dy)
  local f = FRAMES[frame]
  return f[2] * (f[1] == 1 and dx or dy), f[4] * (f[3] == 1 and dx or dy)
end
function GN.Calibrate(dx, dy, east, north)
  if calibrated then return end
  local len = sqrt(east * east + north * north)
  if len < 150 then return end
  local best, bestCos = nil, 0.97
  for i = 1, #FRAMES do
    local f = FRAMES[i]
    local e, n = f[2] * (f[1] == 1 and dx or dy), f[4] * (f[3] == 1 and dx or dy)
    local c = (e * east + n * north) / (sqrt(e * e + n * n) * len)
    if c > bestCos then best, bestCos = i, c end
  end
  if not best then return end
  if best == frame and votes >= 1 then calibrated = true return end
  if best == frame then votes = votes + 1 else frame, votes = best, 1 end
end
function GN.FrameInfo() return frame, calibrated, votes end
-- The inverse of Vec: east/north offset -> world offset (dx, dy).
function GN.VecInv(east, north)
  local f = FRAMES[frame]
  local dx, dy
  if f[1] == 1 then dx = east / f[2] else dy = east / f[2] end
  if f[3] == 1 then dx = north / f[4] else dy = north / f[4] end
  return dx, dy
end

-- Calibrates from two world points on a map by asking the client where they sit on it. Returns true when settled.
function GN.CalibrateOn(uiMap, cont, x, y)
  if calibrated or not (C_Map and C_Map.GetMapPosFromWorldPos and C_Map.GetMapWorldSize) then return calibrated end
  local w, h = C_Map.GetMapWorldSize(uiMap)
  if not (w and h and w > 0) then return false end
  local function mp(px, py)
    local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, CreateVector2D(px, py), uiMap)
    if not (ok and pos) then return nil end
    return pos:GetXY()
  end
  for _, d in ipairs({ { 220, 0 }, { 0, 220 } }) do
    local u1, v1 = mp(x, y)
    local u2, v2 = mp(x + d[1], y + d[2])
    if u1 and u2 then GN.Calibrate(d[1], d[2], (u2 - u1) * w, -(v2 - v1) * h) end
  end
  return calibrated
end

-- Events -----------------------------------------------------------------------------------------------------------
GN.events = {}
local ef = CreateFrame and CreateFrame("Frame")
function GN.On(event, fn)
  GN.events[event] = GN.events[event] or {}
  table.insert(GN.events[event], fn)
  if ef then pcall(ef.RegisterEvent, ef, event) end
end
-- Calls every handler registered for an event. One handler's error is reported and does not keep the ones after it from running.
function GN.Dispatch(event, ...)
  for _, fn in ipairs(GN.events[event] or {}) do
    local ok, err = pcall(fn, event, ...)
    if not ok then GN.Fail("event " .. tostring(event), err) end
  end
end
if ef then ef:SetScript("OnEvent", function(_, event, ...) GN.Dispatch(event, ...) end) end
-- Removes every NaN and infinite number (as a value or a key) from a saved table. The client writes them out as text the file cannot read back, and a
-- single one would cost the whole saved-variables file; this runs when the add-on loads and again before the character logs out. Returns how many.
function GN.Scrub(t, seen)
  seen = seen or {}
  if seen[t] then return 0 end
  seen[t] = true
  local n, bad = 0, nil
  for k, v in pairs(t) do
    if type(k) == "number" and not finite(k) then bad = bad or {}; bad[#bad + 1] = k
    elseif type(v) == "number" and not finite(v) then bad = bad or {}; bad[#bad + 1] = k
    elseif type(v) == "table" then n = n + GN.Scrub(v, seen) end
  end
  if bad then for i = 1, #bad do t[bad[i]] = nil; n = n + 1 end end
  return n
end
local function scrubSaved()
  if type(GrandNavigatorDB) ~= "table" then return end
  local n = GN.Scrub(GrandNavigatorDB)
  if n > 0 then GN.scrubbed = (GN.scrubbed or 0) + n end
end
GN.ScrubSaved = scrubSaved
GN.On("ADDON_LOADED", function(_, name) if name == "GrandNavigator" then scrubSaved(); GN.DB(); GN.ApplyLocale() end end)
GN.On("PLAYER_LOGOUT", scrubSaved)
