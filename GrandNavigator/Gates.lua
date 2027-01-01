-- Grand Navigator shortcut table: precomputed crossings between neighbouring 533 yd tiles ("gates") and the precomputed walking distance between every pair of
-- gates of a tile (GateData.lua, generated offline). Gates.Plan(map, from, to) runs A* over that graph and returns the chain of tiles and gates
-- of a near-shortest walk, with its length, in well under a millisecond per hundred gates. Search.Find confines its polygon search to that chain.
local GN = GrandNavigator
local floor, sqrt, huge = math.floor, math.sqrt, math.huge
local Gates = { maps = {} }
GN.Gates = Gates
local T = 1600 / 3
local WINDOW = 700    -- yards of route re-searched at a time when smoothing a stitched route
local START_DETOUR = 1.25 -- straight line to a gate inside a tile, times this
Gates.REFINE = "full"  -- how a stitched route is smoothed: "full" (every 700 yd window, twice) or "borders" (only round each gate); opts.refine overrides it
Gates.BORDER_YD = 120  -- yards of route either side of a gate that the "borders" smoothing searches again

local function legWetYards(str)
  if not str or not str:find("w", 1, true) then return 0 end
  local wet, px, py, pw = 0, nil, nil, false
  for x, y, _, flag in string.gmatch(str, "([%-%d%.]+),([%-%d%.]+),([%-%d%.]+)(%a?)[;]?") do
    local nx, ny, nw = tonumber(x), tonumber(y), flag == "w"
    if px and (pw or nw) then
      local dx, dy = nx - px, ny - py
      wet = wet + sqrt(dx * dx + dy * dy)
    end
    px, py, pw = nx, ny, nw
  end
  return wet
end

