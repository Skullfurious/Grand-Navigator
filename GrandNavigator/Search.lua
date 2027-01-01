-- Grand Navigator search: A* over the mesh's polygons between portal midpoints (Detour's recipe), then funnel string-pulling of
-- the corridor, so every route point lies on the mesh. Steep ground is left only below where the route entered it (down-only), water
-- costs SWIM yards a yard, one-way drops are followed in their own direction, and lifts join the floors at their stops.
-- Search.Find(map, from, to, opts) -> result (see below). Run it inside GN.Run for frame-sliced work, or directly for a blocking call.

local GN = GrandNavigator
local Search, Mesh = GN.Search, GN.Mesh
local sqrt, floor, abs, huge, max, min = math.sqrt, math.floor, math.abs, math.huge, math.max, math.min

local SWIM = 3.0 -- a yard of water costs three yards of land: short crossings beat long detours; Gates.Plan applies a stronger open-ocean penalty (5.5x)
local RUN, GRAVITY = 7.0, 19.2911 -- a fall costs the time it takes at the client's gravity, run at the player's speed
-- Steep ground (50 to 61.6 degrees) is left only below where the route entered it (down-only), so mountains are cut into pieces you can
-- leave but not enter. Search.Find (the wrapper at the end of this file) tries climbing steep ground at STEEP_UP times the cost of flat
-- ground, and keeps the climbing route only when the down-only rule has no route or one at least CLIMB_GAIN times longer. opts.steepUp = false
-- forces the down-only rule, a number forces climbing at that cost.
local STEEP_UP = 2.5
local CLIMB_GAIN = 2.5
Search.STEEP_UP, Search.CLIMB_GAIN = STEEP_UP, CLIMB_GAIN
-- The tiles a search touched stay pinned until its call (Search.Find) is over, up to this many: the stages of one call (walking, climbing, the rings of a corridor, the
-- legs of a precomputed route) sweep the same tiles from the start to the goal, and a least-recently-used cache of 14 threw out the start of the route just before the next stage
-- needed it (217 tile decodes for one 3800 yard route). The hold counts against the cache's 14, so it is kept small: at 10 the route finishing and the precomputed route's window
-- searches, which move between neighbouring tiles, had too few free slots (case 26 of the benchmark 1.8 s to 2.7 s); 6 was the fastest of 0, 6 and 10. Over the cap a tile is let go at the end of its stage as before.
Search.HOLD_TILES = 6
local holds = setmetatable({}, { __mode = "k" }) -- the holds Search.Find made: a hold passed in by a caller is ignored unless it is one of these
Search.defaults = { inset = 0.35, swim = SWIM, snap = 12, limit = 150000, drops = true, lifts = true, maxMs = 25000 } -- maxMs: milliseconds of work one search may do (GN.work: the time it was given, not the time spent waiting for frames)d

-- Binary heap on parallel arrays: key, f, g at push.
local function newHeap() return { n = 0, k = {}, f = {}, g = {} } end
local function push(h, key, f, g)
  local n = h.n + 1
  h.n = n
  local hk, hf, hg = h.k, h.f, h.g
  local i = n
  while i > 1 do
    local par = floor(i * 0.5)
    if hf[par] <= f then break end
    hk[i], hf[i], hg[i] = hk[par], hf[par], hg[par]
    i = par
  end
  hk[i], hf[i], hg[i] = key, f, g
end
local function pop(h)
  local n = h.n
  local hk, hf, hg = h.k, h.f, h.g
  local rk, rf, rg = hk[1], hf[1], hg[1]
  local k, f, g = hk[n], hf[n], hg[n]
  hk[n], hf[n], hg[n] = nil, nil, nil
  n = n - 1
  h.n = n
  if n > 0 then
    local i = 1
    while true do
      local c = i * 2
      if c > n then break end
      if c < n and hf[c + 1] < hf[c] then c = c + 1 end
      if hf[c] >= f then break end
      hk[i], hf[i], hg[i] = hk[c], hf[c], hg[c]
      i = c
    end
    hk[i], hf[i], hg[i] = k, f, g
  end
  return rk, rf, rg
end

local function stateKey(gid, z, steep)
  if not steep then return gid * 4096 end
  local q = floor(z * 2 + 0.5) + 1024
  if q < 0 then q = 0 elseif q > 4095 then q = 4095 end
  return gid * 4096 + q
end

local function tri2(ax, ay, bx, by, cx, cy) return (cx - ax) * (by - ay) - (bx - ax) * (cy - ay) end

