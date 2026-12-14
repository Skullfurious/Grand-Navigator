-- Grand Navigator roads: how much of a spot is painted road or a path people walk, read from RoadData.lua and TrailData.lua (both generated offline).
--   Roads.At(map, x, y) -> coverage 0..63 (0 off the road; the larger of the road and the walked path), or nil for a map with neither
--   Roads.Factor(map, x, y [, detour]) -> cost per yard for Search: 1 on a road, 1 + detour (default Roads.DETOUR) on bare ground, 1 where the map has no road data
-- A tile's runs are decoded to one string of 16384 level bytes the first time it is asked for, and kept (a tile with paint is 16 KB).
local GN = GrandNavigator
local floor, byte, char, rep = math.floor, string.byte, string.char, string.rep
local Roads = { DETOUR = 0.5, HW = 1.5 } -- bare ground costs half as much again as road (it was a fifth): at a fifth a route only took a road that was almost on its way
GN.Roads = Roads

local T = 1600 / 3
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

function Roads.Has(map) return (GN.RoadData ~= nil and GN.RoadData[map] ~= nil) or (GN.TrailData ~= nil and GN.TrailData[map] ~= nil) end

function Roads.At(map, x, y)
  local rd, td = GN.RoadData, GN.TrailData
  local roads, trails = rd and rd[map], td and td[map]
  if not (roads or trails) then return nil end
  local fx, fy = x / T, y / T
  local fxi, fyi = floor(fx), floor(fy)
  local r, c = 31 - fxi, 31 - fyi
  local key
  if r >= -512 and r < 512 and c >= -512 and c < 512 then
    local ki = (r + 512) * 1024 + c + 512
    key = KEYS[ki]
    if not key then key = r .. "_" .. c; KEYS[ki] = key end
  else
    key = r .. "_" .. c
  end
  local a = floor((1 - (fx - fxi)) * 128)
  local b = floor((1 - (fy - fyi)) * 128)
  if a > 127 then a = 127 end
  if b > 127 then b = 127 end
  local at = a * 128 + b + 1
  local cov = 0
  if roads then
    local m = decodedRoads[map]
    local cells = m and m[key]
    if cells == nil then cells = tileCells("RoadData", map, key) end
    if cells then cov = byte(cells, at) end
  end
  if trails then
    local m = decodedTrails[map]
    local cells = m and m[key]
    if cells == nil then cells = tileCells("TrailData", map, key) end
    if cells then
      local w = byte(cells, at)
      if w > cov then cov = w end
    end
  end
  return cov
end

function Roads.Factor(map, x, y, detour)
  local cov = Roads.At(map, x, y)
  if not cov then return 1 end
  return 1 + (detour or Roads.DETOUR) * (1 - cov / 63)
end
