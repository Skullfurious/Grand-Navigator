-- Grand Navigator plan: the top-down floor plan the radar draws. It is baked offline from the terrain and the buildings (not from the navigation polygons)
-- into cells one yard across, grouped in blocks of 64 x 64 yards at multiples of 64 on the world's grid: the radar's own cells. A cell holds nothing, one
-- plain floor (walkable or steep) or, where floors lie over one another or a roof covers the floor, a list of floors with their heights. Roofs and sealed
-- places are not in it: only floors a walker can reach. The data comes in addons of 12 x 12 tiles (Plan.regions, generated into PlanRegions.lua), each tile
-- one Base64 text (format in docs/ARCHITECTURE.md section 4). Plan.Resolve picks, for a player's height, the floor of each cell that is drawn.

local GN = GrandNavigator
local floor, byte, char, rep, sub, concat, find = math.floor, string.byte, string.char, string.rep, string.sub, table.concat, string.find

local Plan = {}
GN.Plan = Plan
Plan.BLOCK = 64         -- yards a block is across; the radar's cell (Radar.CELL) must be this
Plan.NEAR = 4           -- yards: a floor this close to the player's height is the player's floor (see Resolve)
Plan.ENABLED = false     -- whether the radar draws from the plan; off while the plan's look is judged against the mesh's (see docs/ARCHITECTURE.md 5.16)
Plan.maxBlocks = 96     -- decoded blocks held; the least recently used go first
Plan.maxFloors = 200000 -- floors held in the decoded blocks of cities (about 8 MB)
Plan.maxTiles = 3       -- unpacked tile texts held (a city tile is a few hundred KB)
Plan.regions = Plan.regions or {} -- map -> { prefix, size, build, recipe, blocks = { ["br_bc"] = true } }, generated into PlanRegions.lua
Plan.stats = { blocks = 0, ms = 0, tiles = 0, loads = 0, bad = 0 } -- blocks decoded, the milliseconds they took, tiles unpacked, data addons asked for, blocks that would not decode

local T = 1600 / 3
local maps = {}          -- map -> { tiles = { ["r_c"] = base64 text }, build, recipe }
local regionTried = {}   -- "map:br_bc" -> true once its addon has been asked for
local tiles, tileTick = {}, 0   -- "map:r_c" -> { s = binary text, idx = { ["bx:by"] = { kind, offset, length } }, used } or false
local blocks, blockTick = {}, 0 -- "map:bx:by" -> decoded block, or false for a block the data does not have
local held, heldFloors, misses = 0, 0, 0
local ZERO, ONE = rep("\0", 4096), rep("\1", 4096)

-- Registers the tiles of a map (called by the data addons); several addons may register tiles of one map. Anything that is not a map number and a table of
-- Base64 texts is ignored. Returns true when something was registered.
function Plan.Register(map, data)
  if not GN.GoodNumber(map) or type(data) ~= "table" or type(data.tiles) ~= "table" then return false end
  local m = maps[map]
  if not m then maps[map] = { tiles = data.tiles, build = data.build, recipe = data.recipe }; return true end
  for k, v in pairs(data.tiles) do m.tiles[k] = v end
  return true
end

-- Loads the data addon that holds tile (r, c) of a map, once. True when the tile's region exists in the data.
local function ensure(map, r, c)
  local rg = Plan.regions[map]
  if not rg then return false end
  local bk = floor(r / rg.size) .. "_" .. floor(c / rg.size)
  if not rg.blocks[bk] then return false end
  local tk = map .. ":" .. bk
  if not regionTried[tk] then
    regionTried[tk] = true
    Plan.stats.loads = Plan.stats.loads + 1
    GN.LoadAddon(rg.prefix .. bk)
  end
  return true
end

-- Reads the varint at `pos` of text s; returns the value and the position after it, or nil when the text ends first.
local function rd(s, pos)
  local v, mul = 0, 1
  while true do
    local b = byte(s, pos)
    if not b then return nil, pos end
    pos = pos + 1
    if b < 128 then return v + b * mul, pos end
    v = v + (b - 128) * mul
    mul = mul * 128
  end
end

-- The value a zigzag number stands for.
local function unzig(v) if v % 2 == 1 then return -(v + 1) / 2 end return v / 2 end

