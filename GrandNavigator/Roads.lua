-- Grand Navigator roads: how much of a spot is painted road or a path people walk, read from RoadData.lua and TrailData.lua (both generated offline).
--   Roads.At(map, x, y) -> coverage 0..63 (0 off the road; the larger of the road and the walked path), or nil for a map with neither
--   Roads.Factor(map, x, y [, detour]) -> cost per yard for Search: 1 on a road, 1 + detour (default Roads.DETOUR) on bare ground, 1 where the map has no road data
-- A tile's runs are decoded to one string of 16384 level bytes the first time it is asked for, and kept (a tile with paint is 16 KB).
local GN = GrandNavigator
local floor, byte, char, rep = math.floor, string.byte, string.char, string.rep
local Roads = { DETOUR = 0.5, HW = 1.5 } -- bare ground costs half as much again as road (it was a fifth): at a fifth a route only took a road that was almost on its way
GN.Roads = Roads

local B64 = {}
do
  local s = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  for i = 1, #s do B64[byte(s, i)] = i - 1 end
end

local decoded = { RoadData = {}, TrailData = {} } -- [table name][map][key] = string of 16384 bytes, or false
local decodedRoads, decodedTrails = decoded.RoadData, decoded.TrailData -- (the two caches, read directly on the hot path of Roads.At)

local KEYS = {} -- (row + 512) * 1024 + column + 512 -> "row_column", the key the data tables use (built once a tile: a lookup runs for every step of a search)

local function decode(runs)
  local parts, n = {}, 0
  for i = 1, #runs, 3 do
    local len = B64[byte(runs, i)] * 64 + B64[byte(runs, i + 1)]
    n = n + 1
    parts[n] = rep(char(B64[byte(runs, i + 2)]), len)
  end
  local s = table.concat(parts)
  if #s < 16384 then s = s .. rep("\0", 16384 - #s) end
  return s
end

-- The decoded cells of one tile of the named data table (RoadData or TrailData), or false when it has none.
local function tileCells(name, map, key)
  local cache = decoded[name]
  local m = cache[map]
  if not m then m = {}; cache[map] = m end
  local c = m[key]
  if c == nil then
    local data = GN[name] and GN[name][map]
    local runs = data and data[key]
    c = runs and decode(runs) or false
    m[key] = c
  end
  return c
end

local INV_T = 3 / 1600
local INV_63 = 1 / 63
-- Single-tile hot cache: A* expands neighbouring polygons inside the same tile >90% of the time, so caching the last decoded tile strings
-- skips all table/key hash lookups on the inner edge loop. Automatically invalidated if GN.RoadData or GN.TrailData is replaced.
local lastRD, lastTD, lastMap, lastR, lastC, lastHas, lastRoadCells, lastTrailCells

local function tilePair(map, r, c)
  local rd, td = GN.RoadData, GN.TrailData
  if rd == lastRD and td == lastTD and map == lastMap and r == lastR and c == lastC then
    return lastHas, lastRoadCells, lastTrailCells
  end
  local roads, trails = rd and rd[map], td and td[map]
  if not (roads or trails) then
    lastRD, lastTD, lastMap, lastR, lastC, lastHas, lastRoadCells, lastTrailCells = rd, td, map, r, c, false, false, false
    return false, false, false
  end
  local key
  if r >= -512 and r < 512 and c >= -512 and c < 512 then
    local ki = (r + 512) * 1024 + c + 512
    key = KEYS[ki]
    if not key then key = r .. "_" .. c; KEYS[ki] = key end
  else
    key = r .. "_" .. c
  end
  local rc, tc = false, false
  if roads then
    local m = decodedRoads[map]
    rc = m and m[key]
    if rc == nil then rc = tileCells("RoadData", map, key) end
  end
  if trails then
    local m = decodedTrails[map]
    tc = m and m[key]
    if tc == nil then tc = tileCells("TrailData", map, key) end
  end
  lastRD, lastTD, lastMap, lastR, lastC, lastHas, lastRoadCells, lastTrailCells = rd, td, map, r, c, true, rc, tc
  return true, rc, tc
end

function Roads.Has(map) return (GN.RoadData ~= nil and GN.RoadData[map] ~= nil) or (GN.TrailData ~= nil and GN.TrailData[map] ~= nil) end

