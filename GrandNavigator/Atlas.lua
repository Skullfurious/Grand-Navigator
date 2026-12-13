-- Grand Navigator atlas: the vector map the radar draws. It is baked offline from the terrain and the buildings into walls (straight lines on the main walkable level, so a
-- doorway is a gap and the upper floors of a building are not drawn), contour lines of the ground and the edge of the ground that cannot be walked (steep or water). Every piece
-- is cut at the edges of 64 yard blocks at multiples of 64 on the world's grid (the radar's cells). A data addon holds the tiles of a map as Base64 texts (format in
-- docs/ARCHITECTURE.md section 4); AtlasRegions.lua says which tiles exist. A block is decoded when the radar asks for it and kept in a small cache.

local GN = GrandNavigator
local floor, byte, sub = math.floor, string.byte, string.sub

local Atlas = {}
GN.Atlas = Atlas
Atlas.BLOCK = 64          -- yards a block is across; the radar's cell (Radar.CELL) must be this
Atlas.INTERVAL = 4        -- yards of height between two contour lines (the baked value; levels are counted in it)
Atlas.INDEX_EVERY = 5     -- every this many levels a contour line is an index line
Atlas.maxBlocks = 150     -- decoded blocks held; the least recently used go first
Atlas.maxTiles = 3        -- unpacked tile texts held
Atlas.regions = Atlas.regions or {} -- map -> { addon, build, recipe, tiles = { ["r_c"] = true } }, generated into AtlasRegions.lua
Atlas.stats = { blocks = 0, ms = 0, tiles = 0, loads = 0, bad = 0 } -- blocks decoded, the milliseconds they took, tiles unpacked, data addons asked for, blocks that would not decode

local T = 1600 / 3
local WQ, LQ = 8, 4   -- walls are stored in eighths of a yard, lines in quarters
Atlas.FORMAT = 5       -- the tile format this file reads
Atlas.FILL_SUPER = 4   -- the fill images hold this many blocks along each side
Atlas.LINE_SIDE = { w = 4, o = 4, s = 4, c = 8 }   -- the line images (walls, other floors, street contours, terrain contours) hold this many blocks along each side
Atlas.LINE_LAYERS = { "w", "o", "c", "s" }   -- in the order the radar lays them
local maps = {}          -- map -> { tiles = { ["r_c"] = base64 text }, build, recipe }
local loadTried = {}     -- map -> true once its addon has been asked for
local lineFiles = {}     -- map -> { w = { ["gx_gy"] = true }, ... }: the line images the data addon has
local tiles, tileTick = {}, 0   -- "map:r_c" -> { s = binary text, idx = { ["bx:by"] = { offset, length } }, used } or false
local blocks, blockTick = {}, 0 -- "map:bx:by" -> decoded block, or false for a block the data does not have
local held, misses = 0, 0

-- Registers the tiles of a map (called by the data addon). Anything that is not a map number and a table of Base64 texts is ignored. Returns true when something was registered.
function Atlas.Register(map, data)
  if not GN.GoodNumber(map) or type(data) ~= "table" or type(data.tiles) ~= "table" then return false end
  if data.format ~= Atlas.FORMAT then Atlas.stats.bad = Atlas.stats.bad + 1; GN.Fail("atlas", "the data is format " .. tostring(data.format) .. ", this version reads " .. Atlas.FORMAT); return false end
  local m = maps[map]
  if not m then maps[map] = { tiles = data.tiles, build = data.build, recipe = data.recipe }; return true end
  for k, v in pairs(data.tiles) do m.tiles[k] = v end
  return true
end

-- Registers the line images of a map (called by the data addon): which files exist, by layer. Anything that is not a map number and a table of layers is ignored. Returns true when something was registered.
function Atlas.RegisterLines(map, data)
  if not GN.GoodNumber(map) or type(data) ~= "table" or type(data.files) ~= "table" then return false end
  local m = lineFiles[map] or {}
  for _, l in ipairs(Atlas.LINE_LAYERS) do
    if type(data.files[l]) == "table" then
      m[l] = m[l] or {}
      for k, v in pairs(data.files[l]) do if type(k) == "string" and v == true then m[l][k] = true end end
    end
  end
  lineFiles[map] = m
  return true
end

-- Loads the data addon of a map, once, when the map's data has tile (r, c). Returns true when the data has that tile.
local function ensure(map, r, c)
  local rg = Atlas.regions[map]
  if not (rg and rg.tiles[r .. "_" .. c]) then return false end
  if not loadTried[map] then
    loadTried[map] = true
    Atlas.stats.loads = Atlas.stats.loads + 1
    GN.LoadAddon(rg.addon)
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

