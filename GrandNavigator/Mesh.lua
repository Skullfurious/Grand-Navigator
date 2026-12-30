-- Grand Navigator mesh: decodes tile blocks (generated offline) into polygons, links and drops, and answers where a point stands.
-- A tile is a 533 yd tile of the world map: x in ((31 - r) T, (32 - r) T], T = 1600/3, likewise y with c. Polygons are Detour's own,
-- convex, in the game frame; a polygon id (gid) is tileIndex * 65536 + local index, tileIndex = r * 64 + c.

local GN = GrandNavigator
local Mesh = GN.Mesh
local floor, sqrt, abs, huge, byte, min, max = math.floor, math.sqrt, math.abs, math.huge, string.byte, math.min, math.max

local T = 1600 / 3
local CS = T / 2000
local CH = 0.5
local Q = 16
local BUCKET = 16
local GID = 65536

Mesh.T = T
Mesh.maxTiles = 14 -- decoded tiles kept over all maps (about 9 MB each); older unpinned ones go first
local maps = {}   -- map -> { tiles = { ["r_c"] = base64 zlib }, build, recipe }
local loaded = {} -- map -> { [r * 64 + c] = tile }
local pending = {} -- "map:r_c" -> true while a decode is in progress
local pins = {}   -- "map:r_c" -> count of operations using it
local tick = 0
local order = {}  -- map -> number of tiles loaded (for the cache cap)

-- A map's tiles come from one data addon (Mesh.regions, generated into Regions.lua), made of one file per block of tiles; each file registers its own
-- tiles and Register merges them.
function Mesh.Register(map, data)
  local m = maps[map]
  if not m then maps[map] = data; data.tiles = data.tiles or {}; return end
  for k, v in pairs(data.tiles or {}) do m.tiles[k] = v end
end

Mesh.regions = Mesh.regions or {} -- map -> { addon, size, build, recipe, blocks = { ["br_bc"] = true } }
local mapTried = {} -- map -> true once its data addon has been asked for (a missing or disabled one is not asked again)

-- Loads a map's data addon, once: the client reads and runs every block file of it in this one call, so it is one hitch (30 to 60 ms for a block of
-- 6 to 12 MB, over half a second for the continent). Preload.Now asks for it while a loading screen hides that. Returns true when the map has data.
function Mesh.LoadMap(map)
  local rg = GN.GoodNumber(map) and Mesh.regions[map]
  if not rg then return false end
  if not mapTried[map] then
    mapTried[map] = true
    GN.LoadAddon(rg.addon)
  end
  return true
end

-- Whether the map's data addon has been asked for (loaded or tried).
function Mesh.MapTried(map) return mapTried[map] == true end

-- Loads the data addon that holds tile (r, c), once. True when the tile's block exists in the data.
local function ensure(map, r, c)
  local rg = Mesh.regions[map]
  if not rg then return false end
  if not rg.blocks[floor(r / rg.size) .. "_" .. floor(c / rg.size)] then return false end
  Mesh.LoadMap(map)
  return true
end

-- Whether the map has data. The data addon itself loads when a tile is first needed (or Preload loads it), not here.
function Mesh.Has(map)
  if not GN.GoodNumber(map) then return false end -- NaN as a table key misbehaves in the client
  return Mesh.regions[map] ~= nil or maps[map] ~= nil
end

function Mesh.Info(map)
  local rg = Mesh.regions[map]
  if rg then
    local m = maps[map]
    return { build = rg.build, recipe = rg.recipe, tiles = m and m.tiles or {}, regions = rg }
  end
  return maps[map]
end

function Mesh.TileOf(x, y) return 31 - floor(x / T), 31 - floor(y / T) end

function Mesh.HasTile(map, r, c)
  if not (GN.GoodNumber(map) and GN.GoodNumber(r) and GN.GoodNumber(c)) then return false end
  if Mesh.Has(map) then ensure(map, r, c) end
  local m = maps[map]
  return m and m.tiles[r .. "_" .. c] ~= nil or false
end

-- Decoding ----------------------------------------------------------------------------------------------------------

