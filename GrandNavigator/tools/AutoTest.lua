-- Grand Navigator in-game & offline test suite (tools/AutoTest.lua).
-- One unified suite: /gn test runs the fast curated regression + edge-case set (~21 tests) with a compact, token-minimal report
-- (counts + FAIL/WARN only). Offline harnesses and /gn test <group> / /gn test all can still run every group in full.
--
--   /gn test            fast in-game regression + edge-case suite (plus Auto.focus); left-click on the Tests button
--   /gn test all        every test across all groups (extended routes and option sweeps too); right-click on Tests
--   /gn test <group>    only data, engine, jobs, nav, api, trip, edge, options, report, env or game
--   /gn test verbose [sel]  include full per-check output and timing breakdown
--   /gn test <words>    every test whose group or name contains the words
--   /gn test list       list tests (* = extended, + = in default fast suite)
--
-- The nav group moves a simulated player: GN.PlayerWorld and the speed functions are replaced while it runs and put back afterwards, so stand still and do
-- not set a pin while it runs. Your own destination is paused and restored. Baselines (lengths and steps) were recorded on 2026-12-04 offline;
-- when the engine changes on purpose, rerun the tests and update CASES.

local GN = GrandNavigator
local Auto = { tests = {}, groups = { "data", "engine", "jobs", "nav", "api", "trip", "edge", "options", "report", "env", "game" } }
GN.Auto = Auto
local format, floor, sqrt, abs, min, max = string.format, math.floor, math.sqrt, math.abs, math.min, math.max
local clock = GN.clock
local P = GN.Print

-- Registering tests --------------------------------------------------------------------------------------------------------------
-- def(group, name, fn, slow): fn(t) runs in its own coroutine inside a job, so it may t.wait() and call anything that yields.
-- Groups whose tests check results (route lengths, trip plans, option combinations), not what a frame costs: while one of them runs, the jobs may take
-- Auto.TEST_BUDGET ms of each frame (GN.testBudget) instead of the 2.5 ms a player's game gives them, so a search that takes seconds of work does not take
-- minutes of frames. Auto.real names the tests in those groups that do check frame behaviour; they run on the normal budget, as does every other group.
Auto.TEST_BUDGET = 25
Auto.fast = { engine = true, edge = true, trip = true, options = true, api = true, nav = true }
Auto.fastTests = { ["a search that is cancelled or finished holds no tiles pinned"] = true } -- single tests of other groups that only wait for a long search
Auto.real = {
  ["logging and the audit cost little frame time"] = true,
  ["errors: guarded functions, per-frame handlers, events and job callbacks keep going"] = true,
}
-- The extended tests: the long routes (flagged `slow` in CASES or by the last argument of def) and these sweeps, which repeat what the core tests already show over
-- many more inputs. They run in /gn test all, by name or group, and when Auto.focus names them; the plain /gn test leaves them out.
local EXTENDED = {
  ["every route option still gives a sound route"] = true,
  ["route styles: each gives a sound route and Balanced keeps to the road more than Fastest"] = true,
  ["simulated walk: taking another way than the line never wraps the line round you"] = true,
}
-- Curated fast in-game regression + edge-case suite (default for /gn test and the Tests button): covers basic routing on both continents,
-- key multi-layer/water/pit/steep/lift/bridge edge cases, combat/secret safety, nav repair, trips, hostile input, taint, and live client health
-- without running 130+ slow redundant sweeps that already run offline.
local CORE_SUITE = {
  ["map data and precomputed tables"] = true,
  ["tile decode"] = true,
  ["route: Stormwind to Goldshire"] = true,
  ["route: Crossroads to Ratchet"] = true,
  ["lifts: a route rides the Undercity lifts, reaches the bankers behind their counter, and /gn nolift walks instead"] = true,
  ["a goal with no height over a cave is taken to be in the cave"] = true,
  ["a goal in water under a wall ends on the shore above it, not after a swim round the headland"] = true,
  ["a goal in a small closed pit is reached by a jump from the rim, without searching the world"] = true,
  ["a route up a steep face is marked as risky, and a walkable one is taken when there is one (Stranglethorn Cape)"] = true,
  ["a gap in the precomputed mesh that other engines walk across is bridged (Felwood corpse route)"] = true,
  ["a job runs in slices and hands back its result"] = true,
  ["combat, instances and hidden values pause Grand Navigator"] = true,
  ["simulated walk: the line follows you and ends at the pin"] = true,
  ["simulated walk: leaving the line starts a bounded repair"] = true,
  ["an XY to XY route on one map"] = true,
  ["Alliance: Stormwind to Auberdine uses a ride"] = true,
  ["broken points are refused with a reason, never an error or a hang"] = true,
  ["the bad-route report builds and is saved"] = true,
  ["the client's own functions are untouched"] = true,
  ["the addon list: the data addons sit inside the Grand Navigator group and load on demand"] = true,
  ["memory: Grand Navigator's addons together, after a full collect"] = true,
}
local function def(group, name, fn, slow) Auto.tests[#Auto.tests + 1] = { group = group, name = name, fn = fn, slow = slow or EXTENDED[name], core = CORE_SUITE[name] or false } end

-- The focused list ------------------------------------------------------------------------------------------------------------------
-- Words (lower case) matched against "group / name": a plain /gn test runs the core set and also every extended test that contains one of them. It is changed to
-- whatever the work in hand needs checked in game. Empty by default.
Auto.focus = {}

-- The recorded cases: { name, map, from x, y, to x, y, length, steps, slow }
local CASES = {
  { "Stormwind to Goldshire", 0, -8855, 644, -9464, 62, 909, 1017 },
  { "Duskwood ore on a hill", 0, -10960, -192, -10935, -128, 98, 289 },
  { "Log case 4", 0, -10314, 531, -10323, 488, 44, 3 },
  { "Stormwind goal floor", 0, -8686, 872, -8807, 812, 338, 1394 },
  { "Arathi: a pin 800 yd away behind a ridge", 0, -1022.87, -1744.6, -1227.7, -2518.3, 817, 1025 },
  { "Crossroads to Ratchet", 1, -442, -2596, -895, -3773, 1373, 6928 },
  { "Auberdine to Astranaar", 1, 6341, 558, 2827, -289, 4159, 4413 },
  { "Orgrimmar to Crossroads", 1, 1678, -4316, -442, -2596, 3239, 41768 },
  { "Chillwind Camp: 865 yd away, a 2,475 yd walk", 0, 930.83, -1428.98, 286.3, -2005.4, 2460, 121675, slow = true },
  { "Ironforge tram exit to the Wetlands pin", 0, -4840, -1318, -3340, -1485, 2044, 34907, slow = true },
  { "Stonetalon Peak to Astranaar", 1, 2681, 1462, 2827, -289, 5174, 85436, slow = true },
}
Auto.cases = CASES

-- The test context -----------------------------------------------------------------------------------------------------------------
local function newContext(test, sink)
  local t = { cleanups = {}, slept = 0, waited = 0 } -- slept, waited: seconds spent in t.sleep and in t.wait, for the time table of the report
  local function add(status, fmt, ...)
    local text = select("#", ...) > 0 and format(fmt, ...) or fmt
    sink[#sink + 1] = { status = status, group = test.group, name = test.name, text = text }
  end
  t.pass = function(...) add("PASS", ...) end
  t.fail = function(...) add("FAIL", ...) end
  t.warn = function(...) add("WARN", ...) end
  t.info = function(...) add("INFO", ...) end
  t.skip = function(...) add("SKIP", ...) end
  -- check(cond, label, detail): a PASS line or a FAIL line
  t.check = function(cond, label, detail)
    add(cond and "PASS" or "FAIL", "%s%s", label, detail and (": " .. detail) or "")
    return cond and true or false
  end
  -- near(value, expected, tolerance as a fraction, label): PASS within a fifth of the tolerance, WARN within the tolerance, FAIL beyond
  t.near = function(v, expected, tol, label)
    if v == nil then add("FAIL", "%s: no value (expected %s)", label, tostring(expected)) return false end
    local d = expected ~= 0 and abs(v - expected) / abs(expected) or abs(v)
    if d <= tol / 5 then add("PASS", "%s: %.4g (recorded %.4g)", label, v, expected)
    elseif d <= tol then add("WARN", "%s: %.4g differs %.1f%% from the recorded %.4g", label, v, d * 100, expected) return true
    else add("FAIL", "%s: %.4g is %.1f%% from the recorded %.4g", label, v, d * 100, expected) return false end
    return true
  end
  -- wait(fn, seconds): lets frames run until fn() is true; false on timeout
  t.wait = function(fn, seconds)
    local from = GetTime()
    local limit = from + (seconds or 10)
    local met = true
    while not fn() do
      if GetTime() > limit then met = false break end
      coroutine.yield()
    end
    t.waited = t.waited + (GetTime() - from)
    return met
  end
  t.sleep = function(seconds)
    local from = GetTime()
    local limit = from + seconds
    while GetTime() < limit do coroutine.yield() end
    t.slept = t.slept + (GetTime() - from)
  end
  t.cleanup = function(fn) t.cleanups[#t.cleanups + 1] = fn end
  return t
end

-- Helpers --------------------------------------------------------------------------------------------------------------------------
-- Test helpers (also used by the groups further down) ----------------------------------------------------------------------------------
-- Stands in for a client global for one test, through GN.fakes: the add-on reads these names with GN.Global, and the client's own table is never written
-- (a global an add-on assigns stays tainted until /reload, even when the old value is put back). nil makes the name absent. Only names the add-on
-- reads through GN.Global can be swapped: a name it reads directly would not see the stand-in, so that is refused instead of silently doing nothing.
local ROUTED = { UnitPosition = true, UnitIsEnemy = true, UnitIsPlayer = true, UnitIsDeadOrGhost = true, C_Timer = true, Settings = true, UnitClass = true, UnitFactionGroup = true, UnitIsGhost = true, GetUnitSpeed = true, C_DeathInfo = true, C_QuestLog = true, C_SuperTrack = true,
  GetQuestUiMapID = true, DEFAULT_CHAT_FRAME = true, MenuUtil = true, MenuResponse = true, LibQuestieDB = true, GetLibQuestieDB = true, Questie = true,
  GetBindingKey = true, IsKeyDown = true, GetBindingAction = true, SetBinding = true, SaveBindings = true, GetCurrentBindingSet = true,
  IsMacClient = true, InCombatLockdown = true, UnitName = true, GetRealmName = true, GrandCompassHUDDB = true, STANDARD_TEXT_FONT = true,
  UnitLevel = true, UnitRace = true, IsSpellKnown = true, GetTime = true, C_Spell = true, GetSpellCooldown = true, C_Item = true, GetItemCount = true, C_Container = true, GetItemCooldown = true,
  GetBindLocation = true, GetMouseFoci = true, GetMouseFocus = true, UnitExists = true, UnitGUID = true }
local function swap(t, name, value)
  assert(ROUTED[name], "swap: " .. tostring(name) .. " is not read through GN.Global; add it there and to ROUTED")
  t.swapped = t.swapped or {}
  if not t.swapped[name] then -- only the first original is put back, whatever order the cleanups run in
    t.swapped[name] = true
    local old = GN.fakes[name]
    t.cleanup(function() GN.fakes[name] = old end)
  end
  if value == nil then value = false end
  GN.fakes[name] = value
end
-- Stands in for Nav.GoTo: records the call and sets a destination like the real one, without a search.
local function fakeGoTo(t)
  local N = GN.Nav
  local oldGoTo, oldDest, savedDest = N.GoTo, N.dest, GN.DB().dest
  GN.DB().dest = nil -- the real saved destination is not written to while the test runs
  local calls = {}
  N.GoTo = function(map, x, y, z, src)
    calls[#calls + 1] = { map = map, x = x, y = y, z = z, src = src }
    N.dest = { map = map, x = x, y = y, z = z, src = src }
    return true
  end
  t.cleanup(function() N.GoTo, N.dest, GN.DB().dest = oldGoTo, oldDest, savedDest end)
  return calls
end

-- Chat lines go into a list instead of the chat window while a test runs.
local function quiet(t)
  local lines = {}
  swap(t, "DEFAULT_CHAT_FRAME", { AddMessage = function(_, text) lines[#lines + 1] = tostring(text) end })
  return lines
end
-- Takes errors the test caused out of the add-on's list again, so a test's deliberate error is not left in /gn errors or the saved file.
local function forgetErrors(t, pattern)
  t.cleanup(function()
    local keep = {}
    for _, e in ipairs(GN.errors) do if not e.msg:find(pattern, 1, true) then keep[#keep + 1] = e else GN.errorCount = GN.errorCount - e.count end end
    GN.errors = keep
    local db = GN.DB().errors
    if db then
      for i = #db, 1, -1 do if tostring(db[i].msg):find(pattern, 1, true) then table.remove(db, i) end end
      if #db == 0 then GN.DB().errors = nil end
    end
    if GN.errorCount < 0 then GN.errorCount = 0 end
  end)
end

local function node(name, faction)
  local T = GN.Transport
  if not (T and T.Has and T.Has() and T.data) then return nil end
  for id, n in pairs(T.data.nodes) do
    if n[5]:sub(1, #name) == name and (not faction or n[6] == "" or n[6] == faction) then return n, id end
  end
end

local function pointAt(base, s)
  for i = 1, #base - 1 do
    local a, b = base[i], base[i + 1]
    local l = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    if s <= l or i == #base - 1 then
      local u = l > 0 and min(1, s / l) or 0
      return a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u, i
    end
    s = s - l
  end
end

local function lineLength(base)
  local n = 0
  for i = 1, #base - 1 do n = n + sqrt((base[i + 1].x - base[i].x) ^ 2 + (base[i + 1].y - base[i].y) ^ 2) end
  return n
end

local function perfCount() return GN.perfTotal or (GN.perf and #GN.perf or 0) end -- (#GN.perf is capped at 30 entries and stops moving once full: in a full run these counts never changed)
local function lastPerf() return GN.perf and GN.perf[#GN.perf] end

-- data ---------------------------------------------------------------------------------------------------------------------------
def("data", "map data and precomputed tables", function(t)
  local M = GN.Mesh
  t.check(M.Has(0), "Eastern Kingdoms mesh data")
  t.check(M.Has(1), "Kalimdor mesh data")
  t.check(GN.Coarse and GN.Coarse.Has(0) and GN.Coarse.Has(1), "coarse tile graph (both continents)")
  t.check(GN.Gates and GN.Gates.Has(0) and GN.Gates.Has(1), "shortcut table (both continents)")
  t.check(GN.Roads and GN.Roads.Has(0), "road data (Eastern Kingdoms)")
  t.check(GN.Transport and GN.Transport.Has(), "transport data")
end)

def("data", "tile decode", function(t)
  local M = GN.Mesh
  local r, c = M.TileOf(-8855, 644)
  local t0 = clock()
  local tile = M.Tile(0, r, c)
  local ms = clock() - t0
  if not t.check(tile and tile.np and tile.np > 1000, "Stormwind tile decodes", tile and (tile.np .. " polygons") or "no tile") then return end
  t.info("first use of the tile took %.0f ms (cached afterwards)", ms)
  local t1 = clock()
  M.Tile(0, r, c)
  t.check(clock() - t1 < 5, "a cached tile is returned at once", format("%.2f ms", clock() - t1))
  -- every link's shared edge lies on the polygon it leaves and, inside the tile, on the one it enters (the edges are stored as vertex ids)
  local bad, checked, nearTile = 0, 0, 0
  for p = 1, tile.np, 7 do
    for k = tile.ls[p], tile.ls[p + 1] - 1 do
      local x1, y1, x2, y2, z1, z2 = M.Portal(tile, k)
      local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
      local d = M.Distance(tile, p, mx, my)
      checked = checked + 1
      if d > 0.3 then bad = bad + 1 end
      local gid = tile.nb[k]
      if floor(gid / 65536) == tile.idx then
        local d2 = M.Distance(tile, gid - tile.idx * 65536, mx, my)
        nearTile = nearTile + 1
        if d2 > 0.3 then bad = bad + 1 end
        if z1 and (x2 - x1) ^ 2 + (y2 - y1) ^ 2 > 1 and abs(M.Height(tile, p, mx, my) - (z1 + z2) / 2) > 0.5 then bad = bad + 1 end -- (sliver polygons differ by a fraction of a yard)
      end
    end
  end
  t.check(bad == 0, "link edges lie on both polygons and the edge height is about the mean of its ends", format("%d bad of %d links (%d inside the tile)", bad, checked, nearTile))
end)

def("data", "bridges: a thin polygon joins the two polygons either side of a gap, and a bridge for changed data is left out", function(t)
  local M = GN.Mesh
  local list = M.bridges and M.bridges[0]
  if not list then return t.skip("no bridges for map 0") end
  local key, bl
  for k, v in pairs(list) do key, bl = k, v break end
  local b = bl[1]
  local function bridgePoly(tile)
    -- the polygon of the tile whose first corner is the bridge's first corner
    for p = tile.np, math.max(1, tile.np - 60), -1 do
      local v = tile.pi[tile.ps[p]]
      if abs(tile.vx[v] - b.v[1]) < 0.01 and abs(tile.vy[v] - b.v[2]) < 0.01 and tile.ps[p + 1] - tile.ps[p] == 4 then return p end
    end
  end
  M.Drop(0)
  local tile = M.Tile(0, b.r, b.c)
  local q = tile and bridgePoly(tile)
  if not t.check(q, "the tile has the bridge as an extra polygon", tile and (tile.np .. " polygons") or "no tile") then return end
  local function linked(p, target)
    for k = tile.ls[p], tile.ls[p + 1] - 1 do if tile.nb[k] == tile.idx * 65536 + target then return true end end
    return false
  end
  t.check(linked(b.a, q) and linked(b.b, q) and linked(q, b.a) and linked(q, b.b), "it is linked both ways to the polygons it joins", "q " .. tostring(q))
  t.check(not M.Cliff(tile, q) and not M.Steep(tile, q) and abs(M.Height(tile, q, (b.v[1] + b.v[7]) / 2, (b.v[2] + b.v[8]) / 2) - b.v[3]) < 3, "it is flat ground the planner may use")
  -- a bridge made for other data (the polygon is not where it was) is left out
  local saved = b.ca[1]
  b.ca[1] = saved + 5
  M.Drop(0)
  local tile2 = M.Tile(0, b.r, b.c)
  b.ca[1] = saved
  M.Drop(0)
  t.check(tile2 and tile2.np == tile.np - 1, "a bridge whose polygon has moved is skipped", tile2 and (tile2.np .. " against " .. tile.np) or "no tile")
end)

def("data", "preload: entering the world loads the continent's data once, and not when it is off", function(t)
  local PL = GN.Preload
  local o = GN.DB().opts
  local savedOn, worldWas = o.preload, GN.PlayerWorld
  local asked, timers = 0, 0
  local where = 0
  GN.PlayerWorld = function() asked = asked + 1; return where, 0, 0 end
  swap(t, "C_Timer", { After = function() timers = timers + 1 end }) -- through GN.fakes: assigning to the client's C_Timer would taint it until /reload
  t.cleanup(function() o.preload = savedOn; GN.PlayerWorld = worldWas end)
  PL.SetOn(false)
  GN.Dispatch("PLAYER_ENTERING_WORLD")
  t.check(asked == 0 and timers == 0, "with the preload off entering the world asks nothing and loads nothing", asked .. " lookups, " .. timers .. " timers")
  PL.SetOn(true)
  GN.Dispatch("PLAYER_ENTERING_WORLD")
  t.check(asked == 1 and GN.Mesh.MapTried(0), "with it on, the player's continent is looked up and its data addon asked for", asked .. " lookups")
  local first = PL.Now(0)
  t.check(#first == 0, "a second call finds everything loaded already", table.concat(first, ", "))
  t.check(GN.Mesh.HasTile(0, 48, 30), "the continent's tiles are there")
  where = nil
  asked, timers = 0, 0
  GN.Dispatch("PLAYER_ENTERING_WORLD")
  t.check(asked == 1 and timers == 1, "when the client cannot place the player yet, it tries again later", asked .. " lookups, " .. timers .. " timers")
  where = 77 -- an instance: no data, nothing to load
  asked = 0
  GN.Dispatch("PLAYER_ENTERING_WORLD")
  t.check(asked == 1 and #PL.Now(77) == 0 and not GN.Mesh.MapTried(77), "a map with no data loads nothing")
end)

def("data", "the tile cache is shared by all maps", function(t)
  local M = GN.Mesh
  local before = 0
  for map = 0, 1 do local n = M.Loaded(map); before = before + (n or 0) end
  t.check(before <= M.maxTiles + 8, "tiles in memory over both maps stay near the cap", format("%d tiles, cap %d", before, M.maxTiles))
end)

-- engine -------------------------------------------------------------------------------------------------------------------------
for _, case in ipairs(CASES) do
  def("engine", "route: " .. case[1], function(t)
    local name, map, x1, y1, x2, y2, len, steps = case[1], case[2], case[3], case[4], case[5], case[6], case[7], case[8]
    local d0, dms0 = GN.Mesh.stats.decodes, GN.Mesh.stats.ms
    local me = GN.CurrentJob()
    local cpu0, fr0 = me and me.cpu or 0, me and me.frames or 0
    local t0 = clock()
    GN.Search.trace = {}
    local r = GN.Search.Find(map, { x = x1, y = y1 }, { x = x2, y = y2 }, { maxMs = 120000, limit = 400000, deadline = GN.work() + 150000 })
    local stages = GN.Search.trace
    GN.Search.trace = nil
    local ms = clock() - t0
    local cpu, frames = me and (me.cpu or 0) - cpu0 or 0, me and (me.frames or 0) - fr0 or 0
    if not t.check(r.ok, "a route is found", (not r.ok) and tostring(r.reason) or nil) then return end
    local straight = sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
    t.check(r.length >= straight - 1, "never shorter than the straight line", format("%.0f yd against %.0f", r.length, straight))
    t.near(r.length, len, 0.03, "length (yd)")
    -- steps are deterministic for the same code and data: more than the record means a search got less efficient
    local ratio = r.expansions / max(1, steps)
    if ratio <= 1.25 then t.pass("search steps: %d (recorded %d)", r.expansions, steps)
    elseif ratio <= 3 then t.warn("search steps: %d, %.1fx the recorded %d", r.expansions, ratio, steps)
    else t.fail("search steps: %d, %.1fx the recorded %d", r.expansions, ratio, steps) end
    if frames > 0 then t.info("the job ran %.0f ms of that wall time over %d frames (%.1f ms a frame, %.0f%% of the time)", cpu, frames, cpu / frames, 100 * cpu / max(1, ms)) end
    -- every search the call made: what each cost, and how many steps went to answers that were thrown away
    if stages and #stages > 0 then
      local parts, total, kept = {}, 0, 0
      -- the search the returned route came from is the one whose length is nearest (the route is smoothed afterwards, so it is a little shorter)
      local keptStage, keptGap
      for i, s in ipairs(stages) do
        if s.ok and s.length and r.length and (not keptGap or abs(s.length - r.length) < keptGap) then keptStage, keptGap = i, abs(s.length - r.length) end
      end
      for i, s in ipairs(stages) do
        total = total + s.steps
        if i == keptStage then kept = s.steps end
        parts[#parts + 1] = format("%d) %s%s %d steps, %.0f ms (%.0f us a step)%s", i, s.steep and "climbing" or "walk-only", s.corridor and ", in a corridor," or "", s.steps, s.ms, 1000 * s.ms / max(1, s.steps),
          s.ok and (s.partial and s.partial > 3 and format(", ends %.0f yd short", s.partial) or format(", %.0f yd", s.length or 0)) or format(", %s", tostring(s.reason)))
      end
      t.info("searches: %s", table.concat(parts, "; "))
      t.info("%d steps in all, %d (%.0f%%) in searches other than the one the route came from (stage %s)", total, total - kept, 100 * (total - kept) / max(1, total), tostring(keptStage))
    end
    -- the goal: most routes in under 10 to 20 seconds, with no stutter while they are found
    if ms > 20000 then t.warn("this route took %.1f s to find (the goal is under 20 s for most routes)", ms / 1000) end
    t.info("%.0f ms wall clock in this client (%.0f ms in the final search; %d tiles decoded in %.0f ms)", ms, r.ms or 0, GN.Mesh.stats.decodes - d0, GN.Mesh.stats.ms - dms0)
    if GN.Audit and GN.Audit.Path then
      local a = GN.Audit.Path(map, r.points, 1)
      t.check(a.off <= max(1, floor(a.samples / 1000)), "every yard of the route lies on the mesh", format("%d of %d samples off", a.off, a.samples))
    end
  end, case.slow)
end

def("engine", "logging and the audit cost little frame time", function(t)
  local A = GN.API
  local from, to = { map = 0, x = -8855, y = 644 }, { map = 0, x = -9464, y = 62 }
  local function run(opts)
    local res
    local job = A.Route(from, to, opts, function(r) res = r end)
    if not t.wait(function() return res end, 180) then GN.Cancel(job) return nil end
    return { cpu = job.cpu or 0, frames = job.frames or 0, max = job.maxSlice or 0, res = res }
  end
  run({ log = false, audit = false }) -- reads the tiles in, so the two runs below do the same work
  local off = run({ log = false, audit = false })
  local on = run({ log = true, audit = true })
  if not (off and on and off.res.ok and on.res.ok) then return t.check(false, "both routes are found") end
  t.info("logging and audit off: %.0f ms of work over %d frames, longest slice %.1f ms", off.cpu, off.frames, off.max)
  t.info("logging and audit on:  %.0f ms of work over %d frames, longest slice %.1f ms (the saved record is %d points)", on.cpu, on.frames, on.max, on.res.points and #on.res.points or 0)
  local extra = on.cpu - off.cpu
  t.info("so logging and the audit add %.0f ms of work (%.0f%%)", extra, 100 * extra / max(1, off.cpu))
  if on.max > 16 then t.warn("with logging a slice ran %.1f ms (without: %.1f ms): it needs yield points", on.max, off.max) else t.pass("with logging the longest slice is %.1f ms (without: %.1f ms)", on.max, off.max) end
end)

def("engine", "a route back is about as long as the way there", function(t)
  for _, i in ipairs({ 1, 5 }) do
    local c = CASES[i]
    local r = GN.Search.Find(c[2], { x = c[5], y = c[6] }, { x = c[3], y = c[4] }, { maxMs = 60000, limit = 300000 })
    if t.check(r.ok, c[1] .. ", reversed: a route is found", (not r.ok) and tostring(r.reason) or nil) then
      -- not identical: climbs are allowed one way and falls the other, and the first search may start on another layer
      local d = abs(r.length - c[7]) / c[7]
      local text = format("%s, reversed: %.0f yd against %d yd there (%.1f%% apart)", c[1], r.length, c[7], d * 100)
      if d <= 0.08 then t.pass("%s", text) elseif d <= 0.15 then t.warn("%s", text) else t.fail("%s", text) end
    end
  end
end)

def("engine", "a search that hits its step limit ends at the closest spot it reached", function(t)
  local c = CASES[1]
  local r = GN.Search.Find(c[2], { x = c[3], y = c[4] }, { x = c[5], y = c[6] }, { nearest = true, limit = 100, maxMs = 30000 })
  if not t.check(r.ok, "a partial route comes back", (not r.ok) and tostring(r.reason) or nil) then return end
  t.check(r.partial and r.partial > 3, "it says how far short it ends", r.partial and format("%.0f yd", r.partial) or "no partial")
  t.check(r.length < c[7] - 10, "and is shorter than the whole route", format("%.0f yd of %d", r.length, c[7]))
  t.check(r.limited, "it is marked as stopped by its limit, not as cut off", tostring(r.limited))
  local plain = GN.Search.Find(c[2], { x = c[3], y = c[4] }, { x = c[5], y = c[6] }, { limit = 100, maxMs = 30000 })
  t.check(not plain.ok and plain.reason == "limit", "without the switch the same search fails with 'limit'", tostring(plain.reason))
end)

def("engine", "a goal with no height at the harbor takes the dock, and a route across the city stays dry", function(t)
  local start = { x = -8830, y = 630, z = 94.6 }
  local r = GN.Search.Find(0, start, { x = -8656.7, y = 1333.3 }, { maxMs = 30000 })
  if not t.check(r.ok, "the dock is reached", (not r.ok) and tostring(r.reason) or nil) then return end
  local last = r.points[#r.points]
  t.check(last.z > 3, "it ends on the dock, above the water", format("height %.1f", last.z))
  local wet = 0
  for _, q in ipairs(r.points) do if q.wet then wet = wet + 1 end end
  t.check(wet == 0, "no point of the way is a swim", tostring(wet))
end)

def("engine", "lifts: a route rides the Undercity lifts, reaches the bankers behind their counter, and /gn nolift walks instead", function(t)
  local T = GN.Transport
  if not (T and T.Has() and GN.Mesh.Has(0)) then return t.skip("no transport or mesh data") end
  local top, bottom = { x = 1596.2, y = 283.2, z = 55.5 }, { x = 1596.2, y = 291.8, z = -40.8 }
  local r = GN.Search.Find(0, top, bottom, { maxMs = 60000 })
  local rode
  for _, p in ipairs(r.points or {}) do if p.lift then rode = p.lift end end
  t.check(r.ok and rode == "Undercity, west lift" and r.length < 30, "the top of the west lift to its bottom rides it", r.ok and format("%.0f yd, lift %s", r.length, tostring(rode)) or tostring(r.reason))
  local cost = r.ok and GN.Search.PathCost(0, r.points)
  t.check(cost and cost > 40 and cost < 200, "the ride costs its expected time", tostring(cost))
  -- an Undercity banker stands behind a counter on a patch of the mesh nobody can walk onto: the route ends at the counter
  local b = GN.Search.Find(0, top, { x = 1600, y = 241, z = -52 }, { maxMs = 60000, nearest = true })
  local last = b.ok and b.points[#b.points]
  local gap = last and sqrt((last.x - 1600) ^ 2 + (last.y - 241) ^ 2 + (last.z + 52) ^ 2)
  t.check(gap and gap < 5, "the route to a banker ends within talking range on the bank floor", gap and format("%.1f yd, %.0f yd long", gap, b.length) or tostring(b.reason))
  local off = T.Disabled("lift")
  t.cleanup(function() if T.Disabled("lift") ~= off then T.Toggle("lift") end end)
  if not off then T.Toggle("lift") end
  local w = GN.Search.Find(0, top, bottom, { maxMs = 60000 })
  local any = false
  for _, p in ipairs(w.points or {}) do if p.lift then any = true end end
  t.check(w.ok and not any and w.length > 500, "with lifts switched off the route walks round", w.ok and format("%.0f yd", w.length) or tostring(w.reason))
  if not off then T.Toggle("lift") end
  -- the floor state is shared with the tests after this one: it is put back as it was
  local st, kept = GN.Floor.state, {}
  for k, v in pairs(st) do kept[k] = v end
  t.cleanup(function() for k in pairs(st) do st[k] = nil end; for k, v in pairs(kept) do st[k] = v end end)
  GN.Floor.Update(0, 1596.2, 291.8)
  local zs = {}
  for _, h in ipairs(GN.Floor.state.hyp) do zs[#zs + 1] = format("%.0f", h.z) end
  t.check(GN.Floor.state.how == "lift" and #GN.Floor.state.hyp >= 2, "in the shaft the floor may be at either stop", table.concat(zs, ", "))
end)

def("engine", "Stormwind to a pin in Undercity: the walk the tile graph calls cut off is found, a quick first part comes in well under a second, and a trip is planned", function(t)
  if not (GN.Gates and GN.Gates.Has(0) and GN.Mesh.Has(0)) then return t.skip("no shortcut table or mesh") end
  local from, to = { x = -8823.4, y = 627.0 }, { x = 1616.7, y = 290.6 } -- a pin in Undercity has no height: the route ends on the city's floor
  local path, why = GN.Coarse.Path(0, from, to, true)
  t.info("the tile graph says %s (it joins patches by walking links only; drops and lifts lead into Undercity)", path and "joined" or tostring(why))
  local w0 = GN.work()
  local q = GN.Gates.Route(0, from, to, { quick = true })
  local qms = GN.work() - w0
  t.check(q and q.ok and q.provisional and #q.points > 10, "the quick route comes back and is marked provisional", q and format("%.0f yd, %d points", q.length, #q.points) or "none")
  t.check(qms < 1000, "it takes well under a second of work", format("%.0f ms", qms))
  local r = GN.Search.Find(0, from, to, { maxMs = 60000 })
  local last = r.ok and r.points[#r.points]
  t.check(r.ok and last and abs(last.x - to.x) < 15 and abs(last.y - to.y) < 15 and last.z < 0, "the whole walk is found and ends on the floor of Undercity", r.ok and format("%.0f yd, ends at z %.1f", r.length, last.z) or tostring(r.reason))
  local trip = GN.Transport.Check({ map = 0, x = from.x, y = from.y }, { map = 0, x = to.x, y = to.y }, {})
  t.check(trip.ok, "a trip is planned too (its walking legs are checked against the shortcut table)", trip.ok and format("%d legs, %.0f s", #trip.legs, trip.seconds) or tostring(trip.reason))
  -- the zeppelin tower and the city are one tile, which the shortcut table cannot answer: with every walk between them struck out no zeppelin could be used
  local tower = GN.Transport.Check({ map = 0, x = 2062.6, y = 235.3, z = 117.7 }, { map = 0, x = to.x, y = to.y }, { noRides = true, noFlight = true })
  t.check(tower.ok and #tower.legs == 1 and tower.legs[1].kind == "walk", "the walk from the zeppelin tower into Undercity is accepted", tower.ok and format("%.0f yd", tower.legs[1].yards or 0) or tostring(tower.reason))
end)

def("engine", "Stormwind's gryphon master: the route drops off the edge of the stairs instead of walking round", function(t)
  if not GN.Mesh.Has(0) then return t.skip("no mesh") end
  local r = GN.Search.Find(0, { x = -8853.8, y = 540.0, z = 106.7 }, { x = -8793.8, y = 593.4, z = 98.5 }, {})
  local fall
  for i, p in ipairs(r.points or {}) do if p.kind == "drop" then fall = p.z - r.points[i + 1].z end end
  t.check(r.ok and fall and fall > 7 and fall < 11, "it drops about 9 yd to the lower floor", fall and format("%.1f yd", fall) or "no drop")
  t.check(r.ok and r.length < 90, "it is shorter than the 100 yd down the stairs", r.ok and format("%.0f yd", r.length) or tostring(r.reason))
end)

def("engine", "a long route smoothed round its gates only is close to the fully smoothed one, and polishing it stretch by stretch keeps it sound", function(t)
  if not (GN.Gates and GN.Gates.Has(0) and GN.Mesh.Has(0)) then return t.skip("no shortcut table or mesh") end
  local from, to = { x = -8823.4, y = 627.0 }, { x = -14300, y = 500 } -- Stormwind to Booty Bay
  local full = GN.Gates.Route(0, from, to, { refine = "full" })
  local w0 = GN.work()
  local rough = GN.Gates.Route(0, from, to, { refine = "borders" })
  local ms = GN.work() - w0
  if not t.check(full and full.ok and rough and rough.ok, "both routes are found") then return end
  t.check(rough.rough and not full.rough, "the one smoothed round its gates is marked rough")
  t.check(GN.Audit.Path(0, rough.points).off == 0, "it is on the mesh everywhere before any polishing", GN.Audit.Path(0, rough.points).off .. " samples off")
  t.check(rough.length <= full.length * 1.04, "it is at most 4% longer than the fully smoothed one", format("%.0f against %.0f yd, %.0f ms of work", rough.length, full.length, ms))
  local offFull, offRough = GN.Audit.Path(0, full.points).off, GN.Audit.Path(0, rough.points).off
  t.info("samples off the mesh before polishing: %d on the fully smoothed route, %d on the rough one", offFull, offRough)
  local pts, a, saved, n = rough.points, 1, 0, 0
  local first, last = pts[1], pts[#pts]
  while n < 200 do
    n = n + 1
    local res = GN.Gates.Polish(0, pts, a)
    if not res then break end
    if res.points then
      local out = {}
      for i = 1, res.b - res.span - 1 do out[#out + 1] = pts[i] end
      for _, p in ipairs(res.points) do out[#out + 1] = p end
      a = #out
      for i = res.b + 1, #pts do out[#out + 1] = pts[i] end
      pts, saved = out, saved + res.saved
    else
      a = res.b
    end
  end
  t.check(n < 200, "polishing ends", n .. " windows")
  local e = pts[#pts]
  t.check(abs(pts[1].x - first.x) < 0.5 and abs(pts[1].y - first.y) < 0.5 and abs(e.x - last.x) < 0.5 and abs(e.y - last.y) < 0.5, "the ends stay where they were")
  local audit = GN.Audit.Path(0, pts)
  t.check(audit.off == 0, "every sample of the polished route is on the mesh", format("%d of %d off; %.0f yd saved", audit.off, audit.samples, saved))
end)

def("nav", "a quest route does not end on arrival; any other goal does", function(t)
  local N = GN.Nav
  local map, px, py = GN.PlayerWorld()
  if not (map and N) then return t.skip("no position") end
  -- the quest follower stops a quest route when no quest is focused (none is here): it is switched off for this test, so only the arrival rule is seen
  local opts = GN.DB().opts
  local was = opts.quest
  opts.quest = false
  t.cleanup(function() opts.quest = was; N.Stop(true) end)
  N.GoTo(map, px + 4, py, nil, "quest")
  t.sleep(1.5)
  t.check(N.dest and N.dest.src == "quest", "a quest place 4 yd away: the route is still set", N.dest and N.dest.src or "stopped")
  N.GoTo(map, px + 4, py, nil, "go")
  t.sleep(1.5)
  t.check(N.dest == nil, "a plain goal 4 yd away: arrived and ended", N.dest and N.dest.src or "ended")
end)

def("nav", "a walk shorter than the shortcut table's range draws no quick first part", function(t)
  -- Stormwind to Elwynn, 2121 yd: the table's line went 3084 yd through the city and was drawn for a few seconds before the 2244 yd route replaced it
  local N = GN.Nav
  local map, px, py = GN.PlayerWorld()
  if not (map and N and N.Quick and GN.Gates and GN.Gates.Has(map)) then return t.skip("no position or shortcut table") end
  local orig, calls = N.Quick, 0
  t.cleanup(function() N.Quick = orig; N.Stop(true) end)
  N.Quick = function() calls = calls + 1 end
  N.GoTo(map, px - 2000, py, nil, "go")
  t.wait(function() return not N.Planning() and GN.lastRoute ~= nil end, 60)
  t.check(calls == 0, "no quick first part for a 2000 yd walk", calls .. " calls")
  t.check(GN.lastRoute and not GN.lastRoute.provisional, "the route drawn is the searched one")
end)

def("engine", "step limits and deadlines the caller names are kept", function(t)
  -- SaneOpts once dropped every number over the coordinate range (40000), so limit = 300000 and the retry's 300000 became the default 150000
  local o = GN.Search.SaneOpts({ limit = 300000, maxMs = 40000, deadline = 123456 })
  t.check(o.limit == 300000, "a limit of 300000 stays", tostring(o.limit))
  t.check(o.maxMs == 40000, "a time limit of 40000 ms stays", tostring(o.maxMs))
  t.check(o.deadline == 123456, "a deadline over 40000 work milliseconds stays", tostring(o.deadline))
  local big = GN.Search.SaneOpts({ limit = 1e12 })
  t.check(big.limit == 2000000, "a limit beyond the range is pulled to its edge", tostring(big.limit))
  local nan = GN.Search.SaneOpts({ limit = 0 / 0 })
  t.check(nan.limit == nil, "NaN is still dropped", tostring(nan.limit))
end)

def("engine", "a goal with no height over a cave is taken to be in the cave", function(t)
  -- Stranglethorn Vale, Kurzen's Compound: (-11463.2, -926.9) has a cave floor at z 21 and the hilltop above it at z 97. The hilltop is 47 yd shorter to reach, and
  -- used to win. A goal with floors more than 50 yd apart now goes to the lowest one; a goal with a height is left alone.
  local from, to = { x = -11529.7, y = -672.3, z = 33.4 }, { x = -11463.2, y = -926.9 }
  local r = GN.Search.Find(0, from, to, {})
  if not t.check(r.ok, "the route comes back", (not r.ok) and tostring(r.reason) or nil) then return end
  local last = r.points[#r.points]
  t.check(last and last.z < 40, "it ends on the cave floor", last and format("z %.0f", last.z))
  local top = GN.Search.Find(0, from, { x = to.x, y = to.y, z = 97 }, {})
  local tl = top.ok and top.points[#top.points]
  t.check(tl and tl.z > 80, "a goal given at the hilltop height still ends on the hilltop", tl and format("z %.0f", tl.z))
end)

def("engine", "a goal in water under a wall ends on the shore above it, not after a swim round the headland", function(t)
  -- Arathi, Stromgarde Keep: (-1854, -1388) is a water polygon at the foot of the keep's cliff, 41 yd from dry ground at z 40 that the way along the outer wall
  -- reaches in 112 yd. The only linked way into that water was a 683 yd route with about 300 yd of swimming.
  local from, to = { x = -1839.9, y = -1535.3, z = 67.9 }, { x = -1854, y = -1388 }
  local r = GN.Search.Find(0, from, to, {})
  if not t.check(r.ok, "the route comes back", (not r.ok) and tostring(r.reason) or nil) then return end
  local last = r.points[#r.points]
  t.check(r.length < 200 and last and last.z > 20, "it follows the wall and ends above the water", format("%.0f yd, end z %.0f", r.length, last and last.z or -1))
  t.check(r.shore and r.shore > 30 and r.shore < 50, "the route says how far from the goal it ends", tostring(r.shore))
  local swim = GN.Search.Find(0, from, { x = to.x, y = to.y, z = 0.2 }, {})
  t.check(swim.ok and not swim.shore, "a goal given at the water's height is swum to as before", swim.ok and format("%.0f yd", swim.length) or tostring(swim.reason))
end)

def("engine", "a goal in a small closed pit is reached by a jump from the rim, without searching the world", function(t)
  -- Eastern Kingdoms (-9147, 306) to (-9288, 296): 141 yd, the goal in a pit of four polygons about 2 to 4 yd below the ground around it, whose walls are too
  -- steep to climb and that no precomputed drop lands in. It took 450000 steps (4 s of work) to end 6 yd short; now the route runs to the rim and ends with a fall.
  local from, to = { x = -9147.1, y = 305.9 }, { x = -9287.7, y = 295.5 }
  GN.Search.trace = {}
  local r = GN.Search.Find(0, from, to, {})
  local steps = 0
  for _, e in ipairs(GN.Search.trace) do steps = steps + (e.steps or 0) end
  GN.Search.trace = nil
  if not t.check(r.ok, "the route comes back without `nearest`", (not r.ok) and tostring(r.reason) or nil) then return end
  local n = #r.points
  local drop, land = r.points[n - 1], r.points[n]
  t.check(r.enclosed and not r.partial and r.jumped and r.jumped > 0 and r.jumped <= 10, "it ends with a jump onto the goal", tostring(r.jumped))
  t.check(drop and land and drop.kind == "drop" and land.kind == "land", "the last two points are the ledge and the landing", tostring(drop and drop.kind) .. " " .. tostring(land and land.kind))
  t.check(land and sqrt((land.x - to.x) ^ 2 + (land.y - to.y) ^ 2) < 1.5, "the landing is the goal", land and format("%.1f yd off", sqrt((land.x - to.x) ^ 2 + (land.y - to.y) ^ 2)))
  t.check(not r.limited, "and does not claim the limit ended it", tostring(r.limited))
  t.check(steps <= 100000, "in far fewer steps than before (450000)", tostring(steps))
  local a = GN.Audit and GN.Audit.Path and GN.Audit.Path(0, r.points)
  if a then t.check(a.off == 0, "every yard of the walk and both ends of the fall lie on the mesh", tostring(a.off) .. " off of " .. tostring(a.samples)) end
  -- with falls switched off the pit stays closed: refused, or a route to the rim that says it ends short
  local plain = GN.Search.Find(0, from, to, { drops = false })
  t.check(not plain.ok and plain.reason == "unreachable" and plain.enclosed, "with drops off it is refused at once as unreachable", tostring(plain.reason))
  local near = GN.Search.Find(0, from, to, { drops = false, nearest = true })
  t.check(near.ok and near.enclosed and near.partial and near.partial > 2 and near.partial < 12, "with drops off and `nearest` it ends a few yards short and says so", near.partial and format("%.1f yd", near.partial) or "no partial")
  -- a goal that is not enclosed is not touched: Stormwind to Goldshire
  local sw = GN.Search.Find(0, { x = -8800, y = 600 }, { x = -9460, y = 63 }, {})
  t.check(sw.ok and not sw.enclosed and not sw.partial and not sw.jumped, "an ordinary route is unaffected", (not sw.ok) and tostring(sw.reason) or nil)
end)

def("engine", "a goal in a closed patch whose nearest open ground cannot be walked to ends at the closest reachable spot in bounded work (Stranglethorn)", function(t)
  -- Rebel Camp (-11341.9, -216.2, z 75.7) to a quest spot (-11491, 403): the goal lies in a closed patch, the open ground nearest to it is across a bank that cannot
  -- be walked to, and the search for that ground ran to the whole default limit in several stages (859026 steps in all offline). The route that comes back is 710 yd
  -- and ends 6 yd short at the closest spot that could be reached.
  local from, to = { x = -11341.88, y = -216.18, z = 75.7 }, { x = -11491, y = 403 }
  GN.Search.trace = {}
  local r = GN.Search.Find(0, from, to, { nearest = true })
  local steps = 0
  for _, e in ipairs(GN.Search.trace) do steps = steps + (e.steps or 0) end
  local stages = {}
  for _, e in ipairs(GN.Search.trace) do stages[#stages + 1] = format("%d/%s", e.steps or 0, tostring(e.ok)) end
  GN.Search.trace = nil
  if not t.check(r.ok, "a route comes back with `nearest`", (not r.ok) and tostring(r.reason) or nil) then return end
  t.check(r.enclosed and r.partial and r.partial < 15, "it ends a few yards short and says so", r.partial and format("%.1f yd", r.partial) or "no partial")
  t.check(steps <= 150000, "in bounded work (all stages together 859026 steps before)", tostring(steps) .. " in " .. table.concat(stages, " "))
  local a = GN.Audit and GN.Audit.Path and GN.Audit.Path(0, r.points)
  if a then t.check(a.off == 0, "every yard of the walk lies on the mesh", tostring(a.off) .. " off of " .. tostring(a.samples)) end
end)

def("engine", "a route heads toward its goal from the first yards and does not zigzag round a dip in the ground (Dun Morogh)", function(t)
  -- Dun Morogh quest route (-5375.8, -433.2) to (-5197.6, 54.7): 519 yd in a line. The smoothing compared the ground with the straight line between two route
  -- points, so ground that dips between them refused every shortcut: the route left north (70 degrees off the goal) and the styles took different ways
  -- from the other two. The smoothing follows the ground sample by sample now.
  local from, to = { x = -5375.81, y = -433.22 }, { x = -5197.64, y = 54.69 }
  local straight = sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
  local want = math.atan2(to.y - from.y, to.x - from.x)
  for _, style in ipairs({ "fastest", "balanced" }) do
    local r = GN.Search.Find(0, from, to, { style = style })
    if t.check(r.ok, style .. ": the route comes back", (not r.ok) and tostring(r.reason) or nil) then
      -- 11% fastest (564 yd over a 45 degree slope); 15% balanced (591 yd flat around the hill)
      local cap = style == "balanced" and 1.15 or 1.11
      t.check(r.length <= straight * cap, style .. ": no more than " .. format("%.0f%%", (cap - 1) * 100) .. " longer than the straight line", format("%.0f yd of %.0f", r.length, straight))
      -- the first point at least 60 yd out: how far it lies off the goal's bearing
      local p
      for i = 2, #r.points do
        if sqrt((r.points[i].x - from.x) ^ 2 + (r.points[i].y - from.y) ^ 2) >= 60 then p = r.points[i] break end
      end
      if p then
        local off = abs(math.atan2(p.y - from.y, p.x - from.x) - want)
        if off > math.pi then off = 2 * math.pi - off end
        t.check(off < math.rad(50), style .. ": the first 60 yd lead within 50 degrees of the goal", format("%.0f degrees", math.deg(off)))
      end
    end
  end
end)

def("engine", "a route leaves toward its goal when the straight way is walkable (Azurelode Mine to Southshore)", function(t)
  -- Hillsbrad (-985.4, 61.5) to the Southshore quest (-845.7, -580.1): 657 yd in a line. The search put the cost point of each shared edge where the line to the goal
  -- crosses it, which leans toward a few big polygons: the route left 90 degrees off the goal (north, to the road) and then turned east, 719 yd (745 fastest),
  -- while other route engines walk the line in 678 to 734. A cheap search is now run with the edge's middle as well and the cheaper line stands (687 yd).
  local from, to = { x = -985.37, y = 61.5 }, { x = -845.65, y = -580.05 }
  local straight = sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
  local want = math.atan2(to.y - from.y, to.x - from.x)
  for _, style in ipairs({ "fastest", "balanced" }) do
    local t0 = clock()
    local r = GN.Search.Find(0, from, to, { style = style, nearest = true })
    local ms = clock() - t0
    if t.check(r.ok and not r.partial, style .. ": the route reaches the goal", (not r.ok) and tostring(r.reason) or nil) then
      t.info("%s: %.0f yd in %.0f ms%s", style, r.length, ms, r.second and " (the second search won)" or "")
      t.check(r.length <= straight * 1.1, style .. ": no more than 10% longer than the straight line", format("%.0f yd of %.0f", r.length, straight))
      local p
      for i = 2, #r.points do
        if sqrt((r.points[i].x - from.x) ^ 2 + (r.points[i].y - from.y) ^ 2) >= 40 then p = r.points[i] break end
      end
      if p then
        local off = abs(math.atan2(p.y - from.y, p.x - from.x) - want)
        if off > math.pi then off = 2 * math.pi - off end
        t.check(off < math.rad(60), style .. ": the first 40 yd lead within 60 degrees of the goal", format("%.0f degrees", math.deg(off)))
      end
    end
  end
end)

def("engine", "a gap in the precomputed mesh that other engines walk across is bridged (Felwood corpse route)", function(t)
  -- Kalimdor (6087.6, -1288.7) to (7016.1, -2111.5): 1241 yd in a line. The mesh has no polygon across an 11 yd stretch at (6097, -1310): the route was 1923 yd
  -- round it, against 1399 straight across. Bridges.lua lays a thin polygon across gaps like it.
  local from, to = { x = 6087.6, y = -1288.7 }, { x = 7016.1, y = -2111.5 }
  local r = GN.Search.Find(1, from, to, {})
  if not t.check(r.ok, "the route comes back", (not r.ok) and tostring(r.reason) or nil) then return end
  t.check(r.length <= 1650, "and is no more than 33% longer than the straight line", format("%.0f yd of 1241", r.length))
  local a = GN.Audit and GN.Audit.Path and GN.Audit.Path(1, r.points)
  if a then t.check(a.off == 0, "every yard of it lies on the mesh, the bridge included", tostring(a.off) .. " off of " .. tostring(a.samples)) end
end)

def("engine", "a route up a steep face is marked as risky, and a walkable one is taken when there is one (Stranglethorn Cape)", function(t)
  -- (-14399.4, 260.9, z 68.8) to (-14445, 300): the only way in the mesh is straight up a steep polygon of 50 degrees that rises 7.5 yd, which a player cannot walk
  -- (seen in game). The route is still drawn, marked `steepRisk`, so that Nav can say it may not be walkable. Before, nothing marked it.
  local r = GN.Search.Find(0, { x = -14399.35, y = 260.86, z = 68.8 }, { x = -14445, y = 300 }, {})
  if not t.check(r.ok, "a route comes back", (not r.ok) and tostring(r.reason) or nil) then return end
  t.check(r.steepRisk == true, "and it is marked as climbing steep ground", tostring(r.steepRisk))
  t.check(GN.Search.SteepRisk(0, r.points) == true, "walking along its points finds the steep polygon too")
  -- a flat road is not marked: Stormwind to Goldshire
  local sw = GN.Search.Find(0, { x = -8800, y = 600 }, { x = -9460, y = 63 }, {})
  t.check(sw.ok and not sw.steepRisk and GN.Search.SteepRisk(0, sw.points) == false, "an ordinary route is not marked", tostring(sw.steepRisk))
  -- hostile input
  t.check(GN.Search.SteepRisk(0, nil) == false and GN.Search.SteepRisk(0, "x") == false and GN.Search.SteepRisk(0, {}) == false and GN.Search.SteepRisk(0, { {} }) == false, "no points, text and empty tables are no risk")
  local ok = pcall(GN.Search.SteepRisk, 0, { { x = 0 / 0, y = 1 }, { x = 1, y = 2 } })
  t.check(ok, "a point that is not a number raises no error")
  -- reversing the steep climb (going downhill) is a slide, not an uphill climb risk
  local rev = {}
  for i = #r.points, 1, -1 do rev[#rev + 1] = r.points[i] end
  t.check(GN.Search.SteepRisk(0, rev) == false, "going downhill across the same steep polygon is not flagged as a climb risk")
  -- balanced style penalizes uphill steep climbs more strongly than fastest
  local cBal = GN.Search.PathCost(0, r.points, { style = "balanced" })
  local cFast = GN.Search.PathCost(0, r.points, { style = "fastest" })
  t.check(cBal and cFast and cBal > cFast * 1.5, "balanced scores a steep uphill climb much costlier than fastest", format("%.0f vs %.0f", cBal or 0, cFast or 0))
end)

def("engine", "a hill of 40 to 50 degrees is walked, not gone round (Dun Morogh to the Gnomeregan quest)", function(t)
  -- (-5151.7, -148) to (-4925.5, 827.9): 1002 yd in a line. other route engines walk it in 1274 to 1326 yd over hills of 40 to 50 degrees that rise 15 to
  -- 25 yd in a run. The run limit (STEEP_LOOSE, 20 yd) was applied to every polygon of 40 degrees or more, so every way over them was banned: the route was
  -- 3250 yd round by the west coast (12 s offline) and in game the search ran out of steps and ended 250 yd short, after 450000 steps and 1 GB of tiles.
  -- The limit belongs to polygons of 50 degrees and more (the client's walkable limit); 40 to 50 degrees only costs HARD_COST.
  local from, to = { x = -5151.68, y = -148.05 }, { x = -4925.5, y = 827.9 }
  local straight = sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2)
  for _, style in ipairs({ "fastest", "balanced" }) do
    GN.Search.trace = {}
    local t0, kb0 = clock(), collectgarbage("count")
    local r = GN.Search.Find(0, from, to, { style = style, nearest = true })
    local ms = clock() - t0
    local steps = 0
    for _, e in ipairs(GN.Search.trace) do steps = steps + (e.steps or 0) end
    GN.Search.trace = nil
    t.info("%s: %.0f ms wall clock, %d steps, %.0f yd, Lua memory %+.0f MB", style, ms, steps, r.length or 0, (collectgarbage("count") - kb0) / 1024)
    if t.check(r.ok and not r.partial, style .. ": the route reaches the goal", (not r.ok) and tostring(r.reason) or (r.partial and format("%.0f yd short", r.partial)) or nil) then
      t.check(r.length <= straight * 1.4, style .. ": no more than 40% longer than the straight line", format("%.0f yd of %.0f", r.length, straight))
      t.check(steps <= 135000, style .. ": in a bounded number of search steps (the 120000 of the search itself and at most 15000 for the check for steep climbs)", tostring(steps))
    end
  end
end)

def("engine", "a route that needs more than the default step limit is not called cut off", function(t)
  local c = CASES[9] -- Chillwind Camp: 865 yd away, about 120000 steps over the search's stages; the limit for one stage at that distance is about 100000
  local lim = floor(15000 + 100 * sqrt((c[3] - c[5]) ^ 2 + (c[4] - c[6]) ^ 2))
  local r = GN.Search.Find(c[2], { x = c[3], y = c[4] }, { x = c[5], y = c[6] }, { nearest = true, limit = lim, maxMs = 60000 })
  if not t.check(r.ok, "the default-sized search comes back with a route", (not r.ok) and tostring(r.reason) or nil) then return end
  if r.partial and r.partial > 3 then
    t.check(r.limited, "a partial route from it says the limit ended it", tostring(r.limited))
    t.info("limit %d ended the search %.0f yd short; Nav runs it again with 300000", lim, r.partial)
  else
    t.pass("the limit of %d steps a stage was enough (%d steps in all stages)", lim, r.expansions or -1)
  end
  local big = GN.Search.Find(c[2], { x = c[3], y = c[4] }, { x = c[5], y = c[6] }, { nearest = true, limit = 600000, maxMs = 60000 })
  t.check(big.ok and not (big.partial and big.partial > 3), "with 600000 steps it reaches the pin", (not big.ok) and tostring(big.reason) or nil)
end, true)

def("engine", "one deadline covers a whole call", function(t)
  local c = CASES[9]
  local t0 = GN.work() -- the work the job did, not the time it waited for frames
  local r = GN.Search.Find(c[2], { x = c[3], y = c[4] }, { x = c[5], y = c[6] }, { maxMs = 400 })
  local ms = GN.work() - t0
  t.check(not r.ok and r.reason == "limit", "a 400 ms search of a route that needs seconds gives up", tostring(r.reason))
  -- cold tiles decode before the search starts and count against the deadline: allow for them, but several full time limits in a row would show here
  if ms <= 2500 then t.pass("it returned after %.0f ms", ms)
  elseif ms <= 8000 then t.warn("it returned after %.0f ms (limit 400 ms; cold tiles may account for the rest)", ms)
  else t.fail("it returned after %.0f ms for a 400 ms limit", ms) end
end)

-- jobs ---------------------------------------------------------------------------------------------------------------------------
def("jobs", "a job runs in slices and hands back its result", function(t)
  local got, doneCalls = nil, 0
  local frames = 0
  local frame0 = GetTime()
  local job = GN.Run(function()
    local sum = 0
    for i = 1, 60 do
      local t0 = clock()
      while clock() - t0 < 2 do sum = sum + 1 end -- 2 ms of work, 60 times: well over one frame's budget
      GN.Slice()
    end
    return "done", sum > 0
  end, function(ok, a, b) doneCalls = doneCalls + 1; got = { ok, a, b } end)
  local finished = t.wait(function() frames = frames + 1; return doneCalls > 0 end, 20)
  if not t.check(finished, "the job finishes") then GN.Cancel(job) return end
  t.check(got[1] and got[2] == "done" and got[3] == true, "its results reach the callback once", format("%s %s %s", tostring(got[1]), tostring(got[2]), tostring(got[3])))
  t.check(frames > 1, "the work was spread over frames", frames .. " frames, " .. format("%.2f", GetTime() - frame0) .. " s")
end)

def("jobs", "a job can yield through GN.PCall and an error inside it is caught", function(t)
  local frames = 0
  local ok, v = GN.PCall(function() for _ = 1, 3 do coroutine.yield(); frames = frames + 1 end return 7 end)
  t.check(ok and v == 7 and frames == 3, "it yields through and returns the results", tostring(ok) .. " " .. tostring(v) .. " " .. frames)
  local ok2, err = GN.PCall(function() error("inside", 0) end)
  t.check(ok2 == false and err == "inside", "an error comes back as false and the message", tostring(ok2) .. " " .. tostring(err))
  t.check(select(2, GN.PCall(function(a, b) return a + b end, 2, 3)) == 5, "arguments are passed")
end)

def("jobs", "a cancelled job never reports", function(t)
  local called = false
  local job = GN.Run(function() for _ = 1, 100000 do coroutine.yield() end end, function() called = true end)
  t.sleep(0.2)
  GN.Cancel(job)
  t.sleep(0.5)
  t.check(not called, "the callback is not called after Cancel")
  local n = GN.JobInfo()
  t.check(n <= 1, "the job is dropped from the queue", n .. " jobs running (this test is one)")
end)

def("jobs", "a search that is cancelled or finished holds no tiles pinned", function(t)
  local c = CASES[9]
  local from, to = { x = c[3], y = c[4] }, { x = c[5], y = c[6] }
  local before = select(2, GN.Mesh.Pinned())
  local job = GN.Run(function() return GN.Search.Find(c[2], from, to, { maxMs = 60000 }) end, function() end)
  t.wait(function() return select(2, GN.Mesh.Pinned()) > before end, 20)
  local during = select(2, GN.Mesh.Pinned())
  GN.Cancel(job)
  t.sleep(0.3)
  local after = select(2, GN.Mesh.Pinned())
  t.check(during > before, "the search had tiles pinned while it ran", before .. " before, " .. during .. " during")
  t.check(after == before, "Cancel gives them back", before .. " before, " .. after .. " after")
  local r = GN.Search.Find(c[2], from, to, { maxMs = 60000, hold = "garbage" })
  t.check(r and (r.ok or r.reason), "a hold passed in by a caller is ignored", r and tostring(r.reason))
  t.check(select(2, GN.Mesh.Pinned()) == before, "a finished search holds nothing", tostring(select(2, GN.Mesh.Pinned())))
end)

def("jobs", "an error inside a job is reported, not thrown", function(t)
  quiet(t)
  forgetErrors(t, "auto test error")
  local res
  GN.Run(function() error("auto test error", 0) end, function(ok, err) res = { ok, err } end)
  local got = t.wait(function() return res ~= nil end, 5)
  t.check(got and res[1] == false and tostring(res[2]):find("auto test error", 1, true), "done(false, message) is called", res and tostring(res[2]))
end)

def("jobs", "the share of a frame a job takes follows what the frame costs without it", function(t)
  local B = GN.FrameBudget
  local savedOpts = { frameGuard = GN.DB().opts.frameGuard, jobShare = GN.DB().opts.jobShare }
  GN.SetGuard(true); GN.SetJobShare(GN.JOB_SHARE)
  t.check(GN.ramp == nil, "a job does not take more of each frame as it ages")
  t.check(GN.GuardOn() and abs(GN.JobShare() - 0.4) < 1e-9, "the guard is on and takes two fifths of a frame by default", format("%.2f", GN.JobShare()))
  t.check(abs(B(5) - 2) < 1e-9 and abs(B(10) - GN.budget) < 1e-9 and abs(B(16.7) - GN.budget) < 1e-9, "a 200 fps game gives two fifths of its frame, a 100 fps or 60 fps game the budget", format("%.2f, %.2f and %.2f ms", B(5), B(10), B(16.7)))
  t.check(abs(B(33) - GN.budget) < 1e-9, "a 30 fps game gives the budget", format("%.1f ms", B(33)))
  t.check(abs(B(2) - GN.minBudget) < 1e-9, "a very fast game gives the least a job needs (two fifths of 2 ms is under it)", format("%.2f ms", B(2)))
  t.check(B(200) <= GN.budget and B(0) >= GN.minBudget, "it stays between the minimum and the budget", format("%.1f and %.1f ms", B(0), B(200)))
  t.check(GN.budget == 2.5 and GN.minBudget >= 0.5 and GN.minBudget < GN.budget, "the budget is two and a half milliseconds", format("%.1f to %.1f ms", GN.minBudget, GN.budget))
  GN.SetJobShare(0.5)
  t.check(abs(B(4) - 2) < 1e-9 and abs(B(8) - GN.budget) < 1e-9, "a larger share gives more, up to the budget", format("%.2f and %.2f ms", B(4), B(8)))
  GN.SetGuard(false)
  t.check(abs(B(5) - GN.budget) < 1e-9 and abs(B(16.7) - GN.budget) < 1e-9 and abs(B(33) - GN.budget) < 1e-9, "with the guard off the older rule (top up to 20 ms, or a fifth of a longer frame) is never under the budget",
    format("%.1f, %.1f and %.1f ms", B(5), B(16.7), B(33)))
  GN.DB().opts.frameGuard, GN.DB().opts.jobShare = savedOpts.frameGuard, savedOpts.jobShare
end)

def("jobs", "a hitch cuts the next budgets and they come back", function(t)
  local o = GN.DB().opts
  local saved = { frameGuard = o.frameGuard, jobShare = o.jobShare }
  GN.SetGuard(true); GN.SetJobShare(GN.JOB_SHARE)
  local A = GN.AccountFrame
  local function settle() for _ = 1, 400 do A(16.7, 4) end end -- a steady 60 fps game with a job taking 4 ms
  t.cleanup(function() o.frameGuard, o.jobShare = saved.frameGuard, saved.jobShare; settle() end)
  settle()
  local s0, h0, base0, b0 = GN.GuardInfo()
  t.check(s0 == 1 and not GN.Strained(), "a steady game is not strained and cuts nothing", format("scale %.2f", s0))
  t.near(base0, 12.7, 0.2, "the game's own cost is the frame without the job", format("%.2f ms", base0))
  A(70, 4)
  local s1, h1, base1, b1 = GN.GuardInfo()
  t.check(s1 == 0.5 and h1 == h0 + 1, "a 70 ms frame with a job running is a hitch: the scale halves", format("scale %.2f, %d hitches", s1, h1 - h0))
  t.check(b1 < b0 and b1 >= GN.hitchFloor, "the next budget is smaller, and not nothing", format("%.2f ms, was %.2f", b1, b0))
  t.check(base1 <= 2 * base0 + 0.01, "the spike raises the base by no more than double", format("%.1f ms from %.1f", base1, base0))
  t.check(GN.Strained(), "the game is under strain")
  A(70, 4)
  t.check(GN.GuardInfo() == GN.hitchMin, "the scale stops at its lowest", format("%.2f", (GN.GuardInfo())))
  settle()
  t.check(GN.GuardInfo() == 1 and not GN.Strained(), "the scale comes back to whole as frames run steadily")
  A(70, 0)
  t.check(GN.GuardInfo() == 1, "a long frame with no job in it is not the jobs' doing: nothing is cut")
  A(1500, 4)
  t.check(GN.GuardInfo() == 1, "a frame of over a second (a loading screen) is ignored")
  GN.SetGuard(false)
  A(70, 4)
  t.check(GN.GuardInfo() == 1 and not GN.Strained(), "with the guard off nothing is cut and the game is never called strained")
end)

-- Simulate a hostile target on clients with and without readable positions.
def("options", "visible enemy cost is bounded and level-aware", function(t)
  local H, o = GN.Hazards, GN.DB().opts
  local saved = o.avoidEnemies
  t.cleanup(function() o.avoidEnemies = saved end)
  H.SetOn(true)
  swap(t, "UnitIsGhost", function() return false end)
  local lv, dead, swapped = 20, false, false
  swap(t, "UnitLevel", function(u) return u == "player" and 20 or lv end)
  swap(t, "UnitIsEnemy", function(_, u) return u == "target" end)
  swap(t, "UnitIsPlayer", function() return false end)
  swap(t, "UnitIsDeadOrGhost", function() return dead end)
  swap(t, "UnitPosition", function(u)
    local x = u == "player" and 100 or 130
    if swapped then return 200, x, 0, 0 end
    return x, 200, 0, 0
  end)
  -- Resolve the risk function for one simulated route.
  local function field(x)
    local token = H.Snapshot(0, 100, 200, { x = x or 180, y = 200 })
    return H.liveCosts[token], token
  end
  local cost, token = field()
  t.check(cost and cost(130, 200) == 5 and cost(145, 200) > 1 and cost(151, 200) == 1, "risk tapers across cell boundaries")
  local path = { { x = 100, y = 200, z = 0 }, { x = 180, y = 200, z = 0 } }
  local a = GN.Search.PathCost(0, path, { roads = false, comfort = 1 })
  local b = GN.Search.PathCost(0, path, { roads = false, comfort = 1, live = token })
  t.check(a and b and b > a, "finished paths pay the same enemy cost as search edges")
  lv, swapped = 8, true
  local low = field()
  t.check(low and low(130, 200) == 5 and low(145, 200) == 1, "lower level shrinks radius with reversed axes")
  t.check(not field(130), "the intended target is exempt")
  dead = true
  t.check(not field(), "dead creatures are ignored")
  dead = false
  H.SetOn(false)
  t.check(not field(), "switch disables all live penalties")
  H.SetOn(true)
  swap(t, "UnitPosition", function() error("unavailable") end)
  t.check(not field(), "unavailable positions fall back to ordinary routing")
end)

def("options", "the preload's settings and calls take rubbish", function(t)
  local PL = GN.Preload
  local o = GN.DB().opts
  local saved = o.preload
  t.cleanup(function() o.preload = saved end)
  for _, bad in ipairs({ "x", 1, {}, false, 0 / 0 }) do
    local ok, state = pcall(PL.SetOn, bad)
    t.check(ok and state == false and PL.On() == false and o.preload == false, "SetOn(" .. tostring(bad) .. ") is off: only true turns it on", tostring(ok) .. " " .. tostring(state))
  end
  PL.SetOn(true)
  t.check(PL.On() and o.preload == nil, "on is stored as nothing")
  o.preload = "junk"
  t.check(PL.On(), "a saved value other than false means on")
  for _, bad in ipairs({ "x", {}, -1, 0 / 0, 1 / 0, true, false }) do
    local ok, names = pcall(PL.Now, bad)
    t.check(ok and type(names) == "table" and #names == 0, "Now(" .. tostring(bad) .. ") loads nothing and does not fail", tostring(ok) .. " " .. tostring(names))
  end
  local lines = {}
  local say = GN.Print
  GN.Print = function(fmt, ...) lines[#lines + 1] = select("#", ...) > 0 and format(fmt, ...) or tostring(fmt) end
  local ok = pcall(function()
    for _, a in ipairs({ "", "on", "off", "now", "garbage", "on off", "NOW", string.rep("x", 500) }) do GN.Cmd("preload " .. a) end
  end)
  GN.Print = say
  t.check(ok and #lines >= 8, "/gn preload answers every argument with a line", tostring(#lines))
end)

def("options", "the frame guard's settings take rubbish", function(t)
  local o = GN.DB().opts
  local saved = { frameGuard = o.frameGuard, jobShare = o.jobShare }
  for _, bad in ipairs({ "x", {}, -1, 0 / 0, 1 / 0, true, false }) do
    local ok, share, why = pcall(GN.SetJobShare, bad)
    t.check(ok and GN.GoodNumber(share) and share >= GN.JOB_SHARE_MIN and share <= GN.JOB_SHARE_MAX, "SetJobShare(" .. tostring(bad) .. ") leaves a share in range", ok and tostring(share) .. " " .. tostring(why) or tostring(share))
  end
  GN.SetJobShare(9)
  t.check(GN.JobShare() == GN.JOB_SHARE_MAX, "a share above the highest is held at the highest", tostring(GN.JobShare()))
  GN.SetJobShare(0)
  t.check(GN.JobShare() == GN.JOB_SHARE_MIN, "a share below the lowest is held at the lowest", tostring(GN.JobShare()))
  GN.SetJobShare(GN.JOB_SHARE)
  t.check(o.jobShare == nil, "the default is stored as nothing")
  o.jobShare = "junk"
  t.check(GN.JobShare() == GN.JOB_SHARE, "a saved share that is not a number falls back to the default")
  for _, bad in ipairs({ "x", 1, {}, false }) do GN.SetGuard(bad); t.check(GN.GuardOn() == false, "SetGuard(" .. tostring(bad) .. ") is off: only true turns it on") end
  GN.SetGuard(true)
  t.check(GN.GuardOn() and o.frameGuard == nil, "on is stored as nothing")
  local scale, hitches, base, budget = GN.GuardInfo()
  t.check(GN.GoodNumber(scale) and scale > 0 and scale <= 1 and GN.GoodNumber(hitches) and GN.GoodNumber(base) and GN.GoodNumber(budget) and budget > 0, "GuardInfo gives four sane numbers", format("%s %s %s %s", tostring(scale), tostring(hitches), tostring(base), tostring(budget)))
  t.check(type(GN.Strained()) == "boolean", "Strained is a boolean")
  local lines = {}
  local say = GN.Print
  GN.Print = function(fmt, ...) lines[#lines + 1] = select("#", ...) > 0 and format(fmt, ...) or tostring(fmt) end
  local ok = pcall(function()
    for _, a in ipairs({ "", "on", "off", "share", "share x", "share 40", "share 9999", "share -5", "share 25", "nonsense", "\0\1" }) do GN.Cmd("guard " .. a) end
  end)
  GN.Print = say
  o.frameGuard, o.jobShare = saved.frameGuard, saved.jobShare
  t.check(ok and #lines >= 11, "/gn guard answers every kind of argument with a line", tostring(#lines))
end)

-- nav ----------------------------------------------------------------------------------------------------------------------------
local function navPure() return GN.Nav and GN.Nav.Test end

def("nav", "where you stand along a line", function(t)
  local N = navPure()
  if not N then return t.skip("the autopath is not loaded") end
  local line = { { x = 0, y = 0, z = 0 }, { x = 100, y = 0, z = 0 }, { x = 100, y = 100, z = 0 } }
  local off, left, bi = N.along(line, 50, 3)
  t.near(off, 3, 0.01, "3 yd beside the first leg: distance off")
  t.near(left, 150, 0.01, "yards left")
  t.check(bi == 1, "next segment is the first", tostring(bi))
  off, left, bi = N.along(line, 100, 50)
  t.check(abs(off) < 0.01 and abs(left - 50) < 0.01 and bi == 2, "standing on the second leg", format("off %.2f left %.2f segment %s", off, left, tostring(bi)))
end)

def("nav", "the repair target is Nav.REPAIR yd along the line", function(t)
  local N = navPure()
  if not N then return t.skip("the autopath is not loaded") end
  local R = GN.Nav.REPAIR
  local long = { { x = 0, y = 0, z = 10 }, { x = 300, y = 0, z = 40 } }
  local p, tj = N.repairTarget(long, 1, long[1])
  t.check(p and abs(p.x - R) < 0.01 and tj == 1, "inside a 300 yd segment the target is not the far corner", p and format("x %.1f after point %s", p.x, tostring(tj)) or "nil")
  t.check(p and abs(p.z - (10 + 30 * R / 300)) < 0.01, "its height is interpolated", p and format("z %.2f", p.z) or "nil")
  local steps = {}
  for i = 0, 40 do steps[#steps + 1] = { x = i * 10, y = 0, z = 0 } end
  p, tj = N.repairTarget(steps, 2, steps[2])
  local dist = p and sqrt((p.x - steps[2].x) ^ 2 + (p.y - steps[2].y) ^ 2)
  t.check(p and abs(dist - R) < 0.5, "over short segments it adds them up", p and format("%.1f yd from where you stand", dist) or "nil")
  t.check(N.repairTarget(steps, 38, steps[38]) == nil, "with less than Nav.REPAIR yd of line left there is no target (the whole route is planned again)")
end)

def("nav", "a repair joins the walker to the line ahead, not to a corner behind him (Hillsbrad to Alterac)", function(t)
  -- Southshore (-732.5, -524.1) to the quest (107, -1492): the plan runs 437 yd straight to (-353, -742). A walker who took the road 48 yd off it, at (-438.3, -637.7),
  -- was repaired to a point 45 yd along the line, behind his direction of travel: 35 yd south-east, then north-east again (a V, 1133 yd left, the fresh line 1104).
  -- The repair looks Nav.REPAIR yd along now and the search cuts the corner.
  local N = navPure()
  if not N then return t.skip("the autopath is not loaded") end
  local plan = GN.Search.Find(0, { x = -732.48, y = -524.08 }, { x = 107, y = -1492 }, { style = "balanced", nearest = true })
  if not t.check(plan.ok and not plan.partial, "the plan comes back", (not plan.ok) and tostring(plan.reason) or nil) then return end
  local base = plan.points
  local px, py = -438.25, -637.66
  local off, left, bi, q = N.along(base, px, py)
  if not t.check(off and off > 20, "the walker is well off the line", off and format("%.0f yd", off) or "nil") then return end
  local target, tj = N.repairTarget(base, bi, q)
  if not t.check(target, "there is a target ahead") then return end
  local r = GN.Search.Find(0, { x = px, y = py }, target, { style = "balanced", limit = 4000, noCoarse = true, maxMs = 1500 })
  if not t.check(r.ok, "the repair search comes back", (not r.ok) and tostring(r.reason) or nil) then return end
  local new = {}
  for _, pt in ipairs(r.points) do new[#new + 1] = pt end
  for i = tj + 1, #base do new[#new + 1] = base[i] end
  local function len(a) local sum = 0 for i = 1, #a - 1 do sum = sum + sqrt((a[i + 1].x - a[i].x) ^ 2 + (a[i + 1].y - a[i].y) ^ 2) end return sum end
  t.check(len(new) < left + off - 15, "the joined line is no V: clearly shorter than backtracking to the line", format("%.0f yd vs %.0f yd", len(new), left + off))
  t.check(r.expansions <= 4000, "and the longer repair is still a small search", tostring(r.expansions))
  -- the first leg must not lead away from the goal: its bearing within 70 degrees of the bearing to the pin
  local a, b = new[1], new[2]
  local want = math.atan2(-1492 - py, 107 - px)
  local off2 = abs(math.atan2(b.y - a.y, b.x - a.x) - want)
  if off2 > math.pi then off2 = 2 * math.pi - off2 end
  t.check(off2 < math.rad(70), "the first leg leads toward the pin", format("%.0f degrees", math.deg(off2)))
end)

def("nav", "combat, instances and hidden values pause Grand Navigator", function(t)
  local E = GN.Env -- the add-on's own wrappers: the client's globals are never assigned to (that would taint them for the client's own code)
  local saved = { c = E.inCombat, a = E.affecting, i = E.inInstance, s = E.secret }
  t.cleanup(function() E.inCombat, E.affecting, E.inInstance, E.secret = saved.c, saved.a, saved.i, saved.s end)
  local function state(label, expect, expectWhy, combat, inst, kind, secretFn)
    E.inCombat = function() return combat end
    E.affecting = function() return combat end
    E.inInstance = function() return inst, kind end
    E.secret = secretFn or function() return false end
    local r, why = GN.Restricted()
    t.check((r and true or false) == expect and (not expect or why == expectWhy), label, tostring(r) .. " " .. tostring(why))
  end
  state("open world, not fighting", false, nil, false, false, "none")
  state("in combat in the open world", true, "combat", true, false, "none")
  state("in a dungeon", true, "instance", false, true, "party")
  state("in a battleground", true, "instance", false, true, "pvp")
  state("a hidden instance type counts as restricted", true, "instance", false, true, "none", function(v) return v == "none" end)
end)

def("nav", "being carried is told from walking", function(t)
  local N = navPure()
  if not N then return t.skip("the autopath is not loaded") end
  local S, carried = N.sample, N.isCarried
  -- a sample is { time, x, own speed, on a flight path, falling, ui map }
  local function run(label, expectCarried, samples)
    N.resetCarried()
    local now = 1000
    for _, s in ipairs(samples) do now = s[1]; S(now, 0, s[2], 0, s[3], s[4], s[5], s[6]) end
    t.check(carried(now) == expectCarried, label, "carried = " .. tostring(carried(now)))
  end
  run("standing still", false, { { 1000, 0, 0 }, { 1000.6, 0, 0 }, { 1001.2, 0, 0 } })
  run("a boat: 20 yd/s with own speed 0", true, { { 1000, 0, 0 }, { 1000.6, 12, 0 }, { 1001.2, 24, 0 } })
  run("riding a mount: 14 yd/s with own speed 14", false, { { 1000, 0, 14 }, { 1000.6, 8.4, 14 }, { 1001.2, 16.8, 14 } })
  run("walking slowly: 3 yd/s", false, { { 1000, 0, 0 }, { 1001, 3, 0 }, { 1002, 6, 0 } })
  run("falling", false, { { 1000, 0, 0 }, { 1000.6, 12, 0, false, true }, { 1001.2, 24, 0, false, true } })
  run("on a flight path", true, { { 1000, 0, 0, true } })
  run("own speed hidden by the client (secret value): no error, not carried", false, { { 1000, 0, nil }, { 1000.6, 12, nil }, { 1001.2, 24, nil } })
  run("one jump while standing still (the client changing maps at a city's edge) is not a ride", false, { { 1000, 0, 0 }, { 1000.6, 12, 0 }, { 1001.2, 12, 0 }, { 1001.8, 12, 0 } })
  run("jumps back and forth between two maps' conversions are not a ride", false, { { 1000, 0, 0, false, false, 1 }, { 1000.6, 12, 0, false, false, 2 }, { 1001.2, 0, 0, false, false, 1 }, { 1001.8, 12, 0, false, false, 2 } })
  run("fast movement that crosses a change of ui map is not counted", false, { { 1000, 0, 0, false, false, 1 }, { 1000.6, 12, 0, false, false, 2 }, { 1001.2, 24, 0, false, false, 2 } })
  run("a boat is seen again once the ui map stays the same", true, { { 1000, 0, 0, false, false, 1 }, { 1000.6, 12, 0, false, false, 2 }, { 1001.2, 24, 0, false, false, 2 }, { 1001.8, 36, 0, false, false, 2 } })
  N.resetCarried()
  S(1000, 0, 0, 0, 0); S(1000.6, 0, 12, 0, 0); S(1001.2, 0, 24, 0, 0)
  t.check(carried(1003.1) and not carried(1003.4), "it ends 2 s after the last fast movement")
  N.resetCarried()
end)

-- A simulated player for the walk tests -------------------------------------------------------------------------------------------
local sim
local function simStart(t, map, x, y)
  local N = GN.Nav
  if GN.Transport and GN.Transport.Following and GN.Transport.Following() then return false, "a trip is being followed" end
  local saved = {
    dest = N.dest and { map = N.dest.map, x = N.dest.x, y = N.dest.y, z = N.dest.z, src = N.dest.src },
    route = GN.lastRoute, playerWorld = GN.PlayerWorld, unitSpeed = GN.Env.speed, onTaxi = GN.Env.onTaxi, falling = GN.Env.falling,
    has = GN.Transport and GN.Transport.Has, apiRoute = GN.API.Route,
  }
  sim = { map = map, x = x, y = y, speed = 0 }
  GN.PlayerWorld = function() return sim.map, sim.x, sim.y end
  GN.Env.speed = function() return sim.speed end
  GN.Env.onTaxi = function() return false end
  GN.Env.falling = function() return false end
  if GN.Transport then GN.Transport.Has = function() return false end end -- a far pin is walked here, not checked against trips
  N.Stop(true)
  GN.lastRoute = nil
  N.Test.resetCarried()
  t.cleanup(function()
    GN.PlayerWorld, GN.Env.speed, GN.Env.onTaxi, GN.Env.falling = saved.playerWorld, saved.unitSpeed, saved.onTaxi, saved.falling
    if GN.Transport then GN.Transport.Has = saved.has end
    GN.API.Route = saved.apiRoute
    N.Stop(true)
    GN.lastRoute = saved.route
    N.Test.resetCarried()
    if saved.dest then N.GoTo(saved.dest.map, saved.dest.x, saved.dest.y, saved.dest.z, saved.dest.src) end
    sim = nil
  end)
  return true
end

local function simPlace(x, y) sim.x, sim.y = x, y end

-- Sets a destination and waits for the first route; returns it
local function goAndWait(t, x, y, seconds)
  GN.lastRoute = nil
  GN.Nav.GoTo(sim.map, x, y, nil, "go")
  local ok = t.wait(function() return GN.lastRoute and GN.lastRoute.ok end, seconds or 60)
  return ok and GN.lastRoute or nil
end

-- Walks along base from s0 to s1 at speed yd/s; returns the lowest route score seen
local function walk(t, base, s0, s1, speed)
  local s, last, lowest = s0, GetTime(), 100
  sim.speed = speed
  while s < s1 do
    coroutine.yield()
    local now = GetTime()
    s = min(s1, s + speed * (now - last))
    last = now
    local x, y = pointAt(base, s)
    simPlace(x, y)
    if GN.Nav.score and GN.Nav.score < lowest then lowest = GN.Nav.score end
  end
  sim.speed = 0
  return lowest
end

-- a walkable spot 16 to 34 yd from (x, y), or nil
-- A walkable spot beside (x, y). good(sx, sy, z), when given, must also accept it (the easing-back test needs a spot that has a straight walk back
-- to the line: where ground is in the way, the autopath rightly searches).
local function spotBeside(x, y, good)
  for _, dist in ipairs({ 22, 28, 16, 34 }) do
    for k = 0, 11 do
      local a = k * math.pi / 6
      local sx, sy = x + dist * math.cos(a), y + dist * math.sin(a)
      local c = GN.Mesh.Candidates(sim.map, sx, sy, nil, 3)
      if c and #c > 0 and (not good or good(sx, sy, c[1].z)) then return sx, sy end
    end
  end
end

local ARATHI = { 0, -1022.87, -1744.6, -1227.7, -2518.3 }

def("nav", "simulated walk: the line follows you and ends at the pin", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local route = goAndWait(t, ARATHI[4], ARATHI[5])
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local base = route.base
  local total = lineLength(base)
  t.near(total, 817, 0.05, "route length (yd)")
  local n0 = perfCount()
  local lowest = walk(t, base, 0, 250, 25)
  t.check(lowest >= 90, "the route score stays high while you walk it", "lowest " .. tostring(lowest))
  t.check(perfCount() == n0, "no search runs while you stay on the line", (perfCount() - n0) .. " searches")
  local drawn = GN.lastRoute and GN.lastRoute.length
  t.check(drawn and drawn <= total - 200, "the drawn line is trimmed behind you", drawn and format("%.0f yd left of %.0f", drawn, total) or "no route")
  walk(t, base, 250, total - 3, 60)
  local arrived = t.wait(function() return GN.Nav.dest == nil end, 5)
  t.check(arrived, "arriving ends the route")
end)

def("nav", "simulated combat: the line keeps following you and nothing is planned", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local route = goAndWait(t, ARATHI[4], ARATHI[5])
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local base = route.base
  local savedCombat = GN.Env.inCombat
  t.cleanup(function() GN.Env.inCombat = savedCombat end)
  GN.Env.inCombat = function() return true end
  local n0 = perfCount()
  walk(t, base, 0, 150, 25)
  local head = GN.lastRoute and GN.lastRoute.points and GN.lastRoute.points[1]
  t.check(head and abs(head.x - sim.x) < 3 and abs(head.y - sim.y) < 3, "the drawn line starts at the player", head and format("%.1f, %.1f yd off", head.x - sim.x, head.y - sim.y) or "no line")
  -- leaving the line in combat neither repairs nor replans
  local x, y = pointAt(base, 150)
  local sx, sy = spotBeside(x, y)
  if sx then
    simPlace(sx, sy)
    t.wait(function() return false end, 4)
  end
  t.check(perfCount() == n0, "no search runs in combat", (perfCount() - n0) .. " searches")
  t.check(GN.Nav.dest ~= nil, "the destination is kept")
  -- out of combat the usual repair resumes
  GN.Env.inCombat = savedCombat
  if sx then
    local repaired = t.wait(function() return perfCount() > n0 end, 12)
    t.check(repaired, "after combat the repair starts")
  end
end)

def("nav", "simulated walk: leaving the line starts a bounded repair", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local blendWas = GN.Nav.BLEND
  GN.Nav.BLEND = 1e9 -- easing back is off in this test: it is about the repair search, used when the straight way back is blocked
  t.cleanup(function() GN.Nav.BLEND = blendWas end)
  local route = goAndWait(t, ARATHI[4], ARATHI[5])
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local base = route.base
  walk(t, base, 0, 120, 25)
  local x, y = pointAt(base, 120)
  local sx, sy = spotBeside(x, y)
  if not t.check(sx, "a walkable spot beside the line was found") then return end
  local n0 = perfCount()
  simPlace(sx, sy)
  local repaired = t.wait(function() return perfCount() > n0 end, 12)
  if not t.check(repaired, "a search starts within 12 s") then return end
  local p = lastPerf()
  t.check(p.limit == 4000, "it is a repair (step limit 4000)", "limit " .. tostring(p.limit))
  t.check(p.dist <= GN.Nav.REPAIR + 30, "the repair target is near", format("%d yd from you", p.dist))
  local back = t.wait(function() return not GN.Nav.Planning() and GN.Nav.score and GN.Nav.score >= 50 end, 15)
  t.check(back, "the line is back under you afterwards", "score " .. tostring(GN.Nav.score))
end)

-- The line a first search drew in Silverpine (it goes down the hill beside the road: the road costs more to reach from further back); the player takes the road.
-- Repairs joined the walker to a point 45 yd along that line, which lay behind him, so the line grew a loop round the spot and kept growing.
Auto.silverLine = { { 25.71, 573.68, 83.70 }, { 26.69, 556.55, 74.20 }, { 27.92, 554.40, 70.15 }, { 41.40, 546.06, 60.73 }, { 48.14, 542.99, 60.32 }, { 42.31, 533.32, 51.31 },
  { 2.73, 487.09, 46.01 }, { -36.96, 458.18, 58.98 }, { -41.88, 451.82, 58.98 }, { -64.00, 404.98, 72.47 }, { -75.47, 397.03, 68.94 }, { -79.69, 390.67, 67.53 },
  { -99.93, 352.82, 75.05 }, { -118.73, 323.09, 84.18 }, { -127.65, 298.67, 90.79 }, { -136.79, 282.91, 94.01 }, { -154.37, 243.55, 90.49 }, { -170.67, 212.98, 87.88 },
  { -184.29, 211.27, 88.52 }, { -192.00, 213.68, 89.99 }, { -209.85, 209.85, 90.49 }, { -234.94, 192.22, 89.12 }, { -252.35, 161.03, 79.88 }, { -309.80, 103.56, 70.95 },
  { -320.44, 96.73, 69.40 }, { -358.40, 81.56, 54.49 }, { -419.19, -49.37, 56.42 }, { -426.32, -85.33, 54.49 }, { -434.89, -115.28, 54.99 }, { -536.88, -215.69, 51.00 },
  { -661.14, -341.62, 41.59 }, { -746.65, -427.02, 23.50 }, { -767.38, -427.70, 21.89 }, { -774.16, -432.72, 22.43 }, { -775.12, -438.40, 22.17 }, { -855.23, -509.86, 11.56 },
  { -917.12, -544.21, 5.75 } }

def("nav", "simulated walk: taking another way than the line never wraps the line round you", function(t)
  local N = GN.Nav
  local line = {}
  for i, p in ipairs(Auto.silverLine) do line[i] = { x = p[1], y = p[2], z = p[3] } end
  local ok, why = simStart(t, 0, line[1].x, line[1].y)
  if not ok then return t.skip(why) end
  local goal = line[#line]
  local route = goAndWait(t, goal.x, goal.y)
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local road = {}
  for i, p in ipairs(route.base) do road[i] = { x = p.x, y = p.y, z = p.z, kind = p.kind } end -- the way the search finds from here: this is what the walker takes
  -- the drawn line is replaced by the older one, which leaves the road
  route.base, route.points, route.bi, route.length = line, line, 1, lineLength(line)
  t.check(not N.Test.wraps(line), "the older line itself does not wrap")
  local walkTo = min(300, lineLength(road) * 0.5)
  local n0 = perfCount()
  local s, last, wrapped, firstWrap, worstBehind = 0, GetTime(), 0, nil, 0
  sim.speed = 7
  while s < walkTo do
    coroutine.yield()
    local now = GetTime()
    s = min(walkTo, s + 7 * (now - last))
    last = now
    local x, y = pointAt(road, s)
    simPlace(x, y)
    local r = GN.lastRoute
    if r and r.points and #r.points > 1 then
      local w = N.Test.wraps(r.points)
      if w then wrapped = wrapped + 1; firstWrap = firstWrap or s end
    end
  end
  sim.speed = 0
  t.wait(function() return not N.Planning() end, 20)
  local r = GN.lastRoute
  t.info("%d searches ran while the walker covered %d yd", perfCount() - n0, walkTo)
  t.check(wrapped == 0, "the line never doubled back on itself while the walker took the road", wrapped > 0 and (wrapped .. " frames, first after " .. floor(firstWrap or 0) .. " yd of walking") or nil)
  if r and r.points and #r.points > 1 then
    local gx, gy = N.dest and N.dest.x or goal.x, N.dest and N.dest.y or goal.y
    local a, b = r.points[1], r.points[2]
    local px, py = a.x, a.y
    local straight = sqrt((px - gx) ^ 2 + (py - gy) ^ 2)
    t.check(r.length <= 1.25 * straight + 100, "the line left is about as long as the way to the pin", format("%d yd of line for %d yd straight", r.length, straight))
    local nearer = sqrt((b.x - gx) ^ 2 + (b.y - gy) ^ 2) <= straight + 25
    t.check(nearer, "the line's first point is not further from the pin than you are", format("%d vs %d yd", sqrt((b.x - gx) ^ 2 + (b.y - gy) ^ 2), straight))
  end
end)

def("nav", "simulated walk: off the line you are eased back onto it, without a search", function(t)
  local N = GN.Nav
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local route = goAndWait(t, ARATHI[4], ARATHI[5])
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local base = route.base
  walk(t, base, 0, 120, 25)
  local x, y = pointAt(base, 120)
  local ax2, ay2 = pointAt(base, 250)
  local ahead = { ax2, ay2 } -- (no height: the walk only has to stay on continuous ground)
  local sx, sy = spotBeside(x, y, function(cx, cy, cz)
    return N.Test and N.Test.straightWalk and N.Test.straightWalk(sim.map, cx, cy, cz or 0, { x = ahead[1], y = ahead[2] })
  end)
  if not t.check(sx, "a walkable spot beside the line, with a straight walk back to it, was found") then return end
  local n0 = perfCount()
  simPlace(sx, sy)
  t.sleep(1.5)
  local r = GN.lastRoute
  local off = sqrt((sx - x) ^ 2 + (sy - y) ^ 2)
  if not t.check(r and r.points and #r.points > 2, "a line is drawn from where you stand") then return end
  t.check(not r.points[1].wet, "the first point, where you stand beside the line, is not drawn as water")
  local p2 = r.points[2]
  local lead = sqrt((p2.x - sx) ^ 2 + (p2.y - sy) ^ 2)
  if perfCount() ~= n0 then local pf = lastPerf(); t.info("the search that started: limit %s, %s yd from you, straight %s yd", tostring(pf and pf.limit), tostring(pf and pf.dist), tostring(pf and pf.straight)) end
  if perfCount() ~= n0 then
    local b, st = GN.lastRoute and GN.lastRoute.blend, GN.Floor and GN.Floor.state
    t.info("blend state: ok %s, tried to %s,%s; floor known %s z %s; you are %.0f yd off", tostring(b and b.ok), tostring(b and b.tx and floor(b.tx)), tostring(b and b.ty and floor(b.ty)), tostring(st and st.known), tostring(st and st.z and floor(st.z * 10) / 10), off)
  end
  local bl = GN.lastRoute and GN.lastRoute.blend
  t.info("spot beside the line: %.1f, %.1f (line at %.1f, %.1f)", sx, sy, x, y)
  if perfCount() ~= n0 and not (bl and bl.ok) then
    -- no straight walk to the line exists from this spot (ground in the way): the repair search is the right answer there, not a failure
    local st2 = GN.Floor and GN.Floor.state
    local _, why = N.Test.straightWalk(sim.map, sx, sy, st2 and st2.known and st2.z or 0, { x = bl and bl.tx or ahead[1], y = bl and bl.ty or ahead[2] })
    t.warn("a repair search started: the straight walk back to the line was refused (%s; %.0f yd off)", tostring(why), off)
  else
    t.check(perfCount() == n0, "no search was started", (perfCount() - n0) .. " searches")
  end
  t.check(lead >= 18, "the first leg aims at a point of the line well ahead, not at its nearest corner", format("%d yd to it, you are %d yd off the line", lead, off))
  -- the leg must lead on: it may not point back against the way the line runs (the line's own direction there: from 5 yd before to 5 yd after the nearest point)
  local ax, ay = pointAt(base, 115)
  local bx, by = pointAt(base, 125)
  local dot = (p2.x - sx) * (bx - ax) + (p2.y - sy) * (by - ay)
  t.check(dot > 0, "and it leads on along the line", "dot " .. floor(dot))
  t.check(not N.Test.wraps(r.points), "the line does not wrap")
  -- walking along it, the walker is back on the line without a search
  local mx, my = sx, sy
  local s = 0
  sim.speed = 7
  local last = GetTime()
  while s < 80 do
    coroutine.yield()
    local now = GetTime()
    local step = 7 * (now - last)
    last = now
    local q = GN.lastRoute and GN.lastRoute.points and GN.lastRoute.points[2]
    if not q then break end
    local dx, dy = q.x - mx, q.y - my
    local dd = sqrt(dx * dx + dy * dy)
    if dd > 0.5 then mx, my = mx + dx / dd * min(step, dd), my + dy / dd * min(step, dd); simPlace(mx, my) end
    s = s + step
  end
  sim.speed = 0
  t.check(N.score and N.score >= 60, "following the drawn line for 80 yd brings you back to within about 4 yd of the planned one", "score " .. tostring(N.score))
  t.info("%d searches during the whole walk back", perfCount() - n0)
end)

-- The Maclure Vineyards report (2026-12-05 06:33): a pin 100 yd away and a drawn line of 175 yd. The line was made for a start further back; it runs to a corner
-- NNW of the walker before it turns east. He walked the straight way, and every easing back or repair joined him to that corner again.
Auto.maclureLine = { { -9962.2, 36.4, 33.0 }, { -9909.28, 64.53, 32.63 }, { -9881.59, 79.22, 31.93 }, { -9880.78, 79.20, 31.94 }, { -9876.98, 64.00, 32.44 },
  { -9863.76, -32.55, 28.00 }, { -9864.49, -34.07, 27.69 } }

def("nav", "simulated walk: a line made for another start is replaced by a short one", function(t)
  local N = GN.Nav
  local line = {}
  for i, p in ipairs(Auto.maclureLine) do line[i] = { x = p[1], y = p[2], z = p[3] } end
  local ok, why = simStart(t, 0, -9925.4, 47.6)
  if not ok then return t.skip(why) end
  local goal = line[#line]
  local route = goAndWait(t, goal.x, goal.y)
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local road = {}
  for i, p in ipairs(route.base) do road[i] = { x = p.x, y = p.y, z = p.z, kind = p.kind } end -- the straight way a search finds from here: the walker takes it
  local roadLen = lineLength(road)
  t.check(roadLen < 125, "a search from the spot is short", format("%d yd", roadLen))
  -- the old line replaces the drawn one
  route.base, route.points, route.bi, route.length = line, line, 1, lineLength(line)
  local real, calls = GN.API.Route, 0
  GN.API.Route = function(...) calls = calls + 1; return real(...) end -- GN.perf keeps 30 entries: its count stops moving once it is full
  t.cleanup(function() GN.API.Route = real end)
  local s, last, worst, t0 = 0, GetTime(), 0, GetTime()
  sim.speed = 7
  while s < roadLen - 15 do
    coroutine.yield()
    local now = GetTime()
    s = min(roadLen - 15, s + 7 * (now - last))
    last = now
    local x, y = pointAt(road, s)
    simPlace(x, y)
    local r = GN.lastRoute
    if r and r.points and now - t0 > 2 then worst = math.max(worst, lineLength(r.points) - (roadLen - s)) end
  end
  sim.speed = 0
  GN.API.Route = real
  t.check(worst <= 30, "after 2 s the drawn line is never much longer than the way left", format("at most %d yd longer", worst))
  t.check(calls >= 1 and calls <= 3, "by searching the whole route again, not again and again", calls .. " searches")
end)

-- The Wetlands report (2026-12-07 06:16): a quest pin 1334 yd away and a drawn line of 1576 yd, with the walker standing on it. The line was a repaired and
-- eased-back copy of a plan made 1482 yd from the pin; its first stretch runs 130 yd north-east, away from the pin, and comes back. A search from the spot
-- gives 1377 yd. The pin was too far for the short-route rule and the walker was on the line, so nothing ever searched again.
Auto.wetlandsLine = { { -3150.40, -1105.79, 8.95 }, { -3028.39, -1148.54, 8.11 }, { -3007.75, -1178.69, 7.68 }, { -2993.18, -1180.54, 8.21 }, { -2961.81, -1184.53, 9.35 },
  { -3076.81, -1366.64, 10.23 }, { -3092.98, -1557.33, 7.68 }, { -3100.08, -1570.67, 7.68 }, { -3099.95, -1570.87, 7.68 }, { -3094.85, -1578.67, 7.68 },
  { -3074.80, -1670.61, 8.05 }, { -3074.65, -1687.26, 8.00 }, { -3128.61, -1920.29, 7.50 }, { -3128.81, -1920.44, 7.50 }, { -3135.02, -1925.07, 7.50 },
  { -3135.10, -1925.30, 7.51 }, { -3243.02, -2218.67, 21.30 }, { -3263.71, -2354.69, 24.45 }, { -3266.39, -2366.09, 25.35 }, { -3309.00, -2431.00, 19.12 } }

def("nav", "simulated: a long line that follows an old plan a long way round is searched again", function(t)
  local N = GN.Nav
  local line = {}
  for i, p in ipairs(Auto.wetlandsLine) do line[i] = { x = p[1], y = p[2], z = p[3] } end
  local ok, why = simStart(t, 0, line[1].x, line[1].y)
  if not ok then return t.skip(why) end
  local goal = line[#line]
  local route = goAndWait(t, goal.x, goal.y)
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local fresh = lineLength(route.base)
  t.check(fresh < 1480, "a search from the spot is about as long as the way straight on", format("%d yd", fresh))
  t.check(N.dest.baseRatio and N.dest.baseRatio > 1 and N.dest.baseRatio < 1.2, "the plan records how close to straight it came", tostring(N.dest.baseRatio))
  t.info("the plan needed %s ms of work", tostring(N.dest.planMs))
  -- the old line replaces the drawn one, the walker standing on its first point
  local old = lineLength(line)
  t.check(old > fresh + 100, "the old line is much longer", format("%d against %d yd", old, fresh))
  route.base, route.points, route.bi, route.length = line, line, 1, old
  N.dest.freshAt = 0
  local real, calls = GN.API.Route, 0
  GN.API.Route = function(...) calls = calls + 1; return real(...) end
  t.cleanup(function() GN.API.Route = real end)
  local better = t.wait(function() local r = GN.lastRoute; return r and r.points and lineLength(r.points) < fresh + 60 end, 40)
  t.check(better, "the whole route is searched again and the short line replaces it", format("%d yd, %d searches", GN.lastRoute and GN.lastRoute.points and lineLength(GN.lastRoute.points) or -1, calls))
  t.sleep(8)
  GN.API.Route = real
  t.check(calls >= 1 and calls <= 2, "once, not again and again", calls .. " searches")
  -- a search that does not beat the line leaves it, and waits before asking again: the slack is made negative so the good line looks stale
  local slackWas = N.STALE_SLACK
  N.STALE_SLACK = -0.06
  t.cleanup(function() N.STALE_SLACK = slackWas end)
  local keep, n1 = GN.lastRoute, 0
  GN.API.Route = function(...) n1 = n1 + 1; return real(...) end
  N.dest.freshAt = 0
  t.wait(function() return n1 >= 1 and not N.Planning() end, 30)
  t.sleep(3)
  GN.API.Route = real
  t.check(n1 == 1, "a search that finds nothing shorter is run once", n1 .. " searches")
  t.check(GN.lastRoute and lineLength(GN.lastRoute.points) <= lineLength(keep.points) + 4, "and the line stays as it was")
  t.check(N.dest.freshAt and N.dest.freshAt > GetTime() + 30, "it is not asked again for a good while", format("%.0f s", (N.dest.freshAt or 0) - GetTime()))
end)

def("nav", "simulated walk: a plan that fails keeps your line and is tried again", function(t)
  local N = GN.Nav
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local blendWas = GN.Nav.BLEND
  GN.Nav.BLEND = 1e9 -- easing back is off in this test: it is about the repair search, used when the straight way back is blocked
  t.cleanup(function() GN.Nav.BLEND = blendWas end)
  local route = goAndWait(t, ARATHI[4], ARATHI[5])
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local base = route.base
  walk(t, base, 0, 120, 25)
  local x, y = pointAt(base, 120)
  local sx, sy = spotBeside(x, y)
  if not t.check(sx, "a walkable spot beside the line was found") then return end
  local real, calls = GN.API.Route, 0
  GN.API.Route = function(_, _, _, cb) calls = calls + 1; cb({ ok = false, reason = "unreachable", expansions = 1 }); return {} end -- every search says "unreachable"
  t.cleanup(function() GN.API.Route = real end)
  simPlace(sx, sy)
  t.sleep(4)
  local r = GN.lastRoute
  t.check(r and r.ok and r.points and #r.points > 1, "the line is still there after the plans failed")
  t.check(N.dest and (N.dest.misses or 0) >= 1, "the failure was counted", "misses " .. tostring(N.dest and N.dest.misses))
  t.check(calls <= 4, "failed plans are not repeated every few tenths of a second", calls .. " searches in 4 s")
  GN.API.Route = real
  local back = t.wait(function() return not N.Planning() and N.score and N.score >= 50 and N.dest and not N.dest.retryAt end, 40)
  t.check(back, "once searches work again the line is back under you", "score " .. tostring(N.score))
end)

def("nav", "simulated boat ride: nothing is planned until you are set down", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  -- carried: position changes at 15 yd/s while the character's own speed is 0
  local last = GetTime()
  local started = GetTime()
  while GetTime() - started < 2.5 do
    coroutine.yield()
    local now = GetTime()
    sim.y = sim.y - 15 * (now - last); last = now
  end
  t.check(GN.Nav.IsCarried(), "the autopath sees that you are carried")
  local n0 = perfCount()
  GN.lastRoute = nil
  GN.Nav.GoTo(sim.map, ARATHI[4], ARATHI[5], nil, "go")
  t.sleep(1)
  t.check(perfCount() == n0, "a pin set on the boat starts no search", (perfCount() - n0) .. " searches")
  t.check(GN.Nav.dest and GN.Nav.dest.waitLand, "it waits to be planned when you land")
  local landed = t.wait(function() return not GN.Nav.IsCarried() end, 6)
  t.check(landed, "carried ends within 6 s of standing still")
  local ok2 = t.wait(function() return GN.lastRoute and GN.lastRoute.ok end, 60)
  t.check(ok2, "the route is planned once you are set down")
end)

def("nav", "simulated: stopping cancels the search and clears the line", function(t)
  local c = CASES[9]
  local ok, why = simStart(t, c[2], c[3], c[4])
  if not ok then return t.skip(why) end
  GN.lastRoute = nil
  GN.Nav.GoTo(sim.map, c[5], c[6], nil, "go") -- the 2,475 yd walk: a search that takes seconds
  t.sleep(0.4)
  t.check(GN.Nav.Planning(), "a search is running")
  GN.Nav.Stop()
  t.sleep(0.3)
  t.check(not GN.Nav.Planning(), "Stop ends the planning state")
  t.check(GN.Nav.calcSince == nil, "the 'calculating' clock is cleared")
  t.sleep(1)
  local n = GN.JobInfo()
  t.check(n <= 1, "no search job is left running", n .. " jobs running (this test is one)")
  t.check(GN.lastRoute == nil or not GN.lastRoute.ok, "no route appears afterwards")
end)

-- A pin set on the map starts a route; taking the pin away must end it, in the middle of the search and after a ride has taken over the route's destination.
def("nav", "simulated: taking the map pin away ends the route, in a search and in a trip", function(t)
  local c = CASES[9]
  local ok, why = simStart(t, c[2], c[3], c[4])
  if not ok then return t.skip(why) end
  local pinWas = GN.MapPin
  local pin = { map = sim.map, x = c[5], y = c[6] }
  GN.MapPin = function() return pin end
  t.cleanup(function() GN.MapPin = pinWas end)
  GN.lastRoute = nil
  GN.Nav.GoTo(pin.map, pin.x, pin.y, nil, "pin")
  t.sleep(0.4)
  t.check(GN.Nav.Planning() and GN.Nav.dest and GN.Nav.dest.src == "pin", "a search to the pin is running")
  pin = nil
  GN.Dispatch("USER_WAYPOINT_UPDATED")
  t.sleep(0.3)
  t.check(GN.Nav.dest == nil and not GN.Nav.Planning() and GN.DB().dest == nil, "taking the pin away in the middle of the search stops it and forgets the destination")
  t.sleep(1)
  t.check(GN.JobInfo() <= 1 and (GN.lastRoute == nil or not GN.lastRoute.ok), "no search job is left and no route appears afterwards", GN.JobInfo() .. " jobs running (this test is one)")
  pin = { map = sim.map, x = c[5], y = c[6] }
  GN.Nav.GoTo(pin.map, pin.x, pin.y, nil, "pin")
  GN.Nav.GoTo(sim.map, c[5] - 40, c[6], nil, "trip") -- a ride's leg takes over the destination while the pin is still the goal
  t.sleep(0.3)
  pin = nil
  GN.Dispatch("USER_WAYPOINT_UPDATED")
  t.sleep(0.3)
  t.check(GN.Nav.dest == nil and not GN.Nav.Planning() and GN.DB().dest == nil, "taking the pin away in the middle of a trip stops it too")
end)

def("nav", "simulated: a repair that never answers is stopped by the watchdog", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local blendWas = GN.Nav.BLEND
  GN.Nav.BLEND = 1e9 -- easing back is off in this test: it is about the repair search, used when the straight way back is blocked
  t.cleanup(function() GN.Nav.BLEND = blendWas end)
  local route = goAndWait(t, ARATHI[4], ARATHI[5])
  if not t.check(route, "a route is planned", "within 60 s") then return end
  local base = route.base
  walk(t, base, 0, 100, 25)
  local x, y = pointAt(base, 100)
  local sx, sy = spotBeside(x, y)
  if not t.check(sx, "a walkable spot beside the line was found") then return end
  local calls = 0
  local real = GN.API.Route
  GN.API.Route = function() calls = calls + 1; return {} end -- a search whose answer never comes
  simPlace(sx, sy)
  t.wait(function() return calls >= 1 end, 5)
  t.check(calls >= 1, "the repair was started (and hangs)")
  local fired = t.wait(function() return calls >= 2 end, 14)
  GN.API.Route = real
  t.check(fired, "after 8 s the watchdog drops it and plans the whole route again", "search calls: " .. calls)
  local log = GN.DB().log
  local found = false
  for i = #log, max(1, #log - 20), -1 do if log[i].kind == "nav" and log[i].event == "watchdog" then found = true break end end
  t.check(found, "the watchdog is recorded in the log")
end)

-- trip ---------------------------------------------------------------------------------------------------------------------------
local function stopPoint(name, faction)
  local n, id = node(name, faction)
  if not n then return nil end
  return { map = n[1], x = n[2], y = n[3], z = n[4], name = n[5], id = id }
end

-- The API for other addons ---------------------------------------------------------------------------------------------------------
def("api", "an XY to XY route on one map", function(t)
  local A = GN.API
  local from, to = { map = 0, x = -8855, y = 644 }, { map = 0, x = -9464, y = 62 }
  local res
  A.Route(from, to, { log = false }, function(r) res = r end)
  if not t.check(t.wait(function() return res end, 60), "the callback runs", "within 60 s") then return end
  t.check(res.ok, "the route is found", (not res.ok) and tostring(res.reason) or nil)
  t.near(res.length, 909, 0.05, "length (yd)")
  t.check(res.points and #res.points >= 2 and res.points[1].x and res.points[1].z, "points carry x, y and z")
  local sync = A.RouteSync(from, { x = to.x, y = to.y }, { log = false }) -- a destination without a map means the same map
  t.check(sync.ok and abs(sync.length - res.length) < 1, "RouteSync agrees, and a missing map means the same map", sync.ok and format("%.0f yd", sync.length) or tostring(sync.reason))
  local other = A.RouteSync(from, { map = 1, x = 0, y = 0 })
  t.check(not other.ok and other.reason == "other_map", "another map is refused with 'other_map'", tostring(other.reason))
  local bad = A.RouteSync(from, { map = 0, x = "a", y = 1 })
  t.check(not bad.ok and bad.reason == "bad_args", "a bad point is refused with 'bad_args'", tostring(bad.reason))
end)

def("api", "world map lines are clipped, not dropped", function(t)
  local O = GN.Overlay
  t.check(O and O.ClipBox, "the clip function is there")
  if not (O and O.ClipBox) then return end
  -- a flight leg with both ends beyond the map still shows the part that crosses it; one with both ends beyond on one side shows nothing
  local x0, y0, x1, y1 = O.ClipBox(-5000, 0, 5000, 0, 700, 500)
  t.check(x0 and abs(x0 + 700) < 1e-6 and abs(x1 - 700) < 1e-6 and y0 == 0, "a line across the box is cut at its edges")
  t.check(O.ClipBox(-5000, 900, 5000, 900, 700, 500) == nil, "a line beside the box is dropped")
  x0, y0, x1, y1 = O.ClipBox(0, 0, 3000, 0, 700, 500)
  t.check(x0 == 0 and abs(x1 - 700) < 1e-6, "a line from inside to far outside is cut at the edge")
end)

-- seconds on a clock that exists in the client (there is no `os` there)
local function clockSec() return (debugprofilestop and debugprofilestop() or (GetTime() * 1000)) / 1000 end
def("api", "route lines can be solid, dots or dashes", function(t)
  local O = GN.Overlay
  local sp, ph = O.DashSpans(100, 2, "solid", 0)
  t.check(#sp == 1 and sp[1][1] == 0 and sp[1][2] == 100, "solid is one span")
  local function covered(list) local n = 0 for _, e in ipairs(list) do n = n + e[2] - e[1] end return n end
  sp = O.DashSpans(1000, 2, "dashes", 0)
  t.check(covered(sp) / 1000 > 0.55 and covered(sp) / 1000 < 0.7, "dashes cover about 12/19 of a line", format("%.2f", covered(sp) / 1000))
  t.check(#O.DashSpans(100, 2, "dots", 0) == 1, "dots are not dashes: one span for the line")
  -- the same dashes at another zoom: sizes follow the line width, never a fixed number of map units
  local s1, s2 = O.DashSpans(190, 2, "dashes", 0), O.DashSpans(19, 0.2, "dashes", 0)
  t.check(#s1 == 10 and #s2 == 10 and abs(covered(s1) / 190 - covered(s2) / 19) < 1e-9, "dashes scale with the line width", format("%d against %d pieces", #s1, #s2))
  local a, p1 = O.DashSpans(50, 2, "dashes", 0)
  local b = O.DashSpans(50, 2, "dashes", p1)
  t.check(abs(covered(a) + covered(b) - covered(O.DashSpans(100, 2, "dashes", 0))) < 1e-6, "the pattern runs on across a corner", format("%.1f + %.1f", covered(a), covered(b)))
  local many, ph2 = O.DashSpans(1e6, 2, "dashes", 0, 400)
  t.check(#many <= 400 and ph2 >= 0 and ph2 < 40, "a very long stretch is capped and ends", #many .. " spans")
  -- beads: one every 4 line widths, the pattern continuing round a corner
  local bd, bp = O.BeadPositions(100, 2, 0)
  t.check(#bd == 13 and abs(bd[2] - bd[1] - 8) < 1e-9, "dots lie one every 4 line widths", #bd .. " beads")
  local b1, bp1 = O.BeadPositions(30, 2, 0)
  local b2 = O.BeadPositions(70, 2, bp1)
  t.check(#b1 + #b2 == #bd, "the dots run on across a corner", #b1 .. " + " .. #b2 .. " of " .. #bd)
  t.check(#O.BeadPositions(1e8, 2, 0, 300) <= 300, "a very long stretch of dots is capped")
  -- 2026-12-07: a segment whose last bit was too small to move the position looped for ever in a gap and froze the game: every odd input must end at once
  local c0 = clockSec()
  local odd = 0
  for _, len in ipairs({ 0, 1e-9, 1e-7, 0.5, 7.0000001, 123456.789, 99999999.5, 0 / 0, 1 / 0, -5 }) do
    for _, th in ipairs({ 0, 1e-9, 0.24, 1.2, 4, 1e5, 0 / 0 }) do
      for _, phase in ipairs({ 0, 3.7, 1e6 }) do
        odd = odd + #O.DashSpans(len, th, "dashes", phase) + #O.BeadPositions(len, th, phase)
      end
    end
  end
  t.check(clockSec() - c0 < 1, "odd lengths, widths and phases all end at once", format("%d pieces in %.2f s", odd, clockSec() - c0))
  -- the visible part of a zoomed canvas: canvas at 100, 800 (scale 2, so 200, 1600 on screen), a scroll window from 150 to 650 across and 700 to 300 down
  local function fake(l, tp, r, b, sc) return { GetLeft = function() return l end, GetTop = function() return tp end, GetRight = function() return r end, GetBottom = function() return b end, GetEffectiveScale = function() return sc end } end
  local vb = O.VisibleBox({ ScrollContainer = fake(150, 700, 650, 300, 1) }, fake(100, 800, 0, 0, 2))
  t.check(vb and abs(vb[1] + 25) < 1e-6 and abs(vb[2] - 225) < 1e-6 and abs(vb[3] + 650) < 1e-6 and abs(vb[4] + 450) < 1e-6, "the visible part of a zoomed canvas is found in canvas units", vb and format("%.1f..%.1f, %.1f..%.1f", vb[1], vb[2], vb[3], vb[4]) or "nil")
  t.check(O.VisibleBox({}, fake(0, 0, 0, 0, 1)) == nil, "no scroll window gives no box")
  local old = O.Look()
  t.check(O.SetLook("dashes") and O.Look() == "dashes", "the look can be set")
  t.check(not O.SetLook("wavy") and O.Look() == "dashes", "an unknown look is refused")
  local map, px, py = GN.PlayerWorld()
  if map then
    O.Set("look_test", { { x = px, y = py, z = 0 }, { x = px + 40, y = py, z = 0 }, { x = px + 40, y = py + 40, z = 0 } }, { map = map, color = { 1, 1, 1 }, thick = 2, plain = true })
    t.sleep(0.4)
    local nd = O.Stats().mini[2]
    O.SetLook("solid")
    t.sleep(0.4)
    local ns = O.Stats().mini[2]
    t.check(nd >= ns, "a dashed line is drawn from at least as many pieces as a solid one", format("%d against %d", nd, ns))
    O.SetLook("dots")
    t.sleep(0.4)
    t.check(O.Stats().mini[2] == 0 and (O.Stats().beads or 0) > 0, "dots are beads, not line pieces", format("%s lines, %s beads", tostring(O.Stats().mini[2]), tostring(O.Stats().beads)))
    O.SetLook("dashes")
    O.Clear("look_test")
  end
  O.SetLook(old)
end)

def("options", "the dots at the ends of a route on the world map are off by default, saved, and refuse bad input", function(t)
  local O, db = GN.Overlay, GN.DB()
  t.check(O.WorldEnds and O.SetWorldEnds, "the switch exists")
  if not (O.WorldEnds and O.SetWorldEnds) then return end
  local old = db.opts.worldEnds
  t.cleanup(function() db.opts.worldEnds = old end)
  db.opts.worldEnds = nil
  t.check(O.WorldEnds() == false, "off when nothing is saved")
  t.check(O.SetWorldEnds(true) == true and O.WorldEnds() == true and db.opts.worldEnds == true, "on is saved")
  t.check(O.SetWorldEnds(false) == false and O.WorldEnds() == false and db.opts.worldEnds == nil, "off is saved as no value")
  for _, bad in ipairs({ "yes", 1, 0, {}, 0 / 0, math.huge }) do
    local ok, why = O.SetWorldEnds(bad)
    t.check(ok == false and type(why) == "string" and O.WorldEnds() == false, "refused: " .. tostring(bad), tostring(why))
  end
  t.check(O.SetWorldEnds(nil) == false and O.WorldEnds() == false, "refused: nil")
  GN.Cmd("ends on")
  t.check(O.WorldEnds() == true, "/gn ends on switches it on")
  GN.Cmd("ends off")
  t.check(O.WorldEnds() == false, "/gn ends off switches it off")
  GN.Cmd("ends maybe")
  t.check(O.WorldEnds() == false, "/gn ends with an unknown word changes nothing")
end)

def("api", "the right-click menu is short, fills the client's menu object and opens through MenuUtil", function(t)
  local M = GN.Menu
  t.check(M and M.Entries and M.Fill and M.Open, "the menu module is loaded")
  if not M then return end
  local function walk(items, fn) for _, e in ipairs(items) do fn(e); if e.items then walk(e.items, fn) end end end
  local function labels(items) local out = {} walk(items, function(e) if e.text then out[e.text] = e end end) return out end
  local items = M.Entries()
  local L = labels(items)
  t.check(items[1].kind == "title", "the menu starts with a title")
  t.check(#items <= 12, "the menu is short", tostring(#items))
  for _, want in ipairs({ "Show the arrow", "Silent mode", "Options...", "Route info", "Status", "Tests", "Reset all routes" }) do
    t.check(L[want], "has " .. want)
  end
  local bad = 0
  walk(items, function(e)
    if e.kind == "button" and type(e.fn) ~= "function" then bad = bad + 1 end
    if e.kind == "check" and not (type(e.get) == "function" and type(e.set) == "function") then bad = bad + 1 end
    if e.kind == "sub" and not (e.items and #e.items > 0) then bad = bad + 1 end
  end)
  t.check(bad == 0, "every entry can be used", bad .. " broken")
  local oldMinimap = M.MinimapOn()
  M.SetMinimap(not oldMinimap)
  t.check(M.MinimapOn() == not oldMinimap, "the minimap switch flips")
  M.SetMinimap(oldMinimap)
  -- Fill and Open against a recorder shaped like the client's menu object
  local seen = { title = 0, button = 0, check = 0, divider = 0 }
  local function node() local n = {} for _, k in ipairs({ "Title", "Button", "Checkbox", "Divider" }) do n["Create" .. k] = function(self) local key = ({ Title = "title", Button = "button", Checkbox = "check", Divider = "divider" })[k]; seen[key] = seen[key] + 1; return node() end end return n end
  M.Fill(node(), M.Entries())
  t.check(seen.title == 1 and seen.button >= 5 and seen.check == 3 and seen.divider >= 2, "the entries are handed to the client's menu object", format("%d buttons, %d checks", seen.button, seen.check))
  -- check boxes ask the client to keep the menu open
  swap(t, "MenuResponse", { Open = 1, Refresh = 2, Close = 3, CloseAll = 4 })
  local responses = {}
  local function keeper() local n = node(); n.SetResponse = function(_, r) responses[#responses + 1] = r end return n end
  local root = node()
  root.CreateCheckbox = function() return keeper() end
  root.CreateButton = function() return root end -- a submenu's entries land on the same recorder
  M.Fill(root, M.Entries())
  local allRefresh = #responses == 3 -- the arrow, moving the arrow, and silent mode
  for _, r in ipairs(responses) do if r ~= 2 then allRefresh = false end end
  t.check(allRefresh, "every check box answers Refresh, so a click leaves the menu open", #responses .. " answers")
  -- the cursor over a submenu: the client's submenus are parentless frames marked isMenuProxy, and GetOpenMenu gives only the first menu
  local rootMenu = { IsMouseOver = function() return false end }
  local manager = { GetOpenMenu = function() return rootMenu end }
  local function over(...) local list = { ... }; swap(t, "GetMouseFoci", function() return list end); return M.OverMenu(manager) end
  local entry = { GetParent = function() return rootMenu end }
  local sub = { isMenuProxy = true }
  local subEntry = { GetParent = function() return { GetParent = function() return sub end } end }
  t.check(over(rootMenu) and over(entry), "the cursor over the first menu, or an entry hanging from it, is over the menu")
  t.check(over(sub) and over(subEntry), "the cursor over a submenu (a frame with no parent) is over the menu")
  t.check(not over({ GetParent = function() return { GetParent = function() return nil end } end }) and not over() and not over(5, "x", false), "the cursor over anything else, nothing or garbage is not over the menu")
  local opened = false
  local ownerSeen
  swap(t, "MenuUtil", { CreateContextMenu = function(owner, gen) opened = true; ownerSeen = owner; gen(owner, node()) end })
  t.check(M.Open() and opened, "Open uses MenuUtil when the client has it")
  t.check(ownerSeen == UIParent and ownerSeen ~= nil, "the menu belongs to UIParent, so it stays when the arrow hides")
  -- Revision 4 companion API hooks (GrandRadar / HUD bridge)
  local A = GrandNavigatorAPI
  t.check(type(A.OverlayRoutes(0)) == "table", "OverlayRoutes returns a route table")
  t.check(type(A.OverlayLook()) == "string", "OverlayLook returns a route look string")
  local bt = A.BeaconTarget()
  t.check(bt == nil or type(bt) == "table", "BeaconTarget returns nil or a destination table")
  swap(t, "MenuUtil", { CreateContextMenu = function() error("boom") end })
  local ne, nc, ns = #GN.errors, GN.errorCount, #(GN.DB().errors or {})
  local ok = pcall(M.Open)
  t.check(ok, "a menu that fails does not throw")
  -- (the error this test caused is not left in the error list)
  while #GN.errors > ne do table.remove(GN.errors) end
  GN.errorCount = nc
  local saved = GN.DB().errors
  while saved and #saved > ns do table.remove(saved) end
end)

def("api", "CanWalk answers from the tile graph", function(t)
  local A = GN.API
  local a, b = { map = 0, x = -8855, y = 644 }, { map = 0, x = -9464, y = 62 }
  local yes, why = A.CanWalk(a, b)
  if yes == nil and why == "no_data" then return t.skip("no tile graph for this map") end
  -- with no tile decoded the patch of a point is a guess, and Stormwind has walled-off patches: a guess never gives 'cut off'
  GN.Mesh.Drop(0)
  local cold, coldWhy = A.CanWalk(a, b)
  t.check(cold ~= false, "with no tile decoded, Stormwind to Goldshire is not called cut off", tostring(cold) .. " " .. tostring(coldWhy))
  t.check(cold == true or coldWhy == "not_ready", "and the answer is true or not_ready", tostring(cold) .. " " .. tostring(coldWhy))
  GN.Search.Find(0, a, b, { maxMs = 60000 }) -- decodes the two tiles
  yes, why = A.CanWalk(a, b)
  t.check(yes == true, "Stormwind to Goldshire can be walked", tostring(yes) .. " " .. tostring(why))
  local no, reason = A.CanWalk({ map = 0, x = 0, y = 0 }, { map = 1, x = 0, y = 0 })
  t.check(no == nil and reason == "other_map", "two maps are refused", tostring(no) .. " " .. tostring(reason))
end)

def("api", "Current, Aim, Go, Stop and the events", function(t)
  local A = GN.API
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local seen = { route = 0, destination = 0, arrived = 0, last = false }
  local hs = {
    A.On("route", function(snap) seen.route = seen.route + 1; seen.snap = snap end),
    A.On("destination", function(d) seen.destination = seen.destination + 1; seen.last = d end),
    A.On("arrived", function() seen.arrived = seen.arrived + 1 end),
    A.On("route", function() error("a faulty handler must not stop the others") end),
  }
  t.cleanup(function() for _, h in ipairs(hs) do A.Off(h) end end)
  t.check(A.Current() == nil and A.Aim() == nil, "nothing is reported without a destination")
  t.check(select(2, A.Go({ map = 0, x = "a", y = 1 })) == "bad_args", "Go refuses a bad point")
  t.check(A.Go({ map = ARATHI[1], x = ARATHI[4], y = ARATHI[5] }), "Go starts a route")
  t.check(seen.destination == 1 and seen.last and seen.last.src == "api", "the destination event fired with src 'api'")
  local first = A.Current()
  t.check(first and (first.state == "planning" or first.state == "following"), "Current reports the state", first and first.state or "nil")
  t.check(t.wait(function() return GN.lastRoute and GN.lastRoute.ok and not GN.lastRoute.provisional end, 60), "a route is planned", "within 60 s")
  t.check(seen.route >= 1 and seen.snap and seen.snap.points, "the route event carried a snapshot")
  local cur = A.Current()
  if not t.check(cur and cur.state == "following" and cur.points and cur.full, "Current has the points ahead and the planned line", cur and cur.state or "nil") then return end
  t.check(cur.destination.x == ARATHI[4] and cur.map == ARATHI[1], "Current names the destination and the map")
  t.check(#cur.full >= #cur.points and abs(cur.left - lineLength(cur.points)) < 5, "left matches the points", format("%.0f vs %.0f yd", cur.left, lineLength(cur.points)))
  cur.points[1].x = 0 -- a snapshot is a copy
  t.check(GN.lastRoute.points[1].x ~= 0, "the snapshot is a copy")
  walk(t, GN.lastRoute.base, 0, 120, 25)
  local aim = A.Aim()
  t.check(aim and aim.dist > 0 and aim.left > 0 and aim.point, "Aim gives the next point and the distance left", aim and format("%.0f yd to the next point, %.0f left", aim.dist, aim.left) or "nil")
  local after = A.Current()
  t.check(after and after.points[1] and abs(after.points[1].x - sim.x) < 3 and #after.points <= #cur.points and after.left < cur.left - 60, "the points ahead follow the player", after and format("%.0f yd left of %.0f", after.left, cur.left) or "nil")
  t.check(A.Stop(), "Stop ends the route")
  t.check(seen.destination == 2 and seen.last == nil, "the destination event fired with nil")
  t.check(A.Current() == nil and not A.Stop(), "nothing is left afterwards")
  t.check(A.Off(hs[1]) and not A.Off(hs[1]), "Off removes a handler once")
end)

def("api", "SetArrowColor, GetArrowColor and ResetArrowColors", function(t)
  local A = GN.API
  t.cleanup(function() A.ResetArrowColors() end)
  t.check((A.revision or 0) >= 3, "revision 3 is announced", tostring(A.revision))
  local r, g, b = A.GetArrowColor("route"); t.check(r == 1 and g == 0.82 and b == 0.1, "the route arrow starts gold", format("%s %s %s", r, g, b))
  r, g, b = A.GetArrowColor("direct"); t.check(r == 1 and g == 0.5 and b == 0.15, "the direct arrow starts orange")
  t.check(A.SetArrowColor("route", 0, 1, 0) == true, "route: a colour is accepted")
  r, g, b = A.GetArrowColor("route"); t.check(r == 0 and g == 1 and b == 0, "...and read back")
  t.check(A.SetArrowColor("direct", { 0.3, 0.4, 0.5 }) == true and select(2, A.GetArrowColor("direct")) == 0.4, "direct: a table is accepted")
  local ok, why = A.SetArrowColor("wings", 1, 1, 1); t.check(ok == false and why == "bad_kind", "an unknown kind is refused", tostring(why))
  ok, why = A.SetArrowColor(nil, 1, 1, 1); t.check(ok == false and why == "bad_kind", "no kind is refused", tostring(why))
  ok, why = A.SetArrowColor("route", "a", 1, 1); t.check(ok == false and why == "bad_args", "text for a colour is refused", tostring(why))
  r, g, b = A.GetArrowColor("route"); t.check(r == 0 and g == 1 and b == 0, "a refused call leaves the colour as it was")
  t.check(A.GetArrowColor("wings") == nil, "an unknown kind reads as nothing")
  t.check(A.SetArrowColor("route", nil) == true and select(2, A.GetArrowColor("route")) == 0.82, "nil gives one kind its default")
  A.ResetArrowColors()
  r, g, b = A.GetArrowColor("direct")
  t.check(r == 1 and g == 0.5, "ResetArrowColors puts both kinds back")
end)

def("api", "Go is refused in combat", function(t)
  local saved = GN.Env.inCombat
  t.cleanup(function() GN.Env.inCombat = saved end)
  GN.Env.inCombat = function() return true end
  local ok, why = GN.API.Go({ map = 0, x = -9464, y = 62 })
  t.check(not ok and why == "combat", "Go says 'combat'", tostring(ok) .. " " .. tostring(why))
  t.check(select(2, GN.API.Restricted()) == "combat", "Restricted says 'combat'")
end)

def("api", "Go clears on arrival within 10 yd, failed routes, and snapped endpoints", function(t)
  local A, N = GN.API, GN.Nav
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local arrived = 0
  local h = A.On("arrived", function() arrived = arrived + 1 end)
  t.cleanup(function() A.Off(h); N.Stop(true) end)
  t.check((A.revision or 0) >= 5, "revision 5 is announced", tostring(A.revision))
  -- 8 yd away clears immediately under the 10 yd default
  t.check(A.Go({ map = sim.map, x = sim.x + 8, y = sim.y }), "Go accepts a nearby point")
  t.check(N.dest == nil and arrived == 1, "8 yd away arrived immediately under the 10 yd default", tostring(arrived))
  -- Direct-distance arrival clears even when no walking route exists (e.g. failed route indoors)
  t.check(A.Go({ map = sim.map, x = sim.x + 40, y = sim.y, title = "Innkeeper Farley", npcId = 295 }), "Go accepts optional title and npcId")
  t.check(N.dest and N.dest.title == "Innkeeper Farley" and N.dest.npcId == 295, "destination stores title and npcId")
  local bt = A.BeaconTarget()
  t.check(bt and bt.label == "Innkeeper Farley", "BeaconTarget exposes destination title as label")
  if N.job then GN.Cancel(N.job); N.job = nil end
  GN.lastRoute = nil
  N.dest.failed = true
  sim.x = sim.x + 32 -- 8 yd from destination
  t.check(t.wait(function() return N.dest == nil end, 3), "walking within 10 yd clears even a failed route")
  t.check(arrived == 2, "'arrived' fired once more for direct arrival", tostring(arrived))
  -- Reaching the end of a non-provisional snapped route arrives instead of replanning in a loop
  sim.x = ARATHI[2]
  t.check(A.Go({ map = sim.map, x = sim.x + 30, y = sim.y, arrive = 5 }), "Go accepts explicit arrive radius")
  t.check(N.dest and N.dest.arrive == 5, "explicit arrive radius is kept on the destination")
  t.wait(function() return not N.Planning() end, 10)
  local snapPts = { { x = sim.x, y = sim.y, z = 0 }, { x = sim.x + 22, y = sim.y, z = 0 } }
  GN.lastRoute = { ok = true, map = sim.map, points = snapPts, base = snapPts, length = 22, snapTo = 8 }
  sim.x = sim.x + 21 -- 1 yd from snapped route end, 9 yd from raw dest (> 5 yd)
  t.check(t.wait(function() return N.dest == nil end, 3), "reaching a snapped route endpoint clears instead of looping")
  t.check(GN.lastRoute == nil and N.score == nil, "arrival clears the old geometry and route score")
  t.check(arrived == 3, "'arrived' fired for snapped endpoint", tostring(arrived))
  -- Hostile optional metadata is sanitized without error
  sim.x = ARATHI[2]
  t.check(A.Go({ map = sim.map, x = sim.x + 60, y = sim.y, arrive = 0 / 0, npcId = -5, npcName = 123, title = "|cff00ff00Bob|r" }), "hostile metadata does not break Go")
  t.check(N.dest and N.dest.arrive == nil and N.dest.npcId == nil and N.dest.npcName == nil and N.dest.title and not N.dest.title:find("|", 1, true), "bad metadata fields are dropped and title is sanitized")
end)

def("api", "talking to the target NPC clears the destination; unrelated or faraway NPCs do not", function(t)
  local A, N = GN.API, GN.Nav
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local arrived = 0
  local h = A.On("arrived", function() arrived = arrived + 1 end)
  local npcGuid, npcName = nil, nil
  swap(t, "UnitExists", function(u) return u == "npc" and (npcGuid ~= nil or npcName ~= nil) end)
  swap(t, "UnitGUID", function(u) if u == "npc" then return npcGuid end end)
  swap(t, "UnitName", function(u) if u == "npc" then return npcName end end)
  t.cleanup(function() A.Off(h); N.Stop(true) end)
  -- 1. Match by npcId (unrelated NPC does NOT clear; matching npcId DOES clear)
  t.check(A.Go({ map = sim.map, x = sim.x + 35, y = sim.y, npcId = 295, npcName = "Innkeeper Farley" }), "set NPC destination with npcId")
  npcGuid, npcName = "Creature-0-1-0-0-9999-0001", "Random Guard"
  GN.Dispatch("GOSSIP_SHOW")
  t.check(N.dest ~= nil and arrived == 0, "talking to an unrelated NPC keeps the destination")
  npcGuid, npcName = "Creature-0-1-0-0-295-0001", "Innkeeper Farley"
  GN.Dispatch("GOSSIP_SHOW")
  t.check(N.dest == nil and arrived == 1, "talking to the target NPC by npcId clears the destination")
  -- 2. Match by title/name (with <Subtitle> stripped) via MERCHANT_SHOW
  t.check(A.Go({ map = sim.map, x = sim.x + 35, y = sim.y, title = "Brother Danil <General Goods>" }), "set NPC destination with title")
  npcGuid, npcName = "Creature-0-1-0-0-4000-0001", "Other Vendor"
  GN.Dispatch("MERCHANT_SHOW")
  t.check(N.dest ~= nil and arrived == 1, "talking to a different vendor keeps the destination")
  npcGuid, npcName = "Creature-0-1-0-0-152-0001", "Brother Danil"
  GN.Dispatch("MERCHANT_SHOW")
  t.check(N.dest == nil and arrived == 2, "talking to the target NPC by name clears the destination")
  -- 3. Faraway destination with matching npcId is NOT cleared
  t.check(A.Go({ map = sim.map, x = sim.x + 250, y = sim.y, npcId = 295, npcName = "Innkeeper Farley" }), "set faraway NPC destination")
  npcGuid, npcName = "Creature-0-1-0-0-295-0001", "Innkeeper Farley"
  GN.Dispatch("GOSSIP_SHOW")
  t.check(N.dest ~= nil and arrived == 2, "talking to a matching NPC > 80 yd away does not clear the destination")
  -- 4. Bare untitled destination is NOT cleared on NPC talk
  t.check(A.Go({ map = sim.map, x = sim.x + 35, y = sim.y }), "set untitled API destination")
  GN.Dispatch("GOSSIP_SHOW")
  t.check(N.dest ~= nil and arrived == 2, "talking to an NPC does not clear a bare untitled destination")
  -- 5. Secret values and client API errors are guarded cleanly
  t.check(A.Go({ map = sim.map, x = sim.x + 35, y = sim.y, npcId = 295, npcName = "Innkeeper Farley" }), "set NPC destination for secret guard test")
  local origSecret = GN.Env.secret
  t.cleanup(function() GN.Env.secret = origSecret end)
  GN.Env.secret = function(v) return v == "SECRET_SENTINEL" end
  swap(t, "UnitGUID", function() error("protected") end)
  swap(t, "UnitName", function() return "SECRET_SENTINEL" end)
  GN.Dispatch("GOSSIP_SHOW")
  t.check(N.dest ~= nil and arrived == 2, "secret values and throwing UnitGUID are ignored safely")
end)

local function plan(from, to, opts) return GN.Transport.Plan(from, to, opts) end

local function legKinds(res)
  local k = {}
  for _, l in ipairs(res.legs) do k[#k + 1] = l.kind end
  return table.concat(k, ",")
end

local function hasKind(r, kind)
  if not r.ok then return false end
  for _, l in ipairs(r.legs) do if l.kind == kind then return true end end
  return false
end

def("trip", "Alliance: Stormwind to Auberdine uses a ride", function(t)
  local a, b = stopPoint("Stormwind", "A"), stopPoint("Auberdine", "A")
  if not (a and b) then return t.skip("transport data lacks the stops") end
  local r = plan(a, b, { faction = "A", allKnown = true })
  if not t.check(r.ok, "a trip is found", (not r.ok) and tostring(r.reason) or nil) then return end
  local rides = false
  for _, l in ipairs(r.legs) do if l.kind ~= "walk" and l.kind ~= "flight" then rides = true end end
  t.check(rides, "the legs include a boat or another ride", legKinds(r))
  t.check(r.seconds > 300 and r.seconds < 3600, "the time is plausible", format("%.0f s", r.seconds))
  t.info("legs: %s, %.0f s", legKinds(r), r.seconds)
end)

def("trip", "an Alliance trip never uses a Horde ride", function(t)
  local a, b = stopPoint("Orgrimmar", "H"), stopPoint("Undercity", "H")
  if not (a and b) then return t.skip("transport data lacks the stops") end
  local r = plan(a, b, { faction = "A", allKnown = true })
  local used = false
  if r.ok then
    for _, l in ipairs(r.legs) do
      if l.kind == "zeppelin" then used = true end
      for _, h in ipairs(l.hops or {}) do if h.faction == "H" then used = true end end
    end
  end
  t.check(not used, "Orgrimmar to Undercity as an Alliance player has no zeppelin or Horde flight", r.ok and legKinds(r) or tostring(r.reason))
  local h = plan(a, b, { faction = "H", allKnown = true })
  t.check(h.ok, "the same trip as Horde is found", h.ok and legKinds(h) or tostring(h.reason))
  if h.ok then t.check(hasKind(h, "zeppelin") or hasKind(h, "flight"), "and it rides", legKinds(h)) end
end)

def("trip", "the switches remove a kind of ride", function(t)
  local a, b = stopPoint("Stormwind", "A"), stopPoint("Ironforge", "A")
  if not (a and b) then return t.skip("transport data lacks the stops") end
  local with = plan(a, b, { faction = "A", allKnown = true })
  local without = plan(a, b, { faction = "A", allKnown = true, noFlight = true })
  t.check(with.ok, "Stormwind to Ironforge is found", with.ok and legKinds(with) or tostring(with.reason))
  t.check(not hasKind(without, "flight"), "with 'No flights' it has no flight leg", without.ok and legKinds(without) or tostring(without.reason))
end)

def("trip", "a teleport is a ride from wherever you stand", function(t)
  local a, b = stopPoint("Auberdine", "A"), stopPoint("Stormwind", "A")
  if not (a and b) then return t.skip("transport data lacks the stops") end
  local base = plan(a, b, { faction = "A", allKnown = true })
  local tele = { { name = "Teleport: Stormwind", map = b.map, x = b.x, y = b.y, seconds = 15 } }
  local r = plan(a, b, { faction = "A", allKnown = true, teleports = tele })
  if not t.check(r.ok and base.ok, "a trip is found with and without the cast", tostring(r.reason)) then return end
  t.check(r.legs[1].kind == "teleport", "the cast is the first leg", legKinds(r))
  t.check(r.seconds < base.seconds, "and it is quicker than the rides", format("%.0f s against %.0f s", r.seconds, base.seconds))
  t.check(r.legs[1].edge.name == "Teleport: Stormwind", "the leg names the spell")
  local clean = GN.Transport.CleanLeg(r.legs[1])
  t.check(clean.kind == "teleport" and clean.from.name == nil and clean.to.name == "Teleport: Stormwind", "API legs carry the kind and the place")
  t.check(#GN.Transport.Describe(r) == #r.legs and GN.Transport.Describe(r)[1]:find("cast"), "Describe says to cast it")
  local no = plan(a, b, { faction = "A", allKnown = true, teleports = tele, noTeleport = true })
  t.check(not hasKind(no, "teleport"), "noTeleport leaves it out", legKinds(no))
  local no2 = plan(a, b, { faction = "A", allKnown = true, teleports = tele, noRides = true })
  t.check(not hasKind(no2, "teleport"), "so does noRides")
  tele[1].seconds = 5000
  local slow = plan(a, b, { faction = "A", allKnown = true, teleports = tele })
  t.check(not hasKind(slow, "teleport"), "a cast that costs more than the way is not taken", legKinds(slow))
  local junk = plan(a, b, { faction = "A", allKnown = true, teleports = { 5, "x", { map = "a" }, { map = 0, x = 0 / 0, y = 1, seconds = 1 }, { map = 0, x = 1, y = 1, seconds = -1 / 0 } } })
  t.check(junk.ok and not hasKind(junk, "teleport"), "garbage entries are skipped", tostring(junk.reason))
end)

def("trip", "the client's items and spells decide which teleports are offered", function(t)
  local DB = GN.DB()
  local oldBind = DB.bind
  t.cleanup(function() DB.bind = oldBind end)
  local now, known, cd, count = 1000, { [3561] = true, [18960] = true }, {}, { [6948] = 1, [17031] = 0 }
  swap(t, "GetTime", function() return now end)
  swap(t, "IsSpellKnown", function(id) return known[id] == true end)
  swap(t, "C_Spell", nil)
  swap(t, "GetSpellCooldown", function(id) local c = cd[id]; if c then return c[1], c[2] end return 0, 0 end)
  swap(t, "C_Item", nil)
  swap(t, "GetItemCount", function(id) return count[id] or 0 end)
  swap(t, "C_Container", nil)
  swap(t, "GetItemCooldown", function(id) local c = cd[-id]; if c then return c[1], c[2] end return 0, 0 end)
  swap(t, "GetBindLocation", function() return "Goldshire" end)
  swap(t, "UnitIsGhost", function() return false end)
  DB.bind = { map = 0, x = -9400, y = 70, name = "Goldshire" }
  local function names(list) local n = {} for _, e in ipairs(list) do n[#n + 1] = e.name end return table.concat(n, ",") end
  local list = GN.Transport.Teleports()
  t.check(names(list) == "Hearthstone,Teleport: Moonglade", "the Hearthstone and the druid spell; the mage spell needs its rune", names(list))
  t.check(list[1].map == 0 and list[1].x == -9400 and list[1].seconds == 15, "the Hearthstone goes to the bind place", tostring(list[1].seconds))
  count[17031] = 2
  t.check(names(GN.Transport.Teleports()):find("Teleport: Stormwind"), "with a Rune of Teleportation the mage spell is offered")
  cd[-6948] = { 900, 1800 } -- 1,700 s left
  t.check(not names(GN.Transport.Teleports()):find("Hearthstone"), "a Hearthstone cooling down for half an hour is left out")
  cd[-6948] = { 900, 215 }  -- 115 s left
  local near = GN.Transport.Teleports()
  local hs
  for _, e in ipairs(near) do if e.name == "Hearthstone" then hs = e end end
  t.check(hs and hs.seconds == 130, "one that is nearly ready is offered with the wait added", hs and tostring(hs.seconds) or "none")
  swap(t, "GetBindLocation", function() return "Stormwind City" end)
  t.check(not names(GN.Transport.Teleports()):find("Hearthstone"), "a bind name that changed since it was learned means the place is unknown")
  swap(t, "GetBindLocation", function() return "Goldshire" end)
  swap(t, "UnitIsGhost", function() return true end)
  t.check(#GN.Transport.Teleports() == 0, "a ghost casts nothing")
  swap(t, "UnitIsGhost", function() return false end)
  local off = GN.Transport.Toggle("teleport")
  t.cleanup(function() if GN.Transport.Disabled("teleport") then GN.Transport.Toggle("teleport") end end)
  t.check(off and #GN.Transport.Teleports() == 0, "the switch turns them all off")
  GN.Transport.Toggle("teleport")
  DB.bind = { map = "x", x = 0 / 0, y = 1 }
  t.check(GN.Transport.Bind() == nil and not names(GN.Transport.Teleports()):find("Hearthstone"), "a damaged bind record is ignored")
end)

def("trip", "a continent is assumed discovered until its flight map was opened", function(t)
  local T = GN.Transport
  local sw = select(2, node("Stormwind", "A"))
  local kal = select(2, node("Auberdine", "A"))
  local a, b = stopPoint("Stormwind", "A"), stopPoint("Auberdine", "A")
  if not (a and b and sw and kal) then return t.skip("transport data lacks the stops") end
  local db = GN.DB()
  local savedTaxi, savedSeen = db.taxi, db.taxiSeen
  t.cleanup(function() db.taxi, db.taxiSeen = savedTaxi, savedSeen end)
  local function assumed(r) local s = {}; for _, m in ipairs(r.assumed or {}) do s[m] = true end return s end
  db.taxi, db.taxiSeen = {}, nil
  local r = plan(a, b, { faction = "A" })
  local s = assumed(r)
  t.check(s[0] and s[1], "with nothing recorded both continents are assumed", table.concat(r.assumed or {}, ","))
  db.taxi, db.taxiSeen = { [sw] = true }, { [0] = true }
  r = plan(a, b, { faction = "A" })
  s = assumed(r)
  t.check(s[1] and not s[0], "after Eastern Kingdoms was seen only Kalimdor is assumed", table.concat(r.assumed or {}, ","))
  db.taxi, db.taxiSeen = { [sw] = true, [kal] = true }, { [0] = true, [1] = true }
  r = plan(a, b, { faction = "A" })
  s = assumed(r)
  t.check(not s[0] and not s[1], "after both were seen nothing is assumed", table.concat(r.assumed or {}, ","))
  local fp = T.FlightPaths()
  t.check(fp and #fp.known == 2 and #fp.assumed == 0, "the report's flight path list agrees", fp and (#fp.known .. " known, " .. #fp.assumed .. " assumed") or "nil")
end)

def("trip", "the same question gets the same answer", function(t)
  local a, b = stopPoint("Stormwind", "A"), stopPoint("Auberdine", "A")
  if not (a and b) then return t.skip("transport data lacks the stops") end
  local r1 = plan(a, b, { faction = "A", allKnown = true })
  local r2 = plan(a, b, { faction = "A", allKnown = true })
  t.check(r1.ok and r2.ok and abs(r1.seconds - r2.seconds) < 0.01 and legKinds(r1) == legKinds(r2), "two plans agree", r1.ok and format("%.0f s, %s", r1.seconds, legKinds(r1)) or tostring(r1.reason))
end)

def("trip", "every dock's walk point stands on dry mesh at the dock's height", function(t)
  local T, Mesh = GN.Transport, GN.Mesh
  if not (T.Has() and T.data and T.data.docks) then return t.skip("transport data lacks the docks") end
  local bad, checked, off = {}, 0, 0
  for id, d in pairs(T.data.docks) do
    local map, x, y, z = d[1], d[2], d[3], d[4]
    if d[7] then x, y, z = d[7], d[8], d[9] end
    if Mesh.Has(map) and z then
      local c = Mesh.Candidates(map, x, y, z, 12)
      if #c > 0 then
        checked = checked + 1
        local best, bestDz
        for _, e in ipairs(c) do
          local dz = abs(e.z - z)
          if not bestDz or dz < bestDz then best, bestDz = e, dz end
        end
        -- The nearest polygon in height must be dry and within a few yards of the dock's height; otherwise the route starts in the water under the boards.
        if best.water or bestDz > Mesh.OFF_LAYER + 2 then bad[#bad + 1] = format("%s (%s%.1f yd off)", tostring(d[5] ~= "" and d[5] or id), best.water and "water, " or "", bestDz) end
      else
        off = off + 1
      end
    end
  end
  t.check(checked > 0, "docks were checked", off .. " have no mesh within 12 yd")
  -- A warning, not a failure: the walk points are recorded guesses, so a wet one is a data fix (Data.lua walkx/walky/walkz), not a code fault.
  if #bad == 0 then t.pass("every dock walk point is dry and at the dock's height") else t.warn("%d docks have a walk point that is wet or on another floor: %s", #bad, table.concat(bad, "; ")) end
end)

def("trip", "API.Trip returns plain legs", function(t)
  local a, b = stopPoint("Stormwind", "A"), stopPoint("Auberdine", "A")
  if not (a and b) then return t.skip("transport data lacks the stops") end
  local res
  GN.API.Trip(a, b, { faction = "A", allKnown = true }, function(r) res = r end)
  if not t.check(t.wait(function() return res end, 30), "the callback runs", "within 30 s") then return end
  if not t.check(res.ok and res.legs and #res.legs > 0, "a trip is found", (not res.ok) and tostring(res.reason) or nil) then return end
  local l = res.legs[1]
  t.check(l.kind and l.from and l.to and l.from.map and l.to.x and l.seconds, "a leg has kind, from, to and seconds")
  t.check(l.edge == nil and l.a == nil and l.hops == nil, "no planner internals leak out")
  local flat = 0
  for _, leg in ipairs(res.legs) do flat = flat + (leg.seconds or 0) end
  t.check(abs(flat - res.seconds) < 1, "the legs add up to the total", format("%.0f vs %.0f s", flat, res.seconds))
  local bad
  GN.API.Trip({ map = 0 }, b, {}, function(r) bad = r end)
  t.check(bad and bad.reason == "bad_args", "a bad point is refused")
end)

def("trip", "a trip search can be cancelled", function(t)
  local a, b = stopPoint("Stormwind", "A"), stopPoint("Auberdine", "A")
  if not (a and b) then return t.skip("transport data lacks the stops") end
  local called = false
  local job = GN.Transport.Trip({ map = a.map, x = a.x, y = a.y }, { map = b.map, x = b.x, y = b.y }, { faction = "A", allKnown = true }, function() called = true end)
  GN.Cancel(job)
  t.sleep(1.5)
  t.check(not called, "its callback is not called after Cancel")
end)

-- report -------------------------------------------------------------------------------------------------------------------------
-- edge ---------------------------------------------------------------------------------------------------------------------------
-- Input nobody should send, and places nobody should ask for. None of it may throw an error, hang, or leave a route behind: each case ends in a plain
-- answer with a reason. (A regression in the first test is an endless loop, which stops the whole run: that is what it guards against.)
-- Helpers live in the table X: a file may hold only 200 locals, and this one is close.
local X = {}
X.NAN, X.INF = 0 / 0, 1 / 0
-- The client's own functions as they were when this file loaded: a test that assigned to one would taint it for the client's secure code (the nameplate
-- aura layout once failed with "Lua Taint: GrandNavigator" after a run); the env group checks they are still the same objects.
X.clientNames = { "InCombatLockdown", "UnitAffectingCombat", "IsInInstance", "issecretvalue", "GetUnitSpeed", "UnitOnTaxi", "IsFalling", "GetTime", "UnitPosition", "tostring", "pcall",
  "UnitClass", "UnitFactionGroup", "UnitIsGhost", "C_DeathInfo", "C_QuestLog", "C_SuperTrack", "GetQuestUiMapID", "MenuUtil", "DEFAULT_CHAT_FRAME" }
X.clientFns = {}
for _, n in ipairs(X.clientNames) do X.clientFns[n] = _G[n] end
X.A, X.B = { x = -8855, y = 644 }, { x = -9464, y = 62 } -- Stormwind to Goldshire, 909 yd (CASES[1])

-- Calls fn the way a job may (fn can yield); an error fails the test. Returns true and fn's first two results, or false.
function X.safely(t, label, fn, ...)
  local r = { GN.PCall(fn, ...) }
  if not r[1] then t.fail("%s threw: %s", label, tostring(r[2])) return false end
  return true, r[2], r[3]
end

-- A found route that makes sense: finite points, ends near the asked points, a length that adds up. Returns a problem text or nil.
function X.soundRoute(res, from, to, slack)
  local pts = res.points
  if type(pts) ~= "table" or #pts < 1 then return "no points" end
  local sum = 0
  for i, p in ipairs(pts) do
    if not (GN.GoodXY(p.x, p.y) and GN.GoodNumber(p.z)) then return "point " .. i .. " is not a finite number" end
    if i > 1 then sum = sum + sqrt((p.x - pts[i - 1].x) ^ 2 + (p.y - pts[i - 1].y) ^ 2) end
  end
  local a, b = pts[1], pts[#pts]
  slack = slack or 15
  if sqrt((a.x - from.x) ^ 2 + (a.y - from.y) ^ 2) > slack then return "does not start near the start" end
  if sqrt((b.x - to.x) ^ 2 + (b.y - to.y) ^ 2) > slack then return "does not end near the goal" end
  if abs(sum - res.length) > 0.03 * res.length + 2 then return format("its length %.0f does not match its points (%.0f)", res.length, sum) end
  return nil
end

def("edge", "broken points are refused with a reason, never an error or a hang", function(t)
  local good, goal = { x = -8855, y = 644 }, { x = -9464, y = 62 }
  local NAN, INF = X.NAN, X.INF
  local cases = {
    { "nil start", nil, goal }, { "nil goal", good, nil }, { "a number for a point", 5, goal }, { "text coordinates", { x = "a", y = 1 }, goal },
    { "an empty point", {}, goal }, { "NaN x", { x = NAN, y = 644 }, goal }, { "NaN y at the goal", good, { x = -9464, y = NAN } },
    { "start at minus infinity", { x = -INF, y = 0 }, goal }, { "start at plus infinity", { x = INF, y = INF }, goal },
    { "goal at infinity", good, { x = INF, y = 62 } }, { "goal 1e12 yd away", good, { x = 1e12, y = 1e12 } },
    { "both far outside the world", { x = 60000, y = 60000 }, { x = 61000, y = 60000 } },
    { "start in the sea", { x = -8855, y = 30000 }, goal }, { "goal in the sea", good, { x = -9464, y = 30000 } },
  }
  local allowed = { bad_args = true, start_off_mesh = true, goal_off_mesh = true }
  local bad, slow = {}, {}
  for _, c in ipairs(cases) do
    local t0 = clock()
    local ok, res = X.safely(t, c[1], GN.Search.Find, 0, c[2], c[3], {})
    local ms = clock() - t0
    if ok then
      if not (type(res) == "table" and res.ok == false and allowed[res.reason]) then
        bad[#bad + 1] = c[1] .. " gave " .. (type(res) == "table" and (tostring(res.ok) .. "/" .. tostring(res.reason)) or type(res))
      end
      if ms > 1500 then slow[#slow + 1] = format("%s %.0f ms", c[1], ms) end
    end
  end
  t.check(#bad == 0, format("%d broken points are all refused with bad_args, start_off_mesh or goal_off_mesh", #cases), #bad > 0 and table.concat(bad, "; ") or nil)
  if #slow > 0 then t.warn("slow refusals: %s", table.concat(slow, "; ")) end
  -- the loops under it: a coordinate that cannot be counted must not reach the tile loop
  local M = GN.Mesh
  t.check(#M.Candidates(0, -X.INF, 0, nil, 12) == 0 and #M.Candidates(0, NAN, 1, nil, 12) == 0 and #M.Candidates(0, 1e12, 1e12, nil, 12) == 0, "Mesh.Candidates returns nothing for infinity, NaN and 1e12")
end)

def("edge", "options a caller got wrong do not break a search", function(t)
  local NAN, INF = X.NAN, X.INF
  local sets = {
    { "limit NaN", { limit = NAN } }, { "limit -1", { limit = -1 } }, { "limit 0", { limit = 0 } }, { "limit infinity", { limit = INF } }, { "limit as text", { limit = "lots" } },
    { "maxMs NaN", { maxMs = NAN } }, { "maxMs 0", { maxMs = 0 } }, { "maxMs -5", { maxMs = -5 } }, { "maxMs infinity", { maxMs = INF } },
    { "snap 1e9", { snap = 1e9 } }, { "snap -10", { snap = -10 } }, { "snap NaN", { snap = NAN } },
    { "inset NaN", { inset = NAN } }, { "inset 100", { inset = 100 } },
    { "hweight 0", { hweight = 0 } }, { "hweight 1e6", { hweight = 1e6 } }, { "hweight NaN", { hweight = NAN } },
    { "deadline NaN", { deadline = NAN } }, { "drops as text", { drops = "no" } }, { "unknown keys", { frobnicate = true, [1] = "x" } },
  }
  local bad, okN, limited = {}, 0, 0
  local worst = 0
  for _, s in ipairs(sets) do
    local t0 = clock()
    local ok, res = X.safely(t, s[1], GN.Search.Find, 0, X.A, X.B, s[2])
    local ms = clock() - t0
    if ok then
      if ms > worst then worst = ms end
      if type(res) ~= "table" then bad[#bad + 1] = s[1] .. ": no result table"
      elseif res.ok then
        okN = okN + 1
        -- a larger hweight trades length for speed: it may give a longer route, never a shorter one than the recorded 897 yd by much
        if res.length < 897 * 0.95 or res.length > 897 * 1.5 then bad[#bad + 1] = format("%s: length %.0f yd", s[1], res.length) end
      elseif res.reason == "limit" then limited = limited + 1
      else bad[#bad + 1] = s[1] .. ": " .. tostring(res.reason) end
      if ms > 8000 then bad[#bad + 1] = format("%s took %.0f ms", s[1], ms) end
    end
  end
  t.check(#bad == 0, format("%d wrong options each end in a route or 'limit'", #sets), #bad > 0 and table.concat(bad, "; ") or nil)
  t.info("%d found the 897 yd route, %d stopped at the limit they were given; the slowest took %.0f ms", okN, limited, worst)
end)

def("edge", "a map without data is answered with no_data", function(t)
  local bad = {}
  local maps = { 99, -1, 2, "0", false, X.NAN, 1e9 }
  for i = 1, #maps do
    local ok, res = X.safely(t, "map " .. tostring(maps[i]), GN.Search.Find, maps[i], X.A, X.B, {})
    if ok and not (res.ok == false and res.reason == "no_data") then bad[#bad + 1] = tostring(maps[i]) .. " -> " .. tostring(res.reason) end
  end
  local ok, res = X.safely(t, "map nil", GN.Search.Find, nil, X.A, X.B, {})
  if ok and not (res.ok == false and res.reason == "no_data") then bad[#bad + 1] = "nil -> " .. tostring(res.reason) end
  t.check(#bad == 0, "maps 99, -1, 2, '0', false, NaN, 1e9 and nil give no_data", #bad > 0 and table.concat(bad, "; ") or nil)
  t.check(GN.Mesh.Has(99) == false and GN.Mesh.Has(nil) == false, "Mesh.Has says no for a map it does not know")
end)

def("edge", "every public call survives garbage arguments", function(t)
  local A, NAN, INF = GN.API, X.NAN, X.INF
  t.cleanup(function() GN.API.Untrack("auto test") end) -- a tracker given a usable target must not outlive the test
  local noop = function() end
  local here = { map = 0, x = -8855, y = 644 }
  local there = { map = 0, x = -9464, y = 62 }
  local function why(r) return type(r) == "table" and tostring(r.reason) or type(r) end
  local function two(a, b) return tostring(a) .. "/" .. tostring(b) end
  local list = {
    { "RouteSync(5, 6)", function() return why(A.RouteSync(5, 6)) end, "bad_args" },
    { "RouteSync with options as text", function() return why(A.RouteSync(here, there, "text")) end, "bad_args" },
    { "RouteSync to NaN", function() return why(A.RouteSync(here, { map = 0, x = NAN, y = 1 })) end, "bad_args" },
    { "RouteSync to infinity", function() return why(A.RouteSync(here, { map = 0, x = INF, y = 1 })) end, "bad_args" },
    { "RouteSync from a point without a map", function() return why(A.RouteSync({ x = 1, y = 1 }, there)) end, "bad_args" },
    { "RouteSync with a text map", function() return why(A.RouteSync({ map = "0", x = 1, y = 1 }, there)) end, "bad_args" },
    { "RouteSync on a map without data", function() return why(A.RouteSync({ map = 99, x = 1, y = 1 }, { map = 99, x = 5, y = 5 })) end, "no_data" },
    { "RouteSync to another map", function() return why(A.RouteSync(here, { map = 1, x = 0, y = 0 })) end, "other_map" },
    { "RouteSync without anything", function() return why(A.RouteSync()) end, { "no_position", "bad_args" } },
    { "Route with a callback that is no function", function() local job = A.Route(here, there, { log = false }, "text"); A.Cancel(job); return type(job) end, "table" },
    { "Route to nothing", function() local got; A.Route(here, nil, nil, function(r) got = r end); return why(got) end, "bad_args" },
    { "Go()", function() return two(A.Go()) end, "false/bad_args" },
    { "Go(5)", function() return two(A.Go(5)) end, "false/bad_args" },
    { "Go to NaN", function() return two(A.Go({ map = 0, x = NAN, y = 1 })) end, "false/bad_args" },
    { "Go to infinity", function() return two(A.Go({ map = 0, x = 1, y = INF })) end, "false/bad_args" },
    { "Go with a text map", function() return two(A.Go({ map = "0", x = 1, y = 1 })) end, "false/bad_args" },
    { "Go on a map without data", function() return two(A.Go({ map = 99, x = 1, y = 1 })) end, "false/no_data" },
    { "Track without an id", function() return two(A.Track(nil, there)) end, "nil/bad_args" },
    { "Track to NaN", function() return two(A.Track("auto test", { map = 0, x = NAN, y = 1 })) end, "nil/bad_args" },
    { "Track with options as a number", function() return two(A.Track("auto test", there, 5)) end, "nil/bad_args" },
    { "Untrack(nil) and an unknown id", function() A.Untrack(nil); A.Untrack("never tracked"); return "done" end, "done" },
    { "Aim for an unknown id", function() return tostring(A.Aim("never tracked")) end, "nil" },
    { "SetArrowColor with nothing", function() return two(A.SetArrowColor()) end, "false/bad_kind" },
    { "SetArrowColor to NaN", function() return two(A.SetArrowColor("route", NAN, 1, 1)) end, "false/bad_args" },
    { "SetArrowColor to infinity", function() return two(A.SetArrowColor("direct", 1, INF, 1)) end, "false/bad_args" },
    { "SetArrowColor with a function for route", function() return two(A.SetArrowColor("route", noop)) end, "false/bad_args" },
    { "GetArrowColor with nothing", function() return tostring(A.GetArrowColor()) end, "nil" },
    { "On with an unknown event", function() return tostring(A.On("nope", noop)) end, "nil" },
    { "On with something that is no function", function() return tostring(A.On("route", 5)) end, "nil" },
    { "Off(nil) and Off(a stranger)", function() return two(A.Off(nil), A.Off({})) end, "false/false" },
    { "Where with nothing, text, NaN and the sea", function() return tostring(#A.Where() + #A.Where("x", "y") + #A.Where(0, NAN, 1) + #A.Where(0, 0, 30000)) end, "0" },
    { "Covers with nothing, infinity and an unknown map", function() return two(A.Covers(), A.Covers(0, INF, INF)) .. "/" .. tostring(A.Covers(99, 0, 0)) end, "false/false/false" },
    { "Covers over Stormwind", function() return tostring(A.Covers(0, here.x, here.y)) end, "true" },
    { "CanWalk()", function() return two(A.CanWalk()) end, "nil/bad_args" },
    { "CanWalk to NaN", function() return two(A.CanWalk(here, { map = 0, x = NAN, y = 0 })) end, "nil/bad_args" },
    { "CanWalk on a map without data", function() return two(A.CanWalk({ map = 99, x = 1, y = 1 }, { map = 99, x = 2, y = 2 })) end, "nil/no_data" },
    { "CanWalk to another map", function() return two(A.CanWalk(here, { map = 1, x = 0, y = 0 })) end, "nil/other_map" },
    { "CanWalk to where you stand", function() return two(A.CanWalk(here, here)) end, "true/nil" },
    { "ToWorld and ToMap with garbage", function() return two(A.ToWorld(), A.ToWorld("a", "b", "c")) .. "/" .. two(A.ToMap(), A.ToMap("a", "b", "c")) end, "nil/nil/nil/nil" },
    { "ToWorld with NaN", function() return tostring(A.ToWorld(1415, NAN, 0.5)) end, "nil" },
    { "ToMap with NaN", function() return tostring(A.ToMap(0, NAN, 1)) end, "nil" },
    { "Cancel with a string, a number, nothing and a table", function() A.Cancel("x"); A.Cancel(5); A.Cancel(); A.Cancel({}); return "done" end, "done" },
    { "Trip()", function() return tostring((A.Trip())) end, "nil" },
    { "Trip(5, 6, 7, 8)", function() return tostring((A.Trip(5, 6, 7, 8))) end, "nil" },
    { "Trip to NaN", function() local got; A.Trip(here, { map = 0, x = NAN, y = 1 }, {}, function(r) got = r end); return why(got) end, "bad_args" },
    { "Trip with options as text", function() local got; A.Trip(here, there, "text", function(r) got = r end); return why(got) end, "bad_args" },
    { "HasData with nothing, text and an unknown map", function() return two(A.HasData(), A.HasData("x")) .. "/" .. tostring(A.HasData(99)) end, "false/false/false" },
  }
  local bad = {}
  for _, c in ipairs(list) do
    local ok, got = X.safely(t, c[1], c[2])
    if ok then
      local want, fine = c[3], false
      if type(want) == "table" then for _, w in ipairs(want) do if got == w then fine = true end end else fine = got == want end
      if not fine then bad[#bad + 1] = format("%s gave %s, wanted %s", c[1], tostring(got), type(want) == "table" and table.concat(want, " or ") or want) end
    end
  end
  t.check(#bad == 0, format("%d calls with bad arguments answer as documented", #list), #bad > 0 and table.concat(bad, "; ") or nil)
end)

def("edge", "a pin where you stand, or a few yards away, gives a short route", function(t)
  local bad, lens = {}, {}
  for _, d in ipairs({ 0, 1, 2, 5, 12 }) do
    local to = { x = X.A.x - d, y = X.A.y }
    local ok, res = X.safely(t, d .. " yd", GN.Search.Find, 0, X.A, to, {})
    if ok then
      if not (res.ok and res.length and res.length <= d * 1.6 + 1 and #res.points >= 1) then bad[#bad + 1] = format("%d yd: %s", d, res.ok and format("%.1f yd long", res.length) or tostring(res.reason)) end
      lens[#lens + 1] = res.ok and format("%d yd -> %.1f", d, res.length) or format("%d yd -> %s", d, tostring(res.reason))
    end
  end
  t.check(#bad == 0, "0, 1, 2, 5 and 12 yd apart each give a route about as long as the gap", #bad > 0 and table.concat(bad, "; ") or nil)
  t.info("%s", table.concat(lens, ", "))
  local ok, there = X.safely(t, "back", GN.Search.Find, 0, X.B, X.A, {})
  local ok2, forth = X.safely(t, "forth", GN.Search.Find, 0, X.A, X.B, {})
  if ok and ok2 and there.ok and forth.ok then t.check(abs(there.length - forth.length) < 0.05 * forth.length + 3, "the way back is about as long as the way there", format("%.0f vs %.0f yd", there.length, forth.length)) end
end)

def("edge", "ground the mesh cannot join is answered, and the same both ways", function(t)
  -- Teldrassil and Darkshore are both on Kalimdor with the sea between them: nothing walks from one to the other
  local tel, dar = { map = 1, x = 9950, y = 900 }, { map = 1, x = 6341, y = 558 }
  local function ask(a, b)
    local res, t0 = nil, GetTime()
    local job = GN.API.Route(a, b, { log = false }, function(r) res = r end)
    if not t.wait(function() return res end, 120) then GN.Cancel(job) return nil, GetTime() - t0 end
    return res, GetTime() - t0
  end
  local a, ta = ask(tel, dar)
  local b, tb = ask(dar, tel)
  if not t.check(a and b, "both questions are answered", "within 120 s each") then return end
  local allowed = { unreachable = true, limit = true, goal_off_mesh = true, start_off_mesh = true }
  t.check(a.ok == false and allowed[a.reason], "Teldrassil to Darkshore finds no walk", tostring(a.ok) .. " " .. tostring(a.reason))
  t.check(b.ok == false and allowed[b.reason], "Darkshore to Teldrassil finds no walk", tostring(b.ok) .. " " .. tostring(b.reason))
  t.info("there: %s after %.1f s (%d steps); back: %s after %.1f s (%d steps)", tostring(a.reason), ta, a.expansions or 0, tostring(b.reason), tb, b.expansions or 0)
  t.info("work done: %.1f s there, %.1f s back (a frame gives a search about a fifth of its time, so about five times as long on the clock)", (a.ms or 0) / 1000, (b.ms or 0) / 1000)
  if a.reason ~= b.reason then t.info("the two directions answer differently: from the island the search uses up all its ground (unreachable), from the mainland it cannot prove it within its step limit (limit)") end
  local work = math.max(a.ms or 0, b.ms or 0) / 1000
  if work > 4 then t.warn("a pin on ground that cannot be walked to costs %.1f s of work to refuse (about %.0f s on the clock at a fifth of each frame)", work, work * 5) end
end, true)

-- Nav: awkward destinations, with a simulated player ----------------------------------------------------------------------------
def("edge", "simulated: a pin where you stand ends at once as arrived", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local arrived = 0
  local h = GN.API.On("arrived", function() arrived = arrived + 1 end)
  t.cleanup(function() GN.API.Off(h) end)
  GN.Nav.GoTo(sim.map, sim.x + 1, sim.y, nil, "go")
  t.check(t.wait(function() return GN.Nav.dest == nil end, 10), "the destination is cleared", "within 10 s")
  t.check(arrived == 1, "'arrived' fired once", tostring(arrived))
  t.check(GN.lastRoute == nil or not GN.lastRoute.ok, "no route is left behind")
end)

def("edge", "simulated: a destination that is not a point is refused and the old one stays", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local N = GN.Nav
  N.GoTo(sim.map, ARATHI[4], ARATHI[5], nil, "go")
  local refused = {}
  for _, c in ipairs({ { "NaN", sim.map, X.NAN, 5 }, { "infinity", sim.map, 5, X.INF }, { "no map", nil, 5, 5 }, { "a text map", "0", 5, 5 }, { "text coordinates", sim.map, "a", "b" }, { "beyond the world", sim.map, 60000, 60000 } }) do
    local ok1, a, b = X.safely(t, c[1], N.GoTo, c[2], c[3], c[4], nil, "go")
    if ok1 and not (a == false and b == "bad_args") then refused[#refused + 1] = c[1] .. " gave " .. tostring(a) .. "/" .. tostring(b) end
  end
  t.check(#refused == 0, "six bad destinations are each refused with bad_args", #refused > 0 and table.concat(refused, "; ") or nil)
  t.check(N.dest and N.dest.x == ARATHI[4] and GN.DB().dest and GN.DB().dest.x == ARATHI[4], "the earlier destination, and the saved one, are untouched")
  t.check(t.wait(function() return GN.lastRoute and GN.lastRoute.ok end, 60), "its route is still planned", "within 60 s")
  -- a damaged save is dropped, not replayed: the check at login uses the same rule
  t.check(not (GN.GoodNumber(X.NAN) or GN.GoodXY(1, X.INF) or GN.GoodXY("1", 1) or GN.GoodXY(nil, 1)), "GoodXY rejects NaN, infinity, text and nil")
  t.check(GN.GoodXY(-8855, 644) and GN.GoodXY(0, 0) and GN.GoodNumber(-1500), "GoodXY accepts real coordinates")
  -- the saved file: NaN and infinity are removed from every depth, real numbers stay
  local sample = { a = 1, b = X.NAN, c = { d = X.INF, e = -X.INF, f = 2.5, g = { h = X.NAN, i = 0 } }, 7, X.NAN, 9 }
  local removed = GN.Scrub(sample)
  t.check(removed == 5 and sample.a == 1 and sample.b == nil and sample.c.d == nil and sample.c.e == nil and sample.c.f == 2.5 and sample.c.g.h == nil and sample.c.g.i == 0
    and sample[1] == 7 and sample[2] == nil and sample[3] == 9, "Scrub removes NaN and infinity at every depth and keeps real numbers", "removed " .. removed)
  local loop = { v = 1 }
  loop.self = loop
  t.check(GN.Scrub(loop) == 0, "Scrub copes with a table that contains itself")
end)

def("edge", "simulated: a pin in the sea ends with a reason and no route", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local N = GN.Nav
  for _, c in ipairs({ { "in the western sea", sim.x, 30000 }, { "in the eastern sea", sim.x, -30000 } }) do
    GN.lastRoute = nil
    N.GoTo(sim.map, c[2], c[3], nil, "go")
    local ended = t.wait(function() local cur = GN.API.Current(); return not N.Planning() and cur and cur.state == "failed" end, 60)
    local cur = GN.API.Current()
    t.check(ended, "a pin " .. c[1] .. " is answered as failed", "within 60 s; state " .. tostring(cur and cur.state))
    t.check(cur and cur.reason and (cur.reason:find("off_mesh", 1, true) or cur.reason == "limit"), "with the reason that the spot is off the mesh", cur and tostring(cur.reason) or "nil")
    t.check(GN.lastRoute == nil or not GN.lastRoute.ok, "and no route is drawn")
  end
end)

def("edge", "simulated: a pin on another map is stopped, not searched", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local jobs0 = GN.JobInfo() -- this test is one; a job of the test before (a tile decode, a coarse patch) may still be finishing, so the count is compared with this
  GN.Nav.GoTo(1, 1678, -4316, nil, "go") -- Orgrimmar: the trip planner is switched off by the simulation, so only the walk could answer
  t.check(t.wait(function() return GN.Nav.dest == nil end, 5), "the route is stopped", "within 5 s")
  t.check(GN.API.Current() == nil and not GN.Nav.Planning(), "nothing is left planning")
  local jobs1, _, names = GN.JobInfo()
  t.check(jobs1 <= jobs0, "no search is started", jobs1 .. " jobs against " .. jobs0 .. " before: " .. tostring(names))
end)

def("edge", "simulated: pins set in quick succession end with the last one planned", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local N = GN.Nav
  local first = GN.Search.Find(sim.map, { x = ARATHI[2], y = ARATHI[3] }, { x = ARATHI[4], y = ARATHI[5] }, {})
  if not (first.ok and first.points) then return t.skip("the 858 yd reference route is not found") end
  local cx, cy = pointAt(first.points, 150)
  local events = {}
  local h = GN.API.On("route", function(snap) events[#events + 1] = snap end)
  t.cleanup(function() GN.API.Off(h) end)
  GN.lastRoute = nil
  N.GoTo(sim.map, ARATHI[4], ARATHI[5], nil, "go")
  coroutine.yield()
  N.GoTo(sim.map, ARATHI[4] + 20, ARATHI[5] + 20, nil, "go")
  coroutine.yield()
  N.GoTo(sim.map, cx, cy, nil, "go")
  t.check(t.wait(function() return GN.lastRoute and GN.lastRoute.ok end, 60), "a route arrives", "within 60 s")
  local r = GN.lastRoute
  t.check(r and r.toPt and abs(r.toPt.x - cx) < 1 and abs(r.toPt.y - cy) < 1, "it is the route to the last pin", r and r.toPt and format("%.0f, %.0f vs %.0f, %.0f", r.toPt.x, r.toPt.y, cx, cy) or "nil")
  t.check(r and r.length < 400, "and about 150 yd long", r and format("%.0f yd", r.length) or "nil")
  local last = events[#events]
  t.check(last and last.destination and abs(last.destination.x - cx) < 1, "the last route event names the last pin", #events .. " route events")
  t.sleep(1)
  t.check(N.dest and abs(N.dest.x - cx) < 1, "the destination is still the last pin")
end)

def("edge", "simulated: stopping and cancelling twice, and stopping with nothing to stop, is harmless", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local N, A = GN.Nav, GN.API
  t.check(select(1, X.safely(t, "Stop with nothing", N.Stop, true)), "Stop with no destination does nothing")
  t.check(A.Stop() == false, "API.Stop says false with no destination")
  GN.lastRoute = nil
  N.GoTo(sim.map, ARATHI[4], ARATHI[5], nil, "go")
  N.Stop(true); N.Stop(true)
  N.GoTo(sim.map, ARATHI[4], ARATHI[5], nil, "go")
  N.Stop(true)
  t.sleep(2)
  t.check(N.dest == nil and GN.DB().dest == nil, "no destination and nothing saved after Stop")
  t.check(GN.lastRoute == nil or not GN.lastRoute.ok, "no route appears afterwards")
  t.check(GN.JobInfo() <= 1, "no search is left running", GN.JobInfo() .. " jobs (this test is one)")
  local job = GN.Run(function() coroutine.yield() end, function() end)
  GN.Cancel(job); GN.Cancel(job)
  t.check(true, "cancelling a job twice does nothing")
end)

def("edge", "the trip planner answers odd questions without errors or nonsense times", function(t)
  local T, NAN = GN.Transport, X.NAN
  local sw, au = stopPoint("Stormwind", "A"), stopPoint("Auberdine", "A")
  if not (sw and au) then return t.skip("transport data lacks the stops") end
  local base = { faction = "A", allKnown = true }
  local function with(extra) local o = {}; for k, v in pairs(base) do o[k] = v end; for k, v in pairs(extra) do o[k] = v end; return o end
  local cases = {
    { "no arguments", function() return T.Plan() end, "fail" },
    { "a start of NaN", function() return T.Plan({ map = 0, x = NAN, y = 0 }, sw, base) end, "fail" },
    { "options as text", function() return T.Plan(sw, au, "text") end, "fail" },
    { "a start in the sea", function() return T.Plan({ map = 0, x = 0, y = 30000 }, sw, base) end, "either" },
    { "a map without data", function() return T.Plan({ map = 99, x = 0, y = 0 }, sw, base) end, "either" },
    { "the same point twice", function() return T.Plan(sw, sw, base) end, "ok" },
    { "a speed of 0", function() return T.Plan(sw, au, with({ speed = 0 })) end, "ok" },
    { "a speed of -5", function() return T.Plan(sw, au, with({ speed = -5 })) end, "ok" },
    { "a speed of NaN", function() return T.Plan(sw, au, with({ speed = NAN })) end, "ok" },
    { "a faction nobody has", function() return T.Plan(sw, au, with({ faction = "X" })) end, "ok" },
    { "a goal a yard away", function() return T.Plan(sw, { map = 0, x = sw.x + 1, y = sw.y }, base) end, "ok" },
  }
  local bad = {}
  for _, c in ipairs(cases) do
    local ok, res = X.safely(t, c[1], c[2])
    if ok then
      local good = type(res) == "table"
      if good and res.ok then
        good = c[3] ~= "fail" and type(res.seconds) == "number" and res.seconds >= 0 and res.seconds < 100000 and #res.legs >= 1
      elseif good then
        good = c[3] ~= "ok" and type(res.reason) == "string"
      end
      if not good then bad[#bad + 1] = c[1] .. " gave " .. (type(res) == "table" and (res.ok and format("%.0f s", res.seconds or -1) or tostring(res.reason)) or type(res)) end
    end
  end
  t.check(#bad == 0, format("%d odd trip questions each end in a sensible plan or a reason", #cases), #bad > 0 and table.concat(bad, "; ") or nil)
  local slow = T.Plan(sw, au, with({ speed = 0 }))
  local normal = T.Plan(sw, au, base)
  t.check(slow.ok and normal.ok and abs(slow.seconds - normal.seconds) < 1, "a speed of 0 means the usual speed", slow.ok and normal.ok and format("%.0f vs %.0f s", slow.seconds, normal.seconds) or "no plan")
end)

-- options ------------------------------------------------------------------------------------------------------------------------
-- The switches and options a player or another addon can set, each on routes with a known answer: the route must stay sound, and a switch must do
-- what its name says and put everything back afterwards.
def("options", "every route option still gives a sound route", function(t)
  local sets = {
    { "defaults", {} }, { "cliffs", { cliffs = true } }, { "no drops", { drops = false } }, { "avoid water", { noWater = true } },
    { "cliffs+water", { cliffs = true, noWater = true } }, { "no roads", { roads = false } }, { "no comfort cost", { comfort = 1 } },
    { "no tile graph", { noCoarse = true } }, { "no shortcuts", { noGates = true } }, { "inset 0.2", { inset = 0.2 } }, { "inset 0.6", { inset = 0.6 } },
    { "snap 30", { snap = 30 } }, { "weight 1.3", { hweight = 1.3 } }, { "nearest", { nearest = true } }, { "no climbing", { steepUp = false } },
  }
  for _, c in ipairs({ CASES[1], CASES[6] }) do
    local from, to = { x = c[3], y = c[4] }, { x = c[5], y = c[6] }
    local line, problems = {}, {}
    for _, s in ipairs(sets) do
      local o = {}
      for k, v in pairs(s[2]) do o[k] = v end
      local ok, res = X.safely(t, c[1] .. " / " .. s[1], GN.Search.Find, c[2], from, to, o)
      if ok then
        if not res.ok then problems[#problems + 1] = s[1] .. ": " .. tostring(res.reason)
        else
          line[#line + 1] = format("%s %.0f", s[1], res.length)
          local p = X.soundRoute(res, from, to, 36)
          if not p and (res.length < c[7] * 0.8 or res.length > c[7] * 1.6) then p = format("length %.0f yd against the recorded %d", res.length, c[7]) end
          if not p and o.drops == false then for _, pt in ipairs(res.points) do if pt.kind == "drop" then p = "it still drops" break end end end
          if not p and o.noWater then for _, pt in ipairs(res.points) do if pt.wet then p = "it still wades" break end end end
          if p then problems[#problems + 1] = s[1] .. ": " .. p end
        end
      end
    end
    t.check(#problems == 0, c[1] .. ": " .. #sets .. " option sets each give a sound route", #problems > 0 and table.concat(problems, "; ") or nil)
    t.info("%s", table.concat(line, ", "))
  end
end)

def("options", "route styles: names, the default and what is saved", function(t)
  local S, db = GN.Search, GN.DB()
  local before = db.opts.style
  t.cleanup(function() db.opts.style = before end)
  db.opts.style = nil
  t.check(S.StyleName() == "balanced", "no saved choice is balanced")
  t.check(S.StyleName("nonsense") == "balanced" and S.StyleName("roads") == "balanced", "an unknown name (the removed roads style too) is balanced")
  t.check(S.StyleName("fastest") == "fastest", "a name asked for wins")
  t.check(not S.SetStyle("bogus") and db.opts.style == nil, "an unknown style is refused and saves nothing")
  t.check(S.SetStyle("fastest") and db.opts.style == "fastest" and S.StyleName() == "fastest", "fastest is saved and read back")
  db.opts.style = "roads"
  t.check(S.StyleName() == "balanced", "a saved roads from before the style was removed reads as balanced")
  t.check(S.StyleName("fastest") == "fastest", "a style asked for beats the saved one")
  t.check(S.SetStyle("balanced") and db.opts.style == nil, "balanced is the default: nothing is saved for it")
  t.check(S.STYLES.balanced.hard == 2.6 and S.STYLES.balanced.uphill > 0 and S.STYLES.balanced.detour == nil, "balanced uses tightened uphill/hard comfort (hard 2.6, uphill penalty, road premium of GN.Roads)")
  local order = S.STYLE_ORDER
  t.check(#order == 2 and order[1] == "fastest" and order[2] == "balanced", "the styles go fastest, balanced")
  for _, name in ipairs(order) do t.check(GN.STYLE_TEXT[name] and GN.STYLE_TEXT[name][2] ~= "", name .. " has its sentence for the player") end
end)

-- Goals: /way, corpse, arrive and tolerance (tools/Goals.lua) --------------------------------------------------------------------


def("options", "/way: coordinates, zone words and title are read apart", function(t)
  local G = GN.Goals
  local cases = {
    { "Elwynn Forest 42.1 65.8 Goldshire inn", "Elwynn Forest", 42.1, 65.8, "Goldshire inn" },
    { "42.1, 65.8", nil, 42.1, 65.8, nil },
    { "stormwind 50,50", "stormwind", 50, 50, nil },
    { "Dun Morogh 30 40", "Dun Morogh", 30, 40, nil },
    { "  Westfall   0 100  ", "Westfall", 0, 100, nil },
  }
  for _, c in ipairs(cases) do
    local r = G.ParseWay(c[1]) or {}
    t.check(r.zone == c[2] and r.x == c[3] and r.y == c[4] and r.title == c[5], "'" .. c[1] .. "' is read as " .. tostring(c[2]) .. " " .. tostring(c[3]) .. " " .. tostring(c[4]),
      format("got %s %s %s %s", tostring(r.zone), tostring(r.x), tostring(r.y), tostring(r.title)))
  end
  local bad = { { "101 5", "coordinates run from 0 to 100" }, { "5 -3", "coordinates run from 0 to 100" }, { "Elwynn Forest", "no coordinates" }, { "", "no coordinates" },
    { "42", "no coordinates" }, { "nan nan", "no coordinates" }, { "inf 5", "no coordinates" }, { "a b", "no coordinates" } }
  for _, c in ipairs(bad) do
    local a, why = G.ParseWay(c[1])
    t.check(a == nil and why == c[2], "'" .. c[1] .. "' is refused: " .. c[2], tostring(why))
  end
  local long = (G.ParseWay("Elwynn 1 2 " .. string.rep("x", 200)) or {}).title
  t.check(long and #long == 60, "a long title is cut to 60 characters", tostring(long and #long))
  local ctl = (G.ParseWay("Elwynn 1 2 |cffff0000red|r") or {}).title
  t.check(ctl and not ctl:find("|", 1, true), "colour codes and pipes are dropped from a title", tostring(ctl))
end)

def("options", "/way: zone names resolve to the zone asked for, never a guess", function(t)
  local G = GN.Goals
  G.ForgetZones()
  t.cleanup(function() G.ForgetZones() end)
  local id, name = G.ZoneMap("elwynn forest")
  t.check(id ~= nil and name == "Elwynn Forest", "'elwynn forest' is Elwynn Forest", tostring(id) .. " " .. tostring(name))
  local id2 = G.ZoneMap("  ELWYNN   Forest ")
  t.check(id2 == id, "case and spacing do not matter")
  local id3, why3 = G.ZoneMap("elwynn")
  t.check(id3 == id or why3 == "ambiguous", "a start of the name gives that zone or says it is ambiguous, never another zone", tostring(id3) .. " " .. tostring(why3))
  local id4, why4 = G.ZoneMap("zzyzx nowhere")
  t.check(id4 == nil and why4 == "unknown zone", "an unknown name finds nothing", tostring(why4))
  local id5, why5 = G.ZoneMap("")
  t.check(id5 == nil and why5 == "no name", "an empty name finds nothing", tostring(why5))
  -- the pieces the client reports (a city's inner maps) do not outrank the zone
  local city = G.ZoneMap("stormwind city")
  t.check(city ~= nil, "Stormwind City is found", tostring(city))
end)

def("options", "/way: a zone and coordinates become one destination", function(t)
  local G = GN.Goals
  local calls = fakeGoTo(t)
  local ok, label = G.Way("Elwynn Forest 42.1 65.8 Goldshire")
  t.check(ok and label == "Goldshire", "the title is the label", tostring(label))
  local ui = G.ZoneMap("elwynn forest")
  local map, x, y = GN.World(ui, 0.421, 0.658)
  t.check(#calls == 1 and calls[1].src == "way" and calls[1].map == map, "one route is asked for, from source 'way'", #calls .. " calls")
  t.check(calls[1] and map and math.abs(calls[1].x - x) < 0.01 and math.abs(calls[1].y - y) < 0.01, "at the world point of those map coordinates")
  t.check(GN.Nav.dest and GN.Nav.dest.title == "Goldshire", "the destination carries its title")
  -- the same place again keeps the route being followed
  local ok2, label2, same = G.Way("Elwynn Forest 42.1 65.8 the inn")
  t.check(ok2 and same == "same" and #calls == 1 and GN.Nav.dest.title == "the inn", "the same place again only renames it", #calls .. " calls")
  -- another place replaces it
  local ok3 = G.Way("Westfall 50 50")
  t.check(ok3 and #calls == 2, "another place is routed to")
  t.check(GN.Nav.dest.title:find("Westfall") ~= nil, "without a title the label names the zone and the coordinates", tostring(GN.Nav.dest.title))
  for _, c in ipairs({ "nothing here", "Zzyzx 10 10", "Elwynn Forest 200 5", "" }) do
    local n = #calls
    local okc, why = G.Way(c)
    t.check(not okc and type(why) == "string" and #calls == n, "'" .. c .. "' is refused with a sentence and sets no goal", tostring(why))
  end
end)

def("options", "arrive and tolerance: limits, saving and the defaults", function(t)
  local G, N, db = GN.Goals, GN.Nav, GN.DB()
  local before = { arrive = db.opts.arrive, tolerance = db.opts.tolerance }
  t.cleanup(function() db.opts.arrive, db.opts.tolerance = before.arrive, before.tolerance; G.Apply() end)
  G.SetArrive(10); G.SetTolerance(8)
  t.check(N.ARRIVE == 10 and db.opts.arrive == nil, "10 yards is the default and is not saved")
  t.check(select(2, G.SetArrive("12")) == 12 and N.ARRIVE == 12 and db.opts.arrive == 12, "12 yards is kept and saved (text is read as a number)")
  t.check(select(2, G.SetArrive(1)) == 5 and N.ARRIVE == 5 and db.opts.arrive == 5, "below the lowest is 5")
  t.check(select(2, G.SetArrive(999)) == 50 and N.ARRIVE == 50, "above the highest is 50")
  t.check(not G.SetArrive("abc") and not G.SetArrive(0 / 0) and not G.SetArrive(nil) and N.ARRIVE == 50, "text, NaN and nothing are refused and change nothing")
  t.check(select(2, G.SetTolerance(30)) == 30 and N.OFF == 30 and db.opts.tolerance == 30, "a tolerance of 30 yards is kept and saved")
  t.check(select(2, G.SetTolerance(1)) == 5 and N.OFF == 5, "below the lowest is 5")
  t.check(select(2, G.SetTolerance(1e9)) == 100 and N.OFF == 100, "above the highest is 100")
  t.check(select(2, G.SetTolerance(8)) == 8 and db.opts.tolerance == nil, "8 yards is the default and is not saved")
  db.opts.arrive, db.opts.tolerance = 20, 25
  G.Apply()
  t.check(N.ARRIVE == 20 and N.OFF == 25, "saved values are put in force when the add-on loads")
  db.opts.arrive, db.opts.tolerance = 0 / 0, "wide"
  G.Apply()
  t.check(N.ARRIVE == 10 and N.OFF == 8, "a damaged saved value gives the default")
  db.opts.arrive, db.opts.tolerance = 1e12, -4
  G.Apply()
  t.check(N.ARRIVE == 50 and N.OFF == 5, "a saved value out of range is pulled into range")
end)

def("options", "arrive: a route ends within the distance set", function(t)
  local ok, why = simStart(t, ARATHI[1], ARATHI[2], ARATHI[3])
  if not ok then return t.skip(why) end
  local G, db = GN.Goals, GN.DB()
  local before = db.opts.arrive
  t.cleanup(function() db.opts.arrive = before; G.Apply() end)
  local arrived = 0
  local h = GN.API.On("arrived", function() arrived = arrived + 1 end)
  t.cleanup(function() GN.API.Off(h) end)
  G.SetArrive(30)
  GN.Nav.GoTo(sim.map, sim.x + 20, sim.y, nil, "go")
  t.check(t.wait(function() return GN.Nav.dest == nil end, 10), "a pin 20 yards away is arrived at once with 30 set", "within 10 s")
  t.check(arrived == 1, "'arrived' fired once", tostring(arrived))
end)

def("options", "corpse: found on this map or a parent, routed to at 30 yards, never replacing a route", function(t)
  local G, N = GN.Goals, GN.Nav
  local ui = C_Map.GetBestMapForUnit("player")
  if not ui then return t.skip("the client cannot say where the player is") end
  local calls = fakeGoTo(t)
  local pos = { GetXY = function() return 0.5, 0.5 end }
  swap(t, "C_DeathInfo", { GetCorpseMapPosition = function(id) if id == ui then return pos end end })
  local map, x, y = G.CorpsePoint()
  local wm, wx, wy = GN.World(ui, 0.5, 0.5)
  t.check(map == wm and x == wx and y == wy, "the corpse is the world point of its map position", tostring(map))
  t.check(G.Corpse(), "a corpse is routed to")
  t.check(#calls == 1 and calls[1].src == "corpse" and N.dest.arrive == G.CORPSE_ARRIVE and N.dest.title == "your corpse", "from source 'corpse', arriving at 30 yards")
  -- no corpse on the map
  swap(t, "C_DeathInfo", { GetCorpseMapPosition = function() return nil end })
  local okN, whyN = G.Corpse()
  t.check(not okN and type(whyN) == "string" and #calls == 1, "no corpse: a sentence, no route", tostring(whyN))
  -- a position of 0, 0 is the client's way to say there is none
  swap(t, "C_DeathInfo", { GetCorpseMapPosition = function() return { GetXY = function() return 0, 0 end } end })
  t.check(select(1, G.CorpsePoint()) == nil, "a corpse at 0, 0 is none")
  -- after release: the automatic route
  swap(t, "C_DeathInfo", { GetCorpseMapPosition = function(id) if id == ui then return pos end end })
  swap(t, "UnitIsGhost", function() return true end)
  swap(t, "C_Timer", { After = function() end })
  local db = GN.DB()
  local savedAuto = db.opts.corpseAuto
  t.cleanup(function() db.opts.corpseAuto = savedAuto end)
  N.dest = nil
  G.ResetCorpseState()
  G.SetCorpseAuto(true)
  G.AutoCorpse()
  t.check(#calls == 2 and calls[2].src == "corpse", "a ghost with no route is sent to the corpse")
  local pinWas = GN.MapPin
  local activePin = { map = 0, x = 1, y = 1 }
  GN.MapPin = function() return activePin end
  t.cleanup(function() GN.MapPin = pinWas; G.ResetCorpseState() end)
  N.dest = { map = 0, x = 1, y = 1, src = "pin" }
  N.fromPin = true
  G.ResetCorpseState()
  G.AutoCorpse()
  t.check(#calls == 3 and calls[3].src == "corpse", "a pre-death map pin is replaced by the way to the corpse")
  -- Re-emitted USER_WAYPOINT_UPDATED for the same pre-existing pin while ghosted must not override the corpse route.
  GN.Dispatch("USER_WAYPOINT_UPDATED")
  t.check(#calls == 3 and N.dest and N.dest.src == "corpse", "a re-emitted pin event while dead does not override the corpse route")
  -- A brand-new intentional pin at a different spot while dead still works and yields auto-corpse for this death.
  activePin = { map = 0, x = 500, y = 600 }
  GN.Dispatch("USER_WAYPOINT_UPDATED")
  t.check(#calls == 4 and calls[4].src == "pin", "a brand-new pin placed while dead still takes over")
  -- Reset and test that a suspended pre-death pin resumes when alive again if the pin is still on the map.
  activePin = { map = 0, x = 1, y = 1 }
  N.dest = { map = 0, x = 1, y = 1, src = "pin" }
  N.fromPin = true
  G.ResetCorpseState()
  G.AutoCorpse()
  t.check(#calls == 5 and calls[5].src == "corpse", "corpse takes priority over a pre-death pin")
  swap(t, "UnitIsGhost", function() return false end)
  GN.Dispatch("PLAYER_UNGHOST")
  t.check(#calls == 6 and calls[6].src == "pin", "the suspended map pin resumes when you are alive again")
  swap(t, "UnitIsGhost", function() return true end)
  G.ResetCorpseState()
  N.dest = { map = 0, x = 1, y = 1, src = "quest", questID = 5 }
  G.AutoCorpse()
  t.check(#calls == 7 and calls[7].src == "corpse", "a route the focused quest started is replaced by the way to the corpse")
  N.dest = nil
  G.ResetCorpseState()
  G.SetCorpseAuto(false)
  G.AutoCorpse()
  t.check(#calls == 7 and db.opts.corpseAuto == false, "with auto off nothing happens, and the choice is saved")
  G.SetCorpseAuto(true)
  t.check(db.opts.corpseAuto == nil, "auto on is the default and is not saved")
  swap(t, "UnitIsGhost", function() return false end)
  G.AutoCorpse()
  t.check(#calls == 7, "someone alive is not sent anywhere")
end)

def("options", "corpse: the way back is walked, never planned as a trip", function(t)
  local TR = GN.Transport
  local realHas = TR and TR.Has
  if not (realHas and realHas()) then return t.skip("no transport data") end
  local ok, why = simStart(t, 0, -8855, 644)
  if not ok then return t.skip(why) end
  TR.Has = realHas -- simStart switches trips off so far pins are walked; this test is about the choice
  t.cleanup(function() TR.Has = realHas end)
  local N = GN.Nav
  N.GoTo(0, -850, -950, nil, "corpse") -- Stormwind to Southshore: far enough that a trip is looked at for any other goal
  t.check(N.dest and N.dest.src == "corpse" and not N.dest.tripChecked, "a corpse far away is not looked at as a trip")
  N.Stop(true)
  N.GoTo(0, -850, -950, nil, "go")
  t.check(N.dest and N.dest.tripChecked, "the same goal from a pin is looked at as a trip")
  N.Stop(true)
end)

def("options", "tracker: the clock, the speed and the line of text", function(t)
  local G, N = GN.Goals, GN.Nav
  local cases = { { 0, "0:00" }, { 59, "0:59" }, { 61, "1:01" }, { 75, "1:15" }, { 599.6, "10:00" }, { 3725, "1:02:05" }, { -1, "?" }, { 0 / 0, "?" }, { 1 / 0, "?" }, { "x", "?" }, { nil, "?" } }
  for _, c in ipairs(cases) do t.check(G.Clock(c[1]) == c[2], "Clock(" .. tostring(c[1]) .. ") is " .. c[2], G.Clock(c[1])) end
  swap(t, "GetUnitSpeed", function() return 0, 14, 14, 4.7 end)
  t.check(G.Speed() == 14, "a mount's run speed is used", tostring(G.Speed()))
  swap(t, "GetUnitSpeed", function() return 0, 0, 0, 0 end)
  t.check(G.Speed() == 7, "no speed reported is the 7 of a character on foot")
  swap(t, "GetUnitSpeed", function() return 0, 0 / 0, 0, 0 end)
  t.check(G.Speed() == 7, "NaN is the speed on foot")
  swap(t, "GetUnitSpeed", function() return 0, 7, 7, 4.7 end)
  local oldDest, oldRoute, oldTR = N.dest, GN.lastRoute, GN.Transport and GN.Transport.Following
  local db = GN.DB()
  local savedTracker = db.opts.tracker
  t.cleanup(function() N.dest, GN.lastRoute = oldDest, oldRoute; if GN.Transport then GN.Transport.Following = oldTR end; db.opts.tracker = savedTracker end)
  if GN.Transport then GN.Transport.Following = function() return nil end end
  N.dest = { map = 0, x = 1, y = 1, title = "Goldshire", retryAt = GetTime() + 600 } -- retryAt: the live autopath would otherwise plan a real route to this goal and replace the line below
  GN.lastRoute = { ok = true, map = 0, length = 140 }
  t.sleep(0.6)
  t.check(G.TrackerText() == "Goldshire: 140 yd, about 0:20", "title, yards and time at 7 yd/s", tostring(G.TrackerText()))
  GN.lastRoute = { ok = true, map = 0, length = 140, partial = 35.4 }
  t.sleep(0.6)
  t.check(G.TrackerText() == "Goldshire: 140 yd, about 0:20 (ends 35 yd short)", "a goal that cannot be reached says how far short the line ends", tostring(G.TrackerText()))
  N.dest.title = nil
  t.sleep(0.6)
  t.check(G.TrackerText() == "140 yd, about 0:20 (ends 35 yd short)", "without a title only the figures", tostring(G.TrackerText()))
  GN.lastRoute = { ok = true, map = 1, length = 140 }
  t.sleep(0.6)
  t.check(G.TrackerText() == nil, "a line on another map than the goal says nothing")
  GN.lastRoute = { ok = true, map = 0, length = 0 / 0 }
  t.sleep(0.6)
  t.check(G.TrackerText() == nil, "a damaged length says nothing")
  GN.lastRoute = { ok = true, map = 0, length = 140 }
  G.SetTracker(false)
  t.sleep(0.6)
  t.check(G.TrackerText() == nil and db.opts.tracker == false, "off says nothing, and is saved")
  G.SetTracker(true)
  t.sleep(0.6)
  t.check(G.TrackerText() ~= nil and db.opts.tracker == nil, "on is the default and is not saved")
  if GN.Transport then
    GN.Transport.Following = function() return { legs = {}, i = 1 } end
    t.sleep(0.6)
    t.check(G.TrackerText() == nil, "a trip speaks for itself: no second line")
  end
  N.dest = nil
  t.sleep(0.6)
  t.check(G.TrackerText() == nil, "no destination, no line")
end)

def("options", "goals: a title and an arrival distance survive a reload, a damaged one does not", function(t)
  local G, N = GN.Goals, GN.Nav
  local calls = fakeGoTo(t)
  local db = GN.DB()
  G.Way("Elwynn Forest 42.1 65.8 Goldshire")
  db.dest = { map = N.dest.map, x = N.dest.x, y = N.dest.y, src = "way" } -- what Nav.GoTo saves
  G.Decorate("Goldshire", nil)
  t.check(db.dest.title == "Goldshire" and N.dest.title == "Goldshire", "the title is in the goal and in the saved goal")
  local saved = { map = 0, x = 1, y = 2, src = "corpse", title = "your corpse", arrive = 30 }
  N.dest = { map = 0, x = 1, y = 2, src = "corpse" }
  db.dest = { map = 0, x = 1, y = 2, src = "corpse" }
  G.Restore(saved)
  t.check(N.dest.title == "your corpse" and N.dest.arrive == 30 and db.dest.arrive == 30, "a saved corpse goal gets its title and 30 yards back")
  N.dest = { map = 0, x = 1, y = 2, src = "corpse" }
  G.Restore({ src = "corpse", title = 5, arrive = 0 / 0 })
  t.check(N.dest.title == nil and N.dest.arrive == G.CORPSE_ARRIVE, "a damaged title is dropped; a corpse still gets its 30 yards")
  N.dest = { map = 0, x = 1, y = 2, src = "way" }
  G.Restore({ src = "way", title = "|cffff0000red|r", arrive = 9999 })
  t.check(N.dest.title and not N.dest.title:find("|", 1, true) and N.dest.arrive == G.ARRIVE_MAX, "colour codes are stripped and an arrival distance is pulled into range", tostring(N.dest.title) .. " " .. tostring(N.dest.arrive))
  G.Restore(nil); G.Restore("x"); G.Restore({})
  t.check(true, "nothing, text and an empty table are ignored")
end)

def("options", "floor landing: a ride that ends at a flight master narrows the floor to the height of that node", function(t)
  local Floor, S = GN.Floor, GN.Floor.state
  if not (GN.Mesh.Has(0) and GN.Mesh.Candidates and GN.Transport and GN.Transport.NodeAt) then return t.skip("no map 0 or transport data") end
  local saved = { hyp = S.hyp, known = S.known, how = S.how, layers = S.layers, z = S.z, map = S.map, x = S.x, y = S.y, t = S.t, off = S.off, wasOff = S.wasOff }
  local realCarried = GN.Nav.IsCarried
  t.cleanup(function() for k, v in pairs(saved) do S[k] = v end; S.hyp = saved.hyp; GN.Nav.IsCarried = realCarried end)
  S.hyp, S.known, S.how, S.layers, S.z, S.map, S.x, S.y, S.wasOff = {}, false, "none", nil, nil, nil, nil, nil, nil
  local FX, FY = -4821.8, -1155.4 -- the Ironforge flight master, node 6, height 502.2
  local node = GN.Transport.NodeAt(0, FX, FY, 40)
  t.check(node and node.z > 500 and node.z < 505, "the node is found by position", node and tostring(node.z) or "none")
  Floor.Update(0, FX, FY)
  local many = not S.known and (S.layers or 0) >= 2
  if not many then return t.skip("only one floor under the flight master in this data") end
  local carried = true
  GN.Nav.IsCarried = function() return carried end
  t.check(not Floor.Land(0, FX, FY), "while the ride goes on nothing is anchored")
  carried = false
  t.check(Floor.Land(0, FX, FY), "when it ends the floor is anchored")
  t.check(S.known and S.how == "landing" and S.z and math.abs(S.z - node.z) <= Floor.LAND_TOL, "and it is the layer at the height of the node", tostring(S.z))
  t.check(not Floor.Land(0, FX, FY), "a second sample anchors nothing more")
  carried = true; Floor.Land(0, FX, FY); carried = false
  Floor.Update(0, FX + 200, FY + 300)
  S.known, S.layers = false, 2
  t.check(not Floor.Land(0, FX + 200, FY + 300), "far from every node nothing is anchored")
end)

-- Exercise true stacked positions in both directions without relying on a saved floor.
def("options", "tower goals, stair tracking, airborne samples and lift exits", function(t)
  local F, S, tr = GN.Floor, GN.Floor.state, GN.Floor.trail
  local saved, oldTrail, falling, memo = {}, {}, GN.Env.falling, GN.DB().floorMemo
  for k,v in pairs(S) do saved[k] = v end
  for k,v in pairs(tr) do oldTrail[k] = v end
  t.cleanup(function()
    for k in pairs(S) do S[k] = nil end
    for k,v in pairs(saved) do S[k] = v end
    for k,v in pairs(oldTrail) do tr[k] = v end
    GN.Env.falling, GN.DB().floorMemo = falling, memo
  end)
  tr.x, tr.y, tr.n = {}, {}, 0
  local airborne = false
  -- Stand in for a jump without changing any client function.
  GN.Env.falling = function() return airborne end
  GN.DB().floorMemo = nil
  local x, y = -10508, 1026
  local r = GN.Search.Find(0, { x=x, y=y, z=60.9 }, { x=x, y=y }, { drops=false, limit=4000 })
  t.check(r.ok and r.points[#r.points].z > 94 and GN.Audit.Path(0,r.points).off == 0, "Sentinel Hill pin reaches the deck")
  local back = GN.Search.Find(0, { x=x, y=y, z=96.4 }, { x=x, y=y, z=60.9 }, { drops=false, limit=4000 })
  t.check(back.ok and back.points[#back.points].z < 62, "explicit lower floor overrides the deck")
  -- Replay each segment without a fixed starting height and compare every known sample.
  local function follows(route, tx, ty, z)
    S.hyp, S.map, S.x, S.shaft, S.airborne = {}, nil, nil, nil, nil
    if not route.ok then return false end
    local pts = route.points
    for i=2,#pts do
      local a,b = pts[i-1],pts[i]
      local n = math.max(1, math.floor(math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)/1.7))
      for k=0,n-1 do
        local u = k/n
        F.Update(0,a.x+(b.x-a.x)*u,a.y+(b.y-a.y)*u)
        if S.known and math.abs(S.z-(a.z+(b.z-a.z)*u)) > 4 then return false end
      end
    end
    F.Update(0,tx,ty)
    return F.AtHeight(0,tx,ty,z)
  end
  t.check(follows(r,x,y,96.4), "a cold start tracks the ascent")
  t.check(follows(back,x,y,60.9), "a cold start tracks the descent")
  F.Anchor(0,x,y,60.9,1,"test")
  airborne = true
  F.Update(0,x+3,y)
  t.check(S.airborne and S.x == x and not F.AtHeight(0,x,y,60.9), "airborne samples cannot confirm arrival")
  airborne = false
  F.Update(0,x,y)
  t.check(F.AtHeight(0,x,y,60.9) and not F.AtHeight(0,x,y,96.4), "a hop on the lower landing stays below the goal")
  -- Check movement without a known start in three different interiors.
  for _,site in ipairs({ {-8812,337,96.4,111.1}, {-4872,-1150,506,513.7}, {1595,253,-62,-53} }) do
    for direction=1,2 do
      local from = { x=site[1], y=site[2], z=site[2+direction] }
      local to = { x=site[1], y=site[2], z=site[5-direction] }
      local walk = GN.Search.Find(0,from,to,{ drops=false, limit=2500, noCoarse=true, single=true })
      t.check(follows(walk,to.x,to.y,to.z), "city stairs resolve at the destination", tostring(site[1]).." to "..tostring(to.z))
    end
  end
  for _, l in ipairs(GN.Transport.Lifts(0)) do
    local p = l.stops[1]
    if p.x > 1400 and p.x < 1800 and p.y > 120 and p.y < 350 then
      local lift = GN.Search.LiftsNear(0,p.x,p.y,5)[1]
      for _,b in pairs(lift.boards) do
        for _,a in pairs(lift.boards) do
          if a ~= b then
            S.hyp, S.map, S.x, S.shaft = {}, nil, nil, nil
            F.Update(0,a.x,a.y)
            F.Anchor(0,a.x,a.y,a.z,1,"test")
            for i=1,10 do F.Update(0,a.x+(b.x-a.x)*i/5,a.y+(b.y-a.y)*i/5) end
            t.check(S.known and math.abs(S.z-b.z) < 4, "Undercity exit floor", tostring(l.name).." "..tostring(b.z))
          end
        end
      end
    end
  end
end)

def("options", "floor memory: the floor of the last session is used after a reload, and only then", function(t)
  local Floor, db = GN.Floor, GN.DB()
  if not (GN.Mesh.Has(0) and GN.Mesh.Candidates) then return t.skip("no map 0 data") end
  local S = Floor.state
  local saved = { hyp = S.hyp, known = S.known, how = S.how, layers = S.layers, z = S.z, map = S.map, x = S.x, y = S.y, t = S.t, off = S.off, wasOff = S.wasOff }
  local memo = db.floorMemo
  t.cleanup(function() for k, v in pairs(saved) do S[k] = v end; S.hyp = saved.hyp; db.floorMemo = memo end)
  local function fresh() S.hyp, S.known, S.how, S.layers, S.z, S.map, S.x, S.y, S.wasOff = {}, false, "none", nil, nil, nil, nil, nil, nil end
  local now = time and time() or 0
  local SX, SY = -8855, 644 -- Stormwind, two floors: ground at about 60 and a bridge or roof at about 97
  fresh()
  Floor.Update(0, SX, SY)
  t.check(not S.known and (S.layers or 0) >= 2, "with no memory the spot has several floors and none is chosen", tostring(S.layers))
  local zs = {}
  for _, l in ipairs(Floor.Layers()) do zs[#zs + 1] = l.z end
  table.sort(zs)
  t.check(#zs >= 2, "the layers are read", #zs .. " layers")
  local low, high = zs[1], zs[#zs]
  for _, c in ipairs({ { "the lower floor", low }, { "the upper floor", high } }) do
    fresh()
    db.floorMemo = { map = 0, x = SX + 3, y = SY, z = c[2], at = now - 60 }
    Floor.Update(0, SX, SY)
    t.check(S.known and S.how == "memory" and math.abs(S.z - c[2]) < 3, c[1] .. " remembered a minute ago is used", format("known %s how %s z %s", tostring(S.known), tostring(S.how), tostring(S.z)))
  end
  local refused = {
    { "a memo older than 15 minutes", { map = 0, x = SX, y = SY, z = low, at = now - 5000 } },
    { "a memo from the future", { map = 0, x = SX, y = SY, z = low, at = now + 5000 } },
    { "a memo 100 yards away", { map = 0, x = SX + 100, y = SY, z = low, at = now } },
    { "a memo from the other continent", { map = 1, x = SX, y = SY, z = low, at = now } },
    { "a memo with NaN in it", { map = 0, x = SX, y = SY, z = 0 / 0, at = now } },
    { "a memo with text in it", { map = 0, x = "a", y = SY, z = low, at = now } },
    { "a memo that is not a table", "low" },
  }
  for _, c in ipairs(refused) do
    fresh()
    db.floorMemo = c[2]
    local ok = X.safely(t, c[1], Floor.Update, 0, SX, SY)
    t.check(ok and not S.known and S.how ~= "memory", c[1] .. " leaves the floor open", tostring(S.how))
  end
  -- only the first sample of a session reads the memo: a player who has walked since is followed, not reset
  fresh()
  Floor.Update(0, SX, SY)
  db.floorMemo = { map = 0, x = SX, y = SY, z = high, at = now }
  Floor.Update(0, SX + 1, SY)
  t.check(S.how ~= "memory", "a later sample does not read the memo", tostring(S.how))
  -- remembering: only a known floor is written, and not more than every 5 seconds
  db.floorMemo = nil
  fresh()
  Floor.Update(0, SX, SY)
  t.check(not Floor.Remember(true) and db.floorMemo == nil, "an open floor writes nothing")
  Floor.Force(1)
  t.check(Floor.Remember(true) and db.floorMemo and db.floorMemo.map == 0 and math.abs(db.floorMemo.z - low) < 3, "a forced floor is remembered")
  local first = db.floorMemo
  t.check(not Floor.Remember(), "asking again at once writes nothing new")
  t.check(db.floorMemo == first, "the saved memo is untouched")
end)

def("options", "key bindings: every binding in Bindings.xml has a name and a command", function(t)
  local words = { stop = true, pin = true, corpse = true, style = true, tracker = true }
  for word in pairs(words) do
    local label = _G["BINDING_NAME_GRANDNAVIGATOR_" .. word:upper()]
    t.check(type(label) == "string" and label ~= "", word .. " has a name in the key bindings window", tostring(label))
  end
  t.check(type(GrandNavigator_Binding) == "function", "the function the bindings call exists")
  local G, db = GN.Goals, GN.DB()
  local saved = db.opts.tracker
  t.cleanup(function() db.opts.tracker = saved end)
  G.SetTracker(true)
  GrandNavigator_Binding("tracker")
  t.check(not G.TrackerOn(), "the tracker binding hides the line")
  GrandNavigator_Binding("tracker")
  t.check(G.TrackerOn(), "and shows it again")
  local n = 0
  local old = GN.Cmd
  GN.Cmd = function(line) n = n + 1 end
  t.cleanup(function() GN.Cmd = old end)
  GrandNavigator_Binding("stop"); GrandNavigator_Binding("pin"); GrandNavigator_Binding("corpse"); GrandNavigator_Binding("style")
  t.check(n == 4, "stop, pin, corpse and style each run one command", tostring(n))
  GrandNavigator_Binding("rm -rf"); GrandNavigator_Binding(nil); GrandNavigator_Binding(7)
  t.check(n == 4, "any other word does nothing")
  for word, cmd in pairs(G.BINDINGS) do
    t.check(type(cmd) == "string" and cmd ~= "", word .. " maps to a command", tostring(cmd))
  end
end)

def("options", "arrow: bearing, aim point, easing and what is shown", function(t)
  local A = GN.Arrow
  local pi = math.pi
  local function near(a, b) return a and b and math.abs(a - b) < 1e-6 end
  local rel, dist = A.Angle(0, 0, 0, 10, 0)
  t.check(near(rel, 0) and near(dist, 10), "a goal due north while facing north is straight ahead", tostring(rel))
  rel = A.Angle(0, 0, 0, 0, 10)
  t.check(near(rel, pi / 2), "a goal to the west is a quarter turn to the left", tostring(rel))
  rel = A.Angle(0, 0, 0, 0, -10)
  t.check(near(rel, -pi / 2), "a goal to the east is a quarter turn to the right", tostring(rel))
  rel = A.Angle(0, 0, 0, -10, 0)
  t.check(near(math.abs(rel), pi), "a goal to the south is behind", tostring(rel))
  rel = A.Angle(0, 0, pi / 2, 10, 0)
  t.check(near(rel, -pi / 2), "facing west with the goal north is a quarter turn to the right", tostring(rel))
  rel = A.Angle(0, 0, 7, 10, 0)
  t.check(rel and rel > -pi and rel <= pi, "a facing past a full turn is brought into range", tostring(rel))
  local r0, d0 = A.Angle(5, 5, 1, 5, 5)
  t.check(r0 == 0 and d0 == 0, "standing on the goal gives no turn and no distance")
  t.check(A.Angle(0, 0, 0, 0 / 0, 1) == nil and A.Angle(0, 0, 0, 1, 1 / 0) == nil and A.Angle(0, 0, nil, 1, 1) == nil and A.Angle("a", 0, 0, 1, 1) == nil, "NaN, infinity, nil and text give nothing")
  local line = { { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 10, y = 30 } }
  local ax, ay = A.Aim(line, 15)
  t.check(near(ax, 10) and near(ay, 5), "15 yards along a bent line", tostring(ax) .. " " .. tostring(ay))
  ax, ay = A.Aim(line, 500)
  t.check(near(ax, 10) and near(ay, 30), "a line shorter than that aims at its end")
  t.check(A.Aim({ { x = 0, y = 0 } }, 15) == nil and A.Aim(nil, 15) == nil and A.Aim({}, 15) == nil, "no line, no aim")
  t.check(A.Aim({ { x = 0, y = 0 }, { x = 0 / 0, y = 1 } }, 15) == nil and A.Aim({ { x = 0, y = 0 }, "x" }, 15) == nil, "a damaged line gives no aim")
  -- fading: a steady rate that never passes the wanted brightness
  local dim = A.DIM_ALPHA
  t.check(A.Fade(nil, dim, 0.05) == dim and A.Fade(0 / 0, 1, 0.05) == 1, "with nothing shown yet it starts at the wanted brightness")
  local fa = 1
  fa = A.Fade(fa, dim, 0.05)
  t.check(fa < 1 and fa > 0.9, "one 50 ms step towards dim is a small step, not a jump", tostring(fa))
  local secs = 0
  while fa > dim and secs < 100 do fa = A.Fade(fa, dim, 0.05); secs = secs + 1 end
  t.check(fa == dim and math.abs(secs * 0.05 - A.FADE_OUT) < 0.1, "dimming takes about FADE_OUT seconds and stops at the dim level", tostring(secs * 0.05))
  secs = 0
  while fa < 1 and secs < 100 do fa = A.Fade(fa, 1, 0.05); secs = secs + 1 end
  t.check(fa == 1 and math.abs(secs * 0.05 - A.FADE_IN) < 0.1, "coming back takes about FADE_IN seconds and stops at full", tostring(secs * 0.05))
  t.check(A.Fade(1, dim, 100) == dim and A.Fade(dim, 1, 100) == 1, "a very long frame ends at the wanted level, not past it")
  t.check(A.Fade(0.6, dim, 0 / 0) == 0.6 and A.Fade(0.6, dim, -1) == 0.6 and A.Fade(0.6, dim, nil) == 0.6, "a bad frame time changes nothing")
  local mid = A.Fade(1, dim, 0.3); t.check(A.Fade(mid, 1, 0.05) > mid, "turning back mid-fade goes up from where it is, not from the end")
  -- colours: defaults, set, clear, refused
  local r0, g0, b0 = A.Color("route")
  t.check(r0 == 1 and g0 == 0.82 and b0 == 0.1, "the route arrow is gold by default")
  t.check(A.Color("nope") == nil and A.Color(nil) == nil, "an unknown kind has no colour")
  t.cleanup(function() GN.API.ResetArrowColors() end)
  t.check(A.SetColor("route", 0.2, 0.4, 0.6) and select(2, A.Color("route")) == 0.4, "SetColor changes the route colour")
  local rr, rg, rb = A.Color("direct"); t.check(rr == 1 and rg == 0.5, "...and leaves the direct arrow alone")
  t.check(A.SetColor("route", { 0.1, 0.2, 0.3 }) and select(3, A.Color("route")) == 0.3, "a table { r, g, b } works")
  t.check(A.SetColor("route", { r = 0.7, g = 0.8, b = 0.9 }) and select(1, A.Color("route")) == 0.7, "a table with r, g, b works")
  A.SetColor("route", 5, -2, 0.5)
  local cr, cg, cb = A.Color("route"); t.check(cr == 1 and cg == 0 and cb == 0.5, "values are brought into 0..1", format("%s %s %s", cr, cg, cb))
  local ok1, w1 = A.SetColor("bogus", 1, 1, 1); t.check(ok1 == false and w1 == "bad_kind", "an unknown kind is refused", tostring(w1))
  local before = select(1, A.Color("route"))
  local bad = {}
  for _, v in ipairs({ { "x", 1, 1 }, { 1, 1 }, { 0 / 0, 1, 1 }, { 1, 1 / 0, 1 }, { {}, 1, 1 }, { true, 1, 1 } }) do
    local ok, why = A.SetColor("route", unpack(v, 1, 3))
    if ok ~= false or why ~= "bad_args" then bad[#bad + 1] = tostring(v[1]) end
  end
  t.check(#bad == 0 and select(1, A.Color("route")) == before, "text, nil, NaN, infinity, a bare table and true are refused and change nothing", table.concat(bad, ","))
  A.SetColor("route", nil)
  r0, g0, b0 = A.Color("route"); t.check(r0 == 1 and g0 == 0.82 and b0 == 0.1, "nil gives the default back")
  t.check(near(A.Ease(0, 1, 0.05), 0.6), "the arrow turns part of the way each frame", tostring(A.Ease(0, 1, 0.05)))
  t.check(near(A.Ease(0, 1, 1), 1), "a long frame reaches the bearing and does not pass it")
  local e = A.Ease(3.0, -3.0, 0.05)
  t.check(e > 3.0, "it turns the short way round through behind, not back through ahead", tostring(e))
  t.check(A.Ease(nil, 0.5, 0.05) == 0.5 and A.Ease(0 / 0, 0.5, 0.05) == 0.5, "with nothing shown yet it starts at the bearing")
  local route = { ok = true, map = 0, length = 40, points = { { x = 0, y = 0 }, { x = 40, y = 0 } } }
  local dest = { map = 0, x = 40, y = 0 }
  local s = A.Compute(dest, route, 0, 0, 0, 0)
  t.check(s and s.mode == "route" and near(s.rel, 0) and s.dist == 40 and not s.dim, "on the line facing the goal: route, straight ahead, 40 yd, bright")
  s = A.Compute(dest, route, 0, 0, 0, pi)
  t.check(s and s.dim and s.mode == "route", "facing away dims it")
  s = A.Compute(dest, nil, 0, 0, 0, 0)
  t.check(s and s.mode == "straight" and near(s.dist, 40), "no line yet: straight at the goal")
  s = A.Compute(dest, { ok = true, map = 1, length = 5, points = route.points }, 0, 0, 0, 0)
  t.check(s and s.mode == "straight", "a line on another map is not followed")
  t.check(A.Compute(dest, route, 1, 0, 0, 0) == nil, "a player on another map than the goal sees nothing")
  t.check(A.Compute(dest, route, 0, 0, 0, nil) == nil and A.Compute(nil, route, 0, 0, 0, 0) == nil, "no facing or no goal shows nothing")
  local _, why = A.Compute(dest, route, 0, 0, 0, nil); t.check(why == "facing", "no facing says so", tostring(why))
  _, why = A.Compute(nil, route, 0, 0, 0, 0); t.check(why == "goal", "no goal says so", tostring(why))
  _, why = A.Compute(dest, route, 1, 0, 0, 0); t.check(why == "map", "another map says so", tostring(why))
  _, why = A.Compute(dest, route, nil, 0, 0, 0); t.check(why == "position", "no map from the client counts as no position", tostring(why))
  _, why = A.Compute(dest, route, 0, 0 / 0, 0, 0); t.check(why == "position", "a bad position says so", tostring(why))
  for k in pairs(A.TRANSIENT) do t.check(A.WHY[k], "every passing reason has words for /gn info: " .. k) end
  for _, k in ipairs({ "off", "goal", "carried", "restricted" }) do t.check(A.WHY[k] and not A.TRANSIENT[k], "a meant reason hides at once and has words: " .. k) end
  t.check(A.Holds("position", 0.5, true) and A.Holds("facing", A.GRACE, true) and A.Holds("map", 0, true), "a shown arrow rides out a short gap")
  t.check(not A.Holds("position", A.GRACE + 0.1, true) and not A.Holds("position", nil, true) and not A.Holds("position", 0 / 0, true), "a long or unknown gap hides it")
  t.check(not A.Holds("position", 0.5, false) and not A.Holds("carried", 0.5, true) and not A.Holds("off", 0, true) and not A.Holds("restricted", 0, true) and not A.Holds("goal", 0, true), "nothing hidden stays hidden-then-shown, and meant reasons do not hold")
  local db = GN.DB()
  local saved, savedAt = db.opts.arrow, db.opts.arrowAt
  t.cleanup(function() db.opts.arrow, db.opts.arrowAt = saved, savedAt end)
  A.SetOn(false)
  t.check(not A.On() and db.opts.arrow == false, "off is saved")
  A.SetOn(true)
  t.check(A.On() and db.opts.arrow == nil, "on is the default and is not saved")
  t.check(A.ValidPlace({ "TOP", "TOP", 0, -150 }) and A.ValidPlace({ "CENTER", "BOTTOMLEFT", -300.5, 12 }), "a place with game point names is kept")
  for _, bad in ipairs({ "x", { "NOWHERE", "TOP", 0, 0 }, { "TOP", "TOP", 0 / 0, 0 }, { "TOP", "TOP", "a", 0 }, { "TOP", "TOP", 99999, 0 }, { "TOP", "TOP", 0, 1 / 0 }, {} }) do
    t.check(not A.ValidPlace(bad), "a damaged place is refused: " .. (type(bad) == "table" and (tostring(bad[1]) .. " " .. tostring(bad[3])) or tostring(bad)))
  end
  local p = A.Center()
  t.check(A.ValidPlace(p) and p[1] == "CENTER" and p[3] == 0 and db.opts.arrowAt == p, "Center puts the arrow in the middle and saves it", tostring(p[4]))
  p = A.Center(true)
  t.check(A.ValidPlace(p) and p[3] == 0 and db.opts.arrowAt == p, "Center left-right keeps a valid place with x = 0", tostring(p[4]))
  A.Reset()
  t.check(db.opts.arrowAt == nil, "Reset forgets the place")
  -- the sprite sheet: which frame shows which aim, and where it sits on the sheet
  t.check(A.Frame(0) == 24 and A.Frame(pi / 2) == 36 and A.Frame(-pi / 2) == 12 and A.Frame(pi) == 0, "frames: straight ahead 24, left 36, right 12, behind 0",
    format("%d %d %d %d", A.Frame(0), A.Frame(pi / 2), A.Frame(-pi / 2), A.Frame(pi)))
  t.check(A.Frame(0.04) == 24 and A.Frame(0.09) == 25 and A.Frame(-0.09) == 23 and A.Frame(2 * pi) == 24, "the nearest 7.5 degrees is chosen")
  t.check(A.Frame(nil) == 24 and A.Frame(0 / 0) == 24 and A.Frame(1 / 0) == 24 and A.Frame("x") == 24, "an aim that is not a number is straight ahead")
  local seen, bad = {}, 0
  for i = 0, 47 do
    local l, r, tp, b = A.TexCoords(i)
    if not (l and l >= 0 and r <= 1 and tp >= 0 and b <= 1 and r > l and b > tp and near(r - l, 0.125 - 1 / 1024) and near(b - tp, 0.125 - 1 / 1024)) then bad = bad + 1 end
    if r > 7 * 0.125 or b > 7 * 0.125 then bad = bad + 1 end -- the art fills 7 x 7 slots of the sheet
    seen[format("%.4f,%.4f", l, tp)] = true
  end
  local distinct = 0
  for _ in pairs(seen) do distinct = distinct + 1 end
  t.check(bad == 0 and distinct == 48, "48 frames sit on 48 different slots of the 7 x 7 art on the sheet, inside it", format("%d bad, %d distinct", bad, distinct))
  local l, _, tp = A.TexCoords(0); local l7, _, tp7 = A.TexCoords(7)
  t.check(near(l, 0.5 / 1024) and near(tp, 0.5 / 1024) and near(l7, 0.5 / 1024) and near(tp7, 0.125 + 0.5 / 1024), "frame 0 is the first slot, frame 7 starts the second row")
  t.check(A.TexCoords(48) == A.TexCoords(0) and A.TexCoords(nil) == A.TexCoords(24), "a frame number wraps; no number is straight ahead")
  local function deg(x) return x * pi / 180 end
  local worst = 0
  for k = -720, 720 do
    local rel = deg(k / 4)
    local n = A.Frame(rel)
    local off = math.abs(((rel * 180 / pi / A.STEP) + A.UP_FRAME - n + A.FRAMES / 2) % A.FRAMES - A.FRAMES / 2) -- steps from the frame to the aim
    if n < 0 or n >= A.FRAMES or off > 0.5 + 1e-9 then worst = worst + 1 end
  end
  t.check(worst == 0, "the frame shown is always within half a step (3.75 degrees) of the aim", worst .. " off")
  t.check(A.Frame(deg(177)) == 0 and A.Frame(deg(-177)) == 0 and A.Frame(deg(3)) == 24 and A.Frame(deg(5)) == 25 and A.Frame(deg(-3)) == 24, "frames wrap round behind you and round to the nearest")
  t.check(type(A.Log()) == "table" and A.LOG_MAX >= 10, "the arrow keeps a log of what it did")
  local oldShape = db.opts.arrowShape
  t.cleanup(function() db.opts.arrowShape = oldShape end)
  db.opts.arrowShape = nil
  t.check(A.Shape() == "classic", "the shape defaults to the classic 3D arrow")
  t.check(A.SetShape("Dart") and A.Shape() == "dart" and db.opts.arrowShape == "dart", "a shape can be chosen (any case) and is saved")
  t.check(A.SetShape("classic") and db.opts.arrowShape == nil, "the default is not saved")
  t.check(not A.SetShape("star") and not A.SetShape(nil) and not A.SetShape(5) and A.Shape() == "classic", "an unknown shape is refused")
  db.opts.arrowShape = "junk"
  t.check(A.Shape() == "classic", "a damaged saved shape reads as the default")
  t.check(A.SetShape("flat") and A.Shape() == "flat", "the flat arrow is still a shape")
  local cr, cd = A.COLOR_ROUTE, A.COLOR_DIRECT
  t.check(cr[1] >= 0.9 and cr[2] >= 0.7 and cr[2] <= 0.9 and cr[3] <= 0.3, "the route arrow is gold")
  t.check(cd[2] <= cr[2] - 0.2, "the straight-at-the-goal arrow is a clearly different, more orange colour")
  for _, e in ipairs(A.SHAPES) do
    if e[1] ~= "flat" then t.check(A.SheetPath(e[1]):find("media\\arrow_" .. e[1], 1, true), "sheet path for " .. e[1]) end
  end
end)

-- Quests: focus, places from the client and from QuestieDB, following ---------------------------------------------------------------
-- A stand-in game: the log, the client's quest pins, the player's position and a deterministic world (map 1 for ui 1436, else map 0; yards = 1000 x map fraction).
local function questEnv(t)
  local Q = GN.Quest
  local env = { focus = nil, log = {}, pois = {}, ghost = false, px = 0, py = 0 }
  local opts = GN.DB().opts
  local savedOn, savedSource = opts.quest, opts.questSource
  local oldWorld, oldPlayer = GN.World, GN.PlayerWorld
  local savedState = {}
  for k, v in pairs(Q.state) do savedState[k] = v end
  GN.World = function(ui, u, v) return (ui == 1436) and 1 or 0, u * 1000, v * 1000 end
  GN.PlayerWorld = function() return 0, env.px, env.py, nil end
  swap(t, "C_SuperTrack", { GetSuperTrackedQuestID = function() return env.focus end })
  swap(t, "C_QuestLog", {
    GetLogIndexForQuestID = function(id) return env.log[id] and 1 or nil end,
    IsComplete = function(id) return env.log[id] and env.log[id].complete or false end,
    GetTitleForQuestID = function(id) return env.log[id] and env.log[id].title end,
    GetQuestObjectives = function(id) return env.log[id] and env.log[id].objs or {} end,
    GetNextWaypoint = function(id) local w = env.log[id] and env.log[id].waypoint; if w then return w[1], w[2], w[3] end end,
    GetQuestsOnMap = function(ui) return env.pois[ui] or {} end,
  })
  swap(t, "GetQuestUiMapID", function(id) return env.log[id] and env.log[id].ui or 0 end)
  swap(t, "UnitIsGhost", function() return env.ghost end)
  swap(t, "Questie", nil)
  swap(t, "LibQuestieDB", nil)
  GN.QDB.Forget()
  local function reset()
    for k in pairs(Q.state) do Q.state[k] = nil end
    Q.state.retryAt = 0
  end
  reset()
  t.cleanup(function()
    GN.World, GN.PlayerWorld = oldWorld, oldPlayer
    opts.quest, opts.questSource = savedOn, savedSource
    for k in pairs(Q.state) do Q.state[k] = nil end
    for k, v in pairs(savedState) do Q.state[k] = v end
    GN.QDB.Forget()
    if GN.Services then GN.Services.Forget() end
  end)
  env.reset = reset
  return env
end

-- A QuestieDB stand-in: areas 12 (Elwynn, ui 1429, map 0) and 40 (Westfall pretend on map 1, ui 1436); NPC and object spawns by id in percent.
local function fakeQuestieDB(t, def)
  local lib = {
    RequireContract = function(n) return n == 2 end,
    Support = { Get = function() return { private = {
      areaIdToUiMapId = "return {[12]=1429,[40]=1436}", subZoneToParentZone = "return {[800]=12}",
      areaIdToUiMapIdOverride = "return {[900]=0}", subZoneToParentZoneOverride = "return {}" } } end },
    Enum = { npcFlags = { REPAIR = 4096 } },
    Quest = {
      finishedBy = function(id) return def.finishedBy and def.finishedBy[id] end,
      objectives = function(id) return def.objectives and def.objectives[id] end,
      triggerEnd = function(id) return def.triggerEnd and def.triggerEnd[id] end,
    },
    Npc = { GetAllIds = function() return {} end, spawns = function(id) return def.npcs and def.npcs[id] end },
    Object = { spawns = function(id) return def.objects and def.objects[id] end },
    Item = { npcDrops = function(id) return def.npcDrops and def.npcDrops[id] end, objectDrops = function(id) return def.objectDrops and def.objectDrops[id] end },
  }
  swap(t, "GetLibQuestieDB", nil) -- the stand-in is the old global; an installed QuestieDB must not answer instead
  swap(t, "LibQuestieDB", lib)
  GN.QDB.Forget()
  return lib
end

def("options", "quest: the focus is Questie's first, then the client's, and must be in the log", function(t)
  local env = questEnv(t)
  local Q = GN.Quest
  env.log[100] = { title = "Boars" }
  env.log[101] = { title = "Wolves" }
  t.check(Q.Focused() == nil, "no focus")
  env.focus = 100
  local id, from = Q.Focused()
  t.check(id == 100 and from == "client", "the client's super-tracked quest", tostring(id))
  swap(t, "Questie", { db = { char = { TrackerFocus = 101 } } })
  id, from = Q.Focused()
  t.check(id == 101 and from == "questie", "Questie's focus first", tostring(id))
  swap(t, "Questie", { db = { char = { TrackerFocus = "Wolves" } } })
  id, from = Q.Focused()
  t.check(id == 100 and from == "client", "a text focus (Questie's old format) is ignored", tostring(id))
  swap(t, "Questie", { db = { char = { TrackerFocus = 555 } } })
  id = Q.Focused()
  t.check(id == 100, "a quest that is not in the log is no focus; the client's is used", tostring(id))
  swap(t, "Questie", { db = { char = { TrackerFocus = 0 / 0 } } })
  t.check(Q.Focused() == 100, "a damaged focus value is ignored")
  env.focus = 999
  swap(t, "Questie", nil)
  t.check(Q.Focused() == nil, "the client's focus is dropped too when the quest is not in the log")
end)

def("options", "quest: the client's places - pin, start pin, waypoint, and no place at all", function(t)
  local env = questEnv(t)
  local Q = GN.Quest
  env.log[100] = { title = "Boars", ui = 1429 }
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4, isQuestStart = false } }
  local pt = Q.FromClient(100, false)
  t.check(pt and pt.map == 0 and pt.x == 300 and pt.y == 400 and pt.how == "client pin", "a quest pin is a world point", pt and pt.how)
  -- a waypoint (a door or a zone edge) leads while the quest is open, the pin once it is done
  env.log[100].waypoint = { 1429, 0.1, 0.2 }
  pt = Q.FromClient(100, false)
  t.check(pt and pt.x == 100 and pt.y == 200 and pt.how == "client waypoint", "an open quest goes to its waypoint first")
  pt = Q.FromClient(100, true)
  t.check(pt and pt.x == 300 and pt.how == "client pin", "a finished quest goes to the turn-in pin")
  -- only a start pin
  env.log[100].waypoint = nil
  env.pois[1429] = { { questID = 100, x = 0.7, y = 0.8, isQuestStart = true }, { questID = 7, x = 0.1, y = 0.1 } }
  pt = Q.FromClient(100, false)
  t.check(pt and pt.x == 700 and pt.y == 800, "a start pin is the last resort")
  -- damaged or missing values
  env.pois[1429] = { { questID = 100, x = 2, y = 0.5 }, { questID = 100, x = 0 / 0, y = 0.5 } }
  local why
  pt, why = Q.FromClient(100, false)
  t.check(pt == nil and type(why) == "string", "pins off the map or not numbers give no place", tostring(why))
  env.log[100].ui = 0
  env.pois[1429] = nil
  t.check(Q.FromClient(100, false) == nil, "no map for the quest gives no place")
end)

def("options", "quest: QuestieDB places - nearest objective, finished ones skipped, own continent first, turn-in", function(t)
  local env = questEnv(t)
  local Q = GN.Quest
  local def = {
    npcs = {
      [1] = { [12] = { { 50, 50 } } },                 -- boar: (500, 500)
      [2] = { [12] = { { 10, 10 } } },                 -- wolf: (100, 100)
      [3] = { [12] = { { 80, 20 } } },                 -- turn-in NPC: (800, 200)
      [5] = { [40] = { { 10, 10 } } },                 -- on the other continent, close in numbers
      [6] = { [12] = { { 90, 90 } } },                 -- same continent, far
    },
    objects = { [20] = { [12] = { { 30, 30 } } } },
    objectives = { [100] = { { { 1, "Boar" }, { 2, "Wolf" } }, { { 20, "Crate" } }, {}, nil, {} } },
    finishedBy = { [100] = { { 3 }, {} } },
  }
  fakeQuestieDB(t, def)
  env.log[100] = { title = "Hunt", objs = { { text = "Boar slain: 2/8", finished = false }, { text = "Wolf slain: 3/3", finished = true } } }
  local pt, why = Q.FromQuestie(100, false, 0, 0, 0)
  -- the wolf is done: the nearest of boar (707 away) and crate (424 away) is the crate
  t.check(pt and pt.x == 300 and pt.y == 300 and pt.how == "Questie objective", "a finished objective is skipped; nearest of the rest", pt and (pt.x .. "," .. pt.y) or tostring(why))
  env.log[100].objs = { { text = "Boar slain: 2/8", finished = false }, { text = "Wolf slain: 1/3", finished = false } }
  pt = Q.FromQuestie(100, false, 0, 0, 0)
  t.check(pt and pt.x == 100 and pt.y == 100, "the nearest objective", pt and pt.x)
  pt = Q.FromQuestie(100, true, 0, 0, 0)
  t.check(pt and pt.x == 800 and pt.y == 200 and pt.how == "Questie turn in", "a complete quest goes to the turn-in")
  -- the client's pin is the quest's main place: auto takes it over Questie's single objective spawn, and falls back to Questie without it
  env.log[100].ui = 1429
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4 } }
  pt = Q.Resolve(100, "auto")
  t.check(pt and pt.how == "client pin", "auto prefers the client's pin to a Questie objective spawn", pt and pt.how)
  t.check(Q.Resolve(100, "questie").how == "Questie objective", "source questie still gives the objective spawn")
  env.pois[1429] = nil
  pt = Q.Resolve(100, "auto")
  t.check(pt and pt.how == "Questie objective", "auto falls back to Questie when the client has no place", pt and pt.how)
  -- own continent first
  def.finishedBy[100] = { { 5, 6 }, {} }
  pt = Q.FromQuestie(100, true, 0, 0, 0)
  t.check(pt and pt.map == 0 and pt.x == 900, "a place on the player's continent beats a nearer-looking one on another", pt and pt.map)
  pt = Q.FromQuestie(100, true, 1, 0, 0)
  t.check(pt and pt.map == 1 and pt.x == 100, "on the other continent the other place is the near one", pt and pt.map)
  -- items: drops of an item objective
  def.objectives[101] = { {}, {}, { { 77, "Fang" } }, nil, {} }
  def.npcDrops = { [77] = { 2, 1 } }
  env.log[101] = { title = "Fangs", objs = { { text = "Fang: 0/4", finished = false } } }
  pt = Q.FromQuestie(101, false, 0, 0, 0)
  t.check(pt and pt.x == 100, "an item objective goes to the nearest creature that drops it")
  -- a "go there" objective
  def.objectives[102] = nil
  def.triggerEnd = { [102] = { "Reach the camp", { [12] = { { 60, 70 } } } } }
  env.log[102] = { title = "Camp", objs = {} }
  pt = Q.FromQuestie(102, false, 0, 0, 0)
  t.check(pt and pt.x == 600 and pt.y == 700 and pt.how == "Questie area", "a trigger objective goes to its area")
  -- nothing known; override 0 hides an area
  def.npcs[9] = { [900] = { { 50, 50 } } }
  def.finishedBy[103] = { { 9 }, {} }
  env.log[103] = { title = "Hall" }
  local p2, w2 = Q.FromQuestie(103, true, 0, 0, 0)
  t.check(p2 == nil and type(w2) == "string", "an area that shows nowhere gives no place", tostring(w2))
  -- a sub-zone walks up to its parent zone
  def.npcs[10] = { [800] = { { 20, 20 } } }
  def.finishedBy[104] = { { 10 }, {} }
  env.log[104] = { title = "Sub" }
  pt = Q.FromQuestie(104, true, 0, 0, 0)
  t.check(pt and pt.x == 200 and pt.y == 200, "a sub-zone is placed on its parent zone's map")
end)

def("options", "quest: QuestieDB is asked for by contract, and a refusal does not fall back to the global", function(t)
  local lib = fakeQuestieDB(t, {})
  local asked, name
  lib.RequireContract = function() error("the old check must not run") end
  swap(t, "LibQuestieDB", nil)
  swap(t, "GetLibQuestieDB", function(v, who) asked, name = v, who return lib end)
  GN.QDB.Forget()
  t.check(GN.QDB.Fit() ~= nil and asked == 6 and name == "GrandNavigator", "GetLibQuestieDB(6, addon name) is used", tostring(asked))
  swap(t, "LibQuestieDB", lib)
  swap(t, "GetLibQuestieDB", function() return nil, "refused" end)
  GN.QDB.Forget()
  local f, why = GN.QDB.Fit()
  t.check(f == nil and why == "failed", "a refused contract says so", tostring(why))
  GN.QDB.Forget()
end)

def("options", "quest: QuestieDB missing, still starting or the wrong version gives a reason, not an error", function(t)
  swap(t, "GetLibQuestieDB", nil)
  local env = questEnv(t)
  local Q, QDB = GN.Quest, GN.QDB
  local f, why = QDB.Fit()
  t.check(f == nil and why == "missing", "not installed", tostring(why))
  swap(t, "LibQuestieDB", { RequireContract = function() return false end })
  QDB.Forget()
  f, why = QDB.Fit()
  t.check(f == nil and why == "failed", "another contract", tostring(why))
  swap(t, "LibQuestieDB", { RequireContract = function() error("boom") end })
  QDB.Forget()
  f, why = QDB.Fit()
  t.check(f == nil and why == "failed", "an error inside the library is caught", tostring(why))
  fakeQuestieDB(t, {})
  swap(t, "Questie", { API = { isReady = false } })
  QDB.Forget()
  f, why = QDB.Fit()
  t.check(f == nil and why == "waiting", "Questie still starting", tostring(why))
  swap(t, "Questie", { API = { isReady = true } })
  QDB.Forget()
  t.check(QDB.Fit() ~= nil, "ready")
  t.check(QDB.TableFrom("os.exit()") == nil and QDB.TableFrom("return {1}") ~= nil and QDB.TableFrom(5) == nil, "a zone table is only read as data")
  -- source choices: auto falls back to the client, questie does not
  swap(t, "LibQuestieDB", nil)
  QDB.Forget()
  env.log[100] = { title = "Boars", ui = 1429 }
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4 } }
  local pt = Q.Resolve(100, "auto")
  t.check(pt and pt.how == "client pin", "auto uses the client when there is no QuestieDB")
  t.check(Q.Resolve(100, "questie") == nil, "source questie has no fallback")
  t.check(Q.SetSource("native") and Q.Source() == "native" and Q.SetSource("auto") and Q.Source() == "auto" and not Q.SetSource("bogus"), "source setting")
end)

def("options", "quest: the focused quest is followed only when no other goal is set", function(t)
  local env = questEnv(t)
  local Q, N = GN.Quest, GN.Nav
  local calls = fakeGoTo(t)
  N.dest = nil
  env.log[100] = { title = "Boars", ui = 1429 }
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4 } }
  Q.Step()
  t.check(#calls == 0, "no focus, no route")
  env.focus = 100
  Q.Step()
  t.check(#calls == 1 and calls[1].src == "quest" and calls[1].x == 300 and calls[1].y == 400, "a focused quest with no goal is routed to", #calls)
  t.check(N.dest and N.dest.questID == 100 and N.dest.arrive == Q.ARRIVE and N.dest.title == "Boars", "the goal carries the quest, a wider arrival and the title")
  Q.Step(); Q.Step()
  t.check(#calls == 1, "the same quest is not routed again")
  -- a pin takes over, and the quest waits
  N.dest = { map = 0, x = 5, y = 5, src = "pin" }
  Q.Step()
  t.check(#calls == 1 and N.dest.src == "pin", "a map pin is never replaced by the quest")
  N.dest = nil -- the pin ended
  Q.Step()
  t.check(#calls == 2 and calls[2].src == "quest", "when the other goal is over the quest takes over again")
  for _, src in ipairs({ "way", "corpse", "trip", "go" }) do
    N.dest = { map = 0, x = 5, y = 5, src = src }
    Q.Step()
    t.check(#calls == 2 and N.dest.src == src, src .. " goal is not replaced")
  end
  -- focusing another quest while a goal leads is the newest request: it replaces the goal
  env.log[101] = { title = "Wolves", ui = 1429 }
  env.pois[1429][2] = { questID = 101, x = 0.8, y = 0.9 }
  N.dest = { map = 0, x = 5, y = 5, src = "way" }
  env.focus = 101
  Q.Step()
  t.check(#calls == 3 and calls[3].src == "quest" and calls[3].x == 800, "a quest focused after a waypoint replaces the waypoint", #calls)
  N.dest = { map = 0, x = 5, y = 5, src = "pin" }
  Q.Step(); Q.Step()
  t.check(#calls == 3 and N.dest.src == "pin", "the same focus does not replace a goal set after it")
  env.focus = 100
  Q.Step()
  t.check(#calls == 4 and calls[4].x == 300, "and a focus that changes again does", #calls)
  N.dest = nil
  -- off
  Q.SetOn(false)
  env.reset()
  Q.Step()
  t.check(#calls == 4, "off: nothing starts")
  Q.SetOn(true)
  -- ghost
  env.ghost = true
  Q.Step()
  t.check(#calls == 4, "a ghost runs to the corpse, not to a quest")
  env.ghost = false
  Q.Step()
  t.check(#calls == 5, "alive again: the quest route starts")
end)

def("options", "quest: stopping ends the route until the quest changes; a cleared focus stops it", function(t)
  local env = questEnv(t)
  local Q, N = GN.Quest, GN.Nav
  local calls = fakeGoTo(t)
  N.dest = nil
  env.log[100] = { title = "Boars", ui = 1429, objs = { { text = "Boar: 0/8", numFulfilled = 0 } } }
  env.log[101] = { title = "Wolves", ui = 1429 }
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4 }, { questID = 101, x = 0.8, y = 0.9 } }
  env.focus = 100
  Q.Step()
  t.check(#calls == 1, "started")
  N.dest = nil -- /gn stop
  Q.Step(); Q.Step()
  t.check(#calls == 1, "after the route ends nothing restarts it")
  env.log[100].objs[1].numFulfilled = 3
  Q.Step()
  t.check(#calls == 2, "progress on the quest routes again", #calls)
  N.dest = nil
  Q.Step()
  env.log[100].complete = true
  Q.Step()
  t.check(#calls == 3 and N.dest.title == "Boars (turn in)", "a complete quest routes to the turn-in", N.dest and N.dest.title)
  -- another focus
  env.focus = 101
  Q.Step()
  t.check(#calls == 4 and calls[4].x == 800 and N.dest.questID == 101, "focusing another quest routes to it")
  -- cleared
  env.focus = nil
  Q.Step()
  t.check(N.dest == nil, "no focus any more: the quest route is stopped")
  -- a quest with no place is tried once, then left for a while
  env.log[102] = { title = "Nowhere", ui = 0 }
  env.focus = 102
  Q.Step()
  t.check(#calls == 4 and Q.state.retryAt > GetTime(), "no place: no route, and a pause before the next look")
  Q.Step()
  t.check(#calls == 4, "no new try during the pause")
end)

def("options", "quest: a new place near the one being walked only renames it; standing in the area still routes", function(t)
  local env = questEnv(t)
  local Q, N = GN.Quest, GN.Nav
  local calls = fakeGoTo(t)
  N.dest = nil
  env.log[100] = { title = "Boars", ui = 1429, objs = { { text = "Boar: 0/8", numFulfilled = 0 } } }
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4 } }
  env.focus = 100
  Q.Step()
  t.check(#calls == 1, "started")
  -- the objective moves 20 yards: same route
  env.pois[1429] = { { questID = 100, x = 0.31, y = 0.41 } }
  env.log[100].objs[1].numFulfilled = 1
  Q.Step()
  t.check(#calls == 1, "a place within 40 yards is the same place")
  -- 300 yards away: a new route
  env.pois[1429] = { { questID = 100, x = 0.6, y = 0.4 } }
  env.log[100].objs[1].numFulfilled = 2
  Q.Step()
  t.check(#calls == 2 and calls[2].x == 600, "a place far away is a new route")
  -- standing in the area
  N.dest = nil
  env.px, env.py = 590, 395
  env.log[100].objs[1].numFulfilled = 3
  Q.Step()
  t.check(#calls == 3, "a place you stand in still gets its route, so it is there when you walk away", #calls)
end)

def("options", "quest: /gn quest routes now, on and off, and the source", function(t)
  local env = questEnv(t)
  local Q, N = GN.Quest, GN.Nav
  local calls = fakeGoTo(t)
  N.dest = nil
  env.log[100] = { title = "Boars", ui = 1429 }
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4 } }
  GN.Cmd("quest")
  t.check(#calls == 0, "no focus: nothing")
  env.focus = 100
  N.dest = { map = 0, x = 5, y = 5, src = "pin" }
  GN.Cmd("quest")
  t.check(#calls == 1 and calls[1].src == "quest", "the command routes even over another goal")
  N.dest = nil
  Q.Step()
  t.check(#calls == 1, "and the route it started is not started twice")
  GN.Cmd("quest off")
  t.check(not Q.On(), "off")
  GN.Cmd("quest on")
  t.check(Q.On(), "on")
  GN.Cmd("quest source questie")
  t.check(Q.Source() == "questie", "source set")
  GN.Cmd("quest source nonsense")
  t.check(Q.Source() == "questie", "a wrong source word changes nothing")
  GN.Cmd("quest source auto")
  t.check(Q.Source() == "auto" and GN.DB().opts.questSource == nil, "auto is the default and is not saved")
end)

def("options", "quest: a route restored after /reload is taken over, not started again", function(t)
  local env = questEnv(t)
  local Q, N = GN.Quest, GN.Nav
  local calls = fakeGoTo(t)
  env.log[100] = { title = "Boars", ui = 1429 }
  env.pois[1429] = { { questID = 100, x = 0.3, y = 0.4 } }
  env.focus = 100
  N.dest = { map = 0, x = 300, y = 400, src = "quest" } -- what Nav restores
  Q.Step()
  t.check(#calls == 0 and N.dest.questID == 100 and Q.state.running, "adopted")
  -- before Nav has put a saved pin back (login), the saved goal still leads
  N.dest, Q.state.running, Q.state.id = nil, nil, nil
  GN.DB().dest = { map = 0, x = 1, y = 2, src = "pin" }
  Q.Step()
  t.check(#calls == 0, "a saved pin that is not back yet is not overtaken by the quest")
  GN.DB().dest = nil
  N.dest = { map = 0, x = 300, y = 400, src = "quest" }
  Q.Step()
  N.dest = nil
  Q.Step()
  t.check(#calls == 0, "and its end is an end")
end)

-- Services: the nearest repair, inn, flight master... from QuestieDB ---------------------------------------------------------------------------
local function servicesEnv(t, extra)
  local env = questEnv(t)
  local S = GN.Services
  S.Forget()
  t.cleanup(function() S.Forget() end)
  swap(t, "UnitFactionGroup", function() return env.faction or "Alliance" end)
  swap(t, "UnitClass", function() return "Warrior", "WARRIOR" end)
  local api, oldWalk = GN.API, GN.API.CanWalk
  env.walk = function() return true end
  api.CanWalk = function(a, b) return env.walk(a, b) end
  t.cleanup(function() api.CanWalk = oldWalk end)
  local def = { reads = 0, npcs = {}, npcInfo = {} }
  local function add(id, flags, name, sub, fac, area, x, y)
    def.npcInfo[id] = { flags = flags, name = name, sub = sub, fac = fac }
    if area then def.npcs[id] = { [area] = { { x, y } } } end
  end
  -- flags: repair 4096, flight 8192, inn 65536, vendor 128, trainer 16 (see fakeQuestieDB)
  add(1, 4096, "Smith Near", nil, "A", 12, 10, 10)             -- (100, 100)
  add(2, 4096 + 128, "Smith Far", nil, nil, 12, 90, 90)         -- (900, 900), neutral
  add(3, 4096, "Horde Smith", nil, "H", 12, 5, 5)               -- (50, 50), Horde only
  add(4, 4096, "Other Smith", nil, nil, 40, 1, 1)               -- on the other continent
  add(5, 65536, "Innkeeper Ann", "Innkeeper", "AH", 12, 20, 20)
  add(6, 16, "Grunn", "Warrior Trainer", "A", 12, 60, 60)
  add(7, 16, "Mira", "Mage Trainer", "A", 12, 30, 30)
  add(8, 16, "Thrain", "Mining Trainer", "A", 12, 40, 40)
  add(9, 8192, "Gryphon Master", nil, "A", 40, 50, 50)           -- flight master on the other continent only
  add(10, 128, "Roamer", nil, nil, nil)                         -- no known place
  add(11, 0, "Nobody", nil, nil, 12, 1, 1)                      -- no service
  if extra then extra(def) end
  local lib = fakeQuestieDB(t, def)
  lib.Enum.npcFlags = { REPAIR = 4096, FLIGHT_MASTER = 8192, INNKEEPER = 65536, VENDOR = 128, TRAINER = 16, SPIRIT_HEALER = 32,
    BANKER = 131072, BATTLEMASTER = 1048576, AUCTIONEER = 2097152, STABLEMASTER = 4194304 }
  lib.Npc.GetAllIds = function() local ids = {} for id in pairs(def.npcInfo) do ids[#ids + 1] = id end table.sort(ids) return ids end
  lib.Npc.npcFlags = function(id) def.reads = def.reads + 1; local i = def.npcInfo[id]; return i and i.flags end
  lib.Npc.name = function(id) local i = def.npcInfo[id]; return i and i.name end
  lib.Npc.subName = function(id) local i = def.npcInfo[id]; return i and i.sub end
  lib.Npc.friendlyToFaction = function(id) local i = def.npcInfo[id]; return i and i.fac end
  GN.QDB.Forget()
  env.def = def
  return env
end

local function find(t, query)
  local res
  GN.Services.Find(query, function(r) res = r end)
  t.wait(function() return res ~= nil end, 10)
  return res
end

def("options", "theme: themes follow the list and the compass", function(t)
  local T = GN.SearchTheme
  local o = GN.DB().opts
  local old = o.findTheme
  t.cleanup(function() o.findTheme = old end)
  swap(t, "GrandCompassHUDDB", { bgMode = "solid", bgSolid = { 0.1, 0.2, 0.3 }, cardinalColor = { 1, 0, 0 }, textColor = { 0, 1, 0 }, themes = { Mine = {} } })
  T.Set(T.LIVE)
  t.check(T.Palette().bg[3] == 0.3, "match reads the compass")
  T.Set("Dracula")
  t.check(T.Name() == "Dracula" and T.Palette().accent[3] > 0.9, "a built-in theme", T.Name())
  local names = T.Names()
  t.check(names[#names] == "hud:Mine", "the compass's saved themes are listed", names[#names])
  T.Set("hud:Mine")
  t.check(T.Palette().bg ~= nil, "a broken saved theme falls back to the faction colours")
  local got
  local fs = { SetFont = function(_, path, size, flags) got = { path, size, flags } return true end }
  t.check(GN.LocFont(fs, "Fonts\\FRIZQT__.TTF", 12, "") == fs and got and got[2] == 12, "LocFont sets a font string")
  t.check(GN.LocFont(nil, "Fonts\\FRIZQT__.TTF", 12) == nil, "LocFont ignores non-widgets")
end)

def("options", "corpse: a death in a dungeon leads back to its entrance", function(t)
  local G, db = GN.Goals, GN.DB()
  local oldE, oldD, env, pw, ghost = db.entrance, db.diedInside, GN.Env.inInstance, GN.PlayerWorld, GN.IsGhost
  t.cleanup(function() db.entrance, db.diedInside, GN.Env.inInstance, GN.PlayerWorld, GN.IsGhost = oldE, oldD, env, pw, ghost end)
  local inside = false
  GN.Env.inInstance = function() return inside end
  GN.IsGhost = function() return false end
  GN.PlayerWorld = function() return 0, 100, 200 end
  G.TrackOutside()
  inside = true
  GN.PlayerWorld = function() return nil end
  G.TrackOutside()
  G.EnteredWorld()
  db.diedInside = true
  local map, x, y = G.Entrance()
  t.check(map == 0 and x == 100 and y == 200, "the last spot outside is the entrance", tostring(x))
  db.diedInside = nil
  t.check(G.Entrance() == nil, "not used for a death outdoors")
end)

def("options", "goal floor: the flat sheet under Stormwind is not taken for a cave", function(t)
  if not GN.Mesh.Has(0) then return t.skip("no data for the Eastern Kingdoms") end
  local r = GN.Search.Find(0, { x = -8600.6, y = 796, z = 104.3 }, { x = -8440, y = 329 }, {})
  if not r.ok then return t.skip("the route is not found") end
  local last = r.points[#r.points]
  t.check(last.z > 100, "a goal without a height ends on the floor above, not under the city", format("z %.1f", last.z))
end)

def("options", "services: queries are read as a kind and a word", function(t)
  local S = GN.Services
  local k, f = S.Parse("repair")
  t.check(k == "repair" and f == nil, "a kind alone", tostring(k))
  k, f = S.Parse("  Trainer  Mining ")
  t.check(k == "trainer" and f == "mining", "a kind and a word, any case", tostring(k) .. "/" .. tostring(f))
  k, f = S.Parse("fp")
  t.check(k == "flight" and f == nil, "an alias", tostring(k))
  k, f = S.Parse("blacksmithing")
  t.check(k == nil and f == "blacksmithing", "a word that is no kind is a filter over every service")
  k, f = S.Parse("")
  t.check(k == nil and f == nil, "nothing")
  t.check(S.Kind("AH") == "auction" and S.Kind("bogus") == nil and S.Kind(5) == nil, "kind words")
  t.check(S.HasBit(4096 + 128, 4096) and not S.HasBit(4096, 128) and S.HasBit(8192, 8192) and not S.HasBit(5, 0), "a flag is one bit of the mask")
end)

def("options", "services: the nearest of a kind for your faction, on your continent", function(t)
  local env = servicesEnv(t)
  local res = find(t, "repair")
  t.check(res and res.ok and res.best.id == 1 and res.best.x == 100 and res.best.y == 100, "the nearest repair vendor", res and (res.ok and res.best.name or res.reason))
  t.check(res and res.ok and #res.others == 1 and res.others[1].id == 2, "the next one is listed; a Horde smith and another continent are not", res and res.others and #res.others)
  t.check(GN.Services.Ready(), "the index is kept")
  local reads = env.def.reads
  find(t, "inn")
  t.check(env.def.reads == reads, "a second look does not read the database again", env.def.reads - reads)
  env.faction = "Horde"
  res = find(t, "repair")
  t.check(res.ok and res.best.id == 3, "a Horde player gets the Horde smith, nearest first", res.ok and res.best.name)
  env.faction = "Alliance"
  res = find(t, "inn")
  t.check(res.ok and res.best.name == "Innkeeper Ann", "an NPC friendly to both counts")
  res = find(t, "flight")
  t.check(not res.ok and res.reason == "none_here", "a service only on the other continent says so", res and res.reason)
  res = find(t, "auction")
  t.check(not res.ok and res.reason == "none", "no NPC of that kind", res and res.reason)
  res = find(t, "vendor")
  t.check(res.ok and res.best.id == 2, "an NPC with no known place is skipped", res.ok and res.best.name)
  env.px, env.py = 880, 880
  res = find(t, "repair")
  t.check(res.ok and res.best.id == 2, "from elsewhere another one is the nearest", res.ok and res.best.name)
end)

def("options", "services: a spot the tile graph says is cut off is passed over", function(t)
  local env = servicesEnv(t)
  env.walk = function(a, b) return not (b.x == 100 and b.y == 100) end
  local res = find(t, "repair")
  t.check(res.ok and res.best.id == 2, "the nearest is unreachable, the next is chosen", res.ok and res.best.name)
  env.walk = function() return false end
  res = find(t, "repair")
  t.check(res.ok and res.best.id == 1, "when none can be reached the nearest is still offered", res.ok and res.best.name)
  env.walk = function() error("boom") end
  res = find(t, "repair")
  t.check(res.ok and res.best.id == 1, "a failing reachability check does not stop the search")
end)

def("options", "services: trainers - your class first, a word narrows", function(t)
  servicesEnv(t)
  local res = find(t, "trainer")
  t.check(res.ok and res.best.id == 6, "your class's trainer, though a mage's is nearer", res.ok and res.best.name)
  res = find(t, "trainer mining")
  t.check(res.ok and res.best.id == 8, "a word after the kind", res.ok and res.best.name)
  res = find(t, "mining")
  t.check(res.ok and res.best.id == 8, "a word alone searches every service", res.ok and res.best.name)
  res = find(t, "Mira")
  t.check(res.ok and res.best.id == 7, "a name matches too")
  res = find(t, "zzz")
  t.check(not res.ok and res.reason == "none", "a word nothing has")
  swap(t, "UnitClass", function() return "Paladin", "PALADIN" end)
  res = find(t, "trainer")
  t.check(res.ok and res.best.id == 7, "no trainer of your class: every trainer, nearest first", res.ok and res.best.name)
end)

def("options", "services: QuestieDB missing or not ready gives a reason", function(t)
  local env = servicesEnv(t)
  quiet(t)
  forgetErrors(t, "boom")
  swap(t, "LibQuestieDB", nil)
  GN.QDB.Forget(); GN.Services.Forget()
  local res = find(t, "repair")
  t.check(not res.ok and res.reason == "missing", "not installed", res and res.reason)
  t.check(GN.Services.Reason("missing"):find("QuestieDB", 1, true) ~= nil, "and says what to install")
  res = find(t, "")
  t.check(not res.ok and res.reason == "bad_query", "an empty query", res and res.reason)
  local lib = fakeQuestieDB(t, {})
  lib.Npc.GetAllIds = function() error("boom") end
  GN.QDB.Forget(); GN.Services.Forget()
  res = find(t, "repair")
  t.check(not res.ok, "an error inside QuestieDB is an answer, not a crash", res and res.reason)
end)

def("options", "services: /gn near routes to the nearest and says what it is", function(t)
  local env = servicesEnv(t)
  local N = GN.Nav
  local calls = fakeGoTo(t)
  N.dest = nil
  GN.Cmd("near")
  t.check(#calls == 0, "no words: the kinds are listed, nothing is routed")
  GN.Cmd("near repair")
  t.check(t.wait(function() return #calls > 0 end, 10), "a route is started")
  t.check(calls[1].src == "near" and calls[1].x == 100 and calls[1].y == 100, "to the nearest, from source 'near'")
  t.check(N.dest and N.dest.arrive == GN.Services.ARRIVE and N.dest.title == "Smith Near", "arriving at 10 yards, titled with the name")
  GN.Cmd("near trainer mining")
  t.check(t.wait(function() return #calls > 1 end, 10) and N.dest.title == "Thrain <Mining Trainer>", "a title carries the NPC's own title", N.dest and N.dest.title)
  GN.Cmd("near flight")
  t.sleep(0.5)
  t.check(#calls == 2, "nothing found: no route")
end)

-- Errors and hostile input -------------------------------------------------------------------------------------------------------------------------
def("options", "errors: reported once a minute with a count, never raised", function(t)
  local lines = quiet(t)
  forgetErrors(t, "gn-test-boom")
  local n0 = GN.errorCount
  t.check(GN.Fail("gn-test", "gn-test-boom one"), "Fail answers true")
  GN.Fail("gn-test", "gn-test-boom one")
  GN.Fail("gn-test", "gn-test-boom one")
  local shown = 0
  for _, l in ipairs(lines) do if l:find("gn-test-boom one", 1, true) then shown = shown + 1 end end
  t.check(shown == 1, "the same error three times is one chat line", shown)
  t.check(GN.errorCount == n0 + 3, "but all three are counted", GN.errorCount - n0)
  local rec
  for _, e in ipairs(GN.errors) do if e.msg == "gn-test-boom one" then rec = e end end
  t.check(rec and rec.count == 3 and rec.name == "gn-test", "one record with count 3")
  GN.Fail("gn-test", "gn-test-boom two")
  t.check(#lines >= 2, "a different error is shown at once")
  -- hostile text: pipes and control characters cannot garble the chat; any type is accepted
  GN.Fail("gn-test", "gn-test-boom |cffff0000red|r\nline")
  GN.Fail(nil, nil)
  GN.Fail({}, 0 / 0)
  local bad
  for _, l in ipairs(lines) do if l:find("|cffff0000red", 1, true) and not l:find("||cffff0000red", 1, true) then bad = l end end
  t.check(not bad, "pipes are doubled", bad)
  local saved = GN.DB().errors
  t.check(saved and #saved >= 1 and #saved <= 10, "errors are kept in the saved file (at most ten)", saved and #saved)
  -- a long run of different errors stays bounded
  for i = 1, 60 do GN.Fail("gn-test", "gn-test-boom flood " .. i) end
  t.check(#GN.errors <= 20, "the list is capped at 20", #GN.errors)
  local errShown = 0
  for _, l in ipairs(lines) do if l:find("flood", 1, true) then errShown = errShown + 1 end end
  t.check(errShown == 60, "each different error is still shown the first time", errShown)
end)

def("options", "errors: guarded functions, per-frame handlers, events and job callbacks keep going", function(t)
  quiet(t)
  forgetErrors(t, "gn-test-boom")
  local n0 = GN.errorCount
  local g = GN.Guard("guarded", function(a, b) if a == "bad" then error("gn-test-boom guard") end return a, b, 3 end)
  local r1, r2, r3 = g("ok", 2)
  t.check(r1 == "ok" and r2 == 2 and r3 == 3, "results pass through")
  t.check(select("#", g("bad")) == 0 and GN.errorCount == n0 + 1, "an error comes back as nothing and is counted")
  local timed = GN.Timed("gn-test timed", function(x) if x then error("gn-test-boom timed") end end)
  local ok = pcall(timed, true)
  t.check(ok and GN.errorCount == n0 + 2, "a per-frame handler does not raise")
  timed(false)
  -- events: the handler after a failing one still runs
  local ran = {}
  GN.events["GN_TEST_EVENT"] = {
    function() ran[#ran + 1] = "a" end,
    function() error("gn-test-boom event") end,
    function(ev, x) ran[#ran + 1] = "c" .. tostring(x) end,
  }
  t.cleanup(function() GN.events["GN_TEST_EVENT"] = nil end)
  GN.Dispatch("GN_TEST_EVENT", 7)
  t.check(table.concat(ran, ",") == "a,c7", "an error in one handler does not stop the next", table.concat(ran, ","))
  -- a job callback that raises
  local called = false
  GN.Run(function() return 1 end, function(ok2) called = true; error("gn-test-boom callback") end)
  t.check(t.wait(function() return called end, 5), "the callback ran")
  t.sleep(0.2)
  local seen
  for _, e in ipairs(GN.errors) do if e.msg:find("gn-test-boom callback", 1, true) then seen = e end end
  t.check(seen and seen.name == "job callback", "its error is reported, not raised", seen and seen.name)
  -- a job that raises
  local failed
  GN.Run(function() error("gn-test-boom job") end, function(ok2, err) failed = { ok2, err } end)
  t.check(t.wait(function() return failed end, 5) and failed[1] == false and tostring(failed[2]):find("gn-test-boom job", 1, true), "a failed job tells its caller")
  local seen2
  for _, e in ipairs(GN.errors) do if e.msg:find("gn-test-boom job", 1, true) and e.name == "job" then seen2 = e end end
  t.check(seen2 ~= nil, "and is reported once")
end)

-- Hostile values for the public functions: none may raise.
local HOSTILE = { 0 / 0, 1 / 0, -1 / 0, 1e308, -1e308, 0, 2 ^ 53, -1, true, false, "", "x", "1e999", "nan", "0 0", {}, { 0 / 0, 0 / 0 },
  { map = 0 / 0, x = 0 / 0, y = 0 / 0 }, { map = 0, x = 1 / 0, y = 0 }, { map = 0, x = 1, y = 2, z = 0 / 0 }, { map = "a", x = "b", y = "c" }, function() end, { 1, 2, 3 } }
local function hostileCalls(t, label, fn)
  local bad = {}
  local function try(...)
    local ok, err = GN.PCall(fn, ...) -- the plan's reads may give the frame back
    if not ok then bad[#bad + 1] = tostring(err):sub(1, 90) end
  end
  try()
  for _, v in ipairs(HOSTILE) do
    try(v); try(v, v); try(v, v, v, v)
    try(v, 5); try(5, v); try(v, {}); try({ map = 0, x = 1, y = 2 }, v)
  end
  t.check(#bad == 0, label .. " answers bad input without an error", bad[1])
end

def("options", "hostile input: the public API answers bad values without an error", function(t)
  quiet(t)
  fakeGoTo(t)
  local API = GrandNavigatorAPI
  local skip = { Stop = true, Track = true } -- Track keeps what it is given and is tried below
  local names = {}
  for name, fn in pairs(API) do if type(fn) == "function" then names[#names + 1] = name end end
  table.sort(names)
  t.check(#names >= 15, "the API has its functions", #names)
  for _, name in ipairs(names) do
    if not skip[name] and name ~= "On" then hostileCalls(t, "API." .. name, API[name]) end
  end
  -- Track keeps a tracked route running, so it is tried with ids that are removed again
  for _, v in ipairs(HOSTILE) do
    pcall(API.Track, v, { map = 0, x = 1, y = 2 }); pcall(API.Track, "gn-test", v); pcall(API.Untrack, v)
  end
  API.Untrack("gn-test")
  t.check(API.Track("gn-test", { map = 0, x = 1 / 0, y = 2 }) == nil, "a goal that is not a position is refused")
  -- On registers handlers: only a function is kept
  local h = API.On("route", "nope")
  t.check(h == nil, "a handler that is not a function is refused")
  for _, v in ipairs(HOSTILE) do pcall(API.On, v, v); pcall(API.Off, v) end
end)

def("options", "options page: it is registered in the client's settings, every control reads and writes its setting, rubbish is refused, and the menu is short", function(t)
  quiet(t)
  fakeGoTo(t)
  local O, UI = GN.Options, GN.UI
  t.check(O and UI and O.Register and O.Build and O.Open, "the options page and its widgets are loaded")
  local opts = GN.DB().opts
  local snapshot = {}
  for k, v in pairs(opts) do snapshot[k] = v end
  t.cleanup(function() for k in pairs(opts) do opts[k] = nil end for k, v in pairs(snapshot) do opts[k] = v end end)
  local seen = { registered = 0 }
  local live = O.categoryID -- set at login in the client, where the page is registered before any test runs; the harness registers it here, under the stand-in
  swap(t, "Settings", {
    RegisterCanvasLayoutCategory = function(panel, name) seen.panel, seen.name = panel, name; return { GetID = function() return 77 end } end,
    RegisterAddOnCategory = function() seen.registered = seen.registered + 1 end,
    OpenToCategory = function(id) seen.opened = id end,
  })
  if live then
    t.check(O.Register() == true and O.categoryID == live, "the page was given to the client's settings at login and stays registered", tostring(live))
  else
    t.check(O.Register() == true and seen.name == "Grand Navigator" and seen.panel == O.Frame() and O.categoryID == 77, "the page is given to the client's settings under its name", tostring(seen.name))
    t.check(O.Register() == true and seen.registered == 1, "registering again does nothing more")
  end
  local id = O.categoryID
  t.check(O.Open() == true and seen.opened == id, "Open asks the client to show the page")
  local panel = O.Build()
  local page = O.Page()
  t.check(panel and page and #page.controls >= 30 and #page.refreshers >= 20, "the page is built with its controls", page and tostring(#page.controls) or "no page")
  t.check(O.Build() == panel, "building again does nothing more")
  local errors = GN.errorCount or 0
  local kinds = { check = 0, button = 0, cycle = 0, slider = 0 }
  for _, c in ipairs(page.controls) do kinds[c.kind] = (kinds[c.kind] or 0) + 1 end
  t.check(kinds.check >= 14 and kinds.cycle >= 4 and kinds.slider >= 4 and kinds.button >= 6, "it has check boxes, cycle buttons, sliders and buttons", format("%d, %d, %d, %d", kinds.check, kinds.cycle, kinds.slider, kinds.button))
  -- every check box flips its setting (the stub's boxes keep no tick, so each answers as the client's would after the click)
  local flipped, boxes = 0, 0
  for _, c in ipairs(page.controls) do
    if c.kind == "check" and c.label then
      boxes = boxes + 1
      local before = c.get() and true or false
      c.GetChecked = function() return not before end
      c.onClick(c)
      if (c.get() and true or false) ~= before then flipped = flipped + 1 end
      c.GetChecked = function() return before end
      c.onClick(c)
    end
  end
  t.check(flipped == boxes and boxes >= 14, "clicking each check box flips its setting, and clicking again puts it back", format("%d of %d", flipped, boxes))
  -- every cycle button moves to another choice
  local moved, cycles = 0, 0
  for _, c in ipairs(page.controls) do
    if c.kind == "cycle" then
      cycles = cycles + 1
      local before = c.get()
      c.onClick(c)
      if c.get() ~= before then moved = moved + 1 end
    end
  end
  t.check(moved == cycles and cycles >= 4, "clicking each cycle button changes its choice", format("%d of %d", moved, cycles))
  -- the arrow's buttons: center it, put it back, and refuse a bad size
  local A = GN.Arrow
  local savedAt = GN.DB().opts.arrowAt
  t.cleanup(function() GN.DB().opts.arrowAt = savedAt end)
  for _, c in ipairs(page.controls) do
    if c.kind == "button" and c.text == "Center On The Screen" then c.onClick(c); t.check(GN.DB().opts.arrowAt and GN.DB().opts.arrowAt[1] == "CENTER", "the Center button centres the arrow") end
    if c.kind == "button" and c.text == "Back To The Top" then c.onClick(c); t.check(GN.DB().opts.arrowAt == nil, "the Back To The Top button forgets the place") end
  end
  t.check(A.SetSize(0 / 0) == false and A.SetSize("big") == false, "a bad arrow size is refused")
  -- every slider takes a value, and its box takes a typed number or refuses rubbish
  local worked, sliders = 0, 0
  for _, c in ipairs(page.controls) do
    if c.kind == "slider" then
      sliders = sliders + 1
      local lo, hi = 0, 1
      local before = c.get()
      local got = c.box.typeIn("50")
      local bad = c.box.typeIn("x") == false and c.box.typeIn(nil) == false and c.box.typeIn({}) == false and c.box.typeIn("1e999") == false
      local after = c.get()
      if bad and got and GN.GoodNumber(after) then worked = worked + 1 end
      c.apply(before)
    end
  end
  t.check(worked == sliders and sliders >= 4, "a typed number is taken (held to the range) and rubbish is refused", format("%d of %d", worked, sliders))
  GN.SetJobShare(GN.JOB_SHARE); GN.SetGuard(true)
  for _, c in ipairs(page.controls) do
    if c.kind == "slider" and c.title and c.title.GetText and c.title:GetText() == "Share Of A Frame" then
      t.check(c.box.typeIn("40") == 0.4 and abs(GN.JobShare() - 0.4) < 1e-9 and c.box.typeIn("9999") == 1 and GN.JobShare() == 1, "the frame guard's slider takes percent: 40 is 0.4, 9999 is held at 100")
    end
  end
  GN.SetJobShare(GN.JOB_SHARE)
  -- hostile input to the widget library, shared minimap hub, and shared /gdebug
  for _, bad in ipairs({ false, "x", 1, {}, function() end }) do
    t.check(pcall(UI.Tip, bad, "t", "b") and pcall(UI.Tip, {}, nil, nil), "UI.Tip answers rubbish without an error", tostring(bad))
    t.check(pcall(GN.ThemeKit.RegisterHub, bad, bad) and pcall(GN.ThemeKit.SetHubShown, bad) and pcall(GN.ThemeKit.SetHubAngle, bad),
      "ThemeKit hub API answers rubbish without an error", tostring(bad))
    t.check(pcall(GN.ThemeKit.RegisterDebug, bad, bad) and pcall(GN.ThemeKit.RunDebug, bad),
      "ThemeKit debug API answers rubbish without an error", tostring(bad))
    t.check(pcall(GN.ThemeKit.ApplyScanlines, bad, bad, bad) and pcall(GN.ThemeKit.ApplyCornerOrnaments, bad, bad, bad)
      and pcall(GN.ThemeKit.SetCornerOrnamentsAlpha, bad, bad),
      "ThemeKit scanlines and ornaments API answers rubbish without an error", tostring(bad))
  end
  t.check(pcall(GN.Nav.ApplyTheme) and pcall(GN.Bar.ApplyTheme), "Nav.ApplyTheme and Bar.ApplyTheme run without error")
  t.check(SLASH_GRANDNAVIGATOR1 == "/gn" and SLASH_GRANDNAVIGATOR2 == "/grandnavigator" and SLASH_GRANDDEBUG1 == "/gdebug",
    "standardized slash commands (/gn, /grandnavigator, /gdebug) are registered")
  t.check(pcall(GN.ThemeKit.SetHubAngle, 0 / 0) and pcall(GN.ThemeKit.SetHubAngle, math.huge), "SetHubAngle refuses NaN and Inf")
  page.Refresh()
  t.check((GN.errorCount or 0) == errors, "no error came of any of it")
  -- the menu is short, and has the buttons for the page and the arrow
  local entries = GN.Menu.Entries()
  local names = {}
  for _, e in ipairs(entries) do names[#names + 1] = tostring(e.text) end
  local text = table.concat(names, "|")
  t.check(#entries <= 12 and text:find("Options...", 1, true) and text:find("Show the arrow", 1, true), "the menu is short and has the options and arrow entries", #entries .. ": " .. text)
  for _, e in ipairs(entries) do
    t.check(not (e.text and (e.text:find("Route style", 1, true) or e.text:find("Trip switches", 1, true) or e.text:find("Line look", 1, true))), "the settings are not in the menu any more", tostring(e.text))
    if e.text == "Options..." then seen.opened = nil; e.fn(); t.check(seen.opened == id, "the menu's Options button opens the page") end
  end
  seen.opened = nil
  t.check(pcall(GN.Cmd, "options") and seen.opened == id, "/gn options opens the page")
  seen.opened = nil
  t.check(pcall(GN.Cmd, "") and seen.opened == id, "/gn with no arguments opens the options page")
  -- silent mode suppresses routine GN.Print while GN.Say still writes
  local heard = 0
  swap(t, "DEFAULT_CHAT_FRAME", { AddMessage = function() heard = heard + 1 end })
  local wasSilent = GN.SilentOn()
  t.cleanup(function() GN.SetSilent(wasSilent) end)
  GN.SetSilent(true)
  GN.Print("suppressed routine line")
  t.check(heard == 0, "Silent Mode suppresses GN.Print", tostring(heard))
  GN.Say("explicit line")
  t.check(heard == 1, "GN.Say still answers explicit queries while Silent Mode is on", tostring(heard))
  GN.SetSilent(false)
  GN.Print("normal line")
  t.check(heard == 2, "GN.Print resumes when Silent Mode is off", tostring(heard))
  t.check(GN.Menu.Button == nil or type(GN.Menu.Button) == "function", "Menu.Button accessor exists")
  swap(t, "Settings", nil)
  t.check(O.Open() == true or O.Open() == false, "without the client's settings a call answers with a line, not an error")
end)

def("options", "hostile input: goals, quests, services and the arrow answer bad values without an error", function(t)
  quiet(t)
  fakeGoTo(t)
  local opts = GN.DB().opts
  local snapshot = {}
  for k, v in pairs(opts) do snapshot[k] = v end
  t.cleanup(function() for k in pairs(opts) do opts[k] = nil end for k, v in pairs(snapshot) do opts[k] = v end end)
  for _, spec in ipairs({
    { "Goals", GN.Goals, { "ParseWay", "ZoneMap", "Way", "Clock", "Decorate", "Restore", "SetArrive", "SetTolerance", "Speed", "TrackerText", "CorpsePoint" } },
    { "Quest", GN.Quest, { "FromClient", "FromQuestie", "Nearest", "Resolve", "State", "SetSource", "Go" } },
    { "Services", GN.Services, { "Kind", "Parse", "Reason", "HasBit", "Find", "Go" } },
    { "QDB", GN.QDB, { "TableFrom", "UiMap", "Points", "NpcPoints", "ObjectPoints" } },
    { "Arrow", GN.Arrow, { "Angle", "Aim", "Ease", "Compute", "ValidPlace" } },
  }) do
    for _, fname in ipairs(spec[3]) do
      local fn = spec[2][fname]
      if type(fn) == "function" then hostileCalls(t, spec[1] .. "." .. fname, fn) else t.fail("%s.%s is missing", spec[1], fname) end
    end
  end
  hostileCalls(t, "Nav.GoTo", GN.Nav.GoTo)
end)

def("options", "hostile input: lift lookups answer bad values without an error", function(t)
  for _, v in ipairs({ 0 / 0, 1 / 0, "x", {}, true, -1e9 }) do
    local ok1, l = pcall(GN.Transport.Lifts, v)
    t.check(ok1 and type(l) == "table" and #l == 0, "Transport.Lifts(" .. tostring(v) .. ") is an empty list", (not ok1) and tostring(l) or nil)
    local ok2, n = pcall(GN.Search.LiftsNear, 0, v, v, 5)
    t.check(ok2 and type(n) == "table" and #n == 0, "Search.LiftsNear with x, y = " .. tostring(v) .. " is an empty list", (not ok2) and tostring(n) or nil)
    local ok4, secs = pcall(GN.Transport.LiftSecs, v, 1, 2)
    t.check(ok4 and secs == nil, "Transport.LiftSecs(" .. tostring(v) .. ", 1, 2) is nil", (not ok4) and tostring(secs) or nil)
    local ok3, m = pcall(GN.Search.LiftsNear, 0, 1596, 291, v)
    t.check(ok3 and type(m) == "table", "Search.LiftsNear with radius " .. tostring(v) .. " answers a list", (not ok3) and tostring(m) or nil)
  end
end)

def("options", "arrow: a new route's jump of the aim point is glided over; walking and turning are followed at once", function(t)
  local A = GN.Arrow
  local db = GN.DB()
  local was = db.opts.arrowSmooth
  t.cleanup(function() db.opts.arrowSmooth = was end)
  db.opts.arrowSmooth = nil
  t.check(A.SmoothOn(), "on by default")
  local x, y, g = A.Glide(0, 0, 1, 0, 0.05, false)
  t.check(x == 1 and y == 0 and not g, "a step of 1 yd (walking) is followed exactly", format("%.2f", x))
  x, y, g = A.Glide(0, 0, 40, 0, 0.05, false)
  t.check(g and x > 0 and x < 40, "a jump of 40 yd (a new route) is glided", format("%.1f yd of 40", x))
  local n = 0
  while g and n < 100 do x, y, g = A.Glide(x, y, 40, 0, 0.05, g); n = n + 1 end
  t.check(not g and x == 40 and n * 0.05 <= 0.6, "and it settles on the new aim within 0.6 s", format("%.2f s", n * 0.05))
  t.check(not A.SetSmooth(false) and db.opts.arrowSmooth == false, "switched off, it is saved")
  x, y, g = A.Glide(0, 0, 40, 0, 0.05, false)
  t.check(x == 40 and not g, "and off, a jump is followed at once")
  t.check(A.SetSmooth(true) and db.opts.arrowSmooth == nil, "switched on again, the default is not saved")
  for _, v in ipairs({ 0 / 0, 1 / 0, "x", {}, true }) do
    local ok, rx, ry = pcall(A.Glide, v, v, v, v, v, v)
    t.check(ok, "Glide with " .. tostring(v) .. " everywhere answers without an error", (not ok) and tostring(rx) or nil)
    local ok2, gx = pcall(A.Glide, 0, 0, 5, 5, v, true)
    t.check(ok2 and GN.Finite(gx), "a bad time step still gives a point", (not ok2) and tostring(gx) or nil)
  end
  -- Continuous aim low-pass filter and 3D sprite frame hysteresis
  local fx, fy = A.FilterAim(0, 0, 2, 0, 0.05)
  t.check(fx > 0 and fx < 2 and fy == 0, "FilterAim smoothly damps sub-3 yd aim shifts", format("%.2f", fx))
  local f0 = A.Frame(0)
  local fHold = A.FrameHyst(math.rad(4.5), f0) -- past 3.75 deg half-step, inside 3.75 + 1.5 deg deadband
  local fFlip = A.FrameHyst(math.rad(6.0), f0) -- past 5.25 deg deadband
  t.check(fHold == f0 and fFlip ~= f0, "FrameHyst holds across +/-1.5 deg deadband and switches cleanly beyond it", format("%d/%d/%d", f0, fHold, fFlip))
  -- Continuous Pure-Pursuit steering: no 3 yd cliff jump when running parallel to a spine
  local spine = { { x = 0, y = 0, z = 0 }, { x = 100, y = 0, z = 0 }, { x = 200, y = 0, z = 0 } }
  local rt = { ok = true, map = 0, base = spine, points = spine, length = 200 }
  local s1x = GN.Nav.Steer(rt, 20, 2.9)
  local s2x = GN.Nav.Steer(rt, 20, 3.1)
  t.check(s1x and s2x and math.abs(s2x - s1x) < 2, "Nav.Steer is continuous across 3 yd off-line (no 160 yd mode-flip)", format("%.1f vs %.1f", s1x or -1, s2x or -1))
  -- Interior fine-tuning mode: when IsIndoors() is true, never cut past doorway corners or long-blend through walls
  local oldIndoors = GN.Env.indoors
  t.cleanup(function() GN.Env.indoors = oldIndoors end)
  GN.Env.indoors = function() return true end
  local cornerSpine = { { x = 0, y = 0, z = 0 }, { x = 3, y = 0, z = 0 }, { x = 3, y = 20, z = 0 } }
  local crt = { ok = true, map = 0, base = cornerSpine, points = cornerSpine, length = 23 }
  local ix, iy = GN.Nav.Steer(crt, 0, 0)
  t.check(ix == 3 and iy == 0, "Indoors: Nav.Steer targets doorway corner instead of cutting through wall", format("%.1f,%.1f", ix or -1, iy or -1))
  local ix2, iy2 = GN.Nav.Steer(crt, 2.8, 0)
  t.check(ix2 and iy2 and iy2 > 1, "Indoors: standing right on the corner advances down the next hallway segment", format("%.1f,%.1f", ix2 or -1, iy2 or -1))
  local bt = GN.Nav.Test.blendTarget(crt, cornerSpine, 1, { x = 0, y = 0, z = 0 }, 4, 0, 4, 0)
  t.check(bt == nil, "Indoors: blendTarget is disabled so long straight shortcuts never cross walls")
  GN.Env.indoors = oldIndoors
  -- API.Aim() with no id returns the steered aim matching Nav.Steer with all version-1 fields intact.
  local oldDest, oldRoute, oldPW = GN.Nav.dest, GN.lastRoute, GN.PlayerWorld
  t.cleanup(function() GN.Nav.dest, GN.lastRoute, GN.PlayerWorld = oldDest, oldRoute, oldPW end)
  GN.Nav.dest = { map = 0, x = 200, y = 0, src = "go" }
  GN.lastRoute = rt
  GN.PlayerWorld = function() return 0, 20, 0 end
  local apiAim = GN.API.Aim()
  t.check(apiAim and apiAim.steered == true and apiAim.dist > 0 and apiAim.left > 0 and apiAim.point and apiAim.point.x > 25,
    "API.Aim() returns steered lookahead matching Nav.Steer", apiAim and format("x=%.1f dist=%.1f", apiAim.point and apiAim.point.x or -1, apiAim.dist or -1) or "nil")
  -- blendTarget hysteresis: riding past a cached rejoin point on the same long segment must not hold onto the point behind q (V-hook)
  local longRoad = { { x = -9100, y = 200, z = 75 }, { x = -9300, y = 200, z = 75 } }
  local lrt = { ok = true, map = 0, base = longRoad, points = longRoad, length = 200,
    blend = { ok = true, t = GetTime(), px = -9150, py = 208, tj = 1, target = { x = -9140, y = 200, z = 75 } } }
  local bt2 = GN.Nav.Test.blendTarget(lrt, longRoad, 1, { x = -9155, y = 200, z = 75 }, 8, -9155, 208, 0)
  t.check(not bt2 or bt2.x < -9155, "blendTarget drops cached rejoin point once player rides past it on the same segment", bt2 and tostring(bt2.x) or "nil")
  -- Progressive draft callback: Search.Find delivers a walkable provisional draft before chord smoothing finishes
  local draftSeen = nil
  local pr = GN.Search.Find(0, { x = -8846.5, y = 654.6, z = 97.4 }, { x = -9246.9, y = 118.3 }, { style = "balanced", onDraft = function(d) draftSeen = d end })
  t.check(pr.ok and draftSeen and draftSeen.provisional and draftSeen.points and #draftSeen.points >= 2, "Search.Find emits a progressive provisional draft before finishing")
  -- Stormwind Trade District underground floor guard: walking at z=96.0 while not falling never drops 36 yd onto z=59.7
  local st = GN.Floor.state
  local savedF = { map = st.map, x = st.x, y = st.y, z = st.z, known = st.known, how = st.how, hyp = st.hyp }
  t.cleanup(function()
    st.map, st.x, st.y, st.z, st.known, st.how, st.hyp = savedF.map, savedF.x, savedF.y, savedF.z, savedF.known, savedF.how, savedF.hyp
  end)
  GN.Floor.Update(0, -8810.0, 667.5)
  GN.Floor.Anchor(0, -8810.0, 667.5, 96.0, 3, "test")
  GN.Floor.Update(0, -8807.7, 667.5)
  t.check(st.known and st.z and st.z > 90, "Floor.Update stays on Stormwind z=96 floor instead of dropping to z=59.7 underground", tostring(st.z))
  -- Ambiguous Stormwind walks: starting next to a wall, walking over long street polygons, and outdoor trail replay must never lock onto z<80
  st.hyp, st.map, st.x, st.y = {}, nil, nil, nil
  GN.Floor.Update(0, -8813.5, 660.0)
  t.check(not (st.known and st.z and st.z < 80), "Floor.Update next to Stormwind AH wall does not lock onto underground z=59.7", tostring(st.how) .. " z=" .. tostring(st.z))
  local swDrop = nil
  for _, pair in ipairs({
    { -8835, 490, 109, -8776.1, 669.5, 103.9 },
    { -8776.1, 669.5, 103.9, -8913, 556, 94 },
  }) do
    local swr = GN.Search.Find(0, { x = pair[1], y = pair[2], z = pair[3] }, { x = pair[4], y = pair[5], z = pair[6] })
    if swr and swr.ok and swr.points then
      st.hyp, st.map, st.x, st.y = {}, nil, nil, nil
      for i = 1, #swr.points - 1 do
        local p1, p2 = swr.points[i], swr.points[i + 1]
        local seg = sqrt((p2.x - p1.x) ^ 2 + (p2.y - p1.y) ^ 2)
        local nStep = max(1, math.ceil(seg / 2.0))
        for s = 0, nStep do
          if not (i > 1 and s == 0) then
            local f = s / nStep
            GN.Floor.Update(0, p1.x + (p2.x - p1.x) * f, p1.y + (p2.y - p1.y) * f)
            if st.known and st.z and st.z < 80 then
              swDrop = format("how=%s z=%.1f at %.1f,%.1f", tostring(st.how), st.z, p1.x + (p2.x - p1.x) * f, p1.y + (p2.y - p1.y) * f)
              break
            end
          end
        end
        if swDrop then break end
      end
    end
    if swDrop then break end
  end
  t.check(swDrop == nil, "Ambiguous Stormwind street walks never lock onto underground/canal layer", swDrop)
  -- Both endpoint walks must be considered even when a lift is absent from the coarse graph.
  local trip = GN.Transport.Check({ map = 0, x = -8847.5, y = 645.4 }, { map = 0, x = 1648.1, y = 224.2 },
    { faction = "A", speed = 7, allKnown = true, noTeleport = true })
  local flight = false
  for _, l in ipairs(trip.legs or {}) do if l.kind == "flight" then flight = true end end
  t.check(trip.ok and (flight or GN.Transport.Disabled("flight")), "Stormwind to Undercity considers a flight and the final lift walk")
  -- Faction hazard layer: flags Sun Rock Retreat for Alliance and excludes neutral Booty Bay
  local H = GN.Hazards
  if H then
    local hzK = H.For(1, { x = 139, y = 1326 }, { x = 2750, y = -390 }, { faction = "A", avoidEnemies = true })
    local rSR, cSR = GN.Mesh.TileOf(966.6, 1040.3)
    t.check(hzK and H.Factor(hzK, rSR * 64 + cSR, 966.6, 1040.3) > 5, "Hazards penalizes Sun Rock Retreat for Alliance")
    local hzE = H.For(0, { x = -10000, y = 0 }, { x = -13000, y = 0 }, { faction = "A", avoidEnemies = true })
    local rBB, cBB = GN.Mesh.TileOf(-14444.3, 509.6)
    t.check(not hzE or H.Factor(hzE, rBB * 64 + cBB, -14444.3, 509.6) == 1, "Hazards excludes neutral Booty Bay")
    local function at(map, x, y, faction, fx, fy)
      local hz = H.For(map, { x = fx or -10000, y = fy or 0 }, { x = -13000, y = 0 }, { faction = faction, avoidEnemies = true })
      local r, c = GN.Mesh.TileOf(x, y)
      return hz and H.Factor(hz, r * 64 + c, x, y) or 1
    end
    t.check(at(1, 1700, -4100, "A") > 5, "Hazards covers Orgrimmar beyond its flight master circle, for Alliance")
    t.check(at(1, 320, -4710, "A") > 5, "Hazards covers Razor Hill, a town with no flight master, for Alliance")
    t.check(at(0, -8850, 900, "H") > 5 and at(0, -8850, 900, "A") == 1, "Hazards covers Stormwind for Horde only")
    t.check(at(1, 320, -4710, "A", 300, -4700) == 1, "Hazards drops an area that a route starts inside")
  end
end)

def("options", "hostile input: Gates.Polish answers bad values without an error", function(t)
  for _, v in ipairs({ 0 / 0, 1 / 0, "x", {}, true, -1e9 }) do
    local ok1, r1 = pcall(GN.Gates.Polish, v, v, v)
    t.check(ok1 and r1 == nil, "Gates.Polish(" .. tostring(v) .. " for everything) is nil", (not ok1) and tostring(r1) or nil)
    local ok2, r2 = pcall(GN.Gates.Polish, 0, { v, v, v, v }, 1)
    t.check(ok2 and r2 == nil, "a route made of " .. tostring(v) .. " is nil", (not ok2) and tostring(r2) or nil)
    local ok3, r3 = pcall(GN.Gates.Polish, 0, { { x = v, y = v }, { x = 1, y = 1 }, { x = 2, y = 2 } }, v)
    t.check(ok3 and r3 == nil, "bad points and a bad index are nil", (not ok3) and tostring(r3) or nil)
  end
end)

def("options", "hostile input: every slash command answers bad text with a chat line, not an error", function(t)
  local lines = quiet(t)
  fakeGoTo(t)
  local opts = GN.DB().opts
  local snapshot = {}
  for k, v in pairs(opts) do snapshot[k] = v end
  t.cleanup(function() for k in pairs(opts) do opts[k] = nil end for k, v in pairs(snapshot) do opts[k] = v end end)
  local deny = { suite = true, auto = true, clear = true, export = true, mesh = true, diag = true, debug = true, bar = true, rec = true, draw = true, log = true,
    bad = true, cache = true, quick = true, test = true, overlay = true, status = true, help = true, taxi = true, stop = true }
  local texts = { "", "x", "nan", "inf", "-inf", "1e999", "0 0", "-1 -1", "nan nan nan", "1e308 1e308", "|cffff0000red|r", "|", "%s%d%", "unlock", "auto", "source bogus",
    "Elwynn Forest nan nan", "Elwynn Forest 50 50 " .. ("t"):rep(2000), ("9"):rep(300), ", ,", "repair", "trainer nan", "-5", "5.5.5" }
  local names, tried, bad = {}, 0, {}
  for name in pairs(GN.Commands) do names[#names + 1] = name end
  table.sort(names)
  t.check(#names >= 35, "the command table is readable", #names)
  for _, name in ipairs(names) do
    if not deny[name] and not name:find("^no") then
      for _, text in ipairs(texts) do
        for i = #lines, 1, -1 do lines[i] = nil end
        GN.Cmd(name .. " " .. text)
        tried = tried + 1
        for _, l in ipairs(lines) do
          if l:find("error in /gn", 1, true) then bad[#bad + 1] = name .. " " .. text:sub(1, 20) .. " -> " .. l:sub(1, 110) end
        end
      end
    end
    GN.Slice()
  end
  t.check(#bad == 0, "no command raises on bad text (" .. tried .. " tries)", bad[1])
  t.sleep(0.5) -- jobs a command started finish inside the quiet window
end)

def("options", "errors: /gn errors lists what was caught and clear forgets it", function(t)
  local lines = quiet(t)
  forgetErrors(t, "gn-test-boom")
  GN.Fail("gn-test", "gn-test-boom listed")
  for i = #lines, 1, -1 do lines[i] = nil end
  GN.Cmd("errors")
  local text = table.concat(lines, "\n")
  t.check(text:find("gn-test-boom listed", 1, true) ~= nil and text:find("caught since load", 1, true) ~= nil, "the command lists it")
  local status = table.concat(GN.Debug.StatusLines(), "\n")
  t.check(status:find("errors caught since load", 1, true) ~= nil and status:find("gn-test-boom listed", 1, true) ~= nil, "status and bad-route reports carry it")
end)

def("options", "route styles: each gives a sound route and Balanced keeps to the road more than Fastest", function(t)
  local c = CASES[1] -- Stormwind to Goldshire, with road on the way
  local from, to = { x = c[3], y = c[4] }, { x = c[5], y = c[6] }
  local db = GN.DB()
  local before = db.opts.style
  t.cleanup(function() db.opts.style = before end)
  db.opts.style = "fastest" -- a saved choice must not change what a style asked for gives
  local got, line = {}, {}
  for _, name in ipairs(GN.Search.STYLE_ORDER) do
    local ok, res = X.safely(t, name, GN.Search.Find, c[2], from, to, { style = name })
    if ok and t.check(res.ok, name .. " finds the route", tostring(res.reason)) then
      local p = X.soundRoute(res, from, to, 36)
      t.check(p == nil, name .. " is a sound route", p)
      local shape = GN.Audit.Shape(c[2], res.points)
      got[name] = { length = res.length, road = shape.road or 0 }
      line[#line + 1] = format("%s %.0f yd, road %.0f%%, %d bends%s", name, res.length, (shape.road or 0) * 100, shape.bends, res.second and " (second search)" or format(" (%d steps)", res.expansions or 0))
    end
  end
  t.info("%s", table.concat(line, "; "))
  if got.fastest and got.balanced then
    t.check(got.balanced.road >= got.fastest.road + 0.2, "Balanced is on the road clearly more than Fastest", format("%.2f against %.2f", got.balanced.road, got.fastest.road))
    t.check(got.balanced.length <= got.fastest.length * 1.15, "Balanced is at most 15% longer than Fastest", format("%.0f against %.0f", got.balanced.length, got.fastest.length))
    t.check(got.fastest.length <= got.balanced.length * 1.03, "Fastest is no longer than Balanced", format("%.0f against %.0f", got.fastest.length, got.balanced.length))
    t.check(abs(got.balanced.length - c[7]) <= c[7] * 0.05, "Balanced is the recorded route", format("%.0f against %d", got.balanced.length, c[7]))
  end
end)

def("options", "Audit.Shape measures bends, grade, road and climb of a line", function(t)
  local pts = { { x = 0, y = 0, z = 0 }, { x = 100, y = 0, z = 0 }, { x = 100, y = 100, z = 0 }, { x = 200, y = 100, z = 50 } }
  local s = GN.Audit.Shape(99, pts) -- a map without road data
  t.check(abs(s.length - 300) < 0.01, "length 300", tostring(s.length))
  t.check(s.bends == 2, "two bends over 30 degrees", tostring(s.bends))
  t.check(abs(s.bendPer100 - 60) < 0.5, "180 degrees of turning in 300 yd is 60 per 100 yd", tostring(s.bendPer100))
  t.check(abs(s.steep20 - 1 / 3) < 0.01 and s.steep35 == 0, "a third of the line is over 20 degrees, none over 35", tostring(s.steep20))
  t.check(abs(s.climb - 50) < 0.01, "50 yd of climb", tostring(s.climb))
  t.check(s.road == nil, "no road figure without road data")
  local withFall = { pts[1], pts[2], { x = 100, y = 0, z = 0, kind = "drop" }, { x = 100, y = 1, z = -30, kind = "land" }, pts[3] }
  local f = GN.Audit.Shape(99, withFall)
  t.check(f.steep35 == 0, "a fall is not walked: it does not count as steep ground", tostring(f.steep35))
  t.check(GN.Audit.ShapeText(s):find("2 bends", 1, true), "the text says how many bends")
  local flat = GN.Audit.Shape(99, { { x = 0, y = 0, z = 0 } })
  t.check(flat.length == 0 and flat.bends == 0, "one point has no shape")
end)

def("options", "a flight master is flown to only once it is known", function(t)
  local sw = select(2, node("Stormwind", "A"))
  local a, b = stopPoint("Stormwind", "A"), stopPoint("Chillwind", "A")
  if not (sw and a and b) then return t.skip("transport data lacks the stops") end
  local db = GN.DB()
  local savedTaxi, savedSeen = db.taxi, db.taxiSeen
  t.cleanup(function() db.taxi, db.taxiSeen = savedTaxi, savedSeen end)
  db.taxiSeen = { [0] = true, [1] = true } -- both flight maps were opened: only what was recorded counts
  db.taxi = { [sw] = true }
  local only = plan(a, b, { faction = "A" })
  if not t.check(only.ok, "with only Stormwind known a trip to Chillwind Camp is found", not only.ok and tostring(only.reason) or legKinds(only)) then return end
  t.check(not hasKind(only, "flight"), "it does not fly", legKinds(only))
  local every = plan(a, b, { faction = "A", allKnown = true })
  t.check(every.ok and hasKind(every, "flight"), "with every master known it flies", every.ok and legKinds(every) or tostring(every.reason))
  t.check(every.ok and every.seconds < only.seconds, "and that is faster than walking", every.ok and format("%.0f s against %.0f s", every.seconds, only.seconds) or "no plan")
  -- the flights that are used start and end at masters that are known
  local known = {}
  for id, v in pairs(db.taxi) do known[id] = v end
  for _, l in ipairs(every.ok and every.legs or {}) do
    if l.kind == "flight" then t.check(l.a and l.b and l.a.x and l.b.x, "each flight leg has both ends") end
  end
end)

def("options", "trips between the main towns are sound, and reachable both ways", function(t)
  local T = GN.Transport
  if not (T and T.Has()) then return t.skip("no transport data") end
  local towns = {
    A = { "Stormwind", "Ironforge", "Auberdine", "Menethil", "Booty Bay", "Southshore", "Darkshire", "Theramore", "Gadgetzan", "Rut'theran" },
    H = { "Orgrimmar", "Undercity", "Thunder Bluff", "Crossroads", "Booty Bay", "Gadgetzan", "Stonard", "Grom'gol" },
  }
  local bad, warns, total, okN = {}, {}, 0, 0
  for faction, names in pairs(towns) do
    local stops, byName = {}, {}
    for _, n in ipairs(names) do local s = stopPoint(n, faction); if s then stops[#stops + 1] = s; byName[s] = n end end
    local seen = {}
    for _, a in ipairs(stops) do
      for _, b in ipairs(stops) do
        if a ~= b then
          local ok, r = X.safely(t, a.name .. " to " .. b.name, plan, a, b, { faction = faction, allKnown = true })
          total = total + 1
          if ok then
            seen[a] = seen[a] or {}
            seen[a][b] = r.ok and r.seconds or false
            if r.ok then
              okN = okN + 1
              local sum, prev = 0, nil
              for _, l in ipairs(r.legs) do
                sum = sum + (l.seconds or 0)
                if not (l.seconds and l.seconds >= 0 and l.a and l.b) then bad[#bad + 1] = a.name .. " to " .. b.name .. ": a leg has no time or no ends" end
                if prev and sqrt((prev.b.x - l.a.x) ^ 2 + (prev.b.y - l.a.y) ^ 2) > 60 and prev.b.map == l.a.map then bad[#bad + 1] = format("%s to %s: legs %s then %s do not join", a.name, b.name, prev.kind, l.kind) end
                prev = l
              end
              if abs(sum - r.seconds) > 1 then bad[#bad + 1] = format("%s to %s: the legs add up to %.0f s, the trip says %.0f s", a.name, b.name, sum, r.seconds) end
              local f, g = r.legs[1].a, r.legs[#r.legs].b
              if sqrt((f.x - a.x) ^ 2 + (f.y - a.y) ^ 2) > 1 or sqrt((g.x - b.x) ^ 2 + (g.y - b.y) ^ 2) > 1 then bad[#bad + 1] = a.name .. " to " .. b.name .. ": does not start at the start and end at the goal" end
            elseif r.reason ~= "unreachable" then bad[#bad + 1] = format("%s to %s: %s", a.name, b.name, tostring(r.reason)) end
          end
        end
      end
    end
    for a, row in pairs(seen) do
      for b, s in pairs(row) do
        local back = seen[b] and seen[b][a]
        if back ~= nil and (s == false) ~= (back == false) then warns[#warns + 1] = format("%s/%s reachable one way only", a.name, b.name)
        elseif s and back and (s > 2.5 * back or back > 2.5 * s) then warns[#warns + 1] = format("%s/%s: %.0f s there, %.0f s back", a.name, b.name, s, back) end
      end
    end
  end
  t.check(#bad == 0, format("%d trips between towns: legs join, times add up, ends match", total), #bad > 0 and table.concat(bad, "; ") or nil)
  t.info("%d of %d trips found", okN, total)
  if #warns > 0 then t.warn("%d pairs differ by direction: %s", #warns, table.concat(warns, "; ")) end
end)

def("options", "falls switched off in old saved options are turned on once, and stay as the player sets them", function(t)
  local Test, db = GN.Test, GN.DB()
  if not (Test and Test.LoadOpts) then return t.skip("waypoint mode is not loaded") end
  local savedTest = db.opts.test
  local savedOpts = { cliffs = Test.opts.cliffs, drops = Test.opts.drops, noWater = Test.opts.noWater }
  t.cleanup(function()
    db.opts.test = savedTest
    Test.opts.cliffs, Test.opts.drops, Test.opts.noWater = savedOpts.cliffs, savedOpts.drops, savedOpts.noWater
  end)
  -- options saved before the mark existed: drops false (the Drops button tried once while testing) kept every route from using falls and the pit jump
  db.opts.test = { cliffs = false, drops = false, noWater = false }
  Test.LoadOpts()
  t.check(Test.opts.drops == true and db.opts.test.dropsOn == true, "old saved options with drops off are turned on", tostring(Test.opts.drops))
  -- the player switches them off afterwards: kept
  db.opts.test.drops = false
  Test.LoadOpts()
  t.check(Test.opts.drops == false, "a switch made after that stays off", tostring(Test.opts.drops))
  db.opts.test = nil
  Test.opts.drops = true
  Test.LoadOpts()
  t.check(Test.opts.drops == true, "with no saved options nothing changes", tostring(Test.opts.drops))
end)

def("options", "the route style is named on the Style button and in the chat tag, and the focused list matches tests", function(t)
  local S, Bar = GN.Search, GN.Bar
  local db = GN.DB()
  local saved = db.opts.style
  t.cleanup(function() db.opts.style = saved; if Bar and Bar.Update then pcall(Bar.Update) end end)
  if Bar and Bar.buttons and #Bar.buttons == 0 and Bar.Build then pcall(Bar.Build) end
  local btn
  for _, b in ipairs(Bar and Bar.buttons or {}) do if b.def and b.def.id == "style" then btn = b end end
  for _, name in ipairs(S.STYLE_ORDER) do
    S.SetStyle(name)
    local tag = GN.StyleTag()
    t.check(tag:upper():find(name:upper(), 1, true) ~= nil, name .. ": the chat tag names the style", tag)
    if btn then
      t.check(btn.def.textf():lower() == name, name .. ": the Style button names the style", btn.def.textf())
    end
  end
  local words = 0
  for _, w in ipairs(Auto.focus) do
    local hit = false
    for _, tst in ipairs(Auto.tests) do if (tst.group .. " / " .. tst.name):lower():find(w, 1, true) then hit = true break end end
    t.check(hit, "the focused word '" .. w .. "' matches a test")
    words = words + 1
  end
end)

def("options", "waypoints: placing, undoing, saving and re-routing under each switch", function(t)
  local Test, db = GN.Test, GN.DB()
  if not (Test and Test.Place and Test.SetOpt) then return t.skip("waypoint mode is not loaded") end
  local saved = { wps = Test.wps, opts = { cliffs = Test.opts.cliffs, drops = Test.opts.drops, noWater = Test.opts.noWater }, draft = db.opts.draft, test = db.opts.test, last = Test.last }
  -- the floor the player is known to stand on is left over from other tests (or is where you really stand): it is set aside here and set from the route below
  local fstate = GN.Floor.state
  local savedFloor = { known = fstate.known, z = fstate.z }
  fstate.known, fstate.z = false, nil
  t.cleanup(function()
    fstate.known, fstate.z = savedFloor.known, savedFloor.z
    Test.Clear(true)
    Test.wps, Test.last = saved.wps, saved.last
    Test.opts.cliffs, Test.opts.drops, Test.opts.noWater = saved.opts.cliffs, saved.opts.drops, saved.opts.noWater
    db.opts.draft, db.opts.test = saved.draft, saved.test
    db.paths["auto test path"] = nil
    if Test.Refresh then Test.Refresh() end
  end)
  Test.Clear(true)
  local ref = GN.Search.Find(0, { x = X.A.x, y = X.A.y }, { x = X.B.x, y = X.B.y }, {})
  if not ref.ok then return t.skip("the reference route is not found") end
  -- the first waypoint takes the layer at the height the route starts at. Without it the layer is picked by the size of the walkable mesh around each one, which
  -- counts only the tiles that happen to be loaded, so what an earlier test left in the tile cache decided which layer it was and the legs came out wrong
  fstate.known, fstate.z = true, ref.points[1].z
  GN.Mesh.Drop(0) -- and the tiles are read afresh, so the layers found at each point do not depend on which neighbours an earlier test left cached
  local mx, my = pointAt(ref.points, 450)
  local function place(x, y)
    local n = #Test.wps
    Test.Place(0, x, y, "cmd")
    return t.wait(function() return #Test.wps > n end, 40) -- (the test's frames last 50 ms and the jobs take 2.5 ms of each)
  end
  t.check(place(X.A.x, X.A.y) and place(mx, my) and place(X.B.x, X.B.y), "three waypoints are placed", #Test.wps .. " placed")
  local function routed(before)
    return t.wait(function() return Test.last and Test.last ~= before and #Test.last.segs == #Test.wps - 1 end, 60)
  end
  t.check(routed(nil), "both legs are routed", "within 60 s")
  local function legsOk(label)
    local last = Test.last
    if not last then return t.fail("%s: no combined route", label) end
    local sum, bad, parts = 0, 0, {}
    for i, s in ipairs(last.segs) do
      if s.ok then sum = sum + s.length end
      if not s.ok then bad = bad + 1 end
      parts[#parts + 1] = s.ok and format("leg %d %.0f yd", i, s.length) or format("leg %d %s", i, tostring(s.reason))
    end
    local at = {}
    for i, w in ipairs(Test.wps) do at[#at + 1] = format("%d: layer %s/%s z %.0f", i, tostring(w.layer), tostring(w.layers), w.z or 0) end
    t.check(bad == 0 and sum > 800 and sum < 1000, label .. ": the legs add up to about the 897 yd of the whole", format("%s; waypoints %s", table.concat(parts, ", "), table.concat(at, ", ")))
  end
  legsOk("defaults")
  for _, name in ipairs({ "cliffs", "drops", "noWater" }) do
    local before = Test.last
    local flip = not Test.opts[name]
    Test.SetOpt(name, flip)
    t.check(routed(before), name .. " " .. tostring(flip) .. " re-routes", "within 60 s")
    legsOk(name .. " " .. tostring(flip))
    t.check(db.opts.test and db.opts.test[name] == flip, name .. " is saved")
    local mid = Test.last
    Test.SetOpt(name, not flip)
    routed(mid)
  end
  -- places that cannot take a waypoint
  local rejected, n = Test.stats.rejected, #Test.wps
  Test.Place(0, 0, 30000, "cmd")
  Test.Place(0, X.INF, X.INF, "cmd")
  Test.Place(0, X.NAN, 5, "cmd")
  Test.Place(1, 1678, -4316, "cmd") -- another map than the path's
  t.sleep(1)
  t.check(#Test.wps == n and Test.stats.rejected >= rejected + 3, "the sea, infinity, NaN and another map are rejected", format("%d waypoints, %d rejections", #Test.wps, Test.stats.rejected - rejected))
  Test.Undo()
  t.check(#Test.wps == n - 1, "Undo removes the last waypoint", tostring(#Test.wps))
  Test.Save("auto test path")
  Test.Clear(true)
  t.check(#Test.wps == 0, "Clear removes them all")
  Test.Load("auto test path")
  t.check(#Test.wps == n - 1, "a saved path loads with its waypoints", tostring(#Test.wps))
  t.check(db.paths["auto test path"] and #db.paths["auto test path"].points == n - 1, "and is stored in the saved variables")
  Test.Load("a path that was never saved")
  t.check(#Test.wps == n - 1, "loading a name that does not exist changes nothing")
end)

def("options", "the bar's switches toggle and put everything back", function(t)
  local Bar, T = GN.Bar, GN.Transport
  if Bar and Bar.buttons and #Bar.buttons == 0 and Bar.Build then pcall(Bar.Build) end -- offline the bar is built on first use
  if not (Bar and Bar.buttons and #Bar.buttons > 0 and T) then return t.skip("the bar is not built") end
  local db = GN.DB()
  local saved = db.opts.noTransport
  local expanded = Bar.expanded
  t.cleanup(function() db.opts.noTransport = saved; Bar.expanded = expanded; if Bar.Layout then pcall(Bar.Layout) end end)
  db.opts.noTransport = nil
  local byId = {}
  for _, b in ipairs(Bar.buttons) do if b.def then byId[b.def.id] = b end end
  local n = 0
  for _, id in ipairs({ "noflight", "nozeppelin", "noboat", "notram" }) do
    local b = byId[id]
    if b then
      n = n + 1
      local kind = id:sub(3)
      local ok1, e1 = pcall(b.def.click, b, "LeftButton")
      t.check(ok1 and T.Disabled(kind) and b.def.lit(), id .. ": a click switches " .. kind .. " off and lights the button", (not ok1) and tostring(e1) or nil)
      local ok2, e2 = pcall(b.def.click, b, "LeftButton")
      t.check(ok2 and not T.Disabled(kind) and not b.def.lit(), id .. ": a second click switches it on again", (not ok2) and tostring(e2) or nil)
    end
  end
  local sw = byId.switches
  if sw then
    n = n + 1
    local before = Bar.expanded and true or false
    local ok1, e1 = pcall(sw.def.click, sw, "LeftButton")
    local opened = Bar.expanded and true or false
    local ok2, e2 = pcall(sw.def.click, sw, "LeftButton")
    t.check(ok1 and ok2 and opened == not before and (Bar.expanded and true or false) == before, "the Switches button opens and closes the row", (not (ok1 and ok2)) and tostring(e1 or e2) or nil)
  end
  if n == 0 then t.skip("the switch buttons were not found") end
end)

def("report", "status lines", function(t)
  local lines = GN.Debug.StatusLines()
  local text = table.concat(lines, "\n")
  for _, want in ipairs({ "status:", "shortcut table:", "flight masters known", "flight paths unlocked", "destination:", "jobs running", "route score", "trip being followed" }) do
    t.check(text:find(want, 1, true) ~= nil, "contains '" .. want .. "'")
  end
end)

def("report", "the bad-route report builds and is saved", function(t)
  local shown
  local realShow = GN.ShowText
  -- only this test's report counts: a report an earlier test asked for (the slash command test runs /gn info with junk) can finish while this one waits
  GN.ShowText = function(title, text) if type(text) == "string" and text:find("note: automatic test", 1, true) then shown = text end end
  local db = GN.DB()
  local nLog = #db.log
  -- the saved list holds the last 20 reports, so the test's own report pushes the oldest out: keep a copy and put it back afterwards
  local savedBad = {}
  for i, r in ipairs(db.bad or {}) do savedBad[i] = r end
  t.cleanup(function()
    GN.ShowText = realShow
    db.bad = savedBad
    for i = #db.log, max(1, nLog), -1 do if db.log[i].kind == "badroute" and db.log[i].note == "automatic test" then table.remove(db.log, i) break end end
  end)
  GN.Debug.RouteInfo("automatic test")
  local got = t.wait(function() return shown ~= nil end, 30)
  if not t.check(got, "the report is produced within 30 s") then return end
  t.check(shown:find("ROUTE INFO report", 1, true), "it has its heading")
  t.check(shown:find("note: automatic test", 1, true), "it carries the note")
  t.check(shown:find("position:", 1, true), "it has the position")
  t.check(shown:find("flight paths unlocked", 1, true), "it lists the unlocked flight paths")
  t.check(shown:find("route options: style ", 1, true), "it names the route style")
  t.check(db.bad and #db.bad > 0 and db.bad[#db.bad].note == "automatic test", "it is saved in GrandNavigatorDB.bad (as the newest entry)")
  t.info("the report is %d lines", select(2, shown:gsub("\n", "\n")) + 1)
end)

-- env ----------------------------------------------------------------------------------------------------------------------------
-- The frame-time profile Core keeps while jobs run: what a frame cost with and without a job in it, how long slices were, which phase ran when they
-- ended, what the per-frame handlers cost, and how long each data addon took to load. These are the places to look for stutter.
def("env", "frame time while Grand Navigator works", function(t)
  local p = GN.prof
  local function pct(set, i, total) return total > 0 and 100 * set[i] / total or 0 end
  local function line(set, ms)
    local total = 0
    for i = 1, #set do total = total + set[i] end
    return total, total > 0 and ms / total or 0, pct(set, #set, total) + pct(set, #set - 1, total) + pct(set, #set - 2, total), pct(set, #set - 3, total) -- frames, mean ms, share >= 50 ms, share >= 34 ms
  end
  local nb, meanB, over50B, over34B = line(p.busy, p.busyMs)
  local ni, meanI, over50I, over34I = line(p.idle, p.idleMs)
  t.info("frames with a job running: %d, average %.1f ms, %.1f%% took 34 ms or more (%.1f%% 50 ms or more); frames without one: %d, average %.1f ms, %.1f%% took 34 ms or more (%.1f%% 50 ms or more)",
    nb, meanB, over34B + over50B - (over50B), over50B, ni, meanI, over34I + over50I - (over50I), over50I)
  local gScale, gHitches, gBase, gBudget = GN.GuardInfo()
  t.info("frame guard: %s, jobs may take %d%% of a frame; %d hitches so far, budget scale %.2f, the game costs %.1f ms a frame without them, the jobs' budget is %.1f ms", GN.GuardOn() and "on" or "off",
    floor(GN.JobShare() * 100 + 0.5), gHitches, gScale, gBase, gBudget)
  local names = { "<2", "<4", "<8", "<16", "<33", "<50", "<100", ">=100" }
  local parts = {}
  local slices = 0
  for i = 1, #p.slices do slices = slices + p.slices[i]; parts[#parts + 1] = format("%s ms: %d", names[i], p.slices[i]) end
  t.info("a job's slice of a frame (%d in all, %.0f ms of work): %s", slices, p.jobMs, table.concat(parts, ", "))
  local list = {}
  for name, l in pairs(p.labels) do list[#list + 1] = { name, l } end
  table.sort(list, function(a, b) return a[2].ms > b[2].ms end)
  local rows = {}
  for _, e in ipairs(list) do rows[#rows + 1] = format("%s %.0f ms in %d slices (longest %.1f%s)", e[1], e[2].ms, e[2].n, e[2].max, e[2].slow and (", " .. e[2].slow .. " of 33 ms or more") or "") end
  t.info("where the slices ended: %s", table.concat(rows, "; "))
  local worst = {}
  for _, w in ipairs(p.worst) do worst[#worst + 1] = format("%.1f ms in %s", w.ms, w.label) end
  if #worst > 0 then t.info("longest slices: %s", table.concat(worst, "; ")) end
  local hs = {}
  for name, h in pairs(p.handlers) do hs[#hs + 1] = { name, h } end
  table.sort(hs, function(a, b) return a[2].ms > b[2].ms end)
  local hrows = {}
  for _, e in ipairs(hs) do hrows[#hrows + 1] = format("%s %.2f ms a frame on average, longest %.1f ms (%d calls)", e[1], e[2].ms / max(1, e[2].n), e[2].max, e[2].n) end
  if #hrows > 0 then t.info("per-frame handlers: %s", table.concat(hrows, "; ")) end
  local lrows = {}
  for _, l in ipairs(p.loads) do lrows[#lrows + 1] = format("%s %.0f ms", (l.name:gsub("^GrandNavigator_?", "")), l.ms) end
  if #lrows > 0 then t.info("data addons loaded (each load is one frame-long hitch): %s", table.concat(lrows, ", ")) end
  -- the test runner's own code ("test") is left out of the verdict: it does set-up and checks in one go, which no player ever sees
  local slow, slowTest, wmax, wlabel = 0, 0, 0, "?"
  for name, l in pairs(p.labels) do
    if name == "test" then slowTest = slowTest + (l.slow or 0)
    elseif l.slow then
      slow = slow + l.slow
      if l.max > wmax then wmax, wlabel = l.max, name end
    end
  end
  if slowTest > 0 then t.info("%d slices of 33 ms or more were the test code itself (not counted)", slowTest) end
  if slow > 0 then t.warn("%d slices ran 33 ms or longer (longest %.0f ms in %s): those are visible hitches", slow, wmax, wlabel) else t.pass("no slice of the add-on's own work ran 33 ms or longer") end
  local hand = 0
  for _, e in ipairs(hs) do if e[2].max > 8 then hand = hand + 1 end end
  if hand > 0 then t.warn("%d per-frame handlers had a call over 8 ms", hand) else t.pass("no per-frame handler call took over 8 ms") end
end)

def("env", "the client's own functions are untouched", function(t)
  local changed = {}
  for _, n in ipairs(X.clientNames) do if _G[n] ~= X.clientFns[n] then changed[#changed + 1] = n end end
  t.check(#changed == 0, "none of the client functions Grand Navigator reads has been replaced by this run", #changed > 0 and ("replaced: " .. table.concat(changed, ", ")) or nil)
end)

def("env", "memory, tiles and frame rate", function(t)
  local mb = collectgarbage("count") / 1024
  local gnmb, list = nil, nil
  if GN.AddonMemory then gnmb, list = GN.AddonMemory() end
  if mb < 1500 then t.pass("Lua memory (all addons): %.0f MB", mb) else t.warn("Lua memory (all addons): %.0f MB", mb) end
  if gnmb then t.info("Grand Navigator: %.0f MB", gnmb) end
  -- how much of Grand Navigator's memory is its own saved variables (route records, reports, test results) held in memory
  do
    local nodes = 0
    local function weigh(v, seen)
      local tv = type(v)
      if tv == "string" then return #v + 24 end
      if tv ~= "table" then return 16 end
      if seen[v] then return 0 end
      seen[v] = true
      nodes = nodes + 1
      if nodes % 3000 == 0 then GN.Slice() end
      local n = 56
      for _, x in pairs(v) do n = n + 40 + weigh(x, seen) end
      return n
    end
    local sizes, total = {}, 0
    local db = GN.DB()
    local seen = {}
    for k, v in pairs(db) do local w = weigh(v, seen); total = total + w; sizes[#sizes + 1] = { tostring(k), w } end
    table.sort(sizes, function(a, b) return a[2] > b[2] end)
    local parts = {}
    for i = 1, min(#sizes, 5) do parts[#parts + 1] = format("%s %.1f", sizes[i][1], sizes[i][2] / 1048576) end
    t.info("saved variables in memory, about %.1f MB (MB by key: %s)", total / 1048576, table.concat(parts, ", "))
  end
  -- what is left once the garbage is collected, and where it sits
  collectgarbage("collect")
  local live = collectgarbage("count") / 1024
  t.info("after a full collect: %.0f MB all addons (%.0f MB of it was garbage)", live, mb - live)
  local gn2, list2 = nil, nil
  if GN.AddonMemory then gn2, list2 = GN.AddonMemory() end
  if gn2 then
    t.info("Grand Navigator after the collect: %.0f MB", gn2)
    local parts = {}
    for i = 1, min(#list2, 8) do
      local name = list2[i][1]:gsub("^GrandNavigator_?", ""):gsub("^Data_", "D_") -- the core addon has no suffix
      parts[#parts + 1] = format("%s %.0f", name ~= "" and name or "core", list2[i][2])
    end
    if #parts > 0 then t.info("largest Grand Navigator addons (MB): %s", table.concat(parts, ", ")) end
  end
  local n, polys = GN.Mesh.Loaded(GN.PlayerWorld() or 0)
  t.info("tiles in memory for this map: %d (%d polygons)", n, polys)
  local st = GN.Mesh.stats
  t.info("tiles decoded so far this session: %d in %.1f s", st.decodes, st.ms / 1000)
  t.check(n <= 24, "the tile cache is bounded", n .. " tiles")
  if GetFramerate then t.info("frame rate: %.0f fps", GetFramerate()) end
end)

-- game ---------------------------------------------------------------------------------------------------------------------------
-- What only the client can show: how the addon list groups the data addons, what the preload loaded and how long each load held a frame, how long the
-- slices of a long search are against the frame budget and how long the frames around them are, and what memory the addons hold. Run /gn test game
-- right after /reload, standing on the continent to be judged (the first test asks whether the preload loaded its data before anything else did).
-- The frame times and the add-on list come from the client; the offline harness runs the slice and route checks and skips the rest.
local DATA_ADDONS = { "GrandNavigator_Data_EK", "GrandNavigator_Data_KA", "GrandNavigator_Data_ZI", "GrandNavigator_Data_Gates" }
local function inClient() return GN.Global("GetFramerate") ~= nil end -- only the client has a frame rate; the harness steps frames by hand

def("game", "the addon list: the data addons sit inside the Grand Navigator group and load on demand", function(t)
  local ca = GN.Global("C_AddOns")
  local get = (ca and ca.GetAddOnMetadata) or GN.Global("GetAddOnMetadata")
  local lodOf = ca and ca.IsAddOnLoadOnDemand or GN.Global("IsAddOnLoadOnDemand")
  local depsOf = ca and ca.GetAddOnDependencies or GN.Global("GetAddOnDependencies")
  if not get then return t.skip("this client gives no add-on metadata") end
  for _, name in ipairs(DATA_ADDONS) do
    local ok, group = pcall(get, name, "Group") -- an add-on the client does not know may raise an error instead of answering nil
    t.check(ok and group == "GrandNavigator", name .. " is in the group GrandNavigator", tostring(group))
    if lodOf then
      local _, lod = pcall(lodOf, name)
      t.check(lod == true, name .. " loads on demand", tostring(lod))
    end
    if depsOf then
      local got = { pcall(depsOf, name) }
      local needs = false
      for i = 2, #got do if got[i] == "GrandNavigator" then needs = true end end
      t.check(needs, name .. " needs the main addon", table.concat(got, ", ", 2))
    end
  end
  local _, mainGroup = pcall(get, "GrandNavigator", "Group")
  local _, cat = pcall(get, "GrandNavigator", "Category")
  t.check((mainGroup == nil or mainGroup == "GrandNavigator") and cat == "Grand Navigator", "the main addon heads the group (its own name, or none) and shares the category", tostring(mainGroup) .. ", " .. tostring(cat))
  t.info("The addon list itself (one Grand Navigator entry that folds out) is judged by eye: open the AddOns list at the character screen.")
end)

def("game", "vignettes: what the client lists around you (stand near a herb, an ore or a chest and run it)", function(t)
  -- A vignette (a chest, a rare, and perhaps a gathering node on this client) can be super-tracked, and the client then places its navigation frame over it on
  -- screen at any range. This lists what the client offers here, so the report shows whether herbs, ores and chests are among them.
  local V = GN.Global("C_VignetteInfo")
  if not (V and V.GetVignettes and V.GetVignetteInfo) then return t.skip("the client has no vignette functions") end
  local okL, list = pcall(V.GetVignettes)
  if not (okL and type(list) == "table") then return t.skip("the client gave no vignette list") end
  local function plain(v) if GN.Env.secret(v) then return "(hidden)" end return tostring(v) end
  local n = 0
  for _, guid in ipairs(list) do
    if not GN.Env.secret(guid) then
      local ok, info = pcall(V.GetVignetteInfo, guid)
      if ok and type(info) == "table" then
        n = n + 1
        t.info("vignette %d: name %s, atlas %s, on the minimap %s, type %s, id %s", n, plain(info.name), plain(info.atlasName), plain(info.onMinimap), plain(info.type), plain(info.vignetteID))
      end
    end
  end
  t.info("the client lists %d vignette(s) here", n)
  t.check(true, "the vignette list was read", tostring(n))
end)

def("game", "the preload: the continent's data was loaded before a route asked for it, and no load held a frame for long", function(t)
  local map = GN.PlayerWorld()
  if not (map and GN.Mesh.Has(map)) then return t.skip("stand on Eastern Kingdoms or Kalimdor to check this") end
  local PL = GN.Preload
  local tried = GN.Mesh.MapTried(map)
  if not PL.On() then
    t.info("the preload is off: the data loads when the first route needs it")
  elseif tried then
    t.pass("the data of this continent was asked for before this test, by the preload")
  elseif not inClient() then
    t.info("the preload runs on entering the world, which the harness does not do")
  else
    t.warn("the data of this continent had not been loaded when the test began: the preload did not run, was cut short, or the run did not start right after a /reload")
  end
  local names = PL.Now(map)
  if #names > 0 then t.info("loaded just now by this test (so it was missing): %s", table.concat(names, ", ")) end
  local loads, worst, total = GN.prof.loads, 0, 0
  local parts = {}
  for _, l in ipairs(loads) do
    total = total + l.ms
    if l.ms > worst then worst = l.ms end
    parts[#parts + 1] = format("%s %.0f ms", (l.name:gsub("^GrandNavigator_?", "")), l.ms)
  end
  if #loads == 0 then t.info("no data addon has loaded since the profile was reset by this run (the loads before it are in /gn status)") else
    t.info("data addon loads in this run: %s (%.0f ms in all)", table.concat(parts, ", "), total)
    if worst > 1500 then t.warn("one load held a frame for %.0f ms: that is a hitch (the loading screen hides it only when the preload does the loading)", worst) else t.pass("the longest data load held a frame for %.0f ms", worst) end
  end
  local n, polys = GN.Mesh.Loaded(map)
  t.info("tiles in memory for this map: %d (%d polygons)", n, polys)
  t.check(GN.Gates.Has(map), "the shortcut table has this continent")
end)

def("game", "a long search: the slices stay inside the frame budget and the frames around it stay near the idle frame", function(t)
  local map = GN.PlayerWorld()
  local c = map == 0 and CASES[9] or map == 1 and CASES[8] -- Chillwind Camp, or Orgrimmar to the Crossroads: the two longest recorded routes that are not walled in
  if not c then return t.skip("stand on Eastern Kingdoms or Kalimdor: the route is chosen for the continent you are on") end
  local frames = inClient()
  local allocKb = 0 -- what the Lua heap grew by between frames while sampling: a floor for what the search allocated (the collector frees some of it in between)
  local function sample(seconds, deltas, stop)
    local last = GetTime()
    local limit = last + seconds
    local heap = collectgarbage("count")
    t.wait(function()
      local now = GetTime()
      deltas[#deltas + 1] = (now - last) * 1000
      last = now
      local h = collectgarbage("count")
      if h > heap then allocKb = allocKb + (h - heap) end
      heap = h
      return stop and stop() or (not stop and now >= limit)
    end, seconds + 240)
  end
  local function stats(d)
    if #d == 0 then return 0, 0, 0 end
    local s, sum = {}, 0
    for i, v in ipairs(d) do s[i] = v; sum = sum + v end
    table.sort(s)
    return sum / #s, s[max(1, floor(#s * 0.95))], s[#s]
  end
  GN.Preload.Now(map)
  GN.Gates.Has(map)
  local idle = {}
  if frames then sample(2, idle) end
  local res
  local job = GN.API.Route({ map = map, x = c[3], y = c[4] }, { map = map, x = c[5], y = c[6] }, { log = false, audit = false }, function(r) res = r end)
  local busy = {}
  local t0 = clock()
  if frames then sample(300, busy, function() return res ~= nil end) elseif not t.wait(function() return res ~= nil end, 600) then GN.Cancel(job) end
  if not (res and res.ok) then return t.check(false, "the route is found", res and tostring(res.reason) or "no answer") end
  local ms = clock() - t0
  t.pass("the route %s is found: %.0f yd, %d steps, %.1f s of wall time", c[1], res.length, res.expansions or 0, ms / 1000)
  t.near(res.length, c[7], 0.03, "length (yd)")
  local cpu, nf, longest = job.cpu or 0, job.frames or 0, job.maxSlice or 0
  t.info("the job ran %.0f ms of work in %d frames: %.2f ms a frame on average, the longest slice %.1f ms (budget %.1f ms)", cpu, nf, cpu / max(1, nf), longest, GN.budget)
  local st = GN.Mesh.stats
  if st.decodes > 0 then t.info("tiles decoded this session: %d, %.1f ms each on average (a decode is one slice and cannot be split)", st.decodes, st.ms / st.decodes) end
  local worst = {}
  for _, w in ipairs(GN.prof.worst) do if w.label ~= "test" and #worst < 4 then worst[#worst + 1] = format("%.1f ms in %s", w.ms, w.label) end end
  if #worst > 0 then t.info("the longest slices since this run began, by phase (the test's own code left out): %s", table.concat(worst, "; ")) end
  if longest <= 2 * GN.budget then t.pass("no slice of this search ran over twice the budget (%.1f ms)", longest)
  elseif longest <= 33 then t.warn("a slice of this search ran %.1f ms, over twice the budget of %.1f ms (a frame that long is a visible hitch from about 33 ms)", longest, GN.budget)
  else t.fail("a slice of this search ran %.1f ms: a visible hitch", longest) end
  if nf > 0 then
    local mean = cpu / nf
    if mean <= GN.budget + 0.5 then t.pass("the average slice is %.2f ms", mean) else t.warn("the average slice is %.2f ms against a budget of %.1f ms", mean, GN.budget) end
  end
  if not frames then return t.info("frame times of the frames around the search are measured in the client") end
  local im, ip95, imax = stats(idle)
  local bm, bp95, bmax = stats(busy)
  local function share(d, lo, hi) local n = 0 for _, v in ipairs(d) do if v >= lo and v <= hi then n = n + 1 end end return #d > 0 and n / #d or 0 end
  local getCVar = GN.Global("GetCVar")
  if getCVar then t.info("the client's frame rate limits: foreground %s, background %s (maxFPS, maxFPSBk)", tostring(getCVar("maxFPS")), tostring(getCVar("maxFPSBk"))) end
  t.info("while the route was searched the Lua heap grew by %.0f MB in %.0f s (at least that much was allocated; the collector frees some of it between frames)", allocKb / 1024, ms / 1000)
  t.info("idle frames: %d, average %.1f ms, 95th percentile %.1f ms, longest %.1f ms", #idle, im, ip95, imax)
  t.info("frames while the route was searched: %d, average %.1f ms, 95th percentile %.1f ms, longest %.1f ms", #busy, bm, bp95, bmax)
  -- a game window that is not in front runs at its background frame limit (30 frames a second is 33 ms a frame): that says nothing about the search
  local bgBusy, bgIdle = share(busy, 31, 36), share(idle, 31, 36)
  if bgBusy > 0.25 and bgIdle < 0.1 then
    return t.info("not judged: %.0f%% of the frames during the search took 31 to 36 ms (the idle frames: %.0f%%), the signature of a window in the background; run it again with the game in front", 100 * bgBusy, 100 * bgIdle)
  end
  if bm <= im + GN.budget + 1 then t.pass("a frame with the search in it costs %.1f ms more than an idle one (allowed: the budget plus 1 ms)", max(0, bm - im))
  else t.warn("a frame with the search in it costs %.1f ms more than an idle one (the budget is %.1f ms)", bm - im, GN.budget) end
  if bmax >= 50 and bmax > imax + 30 then t.warn("one frame took %.0f ms while the route was searched (an idle frame took at most %.0f ms)", bmax, imax) else t.pass("no frame during the search took 50 ms or more beyond what an idle frame did") end
end)

def("game", "memory: Grand Navigator's addons together, after a full collect", function(t)
  if not GN.AddonMemory then return t.skip("no memory function here") end
  collectgarbage("collect")
  local mb, list = GN.AddonMemory()
  if not mb then return t.skip("the client gives no per-addon memory") end
  local parts = {}
  for i = 1, min(#list, 6) do parts[#parts + 1] = format("%s %.0f", (list[i][1]:gsub("^GrandNavigator_?", "")):gsub("^Data_", "D_"), list[i][2]) end
  t.info("Grand Navigator's addons hold %.0f MB (MB by addon: %s)", mb, table.concat(parts, ", "))
  t.info("measured in the client on 2026-12-14: 194 MB right after /reload on Eastern Kingdoms (7 tiles decoded), 266 MB after a full run over both continents (13 tiles); the data addons alone are 39 (Eastern Kingdoms), 52 (Kalimdor), 20 (shortcut table) and 1 (atlas) MB")
  if mb > 320 then t.warn("%.0f MB is over 320 MB, 20%% above the largest figure measured with both continents loaded", mb) else t.pass("%.0f MB is within the 320 MB ceiling (both continents loaded measured 266 MB)", mb) end
end)

-- Running ------------------------------------------------------------------------------------------------------------------------
local running = false
local progress -- { done, total, group, name, pass, warn, fail } while a run is going
-- The state of the run for the bar's progress line: nil when no run is going.
function Auto.Progress() return running and progress or nil end

local function buildReport(results, secs, selection, timings, verbose)
  local counts = { PASS = 0, WARN = 0, FAIL = 0, SKIP = 0, INFO = 0 }
  local byGroup, gOrder = {}, {}
  for _, r in ipairs(results) do
    counts[r.status] = counts[r.status] + 1
    local g = byGroup[r.group]
    if not g then g = { PASS = 0, WARN = 0, FAIL = 0, SKIP = 0 }; byGroup[r.group] = g; gOrder[#gOrder + 1] = r.group end
    if g[r.status] ~= nil then g[r.status] = g[r.status] + 1 end
  end
  local v, b = GetBuildInfo()
  local mem = GN.AddonMemory and GN.AddonMemory() or (collectgarbage("count") / 1024)
  local out = {}
  local function L(f, ...) out[#out + 1] = select("#", ...) > 0 and format(f, ...) or f end
  L("GN test (%s) v%s client %s b%s | %dP %dW %dF %dS | %.1fs | %.0fMB", selection, tostring(GN.version), tostring(v), tostring(b), counts.PASS, counts.WARN, counts.FAIL, counts.SKIP, secs, mem or 0)
  local gparts = {}
  for _, name in ipairs(gOrder) do
    local g = byGroup[name]
    gparts[#gparts + 1] = format("%s:%dP%s%s", name, g.PASS, g.WARN > 0 and ("/" .. g.WARN .. "W") or "", g.FAIL > 0 and ("/" .. g.FAIL .. "F") or "")
  end
  if #gparts > 0 then L("Groups: %s", table.concat(gparts, "  ")) end
  if counts.FAIL > 0 then
    L("FAIL:")
    for _, r in ipairs(results) do
      if r.status == "FAIL" then L("  [FAIL] %s / %s: %s", r.group, r.name, r.text) end
    end
  end
  if counts.WARN > 0 then
    L("WARN:")
    for _, r in ipairs(results) do
      if r.status == "WARN" then L("  [WARN] %s / %s: %s", r.group, r.name, r.text) end
    end
  end
  if verbose then
    if timings and #timings > 0 then
      local sorted = {}
      for i, e in ipairs(timings) do sorted[i] = e end
      table.sort(sorted, function(a, b) return a.secs > b.secs end)
      L("Slowest:")
      for i = 1, math.min(10, #sorted) do local e = sorted[i]; L("  %5.1fs %s / %s", e.secs, e.group, e.name) end
    end
    local lastName
    for _, r in ipairs(results) do
      local head = r.group .. " / " .. r.name
      if head ~= lastName then L("%s", head); lastName = head end
      L("  [%s] %s", r.status, r.text)
    end
  end
  return table.concat(out, "\n"), counts
end

-- Auto.Run(selection, done, verbose): selection is nil/"core"/"suite" (the fast curated regression + edge-case set + Auto.focus),
-- "all" ("full"), a group name, or words found in test names. Prefix with "verbose " for full per-check output.
function Auto.Run(selection, done, verbose)
  if running then return P("automatic tests are already running") end
  GN.ProfReset()
  local blocked, why = GN.Restricted()
  if blocked then return P("automatic tests cannot run in %s: the client hides the player's position there", why == "combat" and "combat" or "an instance") end
  selection = (selection and selection ~= "") and selection:lower() or "core"
  if selection == "verbose" then verbose, selection = true, "core"
  elseif selection:sub(1, 8) == "verbose " then verbose, selection = true, selection:sub(9):match("^%s*(.-)%s*$"); if selection == "" then selection = "core" end end
  if selection == "full" then selection = "all" end
  if selection == "suite" then selection = "core" end
  local isGroup = false
  for _, g in ipairs(Auto.groups) do if g == selection then isGroup = true end end
  local words
  if selection ~= "core" and selection ~= "all" and not isGroup then words = { selection } end
  local function named(tst, list)
    local head = (tst.group .. " / " .. tst.name):lower()
    for _, w in ipairs(list) do if head:find(w, 1, true) then return true end end
    return false
  end
  local list = {}
  for _, tst in ipairs(Auto.tests) do
    if words then
      if named(tst, words) then list[#list + 1] = tst end
    elseif isGroup then
      if tst.group == selection then list[#list + 1] = tst end
    elseif selection == "all" or tst.core or named(tst, Auto.focus) then
      list[#list + 1] = tst
    end
  end
  if #list == 0 then return P("no automatic test matches '%s' (/gn test list shows them; groups: %s)", selection, table.concat(Auto.groups, ", ")) end
  running = true
  Auto.last = nil
  progress = { done = 0, total = #list, group = "", name = "starting", pass = 0, warn = 0, fail = 0, t0 = GetTime() }
  P("tests (%s): %d tests. Stand still until the report opens.", selection, #list)
  local results, timings = {}, {}
  local t0 = GetTime()
  -- the results so far are kept in the saved variables too: a run cut short (logged out, disconnected) leaves what it had in GrandNavigatorDB.autoPartial
  GN.DB().autoPartial = { at = date("%Y-%m-%d %H:%M:%S"), selection = selection, total = #list, results = results }
  GN.Run(function()
    for _, tst in ipairs(list) do
      progress.group, progress.name = tst.group, tst.name
      local ctx = newContext(tst, results)
      GN.testBudget = ((Auto.fast[tst.group] or Auto.fastTests[tst.name]) and not Auto.real[tst.name]) and Auto.TEST_BUDGET or nil
      local started = GetTime()
      local before = #results
      local co = coroutine.create(tst.fn)
      local first = true
      while true do
        local ok, err
        GN.Mark("test") -- the test's own code (checks, waits, set-up) is named, so a long slice is not blamed on the log or the router
        if first then ok, err = coroutine.resume(co, ctx); first = false else ok, err = coroutine.resume(co) end
        if not ok then ctx.fail("the test crashed: %s", tostring(err)) break end
        if coroutine.status(co) == "dead" then break end
        coroutine.yield()
      end
      for k = #ctx.cleanups, 1, -1 do
        local ok, err = pcall(ctx.cleanups[k])
        if not ok then ctx.fail("cleanup failed: %s", tostring(err)) end
      end
      timings[#timings + 1] = { group = tst.group, name = tst.name, secs = GetTime() - started, slept = ctx.slept, waited = ctx.waited }
      if #results == before then ctx.warn("the test recorded nothing") end
      for i = before + 1, #results do
        local st = results[i].status
        if st == "PASS" then progress.pass = progress.pass + 1 elseif st == "WARN" then progress.warn = progress.warn + 1 elseif st == "FAIL" then progress.fail = progress.fail + 1 end
      end
      progress.done = progress.done + 1
      coroutine.yield()
    end
  end, function(ok, err)
    running = false
    GN.testBudget = nil
    GN.DB().autoPartial = nil
    if not ok then results[#results + 1] = { status = "FAIL", group = "runner", name = "runner", text = "stopped early: " .. tostring(err) } end
    local text, counts = buildReport(results, GetTime() - t0, selection, timings, verbose)
    GN.DB().auto = { at = date("%Y-%m-%d %H:%M:%S"), version = GN.version, text = text }
    GN.Log("auto", { selection = selection, pass = counts.PASS, warn = counts.WARN, fail = counts.FAIL, skip = counts.SKIP })
    Auto.last = { text = text, counts = counts }
    P("tests (%s): %dP %dW %dF %dS (report open; saved in GrandNavigatorDB.auto)", selection, counts.PASS, counts.WARN, counts.FAIL, counts.SKIP)
    if GN.ShowText then GN.ShowText("Grand Navigator: tests (Ctrl+A, Ctrl+C to copy)", text) end
    if done then done(text, counts) end
  end)
end

function Auto.List()
  P("tests (+ = default fast suite, * = extended only in /gn test all; focus: %s):", #Auto.focus > 0 and table.concat(Auto.focus, ", ") or "empty")
  for _, g in ipairs(Auto.groups) do
    local n, names = 0, {}
    for _, tst in ipairs(Auto.tests) do
      if tst.group == g then
        n = n + 1
        names[#names + 1] = tst.name .. (tst.core and "+" or (tst.slow and "*" or ""))
      end
    end
    P("  %s (%d): %s", g, n, table.concat(names, "; "))
  end
end
