-- Grand Navigator roads: how much of a spot is painted road, read from RoadData.lua (the terrain's own road textures, baked by gn-tools/roads).
--   Roads.At(map, x, y) -> coverage 0..63 (0 off the road), or nil for a map without road data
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

local decoded = {} -- [map][key] = string of 16384 bytes, or false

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

local function tileCells(map, key)
  local m = decoded[map]
  if not m then m = {}; decoded[map] = m end
  local c = m[key]
  if c == nil then
    local data = GN.RoadData and GN.RoadData[map]
    local runs = data and data[key]
    c = runs and decode(runs) or false
    m[key] = c
  end
  return c
end

function Roads.Has(map) return GN.RoadData ~= nil and GN.RoadData[map] ~= nil end

function Roads.At(map, x, y)
  local data = GN.RoadData and GN.RoadData[map]
  if not data then return nil end
  local fx, fy = x / T, y / T
  local r, c = 31 - floor(fx), 31 - floor(fy)
  local cells = tileCells(map, r .. "_" .. c)
  if not cells then return 0 end
  local a = floor((1 - (fx - floor(fx))) * 128)
  local b = floor((1 - (fy - floor(fy))) * 128)
  if a > 127 then a = 127 end
  if b > 127 then b = 127 end
  return byte(cells, a * 128 + b + 1)
end

function Roads.Factor(map, x, y, detour)
  local cov = Roads.At(map, x, y)
  if not cov then return 1 end
  return 1 + (detour or Roads.DETOUR) * (1 - cov / 63)
end
