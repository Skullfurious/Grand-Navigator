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

-- The lines of the square of `size` yards round (cx, cy), which is a block of the atlas (the radar's cell): { walls, floors, edges, contours, index, streets, sindex, fill }, each but
-- `fill` a list of segments { x1, y1, x2, y2 } in world yards: `walls` the walls on the main walkable level, `floors` the walls
-- of the other floors, `edges` the edge of the ground that cannot be walked, `contours` the terrain's contour lines and `index` every fifth of them, `streets` the contour lines of
-- the street surface and `sindex` every fifth of them, `fill` the picture of the unwalkable ground: { file, left, right, top, bottom } (a texture and the part of it
-- that is this square), or nil when there is none. Empty lists where the atlas has no block. With `pictures` the lines are not cut into pieces when the atlas has line images: the result
-- then has `images` instead, { w, o, c, s } (walls and ground edges, other floors, terrain contours, street contours), each { file, left, right, top, bottom } like `fill` or nil
-- where the group has no lines of that layer, and the lists stay empty. `detail` thins what is drawn faintly (never the walls on the main level or the edges of the ground, nor the index
-- lines): "full" gives everything; "balanced" leaves out the odd levels of the plain contour and street lines and the walls of other floors under FLOOR_MIN.balanced yards;
-- "light" leaves out all plain contour and street lines and the walls of other floors under FLOOR_MIN.light yards. Anything else is "full". Yields through GN.Slice inside a job.
Source.FLOOR_MIN = { balanced = 2, light = 4 }
function Source.Lines(map, cx, cy, size, pictures, detail)
  local out = { walls = {}, floors = {}, edges = {}, contours = {}, index = {}, streets = {}, sindex = {} }
  if not (GN.GoodNumber(map) and GN.GoodXY(cx, cy) and size == Atlas.BLOCK) then return out end
  local b = Atlas.Block(map, floor(cx / size), floor(cy / size))
  if not b then return out end
  if pictures then
    local bx, by = floor(cx / size), floor(cy / size)
    local images = {}
    for _, l in ipairs(Atlas.LINE_LAYERS) do
      local file, a, c, d, e = Atlas.LineImage(map, l, bx, by)
      if file == nil then images = nil; break end
      if file then images[l] = { file = file, a, c, d, e } end
    end
    if images then
      out.images = images
      if b.fill == 1 then
        local file, l, r, t, bt = Atlas.FillImage(map, bx, by)
        if file then out.fill = { file = file, l, r, t, bt } end
      end
      return out
    end
  end
  -- copies the walls of a packed list (four numbers each) into dst, leaving out those shorter than `shortest` yards; each wall of the list is kept when that is 0
  local function flat(src, n, dst, shortest)
    local at, least = 0, (shortest or 0) ^ 2
    for i = 1, n do
      local k = i * 4
      local dx, dy = src[k - 1] - src[k - 3], src[k] - src[k - 2]
      if dx * dx + dy * dy >= least then at = at + 1; dst[at] = { src[k - 3], src[k - 2], src[k - 1], src[k] } end
      if i % 512 == 0 then GN.Slice() end
    end
  end
  flat(b.w, b.nw, out.walls)
  flat(b.w2, b.nw2, out.floors, Source.FLOOR_MIN[detail])
  if b.fill == 1 then
    local file, l, r, t, bt = Atlas.FillImage(map, floor(cx / size), floor(cy / size))
    if file then out.fill = { file = file, l, r, t, bt } end
  end
  local function chains(lines, plain, marked)
    local n, m = #plain, marked and #marked or 0
    for _, line in ipairs(lines) do
      local list, at = plain, n
      local drawn = true
      if marked then
        if line.level % Atlas.INDEX_EVERY == 0 then list, at = marked, m
        elseif detail == "light" or (detail == "balanced" and line.level % 2 ~= 0) then drawn = false end
      end
      if drawn then
        for k = 1, line.n - 1 do at = at + 1; list[at] = { line[2 * k - 1], line[2 * k], line[2 * k + 1], line[2 * k + 2] } end
        if list == plain then n = at else m = at end
      end
    end
    GN.Slice()
  end
  chains(b.edges, out.edges)
  chains(b.contours, out.contours, out.index)
  chains(b.streets, out.streets, out.sindex)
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