function Roads.At(map, x, y)
  local fx, fy = x * INV_T, y * INV_T
  local fxi, fyi = floor(fx), floor(fy)
  local has, rc, tc = tilePair(map, 31 - fxi, 31 - fyi)
  if not has then return nil end
  local a = floor((1 - (fx - fxi)) * 128)
  local b = floor((1 - (fy - fyi)) * 128)
  if a > 127 then a = 127 end
  if b > 127 then b = 127 end
  local at = a * 128 + b + 1
  local cov = rc and byte(rc, at) or 0
  if tc then
    local w = byte(tc, at)
    if w > cov then cov = w end
  end
  return cov
end

function Roads.Factor(map, x, y, detour)
  local fx, fy = x * INV_T, y * INV_T
  local fxi, fyi = floor(fx), floor(fy)
  local has, rc, tc = tilePair(map, 31 - fxi, 31 - fyi)
  if not has then return 1 end
  local a = floor((1 - (fx - fxi)) * 128)
  local b = floor((1 - (fy - fyi)) * 128)
  if a > 127 then a = 127 end
  if b > 127 then b = 127 end
  local at = a * 128 + b + 1
  local cov = rc and byte(rc, at) or 0
  if tc then
    local w = byte(tc, at)
    if w > cov then cov = w end
  end
  return 1 + (detour or Roads.DETOUR) * (1 - cov * INV_63)
end

