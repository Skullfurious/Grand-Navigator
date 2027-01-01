-- Grand Navigator trip planner: walking legs joined by flight paths, boats, zeppelins, the tram and portals, with expected waits.
-- Data: TransportData.lua (generated). World yards: x north, y west; a map is a continent's world map id.
-- Plan(from, to, opts) is pure and fast (walking between stops is a straight-line estimate); Check/Trip run it as a job and walk every
-- walking leg through the navmesh search, replacing the estimate, and replan without any leg the mesh cannot walk.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local T = GN.Transport or {}
GN.Transport = T
local floor, sqrt, huge = math.floor, math.sqrt, math.huge

local WALK = 7.0        -- yd/s on foot
local DETOUR = 1.35     -- roads and corners: straight line times this
local BOARD = 10        -- seconds to reach the flight master or the transport once at its spot, and to get on
local FLY_WAIT = 4      -- seconds from talking to the flight master to take-off
local PORTAL_WAIT = 3

T.WALK, T.DETOUR = WALK, DETOUR

-- Test switches (saved): which kinds of ride the planner may use. kinds: flight, zeppelin, boat, tram
function T.Disabled(kind)
  local db = GN.DB and GN.DB()
  return db and db.opts and db.opts.noTransport and db.opts.noTransport[kind] or false
end
function T.Toggle(kind)
  local db = GN.DB()
  db.opts.noTransport = db.opts.noTransport or {}
  db.opts.noTransport[kind] = not db.opts.noTransport[kind] or nil
  return db.opts.noTransport[kind] and true or false
end

local liftCache = {} -- T.Lifts, per map
function T.Register(data) T.data = data; T.graph = nil; liftCache = {} end

function T.Has() return T.data ~= nil end

-- Walking speed: 7 yd/s, faster with a riding skill the character knows (mounts do not work indoors, so the gain is cut).
function T.Speed()
  local s = WALK
  if IsSpellKnown then
    if IsSpellKnown(86458) then s = WALK * 1.8 elseif IsSpellKnown(86457) then s = WALK * 1.45 end
  end
  return s
end

-- Which flight masters the character has been to ------------------------------------------------------------------------------
local CONTINENT_UIMAPS = { 1414, 1415 } -- Kalimdor, Eastern Kingdoms

function T.Known()
  local db = GN.DB and GN.DB() or {}
  db.taxi = db.taxi or {}
  return db.taxi
end

-- Reads the client's taxi map: the nodes it shows as reachable or current are discovered. Nodes are remembered once seen.
function T.Refresh()
  local known = T.Known()
  local E = Enum and Enum.FlightPathState
  local seen = 0
  if C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and E then
    for _, ui in ipairs(CONTINENT_UIMAPS) do
      local ok, list = pcall(C_TaxiMap.GetAllTaxiNodes, ui)
      if ok and type(list) == "table" then
        for _, n in ipairs(list) do
          -- Unreachable nodes are ones the map does not show at all (7 of 18 for an Alliance character at Stormwind): not discovered
          if n.state == E.Reachable or n.state == E.Current then
            known[n.nodeID] = true
            seen = seen + 1
          end
        end
      end
    end
  end
  T.lastSeen = seen
  return seen
end

local function playerFaction()
  local fg = GN.Global("UnitFactionGroup")
  local f = fg and fg("player")
  return f == "Horde" and "H" or f == "Alliance" and "A" or ""
end

-- Graph ------------------------------------------------------------------------------------------------------------------------
local function landOf(data, map, x, y)
  for i, l in ipairs(data.landmasses or {}) do
    if l[1] == map and x >= l[2] and x <= l[3] and y >= l[4] and y <= l[5] then return i end
  end
  return 0
end

local function factionOk(f, mine) return f == "" or mine == "" or f == mine end

