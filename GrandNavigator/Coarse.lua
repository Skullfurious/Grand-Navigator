-- Grand Navigator coarse graph: one node per connected patch of walkable ground inside a 533 yd tile (a tile has several when a city, a plateau or a
-- valley floor is walled off from the rest of it), one edge per pair of patches joined by walkable polygons across a tile border.
-- Generated offline into CoarseData.lua (nodes) and CoarseVerts.lua (the patch each transport stop stands in). A node id is
-- tile index * 8 + patch number - 1. Steep polygons are not crossed when the patches are built (STEEP_SPAN below limits how much height a cluster of them
-- may span; it is set so high that the limit is off, because a wrong 'not joined' blocks real routes and the shortcut table decides the long ones).
--   Coarse.Path(map, from, to) -> list of node ids and the chain length, or nil, "disconnected" | "off_graph" when no walkable chain joins the two points (instant
--     "unreachable"); a third value says whether both ends are exact (their tiles were decoded or the stop is precomputed) or a guessed patch
--   Coarse.Corridor(path, ring) -> set of tile indices (the path's tiles widened by `ring`) for Search's opts.allow
--   Coarse.Distance(map, from, to) -> walking length estimate along the chain (yards), or nil when unreachable
--   Coarse.Connected(map, a, b) -> true / false / nil (unknown)
local GN = GrandNavigator
local floor, sqrt, abs, huge = math.floor, math.sqrt, math.abs, math.huge
local Coarse = { maps = {}, verts = {} }
GN.Coarse = Coarse
local T = 1600 / 3
local MIN_COMP, MAX_COMPS, STEEP_SPAN = 25, 8, 1e9 -- no span limit: Stormwind's stairs are steep clusters too and a wrong 'not joined' here blocks real routes; the shortcut table decides how far round a walk is
Coarse.MIN_COMP, Coarse.MAX_COMPS, Coarse.STEEP_SPAN = MIN_COMP, MAX_COMPS, STEEP_SPAN

-- Patches of a tile: of[p] = patch number (1..8) of polygon p, 0 for none; list[k] = { centre x, centre y, polygons }. Biggest patch first.
local cache = setmetatable({}, { __mode = "k" })
function Coarse.Comps(t)
  local hit = cache[t]
  if hit then return hit end
  local markPrev = GN.Mark("coarse patches")
  local M = GN.Mesh
  local P = t.np
  local ok, par, zs, cx, cy = {}, {}, {}, {}, {}
  for p = 1, P do if p % 32 == 0 then GN.Slice() end
    ok[p] = not M.Cliff(t, p)
    cx[p], cy[p] = M.Centre(t, p)
  end
  local function find(a) while par[a] ~= a do par[a] = par[par[a]]; a = par[a] end return a end
  -- clusters of steep polygons that rise or fall more than STEEP_SPAN: hillsides and walls
  local sp = {}
  for p = 1, P do if p % 32 == 0 then GN.Slice() end if ok[p] and M.Steep(t, p) then sp[p] = p; zs[p] = M.Height(t, p, cx[p], cy[p]) end end
  local function sfind(a) while sp[a] ~= a do sp[a] = sp[sp[a]]; a = sp[a] end return a end
  for p = 1, P do if p % 32 == 0 then GN.Slice() end
    if sp[p] then
      for k = t.ls[p], t.ls[p + 1] - 1 do
        local q = t.nb[k]
        if floor(q / 65536) == t.idx then
          q = q % 65536
          if sp[q] then local a, b = sfind(p), sfind(q); if a ~= b then sp[a] = b end end
        end
      end
    end
  end
  local lo, hi, spN = {}, {}, 0
  for p in pairs(sp) do
    spN = spN + 1
    if spN % 256 == 0 then GN.Slice() end
    local r = sfind(p)
    if not lo[r] or zs[p] < lo[r] then lo[r] = zs[p] end
    if not hi[r] or zs[p] > hi[r] then hi[r] = zs[p] end
  end
  for p in pairs(sp) do
    spN = spN + 1
    if spN % 256 == 0 then GN.Slice() end
    local r = sfind(p)
    if hi[r] - lo[r] > STEEP_SPAN then ok[p] = false end
  end
  for p = 1, P do if p % 128 == 0 then GN.Slice() end par[p] = p end
  for p = 1, P do if p % 128 == 0 then GN.Slice() end
    if ok[p] then
      for k = t.ls[p], t.ls[p + 1] - 1 do
        local q = t.nb[k]
        if floor(q / 65536) == t.idx then
          q = q % 65536
          if q >= 1 and q <= P and ok[q] then local a, b = find(p), find(q); if a ~= b then par[a] = b end end
        end
      end
    end
  end
  local size, first = {}, {}
  for p = 1, P do if p % 128 == 0 then GN.Slice() end
    if ok[p] then
      local r = find(p)
      size[r] = (size[r] or 0) + 1
      if not first[r] or p < first[r] then first[r] = p end
    end
  end
  local roots = {}
  for r, n in pairs(size) do if n >= MIN_COMP then roots[#roots + 1] = r end end
  table.sort(roots, function(a, b) if size[a] ~= size[b] then return size[a] > size[b] end return first[a] < first[b] end)
  local label, list = {}, {}
  for i = 1, math.min(#roots, MAX_COMPS) do label[roots[i]] = i; list[i] = { 0, 0, 0 } end
  local of = {}
  for p = 1, P do if p % 128 == 0 then GN.Slice() end
    local k = ok[p] and label[find(p)] or 0
    of[p] = k
    if k > 0 then local e = list[k]; e[1], e[2], e[3] = e[1] + cx[p], e[2] + cy[p], e[3] + 1 end
  end
  for _, e in ipairs(list) do e[1], e[2] = e[1] / e[3], e[2] / e[3] end
  hit = { of = of, list = list }
  cache[t] = hit
  GN.Mark(markPrev)
  return hit
end

function Coarse.Register(data)
  for map, m in pairs(data) do
    local adj = {}
    for k in pairs(m.nodes) do adj[k] = {} end
    for a, list in pairs(m.edges) do
      for _, b in ipairs(list) do
        adj[a][#adj[a] + 1] = b
        adj[b][#adj[b] + 1] = a
      end
    end
    -- connected components: two points in different components cannot be joined on foot
    local comp, n = {}, 0
    for k in pairs(m.nodes) do
      if not comp[k] then
        n = n + 1
        comp[k] = n
        local stack = { k }
        while #stack > 0 do
          local a = table.remove(stack)
          for _, b in ipairs(adj[a]) do
            if not comp[b] then comp[b] = n; stack[#stack + 1] = b end
          end
        end
      end
    end
    Coarse.maps[map] = { nodes = m.nodes, adj = adj, comp = comp }
  end
end

-- the patch each transport stop stands in, precomputed: Coarse.verts[map]["x:y"] = node id
function Coarse.RegisterVerts(data) for map, v in pairs(data) do Coarse.verts[map] = v end end
function Coarse.VertKey(x, y) return floor(x + 0.5) .. ":" .. floor(y + 0.5) end

local function tileIdx(x, y) return (31 - floor(x / T)) * 64 + (31 - floor(y / T)) end

-- nearest node (by patch centre) in the point's tile, else within two tiles
local function nearNode(m, x, y)
  local idx = tileIdx(x, y)
  local r, c = floor(idx / 64), idx % 64
  local best, bd = nil, huge
  for dr = -2, 2 do
    for dc = -2, 2 do
      local base = ((r + dr) * 64 + (c + dc)) * 8
      for k = 0, 7 do
        local nd = m.nodes[base + k]
        if nd then
          local d = (nd[1] - x) ^ 2 + (nd[2] - y) ^ 2 + ((dr ~= 0 or dc ~= 0) and 1 or 0)
          if d < bd then best, bd = base + k, d end
        end
      end
    end
  end
  return best
end

-- the node a point belongs to: the patch of the polygon it stands on (a tile that is not decoded yet is loaded when `load`, inside a job), else the nearest node
local function nodeFor(m, map, p, load)
  if p.cn ~= nil then return p.cn or nil end
  local x, y = p.x, p.y
  local verts = Coarse.verts[map]
  local node = verts and verts[Coarse.VertKey(x, y)]
  if node and m.nodes[node] then return node, true end
  local Mesh = GN.Mesh
  local idx = tileIdx(x, y)
  local r, c = floor(idx / 64), idx % 64
  local t = load and Mesh.Tile(map, r, c) or Mesh.Peek(map, r, c)
  if t then
    local comps = Coarse.Comps(t)
    local list = Mesh.Candidates(map, x, y, p.z, 0)
    if #list == 0 and load then list = Mesh.Candidates(map, x, y, p.z, 12) end
    for _, cd in ipairs(list) do
      if floor(cd.gid / 65536) == idx then
        local k = comps.of[cd.gid % 65536]
        if k and k > 0 and m.nodes[idx * 8 + k - 1] then return idx * 8 + k - 1, true end
      end
    end
  end
  -- a guess (tile not decoded yet): never cached on the point, or a later exact lookup would reuse the wrong patch
  return nearNode(m, x, y), false
end

-- Chain length (yards, along patch centres) from a's patch to b's: nil when unknown, false when they are not joined on foot. One Dijkstra per source
-- patch, kept.
function Coarse.NodeDist(map, a, b, load)
  local m = Coarse.maps[map]
  if not m then return nil end
  local s, sx = nodeFor(m, map, a, load)
  local e, ex = nodeFor(m, map, b, load)
  if not s or not e then return nil end
  if sx then a.cn = s end
  if ex then b.cn = e end
  if m.comp[s] ~= m.comp[e] then return false end
  m.dist = m.dist or {}
  local dist = m.dist[s]
  if not dist then
    dist = { [s] = 0 }
    local heap, n = { { 0, s } }, 1
    local done, pops = {}, 0
    while n > 0 do
      pops = pops + 1
      if pops % 64 == 0 then GN.Slice() end
      -- binary heap pop
      local top = heap[1]
      heap[1] = heap[n]; heap[n] = nil; n = n - 1
      local i = 1
      while true do
        local l, r, sm = i * 2, i * 2 + 1, i
        if l <= n and heap[l][1] < heap[sm][1] then sm = l end
        if r <= n and heap[r][1] < heap[sm][1] then sm = r end
        if sm == i then break end
        heap[i], heap[sm] = heap[sm], heap[i]; i = sm
      end
      local d, u = top[1], top[2]
      if not done[u] then
        done[u] = true
        local nu = m.nodes[u]
        for _, v in ipairs(m.adj[u]) do
          local nv = m.nodes[v]
          local nd = d + sqrt((nu[1] - nv[1]) ^ 2 + (nu[2] - nv[2]) ^ 2)
          if not dist[v] or nd < dist[v] then
            dist[v] = nd
            n = n + 1; heap[n] = { nd, v }
            local j = n
            while j > 1 and heap[floor(j / 2)][1] > heap[j][1] do heap[j], heap[floor(j / 2)] = heap[floor(j / 2)], heap[j]; j = floor(j / 2) end
          end
        end
      end
    end
    m.dist[s] = dist
  end
  return dist[e] or false
end

function Coarse.Has(map) return Coarse.maps[map] ~= nil end

function Coarse.Path(map, from, to, load)
  local m = Coarse.maps[map]
  if not m then return nil, "no_coarse" end
  local s, sExact = nodeFor(m, map, from, load)
  local e, eExact = nodeFor(m, map, to, load)
  if not s or not e then return nil, "off_graph" end
  local exact = sExact and eExact and true or false -- false: an end is a guess (its tile is not decoded), and a walled-off patch there may have been picked
  if m.comp[s] ~= m.comp[e] then return nil, "disconnected", exact end
  -- A* over tile centres (parallel-array binary min-heap)
  local ex, ey = m.nodes[e][1], m.nodes[e][2]
  local nsx, nsy = m.nodes[s][1] - ex, m.nodes[s][2] - ey
  local g, parent, closed = { [s] = 0 }, {}, {}
  local hk, hf, hn = { s }, { sqrt(nsx * nsx + nsy * nsy) }, 1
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
    local rk = hk[1]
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
    return rk
  end
  GN.Mark("coarse A*")
  local pops = 0
  while hn > 0 do
    pops = pops + 1
    if pops % 32 == 0 then GN.Slice() end
    local a = pop()
    if a == e then
      local path, k = {}, e
      while k do table.insert(path, 1, k); k = parent[k] end
      return path, g[e], exact
    end
    if not closed[a] then
      closed[a] = true
      local na = m.nodes[a]
      local nax, nay = na[1], na[2]
      for _, b in ipairs(m.adj[a]) do
        if not closed[b] then
          local nb = m.nodes[b]
          local dx, dy = nax - nb[1], nay - nb[2]
          local ng = g[a] + sqrt(dx * dx + dy * dy)
          if not g[b] or ng < g[b] then
            g[b], parent[b] = ng, a
            local hx, hy = nb[1] - ex, nb[2] - ey
            push(b, ng + sqrt(hx * hx + hy * hy))
          end
        end
      end
    end
  end
  return nil, "disconnected", exact
end

function Coarse.Distance(map, from, to)
  local p, d = Coarse.Path(map, from, to)
  if not p then return nil end
  return d
end

function Coarse.Corridor(path, ring)
  local set = {}
  ring = ring or 1
  for _, id in ipairs(path) do
    local k = floor(id / 8)
    local r, c = floor(k / 64), k % 64
    for dr = -ring, ring do
      for dc = -ring, ring do set[(r + dr) * 64 + (c + dc)] = true end
    end
  end
  return set
end

-- true when some tile with walkable ground lies within two tiles of the point
function Coarse.NodeNear(map, p)
  local m = Coarse.maps[map]
  return m ~= nil and nearNode(m, p.x, p.y) ~= nil
end