-- Faction-aware enemy hub avoidance: derives exclusively opposing-faction settlements from TransportData (neutral hubs that have
-- both Alliance and Horde nodes within 260 yd, like Booty Bay, Gadgetzan, Everlook, Moonglade and Light's Hope Chapel, are excluded).
-- Soft cost multiplier inside enemy guard perimeters: pass-through routes skirt enemy towns while routes starting or ending inside one still work.
local Hazards = { RADIUS = 100, BUFFER = 30, PENALTY = 8, END_SKIP = 300 }
GN.Hazards = Hazards
-- Cities and guarded towns that one flight master circle does not cover: { map, x, y, radius, owning faction, name }. The positions and radii are
-- estimates; check them in game. A route that starts or ends inside an area ignores that area.
Hazards.AREAS = {
  { 0, -8850, 620, 450, "A", "Stormwind" },
  { 0, -4920, -950, 300, "A", "Ironforge" },
  { 1, 9950, 2250, 400, "A", "Darnassus" },
  { 0, -9460, 60, 130, "A", "Goldshire" },
  { 0, -5600, -480, 130, "A", "Kharanos" },
  { 1, 9840, 960, 130, "A", "Dolanaar" },
  { 1, 1700, -4400, 420, "H", "Orgrimmar" },
  { 0, 1590, 240, 280, "H", "Undercity" },
  { 1, -1250, 80, 300, "H", "Thunder Bluff" },
  { 0, 2260, 290, 130, "H", "Brill" },
  { 1, 320, -4710, 130, "H", "Razor Hill" },
  { 1, -820, -4900, 120, "H", "Sen'jin Village" },
  { 1, -2330, -370, 130, "H", "Bloodhoof Village" },
}
local sqrt = math.sqrt
local hzCache = {} -- [map .. ":" .. enemyFaction] = { list = { { x, y, r, b, name }, ... }, byTile = { [tIdx] = { ... } } }

function Hazards.On() return GN.DB().opts.avoidEnemies ~= false end
function Hazards.SetOn(on)
  if on == false then GN.DB().opts.avoidEnemies = false else GN.DB().opts.avoidEnemies = nil end
  return Hazards.On()
end

function Hazards.Faction(opts)
  local f = opts and opts.faction
  if f == "A" or f == "H" then return f end
  if f == "Alliance" then return "A" elseif f == "Horde" then return "H" end
  local ufg = GN.Global and GN.Global("UnitFactionGroup")
  if type(ufg) == "function" then
    local ok, res = pcall(ufg, "player")
    if ok then
      if res == "Alliance" then return "A" elseif res == "Horde" then return "H" end
    end
  end
  return nil
end

local function buildHazards(map, enemy)
  local key = map .. ":" .. enemy
  local cached = hzCache[key]
  if cached ~= nil then return cached end
  local TR = GN.Transport
  local nodes = TR and TR.data and TR.data.nodes
  if not nodes then return false end
  local friendly = enemy == "A" and "H" or "A"
  local fList, eList = {}, {}
  for _, n in pairs(nodes) do
    if n[1] == map then
      if n[6] == friendly then fList[#fList + 1] = n
      elseif n[6] == enemy then eList[#eList + 1] = n end
    end
  end
  local list, byTile = {}, {}
  local R, B = Hazards.RADIUS, Hazards.BUFFER
  local T = 1600 / 3
  local function add(x, y, r, name, area)
    local rb = r + B
    local h = { x = x, y = y, r = r, rb = rb, rb2 = rb * rb, name = name, area = area }
    list[#list + 1] = h
    local r0, r1 = 31 - floor((x + rb) / T), 31 - floor((x - rb) / T)
    local c0, c1 = 31 - floor((y + rb) / T), 31 - floor((y - rb) / T)
    for tr = r0, r1 do
      for tc = c0, c1 do
        local ti = tr * 64 + tc
        local b = byTile[ti]
        if not b then b = {}; byTile[ti] = b end
        b[#b + 1] = h
      end
    end
  end
  for _, a in ipairs(Hazards.AREAS) do
    if a[1] == map and a[5] == enemy then add(a[2], a[3], a[4], a[6], true) end
  end
  for _, n in ipairs(eList) do
    local x, y = n[2], n[3]
    local neutral = false
    for _, fn in ipairs(fList) do
      local dx, dy = fn[2] - x, fn[3] - y
      if dx * dx + dy * dy <= 260 * 260 then neutral = true break end
    end
    if not neutral then add(x, y, R, n[5]) end
  end
  cached = #list > 0 and { list = list, byTile = byTile } or false
  hzCache[key] = cached
  return cached
end

function Hazards.For(map, from, to, opts)
  if opts and opts.avoidEnemies == false then return nil end
  if not (opts and opts.avoidEnemies == true) and not Hazards.On() then return nil end
  local f = Hazards.Faction(opts)
  if not f then return nil end
  local enemy = f == "A" and "H" or "A"
  local base = buildHazards(map, enemy)
  if not base then return nil end
  -- Exclude any hazard within END_SKIP yd of from or to so entering/leaving an enemy hub (or its gates) still routes cleanly.
  local skip
  local skip2 = Hazards.END_SKIP * Hazards.END_SKIP
  for _, h in ipairs(base.list) do
    local dfx, dfy = from.x - h.x, from.y - h.y
    local dtx, dty = to.x - h.x, to.y - h.y
    local near2 = h.area and h.rb2 or skip2 -- a flight master circle is also dropped near an end; an area only when an end is inside it
    if dfx * dfx + dfy * dfy <= near2 or dtx * dtx + dty * dty <= near2 then
      skip = skip or {}
      skip[h] = true
    end
  end
  if not skip then return base end
  local list, byTile = {}, {}
  for _, h in ipairs(base.list) do if not skip[h] then list[#list + 1] = h end end
  if #list == 0 then return nil end
  for ti, b in pairs(base.byTile) do
    local nb = {}
    for _, h in ipairs(b) do if not skip[h] then nb[#nb + 1] = h end end
    if #nb > 0 then byTile[ti] = nb end
  end
  return { list = list, byTile = byTile }
end

function Hazards.Factor(hz, tIdx, x, y)
  local list = hz.byTile[tIdx]
  if not list then return 1 end
  local best = 1
  local pen = Hazards.PENALTY
  for i = 1, #list do
    local h = list[i]
    local dx, dy = x - h.x, y - h.y
    local d2 = dx * dx + dy * dy
    if d2 < h.rb2 then
      local d = sqrt(d2)
      local f = d <= h.r and pen or (1 + (pen - 1) * (h.rb - d) / (h.rb - h.r))
      if f > best then best = f end
    end
  end
  return best
end

function Hazards.LegPenalty(hz, tile, g1, g2, str)
  local list = hz.byTile[tile]
  if not list then return 0 end
  local function hit(x, y)
    for i = 1, #list do
      local h = list[i]
      local dx, dy = x - h.x, y - h.y
      if dx * dx + dy * dy < h.rb2 then return true end
    end
    return false
  end
  if hit(g1[1], g1[2]) or hit(g2[1], g2[2]) then return 1200 end
  if str then
    for x, y in string.gmatch(str, "([%-%d%.]+),([%-%d%.]+),[%-%d%.]+%a?[;]?") do
      if hit(tonumber(x), tonumber(y)) then return 1200 end
    end
  end
  return 0
end

-- Visible creature positions are optional. Keep only unit tokens between searches.
local plates = {}
Hazards.liveCosts = setmetatable({}, { __mode = "k" })
-- Queue one check after a new nameplate appears, even when several arrive together.
GN.On("NAME_PLATE_UNIT_ADDED", function(_, unit)
  if GN.Env.secret(unit) or type(unit) ~= "string" then return end
  plates[unit] = true
  Hazards.pending = true
end)
-- A token may be reused for another unit after its plate disappears.
GN.On("NAME_PLATE_UNIT_REMOVED", function(_, unit)
  if not GN.Env.secret(unit) and type(unit) == "string" then plates[unit] = nil end
end)
-- Zone changes invalidate the previous map's tokens.
GN.On("PLAYER_LEAVING_WORLD", function() plates = {}; Hazards.pending = nil end)

-- Ignore unavailable and protected unit properties.
local function readUnit(fn, unit)
  if not fn then return nil end
  local ok, v = pcall(fn, unit)
  if ok and not GN.Env.secret(v) then return v end
end

-- Freeze one local risk field for all stages of a search. Positions are accepted only
-- when the player's own coordinates establish the axis order on this map.
function Hazards.Snapshot(map, px, py, goal)
  if not Hazards.On() or GN.Restricted() or GN.IsGhost() then return end
  local pos, enemy = GN.Global("UnitPosition"), GN.Global("UnitIsEnemy")
  if not pos or not enemy then return end
  local ok, a, b, _, m = pcall(pos, "player")
  if not ok or not GN.GoodXY(a, b) or not GN.Finite(m) or m ~= map then return end
  local normal = (a - px)^2 + (b - py)^2 <= 16
  local reversed = (b - px)^2 + (a - py)^2 <= 16
  if normal == reversed then return end
  local player, dead, level = GN.Global("UnitIsPlayer"), GN.Global("UnitIsDeadOrGhost"), GN.Global("UnitLevel")
  local pl = readUnit(level, "player")
  local cells
  -- A hostile creature influences only cells within its estimated aggro radius.
  local function add(unit)
    local valid, hostile = pcall(enemy, "player", unit)
    if not valid or GN.Env.secret(hostile) or not hostile then return end
    if readUnit(player, unit) ~= false or readUnit(dead, unit) ~= false then return end
    local found, x, y, _, world = pcall(pos, unit)
    if not found or not GN.GoodXY(x, y) or not GN.Finite(world) or world ~= map then return end
    if reversed then x, y = y, x end
    if (x - px)^2 + (y - py)^2 > 120^2 or (x - goal.x)^2 + (y - goal.y)^2 < 8^2 then return end
    local lv = readUnit(level, unit)
    local delta = GN.Finite(lv) and GN.Finite(pl) and pl > 0 and (lv < 0 and 8 or lv - pl) or 0
    local r = math.max(6, math.min(30, 20 + delta))
    local h = { x, y, r*r }
    cells = cells or {}
    for i = floor((x-r)/32), floor((x+r)/32) do
      for j = floor((y-r)/32), floor((y+r)/32) do
        local key = i * 65536 + j
        local list = cells[key] or {}
        cells[key], list[#list+1] = list, h
      end
    end
  end
  add("target")
  local n = 0
  for unit in pairs(plates) do
    add(unit)
    n = n + 1
    if n >= 40 then break end
  end
  if not cells then return end
  local token = {}
  -- Overlapping packs use the strongest cost, never an impassable wall.
  Hazards.liveCosts[token] = function(x, y)
    local list = cells[floor(x/32)*65536 + floor(y/32)]
    if not list then return 1 end
    local best = 1
    for i = 1, #list do
      local h = list[i]
      local dx, dy = x-h[1], y-h[2]
      local f = 5 - 4*(dx*dx + dy*dy)/h[3]
      if f > best then best = f end
    end
    return best
  end
  return token
end