-- Simple stupid funnel. portals[i] = { lx, ly, lz, rx, ry, rz } for i = 1..n; start and goal are { x, y, z }. Returns { {x, y, z}, ... }.
local function funnel(start, goal, portals)
  local n = #portals
  local P = { [0] = { start[1], start[2], start[3], start[1], start[2], start[3] } }
  for i = 1, n do P[i] = portals[i] end
  P[n + 1] = { goal[1], goal[2], goal[3], goal[1], goal[2], goal[3] }
  local path = { { start[1], start[2], start[3] } }
  local ax, ay, az = start[1], start[2], start[3]
  local lx, ly, lz, rx, ry, rz = ax, ay, az, ax, ay, az
  local ai, li, ri = 0, 0, 0
  local i = 1
  local guard = 0
  while i <= n + 1 do
    guard = guard + 1
    if guard > 8 * (n + 2) + 100 then break end
    if guard % 256 == 0 then GN.Slice() end
    local pr = P[i]
    local plx, ply, plz, prx, pry, prz = pr[1], pr[2], pr[3], pr[4], pr[5], pr[6]
    local restart = false
    if tri2(ax, ay, rx, ry, prx, pry) <= 0 then
      if (ax == rx and ay == ry) or tri2(ax, ay, lx, ly, prx, pry) > 0 then
        rx, ry, rz, ri = prx, pry, prz, i
      else
        path[#path + 1] = { lx, ly, lz }
        ax, ay, az, ai = lx, ly, lz, li
        lx, ly, lz, rx, ry, rz = ax, ay, az, ax, ay, az
        li, ri = ai, ai
        i = ai + 1
        restart = true
      end
    end
    if not restart then
      if tri2(ax, ay, lx, ly, plx, ply) >= 0 then
        if (ax == lx and ay == ly) or tri2(ax, ay, rx, ry, plx, ply) < 0 then
          lx, ly, lz, li = plx, ply, plz, i
        else
          path[#path + 1] = { rx, ry, rz }
          ax, ay, az, ai = rx, ry, rz, ri
          lx, ly, lz, rx, ry, rz = ax, ay, az, ax, ay, az
          li, ri = ai, ai
          i = ai + 1
          restart = true
        end
      end
    end
    if not restart then i = i + 1 end
  end
  local last = path[#path]
  if last[1] ~= goal[1] or last[2] ~= goal[2] then path[#path + 1] = { goal[1], goal[2], goal[3] } end
  return path
end

-- Result ---------------------------------------------------------------------------------------------------------------
-- { ok = true, points = { {x, y, z, kind}, ... }, length, length3d, cost, corridor = { gid, ... }, from = gid, to = gid,
--   fromCands, toCands (how many layers the ends could stand on), snapFrom, snapTo (yd off the mesh), expansions, ms, tiles }
-- { ok = false, reason = "no_data" | "start_off_mesh" | "goal_off_mesh" | "unreachable" | "limit" | "tile_missing", ... }
-- kind is nil for an ordinary corner, "drop" where a fall starts or a lift is boarded and "land" where it ends (a lift ride: .lift names it on both, .liftSecs on the drop).

local GOAL_LOWER_PENALTY = 40
-- A goal with several floors more than GOAL_CAVE_GAP yards apart (a cave or tunnel under a hill, a floor under a building) is taken to lie on the lowest one: the
-- floors above it cost GOAL_UPPER_PENALTY yards extra. A click has no height, and a player who sets a goal there is far more often in the cave than on its roof.
local GOAL_CAVE_GAP = 50
local GOAL_UPPER_PENALTY = 400
-- A goal with no height that lies in water, with dry walkable ground within SHORE_YARDS of it, may end on that ground, SHORE_EXTRA yards dearer than the swim
-- it saves plus the water between (at the swim cost): the way to a quest spot in a moat or a lake under a wall is the shore above it, not a swim round the
-- headland that the cliff between them forces. The route is reported with `shore`, the yards from where it ends to the goal.
local SHORE_YARDS, SHORE_EXTRA, SHORE_MAX = 45, 60, 6
local LIMIT_PER_YD = 60 -- search steps allowed per yard of straight distance, where that is more than Search.defaults.limit
local ENCLOSED_RIM = 60 -- yards around a goal in an enclosed patch within which the closest open ground is looked for
local GATES_FAR = 1500 -- yards in a line beyond which a walk the tile graph calls cut off is taken from the shortcut table's precomputed route
Search.GATES_YD = 3500 -- yards in a line (or of the shortcut table's way round) from which a walk is taken from the shortcut table (Nav draws its first part at once)
local RIM_TRIES = 40 -- polygons near such a goal, nearest first, checked for open ground when no layer at the goal's height is open
local JUMP_MAX_FALL, JUMP_MAX_RUN = 10, 15 -- a goal in a closed pit is reached by a jump from the rim when the fall is at most this many yards (the data allows 14.57) and the rim is within this many yards across
-- Yards a run of steep polygons may rise or fall in all (steep polygons are the ones of 50 degrees and more, which the client does not let a player stand on):
-- STEEP_LOOSE (stairs and ramps, but also hillsides) is the limit of every search; STEEP_SAFE (a step or a kerb) is the limit of the follow-up search that
-- Search.Find makes when a route climbs more than that (opts.strictSteep). STEEP_DETOUR: how much longer than the climbing route the walkable one may be.
local STEEP_SAFE, STEEP_LOOSE, STEEP_DETOUR, STEEP_DETOUR_YD = 4, 20, 4, 1200
local function steepMax(opts) return opts.strictSteep and STEEP_SAFE or STEEP_LOOSE end
-- Comfort: ground steeper than 40 degrees costs this much more per yard, and climbing grades above UPHILL_SLOPE (~32 degrees) add extra
-- uphill cost in balanced mode so routes prefer a gentler way round over steep, jumpy hillsides. All factors stay >= 1 so the 2D heuristic stays a lower bound.
-- opts.comfort = 1 turns comfort weighting off.
local HARD_COST = 2.6
local UPHILL_SLOPE = 0.62 -- ~32 degrees: uphill grades steeper than this add comfort cost in balanced mode
local UPHILL_GAIN = 4.5 -- extra multiplier per unit of uphill slope above UPHILL_SLOPE
local UNFLAGGED_STEEP_PEN = 6.0 -- penalty for climbing steeper than MAX_CLIMB_SLOPE (50 deg) on a polygon not flagged steep
Search.STEP_DZ = 1.0 -- the most the ground may rise or fall between two samples a yard apart on a straight line that smoothing proposes (45 degrees)
Search.LOOK = 24 -- how many route points ahead the smoothing looks for a straight line that stays on walkable ground
-- Route styles (the player's choice, /gn style): how much more bare ground costs than road (detour: a road is taken up to 1 + detour times longer),
-- what hard ground (40 degrees and steeper) costs, and how strongly uphill grades over 32 degrees are penalized (uphill). Balanced is the default:
-- nothing is saved for it. Fastest ignores roads and uphill comfort, keeping only a small premium on hard ground.
local STYLES = {
  fastest = { hard = 1.2, detour = 0, uphill = 0 },
  balanced = { hard = HARD_COST, uphill = UPHILL_GAIN }, -- detour: Roads.DETOUR
}
Search.STYLES = STYLES
Search.STYLE_ORDER = { "fastest", "balanced" }
-- The style name in use: the one asked for, else the saved choice; anything unknown (a saved "roads" from before the style was taken out) is balanced.
function Search.StyleName(name)
  if name == nil then
    local db = GrandNavigatorDB
    name = db and db.opts and db.opts.style
  end
  return STYLES[name] and name or "balanced"
end
function Search.SetStyle(name)
  local db = GrandNavigatorDB
  if not (STYLES[name] and db and db.opts) then return false end
  db.opts.style = name ~= "balanced" and name or nil
  return true
end
local MAX_CLIMB_SLOPE = math.tan(math.rad(50)) -- rise over run of the steepest climb that is walked
-- Lifts (Transport.Lifts): the floor at each stop of a lift is joined to the floor at every other stop by a ride that costs its expected time, wait included, at
-- running speed. A stop's board point is the nearest open walkable point within LIFT_SNAP yd of the shaft and LIFT_DZ yd of the stop's height (measured: 0 to 9.8 yd
-- from the shaft and up to 2.3 yd of height at the 22 stops); a stop with none is left out. A route rides a lift as a "drop" point followed by a "land" point, both
-- carrying the lift's name in .lift and the drop point its expected seconds in .liftSecs, so the line is not drawn up the shaft and its length counts only the walk.
local LIFT_SNAP, LIFT_DZ = 12, 3
local liftState = { data = nil, tiles = {}, from = {}, boards = {} } -- per map: the tiles near a stop, the ride links by polygon, the board points by lift
-- The tiles within LIFT_SNAP of a stop of a lift on the map: { [tile index] = { lift, ... } }. Built once per map (and again when the transport data is replaced).
local function liftTiles(map)
  local TR = GN.Transport
  if not (TR and TR.Lifts) then return nil end
  if liftState.data ~= TR.data then liftState.data, liftState.tiles, liftState.from, liftState.boards = TR.data, {}, {}, {} end
  local lt = liftState.tiles[map]
  if lt then return lt end
  lt = {}
  for _, L in ipairs(TR.Lifts(map)) do
    for _, st in ipairs(L.stops) do
      for _, c in ipairs({ { -1, -1 }, { -1, 1 }, { 1, -1 }, { 1, 1 } }) do
        local r, cc = Mesh.TileOf(st.x + c[1] * LIFT_SNAP, st.y + c[2] * LIFT_SNAP)
        local idx = r * 64 + cc
        local list = lt[idx]
        if not list then list = {}; lt[idx] = list end
        local dup = false
        for _, o in ipairs(list) do if o == L then dup = true break end end
        if not dup then list[#list + 1] = L end
      end
    end
  end
  liftState.tiles[map], liftState.from[map], liftState.boards[map] = lt, {}, {}
  return lt
end
-- The board points of a lift's stops: { [stop index] = { gid, x, y, z } or false }, found once per lift and map; the ride links of every pair of stops with
-- board points are added to liftState.from[map][gid].
local function liftBoards(map, L)
  liftTiles(map)
  local boards = liftState.boards[map]
  if not boards then return {} end
  if boards[L] then return boards[L] end
  local list = {}
  for i, st in ipairs(L.stops) do
    local best, bestScore = false, nil
    for _, c in ipairs(Mesh.OpenOnly(map, Mesh.Candidates(map, st.x, st.y, st.z, LIFT_SNAP, true))) do
      local dz = abs(c.z - st.z)
      if dz <= LIFT_DZ and not c.water and (not bestScore or c.d + dz < bestScore) then best, bestScore = { gid = c.gid, x = c.x, y = c.y, z = c.z }, c.d + dz end
    end
    list[i] = best
  end
  boards[L] = list
  local from = liftState.from[map]
  for i in ipairs(L.stops) do
    for j in ipairs(L.stops) do
      local ba, bb = list[i], list[j]
      local secs = i ~= j and ba and bb and GN.Transport.LiftSecs(L, i, j)
      if i ~= j and ba and bb and secs then
        local links = from[ba.gid]
        if not links then links = {}; from[ba.gid] = links end
        links[#links + 1] = { to = bb.gid, sx = ba.x, sy = ba.y, sz = ba.z, ex = bb.x, ey = bb.y, ez = bb.z, secs = secs, lift = L.name }
      end
    end
  end
  return list
end
-- The board points of every lift whose shaft is within radius yards of (x, y): { { lift, boards = { [stop index] = { gid, x, y, z } or false } }, ... }. Floor uses it.
function Search.LiftsNear(map, x, y, radius)
  local out = {}
  if not (GN.GoodNumber(map) and GN.GoodXY(x, y) and GN.GoodNumber(radius) and radius >= 0) then return out end
  local TR = GN.Transport
  for _, L in ipairs(TR and TR.Lifts and TR.Lifts(map) or {}) do
    local st = L.stops[1]
    if (st.x - x) ^ 2 + (st.y - y) ^ 2 <= radius * radius then out[#out + 1] = { lift = L, boards = liftBoards(map, L) } end
  end
  return out
end

-- Under some cities (Stormwind) the mesh has a flat sheet of terrain far below the streets that nobody can stand on. It is told from a cave floor by being
-- level far and wide: a layer at the same height (within SHEET_Z) under at least SHEET_HITS of 16 points 30 and 80 yards around.
local SHEET_Z, SHEET_HITS = 0.5, 8
local function underSheet(map, x, y, z)
  local hits = 0
  for k = 0, 15 do
    local a, r = k % 8 * math.pi / 4, k < 8 and 30 or 80
    for _, c in ipairs(Mesh.Candidates(map, x + r * math.cos(a), y + r * math.sin(a), nil, 1, true, true)) do
      if c.z and math.abs(c.z - z) <= SHEET_Z then hits = hits + 1 break end
    end
  end
  return hits >= SHEET_HITS
end

-- In a capital a swim is never the way: bridges and quays cross all of its water. Water there costs CITY_SWIM yards a yard, so a swimmer still gets the
-- shortest way out, and a route on foot never dips in. Circles { x, y, radius } per map; Stormwind has a second one over its harbor.
local CITY_SWIM = 40
local CITY_WATER = {
  [0] = { { -8850, 620, 450 }, { -8620, 1150, 400 }, { -4920, -950, 300 }, { 1590, 240, 280 } },
  [1] = { { 1700, -4400, 420 }, { 9950, 2250, 400 }, { -1250, 80, 300 } },
}
local function cityWater(cities, x, y)
  for i = 1, #cities do
    local c = cities[i]
    local dx, dy = x - c[1], y - c[2]
    if dx * dx + dy * dy < c[3] * c[3] then return true end
  end
  return false
end

local function ends(map, pt, polys, snap, opts, which)
  local list = {}
  if polys and #polys > 0 then
    for _, gid in ipairs(polys) do
      local t, p = Mesh.Of(map, gid)
      if t then
        local d, cx, cy = Mesh.Distance(t, p, pt.x, pt.y)
        list[#list + 1] = { gid = gid, x = cx, y = cy, z = Mesh.Height(t, p, cx, cy), d = d, water = Mesh.Water(t, p), steep = Mesh.Steep(t, p) }
      end
    end
  else
    list = Mesh.OpenOnly(map, Mesh.Candidates(map, pt.x, pt.y, pt.z, snap))
    if which == "to" and pt.z == nil and #list > 1 then
      -- a map click has no height: where several floors lie within reach (a bridge over a canal, a balcony), the walkable surface seen from above
      -- is the highest one. Lower floors stay possible but cost GOAL_LOWER_PENALTY yards extra, so a goal under a bridge does not win over the bridge. Floors further apart
      -- than GOAL_CAVE_GAP are the cave case: the lowest wins instead.
      local top, bottom = -huge, huge
      for _, c in ipairs(list) do if c.z and c.z > top then top = c.z end; if c.z and c.z < bottom then bottom = c.z end end
      local deck = GN.Floor.Deck(map, pt.x, pt.y)
      local deckHere
      if deck then
        for _, c in ipairs(list) do
          if not c.water and not c.steep and abs(c.z-deck) <= 2.5 then deckHere = true break end
        end
      end
      if deckHere then
        -- A full spiral costs more than the usual bridge preference. Keep a
        -- fallback for inaccessible decks and honour explicit heights above.
        for _, c in ipairs(list) do if abs(c.z-deck) > 2.5 then c.pen = GOAL_UPPER_PENALTY end end
      elseif top - bottom > GOAL_CAVE_GAP and underSheet(map, pt.x, pt.y, bottom) then
        -- not a cave: the sheet is set aside and the highest of the real floors is the one meant
        for _, c in ipairs(list) do if c.z then c.pen = c.z - bottom <= SHEET_Z and GOAL_UPPER_PENALTY or (top - c.z > 3 and GOAL_LOWER_PENALTY or nil) end end
      elseif top - bottom > GOAL_CAVE_GAP then
        for _, c in ipairs(list) do if c.z and c.z - bottom > GOAL_CAVE_GAP then c.pen = GOAL_UPPER_PENALTY end end
      else
        for _, c in ipairs(list) do if c.z and top - c.z > 3 then c.pen = GOAL_LOWER_PENALTY end end
      end
    end
    if which == "to" and pt.z == nil and #list > 1 then
      -- a click has no height: where dry ground (a dock, a bridge deck) lies above water, the water under it is never the goal
      local top = -huge
      for _, c in ipairs(list) do if not c.water and c.z and c.z > top then top = c.z end end
      local seen = {}
      for _, c in ipairs(list) do if not (c.water and c.z and c.z < top) then seen[#seen + 1] = c end end
      list = seen
    end
    if which == "to" and pt.z == nil and #list > 0 then
      local wet = true
      for _, c in ipairs(list) do if not c.water then wet = false break end end
      if wet then
        local swim, have = opts.swim or Search.defaults.swim, {}
        for _, c in ipairs(list) do have[c.gid] = true end
        local added = {}
        for _, c in ipairs(Mesh.OpenOnly(map, Mesh.Candidates(map, pt.x, pt.y, nil, SHORE_YARDS, true)) or {}) do
          local t, p = Mesh.Of(map, c.gid)
          if t and not c.water and not c.steep and not have[c.gid] and c.d and c.d > 0 and c.d <= SHORE_YARDS and not Mesh.Cliff(t, p) then
            c.pen, c.shore = c.d * swim + SHORE_EXTRA, c.d
            added[#added + 1] = c
          end
        end
        table.sort(added, function(a, b) return a.d < b.d end)
        for i = 1, math.min(#added, SHORE_MAX) do list[#list + 1] = added[i] end
      end
    end
  end
  return list
end

local function findOnce(map, from, to, opts)
  opts = opts or {}
  local def = Search.defaults
  local inset = opts.inset or def.inset
  local swim = opts.swim or def.swim
  local cities = not opts.swim and CITY_WATER[map] -- (a swim cost given by the caller is used as it is)
  local snap = opts.snap or def.snap
  local limit = opts.limit or def.limit
  local climb = opts.steepUp
  local steepLimit = steepMax(opts)
  if not climb or climb <= 0 then climb = nil elseif climb < 1 then climb = 1 end
  local useDrops = opts.drops
  if useDrops == nil then useDrops = def.drops end
  local useLifts = opts.lifts
  if useLifts == nil then useLifts = def.lifts end
  if useLifts and GN.Transport and GN.Transport.Disabled and GN.Transport.Disabled("lift") then useLifts = false end
  local t0 = GN.work()
  local mem0 = collectgarbage and collectgarbage("count") or 0
  if not Mesh.Has(map) then return { ok = false, reason = "no_data" } end

  local pinned, pinnedSet = {}, {}
  local function touch(t)
    if not pinnedSet[t.idx] then pinnedSet[t.idx] = true; pinned[#pinned + 1] = Mesh.Pin(map, t) end
    return t
  end
  -- gives the stage's pins back, or hands them to the call's hold (opts.hold) while it has room; a tile the hold has already takes one pin, so the extra goes back
  local function unpin()
    local hold = opts.hold
    for _, k in ipairs(pinned) do
      if hold and not hold.keys[k] and hold.n < Search.HOLD_TILES then
        hold.keys[k] = true
        hold.n = hold.n + 1
      else
        Mesh.Unpin(k)
      end
    end
  end
  local function fail(reason, extra)
    unpin()
    local r = extra or {}
    r.ok, r.reason, r.ms = false, reason, GN.work() - t0
    return r
  end

  local starts = ends(map, from, opts.fromPolys, snap, opts, "from")
  if #starts == 0 then return fail("start_off_mesh") end
  local goals = ends(map, to, opts.toPolys, snap, opts, "to")
  if #goals == 0 then return fail("goal_off_mesh") end
  local goalSet = {}
  for _, g in ipairs(goals) do goalSet[g.gid] = g end
  local gx, gy, gz = to.x, to.y, GN.GoodNumber(to.z) and to.z or nil
  local Mesh_Of, Mesh_Height, Mesh_Plane, Mesh_Hard, Mesh_Cliff = Mesh.Of, Mesh.Height, Mesh.Plane, Mesh.Hard, Mesh.Cliff
  -- weighted A*: a heuristic weight above 1 trades a slightly longer route for far fewer steps on long routes (1 = exact shortest)
  local hw = opts.hweight
  local hf = opts.hfun
  local function H(x, y) if hf then return hf(x, y) end local dx, dy = x - gx, y - gy; return sqrt(dx * dx + dy * dy) * hw end
  local allow = opts.allow -- optional set of tile indices the search may enter (Coarse.Corridor)
  local optBan, optCliffs, optNoWater, optStrict = opts.ban, opts.cliffs, opts.noWater, opts.strictSteep -- (read once: the neighbour loop asks for them at every edge)
  local midEdge = opts.midEdge or Search.midEdge
  local ceil = opts.ceil -- optional: a state whose cost so far plus the straight way on to the goal is over this is not entered (see findImpl's ceilFor)
  local Roads = GN.Roads
  local Hazards = GN.Hazards
  local hz = Hazards and Hazards.For(map, from, to, opts)
  local Hazards_Factor = hz and Hazards.Factor or nil
  local risk = Hazards and Hazards.liveCosts[opts.live]
  local style = STYLES[Search.StyleName(opts.style)]
  local detour = style.detour or (Roads and Roads.DETOUR) or 0
  local hardCost = opts.comfort or style.hard
  local uphillGain = opts.comfort == 1 and 0 or (style.uphill or 0)
  local roadOn = Roads and opts.roads ~= false and detour > 0 and Roads.Has(map) -- bare ground costs a little more than road: a route prefers the road when it is not much longer
  local Roads_Factor = roadOn and Roads.Factor or nil
  local hardSlope = Mesh.HARD_SLOPE
  -- bare ground costs up to 25% more than road, which makes the straight-line estimate too low: a little weight on it keeps the search from fanning out
  if not hw then hw = roadOn and Roads.HW or 1 end -- (a larger weight for the Roads style was tried: it made the search greedy and the route skipped the roads)

  -- States are numbered as they are met: idOf maps the (polygon, height) key to a small integer and every per-state fact lives in an array under it
  -- (a table keyed by the big key numbers is a hash with a node of 40 bytes per entry and a hash lookup per access; an array slot is 16 bytes).
  local idOf, sgid, ns = {}, {}, 0
  local g, parent, ax, ay, az, via, link = {}, {}, {}, {}, {}, {}, {}
  local climbedTo = {} -- states reached by climbing steep ground
  local rz = {} -- height where the run of steep polygons a state is in began (a run may only rise or fall steepLimit in all)
  local heap = newHeap()
  for _, s in ipairs(starts) do
    local skey = stateKey(s.gid, s.z, s.steep and not climb)
    if not idOf[skey] then
      ns = ns + 1
      local key = ns
      idOf[skey], sgid[key] = key, s.gid
      g[key], ax[key], ay[key], az[key] = 0, s.x, s.y, s.z
      push(heap, key, H(s.x, s.y), 0)
    end
  end

  -- lifts: the tiles near a stop, the links found so far (by polygon), and the tiles whose lifts this search has resolved
  local liftT = useLifts and liftTiles(map) or nil
  if liftT and next(liftT) == nil then liftT = nil end
  local liftFrom = liftT and liftState.from[map]
  local liftSeen = {}
  local bestTotal, bestKey, bestGoal = huge, nil, nil
  local expansions = 0
  local nearKey, nearD, limitHit = nil, huge, false -- opts.nearest: the explored spot closest to the goal, where a route that cannot reach it ends
  GN.Mark("search")
  while heap.n > 0 do
    local key, f, gv = pop(heap)
    if f >= bestTotal then break end
    if gv <= g[key] then
      expansions = expansions + 1
      if expansions % 8 == 0 then GN.Slice() end -- a step is about 20 us in game: checking every eighth step stays well under the frame budget while cutting timer calls
      if expansions % 256 == 0 then
        if expansions > limit then if opts.nearest and nearKey then limitHit = true break end return fail("limit", { expansions = expansions }) end
        -- wall clock: a search that has run this long is not going to be useful; in game it is 3 to 5 times slower than the step count suggests
        local now = GN.work()
        Search.progress = { expansions = expansions, ms = now - t0, at = GN.clock() }
        if now - t0 > (opts.maxMs or def.maxMs) or (opts.deadline and now > opts.deadline) then if opts.nearest and nearKey then limitHit = true break end return fail("limit", { expansions = expansions, timeout = true }) end
      end
      local gid = sgid[key]
      local t, p = Mesh_Of(map, gid)
      if not t then return fail("tile_missing") end
      if not pinnedSet[t.idx] then touch(t) end
      local kx, ky = ax[key], ay[key]
      if opts.nearest then
        -- with a goal height, the closest spot counts the height too: the floor right above a goal on a lower floor is not close to it
        local dnx, dny = kx - gx, ky - gy
        local dn = dnx * dnx + dny * dny
        if gz then local dnz = (az[key] or Mesh_Height(t, p, kx, ky)) - gz; dn = dn + dnz * dnz end
        if dn < nearD then nearD, nearKey = dn, key end
      end
      local pa = t.pa -- (the polygon's flags: 4 is steep, 8 and over is water; Mesh.Steep and Mesh.Water read them the same way)
      local flags = pa[p]
      local water = flags >= 8
      local steepU = flags % 8 >= 4
      local wf = water and ((cities and cityWater(cities, kx, ky)) and CITY_SWIM or swim) or 1
      if not water and hardCost ~= 1 then
        if steepU then
          wf = wf * hardCost
        else
          local th = t.hard
          local isHard = th and t.hardSlope == hardSlope and th[p]
          if isHard == nil then isHard = Mesh_Hard(t, p) end
          if isHard then wf = wf * hardCost end
        end
      end
      local goal = goalSet[gid]
      -- a goal on a steep polygon is only reachable from above: walking up inside it is the slope the client refuses
      if goal and steepU then
        if not climb then
          if Mesh_Height(t, p, goal.x, goal.y) > az[key] + 0.01 then goal = nil end
        else
          local rise = Mesh_Height(t, p, goal.x, goal.y) - Mesh_Height(t, p, kx, ky)
          local gdx, gdy = goal.x - kx, goal.y - ky
          if rise > 0.05 and rise > sqrt(gdx * gdx + gdy * gdy) * MAX_CLIMB_SLOPE then goal = nil end
        end
      end
      if goal then
        local gdx, gdy = kx - goal.x, ky - goal.y
        local total = gv + sqrt(gdx * gdx + gdy * gdy) * wf + (goal.pen or 0)
        if total < bestTotal then bestTotal, bestKey, bestGoal = total, key, goal end
      end
      -- on a steep polygon, going down only: an edge point can only be refused when the polygon reaches above the state's height
      local reachesUp = steepU and not climb and Mesh_Plane(t, p)[7] > az[key] + 0.01
      local curRun -- the height where the run of hard polygons this state is in began (found once, when a neighbour needs it)
      local hK -- the height of the state's own point on its polygon (found once, when a neighbour needs it)
      local ls, nb, ea, eb, xpt, vx, vy, vz = t.ls, t.nb, t.ea, t.eb, t.xp, t.vx, t.vy, t.vz
      local tIdx = t.idx
      local guarded = hz and hz.byTile[tIdx]
      for k = ls[p], ls[p + 1] - 1 do
        local w = nb[k]
        local widx = floor(w / 65536)
        -- All edge costs are nonnegative. A cheaper or equal arrival already dominates
        -- this edge, except on downhill-only slopes where arrival heights are distinct states.
        local prior = idOf[w * 4096]
        if (not prior or g[prior] > gv or (not climb and (widx ~= tIdx or pa[w - widx * 65536] % 8 >= 4)))
          and (not allow or allow[widx]) and not (optBan and optBan[w]) then
          -- The shared edge: two of the polygon's vertices (with their heights), or explicit points for the few links that are not an edge of it.
          local x1, y1, x2, y2, z1, z2
          local ia = ea[k]
          if ia > 0 then
            local ib = eb[k]
            x1, y1, x2, y2, z1, z2 = vx[ia], vy[ia], vx[ib], vy[ib], vz[ia], vz[ib]
          else
            local e = xpt[k]
            x1, y1, x2, y2 = e[1], e[2], e[3], e[4]
          end
          -- Cost point on the shared edge: where the straight line to the goal crosses it (middle when parallel), kept off the ends.
          -- Midpoints made large polygons look like zigzags, so the cheapest corridor was not the shortest one.
          local ex, ey = x2 - x1, y2 - y1
          local dx, dy = gx - kx, gy - ky
          local den = dx * ey - dy * ex
          local u = 0.5
          if abs(den) > 1e-9 and not midEdge then
            u = ((x1 - kx) * dy - (y1 - ky) * dx) / den
            if u < 0.1 then u = 0.1 elseif u > 0.9 then u = 0.9 end
          end
          local mx, my = x1 + ex * u, y1 + ey * u
          -- height at that point: along the edge the polygons agree, so it is the interpolation of the end heights (nil when the ends are not vertices)
          local zEdge = z1 and ex * ex + ey * ey > 1 and (z1 + (z2 - z1) * u) or nil -- (a sliver edge under a yard long: the polygon's own height decides)
          local blocked = false
          local zM = zEdge -- the height at the cost point: the edge's own, else the polygon's there (found once)
          if not zM and (reachesUp or (steepU and climb) or not water) then zM = Mesh_Height(t, p, mx, my) end
          if reachesUp and zM > az[key] + 0.01 then blocked = true end
          if not water and not hK then hK = Mesh_Height(t, p, kx, ky) end
          local edgeRise = (not water and zM and hK) and (zM - hK) or 0
          if steepU and climb then
            if not hK then hK = Mesh_Height(t, p, kx, ky) end
            local rise = zM - hK
            local rdx, rdy = mx - kx, my - ky
            if rise > 0.05 and rise > sqrt(rdx * rdx + rdy * rdy) * MAX_CLIMB_SLOPE then blocked = true end
          end
          if not blocked then
            local tw, pw
            if widx == tIdx then
              tw, pw = t, w - widx * 65536
            else
              tw, pw = Mesh_Of(map, w)
            end
            if tw then
              if widx ~= tIdx and not pinnedSet[tw.idx] then touch(tw) end
              local flagsW = tw.pa[pw]
              local steepNb = flagsW % 8 >= 4
              -- the same edge point seen from the neighbour: the same height inside this tile (across a tile border the two tiles' own vertices decide)
              local zW = widx == tIdx and zEdge or nil
              -- A run of steep polygons (50 degrees and more; ground of 40 to 50 degrees is walkable and only costs HARD_COST) may rise or fall steepLimit in all. The height of the neighbour is only worked out when its vertices do not already
              -- lie within that distance of the run's start (the height at the shared edge cannot be outside them); a run's start height is found when
              -- the next state needs it, not when the run is entered.
              local runZ, tooLong
              if steepU and steepNb then
                if not curRun then
                  if rz[key] then curRun = rz[key] else
                    if not hK then hK = Mesh_Height(t, p, kx, ky) end
                    curRun = hK
                  end
                end
                runZ = curRun
                local plw = Mesh_Plane(tw, pw)
                if plw[6] < runZ - steepLimit or plw[7] > runZ + steepLimit then
                  tooLong = abs((zW or Mesh_Height(tw, pw, mx, my)) - runZ) > steepLimit
                end
              end
              -- A steep polygon that itself spans more height than the limit is no ramp whatever the height of the edge it is entered by (the run check above only
              -- sees the heights of the edges, so one big steep polygon was a free climb of any height: Stranglethorn Cape, 7 yd up a 45 to 50 degree face that cannot be walked)
              if optStrict and not tooLong and steepNb then
                local plw = Mesh_Plane(tw, pw)
                if plw[7] - plw[6] > steepLimit then tooLong = true end
              end
              local isCliff = false
              if not tooLong and not (optNoWater and flagsW >= 8) and not optCliffs then
                local cl = tw.cliff
                if cl then
                  isCliff = cl[pw]
                  if isCliff == nil then isCliff = Mesh_Cliff(tw, pw) end
                else
                  isCliff = Mesh_Cliff(tw, pw)
                end
              end
              if not tooLong and not (optNoWater and flagsW >= 8) and not isCliff then
                local steepW = steepNb and not climb
                local z = steepW and (zW or Mesh_Height(tw, pw, mx, my)) or nil
                local wl = wf
                local climbing = false -- a climb of steep ground (not the road premium, which also changes the cost of a yard)
                if climb and steepU and zM > hK + 0.05 then wl, climbing = wf * climb, true end
                if Roads_Factor and not water then wl = wl * Roads_Factor(map, (kx + mx) * 0.5, (ky + my) * 0.5, detour) end
                if risk then wl = wl * risk((kx + mx) * 0.5, (ky + my) * 0.5) end
                if guarded then wl = wl * Hazards_Factor(hz, tIdx, (kx + mx) * 0.5, (ky + my) * 0.5) end
                local mdx, mdy = kx - mx, ky - my
                local d2d = sqrt(mdx * mdx + mdy * mdy)
                local dist = d2d
                -- Uphill 3D length and comfort weighting: climbing uses true 3D distance (always >= 2D, preserving heuristic admissibility),
                -- penalizes unflagged >50 deg climbs, and adds progressive uphill cost above ~32 deg in balanced mode.
                if not water and edgeRise > 0.05 and d2d > 0.05 then
                  dist = sqrt(mdx * mdx + mdy * mdy + edgeRise * edgeRise)
                  local slope = edgeRise / d2d
                  if not climb and edgeRise > 1.0 and slope > MAX_CLIMB_SLOPE then
                    wl = wl * UNFLAGGED_STEEP_PEN
                  elseif uphillGain > 0 and slope > UPHILL_SLOPE then
                    wl = wl * (1 + (slope - UPHILL_SLOPE) * uphillGain)
                  end
                end
                local nd = gv + dist * wl
                local wk = steepW and stateKey(w, z, true) or w * 4096
                local wkey = idOf[wk]
                local old = wkey and g[wkey]
                if not old or nd < old then
                  local hx, hy = mx - gx, my - gy
                  local hd = (not hf or ceil) and sqrt(hx * hx + hy * hy) or nil
                  if not ceil or nd + hd <= ceil then
                    if not wkey then ns = ns + 1; wkey = ns; idOf[wk], sgid[wkey] = wkey, w end
                    -- (a nil is only stored over a value: storing one under a new key makes the table a node it has no use for)
                    g[wkey], parent[wkey], ax[wkey], ay[wkey], link[wkey] = nd, key, mx, my, k
                    if z then az[wkey] = z elseif az[wkey] then az[wkey] = nil end
                    if via[wkey] then via[wkey] = nil end
                    if runZ then rz[wkey] = runZ elseif rz[wkey] then rz[wkey] = nil end
                    if climbing then climbedTo[wkey] = true elseif climbedTo[wkey] then climbedTo[wkey] = nil end
                    push(heap, wkey, nd + (hf and hf(mx, my) or hd * hw), nd)
                  end
                end
              end
            end
          end
        end
      end
      local dl = useDrops and t.drops[p]
      if dl then
        for _, d in ipairs(dl) do
          local tw, pw = Mesh.Of(map, d.to)
          if tw then
            touch(tw)
            if not d.snapped then
              -- The precomputed ledge and landing points are raycast hits, up to half a yard off their polygons: put both on the mesh
              -- (nearest point of the polygon, height from the polygon) so every point of a route lies on walkable surface.
              local dist, cx, cy = Mesh.Distance(t, p, d.sx, d.sy)
              if dist > 0 and cx then d.sx, d.sy = cx, cy end
              d.sz = Mesh.Height(t, p, d.sx, d.sy)
              dist, cx, cy = Mesh.Distance(tw, pw, d.ex, d.ey)
              if dist > 0 and cx then d.ex, d.ey = cx, cy end
              d.ez = Mesh.Height(tw, pw, d.ex, d.ey)
              d.snapped = true
            end
            local fall = max(0, d.sz - d.ez)
            local horiz = sqrt((d.ex - d.sx) ^ 2 + (d.ey - d.sy) ^ 2)
            local nd = gv + sqrt((kx - d.sx) ^ 2 + (ky - d.sy) ^ 2) * wf + horiz + RUN * sqrt(2 * fall / GRAVITY)
            local wk = stateKey(d.to, d.ez, Mesh.Steep(tw, pw) and not climb)
            local wkey = idOf[wk]
            local old = wkey and g[wkey]
            if not old or nd < old then
              if not wkey then ns = ns + 1; wkey = ns; idOf[wk], sgid[wkey] = wkey, d.to end
              g[wkey], parent[wkey], ax[wkey], ay[wkey], az[wkey], via[wkey] = nd, key, d.ex, d.ey, d.ez, d
              if link[wkey] then link[wkey] = nil end
              push(heap, wkey, nd + H(d.ex, d.ey), nd)
            end
          end
        end
      end
      if liftT then
        local near = liftT[tIdx]
        if near and not liftSeen[tIdx] then
          liftSeen[tIdx] = true
          for _, L in ipairs(near) do liftBoards(map, L) end
        end
        local ll = liftFrom[gid]
        if ll then
          for _, d in ipairs(ll) do
            local tw, pw
            if (not allow or allow[floor(d.to / 65536)]) and not (optBan and optBan[d.to]) then tw, pw = Mesh.Of(map, d.to) end
            if tw then
              touch(tw)
              local nd = gv + sqrt((kx - d.sx) ^ 2 + (ky - d.sy) ^ 2) * wf + RUN * d.secs
              local wk = stateKey(d.to, d.ez, Mesh.Steep(tw, pw) and not climb)
              local wkey = idOf[wk]
              local old = wkey and g[wkey]
              if (not old or nd < old) and (not ceil or nd + sqrt((d.ex - gx) ^ 2 + (d.ey - gy) ^ 2) <= ceil) then
                if not wkey then ns = ns + 1; wkey = ns; idOf[wk], sgid[wkey] = wkey, d.to end
                g[wkey], parent[wkey], ax[wkey], ay[wkey], az[wkey], via[wkey] = nd, key, d.ex, d.ey, d.ez, d
                if link[wkey] then link[wkey] = nil end
                if rz[wkey] then rz[wkey] = nil end
                if climbedTo[wkey] then climbedTo[wkey] = nil end
                push(heap, wkey, nd + H(d.ex, d.ey), nd)
              end
            end
          end
        end
      end
    end
  end
  local partial, limited
  if (limitHit or not bestKey) and opts.nearest and nearKey then
    limited = limitHit -- the search stopped at its step or time limit: the goal may well be reachable, only not within what was searched
    -- no route to the goal: the route to the closest spot the search reached
    local gidN = sgid[nearKey]
    local tN, pN = Mesh.Of(map, gidN)
    local zN = az[nearKey] or (tN and Mesh.Height(tN, pN, ax[nearKey], ay[nearKey])) or 0
    bestKey, bestTotal = nearKey, g[nearKey]
    bestGoal = { gid = gidN, x = ax[nearKey], y = ay[nearKey], z = zN, d = 0, pen = 0 }
    partial = sqrt(nearD)
  end
  if not bestKey then return fail("unreachable", { expansions = expansions, fromCands = #starts, toCands = #goals }) end

  -- Corridor, start first.
  local chain = {}
  local key = bestKey
  while key do
    chain[#chain + 1] = key
    key = parent[key]
    if #chain % 512 == 0 then GN.Slice() end
  end
  for i = 1, floor(#chain / 2) do chain[i], chain[#chain + 1 - i] = chain[#chain + 1 - i], chain[i] end
  local climbs = 0
  for i = 2, #chain do
    if climbedTo[chain[i]] then climbs = climbs + 1 end
    if i % 512 == 0 then GN.Slice() end
  end
  -- Runs of consecutive steep polygons on the route: which polygons, and how far the run rises or falls in all (Search.Find bans runs that are too long)
  local climbRuns = {}
  do
    local i = 1
    while i <= #chain do
      if i % 64 == 0 then GN.Slice() end
      local ti, pi = Mesh.Of(map, sgid[chain[i]])
      if ti and Mesh.Steep(ti, pi) then
        local j = i
        while j + 1 <= #chain do
          local tn, pn = Mesh.Of(map, sgid[chain[j + 1]])
          if tn and Mesh.Steep(tn, pn) then j = j + 1 else break end
        end
        local gids = {}
        for q = i, j do gids[#gids + 1] = sgid[chain[q]] end
        local z0 = Mesh.Height(ti, pi, ax[chain[i]], ay[chain[i]])
        local tj, pj = Mesh.Of(map, sgid[chain[j]])
        local z1 = Mesh.Height(tj, pj, ax[chain[j]], ay[chain[j]])
        -- the exit point is the next state's entry: use it for the run's far end
        if chain[j + 1] then z1 = Mesh.Height(tj, pj, ax[chain[j + 1]], ay[chain[j + 1]]) end
        climbRuns[#climbRuns + 1] = { gids = gids, rise = math.abs(z1 - z0) }
        i = j + 1
      else
        i = i + 1
      end
    end
  end
  local startState = chain[1]
  local startC
  for _, s in ipairs(starts) do if idOf[stateKey(s.gid, s.z, s.steep and not climb)] == startState then startC = s break end end
  local sp = { startC.x, startC.y, startC.z }
  local gp = { bestGoal.x, bestGoal.y, bestGoal.z }

  local points = { }
  local portals, segStart = {}, sp
  local corridor = {}
  local function emit(list)
    for _, q in ipairs(list) do
      local last = points[#points]
      if not (last and abs(last.x - q[1]) < 1e-4 and abs(last.y - q[2]) < 1e-4 and abs(last.z - q[3]) < 1e-4) then
        points[#points + 1] = { x = q[1], y = q[2], z = q[3] }
      end
    end
  end
  for i = 1, #chain do corridor[i] = sgid[chain[i]] end
  for i = 1, #chain - 1 do
    if i % 32 == 0 then GN.Slice() end
    local u, w = chain[i], chain[i + 1]
    local drop = via[w]
    if drop then
      emit(funnel(segStart, { drop.sx, drop.sy, drop.sz }, portals))
      points[#points].kind = "drop"
      points[#points + 1] = { x = drop.ex, y = drop.ey, z = drop.ez, kind = "land", lift = drop.lift }
      if drop.lift then points[#points - 1].lift, points[#points - 1].liftSecs = drop.lift, drop.secs end
      portals, segStart = {}, { drop.ex, drop.ey, drop.ez }
    else
      local tu, pu = Mesh.Of(map, sgid[u])
      local k = link[w]
      local px1, py1, px2, py2 = Mesh.Portal(tu, k)
      local mx, my = (px1 + px2) * 0.5, (py1 + py2) * 0.5
      local cx, cy = Mesh.Centre(tu, pu)
      local len = sqrt((px2 - px1) ^ 2 + (py2 - py1) ^ 2)
      if len > 0 and inset > 0 then
        local f = min(inset / len, 0.45)
        px1, py1, px2, py2 = px1 + (px2 - px1) * f, py1 + (py2 - py1) * f, px2 + (px1 - px2) * f, py2 + (py1 - py2) * f
      end
      local z1, z2 = Mesh.Height(tu, pu, px1, py1), Mesh.Height(tu, pu, px2, py2)
      if tri2(cx, cy, mx, my, px1, py1) < 0 then
        portals[#portals + 1] = { px1, py1, z1, px2, py2, z2 }
      else
        portals[#portals + 1] = { px2, py2, z2, px1, py1, z1 }
      end
    end
  end
  emit(funnel(segStart, gp, portals))
  if points[#points].kind == "land" and #points >= 1 and #portals == 0 and abs(points[#points].x - gp[1]) < 1e-4 and abs(points[#points].y - gp[2]) < 1e-4 then
    -- the route ends on the landing itself
  end

  local function measure(pts)
    local flat, len3 = 0, 0
    for i = 2, #pts do
      local a, b = pts[i - 1], pts[i]
      local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
      if not (a.kind == "drop" and b.kind == "land") then flat = flat + sqrt(dx * dx + dy * dy) end
      len3 = len3 + sqrt(dx * dx + dy * dy + dz * dz)
    end
    return flat, len3
  end
  local result
  -- Finishing (smoothing and water sampling, the costly part) is a function of its own: Search.Find asks for it on the route it returns only, so the
  -- searches whose routes are compared and thrown away (climbing against walking, the ban loop) skip it. opts.defer leaves it to the caller.
  -- Smoothing: the funnel keeps a small inset from every corner, which leaves hooks and overshoots next to corners. Where a straight line
  -- between two route points stays inside the corridor's polygons, the points between them are dropped. Drops and landings are kept.
  local function finish()
    GN.Mark("route finish")
    local Mesh_Within, Mesh_Inside, Mesh_WalkableZ, Mesh_Water = Mesh.Within, Mesh.Inside, Mesh.WalkableZ, Mesh.Water
    local cp, hasWater = {}, false
    for i = 1, #corridor do
      if i % 256 == 0 then GN.Slice() end
      if i == 1 or corridor[i] ~= corridor[i - 1] then
        local tt, pp = Mesh_Of(map, corridor[i])
        if tt then
          -- centre and radius, so a sample only tests the polygons it is near
          local cx, cy = Mesh.Centre(tt, pp)
          local r2 = 0
          local vx, vy, pi = tt.vx, tt.vy, tt.pi
          for k = tt.ps[pp], tt.ps[pp + 1] - 1 do
            local vi = pi[k]
            local dx, dy = vx[vi] - cx, vy[vi] - cy
            local d2 = dx * dx + dy * dy
            if d2 > r2 then r2 = d2 end
          end
          local w = Mesh_Water(tt, pp)
          if w then hasWater = true end
          local rad = sqrt(r2) + 0.1
          cp[#cp + 1] = { tt, pp, cx, cy, rad * rad, w }
        end
      end
    end
    -- A grid over the corridor polygons (their bounding circles), so a sample tests the few polygons near it instead of every one in the corridor.
    local CELL = 8
    local grid = {}
    for i = 1, #cp do
      if i % 256 == 0 then GN.Slice() end
      local c = cp[i]
      local rad = sqrt(c[5])
      for gx = floor((c[3] - rad) / CELL), floor((c[3] + rad) / CELL) do
        for gy = floor((c[4] - rad) / CELL), floor((c[4] + rad) / CELL) do
          local key = gx * 65536 + gy
          local list = grid[key]
          if list then list[#list + 1] = i else grid[key] = { i } end
        end
      end
    end
    local NONE = {}
    local function near(x, y) return grid[floor(x / CELL) * 65536 + floor(y / CELL)] or NONE end
    -- The ground under a sample of a straight line: the surface nearest the height the walker is at (pz), within a yard of it, from a corridor
    -- polygon or from any other polygon that is no cliff, steep ramp, hard slope or water. nil when there is none: the line leaves the walkable ground.
    local tests = 0
    local stepDz = Search.STEP_DZ
    local lastT, lastP
    local function ground(x, y, pz, dzTol)
      tests = tests + 1
      if tests % 16 == 0 then GN.Slice() end
      local lim = dzTol or stepDz
      if lastT and Mesh_Within(lastT, lastP, x, y, 0.05) then
        local z = Mesh_Height(lastT, lastP, x, y)
        if abs(z - pz) <= lim then return z end
      end
      local best, bestD, bestT, bestP
      local list = near(x, y)
      for j = 1, #list do
        local c = cp[list[j]]
        local cdx, cdy = x - c[3], y - c[4]
        if cdx * cdx + cdy * cdy <= c[5] and Mesh_Within(c[1], c[2], x, y, 0.05) then -- (a sample on a seam between two polygons)
          local z = Mesh_Height(c[1], c[2], x, y)
          local d = abs(z - pz)
          if d <= lim and (not bestD or d < bestD) then best, bestD, bestT, bestP = z, d, c[1], c[2] end
        end
      end
      if best then lastT, lastP = bestT, bestP; return best end
      best, bestT, bestP = Mesh_WalkableZ(map, x, y, pz, lim, 0.05)
      if best then lastT, lastP = bestT, bestP end
      return best
    end
    local loose = opts.loose == true
    local sampleStep = loose and 2.0 or 1.0
    local look = loose and 4 or Search.LOOK
    local function clear(a, b)
      local dx, dy = b.x - a.x, b.y - a.y
      local len = sqrt(dx * dx + dy * dy)
      if abs(b.z - a.z) > len * stepDz + 1.5 then return false end
      -- Fast midpoint off-mesh early reject for longer shortcuts (avoids walking 20+ yd into a wall/building before rejecting).
      if len >= 12 then
        local mz = ground(a.x + dx * 0.5, a.y + dy * 0.5, (a.z + b.z) * 0.5, len * 0.5 + 4)
        if not mz then return false end
      end
      local n = floor(len / sampleStep)
      local pz = a.z
      local tol = loose and (stepDz * 2) or stepDz
      for s = 1, n do
        local u = s / (n + 1)
        if risk and risk(a.x + dx * u, a.y + dy * u) > 1 then return false end
        pz = ground(a.x + dx * u, a.y + dy * u, pz, tol)
        if not pz then return false end
      end
      return abs(b.z - pz) <= 1.5
    end
    local out, i = { points[1] }, 1
    while i < #points do
      local a = points[i]
      local jmax = i + 1
      if not a.kind then
        for j = min(#points, i + look), i + 2, -1 do
          local stop = false
          for m = i + 1, j do if points[m].kind and m < j then stop = true break end end
          if not stop and not points[j].kind and clear(a, points[j]) then jmax = j break end
        end
      end
      out[#out + 1] = points[jmax]
      i = jmax
    end
    points = out

    -- Water: when zero corridor polygons contain water, skip the 0.5 yd water-transition scan completely (100% dry route).
    if hasWater then
      local function wetAt(x, y, z)
        local list = near(x, y)
        local found, foundDz
        for j = 1, #list do
          local c = cp[list[j]]
          local wdx, wdy = x - c[3], y - c[4]
          if wdx * wdx + wdy * wdy <= c[5] and Mesh_Inside(c[1], c[2], x, y) then
            if not z then return c[6] end
            local dz = abs(Mesh_Height(c[1], c[2], x, y) - z)
            if not foundDz or dz < foundDz then found, foundDz = c, dz end
          end
        end
        if found then return found[6] end
        return nil
      end
      local res = {}
      for i = 1, #points do
        local a, b = points[i], points[i + 1]
        res[#res + 1] = a
        if b and not (a.kind == "drop") then
          local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
          local n = floor(sqrt(dx * dx + dy * dy) / 0.5)
          local state = wetAt(a.x, a.y, a.z) or false
          a.wet = state
          local lastX, lastY = a.x, a.y
          for k = 1, n do
            if k % 64 == 0 then GN.Slice() end
            local u = k / (n + 1)
            local x, y = a.x + dx * u, a.y + dy * u
            local w = wetAt(x, y, a.z + dz * u)
            if w ~= nil and w ~= state then
              local mx, my, mz = (lastX + x) * 0.5, (lastY + y) * 0.5, a.z + dz * (u - 0.5 / (n + 1))
              res[#res + 1] = { x = mx, y = my, z = mz, wet = w, water = w and "enter" or "leave" }
              state = w
            end
            lastX, lastY = x, y
          end
        end
      end
      points = res
    else
      for i = 1, #points do points[i].wet = false end
    end
    if result then
      result.points = points
      result.length, result.length3d = measure(points)
      result.ms = GN.work() - t0
      result.finish = nil
    end
  end

  local flat, len3 = measure(points)
  local tiles = #pinned
  unpin()
  result = {
    ok = true, points = points, length = flat, length3d = len3, cost = bestTotal, corridor = corridor,
    from = corridor[1], to = corridor[#corridor], fromCands = #starts, toCands = #goals, fromLayers = #Mesh.Layers(starts), toLayers = #Mesh.Layers(goals),
    snapFrom = startC.d, snapTo = bestGoal.d, shore = bestGoal.shore, partial = partial, limited = limited, expansions = expansions, ms = GN.work() - t0, tiles = tiles,
    memKB = collectgarbage and (collectgarbage("count") - mem0) or 0, climbs = climbs, climbRuns = climbRuns,
  }
  if opts.defer then result.finish = finish else finish() end
  return result
end

local function copyOpts(o, over)
  local c = {}
  for k, v in pairs(o) do c[k] = v end
  for k, v in pairs(over) do c[k] = v end
  return c
end

-- The search routes use: one search that may climb steep ground; when its route does not climb, it is also the down-only route and is
-- returned. When it climbs, the down-only search runs (bounded by the first search's size) and wins unless it finds nothing or a route CLIMB_GAIN times longer.
-- A record of every single search a call makes (the stages of findImpl): set Search.trace = {} before the call and read it after. The automatic tests
-- print it, so the stage that cost the most steps, and the stage whose answer was thrown away, show where a route's time went.
Search.trace = nil
do
  local raw = findOnce
  findOnce = function(map, from, to, opts)
    local tr = Search.trace
    local count = opts and opts.stepCount -- the call's own tally of search steps (Search.Find): other searches running at the same time are not in it
    if not tr then
      local r = raw(map, from, to, opts)
      if count then count.n = count.n + (r.expansions or 0) end
      return r
    end
    local t0 = GN.work()
    local r = raw(map, from, to, opts)
    if count then count.n = count.n + (r.expansions or 0) end
    tr[#tr + 1] = { steps = r.expansions or 0, ms = GN.work() - t0, ok = r.ok, reason = r.reason, limited = r.limited, partial = r.partial, length = r.length,
      climbs = r.climbs, steep = opts and opts.steepUp and true or false, corridor = opts and opts.allow ~= nil, limit = opts and opts.limit }
    return r
  end
end

local function findImpl(map, from, to, opts)
  opts = opts or {}
  -- One deadline for the whole call: a corridor search that fails, the search without the corridor and the down-only search each had their own maxMs, so a
  -- call could run several times longer than maxMs. The deadline is passed on to every search the call makes.
  if not opts.deadline then opts = copyOpts(opts, { deadline = GN.work() + (opts.maxMs or Search.defaults.maxMs) * 1.2 }) end
  -- A goal in a small closed patch of ground (Mesh.Enclosed: a pit whose walls are too steep to climb, a ledge only a drop reaches) cannot be walked to, and
  -- the search would find that out by exploring the whole open network first (450000 steps for a 140 yard route). It is answered at once instead: with
  -- opts.nearest a route to the closest open ground, ending partial yards short of the goal; without it, unreachable.
  if not opts.enclosedChecked and not opts.allow and Mesh.Has(map) then
    opts = copyOpts(opts, { enclosedChecked = true })
    local snap = opts.snap or Search.defaults.snap
    local goals = ends(map, to, opts.toPolys, snap, opts, "to")
    local patch
    for _, gl in ipairs(goals) do
      local set = Mesh.Enclosed(map, gl.gid)
      if not set then patch = nil break end
      patch = patch or {}
      for gid in pairs(set) do patch[gid] = true end
    end
    if patch then
      local inside = false
      local starts = ends(map, from, opts.fromPolys, snap, opts, "from")
      for _, st in ipairs(starts) do if patch[st.gid] then inside = true break end end
      if #starts > 0 and not inside then
        -- the closest open ground to the goal: the rim of the patch, or another layer next to it
        local best, bestScore
        for _, cn in ipairs(Mesh.Candidates(map, to.x, to.y, to.z, ENCLOSED_RIM, true)) do
          if not patch[cn.gid] and not Mesh.Enclosed(map, cn.gid) then
            local score = cn.d + 0.5 * abs((cn.z or 0) - (to.z or cn.z or 0))
            if not bestScore or score < bestScore then best, bestScore = cn, score end
          end
        end
        if not best and to.z then
          -- A goal with a height keeps only the layers at that height above, and the ground round a counter or a railing is that same layer, merged with
          -- the patch: every polygon near the goal is scored instead, and the best ones are checked for being open (the Undercity bankers stand behind a
          -- counter, on a patch of 10 polygons with the floor of the bank 2 yd away).
          local list = {}
          for _, cn in ipairs(Mesh.Candidates(map, to.x, to.y, nil, ENCLOSED_RIM, true, true)) do
            if not patch[cn.gid] and not cn.water and not cn.steep then list[#list + 1] = { cn, cn.d + 0.5 * abs(cn.z - to.z) } end
          end
          table.sort(list, function(a, b) return a[2] < b[2] end)
          for i = 1, min(#list, RIM_TRIES) do
            local cn = list[i][1]
            local tc, pc = Mesh.Of(map, cn.gid)
            if tc and not Mesh.Cliff(tc, pc) and not Mesh.Enclosed(map, cn.gid) then best = cn break end
          end
        end
        if best then
          -- A small pit is entered by a jump from its rim: the route runs to the rim and ends with a fall onto the goal (kind "drop" then "land", as for a
          -- precomputed drop). Search.Find adds the last two points once the route is finished. A deep pit, or one with no rim close enough, is not jumped into.
          local goal
          for _, gl in ipairs(goals) do
            if patch[gl.gid] and (not goal or gl.d < goal.d) then goal = gl end
          end
          local dropsOn = opts.drops
          if dropsOn == nil then dropsOn = Search.defaults.drops end
          local across = sqrt((best.x - to.x) ^ 2 + (best.y - to.y) ^ 2)
          local fall = goal and ((best.z or 0) - (goal.z or 0))
          local jump = dropsOn and goal and fall > 0 and fall <= JUMP_MAX_FALL and across <= JUMP_MAX_RUN
          if not jump and not opts.nearest then return { ok = false, reason = "unreachable", enclosed = true, ms = 0, expansions = 0 } end
          -- the rim is open ground, so a plain search reaches it quickly; the one that falls back to the closest explored spot only runs if that fails
          -- The rim is the nearest open ground to the goal, not always ground you can walk to (the top of a bank, the far side of a river): a search for it that
          -- cannot get there would run to the whole default limit (150000 steps, Stranglethorn Vale: 10 s offline, over 20 s in game) and the fallback after it
          -- the same again. Both are given what a route of that length needs (6000 steps and 25 a yard of the straight line, about 22000 for 640 yd, where the
          -- route to a rim that can be walked to took 14000) and the fallback ends at the closest spot it reached.
          local rim = { x = best.x, y = best.y, z = best.z }
          local cap = floor(min(opts.limit or Search.defaults.limit, 6000 + 25 * sqrt((from.x - rim.x) ^ 2 + (from.y - rim.y) ^ 2)))
          local r = findImpl(map, from, rim, copyOpts(opts, { toPolys = false, nearest = opts.nearest and true or false, limit = cap })) -- (nearest: a rim that is reached ends the route there, as the plain search would)
          if r.ok then
            r.enclosed = true
            if jump and not r.partial then r.jump = { x = goal.x, y = goal.y, z = goal.z } else r.partial = across end
          end
          return r
        end
      end
    end
  end
  -- Loose single-pass search (used by slow background corpse pre-caching): confines long routes to the coarse tile corridor and climbs
  -- normal stairs/ramps in one weighted A* pass without ban loops, steep-risk scans, or second-opinion re-runs.
  if opts.loose then
    local looseSteep = opts.steepUp ~= nil and opts.steepUp or STEEP_UP
    local C = GN.Coarse
    if C and not opts.allow and not opts.noCoarse and C.Has(map) and from.x and to.x and (from.x - to.x) ^ 2 + (from.y - to.y) ^ 2 > 600 ^ 2 then
      local path = C.Path(map, from, to, true)
      if path then
        local r = findOnce(map, from, to, copyOpts(opts, { allow = C.Corridor(path, 1), steepUp = looseSteep, defer = true }))
        if r.ok then return r end
      end
    end
    return findOnce(map, from, to, copyOpts(opts, { steepUp = looseSteep, defer = true }))
  end
  -- Steep polygons (50 to 61.6 degrees) are down-only, except where the way up is gentle enough to walk: a climb across a steep polygon counts only when
  -- the path itself rises at no more than MAX_CLIMB_SLOPE (stairs and ramps in cities are flagged steep but are walked at about 45 degrees; the 60 degree
  -- hillside seen in game north-west of Stormwind is not). opts.steepUp = false forbids every climb.
  if opts.steepUp ~= nil then return findOnce(map, from, to, copyOpts(opts, { defer = true })) end
  -- Steep polygons (50 degrees and more) are what the client will not let you stand on: the surface decides, not the direction you cross it. Stairs and
  -- ramps are short, so a route may use a run of steep polygons that rises or falls at most STEEP_SAFE yards in all. A longer run (a hillside, the back
  -- wall of Ironforge) has its polygons banned and the search runs again, a few times, until no run is too long.
  -- have: the result of this exact first attempt when the caller already ran it, so it is not searched a second time (its steps are still tallied).
  local function solve(over, have)
    over = copyOpts(over, { defer = true })
    local ban = opts.ban
    local r
    for _ = 1, 6 do
      if have then
        r, have = have, nil
        if opts.stepCount then opts.stepCount.n = opts.stepCount.n + (r.expansions or 0) end
      else
        r = findOnce(map, from, to, copyOpts(opts, ban and copyOpts(over, { ban = ban }) or over))
      end
      if not r.ok then return r end
      local bad = false
      for _, run in ipairs(r.climbRuns or {}) do
        if run.rise > steepMax(opts) then
          bad = true
          if ban == opts.ban then ban = {}; for k in pairs(opts.ban or {}) do ban[k] = true end end
          for _, g in ipairs(run.gids) do ban[g] = true end
        end
      end
      if not bad then return r end
    end
    return r
  end
  -- What the way-round search may cost at most when the only answer it can give is one up to CLIMB_GAIN times as long as a climbing route in hand: no route that
  -- long costs more per yard than the dearest ground (road premium, hard ground or water) and the corridor's zigzag (30%), and the straight way on is a lower bound
  -- on what is left, so states beyond that are not worth entering. Without it the search looks everywhere for a way round that does not exist (450000 steps).
  local function ceilFor(len)
    local def = Search.defaults
    local st = STYLES[Search.StyleName(opts.style)]
    local detour = st.detour or (GN.Roads and GN.Roads.DETOUR) or 0
    local dear = max(1, opts.comfort or st.hard or 1, opts.swim or def.swim or 1)
    return CLIMB_GAIN * len * (1 + detour) * dear * 1.3
  end
  -- Long routes: the coarse tile graph answers "no walkable chain of tiles" at once and, otherwise, confines the search to the tiles along
  -- the coarse path (widened); if that corridor fails the search runs again without it.
  local C = GN.Coarse
  if C and not opts.allow and not opts.noCoarse and C.Has(map) and from.x and to.x and (from.x - to.x) ^ 2 + (from.y - to.y) ^ 2 > 600 ^ 2 then
    GN.Mark("coarse path")
    local path, why = C.Path(map, from, to, true)
    if not path and why == "off_graph" and not C.NodeNear(map, to) then return { ok = false, reason = "goal_off_mesh", coarse = true, ms = 0, expansions = 0 } end
    if not path and why == "disconnected" and not opts.noGates and GN.Gates and GN.Gates.Has(map) then
      -- The tile graph joins patches by walking links only: the drops and lifts that are the only ways into some places (Undercity) are not in it. The shortcut
      -- table was made from real searches, so when it has a chain the walk is searched along it: the precomputed route when it is long, else a corridor search.
      local plan = GN.Gates.Plan(map, from, to)
      if plan then
        if (from.x - to.x) ^ 2 + (from.y - to.y) ^ 2 > GATES_FAR ^ 2 or plan.length > 2 * GATES_FAR then
          local r = GN.Gates.Route(map, from, to, opts)
          if r then r.coarseWrong = true return r end
        end
        for _, ring in ipairs({ 0, 1, 2 }) do
          local r = findImpl(map, from, to, copyOpts(opts, { allow = GN.Gates.Corridor(plan, ring) }))
          if r.ok then r.coarseWrong, r.ring = true, ring return r end
          if r.reason ~= "limit" and r.reason ~= "unreachable" then return r end
        end
      end
    end
    if not path and why == "disconnected" then
      -- the tile graph is only a hint: before saying unreachable, a bounded real search (a graph that is wrong must not block a route that exists)
      local r = findImpl(map, from, to, copyOpts(opts, { noCoarse = true, limit = 40000, maxMs = 4000 }))
      if r.ok then r.coarseWrong = true return r end
      if r.reason == "start_off_mesh" or r.reason == "goal_off_mesh" then return r end -- an end that is not on the mesh is not 'unreachable'
      if r.reason == "limit" then
        -- the bounded check ran out of steps or time (cold tiles decode slowly): that proves nothing, so search properly without the tile graph
        -- (the tile graph says cut off, so this is a refusal that must stay cheap: no more than the flat default, whatever limit the caller named)
        local full = findImpl(map, from, to, copyOpts(opts, { noCoarse = true, limit = min(opts.limit or Search.defaults.limit, Search.defaults.limit) }))
        if full.ok then full.coarseWrong = true end
        return full
      end
      return { ok = false, reason = "unreachable", coarse = true, ms = r.ms or 0, expansions = r.expansions or 0 }
    end
    if path then
      -- The tile graph says a walk exists, so the step limit grows with the distance when the caller names none: a 3700 yard walk that winds to 7000 yards needs
      -- about 180000 steps in each of its stages, more than the flat default. (A goal the graph says is cut off keeps the default: refusing it must stay cheap.)
      if not opts.limit then
        local want = floor(LIMIT_PER_YD * sqrt((from.x - to.x) ^ 2 + (from.y - to.y) ^ 2))
        if want > Search.defaults.limit then opts = copyOpts(opts, { limit = want }) end
      end
      local plan = GN.Gates and GN.Gates.Has(map) and GN.Gates.Plan(map, from, to)
      -- far apart, or near but a long way round on foot (the way out of Ironforge): the precomputed shortcuts answer
      local straight2 = (from.x - to.x) ^ 2 + (from.y - to.y) ^ 2
      local around = plan and plan.length -- the shortcut table's way round (real searches), not the tile chain
      local useGates = plan and (straight2 > Search.GATES_YD ^ 2 or (around and around > Search.GATES_YD and around > 2.2 * sqrt(straight2)))
      -- beyond about 3500 yd the exact search costs 100k+ expansions (seconds): answer from the precomputed table (near-shortest, up to ~30% longer)
      if plan and not opts.noGates and useGates then
        local r = GN.Gates.Route(map, from, to, opts)
        if r then return r end
      end
      -- the tile chain (patch graph) is exact about what is walkable; the gate plan only guides the very long routes
      local climbing
      for _, ring in ipairs(useGates and { 0, 1, 2 } or { 1, 3 }) do
        local allow = useGates and GN.Gates.Corridor(plan, ring) or C.Corridor(path, ring)
        local r = findImpl(map, from, to, copyOpts(opts, { allow = allow }))
        if r.ok and r.climbed and not useGates then
          -- a corridor route over many cliff faces (Searing Gorge to Ironforge): the corridor was drawn along that climb, so the walk round it is not in it.
          -- Keep it, and let a search with no corridor say whether a way round exists.
          r.ring = ring; climbing = r
          break
        end
        if r.ok or r.reason ~= "limit" and r.reason ~= "unreachable" then r.ring = ring; return r end
      end
      if climbing then
        -- only the way round is searched: the climbing route is already in hand (running the whole pipeline again repeated it)
        -- The way round has no corridor to keep it in, and when there is none it only stops at its limit: 450000 steps from Ironforge to Dun Morogh
        -- (116 tiles decoded, 1.1 GB of Lua memory, a freeze in game) with no answer. It gets twice the steps the climbing search needed.
        local o = solve({ steepUp = false, limit = min(3 * (opts.limit or Search.defaults.limit), max(40000, 2 * (climbing.expansions or 0))), ceil = ceilFor(climbing.length) })
        if o.ok and not o.partial and o.length <= climbing.length * CLIMB_GAIN then return o end -- (a way round that stops short is not an answer)
        return climbing
      end
    end
  end
  -- The way that does not climb comes first. A climbing route is never shorter than the straight line, so a down-only route no longer than CLIMB_GAIN times
  -- that line is accepted without asking the climbing search at all (it could only agree). The step budget is sized to the distance: a mountain whose
  -- way round is far longer ends the attempt early and the climbing search below decides.
  local sx, sy = (from.x or 0) - (to.x or 0), (from.y or 0) - (to.y or 0)
  local straight = sqrt(sx * sx + sy * sy)
  local firstLimit = floor(min(opts.limit or Search.defaults.limit, 6000 + 15 * straight))
  local first = solve({ steepUp = false, limit = firstLimit })
  if first.ok and not first.partial and first.length <= CLIMB_GAIN * max(0, straight - 30) then return first end -- (a route that stops short is not an answer)
  -- The climbing search runs once, without the ban loop: its length is all the comparison below needs. Only a climbing route that is kept is made valid.
  local c = findOnce(map, from, to, copyOpts(opts, { steepUp = STEEP_UP, defer = true }))
  if not c.ok then return c end -- the down-only search covers less ground than the climbing one: it cannot find what that did not
  if (c.climbs or 0) == 0 then return c end
  -- a route that climbs more than a few steep faces is a mountain crossing: the walk round it may be several times longer, so it gets a larger search before the
  -- climb is believed (Searing Gorge to Ironforge climbed 23 cliff faces to save 2000 yards)
  local oLimit = min(opts.limit or Search.defaults.limit, 2 * (c.expansions or 0) + 5000)
  -- (a mountain: more than four faces and a real height in all; eight short ramps that rise 28 yd together are not)
  local rise = 0
  for _, run in ipairs(c.climbRuns or {}) do rise = rise + run.rise end
  if (c.climbs or 0) > 4 and rise > 60 then oLimit = max(oLimit, 3 * (opts.limit or Search.defaults.limit)) end
  local o = solve({ steepUp = false, limit = oLimit, ceil = ceilFor(c.length) })
  if o.ok and not o.partial and o.length <= c.length * CLIMB_GAIN then return o end -- (a way round that stops short is not an answer: the climbing route reaches the goal)
  -- the climbing route stands: take the hillsides out of it (the first search had none banned)
  local bad = false
  for _, run in ipairs(c.climbRuns or {}) do if run.rise > steepMax(opts) then bad = true break end end
  if bad then
    local c2 = solve({ steepUp = STEEP_UP }, c)
    if c2.ok then c = c2 end
  end
  c.climbed = true
  return c
end

-- Numbers a caller passes in opts are kept inside a range the search can honour: NaN and infinity are dropped (the default applies; NaN never counts down
-- to its end), a size beyond the range is pulled to its edge (a snap of 1e9 yd would read every tile of the map).
local BOUNDS = { limit = { 1, 2000000 }, maxMs = { 1, 600000 }, inset = { 0, 50 }, snap = { 0, 200 }, hweight = { 0.1, 10 } }
function Search.SaneOpts(opts)
  local out
  for _, k in ipairs({ "limit", "maxMs", "inset", "snap", "swim", "hweight", "deadline", "comfort" }) do
    local v = opts[k]
    if v ~= nil then
      local fix = v
      local b = BOUNDS[k]
      if not GN.Finite(v) then fix = nil elseif b then fix = v < b[1] and b[1] or (v > b[2] and b[2] or v) end
      if fix ~= v then out = out or copyOpts(opts, {}); out[k] = fix end
    end
  end
  return out or opts
end

-- Search.midEdge / opts.midEdge: the search puts the cost point of a shared edge in its middle instead of where the line to the goal crosses it. The two rules
-- choose different corridors: the line rule leans toward few large polygons (a road, an open slope) and can miss a straight walk over small ones (Azurelode
-- Mine to Southshore: 745 yd against 718), the middle rule zigzags in large polygons (up to 11% longer on other routes). Each is better on some routes, so a
-- search that is cheap (SECOND_STEPS, SECOND_YD) is run with both and the route that costs less stands. Costs are measured on the finished line, the same way for both.
Search.SECOND_STEPS = 12000 -- search steps in all stages of the first search (within this, a second opinion is cheap)
Search.SECOND_YD = 1500 -- and a route no further than this in a straight line (longer ones come from the precomputed shortcuts or cost seconds a search)

-- What a finished line costs: its length (3D uphill), times the road premium, hard-ground/uphill comfort (or swim) factor, sampled every few yards.
function Search.PathCost(map, points, opts)
  if not points or #points < 2 then return nil end
  opts = opts or {}
  local def = Search.defaults
  local style = STYLES[Search.StyleName(opts.style)]
  local detour = style.detour or (GN.Roads and GN.Roads.DETOUR) or 0
  local hardCost = opts.comfort or style.hard
  local uphillGain = opts.comfort == 1 and 0 or (style.uphill or 0)
  local swim = opts.swim or def.swim
  local cities = not opts.swim and CITY_WATER[map]
  local Roads = GN.Roads
  local Hazards = GN.Hazards
  local hz = Hazards and Hazards.For(map, points[1], points[#points], opts)
  local risk = Hazards and Hazards.liveCosts[opts.live]
  local roadOn = Roads and opts.roads ~= false and detour > 0 and Roads.Has(map)
  local total, samples = 0, 0
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if a.kind == "drop" and b.kind == "land" then
      if GN.GoodNumber(a.liftSecs) then total = total + RUN * a.liftSecs end -- a lift ride costs its expected time, as in the search
    else
      local dx, dy = b.x - a.x, b.y - a.y
      local dz = (GN.GoodNumber(a.z) and GN.GoodNumber(b.z)) and (b.z - a.z) or 0
      local len = sqrt(dx * dx + dy * dy)
      local n = max(1, floor(len / 6))
      local seg = len / n
      local segDz = dz / n
      local segLen = (not a.wet and dz > 0.05) and sqrt(seg * seg + segDz * segDz) or seg
      local slopePen = 1
      if not a.wet and dz > 0.05 and len > 0.05 then
        local slope = dz / len
        if dz > 1.0 and slope > MAX_CLIMB_SLOPE then
          slopePen = UNFLAGGED_STEEP_PEN
        elseif uphillGain > 0 and slope > UPHILL_SLOPE then
          slopePen = 1 + (slope - UPHILL_SLOPE) * uphillGain
        end
      end
      for k = 1, n do
        samples = samples + 1
        if samples % 16 == 0 then GN.Slice() end
        local u = (k - 0.5) / n
        local x, y, z = a.x + dx * u, a.y + dy * u, a.z + dz * u
        local f = 1
        if a.wet then f = (cities and cityWater(cities, x, y)) and CITY_SWIM or swim
        else
          local best, bd
          for _, c in ipairs(Mesh.Candidates(map, x, y, nil, 0.05)) do
            local d = abs((c.z or z) - z)
            if not bd or d < bd then best, bd = c, d end
          end
          if best then
            local t, p = Mesh.Of(map, best.gid)
            if t then
              if Mesh.Steep(t, p) and dz > 0.05 then f = hardCost * STEEP_UP
              elseif Mesh.Hard(t, p) then f = hardCost end
            end
          end
          f = f * slopePen
          if roadOn then f = f * Roads.Factor(map, x, y, detour) end
        end
        if risk then f = f * risk(x, y) end
        if hz then
          local r, c = Mesh.TileOf(x, y)
          f = f * Hazards.Factor(hz, r * 64 + c, x, y)
        end
        total = total + segLen * f
      end
    end
  end
  return total
end

-- The public search: the route it returns is finished (smoothed and water-sampled); the searches it compared on the way were not.
-- Whether a route climbs across a steep polygon that itself rises more than a step (STEEP_SAFE): sampled every 2 yd along its segments,
-- each sample on the polygon nearest the line's height. Downhill slides and drops are not climb risks. Returns true or false.
function Search.SteepRisk(map, points)
  if type(points) ~= "table" then return false end
  local samples = 0
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if type(a) ~= "table" or type(b) ~= "table" or not (GN.GoodXY(a.x, a.y) and GN.GoodXY(b.x, b.y)) then return false end
    if not (a.kind == "drop" and b.kind == "land") then
      local hasZ = GN.GoodNumber(a.z) and GN.GoodNumber(b.z)
      local dx, dy = b.x - a.x, b.y - a.y
      local d = sqrt(dx * dx + dy * dy)
      local n = max(1, floor(d / 2))
      local prevZ
      for k = 0, n do
        samples = samples + 1
        if samples % 16 == 0 then GN.Slice() end
        local f = k / n
        local x, y = a.x + dx * f, a.y + dy * f
        local z = hasZ and a.z + (b.z - a.z) * f or nil
        local best, bd = nil, huge
        for _, c in ipairs(Mesh.Candidates(map, x, y, nil, 1.5) or {}) do
          local dz = z and abs(c.z - z) or 0
          if dz < bd then best, bd = c, dz end
        end
        if best and (not z or bd <= 3) then
          local climbing = (not hasZ) or (k == 0 and b.z > a.z + 0.05) or (k > 0 and prevZ ~= nil and best.z > prevZ + 0.05)
          if hasZ then prevZ = best.z end
          if climbing then
            local t, p = Mesh.Of(map, best.gid)
            if t and Mesh.Steep(t, p) then
              local pl = Mesh.Plane(t, p)
              if pl[7] - pl[6] > STEEP_SAFE then return true end
            end
          end
        elseif z then
          prevZ = z
        end
      end
    end
  end
  return false
end

function Search.Find(map, from, to, opts)
  if (opts ~= nil and type(opts) ~= "table") or type(from) ~= "table" or type(to) ~= "table" or type(from.x) ~= "number" or type(from.y) ~= "number"
    or type(to.x) ~= "number" or type(to.y) ~= "number" then
    return { ok = false, reason = "bad_args" }
  end
  if not GN.GoodXY(from.x, from.y) then return { ok = false, reason = "start_off_mesh" } end
  if not GN.GoodXY(to.x, to.y) then return { ok = false, reason = "goal_off_mesh" } end
  if opts then opts = Search.SaneOpts(opts) end
  local tally = { n = 0 }
  -- the call's hold (see Search.HOLD_TILES): a search started inside another call (the legs of a precomputed route) shares that call's hold and leaves releasing it to that call
  local hold = opts and holds[opts.hold] and opts.hold
  local ownHold = not hold
  if ownHold then hold = { keys = {}, n = 0 }; holds[hold] = true end
  opts = copyOpts(opts or {}, { stepCount = tally, hold = hold })
  local r = findImpl(map, from, to, opts)
  -- Fast corridor pre-check before the 2-yard SteepRisk geometry scan: since outside-corridor smoothing forbids steep polygons, a route whose
  -- corridor contains zero steep polygons cannot have a steep climb risk.
  local mayHaveSteep = true
  if r.ok and r.corridor and #r.corridor > 0 then
    mayHaveSteep = false
    for i = 1, #r.corridor do
      local tc, pc = Mesh.Of(map, r.corridor[i])
      if tc and tc.pa[pc] % 8 >= 4 then mayHaveSteep = true break end
    end
  end
  local rescuedClimb = false
  if r.ok and not r.partial and not opts.strictSteep and not opts.single and not opts.loose and not opts.allow and mayHaveSteep and Search.SteepRisk(map, r.points) then
    local rs = findImpl(map, from, to, copyOpts(opts, { strictSteep = true, steepUp = r.climbed and STEEP_UP or false, stepCount = false, limit = min(15000, max(8000, 2 * (r.expansions or 0))), maxMs = max(1500, min(4000, r.ms or 0)) }))
    local maxDetour = r.climbed and max((r.length or 0) * STEEP_DETOUR, (r.length or 0) + STEEP_DETOUR_YD) or (r.length or 0) * STEEP_DETOUR
    if rs.ok and not rs.partial and (r.length or 0) > 0 and rs.length <= maxDetour then
      if r.climbed then rescuedClimb = true end
      r = rs
    else
      r.steepRisk = true
    end
  end
  if r.ok and not r.partial and r.finish and type(opts.onDraft) == "function" and r.points and #r.points >= 2 then
    -- Progressive draft: hand the walkable funnel path to the caller immediately before chord smoothing and second-opinion search.
    local draftPts = {}
    for i = 1, #r.points do
      local p = r.points[i]
      draftPts[i] = { x = p.x, y = p.y, z = p.z, kind = p.kind, wet = false }
    end
    pcall(opts.onDraft, { ok = true, map = map, points = draftPts, length = r.length, length3d = r.length3d, provisional = true, draft = true })
  end
  if r.finish then r.finish() end
  -- A second opinion on a cheap search (see Search.SECOND_STEPS): skip when loose, when strictSteep already rescued an uphill cliff climb,
  -- or when the first route is already within 3% of straight line. Never let a climbing r2 overwrite a safe route with a SteepRisk cliff.
  local straight2 = (from.x - to.x) ^ 2 + (from.y - to.y) ^ 2
  if r.ok and not r.partial and not r.jump and not opts.loose and not rescuedClimb and tally.n <= Search.SECOND_STEPS and straight2 <= Search.SECOND_YD ^ 2 and not (opts.allow or opts.midEdge or opts.single)
    and (r.length or 0) > sqrt(straight2) * 1.03 then
    local o2 = copyOpts(opts, { midEdge = true, stepCount = false })
    local r2 = findImpl(map, from, to, o2)
    if r2.finish then r2.finish() end
    if r2.ok and not r2.partial and not r2.jump then
      local r2BadClimb = r2.climbed and not r.steepRisk and not opts.strictSteep and Search.SteepRisk(map, r2.points)
      if not r2BadClimb then
        local c1, c2 = Search.PathCost(map, r.points, opts), Search.PathCost(map, r2.points, opts)
        if c1 and c2 and c2 < c1 * 0.99 then r2.second = true; r2.secondGain = c1 - c2; r = r2 end
      end
    end
  end
  if r.jump then Search.AddJump(r, to) end
  if ownHold then
    for k in pairs(hold.keys) do Mesh.Unpin(k) end
    hold.keys, hold.n = {}, 0
  end
  return r
end

-- The last leg of a route to a goal in a small closed pit: a fall from the last point (the rim) onto the goal. The route's own end becomes the "drop" point and
-- the goal the "land" point, so the line is not drawn between them and the length counts only the walk. When the fall turns out too deep after the route was
-- smoothed, the route ends at the rim as a route to the nearest open ground does (partial yards short).
function Search.AddJump(r, to)
  local jump, pts = r.jump, r.points
  r.jump = nil
  local last = pts and pts[#pts]
  if not last then return end
  local dx, dy, dz = jump.x - last.x, jump.y - last.y, jump.z - last.z
  if -dz > JUMP_MAX_FALL + 1 or dz > 0 or dx * dx + dy * dy > (JUMP_MAX_RUN + 1) ^ 2 then
    r.partial = sqrt(dx * dx + dy * dy)
    return
  end
  last.kind = "drop"
  pts[#pts + 1] = { x = jump.x, y = jump.y, z = jump.z, kind = "land" }
  r.length3d = (r.length3d or r.length or 0) + sqrt(dx * dx + dy * dy + dz * dz)
  r.jumped = -dz
end