-- The unpacked tile (r, c) of a map: { s = its binary text, idx = { ["bx:by"] = { offset, length } } }, or nil when the data has none or it is damaged.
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
  if not (ok and type(bin) == "string") then GN.Fail("atlas", "tile " .. key .. " would not unpack"); tiles[key] = false; return nil end
  local n, pos = rd(bin, 1)
  local entries, pbx, pby = {}, 0, 0
  for i = 1, (n or 0) do
    local a, b, len
    a, pos = rd(bin, pos); b, pos = rd(bin, pos); len, pos = rd(bin, pos)
    if not (a and b and len) then n = nil break end
    pbx, pby = pbx + unzig(a), pby + unzig(b)
    entries[i] = { pbx, pby, len }
  end
  if not n then GN.Fail("atlas", "tile " .. key .. " is damaged"); tiles[key] = false; return nil end
  local idx, off = {}, pos
  for _, e in ipairs(entries) do
    idx[e[1] .. ":" .. e[2]] = { off, e[3] }
    off = off + e[3]
  end
  t = { s = bin, idx = idx, used = tileTick }
  tiles[key] = t
  Atlas.stats.tiles = Atlas.stats.tiles + 1
  local count, oldest, oldKey = 0, nil, nil
  for k, v in pairs(tiles) do
    if v then
      count = count + 1
      if k ~= key and (not oldest or v.used < oldest) then oldest, oldKey = v.used, k end
    end
  end
  if count > Atlas.maxTiles and oldKey then tiles[oldKey] = nil end
  return t
end

-- Reads a list of lines (npoints, first point, steps) at `pos` of raw; `levels` says each line starts with its level (contours). Each line is { level = n or nil, n = points,
-- [1] = x of the first point, [2] = y, ... } in world yards from the block's corner (x0, y0). Returns the list and the position after it, or nil for damaged data.
local function readLines(raw, pos, x0, y0, levels)
  local count
  count, pos = rd(raw, pos)
  if not count or count > 100000 then return nil end
  local out, level = {}, 0
  for i = 1, count do
    local line = { }
    local v
    if levels then
      v, pos = rd(raw, pos)
      if not v then return nil end
      level = level + unzig(v)
      line.level = level
    end
    local n, x, y
    n, pos = rd(raw, pos); x, pos = rd(raw, pos); y, pos = rd(raw, pos)
    if not (n and x and y) or n < 2 or n > 100000 then return nil end
    line.n = n
    line[1], line[2] = x0 + x / LQ, y0 + y / LQ
    for k = 2, n do
      local a, b
      a, pos = rd(raw, pos); b, pos = rd(raw, pos)
      if not (a and b) then return nil end
      x, y = x + unzig(a), y + unzig(b)
      line[2 * k - 1], line[2 * k] = x0 + x / LQ, y0 + y / LQ
    end
    out[i] = line
    if i % 64 == 0 then GN.Slice() end
  end
  return out, pos
end

-- Reads one list of walls from a block's bytes at pos: the count, a flat list of four numbers a wall (x1, y1, x2, y2 in world yards) and the new position, or nil for damaged data.
local function readWalls(raw, pos, x0, y0)
  local n
  n, pos = rd(raw, pos)
  if not n or n > 200000 then return nil end
  local w = {}
  for i = 1, n do
    local x, y, a, b
    x, pos = rd(raw, pos); y, pos = rd(raw, pos); a, pos = rd(raw, pos); b, pos = rd(raw, pos)
    if not (x and y and a and b) then return nil end
    a, b = unzig(a), unzig(b)
    local k = i * 4
    w[k - 3], w[k - 2], w[k - 1], w[k] = x0 + x / WQ, y0 + y / WQ, x0 + (x + a) / WQ, y0 + (y + b) / WQ
    if i % 256 == 0 then GN.Slice() end
  end
  return n, w, pos
end

-- Decodes one block (bx, by) of a tile (entry e = { offset, length }). Returns { nw, w = walls on the main level as a flat list of four numbers each (x1, y1, x2, y2), nw2, w2 = the
-- same for the other floors, contours = terrain contour lines with a level, streets = contour lines of the street surface, edges = lines, fill = 1 when the block has unwalkable ground (its picture is in a fill image, see Atlas.FillImage), else 0 }
-- in world yards, or nil for damaged data. Yields through GN.Slice inside a job.
local function decodeBlock(tile, e, bx, by)
  local ok, raw = pcall(C_EncodingUtil.DecompressString, sub(tile.s, e[1], e[1] + e[2] - 1), Enum.CompressionMethod.Zlib)
  if not (ok and type(raw) == "string") then return nil end
  GN.Slice()
  local x0, y0 = bx * Atlas.BLOCK, by * Atlas.BLOCK
  local nw, w, nw2, w2, pos
  nw, w, pos = readWalls(raw, 1, x0, y0)
  if not nw then return nil end
  nw2, w2, pos = readWalls(raw, pos, x0, y0)
  if not nw2 then return nil end
  local contours, streets, edges
  contours, pos = readLines(raw, pos, x0, y0, true)
  if not contours then return nil end
  streets, pos = readLines(raw, pos, x0, y0, true)
  if not streets then return nil end
  edges, pos = readLines(raw, pos, x0, y0, false)
  if not edges then return nil end
  local fill
  fill, pos = rd(raw, pos)
  if fill ~= 0 and fill ~= 1 then return nil end
  return { nw = nw, w = w, nw2 = nw2, w2 = w2, contours = contours, streets = streets, edges = edges, fill = fill }