function Gates.Register(data)
  for map, m in pairs(data) do
    local adj, radj, byTile = {}, {}, {}
    for i = 1, #m.gates do adj[i] = {}; radj[i] = {} end
    for tile, e in pairs(m.tiles) do
      local ids, d, ps = e[1], e[2], e[3]
      local k = #ids
      byTile[tile] = ids
      for i = 1, k do
        for j = 1, k do
          local c = d[(i - 1) * k + j]
          if i ~= j and c >= 0 then
            local wet = ps and legWetYards(ps[(i - 1) * k + j]) or 0
            local l = adj[ids[i]]
            l[#l + 1] = { ids[j], c, tile, wet > 0 and wet or nil }
            local rl = radj[ids[j]]
            rl[#rl + 1] = { ids[i], c }
          end
        end
      end
    end
    local paths, pos = {}, {}
    for tile, e in pairs(m.tiles) do
      paths[tile] = e[3] or {}
      local pm = {}
      for i, id in ipairs(e[1]) do pm[id] = i end
      pos[tile] = pm
    end
    Gates.maps[map] = { gates = m.gates, adj = adj, radj = radj, byTile = byTile, paths = paths, pos = pos }
  end
end

local loadTried
local function ensure()
  if next(Gates.maps) or loadTried then return end
  loadTried = true
  GN.LoadAddon("GrandNavigator_Data_Gates")
end
function Gates.Has(map) ensure(); return Gates.maps[map] ~= nil end
local function tileIdx(x, y) return (31 - floor(x / T)) * 64 + (31 - floor(y / T)) end

-- -> { tiles = {idx...}, gates = {id...}, length = yards } or nil, reason ("same_tile" when both points share a tile: no chain needed)
function Gates.Plan(map, from, to, ban, opts)
  ban = ban or {}
  ensure()
  local m = Gates.maps[map]
  if not m then return nil, "no_gates" end
  local swim = (opts and opts.swim) or 5.5
  local wetMult = swim > 1 and (swim - 1) or 0
  local noWater = opts and opts.noWater
  local Hazards = GN.Hazards
  local hz = Hazards and Hazards.For(map, from, to, opts)
  local ts, te = tileIdx(from.x, from.y), tileIdx(to.x, to.y)
  if ts == te then return nil, "same_tile" end
  local gs, ge = m.byTile[ts], m.byTile[te]
  if not gs or not ge then return nil, "off_graph" end
  local isGoal = {}
  local tx, ty = to.x, to.y
  for _, id in ipairs(ge) do
    local g = m.gates[id]
    if not ban[id] then
      local dx, dy = g[1] - tx, g[2] - ty
      isGoal[id] = sqrt(dx * dx + dy * dy) * START_DETOUR
    end
  end
  local dist, parent, via, closed = {}, {}, {}, {}
  local hk, hf, hn = {}, {}, 0
  local function push(id, fv)
    hn = hn + 1
    local i = hn
    while i > 1 do
      local p = floor(i / 2)
      if hf[p] <= fv then break end
      hk[i], hf[i] = hk[p], hf[p]
      i = p
    end
    hk[i], hf[i] = id, fv
  end
  local function pop()
    local rk, rf = hk[1], hf[1]
    local k, fv = hk[hn], hf[hn]
    hk[hn], hf[hn] = nil, nil
    hn = hn - 1
    if hn > 0 then
      local i = 1
      while true do
        local c = i * 2
        if c > hn then break end
        if c < hn and hf[c + 1] < hf[c] then c = c + 1 end
        if hf[c] >= fv then break end
        hk[i], hf[i] = hk[c], hf[c]
        i = c
      end
      hk[i], hf[i] = k, fv
    end
    return rk, rf
  end
  local function h(id) local g = m.gates[id]; local dx, dy = g[1] - tx, g[2] - ty; return sqrt(dx * dx + dy * dy) end
  for _, id in ipairs(gs) do if not ban[id] then
    local g = m.gates[id]
    local dx, dy = g[1] - from.x, g[2] - from.y
    local d0 = sqrt(dx * dx + dy * dy) * START_DETOUR
    dist[id] = d0
    via[id] = ts
    push(id, d0 + h(id))
  end end
  local bestTotal, bestGate = huge, nil
  local pops = 0
  while hn > 0 do
    pops = pops + 1
    if pops % 16 == 0 then GN.Slice() end
    local a, bf = pop()
    if bf >= bestTotal then break end
    if not closed[a] then
      closed[a] = true
      if isGoal[a] and dist[a] + isGoal[a] < bestTotal then bestTotal, bestGate = dist[a] + isGoal[a], a end
      for _, e in ipairs(m.adj[a]) do
        local b = e[1]
        local wet = e[4]
        if not closed[b] and not (noWater and wet) then
          local hzPen = 0
          if hz and hz.byTile[e[3]] then
            local tile = e[3]
            local pm = m.pos[tile]
            local pi, pj = pm and pm[a], pm and pm[b]
            local str = (pi and pj) and m.paths[tile][(pi - 1) * #m.byTile[tile] + pj] or nil
            hzPen = Hazards.LegPenalty(hz, tile, m.gates[a], m.gates[b], str)
          end
          local nd = dist[a] + e[2] + (wet and wet * wetMult or 0) + hzPen
          if not dist[b] or nd < dist[b] then
            dist[b], parent[b], via[b] = nd, a, e[3]
            push(b, nd + h(b))
          end
        end
      end
    end
  end
  if not bestGate then return nil, "disconnected" end
  local gl, tl, k = {}, { te }, bestGate
  while k do table.insert(gl, 1, k); table.insert(tl, 1, via[k]); k = parent[k] end
  -- tiles along the chain (consecutive duplicates dropped)
  local tiles, last = {}, nil
  for _, t in ipairs(tl) do if t ~= last then tiles[#tiles + 1] = t; last = t end end
  -- a gate joins two tiles: add the far side of each gate too
  local seen, out = {}, {}
  local function add(t) if not seen[t] then seen[t] = true; out[#out + 1] = t end end
  for _, t in ipairs(tiles) do add(t) end
  for _, id in ipairs(gl) do add(m.gates[id][3]); add(m.gates[id][4]) end
  -- the precomputed legs between consecutive gates: leg k runs gate k -> gate k+1 inside tile legTile[k]
  local legTile = {}
  for k = 2, #gl do legTile[k - 1] = via[gl[k]] end
  return { tiles = out, gates = gl, length = bestTotal, legTile = legTile, startTile = ts, goalTile = te }
end

-- the chain's tiles widened by `ring` tiles, as a set for Search's opts.allow
function Gates.Corridor(plan, ring)
  local set = {}
  ring = ring or 0
  for _, k in ipairs(plan.tiles) do
    local r, c = floor(k / 64), k % 64
    for dr = -ring, ring do for dc = -ring, ring do set[(r + dr) * 64 + (c + dc)] = true end end
  end
  return set
end

local function decode(str, into)
  for x, y, z, flag in string.gmatch(str, "([%-%d%.]+),([%-%d%.]+),([%-%d%.]+)(%a?)[;]?") do
    local p = { x = tonumber(x), y = tonumber(y), z = tonumber(z), wet = (flag == "w") or nil }
    if flag == "d" then p.kind = "drop" elseif flag == "l" then p.kind = "land" end
    -- a point has one flag letter, so a landing in water carries "w" and loses its "l" (84 of the 808 drops in the data): the point after a drop is its landing
    local prev = into[#into]
    if prev and prev.kind == "drop" and not p.kind then p.kind = "land" end
    into[#into + 1] = p
  end
end

-- Whether a re-searched window beats the stitched stretch in route cost (respecting style, roads and uphill comfort), falling back to 2D length.
local function betterWindow(map, pts, a, b, oldLen, newPts, newLen, opts)
  local S = GN.Search
  if S and S.PathCost then
    local sub = {}
    for q = a, b do sub[#sub + 1] = pts[q] end
    local cOld = S.PathCost(map, sub, opts)
    local cNew = S.PathCost(map, newPts, opts)
    if cOld and cNew then return cNew < cOld * 0.97 end
  end
  return newLen < oldLen * 0.97
end

-- Route from the precomputed table: a real search from the start to the first gate and from the last gate to the goal (each inside one tile pair), with the precomputed
-- paths between. Returns a Search.Find style result, or nil, reason when the table cannot answer (the caller then searches normally). With opts.quick the route
-- stops at the last gate and is not smoothed: it costs one short search, and is marked provisional, with .left the straight yards from its end to the goal.
local function routeWith(map, from, to, opts, plan)
  local m = Gates.maps[map]
  local S = GN.Search
  local g1, gn = m.gates[plan.gates[1]], m.gates[plan.gates[#plan.gates]]
  local function ends(gt, tile)  -- poly id of gate gt on the side of `tile`
    return tile * 65536 + (gt[3] == tile and gt[5] or gt[6])
  end
  local base = {
    noCoarse = true, steepUp = opts and opts.steepUp, limit = opts and opts.limit, cliffs = opts and opts.cliffs,
    noWater = opts and opts.noWater, swim = opts and opts.swim, faction = opts and opts.faction,
    live = opts and opts.live, avoidEnemies = opts and opts.avoidEnemies, hold = opts and opts.hold,
    style = opts and opts.style, comfort = opts and opts.comfort, roads = opts and opts.roads, strictSteep = opts and opts.strictSteep,
  }
  local function o(over)
    local c = {}
    for k, v in pairs(base) do c[k] = v end
    for k, v in pairs(over) do c[k] = v end
    return c
  end
  local function ring(tile, extra)
    local set = Gates.Corridor({ tiles = { tile } }, 1)
    for _, t in ipairs(extra) do set[t] = true end
    return set
  end
  local first = S.Find(map, from, { x = g1[1], y = g1[2] }, o({ fromPolys = opts and opts.fromPolys, toPolys = { ends(g1, plan.startTile) }, limit = 20000, allow = ring(plan.startTile, { g1[3], g1[4] }) }))
  if not first.ok then return nil, "first_leg" end
  local pts, length, len3d, climbs, exp = {}, 0, 0, first.climbs or 0, first.expansions or 0
  for _, p in ipairs(first.points) do pts[#pts + 1] = p end
  length, len3d = first.length, first.length3d or first.length
  local joins = { #pts } -- the route points that are gates: where the stitched route crosses from one tile to the next
  for k = 1, #plan.gates - 1 do
    local tile = plan.legTile[k]
    local pm = m.pos[tile]
    local i, j = pm[plan.gates[k]], pm[plan.gates[k + 1]]
    local n = #m.byTile[tile]
    local str = m.paths[tile][(i - 1) * n + j]
    if not str then return nil, "leg_missing" end
    local seg = {}
    decode(str, seg)
    for _, p in ipairs(seg) do pts[#pts + 1] = p end
    joins[#joins + 1] = #pts
    for q = 2, #seg do
      local dx, dy, dz = seg[q].x - seg[q - 1].x, seg[q].y - seg[q - 1].y, seg[q].z - seg[q - 1].z
      length = length + math.sqrt(dx * dx + dy * dy)
      len3d = len3d + math.sqrt(dx * dx + dy * dy + dz * dz)
    end
    GN.Slice()
  end
  if opts and opts.quick then
    local res = {}
    for k, v in pairs(first) do res[k] = v end
    local e = pts[#pts]
    res.points, res.length, res.length3d, res.cost, res.expansions = pts, length, len3d, length, exp
    res.provisional, res.stitched, res.finish = true, true, nil
    res.left = sqrt((e.x - to.x) ^ 2 + (e.y - to.y) ^ 2)
    return res
  end
  local last = S.Find(map, { x = gn[1], y = gn[2] }, to, o({ toPolys = opts and opts.toPolys, fromPolys = { ends(gn, plan.goalTile) }, limit = 20000, allow = ring(plan.goalTile, { gn[3], gn[4] }) }))
  if not last.ok then return nil, "last_leg" end
  for _, p in ipairs(last.points) do pts[#pts + 1] = p end
  length, len3d = length + last.length, len3d + (last.length3d or last.length)
  climbs, exp = climbs + (last.climbs or 0), exp + (last.expansions or 0)
  -- The precomputed legs run from gate to gate, so the stitched route zigzags across tile borders. Re-search short windows of it (inside the chain's tiles
  -- plus a ring) and keep a window's new path where it is clearly shorter. Windows holding a drop are left alone.
  local allow = Gates.Corridor(plan, 1)
  local function dist(p, q) return sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2) end
  local verified
  local mode = opts and opts.refine or Gates.REFINE
  if mode == "borders" then
    -- Only the stretch round each gate is searched again (BORDER_YD of route either side of it, to the next route point): a precomputed leg is a searched
    -- path already, and what the stitching gets wrong is where the route crosses a tile border. Windows that meet are one window; a drop is never inside one.
    local n, R = #pts, Gates.BORDER_YD
    local wins = {}
    for _, j in ipairs(joins) do
      if not pts[j].kind then
        local a, b, run = j, j, 0
        while a > 1 and run < R and not pts[a - 1].kind do run = run + dist(pts[a - 1], pts[a]); a = a - 1 end
        run = 0
        while b < n and run < R and not pts[b + 1].kind do run = run + dist(pts[b], pts[b + 1]); b = b + 1 end
        local lw = wins[#wins]
        if lw and a <= lw[2] then lw[2] = math.max(lw[2], b) else wins[#wins + 1] = { a, b } end
      end
    end
    local out, at = {}, 1
    for _, w in ipairs(wins) do
      local a, b = w[1], w[2]
      for q = at, a - 1 do out[#out + 1] = pts[q] end
      local old = 0
      for q = a + 1, b do old = old + dist(pts[q - 1], pts[q]) end
      local r = b >= a + 2 and S.Find(map, { x = pts[a].x, y = pts[a].y, z = pts[a].z }, { x = pts[b].x, y = pts[b].y, z = pts[b].z },
        o({ allow = allow, limit = 6000, steepUp = false }))
      if r and r.ok and betterWindow(map, pts, a, b, old, r.points, r.length, base) then
        for _, p in ipairs(r.points) do out[#out + 1] = p end
        exp = exp + (r.expansions or 0)
        length = length - old + r.length
        len3d = len3d - old + (r.length3d or r.length)
      else
        for q = a, b do out[#out + 1] = pts[q] end
      end
      at = b + 1
      GN.Slice()
    end
    for q = at, n do out[#out + 1] = pts[q] end
    pts = out
    -- every stretch that leaves the mesh is searched again too, last first so the earlier indices stay valid: a route that is handed out must be walkable
    local au = GN.Audit and GN.Audit.Path(map, pts)
    if au and au.off > 0 then
      for k = #au.segments, 1, -1 do
        local sg = au.segments[k]
        if sg.off > 0 then
          local res = Gates.Polish(map, pts, math.max(1, sg.i - 1), base)
          if res and res.points then
            local new = {}
            for q = 1, res.b - res.span - 1 do new[#new + 1] = pts[q] end
            for _, p in ipairs(res.points) do new[#new + 1] = p end
            for q = res.b + 1, #pts do new[#new + 1] = pts[q] end
            pts = new
            length, len3d = length - res.saved, len3d - res.saved
          end
        end
      end
    end
    -- One bad height transition can spoil dozens of subsequent samples. Repair the
    -- whole run once, working backwards so earlier point indices remain valid.
    verified = au and (au.off == 0 and au or GN.Audit.Path(map, pts))
    if verified and verified.off > 0 then
      local segs = verified.segments
      local k = #segs
      while k > 0 do
        local b = segs[k].i + 1
        if segs[k].off > 0 then
          while k > 1 and segs[k-1].i + 1 == segs[k].i and segs[k-1].off > 0 do k = k - 1 end
          local a = segs[k].i
          local old, old3, plain = 0, 0, not pts[a].kind
          for q = a + 1, b do
            local d = dist(pts[q-1], pts[q])
            old, old3 = old + d, old3 + sqrt(d*d + (pts[q].z - pts[q-1].z)^2)
            if pts[q].kind then plain = false end
          end
          if plain and old <= WINDOW then
            -- Retry without the suspect interior corner. Never ban a polygon globally.
            local ban = {}
            if b > a + 1 then
              local p = pts[a+1]
              for _, c in ipairs(GN.Mesh.Candidates(map, p.x, p.y, p.z, 0)) do
                if math.abs(c.z - p.z) < 1 then ban[c.gid] = true end
              end
            end
            local r = S.Find(map, pts[a], pts[b], o({ ban = ban, limit = 6000, steepUp = false, single = true }))
            if r.ok and not r.partial and not r.jump and #r.points >= 2
              and dist(pts[a], r.points[1]) < 0.5 and dist(pts[b], r.points[#r.points]) < 0.5 then
              r.points[1], r.points[#r.points] = pts[a], pts[b]
              local check = GN.Audit.Path(map, r.points)
              if check.off == 0 and check.cornerGap < 2 then
                local new = {}
                for q = 1, a-1 do new[#new+1] = pts[q] end
                for _, p in ipairs(r.points) do new[#new+1] = p end
                for q = b+1, #pts do new[#new+1] = pts[q] end
                pts, verified = new, nil
                length, len3d = length - old + r.length, len3d - old3 + (r.length3d or r.length)
                exp = exp + (r.expansions or 0)
              end
            end
          end
        end
        k = k - 1
        GN.Slice()
      end
    end
  end
  for pass = 1, mode == "borders" and 0 or 2 do
    local out, a = {}, 1
    local n = #pts
    local shift = pass == 2 and WINDOW / 2 or 0
    local first = true
    while a <= n do
      local b, run, hasDrop = a, 0, false
      local want = first and shift > 0 and shift or WINDOW
      first = false
      while b < n and run < want do
        b = b + 1
        run = run + dist(pts[b - 1], pts[b])
        if pts[b - 1].kind == "drop" or pts[b].kind == "land" or pts[b].kind == "drop" then hasDrop = true end
      end
      local replaced = false
      if b > a + 2 and not hasDrop and pts[a].kind ~= "land" then
        local old = 0
        for q = a + 1, b do old = old + dist(pts[q - 1], pts[q]) end
        local r = S.Find(map, { x = pts[a].x, y = pts[a].y, z = pts[a].z }, { x = pts[b].x, y = pts[b].y, z = pts[b].z },
          o({ allow = allow, limit = 6000, steepUp = false }))
        if r.ok and betterWindow(map, pts, a, b, old, r.points, r.length, base) then
          for q, p in ipairs(r.points) do if q > 1 or #out == 0 then out[#out + 1] = p end end
          exp = exp + (r.expansions or 0)
          length = length - old + r.length
          len3d = len3d - old + (r.length3d or r.length)
          replaced = true
        end
      end
      if not replaced then
        for q = a, b do if q > a or #out == 0 then out[#out + 1] = pts[q] end end
      end
      a = b
      if a >= n then break end
    end
    pts = out
  end
  local res = {}
  for k, v in pairs(first) do res[k] = v end
  res.points, res.length, res.length3d, res.cost, res.climbs, res.expansions = pts, length, len3d, length, climbs, exp
  res.to, res.snapTo, res.toLayers = last.to, last.snapTo, last.toLayers
  if opts and opts.audit ~= false then res.audit = verified end
  res.stitched = true
  res.rough = mode == "borders" or nil -- smoothed round its gates only: Gates.Polish does the rest, a stretch at a time
  return res
end

-- Searches again the stretch of a route that starts at point a: up to WINDOW yards of it, ending before a drop or a lift. Returns { b = the index the stretch ends
-- at, points = the new points for a..b when they improve route comfort/cost by at least 3% or the old ones leave the mesh and the new ones less so (else nil), span = b - a, saved = the yards they save }, or nil when nothing is left to search from a
-- on or the arguments are not a route. Run it inside GN.Run.
function Gates.Polish(map, pts, a, opts)
  if not GN.GoodNumber(map) or type(pts) ~= "table" or not GN.GoodNumber(a) then return nil end
  local function good(p) return type(p) == "table" and GN.GoodXY(p.x, p.y) and (p.z == nil or GN.GoodNumber(p.z)) end
  local n = #pts
  a = math.max(1, floor(a))
  while a < n and good(pts[a]) and pts[a].kind do a = a + 1 end
  if a >= n or not good(pts[a]) then return nil end
  local b, run = a, 0
  while b < n and run < WINDOW and good(pts[b + 1]) and not pts[b + 1].kind do
    run = run + sqrt((pts[b + 1].x - pts[b].x) ^ 2 + (pts[b + 1].y - pts[b].y) ^ 2)
    b = b + 1
  end
  if b < a + 2 then return { b = a + 1 } end
  local po = {
    live = opts and opts.live, noCoarse = true, limit = 6000, steepUp = false,
    style = opts and opts.style, comfort = opts and opts.comfort, roads = opts and opts.roads,
    strictSteep = opts and opts.strictSteep, faction = opts and opts.faction, avoidEnemies = opts and opts.avoidEnemies,
  }
  local r = GN.Search.Find(map, { x = pts[a].x, y = pts[a].y, z = pts[a].z }, { x = pts[b].x, y = pts[b].y, z = pts[b].z }, po)
  if not (r.ok and not r.partial) then return { b = b } end
  -- a stretch that leaves the mesh (the stored legs are quantised, and the stitching joins them at the gates) is replaced even when the new one is not cheaper
  if not betterWindow(map, pts, a, b, run, r.points, r.length, po) then
    local off = 0
    if GN.Audit then
      local sub = {}
      for i = a, b do sub[#sub + 1] = pts[i] end
      off = GN.Audit.Path(map, sub).off
      if off == 0 or GN.Audit.Path(map, r.points).off >= off then return { b = b } end
    else
      return { b = b }
    end
  end
  if GN.Audit and GN.Audit.Path(map, r.points).off > 0 then return { b = b } end
  return { b = b, span = b - a, points = r.points, saved = run - r.length }
end

-- Tries the cheapest chain; when its first or last stretch cannot be walked (the gate lies across a cliff or river from where you stand), that gate is dropped
-- and the next chain is tried, up to six times.
function Gates.Route(map, from, to, opts)
  local ban = {}
  for _ = 1, 6 do
    local plan, why = Gates.Plan(map, from, to, ban, opts)
    if not plan then return nil, why end
    local res, fail = routeWith(map, from, to, opts, plan)
    if res then return res end
    if fail == "first_leg" then ban[plan.gates[1]] = true
    elseif fail == "last_leg" then ban[plan.gates[#plan.gates]] = true
    else return nil, fail end
  end
  return nil, "no_chain"
end
