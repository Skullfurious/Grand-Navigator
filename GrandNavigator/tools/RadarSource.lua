-- Grand Navigator radar source: the one radar file that knows about navigation. It tells the radar (tools/Radar.lua) where the player is, which lines to draw (the walls of
-- buildings, the edge of the ground that cannot be walked and the contour lines, all from the atlas) and which routes to draw, from the overlay's route layers. Radar.lua draws what this gives it and reads nothing else of the navigation code, so the two can change apart; the contract
-- is at the top of Radar.lua.

local GN = GrandNavigator
local Atlas, Overlay = GN.Atlas, GN.Overlay
local floor = math.floor

local Source = {}
GN.RadarSource = Source

-- Whether the radar should draw nothing now: inside an instance (the client hides positions there), with the world map open (it would cover it), or on a flight
-- path.
function Source.Hidden()
  local restricted, why = GN.Restricted()
  if restricted and why == "instance" then return true end
  if GN.Env.onTaxi() then return true end
  return WorldMapFrame ~= nil and WorldMapFrame.IsShown ~= nil and WorldMapFrame:IsShown() and true or false
end

-- The player's place: map, x, y; nil when there is none. Nothing the radar draws depends on the height.
function Source.Player()
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  return map, x, y
end

function Source.Facing() return GN.Facing() end

-- The lines of the square of `size` yards round (cx, cy), which is a block of the atlas (the radar's cell): { walls, edges, contours, index }, each a list of segments
-- { x1, y1, x2, y2 } in world yards: `walls` the walls on the main walkable level, `edges` the edge of the ground that cannot be walked, `contours` the contour lines and
-- `index` every fifth of them. Empty lists where the atlas has no block. Yields through GN.Slice inside a job.
function Source.Lines(map, cx, cy, size)
  local out = { walls = {}, edges = {}, contours = {}, index = {} }
  if not (GN.GoodNumber(map) and GN.GoodXY(cx, cy) and size == Atlas.BLOCK) then return out end
  local b = Atlas.Block(map, floor(cx / size), floor(cy / size))
  if not b then return out end
  local w, walls = b.w, out.walls
  for i = 1, b.nw do
    local k = i * 4
    walls[i] = { w[k - 3], w[k - 2], w[k - 1], w[k] }
    if i % 512 == 0 then GN.Slice() end
  end
  local n = 0
  for _, line in ipairs(b.edges) do
    for k = 1, line.n - 1 do n = n + 1; out.edges[n] = { line[2 * k - 1], line[2 * k], line[2 * k + 1], line[2 * k + 2] } end
  end
  GN.Slice()
  for _, line in ipairs(b.contours) do
    local list = line.level % Atlas.INDEX_EVERY == 0 and out.index or out.contours
    local m = #list
    for k = 1, line.n - 1 do m = m + 1; list[m] = { line[2 * k - 1], line[2 * k], line[2 * k + 1], line[2 * k + 2] } end
  end
  return out
end

function Source.Routes(map)
  local out = {}
  for _, layer in pairs(Overlay.layers) do
    if type(layer.points) == "table" and (layer.map == nil or layer.map == map) then
      out[#out + 1] = { points = layer.points, color = layer.color }
    end
  end
  return out
end

local ok, why = GN.Radar.SetSource(Source)
if not ok then GN.Fail("radar source", "the radar lacks " .. tostring(why)) end