end

-- Drops the least recently used blocks until the cap holds.
local function evict()
  while held > Atlas.maxBlocks do
    local oldest, oldKey
    for k, v in pairs(blocks) do
      if v and (not oldest or v.used < oldest) then oldest, oldKey = v.used, k end
    end
    if not oldKey then return end
    blocks[oldKey] = nil
    held = held - 1
  end
end

-- The decoded block (bx, by) of a map (block bx covers x from 64 bx to 64 bx + 64, likewise y), or nil when the atlas has none there. The block belongs to the tile its middle
-- lies in. Loads the data addon the first time. Yields through GN.Slice inside a job.
function Atlas.Block(map, bx, by)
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
      b = decodeBlock(tile, e, bx, by)
      if b then
        Atlas.stats.blocks, Atlas.stats.ms = Atlas.stats.blocks + 1, Atlas.stats.ms + (GN.clock() - t0)
        b.used, blocks[key] = blockTick, b
        held = held + 1
        evict()
        return b
      end
      Atlas.stats.bad = Atlas.stats.bad + 1
      GN.Fail("atlas", "block " .. key .. " would not decode")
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

-- Where the picture of the unwalkable ground of block (bx, by) lies: the file (a texture path, in the data addon's fill folder) and the part of it that is the block, as texture
-- coordinates left, right, top, bottom. A file holds Atlas.FILL_SUPER blocks along each side with north up and west at the left, named after the group it holds (f<x + 100>_<y + 100>.tga
-- with the group's block numbers divided by Atlas.FILL_SUPER, rounded down). Returns nil for a map without data or numbers that are not whole.
function Atlas.FillImage(map, bx, by)
  local region = GN.GoodNumber(map) and Atlas.regions[map]
  if not (region and GN.GoodXY(bx, by) and bx == floor(bx) and by == floor(by)) then return nil end
  local n = Atlas.FILL_SUPER
  local sx, sy = floor(bx / n), floor(by / n)
  local row, col = n - 1 - (bx - sx * n), n - 1 - (by - sy * n)
  return "Interface\\AddOns\\" .. region.addon .. "\\fill\\f" .. (sx + 100) .. "_" .. (sy + 100) .. ".tga", col / n, (col + 1) / n, row / n, (row + 1) / n
end

-- Where the picture of one layer's lines (`layer`: w, o, c or s) for block (bx, by) lies, as Atlas.FillImage gives the fill: the file and the part of it that is the block (left, right,
-- top, bottom). Returns nil when the map has no line images at all (the radar then draws the pieces), and false when it has them but none for this block's group (it has no lines of
-- that layer there). A file holds Atlas.LINE_SIDE[layer] blocks along each side, named <layer><x + 100>_<y + 100>.tga in the data addon's lines folder.
function Atlas.LineImage(map, layer, bx, by)
  local region, files, n = GN.GoodNumber(map) and Atlas.regions[map], GN.GoodNumber(map) and lineFiles[map], Atlas.LINE_SIDE[layer]
  if not (region and files and n and GN.GoodXY(bx, by) and bx == floor(bx) and by == floor(by)) then return nil end
  local sx, sy = floor(bx / n), floor(by / n)
  local key = (sx + 100) .. "_" .. (sy + 100)
  if not (files[layer] and files[layer][key]) then return false end
  local row, col = n - 1 - (bx - sx * n), n - 1 - (by - sy * n)
  return "Interface\\AddOns\\" .. region.addon .. "\\lines\\" .. layer .. key .. ".tga", col / n, (col + 1) / n, row / n, (row + 1) / n
end

-- Whether the atlas has a block under the world point (x, y).
function Atlas.Has(map, x, y)
  if not GN.GoodXY(x, y) then return false end
  return Atlas.Block(map, floor(x / 64), floor(y / 64)) ~= nil
end

-- Frees everything decoded (tests, memory reports).
function Atlas.Clear()
  tiles, blocks, held, misses = {}, {}, 0, 0
end
-- Forgets the line images registered for a map (tests). Returns what was registered (a table to give back to RegisterLines as `files`), or nil.
function Atlas.ClearLines(map)
  local was = lineFiles[map]
  lineFiles[map] = nil
  return was
end