-- The unpacked tile (r, c) of a map: { s = its binary text, idx = { ["bx:by"] = { kind, offset, length } } }, or nil when the data has none or it is damaged.
local function tileOf(map, r, c)
  local key = map .. ":" .. r .. "_" .. c
  tileTick = tileTick + 1
  local t = tiles[key]
  if t then t.used = tileTick; return t end
  if t == false then return nil end
  local m = maps[map]
  local text = m and m.tiles[r .. "_" .. c]
  if type(text) ~= "string" then return nil end
  local ok, bin = pcall(C_EncodingUtil.DecodeBase64, text)
  if not (ok and type(bin) == "string") then GN.Fail("plan", "tile " .. key .. " would not unpack"); tiles[key] = false; return nil end
  local n, pos = rd(bin, 1)
  local entries, pbx, pby = {}, 0, 0
  for i = 1, (n or 0) do
    local a, b, kind, len
    a, pos = rd(bin, pos); b, pos = rd(bin, pos)
    kind = byte(bin, pos); pos = pos + 1
    len, pos = rd(bin, pos)
    if not (a and b and kind and len) then n = nil break end
    pbx, pby = pbx + unzig(a), pby + unzig(b)
    entries[i] = { pbx, pby, kind, len }
  end
  if not n then GN.Fail("plan", "tile " .. key .. " is damaged"); tiles[key] = false; return nil end
  local idx, off = {}, pos
  for _, e in ipairs(entries) do
    idx[e[1] .. ":" .. e[2]] = { e[3], off, e[4] }
    off = off + e[4]
  end
  t = { s = bin, idx = idx, used = tileTick }
  tiles[key] = t
  Plan.stats.tiles = Plan.stats.tiles + 1
  local count, oldest, oldKey = 0, nil, nil
  for k, v in pairs(tiles) do
    if v then
      count = count + 1
      if k ~= key and (not oldest or v.used < oldest) then oldest, oldKey = v.used, k end
    end
  end
  if count > Plan.maxTiles and oldKey then tiles[oldKey] = nil end
  return t
end

-- Decodes one block of a tile (entry e = { kind, offset, length }): { cls = text of 4096 classes (0 nothing, 1 walkable, 2 steep, 3 floors listed), and for
-- the cells of class 3 fs[cell] = index of the first floor, fn[cell] = how many; fz[i] = height, ff[i] = 1 covered + 2 steep }. Cells go x first, 64 to a
-- row: cell = (x - 64 bx) * 64 + (y - 64 by) + 1. Returns nil for damaged data. Yields through GN.Slice inside a job.
local function decodeBlock(tile, e)
  local kind = e[1]
  if kind == 0 then return { cls = ZERO, nf = 0 } end
  if kind == 1 then return { cls = ONE, nf = 0 } end
  if kind ~= 2 then return nil end
  local ok, raw = pcall(C_EncodingUtil.DecompressString, sub(tile.s, e[2], e[2] + e[3] - 1), Enum.CompressionMethod.Zlib)
  if not (ok and type(raw) == "string") then return nil end
  GN.Slice()
  local parts, np, at, pos = {}, 0, 0, 1
  while at < 4096 do
    local v
    v, pos = rd(raw, pos)
    if not v then return nil end
    local len = floor(v / 4)
    if len < 1 or at + len > 4096 then return nil end
    np = np + 1
    parts[np] = rep(char(v % 4), len)
    at = at + len
  end
  local cls = concat(parts)
  local b = { cls = cls, nf = 0 }
  if find(cls, "\3", 1, true) then
    local fs, fn, fz, ff, nf, prev = {}, {}, {}, {}, 0, 0
    for k = 1, 4096 do
      if byte(cls, k) == 3 then
        local n
        n, pos = rd(raw, pos)
        if not n or n < 1 or n > 64 then return nil end
        fs[k], fn[k] = nf + 1, n
        for _ = 1, n do
          local v
          v, pos = rd(raw, pos)
          if not v then return nil end
          local q = floor(v / 4)
          prev = prev + unzig(q)
          nf = nf + 1
          fz[nf], ff[nf] = prev / 4, v % 4
        end
        if k % 512 == 0 then GN.Slice() end
      end
    end
    b.fs, b.fn, b.fz, b.ff, b.nf = fs, fn, fz, ff, nf
  end
  return b
end

-- Drops the least recently used blocks until the caps hold.
local function evict()
  while held > Plan.maxBlocks or heldFloors > Plan.maxFloors do
    local oldest, oldKey
    for k, v in pairs(blocks) do
      if v and (not oldest or v.used < oldest) then oldest, oldKey = v.used, k end
    end
    if not oldKey then return end
    heldFloors = heldFloors - blocks[oldKey].nf
    blocks[oldKey] = nil
    held = held - 1
  end
