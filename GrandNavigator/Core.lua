-- Grand Navigator core: namespace, job runner, positions, saved data, log.
-- Frame of every coordinate in this addon: the game's world frame (x north, y west), yards, as C_Map.GetWorldPosFromMapPos gives.

GrandNavigator = GrandNavigator or {}
local GN = GrandNavigator
GN.version = "0.2.0"
GN.API_VERSION = 1
GN.Mesh, GN.Anchors, GN.Floor, GN.Search, GN.Audit, GN.Overlay = {}, {}, {}, {}, {}, {}

local sqrt, floor, min, max = math.sqrt, math.floor, math.min, math.max
local clock = debugprofilestop or function() return (GetTime and GetTime() or os.clock()) * 1000 end
GN.clock = clock

function GN.Print(fmt, ...)
  local text = select("#", ...) > 0 and format(fmt, ...) or fmt
  if GN.Debug and GN.Debug.on then GN.Debug.Add("print", (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))) end
  if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffGN:|r " .. text) else print("GN: " .. text) end
end

-- Saved data ------------------------------------------------------------------------------------------------------
-- GrandNavigatorDB.log    ring of the last LOG_MAX audit records (routes, floor decisions, checks)
-- GrandNavigatorDB.walks  recorded walks: name -> { map, t0, samples = { {t, x, y, facing, floorGid, known}, ... } }
-- GrandNavigatorDB.paths  hand-made paths: name -> { map, points = { {x, y, z}, ... } }
-- GrandNavigatorDB.anchors  floor anchors the player added: { map, x, y, z, r }
-- GrandNavigatorDB.opts   switches and drafts (test mode, route options, noTransport[kind], the waypoint draft)
-- GrandNavigatorDB.dest   the destination of the route in progress, so a /reload carries on with it
-- GrandNavigatorDB.taxi   flight masters the player has opened the taxi map for (recorded by Transport.Refresh)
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

-- Jobs ------------------------------------------------------------------------------------------------------------
-- Long work (decoding a tile, a search) runs in a coroutine and gives the frame back every BUDGET milliseconds.
-- Run(fn, done) calls done(ok, ...) with fn's results; GN.Slice() is the yield point (no-op outside a job).
GN.budget = 8
-- A job that has run for a while is one the player is waiting for (a long search with the character standing still), so its share of each frame grows
-- with its age: 8 ms, then 16 ms after 2 s, then 28 ms after 6 s. The game stutters while it runs; the wait is the shorter for it.
GN.ramp = { { 2000, 2 }, { 6000, 3.5 } }
local jobs, runner = {}, nil
local sliceStart = 0
local sliceBudget = GN.budget
local current

function GN.Slice()
  if current and clock() - sliceStart > sliceBudget then coroutine.yield() end
end

function GN.InJob() return current ~= nil end
function GN.CurrentJob() return current end

local rr = 1 -- the job that goes first this frame; it moves on every frame so a long search cannot starve the others (a bad-route report, a second search)
local function step(dt)
  sliceStart = clock()
  local tried, n = 0, #jobs
  while tried < n and #jobs > 0 do
    if rr > #jobs then rr = 1 end
    local job = jobs[rr]
    if job.cancelled then
      table.remove(jobs, rr)
    else
      current = job
      local age, mult = sliceStart - (job.t0 or sliceStart), 1
      for _, r in ipairs(GN.ramp) do if age > r[1] then mult = r[2] end end
      sliceBudget = GN.budget * mult
      local ranFrom = clock()
      local ok, a, b, c, d = coroutine.resume(job.co)
      job.cpu, job.frames = (job.cpu or 0) + (clock() - ranFrom), (job.frames or 0) + 1 -- what the job used of the frames it was given (the tests report it)
      current = nil
      if not ok then
        job.dead = true
        table.remove(jobs, rr)
        if job.done then job.done(false, a) else GN.Print("job error: %s", tostring(a)) end
      elseif coroutine.status(job.co) == "dead" then
        table.remove(jobs, rr)
        if job.done then job.done(true, a, b, c, d) end
      else
        rr = rr + 1
      end
    end
    tried = tried + 1
    if clock() - sliceStart > sliceBudget * 1.5 then break end
  end
  sliceBudget = GN.budget
end

-- Abandons a job: it is dropped at the next frame and its done callback never runs.
function GN.Cancel(job)
  if job then job.cancelled = true end
end

function GN.Run(fn, done)
  local job = { co = coroutine.create(fn), done = done, t0 = clock() }
  jobs[#jobs + 1] = job
  if CreateFrame and not runner then
    runner = CreateFrame("Frame")
    runner:SetScript("OnUpdate", function(_, dt) if #jobs > 0 then step(dt) end end)
  end
  return job
end

function GN.Busy() return #jobs > 0 end

-- For reports: how many jobs run and how long the oldest has run (seconds).
function GN.JobInfo()
  local oldest = 0
  for _, j in ipairs(jobs) do if j.t0 and clock() - j.t0 > oldest then oldest = clock() - j.t0 end end
  return #jobs, oldest / 1000
end

-- Runs fn to completion at once (tests, tools): no yielding.
function GN.RunSync(fn, ...)
  local saved = current
  current = nil
  local r = { fn(...) }
  current = saved
  return unpack(r)
end

-- Positions -------------------------------------------------------------------------------------------------------
-- The client gives no player height (UnitPosition's third value is 0), so a position is x, y; the floor is Floor's job.
local function readable(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

-- Restricted: the client hides positions, speeds and more from addons in combat and inside dungeons, raids, battlegrounds and arenas (secret values), and
-- any comparison on them raises an error. Grand Navigator pauses everything that reads the player there: no planning, no tracking, nothing drawn. It
-- picks up again by itself, and the destination and the route are kept. Returns true and a short reason ("combat" / "instance").
function GN.Restricted()
  if InCombatLockdown then
    local c = InCombatLockdown()
    if c == true or (c ~= nil and issecretvalue and issecretvalue(c)) then return true, "combat" end
  end
  if UnitAffectingCombat then
    local c = UnitAffectingCombat("player")
    if c == true or (c ~= nil and issecretvalue and issecretvalue(c)) then return true, "combat" end
  end
  if IsInInstance then
    local inst, kind = IsInInstance()
    if issecretvalue and (issecretvalue(inst) or issecretvalue(kind)) then return true, "instance" end
    if inst and kind and kind ~= "none" then return true, "instance" end
  end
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
function GN.ZoneTag(map, x, y) local z = GN.Zone(map, x, y); return z and (" (map " .. z .. ")") or "" end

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
if ef then
  ef:SetScript("OnEvent", function(_, event, ...)
    for _, fn in ipairs(GN.events[event] or {}) do fn(event, ...) end
  end)
end
GN.On("ADDON_LOADED", function(_, name) if name == "GrandNavigator" then GN.DB() end end)
