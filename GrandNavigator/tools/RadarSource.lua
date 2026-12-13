-- Grand Navigator radar source: the one radar file that knows about navigation. It tells the radar (tools/Radar.lua) where the player is, which lines to draw (the walls of
-- buildings that stand in the player's way, the edge of the ground that cannot be walked and the contour lines, all from the atlas) and which routes to draw, from the
-- floor memory and the overlay's route layers. Radar.lua draws what this gives it and reads nothing else of the navigation code, so the two can change apart; the contract
-- is at the top of Radar.lua.

local GN = GrandNavigator
local Atlas, Overlay = GN.Atlas, GN.Overlay
local floor = math.floor

local Source = {}
GN.RadarSource = Source
Source.BODY_LOW, Source.BODY_HIGH = 0.5, 1.8   -- yards above the player's feet: a wall is in the way when it stands anywhere between these heights

-- Whether the radar should draw nothing now: inside an instance (the client hides positions there), with the world map open (it would cover it), or on a flight
-- path (the height of a gryphon says nothing about the floor).
function Source.Hidden()
  local restricted, why = GN.Restricted()
  if restricted and why == "instance" then return true end
  if GN.Env.onTaxi() then return true end
  return WorldMapFrame ~= nil and WorldMapFrame.IsShown ~= nil and WorldMapFrame:IsShown() and true or false
end

-- The height of the layer the floor memory would take while it is unsure which one the player stands on (Floor.Prefer: the highest layer that is a real surface,
-- which is the street of a city built over open ground, not the terrain below it); nil when it is sure or has nothing to go on. Worked out again only when the
-- place moves 24 yd or the memory's hypotheses change, since the radar asks every frame.
local guessed = {}
function Source.Guess()
  local st = GN.Floor and GN.Floor.state
  if not (st and st.map and not st.known and #st.hyp > 1 and GN.Floor.Prefer) then return nil end
  local x, y = st.x, st.y
  if not GN.GoodXY(x, y) then return nil end
  local key = st.map .. ":" .. math.floor(x / 24) .. ":" .. math.floor(y / 24) .. ":" .. #st.hyp .. ":" .. tostring(st.how)
  if guessed.key ~= key then
    local _, z = GN.Floor.Prefer()
    guessed.key, guessed.z = key, GN.GoodNumber(z) and z or nil
  end
  return guessed.z
end

-- The player's place: map, x, y and the height the floor memory has when it knows one, or the height it would pick when it does not (Source.Guess).
function Source.Player()
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  local st = GN.Floor and GN.Floor.state
  if GN.Env.onTaxi() then return map, x, y, nil end
  return map, x, y, (st and st.known) and st.z or Source.Guess()
end

function Source.Facing() return GN.Facing() end

-- The lines of the square of `size` yards round (cx, cy), which is a block of the atlas (the radar's cell): { walls, edges, contours, index }, each a list of segments
-- { x1, y1, x2, y2 } in world yards, and `dep` whether the square has walls at all (so which are in the way depends on the height). `walls` holds the walls that stand in the way of a walker at height z (all of them for a z of nil: a floor is not known, so none are
-- drawn: only the ground's own lines come then), `edges` the edge of the ground that cannot be walked, `contours` the contour lines and `index` every fifth of them. Empty lists
-- where the atlas has no block. Yields through GN.Slice inside a job.
function Source.Lines(map, cx, cy, size, z)
  local out = { walls = {}, edges = {}, contours = {}, index = {}, dep = false }
  if not (GN.GoodNumber(map) and GN.GoodXY(cx, cy) and size == Atlas.BLOCK) then return out end
  local b = Atlas.Block(map, floor(cx / size), floor(cy / size))
  if not b then return out end
  out.dep = b.nw > 0
  if z ~= nil and not GN.GoodNumber(z) then z = nil end
  if z then
    local w, walls, n, lo, hi = b.w, out.walls, 0, Source.BODY_LOW, Source.BODY_HIGH
    for i = 1, b.nw do
      local k = i * 6
      if w[k] > z + lo and w[k - 1] < z + hi then -- its heights reach into the band of a walker
        n = n + 1
        walls[n] = { w[k - 5], w[k - 4], w[k - 3], w[k - 2] }
      end
      if i % 512 == 0 then GN.Slice() end
    end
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