-- Spatial buckets (BUCKET yd) over each polygon's box: built when a tile is first asked where a point stands (Mesh.Candidates, the overlay), not
-- when it is decoded: a search that only walks through a tile never needs them.
function Mesh.Buckets(t)
  local bk = t.bk
  if bk then return bk end
  local markPrev = GN.Mark("tile buckets")
  bk = {}
  local ps, pi, vx, vy, xmin, ymin = t.ps, t.pi, t.vx, t.vy, t.xmin, t.ymin
  for p = 1, t.np do
    local lox, hix, loy, hiy = huge, -huge, huge, -huge
    for j = ps[p], ps[p + 1] - 1 do
      local v = pi[j]
      local x, y = vx[v], vy[v]
      if x < lox then lox = x end
      if x > hix then hix = x end
      if y < loy then loy = y end
      if y > hiy then hiy = y end
    end
    local b0x, b1x = floor((lox - xmin) / BUCKET), floor((hix - xmin) / BUCKET)
    local b0y, b1y = floor((loy - ymin) / BUCKET), floor((hiy - ymin) / BUCKET)
    for bx = b0x, b1x do
      for by = b0y, b1y do
        local key = bx * 64 + by
        local list = bk[key]
        if not list then bk[key] = { p } else list[#list + 1] = p end
      end
    end
    if p % 64 == 0 then GN.Slice() end
  end
  t.bk = bk
  GN.Mark(markPrev)
  return bk
end

-- The shared edge of link k (an index into the tile's nb): x1, y1, x2, y2, and the heights at its ends (nil for an explicit portal, whose ends are not vertices).
function Mesh.Portal(t, k)
  local ia = t.ea[k]
  if ia > 0 then
    local ib = t.eb[k]
    local vx, vy, vz = t.vx, t.vy, t.vz
    return vx[ia], vy[ia], vx[ib], vy[ib], vz[ia], vz[ib]
  end
  local e = t.xp[k]
  return e[1], e[2], e[3], e[4]
end

-- Bridges: patches to the mesh where a walkable gap has no polygon (an 11 yd stretch of ground the data left out that other navigation addons walk
-- across). A bridge is one thin extra polygon in the tile, linked to the two polygons it joins. They are generated offline and kept in Bridges.lua;
-- a bridge whose two polygons no longer look as they did (new data) is skipped.
-- Mesh.bridges[map][tile index] = list of { a, b (polygon numbers in the tile), ca, cb (their centres, to recognise them), v (4 corners x, y, z), pa, pb (the
-- shared edges with a and b: x1, y1, x2, y2) }.
Mesh.bridges = Mesh.bridges or {}
function Mesh.AddBridges(map, list)
  local m = Mesh.bridges[map]
  if not m then m = {}; Mesh.bridges[map] = m end
  for _, b in ipairs(list) do
    local k = b.r * 64 + b.c
    m[k] = m[k] or {}
    m[k][#m[k] + 1] = b
  end
end

-- The reader is open-coded in the long loops (a one-byte number, the usual case, costs one byte() and a compare instead of a call).
local function decode(map, r, c, raw)
  local s, pos = raw, 1
  local function rd()
    local v, mul = 0, 1
    while true do
      local b = byte(s, pos); pos = pos + 1
      if b < 128 then return v + b * mul end
      v = v + (b - 128) * mul
      mul = mul * 128
    end
  end
  local function rz()
    local v = rd()
    if v % 2 == 1 then return -(v + 1) / 2 end
    return v / 2
  end
  local version, V, P, L, X, D, zoff = rd(), rd(), rd(), rd(), rd(), rd(), rd()
  assert(version == 1, "tile format")
  zoff = zoff / 10000
  local xmin, ymin = (31 - r) * T, (31 - c) * T
  local vx, vy, vz = {}, {}, {}
  local ix, iy, iz = 0, 0, 0
  for i = 1, V do
    local b, v = byte(s, pos)
    if b < 128 then pos = pos + 1; v = b else v = rd() end
    if v % 2 == 1 then ix = ix - (v + 1) / 2 else ix = ix + v / 2 end
    b = byte(s, pos)
    if b < 128 then pos = pos + 1; v = b else v = rd() end
    if v % 2 == 1 then iy = iy - (v + 1) / 2 else iy = iy + v / 2 end
    b = byte(s, pos)
    if b < 128 then pos = pos + 1; v = b else v = rd() end
    if v % 2 == 1 then iz = iz - (v + 1) / 2 else iz = iz + v / 2 end
    vx[i], vy[i], vz[i] = xmin + ix * CS, ymin + iy * CS, zoff + iz * CH
    if i % 256 == 0 then GN.Slice() end
  end
  local pa, ps, pi = {}, {}, {}
  for p = 1, P do pa[p] = byte(s, pos + p - 1) end
  pos = pos + P
  local count, at = 0, 1
  for p = 1, P do
    local k = pa[p] % 4 + 3
    ps[p] = at
    for _ = 1, k do
      local b, code = byte(s, pos)
      if b < 128 then pos = pos + 1; code = b else code = rd() end
      if code == 0 then count = count + 1; pi[at] = count else pi[at] = count - code + 1 end
      at = at + 1
    end
    if p % 128 == 0 then GN.Slice() end
  end
  ps[P + 1] = at
  -- Portal of poly a: edge code 0-5 is one of a's own edges (stored as the two vertex ids), 7 is two explicit points relative to a's first vertex (stored
  -- as coordinates in the side table xp, id 0).
  local function portal(a)
    local ec = rd()
    local base, k = ps[a], pa[a] % 4 + 3
    if ec == 7 then
      local v0 = pi[base]
      local ox, oy = vx[v0], vy[v0]
      local x1, y1, x2, y2 = rz(), rz(), rz(), rz()
      return 0, 0, { ox + x1 / Q, oy + y1 / Q, ox + x2 / Q, oy + y2 / Q }
    end
    return pi[base + ec], pi[base + (ec + 1) % k]
  end
  -- Link records: an inner link joins two polygons of this tile and is stored once (a < b, both directions come out of it); a crossing link leaves for
  -- a neighbouring tile. Both are then sorted into per-polygon runs, in the order the records came (the search's tie-breaking depends on it).
  local la, lb, le1, le2, lex = {}, {}, {}, {}, nil
  local deg = {}
  for p = 1, P + 1 do deg[p] = 0 end
  local myIdx = r * 64 + c
  local prev = 0
  for i = 1, L do
    local b0, a = byte(s, pos)
    if b0 < 128 then pos = pos + 1; a = prev + b0 else a = prev + rd() end
    local b
    b0 = byte(s, pos)
    if b0 < 128 then pos = pos + 1; b = a + b0 else b = a + rd() end
    prev = a
    local e1, e2, ex = portal(a + 1)
    a, b = a + 1, b + 1
    la[i], lb[i], le1[i], le2[i] = a, b, e1, e2
    if ex then lex = lex or {}; lex[i] = ex end
    deg[a] = deg[a] + 1; deg[b] = deg[b] + 1
    if i % 128 == 0 then GN.Slice() end
  end
  prev = 0
  for i = L + 1, L + X do
    if i % 128 == 0 then GN.Slice() end
    local a = prev + rd(); prev = a
    local tc = rd(); local b = rd()
    local e1, e2, ex = portal(a + 1)
    local r2, c2 = r + floor(tc / 3) - 1, c + tc % 3 - 1
    a = a + 1
    la[i], lb[i], le1[i], le2[i] = a, (r2 * 64 + c2) * GID + b + 1, e1, e2
    if ex then lex = lex or {}; lex[i] = ex end
    deg[a] = deg[a] + 1
  end
  -- Bridges (see Mesh.bridges): each adds a polygon at the end of the tile and four links, one each way to the two polygons it joins.
  local bl = Mesh.bridges[map]
  bl = bl and bl[myIdx]
  if bl then
    local function centre(q)
      local sx, sy, n = 0, 0, 0
      for k = ps[q], ps[q + 1] - 1 do local i = pi[k]; sx, sy, n = sx + vx[i], sy + vy[i], n + 1 end
      return sx / n, sy / n
    end
    for _, b in ipairs(bl) do
      if b.a <= P and b.b <= P and b.a ~= b.b then
        local ax, ay = centre(b.a)
        local bx, by = centre(b.b)
        if abs(ax - b.ca[1]) < 0.5 and abs(ay - b.ca[2]) < 0.5 and abs(bx - b.cb[1]) < 0.5 and abs(by - b.cb[2]) < 0.5 then
          P = P + 1
          local q = P
          for j = 1, 4 do V = V + 1; vx[V], vy[V], vz[V] = b.v[3 * j - 2], b.v[3 * j - 1], b.v[3 * j] end
          pa[q], ps[q] = 1, at
          for j = 1, 4 do pi[at + j - 1] = V - 4 + j end
          at = at + 4
          ps[q + 1] = at
          deg[q], deg[q + 1] = 0, nil
          lex = lex or {}
          local qg = myIdx * GID + q
          local ends = { { b.a, myIdx * GID + b.a, b.pa }, { b.b, myIdx * GID + b.b, b.pb } }
          for _, e in ipairs(ends) do
            local i = L + X + 1
            X = X + 1
            la[i], lb[i], le1[i], le2[i], lex[i] = e[1], qg, 0, 0, { e[3][1], e[3][2], e[3][3], e[3][4] } -- polygon -> bridge
            deg[e[1]] = deg[e[1]] + 1
            i = L + X + 1
            X = X + 1
            la[i], lb[i], le1[i], le2[i], lex[i] = q, e[2], 0, 0, { e[3][1], e[3][2], e[3][3], e[3][4] } -- bridge -> polygon
            deg[q] = deg[q] + 1
          end
        end
      end
    end
    deg[P + 1] = 0
  end
  local drops = {}
  prev = 0
  for di = 1, D do
    if di % 128 == 0 then GN.Slice() end
    local a = prev + rd(); prev = a
    local tc = rd(); local b = rd()
    local v0 = pi[ps[a + 1]]
    local ox, oy, oz = vx[v0], vy[v0], vz[v0]
    local sx, sy, sz, ex, ey, ez = rz(), rz(), rz(), rz(), rz(), rz()
    local r2, c2 = r + floor(tc / 3) - 1, c + tc % 3 - 1
    local list = drops[a + 1]
    if not list then list = {}; drops[a + 1] = list end
    list[#list + 1] = {
      to = (r2 * 64 + c2) * GID + b + 1,
      sx = ox + sx / Q, sy = oy + sy / Q, sz = oz + sz / Q,
      ex = ox + ex / Q, ey = oy + ey / Q, ez = oz + ez / Q,
    }
  end
  local ls = {}
  local acc = 1
  for p = 1, P do ls[p] = acc; acc = acc + deg[p]; if p % 512 == 0 then GN.Slice() end end
  ls[P + 1] = acc
  local fill = {}
  for p = 1, P do fill[p] = ls[p]; if p % 512 == 0 then GN.Slice() end end
  local nb, ea, eb, xp = {}, {}, {}, {}
  local base = myIdx * GID
  for i = 1, L do
    if i % 256 == 0 then GN.Slice() end
    local a, b = la[i], lb[i]
    local e1, e2 = le1[i], le2[i]
    local k = fill[a]; fill[a] = k + 1
    nb[k], ea[k], eb[k] = base + b, e1, e2
    local ex = lex and lex[i]
    if ex then xp[k] = ex end
    k = fill[b]; fill[b] = k + 1
    nb[k], ea[k], eb[k] = base + a, e1, e2
    if ex then xp[k] = ex end
  end
  for i = L + 1, L + X do
    if i % 256 == 0 then GN.Slice() end
    local a = la[i]
    local k = fill[a]; fill[a] = k + 1
    nb[k], ea[k], eb[k] = lb[i], le1[i], le2[i]
    local ex = lex and lex[i]
    if ex then xp[k] = ex end
  end
  return {
    map = map, r = r, c = c, idx = myIdx, xmin = xmin, ymin = ymin, np = P, nv = V,
    vx = vx, vy = vy, vz = vz, pa = pa, ps = ps, pi = pi,
    ls = ls, nb = nb, ea = ea, eb = eb, xp = xp, drops = drops, pl = {},
  }
end

-- The cap counts decoded tiles over all maps (a continent left behind does not keep its tiles); the least recently used unpinned one goes first.
-- The tile used last (t.used == tick) is kept unless strict: it was just decoded for the caller that is about to use it, and with every other tile pinned it
-- would be the only one to go, decoded again at the next access (twice per tile in a search that pins more than the cap).
local function evict(strict)
  while true do
    local total = 0
    for _, n in pairs(order) do total = total + n end
    if total <= Mesh.maxTiles then return end
    local oldest, oldMap, oldKey
    for map, set in pairs(loaded) do
      for idx, t in pairs(set) do
        if (strict or t.used ~= tick) and not pins[map .. ":" .. t.r .. "_" .. t.c] and (not oldest or t.used < oldest) then oldest, oldMap, oldKey = t.used, map, idx end
      end
    end
    if not oldKey then return end
    loaded[oldMap][oldKey] = nil
    order[oldMap] = order[oldMap] - 1
  end
end

-- Drops tiles over the cap once nothing pins them: a long route pins every tile it crossed (33 were held after a 1300 yd route, 500 MB), and without this they stay
-- until the next tile is decoded. Called when a route search is finished, not between the walk-only and climbing attempts of one search (those reuse the tiles).
function Mesh.Trim() evict(true) end

Mesh.stats = { decodes = 0, ms = 0, peak = 0 } -- tiles decoded so far, the wall time they took, and the most tiles held decoded at once (reports and the automatic tests read it)

-- The decoded tile (r, c) of a map, or nil when the map has no data there. Inside a job it yields while decoding.
function Mesh.Tile(map, r, c)
  if r < 0 or c < 0 or r > 63 or c > 63 then return nil end
  local set = loaded[map]
  if not set then set = {}; loaded[map] = set end
  local idx = r * 64 + c
  local t = set[idx]
  tick = tick + 1
  if t then t.used = tick; return t end
  if not Mesh.Has(map) then return nil end
  ensure(map, r, c)
  local key = r .. "_" .. c
  local enc = maps[map] and maps[map].tiles[key]
  if not enc then return nil end
  local pkey = map .. ":" .. key
  local owner = pending[pkey]
  if owner then
    -- another job is decoding this tile: wait for it (a dead job never finishes, so its claim is dropped)
    while pending[pkey] do
      local pc = pending[pkey]
      -- a claim is stale when its job died, or when it is old (a decode that raised an error mid-way never clears its claim)
      if (type(pc) == "table" and pc.job and type(pc.job) == "table" and pc.job.dead) or (type(pc) == "table" and GetTime() - pc.t > 6) then pending[pkey] = nil break end
      if GN.InJob() then coroutine.yield() else return nil end
    end
    t = set[idx]
    if t then t.used = tick; return t end
    -- the tile the other job decoded was evicted before this one woke, or that job died: this one decodes it (returning nil made a tile
    -- that exists look missing, and a goal on it "off the mesh")
  end
  pending[pkey] = { job = GN.CurrentJob(), t = GetTime() }
  local decodeT0 = GN.clock()
  -- Lua 5.1 cannot yield inside pcall, so only the native unpacking is guarded; the decode below yields freely. A caller that wraps
  -- this in pcall inside a job gets a yield error, which leaves the claim above behind; waiters drop claims older than 6 s.
  local markPrev = GN.Mark("tile unpack")
  -- two native calls, each its own pcall so the job can give the frame back between them (the inflate is the long one)
  local ok, bin = pcall(C_EncodingUtil.DecodeBase64, enc)
  if not (ok and bin) then pending[pkey] = nil; error("tile " .. key .. " would not unpack", 0) end
  GN.Slice()
  local raw
  ok, raw = pcall(C_EncodingUtil.DecompressString, bin, Enum.CompressionMethod.Zlib)
  if not (ok and raw) then pending[pkey] = nil; error("tile " .. key .. " would not unpack", 0) end
  GN.Slice()
  GN.Mark("tile decode")
  local res = decode(map, r, c, raw)
  GN.Mark(markPrev)
  pending[pkey] = nil
  Mesh.stats.decodes, Mesh.stats.ms = Mesh.stats.decodes + 1, Mesh.stats.ms + (GN.clock() - decodeT0) -- wall time, frame slicing included
  res.used = tick
  set[idx] = res
  order[map] = (order[map] or 0) + 1
  local held = 0
  for _, n in pairs(order) do held = held + n end
  if held > Mesh.stats.peak then Mesh.stats.peak = held end
  evict()
  return res
end

-- A tile that is already decoded, or nil (never loads)
function Mesh.Peek(map, r, c) local set = loaded[map]; return set and set[r * 64 + c] end
-- Pin and Unpin keep a second count on the running job (job.pins), so the tiles a job still holds when it is cancelled or dies are given back (see the
-- hook below). Returns the pin's key.
function Mesh.Pin(map, t)
  local k = map .. ":" .. t.r .. "_" .. t.c
  pins[k] = (pins[k] or 0) + 1
  local job = GN.CurrentJob()
  if job then
    local jp = job.pins
    if not jp then jp = {}; job.pins = jp end
    jp[k] = (jp[k] or 0) + 1
  end
  return k
end
function Mesh.Unpin(k)
  if pins[k] then pins[k] = pins[k] > 1 and pins[k] - 1 or nil end
  local job = GN.CurrentJob()
  local jp = job and job.pins
  if jp and jp[k] then jp[k] = jp[k] > 1 and jp[k] - 1 or nil end
end

-- Returns the number of pinned tiles and the sum of their pin counts (the automatic tests check that a finished or abandoned search holds none).
function Mesh.Pinned()
  local n, total = 0, 0
  for _, c in pairs(pins) do n = n + 1; total = total + c end
  return n, total
end

-- A job that ends still holding pins (it was cancelled, died, or an error it survived skipped its Unpin) gives them back, so its tiles can be evicted.
GN.jobEndHooks[#GN.jobEndHooks + 1] = function(job)
  local jp = job.pins
  if not jp then return end
  job.pins = nil
  for k, c in pairs(jp) do
    local n = pins[k]
    if n then n = n - c; pins[k] = n > 0 and n or nil end
  end
  evict(true)
end

function Mesh.Loaded(map)
  local n, polys = 0, 0
  for _, t in pairs(loaded[map] or {}) do n = n + 1; polys = polys + t.np end
  return n, polys
end

function Mesh.Drop(map) loaded[map] = nil; order[map] = 0 end

-- The tile that holds polygon gid (decoded on demand) and the polygon's local index.
function Mesh.Of(map, gid)
  local idx = floor(gid / GID)
  local set = loaded[map]
  local t = set and set[idx]
  if t then t.used = tick; return t, gid - idx * GID end
  t = Mesh.Tile(map, floor(idx / 64), idx % 64)
  return t, gid - idx * GID
end

-- Geometry ------------------------------------------------------------------------------------------------------------

function Mesh.Steep(t, p) return t.pa[p] % 8 >= 4 end
-- Hard ground: steep polygons and anything of 40 degrees or more. A hillside of it that rises or falls more than a few yards is not a way anyone walks.
-- Cached per polygon as a boolean without allocating a 7-element Mesh.Plane table (saves tens of thousands of allocations during A*).
Mesh.HARD_SLOPE = 0.84
function Mesh.Hard(t, p)
  if t.pa[p] % 8 >= 4 then return true end
  local h = t.hard
  local hs = Mesh.HARD_SLOPE
  if h and t.hardSlope == hs then
    local v = h[p]
    if v ~= nil then return v end
  else
    h = {}; t.hard = h; t.hardSlope = hs
  end
  local hs2 = hs * hs
  local pl = t.pl[p]
  if pl then
    local v = pl[4] * pl[4] + pl[5] * pl[5] >= hs2
    h[p] = v
    return v
  end
  local ps, pi, vx, vy, vz = t.ps, t.pi, t.vx, t.vy, t.vz
  local a, b = ps[p], ps[p + 1] - 1
  local j = pi[b]
  local x1, y1, z1 = vx[j], vy[j], vz[j]
  local nx, ny, nz = 0, 0, 0
  for k = a, b do
    local i = pi[k]
    local x2, y2, z2 = vx[i], vy[i], vz[i]
    nx = nx + (y1 - y2) * (z1 + z2)
    ny = ny + (z1 - z2) * (x1 + x2)
    nz = nz + (x1 - x2) * (y1 + y2)
    x1, y1, z1 = x2, y2, z2
  end
  local v = abs(nz) >= 1e-9 and (nx * nx + ny * ny >= nz * nz * hs2) or false
  h[p] = v
  return v
end
function Mesh.Water(t, p) return t.pa[p] >= 8 end

-- The polygon's plane (as the reference implementation uses it): centre, slope, and the height range its vertices span.
function Mesh.Plane(t, p)
  local pl = t.pl[p]
  if pl then return pl end
  local ps, pi, vx, vy, vz = t.ps, t.pi, t.vx, t.vy, t.vz
  local a, b = ps[p], ps[p + 1] - 1
  local n = b - a + 1
  local sx, sy, sz, nx, ny, nz = 0, 0, 0, 0, 0, 0
  local zmin, zmax = huge, -huge
  local j = pi[b]
  local x1, y1, z1 = vx[j], vy[j], vz[j]
  for k = a, b do
    local i = pi[k]
    local x2, y2, z2 = vx[i], vy[i], vz[i]
    sx, sy, sz = sx + x2, sy + y2, sz + z2
    nx = nx + (y1 - y2) * (z1 + z2)
    ny = ny + (z1 - z2) * (x1 + x2)
    nz = nz + (x1 - x2) * (y1 + y2)
    if z2 < zmin then zmin = z2 end
    if z2 > zmax then zmax = z2 end
    x1, y1, z1 = x2, y2, z2
  end
  local gx, gy = 0, 0
  if abs(nz) >= 1e-9 then gx, gy = -nx / nz, -ny / nz end
  pl = { sx / n, sy / n, sz / n, gx, gy, zmin, zmax }
  t.pl[p] = pl
  return pl
end

-- Height of polygon p at (x, y): linear inside the fan of triangles from its first vertex, so it is exact on every edge and two
-- polygons that share an edge agree along it (a best-fit plane does not on warped polygons: 4 yd off on Duskwood's hills).
function Mesh.Height(t, p, x, y)
  local ps, pi, vx, vy, vz = t.ps, t.pi, t.vx, t.vy, t.vz
  local a, b = ps[p], ps[p + 1] - 1
  local i0 = pi[a]
  local x0, y0, z0 = vx[i0], vy[i0], vz[i0]
  local bestW, bestZ = -huge, z0
  local i1 = pi[a + 1]
  local x1, y1, z1 = vx[i1], vy[i1], vz[i1]
  for k = a + 2, b do
    local i2 = pi[k]
    local x2, y2, z2 = vx[i2], vy[i2], vz[i2]
    local d = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
    if d > 1e-9 or d < -1e-9 then
      local l1 = ((y1 - y2) * (x - x2) + (x2 - x1) * (y - y2)) / d
      local l2 = ((y2 - y0) * (x - x2) + (x0 - x2) * (y - y2)) / d
      local l3 = 1 - l1 - l2
      local w = l1
      if l2 < w then w = l2 end
      if l3 < w then w = l3 end
      if w > bestW then
        bestW = w
        bestZ = l1 * z0 + l2 * z1 + l3 * z2
        if w >= -1e-9 then break end
      end
    end
    x1, y1, z1 = x2, y2, z2
  end
  return bestZ
end

-- A cliff polygon: a face too steep to walk that the data still has as ground, such as a sliver 0.27 yd wide that spans five yards of
-- height on Duskwood's hill. The slope limit of the data is 61.6 degrees; a fan triangle steeper than CLIFF (8.0, about 82.9 degrees) that also spans at
-- least CLIFF_RISE yd of height is a wall. Heights are quantised to half a yard, so a smaller rise over a tiny triangle proves nothing.
-- Routes do not cross cliff polygons; they would otherwise take a vertical shortcut (found offline: 14 yd of "ground" in 1 yd).
Mesh.CLIFF = 8.0
Mesh.CLIFF_RISE = 2.0
Mesh.CLIFF_AREA = 1.0 -- yd2: a fan triangle smaller than this (in plan view) is a sliver of near-collinear vertices, and its slope proves nothing
function Mesh.Cliff(t, p)
  local c = t.cliff
  if not c then c = {}; t.cliff = c end
  local v = c[p]
  if v ~= nil then return v end
  local ps, pi, vx, vy, vz = t.ps, t.pi, t.vx, t.vy, t.vz
  local a, b = ps[p], ps[p + 1] - 1
  local i0 = pi[a]
  local x0, y0, z0 = vx[i0], vy[i0], vz[i0]
  v = false
  local i1 = pi[a + 1]
  local x1, y1, z1 = vx[i1], vy[i1], vz[i1]
  for k = a + 2, b do
    local i2 = pi[k]
    local x2, y2, z2 = vx[i2], vy[i2], vz[i2]
    local zlo, zhi = z0, z0
    if z1 < zlo then zlo = z1 elseif z1 > zhi then zhi = z1 end
    if z2 < zlo then zlo = z2 elseif z2 > zhi then zhi = z2 end
    if zhi - zlo >= Mesh.CLIFF_RISE then
      local ux, uy, uz = x1 - x0, y1 - y0, z1 - z0
      local wx, wy, wz = x2 - x0, y2 - y0, z2 - z0
      local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
      local flat = abs(nz)
      if flat >= 2 * Mesh.CLIFF_AREA and sqrt(nx * nx + ny * ny) > Mesh.CLIFF * flat then v = true break end
    end
    x1, y1, z1 = x2, y2, z2
  end
  c[p] = v
  return v
end

function Mesh.Centre(t, p)
  local pl = Mesh.Plane(t, p)
  return pl[1], pl[2], pl[3]
end

local function sdist(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local l2 = dx * dx + dy * dy
  local u = l2 > 0 and ((px - ax) * dx + (py - ay) * dy) / l2 or 0
  if u < 0 then u = 0 elseif u > 1 then u = 1 end
  local cx, cy = ax + dx * u, ay + dy * u
  return sqrt((px - cx) ^ 2 + (py - cy) ^ 2), cx, cy
end

-- Whether (x, y) lies inside polygon p (a point on its edge counts).
function Mesh.Inside(t, p, x, y)
  local ps, pi, vx, vy = t.ps, t.pi, t.vx, t.vy
  local a, b = ps[p], ps[p + 1] - 1
  local j = pi[b]
  local x1, y1 = vx[j], vy[j]
  local pos, neg = false, false
  for k = a, b do
    local i = pi[k]
    local x2, y2 = vx[i], vy[i]
    local cr = (x2 - x1) * (y - y1) - (y2 - y1) * (x - x1)
    if cr > 0.01 then pos = true elseif cr < -0.01 then neg = true end
    if pos and neg then return false end
    x1, y1 = x2, y2
  end
  return true
end

-- Distance from (x, y) to polygon p in the plane (0 inside) and the nearest point of it.
function Mesh.Distance(t, p, x, y)
  if Mesh.Inside(t, p, x, y) then return 0, x, y end
  local ps, pi, vx, vy = t.ps, t.pi, t.vx, t.vy
  local a, b = ps[p], ps[p + 1] - 1
  local j = pi[b]
  local x1, y1 = vx[j], vy[j]
  local best, bx, by = huge
  for k = a, b do
    local i = pi[k]
    local x2, y2 = vx[i], vy[i]
    local d, cx, cy = sdist(x, y, x1, y1, x2, y2)
    if d < best then best, bx, by = d, cx, cy end
    x1, y1 = x2, y2
  end
  return best, bx, by
end

-- Whether (x, y) lies inside polygon p or within eps of it in the plane: the answer of Mesh.Distance(t, p, x, y) < eps without finding the nearest point (a
-- route's smoothing asks it for every sample of every line it tries).
function Mesh.Within(t, p, x, y, eps)
  if Mesh.Inside(t, p, x, y) then return true end
  local e2 = eps * eps
  local ps, pi, vx, vy = t.ps, t.pi, t.vx, t.vy
  local a, b = ps[p], ps[p + 1] - 1
  local j = pi[b]
  local x1, y1 = vx[j], vy[j]
  for k = a, b do
    local i = pi[k]
    local x2, y2 = vx[i], vy[i]
    local dx, dy = x2 - x1, y2 - y1
    local l2 = dx * dx + dy * dy
    local u = l2 > 0 and ((x - x1) * dx + (y - y1) * dy) / l2 or 0
    if u < 0 then u = 0 elseif u > 1 then u = 1 end
    local ex, ey = x - (x1 + dx * u), y - (y1 + dy * u)
    if ex * ex + ey * ey < e2 then return true end
    x1, y1 = x2, y2
  end
  return false
end

-- Zero-allocation walkable ground height at (x, y) within eps of a non-steep, non-cliff, non-hard, non-water polygon,
-- nearest to pz within lim yards. Returns z, tile, polyId (or nil when none matches). Used by Search route smoothing.
function Mesh.WalkableZ(map, x, y, pz, lim, eps)
  if not GN.GoodXY(x, y) then return nil end
  eps = eps or 0.05
  local r0, c0 = Mesh.TileOf(x - eps, y - eps)
  local r1, c1 = Mesh.TileOf(x + eps, y + eps)
  local best, bestD, bestT, bestP
  local looked = 0
  for r = min(r0, r1), max(r0, r1) do
    for c = min(c0, c1), max(c0, c1) do
      local t = Mesh.Tile(map, r, c)
      if t then
        local buckets = Mesh.Buckets(t)
        local pa, ps, pi, vz = t.pa, t.ps, t.pi, t.vz
        local zBand = lim + 12
        local b0x, b1x = floor((x - eps - t.xmin) / BUCKET), floor((x + eps - t.xmin) / BUCKET)
        local b0y, b1y = floor((y - eps - t.ymin) / BUCKET), floor((y + eps - t.ymin) / BUCKET)
        for bx = b0x, b1x do
          for by = b0y, b1y do
            local list = buckets[bx * 64 + by]
            if list then
              for i = 1, #list do
                looked = looked + 1
                if looked % 32 == 0 then GN.Slice() end
                local p = list[i]
                if pa[p] < 4 and abs(vz[pi[ps[p]]] - pz) <= zBand and Mesh.Within(t, p, x, y, eps) then
                  local z = Mesh.Height(t, p, x, y)
                  local d = abs(z - pz)
                  if d <= lim and (not bestD or d < bestD) and not Mesh.Cliff(t, p) and not Mesh.Hard(t, p) then
                    best, bestD, bestT, bestP = z, d, t, p
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  return best, bestT, bestP
end

-- Candidates ----------------------------------------------------------------------------------------------------------
-- The polygons a point stands on. Each is { gid, x, y, z, d, water, steep }: (x, y, z) is the point on the polygon (the point itself
-- when inside, otherwise the nearest edge point), d the horizontal distance to it. A point with no polygon under it takes the
-- nearest ones within snap yards (one per layer). With z given, only the layer(s) nearest that height remain.
-- Layers closer than LAYER_GAP in height are one layer.
local LAYER_GAP = 3
Mesh.LAYER_GAP = LAYER_GAP

-- all = true also returns the nearest polygon of every other layer within snap yards, even when some polygon contains the point (a player next
-- to a wall stands in the margin of their own layer, where only the layer below or above has a polygon under the exact point).
-- raw = true returns every polygon within snap yards, unsorted, with no layer merged and no height filter.
Mesh.OFF_LAYER = 3 -- yards a height may differ from the polygons under a point before polygons nearby are looked at too
-- The global id of polygon p of tile t (the id Mesh.Of takes).
function Mesh.Gid(t, p) return t.idx * GID + p end

function Mesh.Candidates(map, x, y, z, snap, all, raw)
  if not GN.GoodXY(x, y) then return {} end -- NaN, infinity or text would make the tile loop below endless
  snap = snap or 0
  GN.Slice() -- callers sample a line point by point: the frame goes back between lookups
  local out, seen = {}, {}
  local r0, c0 = Mesh.TileOf(x - snap, y - snap)
  local r1, c1 = Mesh.TileOf(x + snap, y + snap)
  local near = {}
  local looked = 0
  for r = min(r0, r1), max(r0, r1) do
    for c = min(c0, c1), max(c0, c1) do
      local t = Mesh.Tile(map, r, c)
      if t then
        local b0x, b1x = floor((x - snap - t.xmin) / BUCKET), floor((x + snap - t.xmin) / BUCKET)
        local b0y, b1y = floor((y - snap - t.ymin) / BUCKET), floor((y + snap - t.ymin) / BUCKET)
        for bx = b0x, b1x do
          for by = b0y, b1y do
            local list = Mesh.Buckets(t)[bx * 64 + by]
            if list then
              for _, p in ipairs(list) do
                looked = looked + 1
                if looked % 16 == 0 then GN.Slice() end -- a wide snap looks at thousands of polygons
                local gid = t.idx * GID + p
                if not seen[gid] then
                  seen[gid] = true
                  local d, cx, cy = Mesh.Distance(t, p, x, y)
                  if d == 0 then
                    out[#out + 1] = { gid = gid, x = x, y = y, z = Mesh.Height(t, p, x, y), d = 0, water = Mesh.Water(t, p), steep = Mesh.Steep(t, p) }
                  elseif d <= snap then
                    near[#near + 1] = { gid = gid, x = cx, y = cy, z = Mesh.Height(t, p, cx, cy), d = d, water = Mesh.Water(t, p), steep = Mesh.Steep(t, p) }
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  if raw then
    for _, cnd in ipairs(near) do out[#out + 1] = cnd end
    return out
  end
  -- Everything directly under the point is on another floor than the height asked for (the water under a dock, the ground under a bridge): ground
  -- within snap at that height is the better answer, so it is considered too.
  local useNear = all or #out == 0
  if not useNear and z and #near > 0 then
    local bestDz = huge
    for _, o in ipairs(out) do local dz = abs(o.z - z); if dz < bestDz then bestDz = dz end end
    useNear = bestDz > Mesh.OFF_LAYER
  end
  if useNear and #near > 0 then
    table.sort(near, function(a, b) return a.d < b.d end)
    for _, cnd in ipairs(near) do
      local fresh = true
      for _, o in ipairs(out) do if abs(o.z - cnd.z) < LAYER_GAP then fresh = false break end end
      if fresh then out[#out + 1] = cnd end
    end
  end
  if z and #out > 1 then
    local best = huge
    for _, cnd in ipairs(out) do local dz = abs(cnd.z - z); if dz < best then best = dz end end
    local keep = {}
    for _, cnd in ipairs(out) do if abs(cnd.z - z) <= best + 1.5 then keep[#keep + 1] = cnd end end
    out = keep
  end
  table.sort(out, function(a, b) return a.z < b.z end)
  return out
end

-- Closed pockets ----------------------------------------------------------------------------------------------------------------
-- Walking on level ground (steep and cliff polygons, which can only be gone down, are not crossed) joins most polygons into one huge network.
-- A polygon whose walkable patch runs out below POCKET_CAP polygons is in a closed pocket: ground a player gets to only by falling or sliding
-- down, such as the flat terrain under the Stormwind city floor, or a roof nobody can climb to. The precomputed data contains these surfaces;
-- a start or goal on one is a worse guess than any open layer.
Mesh.POCKET_CAP = 6000
local pockets = {}
local enclosed = {} -- map -> gid -> set of the enclosed patch's polygons, or false
function Mesh.IsPocket(map, gid)
  local pm = pockets[map]
  if not pm then pm = {}; pockets[map] = pm end
  local known = pm[gid]
  if known ~= nil then return known end
  local seen, queue, head = { [gid] = true }, { gid }, 1
  local cap = Mesh.POCKET_CAP
  while head <= #queue and #queue < cap do
    local g = queue[head]; head = head + 1
    local t, p = Mesh.Of(map, g)
    if t then
      local sa = Mesh.Steep(t, p)
      for k = t.ls[p], t.ls[p + 1] - 1 do
        local w = t.nb[k]
        if not seen[w] then
          local tw, pw = Mesh.Of(map, w)
          if tw and not (sa or Mesh.Steep(tw, pw) or Mesh.Cliff(tw, pw)) then seen[w] = true; queue[#queue + 1] = w end
        end
      end
    end
    if head % 4 == 0 then GN.Slice() end
  end
  local pocket = head > #queue
  GN.Slice()
  local n = 0
  for g in pairs(seen) do
    pm[g] = pocket
    n = n + 1
    if n % 512 == 0 then GN.Slice() end
  end
  return pocket
end
-- The candidates that are not in a closed pocket, or all of them when every one is (the player may really have fallen into one).
function Mesh.OpenOnly(map, list)
  if #list < 2 then return list end
  local open = {}
  for _, c in ipairs(list) do if not Mesh.IsPocket(map, c.gid) then open[#open + 1] = c end end
  if #open == 0 then return list end
  return open
end

-- Enclosed ground: the polygons joined to gid by links of any slope (stairs and hillsides included), when that patch is small and nothing falls into it. A goal
-- in such a patch cannot be reached on foot at all (a pit with walls too steep to climb, a ledge a player can only drop onto); the search used to find that out
-- by exploring everything else, 450000 steps for a 140 yard route. Returns the set of the patch's polygons, or false when the patch is large, runs into a
-- tile with no data, or a drop lands in it (the search can use drops, so the patch is reachable).
Mesh.ENCLOSED_CAP = 1500
local DROP_EDGE = 30 -- yards from a tile edge within which the neighbouring tiles are searched for drops that land in the patch
function Mesh.Enclosed(map, gid)
  local em = enclosed[map]
  if not em then em = {}; enclosed[map] = em end
  local known = em[gid]
  if known ~= nil then return known end
  local seen, queue, head = { [gid] = true }, { gid }, 1
  local cap = Mesh.ENCLOSED_CAP
  local open = false
  while head <= #queue do
    if #queue >= cap then open = true break end
    local g = queue[head]; head = head + 1
    local t, p = Mesh.Of(map, g)
    if not t then open = true break end
    for k = t.ls[p], t.ls[p + 1] - 1 do
      local w = t.nb[k]
      if not seen[w] then seen[w] = true; queue[#queue + 1] = w end
    end
    if head % 4 == 0 then GN.Slice() end
  end
  if not open then
    -- drops land in a polygon from its own tile or from a tile next to it: look at the tiles of the patch, and their neighbours when the patch is near an edge
    local tiles = {}
    for qi, g in ipairs(queue) do
      if qi % 32 == 0 then GN.Slice() end
      local t, p = Mesh.Of(map, g)
      if t and not tiles[t.idx] then
        tiles[t.idx] = t
        local near = false
        for k = t.ps[p], t.ps[p + 1] - 1 do
          local v = t.pi[k]
          local dx, dy = t.vx[v] - t.xmin, t.vy[v] - t.ymin
          if dx < DROP_EDGE or dy < DROP_EDGE or dx > T - DROP_EDGE or dy > T - DROP_EDGE then near = true end
        end
        if near then
          for dr = -1, 1 do for dc = -1, 1 do
            local t2 = Mesh.Tile(map, t.r + dr, t.c + dc)
            if t2 then tiles[t2.idx] = t2 end
          end end
        end
      end
    end
    for _, t in pairs(tiles) do
      GN.Slice()
      for _, list in pairs(t.drops) do
        for _, d in ipairs(list) do if seen[d.to] then open = true break end end
        if open then break end
      end
      if open then break end
    end
  end
  local result = not open and seen or false
  local n = 0
  for g in pairs(seen) do
    em[g] = result
    n = n + 1
    if n % 512 == 0 then GN.Slice() end
  end
  return result
end

-- Layers of a candidate list: groups within LAYER_GAP in height, lowest first: { { z, cands = {...} }, ... }.
function Mesh.Layers(cands)
  local layers = {}
  for _, cnd in ipairs(cands) do
    local last = layers[#layers]
    if last and cnd.z - last.z < LAYER_GAP then last.cands[#last.cands + 1] = cnd else layers[#layers + 1] = { z = cnd.z, cands = { cnd } } end
  end
  return layers
end