end

-- The decoded block (bx, by) of a map (block bx covers x from 64 bx to 64 bx + 64, likewise y), or nil when the plan has none there. The block belongs to the
-- tile its middle lies in. Loads the data addon the first time. Yields through GN.Slice inside a job.
function Plan.Block(map, bx, by)
  if not (GN.GoodNumber(map) and GN.GoodNumber(bx) and GN.GoodNumber(by)) then return nil end
  bx, by = floor(bx), floor(by)
  local key = map .. ":" .. bx .. ":" .. by
  blockTick = blockTick + 1
  local b = blocks[key]
  if b then b.used = blockTick; return b end
  if b == false then return nil end
  local r, c = 31 - floor((bx * 64 + 32) / T), 31 - floor((by * 64 + 32) / T)
  if r >= 0 and c >= 0 and r <= 63 and c <= 63 and ensure(map, r, c) then
    local tile = tileOf(map, r, c)
    local e = tile and tile.idx[bx .. ":" .. by]
    if e then
      local t0 = GN.clock()
      b = decodeBlock(tile, e)
      if b then
        Plan.stats.blocks, Plan.stats.ms = Plan.stats.blocks + 1, Plan.stats.ms + (GN.clock() - t0)
        b.used, blocks[key] = blockTick, b
        held, heldFloors = held + 1, heldFloors + b.nf
        evict()
        return b
      end
      Plan.stats.bad = Plan.stats.bad + 1
      GN.Fail("plan", "block " .. key .. " would not decode")
    end
  end
  misses = misses + 1
  if misses > 4000 then -- the misses of an unbaked region are remembered, but not without end
    for k, v in pairs(blocks) do if v == false then blocks[k] = nil end end
    misses = 0
  end
  blocks[key] = false
  return nil
end

-- Whether the plan has a block under the world point (x, y).
function Plan.Has(map, x, y)
  if not GN.GoodXY(x, y) then return false end
  return Plan.Block(map, floor(x / 64), floor(y / 64)) ~= nil
end

-- The cells of a block as text of 4096 classes for a player at height z (nil when unknown): 0 nothing or hidden, 1 walkable, 2 steep. A cell with floors listed
-- shows its floor nearest to z; that floor is hidden when it lies more than Plan.NEAR below z and has something over it (the low ground under a building that
-- stands over it), and left in view when nothing covers it (open ground seen from above). Without z the highest floor shows. The answer for the last z is kept.
function Plan.Resolve(blk, z)
  if type(blk) ~= "table" or not blk.cls then return ZERO end
  if not blk.fs then return blk.cls end
  if not GN.GoodNumber(z) then z = nil end
  local zk = z and floor(z * 4 + 0.5) or false
  if blk.rk == zk and blk.rs then return blk.rs end
  local cls, fs, fn, fz, ff, near = blk.cls, blk.fs, blk.fn, blk.fz, blk.ff, Plan.NEAR
  local rows = {}
  for row = 0, 63 do
    local out, base = {}, row * 64
    for j = 1, 64 do
      local k = base + j
      local v = byte(cls, k)
      if v == 3 then
        local first, n = fs[k], fn[k]
        local pick = first + n - 1       -- the highest floor
        if z then
          local best = 1e9
          for i = first, first + n - 1 do
            local d = fz[i] - z
            if d < 0 then d = -d end
            if d < best then best, pick = d, i end
          end
          v = (fz[pick] < z - near and ff[pick] % 2 == 1) and 0 or (ff[pick] >= 2 and 2 or 1)
        else
          v = ff[pick] >= 2 and 2 or 1
        end
      end
      out[j] = v
    end
    rows[row + 1] = char(unpack(out))
  end
  blk.rk, blk.rs = zk, concat(rows)
  return blk.rs
end

-- The class at the world point (x, y) for a player at height z: 0, 1 or 2 as Resolve gives; nil when the plan has no block there. One point at a time, for
-- tests and reports; the radar reads whole blocks.
function Plan.At(map, x, y, z)
  if not GN.GoodXY(x, y) then return nil end
  local bx, by = floor(x / 64), floor(y / 64)
  local blk = Plan.Block(map, bx, by)
  if not blk then return nil end
  return byte(Plan.Resolve(blk, z), (floor(x) - bx * 64) * 64 + (floor(y) - by * 64) + 1)
end

-- Frees everything decoded (tests, memory reports).
function Plan.Clear()
  tiles, blocks, held, heldFloors, misses = {}, {}, 0, 0, 0
end
