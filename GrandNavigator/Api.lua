-- Grand Navigator public API for other addons (GrandNavigator.API, version 1). Everything is in the game's world frame: map = the
-- continent/instance id (0 Eastern Kingdoms), x north, y west, yards. Nothing here changes the player's state.
--
--   API.HasData(map)                      whether the mesh for this map is installed
--   API.Covers(map, x, y)                 whether a mesh tile exists at that point
--   API.Player()                          { map, x, y, known, layers, z, how, hyp = { {gid, z}, ... } } from Floor (nil off the mesh)
--   API.Where(map, x, y, z)               layers under a point: { { z, gids }, ... } lowest first (z picks the nearest layer only)
--   API.Route(from, to, opts, callback)   plans over several frames; callback(result). from/to = { map, x, y, z? }; from may be nil
--                                         (the player). opts: toZ, fromZ, inset, swim, cliffs, drops, noWater, audit (default true), log (default true),
--                                         limit, maxMs, steepUp, nearest (route to the closest reachable point; result.partial = yards short), roads (false = ignore roads)
--   API.RouteSync(from, to, opts)         the same, blocking (a hitch while tiles decode); returns result
--   API.Track(id, to, opts) / API.Untrack(id) / API.Aim(id)   a route kept up to date as the player moves (re-planned when off it)
-- A result: { ok, reason?, points = { {x, y, z, kind}, ... }, length, length3d, cost, corridor, fromLayers, toLayers, audit, ... }.
-- kind: nil corner, "drop" a fall starts, "land" it ends. Every point lies on the mesh (result.audit proves it sample by sample).

local GN = GrandNavigator
local API = {}
GN.API = API
GrandNavigatorAPI = API
API.version = GN.API_VERSION
local sqrt, floor, abs, huge = math.sqrt, math.floor, math.abs, math.huge

function API.HasData(map) return GN.Mesh.Has(map) end
function API.Covers(map, x, y)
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
    for i, p in ipairs(res.points) do pts[i] = { r1(p.x), r1(p.y), r1(p.z), p.kind, wet = p.wet } end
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
  local perf = GN.perf or {}
  GN.perf = perf
  perf[#perf + 1] = { at = date and date("%H:%M:%S") or "?", ok = res.ok, reason = res.reason, ms = res.ms and math.floor(res.ms) or 0, exp = res.expansions, tiles = res.tiles,
    dist = math.floor(sqrt((f.x - t.x) ^ 2 + (f.y - t.y) ^ 2)), len = res.length and math.floor(res.length), limit = o.limit, hw = o.hweight, climbed = res.climbed, stitched = res.stitched, cliffs = o.cliffs and true or nil, memKB = math.floor(collectgarbage("count") - memBefore) }
  while #perf > 30 do table.remove(perf, 1) end
  res.map, res.floorKnown, res.floorGuess = map, floorKnown, floorGuess
  res.fromPt, res.toPt = f, t
  if res.ok and opts.audit ~= false then res.audit = GN.Audit.Path(map, res.points, 1) end
  if opts.log ~= false then logResult(from, to, opts, res) end
  return res
end

local function resolveFrom(from)
  if from then return from end
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  return { map = map, x = x, y = y, player = true }
end

function API.Route(from, to, opts, callback)
  from = resolveFrom(from)
  if not from then if callback then callback({ ok = false, reason = "no_position" }) end return end
  return GN.Run(function() return plan(from, to, opts) end, function(ok, res)
    if not ok then res = { ok = false, reason = "error", error = tostring(res) } end
    if callback then callback(res) end
  end)
end

function API.RouteSync(from, to, opts)
  from = resolveFrom(from)
  if not from then return { ok = false, reason = "no_position" } end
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
  tracked[id] = { id = id, to = to, opts = opts or {}, planned = -huge, next = 2 }
  GN.Floor.want = true
  return tracked[id]
end
function API.Untrack(id) tracked[id] = nil end

-- East/north offset, distance and bearing to the tracked route's next vertex, plus the distance left along it.
function API.Aim(id)
  local r = tracked[id]
  if not (r and r.result and r.result.ok) then return nil end
  local map, px, py = GN.PlayerWorld()
  if map ~= r.result.map then return nil end
  local pts = r.result.points
  local nextI, left, off = progress(pts, math.max(1, r.next - 1), px, py)
  r.next = nextI
  local p = pts[nextI]
  if not p then return nil end
  local east, north = GN.Vec(p.x - px, p.y - py)
  return { east = east, north = north, dist = sqrt(east * east + north * north), left = left, off = off, index = nextI, point = p, floorKnown = r.result.floorKnown }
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
  f:SetScript("OnUpdate", function(_, dt) tick(dt) end)
end
