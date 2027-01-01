-- Grand Navigator public API for other addons (the global GrandNavigatorAPI, version 1, revision 5). Everything is in the game's world frame: map = the
-- continent/instance id (0 Eastern Kingdoms), x north, y west, yards. Nothing here changes the player's state.
--
--   GrandNavigatorAPI.HasData(map)                      whether the mesh for this map is installed
--   GrandNavigatorAPI.Covers(map, x, y)                 whether a mesh tile exists at that point
--   GrandNavigatorAPI.Player()                          { map, x, y, known, layers, z, how, hyp = { {gid, z}, ... } } from Floor (nil off the mesh)
--   GrandNavigatorAPI.Where(map, x, y, z)               layers under a point: { { z, gids }, ... } lowest first (z picks the nearest layer only)
--   GrandNavigatorAPI.Route(from, to, opts, callback)   plans over several frames; callback(result). from/to = { map, x, y, z? }; from may be nil
--                                         (the player). opts: toZ, fromZ, inset, swim, cliffs, drops, noWater, audit (default true), log (default true),
--                                         limit, maxMs, steepUp, nearest (route to the closest reachable point; result.partial = yards short), roads (false = ignore roads), style ("fastest" | "balanced": the route style; default the player's saved choice, balanced)
--   GrandNavigatorAPI.RouteSync(from, to, opts)         the same, blocking (a hitch while tiles decode); returns result
--   GrandNavigatorAPI.Track(id, to, opts) / GrandNavigatorAPI.Untrack(id) / GrandNavigatorAPI.Aim(id)   a route kept up to date as the player moves (re-planned when off it)
--   GrandNavigatorAPI.Trip(from, to, opts, callback)    a trip across maps: flights, boats, zeppelins, the tram, portals; callback({ ok, seconds, legs = { { kind, from, to, seconds, yards? } } })
--   GrandNavigatorAPI.CanWalk(from, to)                 true / false, reason: whether a chain of walkable tiles joins two points on one map (instant, advisory)
--   GrandNavigatorAPI.Current()                         the route Grand Navigator is following now: destination, state, the points still ahead, the whole planned line, the trip
--   GrandNavigatorAPI.Aim()                             direction, distance and the next point of that route (GrandNavigatorAPI.Aim(id) is for a route of your own, see GrandNavigatorAPI.Track)
--   GrandNavigatorAPI.Go(to) / GrandNavigatorAPI.Stop()               start / stop Grand Navigator's own route to { map, x, y, z?, title?, label?, arrive?, npcId?, npcName? }
--   GrandNavigatorAPI.On(event, fn) / GrandNavigatorAPI.Off(handle)   "route" (a route was planned: snapshot), "destination" (set: table, cleared: nil), "arrived"
--   GrandNavigatorAPI.ToWorld(uiMapID, u, v) / GrandNavigatorAPI.ToMap(map, x, y, uiMapID)   the client's map coordinates (0..1) to world yards and back
--   GrandNavigatorAPI.Cancel(job)                       abandons a search started by GrandNavigatorAPI.Route or GrandNavigatorAPI.Trip (pass what it returned)
--   GrandNavigatorAPI.SetArrowColor(kind, r, g, b)      recolours Grand Navigator's arrow: kind "route" (following the line) or "direct" (no line yet, straight at the goal).
--                                         r, g, b are 0..1; { r, g, b } works too; nil clears. Returns true, or false and "bad_kind" | "bad_args". Not saved: set it again at login.
--   GrandNavigatorAPI.GetArrowColor(kind)               r, g, b now in use
--   GrandNavigatorAPI.ResetArrowColors()                back to the defaults for both kinds
--   GrandNavigatorAPI.Restricted()                      true, "combat" | "instance" while the client hides the player from addons (nothing is planned then)
-- A result: { ok, reason?, points = { {x, y, z, kind}, ... }, length, length3d, cost, corridor, fromLayers, toLayers, audit, ... }.
-- kind: nil corner, "drop" a fall starts or a lift is boarded, "land" it ends (a lift ride names the lift in .lift on both points and the expected seconds in .liftSecs on the drop). Every point lies on the mesh (result.audit proves it sample by sample).

local GN = GrandNavigator
local API = {}
GN.API = API
GrandNavigatorAPI = API
API.version = GN.API_VERSION
API.revision = 5 -- additions within version 1: Trip, CanWalk, Current, Go, Stop, On, Off, ToWorld, ToMap, Restricted; Aim() without an id (revision 2); SetArrowColor, GetArrowColor, ResetArrowColors (revision 3); OverlayRoutes, OverlayLook, BeaconTarget (revision 4); optional Go metadata title/label/arrive/npcId/npcName (revision 5)
local sqrt, floor, abs, huge = math.sqrt, math.floor, math.abs, math.huge

function API.HasData(map) return GN.Mesh.Has(map) end
function API.Covers(map, x, y)
  if not (type(map) == "number" and GN.GoodXY(x, y)) then return false end
  local r, c = GN.Mesh.TileOf(x, y)
  return GN.Mesh.HasTile(map, r, c)
end

function API.Player()
  local s = GN.Floor.state
  if not s.map or s.off then return nil end
  return { map = s.map, x = s.x, y = s.y, known = s.known, layers = s.layers, z = s.z, how = s.how, hyp = s.hyp }
end

function API.Where(map, x, y, z)
  local out = {}
  if not (type(map) == "number" and GN.GoodXY(x, y)) then return out end
  for _, layer in ipairs(GN.Mesh.Layers(GN.Mesh.Candidates(map, x, y, z, 0))) do
    local gids = {}
    for _, c in ipairs(layer.cands) do gids[#gids + 1] = c.gid end
    out[#out + 1] = { z = layer.z, gids = gids }
  end
  return out
end

local function r1(v) return floor(v * 10 + 0.5) / 10 end

-- Compact record of a result for the saved audit log.
local function logResult(from, to, opts, res)
  GN.Mark("log")
  local rec = {
    from = { x = r1(from.x), y = r1(from.y), z = from.z and r1(from.z) }, to = { x = r1(to.x), y = r1(to.y), z = to.z and r1(to.z) },
    map = from.map, ok = res.ok, reason = res.reason, ms = res.ms and floor(res.ms * 10) / 10, opts = opts,
  }
  if res.ok then
    rec.length, rec.length3d, rec.cost = r1(res.length), r1(res.length3d), r1(res.cost)
    rec.fromLayers, rec.toLayers, rec.expansions, rec.tiles, rec.memKB = res.fromLayers, res.toLayers, res.expansions, res.tiles, floor(res.memKB or 0)
    rec.snapFrom, rec.snapTo = r1(res.snapFrom or 0), r1(res.snapTo or 0)
    rec.stitched = res.stitched
    rec.floorKnown = res.floorKnown
    local pts = {}
    for i, p in ipairs(res.points) do
      pts[i] = { r1(p.x), r1(p.y), r1(p.z), p.kind, wet = p.wet }
      if i % 256 == 0 then GN.Slice() end -- a long route's record is thousands of small tables: give the frame back while building it
    end
    rec.points = pts
    rec.corridor = #res.corridor
    if res.audit then
      local a = res.audit
      rec.audit = { samples = a.samples, off = a.off, offPct = floor(a.offPct * 10) / 10, longestOff = a.longestOff, cornerGap = r1(a.cornerGap), first = a.first }
    end
  end
  GN.Log("route", rec)
end

local function plan(from, to, opts)
  opts = opts or {}
  local map = from.map
  local o = {}
  for k, v in pairs(opts) do o[k] = v end
  local f, t = { x = from.x, y = from.y, z = from.z or opts.fromZ }, { x = to.x, y = to.y, z = to.z or opts.toZ }
  local floorKnown, floorGuess
  if from.player and not f.z then
    -- bring the floor estimate to where the player stands now (it may be minutes old); a polygon directly under the player wins
    GN.Floor.Update(map, from.x, from.y)
    local s = GN.Floor.state
    if s.map == map and s.x and sqrt((s.x - from.x) ^ 2 + (s.y - from.y) ^ 2) < 30 and #s.hyp > 0 then
      o.fromPolys, floorKnown = GN.Floor.Polys()
      if not floorKnown then
        -- several layers and nothing to tell them apart: start from the highest real surface, not whichever gives the shortest route
        local pref, pz = GN.Floor.Prefer()
        if pref then o.fromPolys, floorGuess = pref, pz end
      end
    end
  end
  if not o.limit then
    -- a reachable goal needs about one step per yard of detour; a goal the mesh cannot join would otherwise run to the 250000 cap
    local d = sqrt((f.x - t.x) ^ 2 + (f.y - t.y) ^ 2)
    o.limit = math.min(300000, math.floor(15000 + 100 * d)) -- routes seen in game and offline used up to about 90 steps per yard
  end
  -- Search.Find uses heuristic weight 1 unless road preference is on (Roads.HW). A larger weight found some long open routes sooner but sent others
  -- into dead-end valleys: Elwynn to the Redridge hills took 265000 steps at 1.27 and 86000 at 1.0, Morgan's Vigil to Thorium Point 957000 at 1.6 and 85000 at 1.0.
  local memBefore = collectgarbage("count")
  local res = GN.Search.Find(map, f, t, o)
  GN.Mesh.Trim()
  local perf = GN.perf or {}
  GN.perf = perf
  perf[#perf + 1] = { at = date and date("%H:%M:%S") or "?", ok = res.ok, reason = res.reason, ms = res.ms and math.floor(res.ms) or 0, exp = res.expansions, tiles = res.tiles,
    dist = math.floor(sqrt((f.x - t.x) ^ 2 + (f.y - t.y) ^ 2)), len = res.length and math.floor(res.length), limit = o.limit, hw = o.hweight, climbed = res.climbed, stitched = res.stitched, cliffs = o.cliffs and true or nil, memKB = math.floor(collectgarbage("count") - memBefore) }
  while #perf > 30 do table.remove(perf, 1) end
  GN.perfTotal = (GN.perfTotal or 0) + 1 -- #perf stops moving once the list is full; the tests count searches with this
  res.map, res.floorKnown, res.floorGuess = map, floorKnown, floorGuess
  res.fromPt, res.toPt = f, t
  if res.ok and opts.audit ~= false and not res.audit then res.audit = GN.Audit.Path(map, res.points, 1) end
  if opts.log ~= false then logResult(from, to, opts, res) end
  return res
end

local function resolveFrom(from)
  if from then return from end
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  return { map = map, x = x, y = y, player = true }
end

-- A point must be { map, x, y } with numbers; a route stays on one map (a trip, API.Trip, crosses maps).
local function badPoints(from, to, opts)
  if type(from) ~= "table" or type(to) ~= "table" or not GN.GoodXY(from.x, from.y) or not GN.GoodXY(to.x, to.y) then return "bad_args" end
  if opts ~= nil and type(opts) ~= "table" then return "bad_args" end
  if type(from.map) ~= "number" or type(to.map) ~= "number" then return "bad_args" end -- a missing map on `to` was filled in from `from` by the caller
  if from.map and to.map and from.map ~= to.map then return "other_map" end
  return nil
end

function API.Route(from, to, opts, callback)
  from = resolveFrom(from)
  if not from then if callback then callback({ ok = false, reason = "no_position" }) end return end
  if type(callback) ~= "function" then callback = nil end
  to = type(to) == "table" and { map = to.map or (type(from) == "table" and from.map), x = to.x, y = to.y, z = to.z } or nil
  local bad = badPoints(from, to, opts)
  if bad then if callback then callback({ ok = false, reason = bad }) end return end
  return GN.Run(function() return plan(from, to, opts) end, function(ok, res)
    if not ok then res = { ok = false, reason = "error", error = tostring(res) } end
    if callback then callback(res) end
  end)
end

function API.RouteSync(from, to, opts)
  from = resolveFrom(from)
  if not from then return { ok = false, reason = "no_position" } end
  to = type(to) == "table" and { map = to.map or (type(from) == "table" and from.map), x = to.x, y = to.y, z = to.z } or nil
  local bad = badPoints(from, to, opts)
  if bad then return { ok = false, reason = bad } end
  return GN.RunSync(plan, from, to, opts)
end

-- Tracked routes ---------------------------------------------------------------------------------------------------------
local tracked = {}
API.REPLAN_OFF = 14   -- yards from the route that cut it and plan again
API.REPLAN_EVERY = 2.5 -- seconds between plans of one route

-- Index of the next vertex ahead of (px, py) on a result's points, the distance left along the route, and how far off it you are.
local function progress(points, from, px, py)
  local bestI, bestD, bestT = from, huge, 0
  for i = from, #points - 1 do
    local a, b = points[i], points[i + 1]
    if not (a.kind == "drop" and b.kind == "land") then
      local dx, dy = b.x - a.x, b.y - a.y
      local l2 = dx * dx + dy * dy
      local t = l2 > 0 and ((px - a.x) * dx + (py - a.y) * dy) / l2 or 0
      if t < 0 then t = 0 elseif t > 1 then t = 1 end
      local d = sqrt((a.x + dx * t - px) ^ 2 + (a.y + dy * t - py) ^ 2)
      if d < bestD then bestI, bestD, bestT = i, d, t end
    end
    if i - from > 12 and bestD < 4 then break end
  end
  local left = 0
  local a, b = points[bestI], points[bestI + 1]
  if a and b then left = sqrt((b.x - px) ^ 2 + (b.y - py) ^ 2) end
  for i = bestI + 1, #points - 1 do
    local p, q = points[i], points[i + 1]
    if not (p.kind == "drop" and q.kind == "land") then left = left + sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2) end
  end
  return bestI + 1, left, bestD
end

function API.Track(id, to, opts)
  if id == nil or (type(id) == "number" and not GN.Finite(id)) then return nil, "bad_args" end -- (a NaN key raises; x ~= x cannot be trusted in the client)
  if type(to) ~= "table" or not GN.GoodXY(to.x, to.y) or (opts ~= nil and type(opts) ~= "table") then return nil, "bad_args" end
  tracked[id] = { id = id, to = to, opts = opts or {}, planned = -huge, next = 2 }
  GN.Floor.want = true
  return tracked[id]
end
function API.Untrack(id) if id ~= nil and (type(id) ~= "number" or GN.Finite(id)) then tracked[id] = nil end end

-- East/north offset, distance and bearing to the tracked route's next vertex, plus the distance left along it.
-- With no id, returns the steered aim along Grand Navigator's own active route (matching Grand Navigator's arrow).
function API.Aim(id)
  local r, result
  if id == nil then
    result = GN.lastRoute
    if not (GN.Nav and GN.Nav.dest and result and result.ok and result.points) then return nil end
    local map, px, py = GN.PlayerWorld()
    if not map or map ~= result.map then return nil end
    if GN.Nav.Steer and (result.base or result.points) then
      local fz = GN.Floor and GN.Floor.state and GN.Floor.state.known and GN.Floor.state.z or nil
      local tx, ty, left, off, bi = GN.Nav.Steer(result, px, py, fz)
      if tx and ty then
        local east, north = GN.Vec(tx - px, ty - py)
        local base = result.base or result.points
        local idx = bi and math.min(#base, bi + 1) or 2
        local pt = base[idx]
        return {
          east = east, north = north, dist = sqrt(east * east + north * north),
          left = left, off = off, index = idx,
          point = { x = tx, y = ty, z = pt and pt.z or 0 },
          floorKnown = result.floorKnown, steered = true,
        }
      end
    end
    r = { next = 2 }
  else
    r = tracked[id]
    if not (r and r.result and r.result.ok) then return nil end
    result = r.result
  end
  local map, px, py = GN.PlayerWorld()
  if not map or map ~= result.map then return nil end
  local pts = result.points
  local nextI, left, off = progress(pts, math.max(1, r.next - 1), px, py)
  r.next = nextI
  local p = pts[nextI]
  if not p then return nil end
  local east, north = GN.Vec(p.x - px, p.y - py)
  return { east = east, north = north, dist = sqrt(east * east + north * north), left = left, off = off, index = nextI, point = p, floorKnown = result.floorKnown }
end

-- Grand Navigator's own route ---------------------------------------------------------------------------------------------
local function copyPoints(list)
  if not list then return nil end
  local out = {}
  for i, p in ipairs(list) do out[i] = { x = p.x, y = p.y, z = p.z, kind = p.kind, wet = p.wet or nil } end
  return out
end

-- A copy of what Grand Navigator is doing, safe to keep; nil when it has no destination. Fields:
--   destination  { map, x, y, z, src }   src: "pin", "go", "api", "trip"
--   state        "planning" | "following" | "failed" | "waiting" (set down first: carried by a boat or flight) | "paused" (combat or instance)
--   points       the line still ahead, as drawn: the first point is where the player was when it was last redrawn (every yard or so), then the corners
--   full         the line as it was planned, from where the player started; the route's score is measured against it
--   left         yards along points; score 0..100 (100 = on the line); map the route's map; partial yards short of the goal when it ends at the closest reachable spot
--   trip         while a trip is followed: { index, count, text, seconds = seconds left in the trip, leg = the current leg as API.Trip gives it }
function API.Current()
  local Nav = GN.Nav
  local d = Nav and Nav.dest
  if not d then return nil end
  local out = { destination = { map = d.map, x = d.x, y = d.y, z = d.z, src = d.src, title = d.title, arrive = d.arrive, npcId = d.npcId, npcName = d.npcName } }
  local restricted, why = GN.Restricted()
  local r = GN.lastRoute
  if r and r.ok and r.points then
    out.map, out.left, out.partial, out.score = r.map, r.length, r.partial, Nav.score
    out.points, out.full = copyPoints(r.points), copyPoints(r.base or r.points)
  end
  if restricted then out.state, out.why = "paused", why
  elseif Nav.IsCarried and Nav.IsCarried() then out.state = "waiting"
  elseif Nav.Planning and Nav.Planning() then out.state = "planning"
  elseif d.failed then out.state, out.reason = "failed", d.reason
  elseif out.points then out.state = "following"
  else out.state = "planning" end
  local TR = GN.Transport
  local f = TR and TR.Following and TR.Following()
  if f and f.legs then
    local left = 0
    for q = math.max(1, f.i or 1), #f.legs do left = left + (f.legs[q].seconds or 0) end
    out.trip = { index = f.i, count = #f.legs, text = f.text, seconds = left, leg = TR.CleanLeg and f.legs[f.i] and TR.CleanLeg(f.legs[f.i]) or nil }
  end
  return out
end

-- Starts Grand Navigator's own route to { map, x, y, z?, title?, label?, arrive?, npcId?, npcName? }.
function API.Go(to)
  if type(to) ~= "table" or type(to.map) ~= "number" or not GN.GoodXY(to.x, to.y) then return false, "bad_args" end
  local restricted, why = GN.Restricted()
  if restricted then return false, why end
  if not GN.Nav then return false, "no_nav" end
  if not API.HasData(to.map) then return false, "no_data" end
  local meta
  local title = type(to.title) == "string" and to.title or (type(to.label) == "string" and to.label or nil)
  local npcId = type(to.npcId) == "number" and GN.Finite(to.npcId) and to.npcId > 0 and floor(to.npcId) == to.npcId and to.npcId or nil
  local npcName = type(to.npcName) == "string" and to.npcName or nil
  local arrive = type(to.arrive) == "number" and GN.Finite(to.arrive) and to.arrive or nil
  if not arrive and (npcId or npcName) then
    arrive = GN.Services and GN.Services.ARRIVE or 10
  end
  if title or arrive or npcId or npcName then
    meta = { title = title, arrive = arrive, npcId = npcId, npcName = npcName }
  end
  GN.Nav.GoTo(to.map, to.x, to.y, to.z, "api", meta)
  return true
end

function API.Stop()
  if GN.Nav and GN.Nav.dest then GN.Nav.Stop() return true end
  return false
end

function API.Restricted() return GN.Restricted() end

-- Arrow colours ------------------------------------------------------------------------------------------------------------
-- The route arrow and the straight-at-goal arrow (tools/Arrow.lua). The colour is kept in memory only.
function API.SetArrowColor(kind, r, g, b)
  if not GN.Arrow then return false, "no_arrow" end
  return GN.Arrow.SetColor(kind, r, g, b)
end
function API.GetArrowColor(kind)
  if not GN.Arrow then return nil end
  return GN.Arrow.Color(kind) -- r, g, b; nil for an unknown kind
end
function API.ResetArrowColors()
  if GN.Arrow then GN.Arrow.SetColor("route", nil); GN.Arrow.SetColor("direct", nil) end
end

-- Abandons a search started with API.Route or API.Trip (pass what they returned); its callback never runs.
function API.Cancel(job) GN.Cancel(job) end

-- Events: "route" fires when a route has been planned (snapshot as API.Current), "destination" when one is set (table) or ends (nil), "arrived" at the goal.
local handlers = {}
function API.On(event, fn)
  if (event ~= "route" and event ~= "destination" and event ~= "arrived") or type(fn) ~= "function" then return nil end
  handlers[event] = handlers[event] or {}
  local h = { event = event, fn = fn }
  table.insert(handlers[event], h)
  return h
end
function API.Off(h)
  local list = type(h) == "table" and handlers[h.event]
  if not list then return false end
  for i, x in ipairs(list) do if x == h then table.remove(list, i) return true end end
  return false
end
function API.Fire(event, ...)
  local list = handlers[event]
  if not list then return end
  local copy = {}
  for i, h in ipairs(list) do copy[i] = h end
  for _, h in ipairs(copy) do
    local ok, err = pcall(h.fn, ...)
    if not ok and GN.Log then GN.Log("api", { event = "handler_error", name = event, error = tostring(err) }) end
  end
end

-- Whether a chain of walkable tiles joins two points of one map: true; or false and "disconnected" | "off_graph"; or nil and "no_data" | "not_ready".
-- It reads the tile graph used to rule out hopeless searches. A hint: true does not promise a route. A point whose tile is not decoded yet (nothing has needed
-- it since the data loaded) has only a guessed patch, and a walled-off city patch may be the one guessed, so a 'disconnected' that rests on a guess is
-- answered nil, "not_ready" (a route search or a short walk through the area decodes the tile) and false means the graph really has no chain.
function API.CanWalk(from, to)
  local bad = badPoints(from, to)
  if bad then return nil, bad end
  local map = from.map or to.map
  if not (map and GN.Coarse and GN.Coarse.Has(map)) then return nil, "no_data" end
  local path, why, exact = GN.Coarse.Path(map, from, to)
  if path then return true end
  if why == "disconnected" and not exact then return nil, "not_ready" end -- an end stands in a tile that is not decoded: the patch picked for it is a guess, and 'cut off' from a guess is no answer
  return false, why
end

-- The client's map coordinates (0..1 across a UI map) as world yards, and back. ToMap uses the player's current map when uiMapID is nil.
function API.ToWorld(uiMapID, u, v)
  if not (type(uiMapID) == "number" and GN.GoodNumber(u) and GN.GoodNumber(v)) then return nil end
  return GN.World(uiMapID, u, v)
end
function API.ToMap(map, x, y, uiMapID)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D and type(map) == "number" and GN.GoodXY(x, y) and (uiMapID == nil or type(uiMapID) == "number")) then return nil end
  uiMapID = uiMapID or (C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"))
  if not uiMapID then return nil end
  local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, map, CreateVector2D(x, y), uiMapID)
  if not (ok and pos) then return nil end
  local ok2, u, v = pcall(pos.GetXY, pos)
  if not (ok2 and type(u) == "number" and type(v) == "number") then return nil end
  return u, v, uiMapID
end

-- Active overlay routes for `map` (consumed by optional companions like GrandRadar): { { points = ..., color = ... }, ... }.
function API.OverlayRoutes(map)
  local out = {}
  local O = GN.Overlay
  if not (O and type(O.layers) == "table") then return out end
  for _, layer in pairs(O.layers) do
    if type(layer.points) == "table" and (map == nil or layer.map == nil or layer.map == map) then
      out[#out + 1] = { points = layer.points, color = layer.color }
    end
  end
  return out
end

-- Current route line style ("solid" | "dots" | "dashes").
function API.OverlayLook()
  local O = GN.Overlay
  return O and O.Look and O.Look() or "solid"
end

-- Active destination target for optional companions (GrandRadar / HUDs): { map, x, y, label } or nil.
function API.BeaconTarget()
  if GN.Beacon and GN.Beacon.On and not GN.Beacon.On() then return nil end
  local d = GN.Nav and GN.Nav.dest
  if type(d) == "table" and type(d.map) == "number" and GN.GoodXY(d.x, d.y) then
    return { map = d.map, x = d.x, y = d.y, label = d.label or d.title }
  end
  return nil
end

local elapsed = 0
local function tick(dt)
  elapsed = elapsed + dt
  if elapsed < 0.5 or not next(tracked) then return end
  elapsed = 0
  if GN.Restricted() then return end
  local map, px, py = GN.PlayerWorld()
  if not map then return end
  local now = GetTime()
  for id, r in pairs(tracked) do
    local stale = not r.result or not r.result.ok or r.result.map ~= map
    if not stale then
      local _, _, off = progress(r.result.points, math.max(1, r.next - 1), px, py)
      stale = off > API.REPLAN_OFF
    end
    if (stale or r.again) and not r.busy and now - r.planned >= API.REPLAN_EVERY then
      r.busy, r.planned, r.again = true, now, nil
      API.Route(nil, r.to, r.opts, function(res)
        r.busy = false
        r.result, r.next = res, 2
        if r.onRoute then r.onRoute(res) end
      end)
    end
  end
end
if CreateFrame then
  local f = CreateFrame("Frame")
  f:SetScript("OnUpdate", GN.Timed("api tracker", function(_, dt) tick(dt) end))
end