-- Vertices, ride and portal edges, and all-pairs flight times, for one faction and set of discovered flight masters.
local function build(data, faction, known, assume)
  local V, byNode, byDock = {}, {}, {}
  local function add(v) V[#V + 1] = v; v.i = #V; v.land = landOf(data, v.map, v.x, v.y); return v end
  for id, n in pairs(data.nodes) do
    if factionOk(n[6], faction) then
      byNode[id] = add({ kind = "node", id = id, map = n[1], x = n[2], y = n[3], z = n[4], name = n[5], known = (assume[n[1]] or known[id]) and true or false })
    end
  end
  local legs = {}
  for _, f in ipairs(data.flights) do
    if byNode[f[1]] and byNode[f[2]] then
      local l = legs[f[1]]; if not l then l = {}; legs[f[1]] = l end
      l[#l + 1] = { f[2], f[3] }
    end
  end
  local fly = {}
  for id in pairs(byNode) do
    local dist, done = { [id] = 0 }, {}
    while true do
      local u, du
      for k, d in pairs(dist) do if not done[k] and (not du or d < du) then u, du = k, d end end
      if not u then break end
      done[u] = true
      for _, e in ipairs(legs[u] or {}) do
        local nd = du + e[2]
        if not dist[e[1]] or nd < dist[e[1]] then dist[e[1]] = nd end
      end
    end
    fly[id] = dist
  end
  local edges = {}
  local function link(e) local l = edges[e.from.i]; if not l then l = {}; edges[e.from.i] = l end; l[#l + 1] = e end
  local function dock(id)
    local d = data.docks[id]
    if not d then return nil end
    local v = byDock[id]
    if not v then
      local x, y, z = d[2], d[3], d[4]
      if d[7] then x, y, z = d[7], d[8], d[9] end
      v = add({ kind = "dock", id = id, map = d[1], x = x, y = y, z = z, name = d[5] ~= "" and d[5] or nil })
      byDock[id] = v
    end
    return v
  end
  for _, r in ipairs(data.rides) do
    local id, kind, f, period, site, stops = r[1], r[2], r[3], r[4], r[5], r[6]
    if kind ~= "lift" and factionOk(f, faction) then
      for a = 1, #stops do
        for b = 1, #stops do
          if a ~= b then
            local sa, sb = stops[a], stops[b]
            local va, vb = dock(sa[1]), dock(sb[1])
            if va and vb then
              local dwell = (sa[3] - sa[2]) % period
              local ride = ((sb[2] - sa[3]) % period) / 1000
              -- you arrive at a random moment of the loop: the vehicle is there for dwell of period, else it is away for the rest
              local away = (period - dwell) / 1000
              local wait = away * away / (2 * period / 1000)
              link({ from = va, to = vb, cost = wait + ride + BOARD, kind = kind, id = id, wait = wait, ride = ride, period = period / 1000, site = site })
            end
          end
        end
      end
    end
  end
  for i, p in ipairs(data.portals) do
    if factionOk(p[3], faction) then
      local a = add({ kind = "portal", map = p[4], x = p[5], y = p[6], z = p[7], name = p[1], portal = i })
      local b = add({ kind = "arrival", map = p[8], x = p[9], y = p[10], z = p[11], name = p[1], portal = i })
      link({ from = a, to = b, cost = p[12] + PORTAL_WAIT, kind = "portal", name = p[1] })
    end
  end
  return { V = V, fly = fly, byNode = byNode, edges = edges, faction = faction, walkCache = {} }
end

-- The taxi map shows one continent at a time, so the flight masters of a continent the player has not opened a flight map on are unknown to us.
-- Until a continent is witnessed (one of its masters is recorded, or its taxi map was opened) every master on it is assumed discovered, so a trip
-- across to it can use the flights there; afterwards only the recorded ones count. Returns { [map] = true } and a signature for the graph cache.
local MAP_NAME = { [0] = LocKey("Eastern Kingdoms"), [1] = LocKey("Kalimdor") }
-- The names of a list of continent map ids as one text, "Eastern Kingdoms and Kalimdor", in the language in use.
function T.MapNames(maps)
  local out
  for _, m in ipairs(maps) do
    local name = MAP_NAME[m] and L[MAP_NAME[m]] or tostring(m)
    out = out and string.format(L["%s and %s"], out, name) or name
  end
  return out or ""
end
local function assumedMaps(data, known, all)
  local seen, maps = {}, {}
  for id, n in pairs(data.nodes) do
    maps[n[1]] = true
    if known[id] then seen[n[1]] = true end
  end
  local ts = GN.DB and GN.DB().taxiSeen
  if ts then for m in pairs(ts) do seen[m] = true end end
  local assume, sig = {}, ""
  for m in pairs(maps) do
    if all or not seen[m] then assume[m] = true; sig = sig .. m .. "," end
  end
  return assume, sig
end

-- The transport node (flight master, lift or tram stop) nearest to (x, y) on a map within `radius` yards: { z, name, dist }, or nil. Floor uses its height to
-- tell which floor a ride set the player down on.
function T.NodeAt(map, x, y, radius)
  if not (GN.GoodNumber(map) and GN.GoodXY(x, y) and GN.GoodNumber(radius) and radius > 0) then return nil end
  local data = T.data
  if not data then return nil end
  local best
  for _, n in pairs(data.nodes) do
    if n[1] == map and GN.GoodXY(n[2], n[3]) and GN.GoodNumber(n[4]) then
      local d = sqrt((n[2] - x) ^ 2 + (n[3] - y) ^ 2)
      if d <= radius and (not best or d < best.dist) then best = { z = n[4], name = n[5], dist = d } end
    end
  end
  return best
end

-- Lifts, for the route search: a lift joins the floors at its stops, and a route may ride it from one stop to another. The cars of one lift (the rides that
-- share its name) are pooled. LIFT_STEP is the time to step on and off.
local LIFT_STEP = 2
-- The expected seconds from reaching stop a at a random moment to stepping off at stop b, over the pooled cars' timetables: at each moment the first car that
-- leaves a and comes to b. Stops are { dock id, arrive ms, leave ms } within the ride's period (a stop may wrap round the end of the period).
local function liftSecs(rides, a, b)
  local P = 0
  for _, r in ipairs(rides) do if r[4] > P then P = r[4] end end
  if P <= 0 then return nil end
  local N, sum = 60, 0
  for i = 0, N - 1 do
    local tau = P * i / N
    local best
    for _, r in ipairs(rides) do
      local per = r[4]
      local wait
      for _, s in ipairs(r[6]) do
        if s[1] == a then
          local w = (s[3] - tau) % per
          if not wait or w < wait then wait = w end
        end
      end
      if wait then
        local leave, ride = tau + wait, nil
        for _, s in ipairs(r[6]) do
          if s[1] == b then
            local d = (s[2] - leave) % per
            if not ride or d < ride then ride = d end
          end
        end
        if ride and (not best or wait + ride < best) then best = wait + ride end
      end
    end
    if not best then return nil end
    sum = sum + best
  end
  return sum / N / 1000 + LIFT_STEP
end

-- The lifts on a map: { { name, stops = { { id, x, y, z }, ... }, rides }, ... }. Empty without data. Built once per map; the times are worked out when a
-- search first needs them (T.LiftSecs). A lift switched off (/gn nolift) is left to the caller.
function T.Lifts(map)
  local data = T.data
  if not data or not GN.GoodNumber(map) then return {} end
  if liftCache[map] then return liftCache[map] end
  local bySite, list = {}, {}
  for _, r in ipairs(data.rides) do
    if r[2] == "lift" and type(r[6]) == "table" and GN.GoodNumber(r[4]) and r[4] > 0 then
      local L = bySite[r[5]]
      if not L then L = { name = r[5], stops = {}, at = {}, rides = {}, ok = true }; bySite[r[5]] = L; list[#list + 1] = L end
      L.rides[#L.rides + 1] = r
      for _, s in ipairs(r[6]) do
        local d = data.docks[s[1]]
        if not d or d[1] ~= map or not GN.GoodXY(d[2], d[3]) or not GN.GoodNumber(d[4]) then
          if d and d[1] ~= map then L.ok = false end
        elseif not L.at[s[1]] then
          L.stops[#L.stops + 1] = { id = s[1], x = d[2], y = d[3], z = d[4] }
          L.at[s[1]] = #L.stops
        end
      end
    end
  end
  local out = {}
  for _, L in ipairs(list) do
    if L.ok and #L.stops >= 2 then out[#out + 1] = { name = L.name, stops = L.stops, rides = L.rides, secs = {} } end
  end
  liftCache[map] = out
  return out
end

-- The expected seconds of a ride on lift L (from T.Lifts) from its stop i to its stop j, wait included; nil when no car goes that way. Kept on the lift.
function T.LiftSecs(L, i, j)
  if type(L) ~= "table" or type(L.stops) ~= "table" or not (L.stops[i] and L.stops[j]) or i == j then return nil end
  local row = L.secs[i]
  if not row then row = {}; L.secs[i] = row end
  if row[j] == nil then row[j] = liftSecs(L.rides, L.stops[i].id, L.stops[j].id) or false end
  return row[j] or nil
end

-- The flight masters the planner counts for this character, for the route info report: recorded ones by name, and the continents whose masters are
-- assumed discovered because no flight map was opened there. Returns { known = { "name (continent)", ... }, assumed = { "continent", ... } } or nil.
function T.FlightPaths()
  local data = T.data
  if not data then return nil end
  local known = T.Known()
  local assume = assumedMaps(data, known, false)
  local mine = playerFaction()
  local names, assumed = {}, {}
  for id, n in pairs(data.nodes) do
    if known[id] and factionOk(n[6] or "", mine) then names[#names + 1] = string.format("%s [%s]", tostring(n[5]), tostring(id)) end
  end
  table.sort(names)
  for m in pairs(assume) do assumed[#assumed + 1] = MAP_NAME[m] or tostring(m) end
  table.sort(assumed)
  return { known = names, assumed = assumed }
end

local function graphFor(faction, known, assume, asig)
  local data = T.data
  if not data then return nil end
  local sig = faction .. "|" .. asig
  local n = 0
  for _ in pairs(known) do n = n + 1 end
  local g = T.graph
  if g and g.sig == sig and g.nKnown == n then return g end
  g = build(data, faction, known, assume)
  g.sig, g.nKnown = sig, n
  T.graph = g
  return g
end

-- Teleports --------------------------------------------------------------------------------------------------------------------
-- Rides the player casts from wherever they stand: the Hearthstone (to the place learned when it was bound), Astral Recall (the same place), the
-- mage teleports to the six capitals and the druid teleport to Moonglade. Offered only when the item or spell is in hand and nearly off cooldown.
local HEARTHSTONE, ASTRAL_RECALL, RUNE_OF_TELEPORTATION = 6948, 556, 17031
local TELEPORT_SECONDS = 15   -- the cast (10 s) and the loading screen
local COOLDOWN_WAIT = 120     -- a ride still cooling down for longer than this is not offered
-- spell -> map, x, y (world yards, x north, y west), the spell's name (translated when shown), whether it needs a Rune of Teleportation
local TELEPORTS = {
  [3561] = { 0, -9003.5, 870.0, LocKey("Teleport: Stormwind"), true },
  [3562] = { 0, -4613.6, -915.4, LocKey("Teleport: Ironforge"), true },
  [3563] = { 0, 1773.5, 61.1, LocKey("Teleport: Undercity"), true },
  [3565] = { 1, 9664.1, 2526.4, LocKey("Teleport: Darnassus"), true },
  [3566] = { 1, -965.0, 283.4, LocKey("Teleport: Thunder Bluff"), true },
  [3567] = { 1, 1469.9, -4221.5, LocKey("Teleport: Orgrimmar"), true },
  [18960] = { 1, 7991.9, -2679.8, LocKey("Teleport: Moonglade"), false },
}
T.TELEPORTS = TELEPORTS

-- The Hearthstone's bind place, learned when the client says it was bound (the client gives the place's name only). It is kept while the
-- client's bind name is the one saved with it; a bind made without the addon loaded leaves the name different, and the place is then unknown.
local function bindName()
  local f = GN.Global("GetBindLocation")
  local ok, name = false, nil
  if f then ok, name = pcall(f) end
  return ok and type(name) == "string" and name or nil
end
GN.On("HEARTHSTONE_BOUND", function()
  local map, x, y = GN.PlayerWorld()
  if not (map and GN.GoodXY(x, y)) then return end
  GN.DB().bind = { map = map, x = x, y = y, name = bindName() }
end)
-- The place the Hearthstone goes to: { map, x, y, name }, or nil when it is not known.
function T.Bind()
  local b = GN.DB().bind
  if type(b) ~= "table" or type(b.map) ~= "number" or not GN.GoodXY(b.x, b.y) then return nil end
  local now = bindName()
  if b.name and now and b.name ~= now then return nil end
  return b
end

-- Seconds until a cooldown is over: 0 when it is ready (or the client gives nothing). `start, duration` as the client reports them.
local function cooldownLeft(start, duration)
  if type(start) ~= "number" or type(duration) ~= "number" or duration <= 1.5 or start <= 0 then return 0 end -- 1.5 s is the global cooldown
  local now = GN.Global("GetTime")
  return math.max(0, start + duration - (now and now() or 0))
end
local function spellLeft(spell)
  local known = GN.Global("IsSpellKnown")
  if not (known and known(spell)) then return nil end
  local info = GN.Global("C_Spell")
  if info and info.GetSpellCooldown then
    local ok, c = pcall(info.GetSpellCooldown, spell)
    if ok and type(c) == "table" then return cooldownLeft(c.startTime, c.duration) end
  end
  local old = GN.Global("GetSpellCooldown")
  if old then
    local ok, start, duration = pcall(old, spell)
    if ok then return cooldownLeft(start, duration) end
  end
  return 0
end
local function itemCount(item)
  local c = GN.Global("C_Item")
  local f = c and c.GetItemCount or GN.Global("GetItemCount")
  if not f then return nil end
  local ok, n = pcall(f, item)
  return ok and type(n) == "number" and n or nil
end
local function itemLeft(item)
  if (itemCount(item) or 0) < 1 then return nil end
  local c = GN.Global("C_Container")
  local f = c and c.GetItemCooldown or GN.Global("GetItemCooldown")
  if not f then return 0 end
  local ok, start, duration = pcall(f, item)
  return ok and cooldownLeft(start, duration) or 0
end

-- The teleports the player can use now: a list of { name, map, x, y, seconds } (seconds: cooldown left, the cast and the loading).
function T.Teleports()
  local out = {}
  local ghost = GN.Global("UnitIsGhost")
  if (ghost and ghost("player")) or T.Disabled("teleport") then return out end
  local bind = T.Bind()
  if bind then
    local left, name = itemLeft(HEARTHSTONE), LocKey("Hearthstone")
    if not left then left, name = spellLeft(ASTRAL_RECALL), LocKey("Astral Recall") end
    if left and left <= COOLDOWN_WAIT then out[#out + 1] = { name = name, map = bind.map, x = bind.x, y = bind.y, seconds = left + TELEPORT_SECONDS } end
  end
  local runes = itemCount(RUNE_OF_TELEPORTATION)
  for spell, t in pairs(TELEPORTS) do
    local left = spellLeft(spell)
    if left and left <= COOLDOWN_WAIT and (not t[5] or runes == nil or runes > 0) then
      out[#out + 1] = { name = t[4], map = t[1], x = t[2], y = t[3], seconds = left + TELEPORT_SECONDS }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

-- Planning ---------------------------------------------------------------------------------------------------------------------
local function walkSeconds(a, b, speed)
  local dx, dy = a.x - b.x, a.y - b.y
  return sqrt(dx * dx + dy * dy) * DETOUR / speed
end

local function mmss(s)
  s = floor(s + 0.5)
  return string.format("%d:%02d", floor(s / 60), s % 60)
end
T.Clock = mmss

local function id(v) return v.kind == "start" and "S" or v.kind == "goal" and "G" or v.i end
local function pairKey(a, b) return id(a) .. ">" .. id(b) end

-- from, to = { map, x, y [, z] }. opts: speed (yd/s), faction ("A", "H", ""), forbid[pairKey] = true (no walking between two stops),
-- noFlight, noRides, allKnown (treat every flight master as discovered). The result lists the continents whose flight masters were assumed (assumed).
function T.Plan(from, to, opts)
  if type(from) ~= "table" or type(to) ~= "table" or type(from.map) ~= "number" or type(to.map) ~= "number" or not GN.GoodXY(from.x, from.y) or not GN.GoodXY(to.x, to.y)
    or (opts ~= nil and type(opts) ~= "table") then
    return { ok = false, reason = "bad_args" }
  end
  opts = opts or {}
  local data = T.data
  if not data then return { ok = false, reason = "no_data" } end
  local known = T.Known()
  local assume, asig = assumedMaps(data, known, opts.allKnown)
  local assumed = {}
  for m in pairs(assume) do assumed[#assumed + 1] = m end
  table.sort(assumed)
  local faction = opts.faction
  if faction ~= "A" and faction ~= "H" and faction ~= "" then faction = playerFaction() end -- anything else would build a graph for nobody
  local g = graphFor(faction, known, assume, asig)
  local speed = opts.speed
  if not (GN.GoodNumber(speed) and speed > 0) then speed = T.Speed() end -- zero, negative or NaN would give an endless or negative trip time
  local V = g.V
  local S = { kind = "start", map = from.map, x = from.x, y = from.y, z = from.z, name = "start" }
  local G = { kind = "goal", map = to.map, x = to.x, y = to.y, z = to.z, name = "goal" }
  S.land, G.land = landOf(data, S.map, S.x, S.y), landOf(data, G.map, G.x, G.y)
  local n = #V
  S.i, G.i = n + 1, n + 2
  local all = {}
  for i = 1, n do all[i] = V[i] end
  all[n + 1], all[n + 2] = S, G
  -- teleports: one arrival vertex each, reached from the start by casting (opts.teleports stands in for what the client offers)
  local casts = {}
  if not opts.noTeleport and not opts.noRides then
    for _, t in ipairs(opts.teleports or T.Teleports()) do
      if type(t) == "table" and type(t.map) == "number" and GN.GoodXY(t.x, t.y) and GN.GoodNumber(t.seconds) then
        local v = { kind = "arrival", map = t.map, x = t.x, y = t.y, name = t.name, i = #all + 1, land = landOf(data, t.map, t.x, t.y), cast = true }
        all[#all + 1] = v
        casts[#casts + 1] = { to = v, cost = t.seconds, kind = "teleport", name = t.name }
      end
    end
  end
  local forbid = opts.forbid or {}

  -- Start with optimistic walk times. Only query the terrain for links on the
  -- best candidate itinerary, alternating departure and arrival in travel order.
  local walks, chain, via = {}
  local C, gates = GN.Coarse, GN.Gates
  -- A coarse disconnection at either end can still be crossed by a lift or drop.
  -- Cache fixed distances in yards so changing run speed never reuses old seconds.
  local function checkLink(u, v)
    local sec = walkSeconds(u, v, speed)
    local d
    if C and C.Has(u.map) then d = C.NodeDist(u.map, u, v, true) end
    if d == false and sec * speed < 900 then d = nil end
    if d == false and u ~= S and v ~= G then return false end
    if d then sec = math.max(sec, d * 1.15 / speed) end
    local real
    if gates and gates.Has(u.map) then
      local key = u.i <= n and v.i <= n and pairKey(u, v)
      if key then real = g.walkCache[key] end
      if real == nil then
        local gp = gates.Plan(u.map, u, v)
        real = gp and gp.length or false
        if key then g.walkCache[key] = real end
      end
    end
    if real then return math.max(sec, real / speed) end
    if d ~= false then return sec end
    return false
  end
  -- Resolve one directed walk. A higher price or an impossible link requires
  -- another graph pass. Each link is evaluated at most once per plan.
  local function verify(k)
    local e = via[chain[k-1]]
    if not e.pending then return false end
    GN.Slice()
    local u, v = all[chain[k]], all[chain[k-1]]
    local cost = checkLink(u, v)
    walks[pairKey(u, v)] = cost
    return not cost or cost > walkSeconds(u, v, speed)
  end
  repeat
    local dist, prev, done = {}, {}, {}
    via = {}
    for i = 1, #all do dist[i] = huge end
    dist[S.i] = 0
    local function relax(u, v, cost, edge)
      local nd = dist[u.i] + cost
      if nd < dist[v.i] then dist[v.i], prev[v.i], via[v.i] = nd, u.i, edge end
    end
    for _ = 1, #all do
      GN.Slice() -- inside a job the plan gives the frame back now and then; elsewhere this does nothing
      local u, du = nil, huge
      for i = 1, #all do if not done[i] and dist[i] < du then u, du = all[i], dist[i] end end
      if not u then break end
      done[u.i] = true
      if u == G then break end
      if u == S then for _, c in ipairs(casts) do relax(u, c.to, c.cost, c) end end
      for i = 1, #all do
        local v = all[i]
        if i ~= u.i and not done[i] and v.map == u.map and v.land == u.land then
          local lower = walkSeconds(u, v, speed)
          if du + lower < dist[i] and du + lower < dist[G.i] then
            local key = pairKey(u, v)
            local cost = walks[key]
            if not forbid[key] and cost ~= false then
              relax(u, v, cost or lower, { kind = "walk", pending = cost == nil })
            end
          end
        end
      end
      if u.kind == "node" and u.known and not opts.noFlight and not T.Disabled("flight") then
        for nid, t in pairs(g.fly[u.id] or {}) do
          local v = g.byNode[nid]
          if v and v ~= u and v.known and not done[v.i] then relax(u, v, t + FLY_WAIT + BOARD, { kind = "flight", seconds = t + FLY_WAIT + BOARD }) end
        end
      end
      if not opts.noRides then
        for _, e in ipairs(g.edges[u.i] or {}) do
          if not done[e.to.i] and not ((e.kind == "boat" or e.kind == "zeppelin" or e.kind == "tram") and T.Disabled(e.kind)) then relax(u, e.to, e.cost, e) end
        end
      end
    end
    if dist[G.i] == huge then return { ok = false, reason = "unreachable" } end
    chain = {}
    local i = G.i
    while i do chain[#chain + 1] = i; i = prev[i] end
    local left, right, changed = #chain, 2, false
    while left >= right do
      if verify(left) then changed = true end
      if left > right and verify(right) then changed = true end
      if changed then break end
      left, right = left - 1, right + 1
    end
  until not changed
  local out = {}
  for k = #chain, 2, -1 do
    local a, b = all[chain[k]], all[chain[k - 1]]
    local e = via[chain[k - 1]]
    local last = out[#out]
    if e.kind == "walk" and last and last.kind == "walk" then
      last.b = b
      last.hops[#last.hops + 1] = b
    else
      out[#out + 1] = { kind = e.kind, a = a, b = b, edge = e, hops = { a, b } }
    end
  end
  -- a walk of a few yards between two legs is just standing there
  local kept = {}
  for _, l in ipairs(out) do
    if l.kind == "walk" and #out > 1 and sqrt((l.a.x - l.b.x) ^ 2 + (l.a.y - l.b.y) ^ 2) < 10 then
    else
      kept[#kept + 1] = l
    end
  end
  out = kept
  local total = 0
  for _, l in ipairs(out) do
    if l.kind == "walk" then
      l.yards = sqrt((l.a.x - l.b.x) ^ 2 + (l.a.y - l.b.y) ^ 2) * DETOUR
      l.seconds = l.yards / speed
      l.estimate = true
    elseif l.kind == "flight" or l.kind == "portal" or l.kind == "teleport" then
      l.seconds = l.edge.seconds or l.edge.cost
    else
      l.seconds, l.wait = l.edge.cost, l.edge.wait
    end
    total = total + l.seconds
  end
  return { ok = true, legs = out, seconds = total, speed = speed, faction = faction, assumed = assumed }
end

-- The texts of a leg, in English here: they are looked up in the L given to the function that builds the line. PLAIN stands in for L where another add-on
-- reads the line (GrandNavigatorAPI), which gets it in English whatever language is chosen.
local PLAIN = setmetatable({}, { __index = function(_, key) return key end })
-- By kind of ride: its name, with the place it goes to, on arrival, the chat line and the line of the trip plan.
local RIDE = {
  flight = { name = LocKey("Flight"), to = LocKey("Flight to %s"), here = LocKey("Flight arrives here") },
  portal = { name = LocKey("Portal"), to = LocKey("Portal to %s"), here = LocKey("Portal arrives here") },
  teleport = { name = LocKey("Teleport"), to = LocKey("Teleport to %s"), here = LocKey("Teleport arrives here") },
  boat = { name = LocKey("Boat"), to = LocKey("Boat to %s"), here = LocKey("Boat arrives here"), take = LocKey("take the boat at %s to %s (wait about %s, then ride %s)"),
    plan = LocKey("boat%s %s -> %s: wait about %s, ride %s (loop %s)") },
  zeppelin = { name = LocKey("Zeppelin"), to = LocKey("Zeppelin to %s"), here = LocKey("Zeppelin arrives here"), take = LocKey("take the zeppelin at %s to %s (wait about %s, then ride %s)"),
    plan = LocKey("zeppelin%s %s -> %s: wait about %s, ride %s (loop %s)") },
  tram = { name = LocKey("Tram"), to = LocKey("Tram to %s"), here = LocKey("Tram arrives here"), take = LocKey("take the tram at %s to %s (wait about %s, then ride %s)"),
    plan = LocKey("tram%s %s -> %s: wait about %s, ride %s (loop %s)") },
  lift = { name = LocKey("Lift"), to = LocKey("Lift to %s"), here = LocKey("Lift arrives here"), take = LocKey("take the lift at %s to %s (wait about %s, then ride %s)"),
    plan = LocKey("lift%s %s -> %s: wait about %s, ride %s (loop %s)") },
}

-- A stop as a word in a line. The names of flight masters, docks and portals come from the transport data, which is in English.
local function legName(v, L)
  if v.kind == "start" then return L["you"] end
  if v.kind == "goal" then return L["the goal"] end
  return v.name or v.kind
end

-- One line of text per leg.
-- Called when walking alone fails for a far goal: prints the trip plan (flights, boats, portals) instead.
function T.Suggest(from, to)
  if not T.Has() then return false end
  T.Refresh()
  T.suggestJob = T.Trip(from, to, {}, function(res)
    T.suggestJob = nil
    if not res.ok then return GN.Print("trip: no trip found either (%s)", tostring(res.reason)) end
    GN.Print("walking alone does not get there; following a trip (flights, boats, portals) of about %s (/gn stop cancels). /gn trip %d %d lists the legs", T.Clock(res.seconds), math.floor(to.x), math.floor(to.y))
    GN.trip = res
    T.Follow(res)
  end)
  return true
end

-- Trip follower ---------------------------------------------------------------------------------------------------------
-- Walks the legs of a trip one after another: a walk leg becomes an autopath to the next stop; a flight, boat, tram or portal leg shows what to
-- take. A leg is finished when the player is near where it ends (the same place on the right map), so rides and flights need no events.
local follow
local function playerDist(p)
  local map, x, y = GN.PlayerWorld()
  if not map or map ~= p.map then return huge end
  return sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2)
end

local function legText(l, i, n, legs)
  local from, to = legName(l.a, L), legName(l.b, L)
  local left = 0
  for q = i, n do left = left + (legs[q].seconds or 0) end
  local text
  if l.kind == "walk" then text = string.format(L["walk to %s (about %.0f yd, %s)"], to, l.yards or 0, mmss(l.seconds or 0))
  elseif l.kind == "flight" then text = string.format(L["fly from %s to %s (about %s): talk to the flight master"], from, to, mmss(l.seconds or 0))
  elseif l.kind == "portal" then text = string.format(L["take the portal at %s to %s"], from, to)
  elseif l.kind == "teleport" then text = string.format(L["cast %s (about %s)"], L[l.edge.name or "a teleport"], mmss(l.seconds or 0))
  else text = string.format(L[RIDE[l.kind].take], from, to, mmss(l.wait or 0), mmss(l.ride or ((l.seconds or 0) - (l.wait or 0)))) end
  return string.format(L["Trip %d/%d (%s left): %s"], i, n, mmss(left), text)
end

-- The one-line form for the status line under the bar: "2/5 12:30  Boat to Theramore". L is GN.L, or PLAIN for English.
local function placeName(p) return ((p or "?"):gsub(",.*$", "")) end
local function legShort(l, i, n, legs, L)
  local left = 0
  for q = i, n do left = left + (legs[q].seconds or 0) end
  local to = placeName(legName(l.b, L))
  local what
  if l.kind == "walk" then what = string.format(L["Walk to %s (%.0f yd)"], to, l.yards or 0)
  elseif l.kind == "flight" then what = string.format(L["Fly to %s"], to)
  elseif l.kind == "teleport" then what = string.format(L["Cast %s"], L[l.edge.name or "a teleport"])
  else what = string.format(L[RIDE[l.kind].to], to) end
  return string.format("%d/%d  %s  %s", i, n, mmss(left), what)
end

-- Drawing the whole trip: rides as straight green lines with their duration, the walking legs after the first as searched routes (yellow, blue in water).
local tripLayers = {}
local function clearTrip()
  local O = GN.Overlay
  for name in pairs(tripLayers) do if O then O.Clear(name) end end
  tripLayers = {}
end
local tripToken = 0
local drawJob -- the preview search running now
local function cancelDraw()
  tripToken = tripToken + 1
  if drawJob then GN.Cancel(drawJob); drawJob = nil end
end
local function drawTrip(legs, all, cb)
  local O, API = GN.Overlay, GN.API
  clearTrip()
  cancelDraw()
  local tok = tripToken
  if not (O and O.Set) then return end
  -- (label(L) makes the text at the far end: `label` in English, which the API hands out with the points, `shown` in the language in use)
  local function ride(name, from, to, label, boarding)
    O.Set(name, { { x = from.x, y = from.y, z = from.z or 0, label = boarding and boarding(PLAIN) or "", shown = boarding and boarding(L) or nil }, { x = to.x, y = to.y, z = to.z or 0, label = label(PLAIN), shown = label(L) } }, { map = from.map, color = O.GREEN, thick = 1.2, plain = true, dots = "ends", labels = true })
    tripLayers[name] = true
  end
  local i = 1
  while i <= #legs do
    local l = legs[i]
    local handled = false
    if l.kind == "portal" and l.a.map ~= l.b.map then
      -- a way underground or into another zone and back out (the Deeprun Tram): one green line across the surface map, from the entrance to the far exit
      for j = i + 1, #legs do
        if legs[j].kind == "portal" and legs[j].b.map == l.a.map then
          local secs, kind = 0, "portal"
          for q = i, j do
            secs = secs + (legs[q].seconds or 0)
            if legs[q].kind ~= "walk" and legs[q].kind ~= "portal" then kind = legs[q].kind end
          end
          ride("trip" .. i, l.a, legs[j].b, function(L) return L[RIDE[kind].name] .. " " .. mmss(secs) end, kind == "tram" and function(L) return L[RIDE.tram.name] end)
          i, handled = j, true
          break
        end
      end
    end
    if not handled and l.kind ~= "walk" then
      if l.a.map == l.b.map and l.kind ~= "portal" then
        ride("trip" .. i, l.a, l.b, function(L) return L[RIDE[l.kind].name] .. " " .. mmss(l.seconds or 0) end, l.kind == "tram" and function(L) return L[RIDE.tram.name] end)
      elseif l.a.map ~= l.b.map then
        -- across continents: a marked stop on each map
        local words = RIDE[l.kind]
        ride("trip" .. i, l.a, l.a, function(L) return string.format(L[words.to], tostring(l.b.name or L["another map"])) .. " " .. mmss(l.seconds or 0) end)
        ride("trip" .. i .. "b", l.b, l.b, function(L) return L[words.here] end)
      end
    end
    i = i + 1
  end
  -- walking legs after the first one: searched one after another (the first is the autopath's own line)
  local walks = {}
  for i, l in ipairs(legs) do if l.kind == "walk" and (i > 1 or all) and l.a.map == l.b.map and (l.yards or 0) > 20 then walks[#walks + 1] = i end end
  local k = 0
  local function nextWalk()
    k = k + 1
    local i = walks[k]
    if not i then if cb and tok == tripToken then cb(nil) end return end
    if tok ~= tripToken or not API then return end
    local l = legs[i]
    drawJob = API.Route({ map = l.a.map, x = l.a.x, y = l.a.y, z = l.a.kind ~= "start" and l.a.z or nil }, { map = l.b.map, x = l.b.x, y = l.b.y, z = l.b.kind ~= "goal" and l.b.z or nil }, { log = false, audit = false }, function(res)
      drawJob = nil
      if tok ~= tripToken then return end
      if cb then cb(i, res) end
      if res.ok and (all or (follow and follow.i ~= i)) then
        local name = "trip" .. i
        O.Set(name, res.points, { map = l.a.map, color = { 1, 0.82, 0.22 }, dots = "ends", thick = 1.2, plain = true })
        tripLayers[name] = true
      end
      nextWalk()
    end)
  end
  -- the previews are background work: they start when the autopath's own search has finished (or after 20 s)
  local waited = 0
  local starter = CreateFrame and CreateFrame("Frame")
  if not starter then return nextWalk() end
  starter:SetScript("OnUpdate", function(_, dt)
    waited = waited + dt
    if tok ~= tripToken then starter:SetScript("OnUpdate", nil) return end
    if waited > 20 or not (GN.Nav and GN.Nav.Planning and GN.Nav.Planning()) then starter:SetScript("OnUpdate", nil); nextWalk() end
  end)
end

T.DrawTrip, T.ClearTrip = drawTrip, clearTrip

-- Flight map: ring the node to click for the flight leg being followed.
local glow
local function highlightTaxi()
  if not follow then return end
  local l = follow.legs[follow.i]
  if not l or l.kind ~= "flight" or not l.b.name then return end
  local function key(n) return (tostring(n):match("^[^,]+") or ""):lower():gsub("%s+$", "") end
  local want = key(l.b.name)
  local found
  for i = 1, (NumTaxiNodes and NumTaxiNodes() or 0) do
    local nm = TaxiNodeName and TaxiNodeName(i)
    if nm and key(nm) == want then found = _G["TaxiButton" .. i]; break end
  end
  if glow then glow:Hide() end
  if found then
    if not glow then
      glow = CreateFrame("Frame", nil, UIParent)
      glow:SetSize(56, 56)
      local t = glow:CreateTexture(nil, "OVERLAY")
      t:SetAllPoints()
      t:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
      t:SetBlendMode("ADD")
      t:SetVertexColor(0.3, 1, 0.4, 1)
      glow:SetScript("OnUpdate", function(self, el)
        self.t = (self.t or 0) + el
        self:SetAlpha(0.55 + 0.45 * math.sin(self.t * 5))
      end)
    end
    glow:SetParent(found)
    glow:SetFrameLevel((found:GetFrameLevel() or 1) + 5)
    glow:ClearAllPoints(); glow:SetPoint("CENTER", found, "CENTER", 0, 0)
    glow:Show()
  end
  GN.Print("flight map: click %s", l.b.name)
end

local function advance()
  follow.i = follow.i + 1
  local l = follow.legs[follow.i]
  if l and GN.Overlay and tripLayers["trip" .. follow.i] and l.kind == "walk" then GN.Overlay.Clear("trip" .. follow.i); tripLayers["trip" .. follow.i] = nil end
  if not l then
    cancelDraw()
    clearTrip()
    follow = nil
    -- The trip arrival radius can finish the final walk before autopath does.
    if GN.Nav and GN.Nav.dest and GN.Nav.dest.src == "trip" then GN.Nav.Stop(true) end
    GN.Print("trip: arrived")
    if GN.Nav and GN.Nav.Status then GN.Nav.Status("done", L["Trip finished"], 6) end
    return
  end
  local text = legText(l, follow.i, #follow.legs, follow.legs)
  follow.text = legShort(l, follow.i, #follow.legs, follow.legs, PLAIN) -- what the API gives
  follow.shown = legShort(l, follow.i, #follow.legs, follow.legs, L) -- the status line under the bar; chat gets the long line
  GN.Print(text)
  if GN.Nav and GN.Nav.Status then GN.Nav.Status("info", follow.shown, 1800) end
  if l.kind == "walk" and GN.Nav and GN.Nav.GoTo then
    GN.Nav.GoTo(l.b.map, l.b.x, l.b.y, l.b.z, "trip")
  elseif GN.Nav and GN.Nav.Stop and GN.Nav.dest then
    GN.Nav.Stop(true)
  end
end

function T.Follow(res)
  if not (res and res.ok and res.legs and #res.legs > 0) then return false end
  follow = { legs = res.legs, i = 0 }
  GN.Print("Trip plan, about %s in all:", mmss(res.seconds or 0))
  for _, line in ipairs(T.Describe(res)) do GN.Print("  " .. line) end
  drawTrip(res.legs)
  advance()
  return true
end

function T.StopFollow()
  if T.suggestJob then GN.Cancel(T.suggestJob); T.suggestJob = nil end
  cancelDraw()
  if not follow then clearTrip() return end
  follow = nil
  clearTrip()
  if glow then glow:Hide() end
  if GN.Nav and GN.Nav.Status then GN.Nav.Status(nil) end
end

function T.Following() return follow end
-- The line for the leg being followed (with the time left in the whole trip); the status line shows it whenever nothing else is being reported.
function T.StatusText() return follow and follow.shown end
GN.OnLocaleChange(function()
  local l = follow and follow.legs[follow.i]
  if not l then return end
  follow.shown = legShort(l, follow.i, #follow.legs, follow.legs, L)
  if GN.Nav and GN.Nav.Status then GN.Nav.Status("info", follow.shown, 1800) end
end)

if CreateFrame then
  local acc = 0
  local ticker = CreateFrame("Frame")
  ticker:SetScript("OnUpdate", GN.Timed("trip follower", function(_, dt)
    if not follow then return end
    acc = acc + dt
    if acc < 1 then return end
    acc = 0
    if GN.Restricted() then return end
    local l = follow.legs[follow.i]
    if l and playerDist(l.b) <= (l.kind == "walk" and 25 or 120) then
      if l.kind == "walk" and GN.Nav and GN.Nav.dest and GN.Nav.dest.vertical then
        local map, x, y = GN.PlayerWorld()
        local z = GN.Nav.dest.routeZ or l.b.z or GN.Nav.dest.deck
        if not z or map ~= l.b.map or not GN.Floor.AtHeight(map, x, y, z) then return end
      end
      advance()
    end
  end))
end

function T.Describe(trip)
  local lines = {}
  for i, l in ipairs(trip.legs) do
    local s
    if l.kind == "walk" then
      s = string.format(l.estimate and L["walk %.0f yd est. (%s) to %s"] or L["walk %.0f yd (%s) to %s"], l.yards or 0, mmss(l.seconds), legName(l.b, L))
    elseif l.kind == "flight" then
      s = string.format(L["fly %s -> %s (%s)"], legName(l.a, L), legName(l.b, L), mmss(l.seconds))
    elseif l.kind == "portal" then
      s = string.format(L["take the %s (%s)"], legName(l.a, L), mmss(l.seconds))
    elseif l.kind == "teleport" then
      s = string.format(L["cast %s (%s)"], L[l.edge.name or "a teleport"], mmss(l.seconds))
    else
      local site = (l.edge.site and l.edge.site ~= "") and (" " .. l.edge.site) or ""
      s = string.format(L[RIDE[l.kind].plan], site, legName(l.a, L), legName(l.b, L), mmss(l.edge.wait), mmss(l.edge.ride), mmss(l.edge.period))
    end
    lines[#lines + 1] = i .. ". " .. s
  end
  return lines
end

-- A trip with checked walking legs ---------------------------------------------------------------------------------------------
local WALK_DETOUR = 1.15 -- tile-chain length to real walking distance
local CHECK_STEPS, CHECK_MS = 40000, 4000 -- bounds of the real search that settles a walk inside one tile
local function checkWalk(l, speed)
  local C = GN.Coarse
  if not (C and l.a.map == l.b.map and C.Has(l.a.map)) then return "skip" end
  local path, d = C.Path(l.a.map, l.a, l.b) -- (d is the chain length, or the reason when there is no path)
  if not path and d == "disconnected" and GN.Gates and GN.Gates.Has(l.a.map) then
    -- the tile graph knows walking links only; the shortcut table, made from real searches, also crosses drops and lifts (the way into Undercity)
    local plan, why = GN.Gates.Plan(l.a.map, l.a, l.b)
    if plan then
      path, d = true, plan.length
    elseif why == "same_tile" then
      -- both ends in one tile: the table holds no answer (the zeppelin tower to the floor of Undercity), so a bounded real search decides
      local r = GN.Search.Find(l.a.map, l.a, l.b, { noCoarse = true, limit = CHECK_STEPS, maxMs = CHECK_MS })
      if r.ok and not r.partial then path, d = true, r.length / WALK_DETOUR end -- a real length: the detour factor below must not be added to it
    end
  end
  if not path then return "blocked" end
  local straight = sqrt((l.a.x - l.b.x) ^ 2 + (l.a.y - l.b.y) ^ 2)
  l.yards = math.max(straight * 1.05, d * WALK_DETOUR)
  l.seconds, l.estimate = l.yards / speed, true
  return "ok"
end

-- Plans, walks every walking leg of the plan through the navmesh search, and plans again without the walking links that failed.
-- Run it inside GN.Run (it yields while searching).
function T.Check(from, to, opts)
  opts = opts or {}
  local o = {}
  for k, v in pairs(opts) do o[k] = v end
  local forbid = {}
  for k, v in pairs(opts.forbid or {}) do forbid[k] = v end
  o.forbid = forbid
  for _ = 1, 10 do
    local trip = T.Plan(from, to, o)
    if not trip.ok then return trip end
    local bad
    for _, l in ipairs(trip.legs) do
      if l.kind == "walk" and (l.yards or 0) > 40 and checkWalk(l, trip.speed) == "blocked" then bad = l break end
    end
    if not bad then
      local total = 0
      for _, l in ipairs(trip.legs) do total = total + l.seconds end
      trip.seconds, trip.checked = total, true
      return trip
    end
    -- no walking between any two stops the failed leg passed through
    for i = 1, #bad.hops do for j = 1, #bad.hops do if i ~= j then forbid[pairKey(bad.hops[i], bad.hops[j])] = true end end end
  end
  return { ok = false, reason = "no_walkable_trip" }
end

function T.Trip(from, to, opts, callback)
  return GN.Run(function() return T.Check(from, to, opts) end, function(ok, res)
    if not ok then res = { ok = false, reason = "error", error = tostring(res) } end
    if callback then callback(res) end
  end)
end

-- The plain form of a leg and of a whole trip, for other addons: no references into the planner's graph.
local function cleanStop(v) return { map = v.map, x = v.x, y = v.y, z = v.z, name = (v.kind ~= "start" and v.kind ~= "goal") and v.name or nil } end
function T.CleanLeg(l)
  return { kind = l.kind, from = cleanStop(l.a), to = cleanStop(l.b), seconds = l.seconds, yards = l.yards, wait = l.wait, ride = l.ride }
end
function T.CleanTrip(res)
  if not res or not res.ok then return { ok = false, reason = res and res.reason, error = res and res.error } end
  local legs = {}
  for i, l in ipairs(res.legs) do legs[i] = T.CleanLeg(l) end
  return { ok = true, seconds = res.seconds, legs = legs, assumed = res.assumed, speed = res.speed }
end
-- kind: "walk" (walk it with API.Route), "flight", "boat", "zeppelin", "tram", "portal", "teleport" (the Hearthstone or a spell, cast where you stand), "lift". seconds include the wait.
function GN.API.Trip(from, to, opts, callback)
  if type(callback) ~= "function" then callback = nil end
  if type(from) ~= "table" or type(to) ~= "table" or type(from.map) ~= "number" or type(to.map) ~= "number" or not GN.GoodXY(from.x, from.y) or not GN.GoodXY(to.x, to.y)
    or (opts ~= nil and type(opts) ~= "table") then
    if callback then callback({ ok = false, reason = "bad_args" }) end
    return
  end
  return T.Trip(from, to, opts, function(res) if callback then callback(T.CleanTrip(res)) end end)
end

-- Learn the discovered flight masters whenever the client shows them.
if CreateFrame then
  local f = CreateFrame("Frame")
  if f.RegisterEvent then
    pcall(f.RegisterEvent, f, "TAXIMAP_OPENED")
    pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
    f:SetScript("OnEvent", function(_, ev)
      pcall(T.Refresh)
      if ev == "TAXIMAP_OPENED" then
        pcall(highlightTaxi)
        local here = GN.PlayerWorld()
        if here then local db = GN.DB(); db.taxiSeen = db.taxiSeen or {}; db.taxiSeen[here] = true end
        local n = 0
        for _ in pairs(T.Known()) do n = n + 1 end
        local chat = GN.Global("DEFAULT_CHAT_FRAME")
        if n > 0 and chat then chat:AddMessage("|cff66ccffGN:|r |cff40e660" .. string.format(L["%d Flight masters available for routing."], n) .. "|r") end
        local data = T.data
        local ts = GN.DB().taxiSeen or {}
        if data and chat then
          local missing = {}
          for _, m in ipairs({ 0, 1 }) do if not ts[m] then missing[#missing + 1] = m end end
          if #missing > 0 then chat:AddMessage("|cff66ccffGN:|r " .. string.format(L["Flight masters on %s are assumed available until you open a flight map there."], T.MapNames(missing))) end
        end
      end
    end)
  end
end
