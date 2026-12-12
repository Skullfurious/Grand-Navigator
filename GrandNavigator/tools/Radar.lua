-- Grand Navigator radar: a see-through map laid over the game view and kept centred on you, in the manner of Path of Exile's overlay map. It shows where you
-- can walk and where you cannot: the ground you cannot walk on is filled in one soft colour, its edge is drawn as a wall line, your route is drawn over it, and an
-- arrow marks you in the middle. North is up. Nothing in it can be clicked: the mouse goes through to the game.
--   /gn radar [on | off | config | scale N | alpha N | size N | fill N | walls N | slopes N | roads N | detail N | fade on|off | unlock | lock | reset]
-- THIS FILE KNOWS NOTHING OF NAVIGATION. It draws what a source gives it (Radar.SetSource; tools/RadarSource.lua is the one that reads the mesh, the floor and the
-- routes) and needs only the add-on's plumbing (jobs, saved options, the world frame). A source is a table of functions:
--   Player()                              -> map, x, y, z   the player's place (z may be nil); nil map: nothing to draw
--   Hidden()                              -> true while nothing should be drawn (combat, an instance, the world map open)
--   Facing()                              -> radians        the way the player faces
--   Surface(map, x, y, z, R)              -> any value      what the walkable ground connected to the player is, within R yards; may yield (GN.Slice)
--   Walls(map, cx, cy, size, res, z, surface) -> { {x1, y1, x2, y2}, ... }   the wall segments of the square of `size` yards round (cx, cy), world yards, each wall
--                                          in one square only (a square owns the walls on its east and north sides); found at `res` yards a sample; may yield
--   Blocked(map, cx, cy, size, res, z, surface) -> blocked, steep   the ground in the square of `size` yards around (cx, cy) that cannot be walked, as
--                                          { {x0, y0, x1, y1}, ... } axis-aligned rectangles in world yards found at `res` yards a sample, and (second, optional)
--                                          the ground too steep to climb in the same form; may yield
--   Roads(map, cx, cy, size, res, z, surface) -> { {x0, y0, x1, y1}, ... }   optional: the painted road and the walked paths over the walkable ground of the same
--                                          square, as rectangles in world yards (a source without it draws none); may yield
--   Routes(map)                           -> { { points = { {x, y, ...}, ... }, color = {r, g, b} }, ... }   the routes to draw
-- How it stays cheap. The world is cut into cells of Radar.CELL yards. A background job asks the source for each cell once (nearest to where you are heading
-- first, so cells are ready before they come into view) and lays it out on a frame of its own: rectangles for the fill, the roads and the steep ground, thin
-- rotated rectangles for the walls.
-- A finished cell is anchored, then shown at alpha 0 and fades in. Walking only moves one frame, by whole screen pixels; fill rectangles lie on whole pixels
-- and so do not shimmer as they slide. A soft round mask (media/radar_mask.tga, `fade`) fades everything toward the edge of the square. Only the route is
-- placed again as you move. Settings that change the cells (scale, size, detail, fill, walls, slopes or roads on or off) are applied after they have stopped changing for
-- Radar.SETTLE seconds, so a slider can be dragged and watched. Saved in GrandNavigatorDB.opts: radar, radarScale, radarAlpha, radarSize, radarFill,
-- radarWalls, radarDetail, radarFade, radarShatter, radarMark, radarAt; defaults are not saved.
-- The idea follows Path of Exile's overlay map; the code is written for this add-on.

local GN = GrandNavigator
local sqrt, floor, ceil, abs, min, max = math.sqrt, math.floor, math.ceil, math.abs, math.min, math.max
local atan2 = math.atan2 or function(y, x) return math.atan(y / x) + ((x < 0) and (y >= 0 and math.pi or -math.pi) or 0) end

local Radar = {}
GN.Radar = Radar

Radar.CELL = 64                  -- yards: the side of a cell
Radar.AHEAD = 64                 -- yards beyond the edge of the view that cells are laid out, so they are ready before you get there
Radar.MAX_YARDS = 230            -- cells further from you than this are never laid out
Radar.MAX_CELLS = 64             -- cells kept at once; the nearest ones
Radar.CELL_FILL, Radar.CELL_WALLS = 600, 400   -- rectangles and wall segments in one cell
Radar.LOOK_SECONDS = 3           -- cells are laid out in the order of their distance from where you will be in this many seconds
Radar.REACH_YARDS = 40           -- the walkable ground is asked for again after you have walked this far from where it was asked for
Radar.FADE_IN = 0.4              -- seconds a finished cell takes to fade in
Radar.SETTLE = 0.3               -- seconds a setting that changes the cells must stay as it is before they are laid out again
Radar.LOST_SECONDS = 2           -- the picture is kept this long when the client does not give the position
Radar.FLOOR_GAP, Radar.FLOOR_SECONDS = 40, 1   -- another floor: this many yards of height away from the cells' height, this many seconds on end
Radar.RETRY_SECONDS = 5          -- a failed job is not started again for this long
Radar.MAX_ROUTE = 400            -- route segments drawn
Radar.PLACE_EVERY = 25           -- rectangles placed between two checks of the frame budget
Radar.ROUTE_YARDS, Radar.ROUTE_SECONDS = 3, 0.5   -- the route is placed again after this much walking, or this long (it slides with the map in between)
Radar.LEAD_YARDS = 60            -- a route whose first point is this near you starts at you
Radar.MAX_LEAD = 6               -- live first legs (from you to the route) drawn
Radar.MAX_BEADS = 600            -- dots of a route drawn at once (the dotted look)
Radar.BEAD_PIXELS = 4            -- the dotted look: a dot is 2.2 times this wide, one every 4 times this
Radar.GROW_YARDS = 160           -- yards a second that a new route grows outward from you
Radar.BEAD_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"   -- the round mask of a dot
Radar.REBASE_YARDS = 2500        -- the fields hang from a point; when you are this far from it the point is moved to you
Radar.DEFAULT_PLACE = { "CENTER", "CENTER", 0, 0 }
Radar.COLOR = { 0.82, 0.93, 1 }  -- the fill: one solid colour
Radar.WALL_COLOR = { 0.55, 0.82, 0.95 } -- the terrain lines: pale blue, drawn with the soft strip Radar.LINE
Radar.SLOPE_COLOR = { 1, 0.72, 0.38 } -- ground too steep to climb: a warm tint, so it reads apart from the fill
Radar.ROAD_COLOR = { 0.92, 0.8, 0.55 } -- the painted road and the walked paths: sand, so open ground shows where people go
Radar.ROUTE_COLOR = { 1, 0.82, 0.22 } -- a route with no colour of its own
Radar.WALL_PIXELS, Radar.ROUTE_PIXELS = 7, 3   -- widths in screen pixels (a terrain line is a bright core of about a third of it inside a glow)
Radar.WALL_EXTEND = 1.5                        -- pixels a terrain line runs past each end, so the corners of a chain of lines are closed
Radar.LINE = "Interface\\AddOns\\GrandNavigator\\media\\radar_line"
Radar.MASK = "Interface\\AddOns\\GrandNavigator\\media\\radar_mask"
-- The numbers a user can change: name -> { saved key, lowest, highest, default, decimals, step, label }. The settings window and the slash command read this.
Radar.NUMBERS = {
  scale = { "radarScale", 1.5, 12, 2, 2, 0.5, "Zoom (pixels a yard)" },
  size = { "radarSize", 200, 1400, 650, 0, 50, "Size (pixels)" },
  alpha = { "radarAlpha", 0.1, 1, 1, 2, 0.05, "Terrain and route (all of it)" },
  route = { "radarRoute", 0.1, 1, 0.6, 2, 0.05, "Route and target" },
  routeSize = { "radarRouteSize", 0.4, 2, 0.7, 2, 0.05, "Route thickness and dots" },
  fill = { "radarFill", 0, 1, 0.08, 2, 0.02, "Unwalkable fill (0 = off)" },
  walls = { "radarWalls", 0, 1, 0.9, 2, 0.05, "Terrain lines (0 = off)" },
  slopes = { "radarSlopes", 0, 1, 0.1, 2, 0.05, "Steep slopes (0 = off)" },
  roads = { "radarRoads", 0, 1, 0, 2, 0.05, "Roads and paths (0 = off)" },
  icons = { "radarIcons", 0, 1, 0.8, 2, 0.05, "Quest and service icons (0 = off)" },
  labels = { "radarLabels", 0, 1, 0.55, 2, 0.05, "Names beside the icons (0 = off)" },
  player = { "radarPlayer", 0, 1, 0.7, 2, 0.05, "Your arrow" },
  detail = { "radarDetail", 1, 4, 1, 1, 0.5, "Fill detail (yards a sample)" },
  arrow = { "radarArrow", 16, 120, 46, 0, 2, "Your arrow (pixels)" },
  cone = { "radarCone", 0, 1, 0.55, 2, 0.05, "Cone of vision (0 = off)" },
  decay = { "radarDecay", 0, 2, 0.8, 1, 0.1, "Shatter when it hides (seconds, 0 = off)" },
}
Radar.ORDER = { "scale", "size", "alpha", "route", "routeSize", "walls", "fill", "slopes", "roads", "icons", "labels", "player", "arrow", "cone", "detail", "decay" }
Radar.CONE_YARDS = 30             -- how far the cone of vision reaches in front of you, in yards (at the zoom in force)
Radar.RIM = 1.3                  -- the black outline behind your arrow is this much larger than it
Radar.CONE = "Interface\\AddOns\\GrandNavigator\\media\\radar_cone"

local function opts() return GN.DB().opts end

-- Settings ---------------------------------------------------------------------------------------------------------------------------
function Radar.On() return opts().radar == true end
function Radar.SetOn(on)
  opts().radar = on and true or nil
  if GN.Overlay and GN.Overlay.Refresh then GN.Overlay.Refresh() end
  if Radar.Apply then Radar.Apply() end
  return Radar.On()
end
-- The value of a number setting: the saved one when it is a real number in range, else the default. Nothing for a name that is not a setting.
function Radar.Get(name)
  local spec = Radar.NUMBERS[name]
  if not spec then return nil end
  local v = opts()[spec[1]]
  if type(v) == "number" and GN.Finite(v) and v >= spec[2] and v <= spec[3] then return v end
  return spec[4]
end
-- Sets a number setting from a number or a numeric string: clamped to its range, rounded to its decimals, saved (a default is not). Returns the value in force,
-- or false and a reason for a name that is not a setting or a value that is not a number. Changes that need the cells laid out again are applied after SETTLE.
function Radar.Set(name, v)
  local spec = Radar.NUMBERS[name]
  if not spec then return false, "no such setting" end
  if type(v) == "string" then v = tonumber(v) end
  if type(v) ~= "number" or not GN.Finite(v) then return false, "not a number" end
  v = max(spec[2], min(spec[3], v))
  v = floor(v * 10 ^ spec[5] + 0.5) / 10 ^ spec[5]
  opts()[spec[1]] = v ~= spec[4] and v or nil
  if Radar.ApplyLive then Radar.ApplyLive() end
  return v
end
function Radar.Scale() return Radar.Get("scale") end
function Radar.Size() return floor(Radar.Get("size") + 0.5) end
function Radar.Alpha() return Radar.Get("alpha") end
function Radar.RouteAlpha() return Radar.Get("route") end
function Radar.RouteSize() return Radar.Get("routeSize") end
function Radar.IconAlpha() return Radar.Get("icons") end
function Radar.LabelAlpha() return Radar.Get("labels") end
function Radar.PlayerAlpha() return Radar.Get("player") end
function Radar.Fill() return Radar.Get("fill") end
function Radar.Walls() return Radar.Get("walls") end
function Radar.Detail() return Radar.Get("detail") end
function Radar.Slopes() return Radar.Get("slopes") end
function Radar.Roads() return Radar.Get("roads") end
function Radar.Decay() return Radar.Get("decay") end
function Radar.Cone() return Radar.Get("cone") end
function Radar.Arrow() return floor(Radar.Get("arrow") + 0.5) end
-- Zooms the radar one step in (dir above 0) or out (below 0): the scale times 1.2 either way, kept in its range and saved. Returns the scale in force, or false and
-- a reason for a direction that is not a number.
function Radar.Zoom(dir, why)
  if type(dir) ~= "number" or not GN.Finite(dir) or dir == 0 then return false, "not a direction" end
  local before = Radar.Get("scale")
  local now = Radar.Set("scale", before * (dir > 0 and 1.2 or 1 / 1.2))
  GN.Trace("radar", "zoom %s: %.2f -> %s", tostring(why or "call"), before, tostring(now))
  return now
end
-- Puts every number setting back to its default.
function Radar.Defaults()
  for _, spec in pairs(Radar.NUMBERS) do opts()[spec[1]] = nil end
  opts().radarFade, opts().radarShatter, opts().radarMark = nil, nil, nil
  opts().radarGivers, opts().radarObjectives, opts().radarServices, opts().radarNames = nil, nil, nil, nil
  if Radar.ApplyLive then Radar.ApplyLive() end
  if Radar.ApplyFade then Radar.ApplyFade() end
end
-- Whether everything fades out toward the edge of the square (on by default); off leaves a hard edge.
function Radar.FadeOn() return opts().radarFade ~= false end
-- Whether the radar breaks apart and drifts away when it goes (on by default); off lets it fade away whole. How long either takes is `decay`.
function Radar.ShatterOn() return opts().radarShatter ~= false end
function Radar.SetShatter(on)
  if on then opts().radarShatter = nil else opts().radarShatter = false end
  return Radar.ShatterOn()
end
-- The mark where a route ends: "pirate" (a drawn red X, the default) or "classic" (two crossed bars).
function Radar.MarkStyle() return opts().radarMark == "classic" and "classic" or "pirate" end
-- Chooses the mark ("pirate" or "classic"; anything else changes nothing); returns the style in force.
function Radar.SetMarkStyle(style)
  if style == "classic" then opts().radarMark = "classic" elseif style == "pirate" then opts().radarMark = nil end
  return Radar.MarkStyle()
end
function Radar.SetFade(on)
  if on then opts().radarFade = nil else opts().radarFade = false end
  if Radar.ApplyFade then Radar.ApplyFade() end
  return Radar.FadeOn()
end

-- Where a place saved by a drag is usable: { point, relPoint, x, y } with known anchor names and offsets within the screen.
local POINTS = { CENTER = true, TOP = true, BOTTOM = true, LEFT = true, RIGHT = true, TOPLEFT = true, TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true }
function Radar.ValidPlace(p)
  return type(p) == "table" and POINTS[p[1]] == true and POINTS[p[2]] == true and type(p[3]) == "number" and type(p[4]) == "number"
    and GN.Finite(p[3]) and GN.Finite(p[4]) and abs(p[3]) <= 4000 and abs(p[4]) <= 4000 and true or false
end

-- Maths ---------------------------------------------------------------------------------------------------------------------------------
-- Where a world offset (yards from a point) lies on the radar: pixels right and up from its centre, north up, `scale` pixels a yard. Nothing for numbers that are
-- not real ones.
function Radar.Project(dx, dy, scale)
  if not (GN.GoodXY(dx, dy) and GN.GoodNumber(scale)) then return nil end
  local east, north = GN.Vec(dx, dy)
  return east * scale, north * scale
end
-- The yards from you to the edge of the view: the radius of the circle the mask leaves (half the side over the scale). Nothing for numbers that are not real
-- ones, or a scale that is not above zero.
function Radar.Visible(size, scale)
  if not (GN.GoodNumber(size) and GN.GoodNumber(scale) and scale > 0) then return nil end
  return (size / 2) / scale
end
-- The cell a world point lies in: its two indices and its centre. Nothing for numbers that are not real ones.
function Radar.CellOf(x, y)
  if not GN.GoodXY(x, y) then return nil end
  local ix, iy = floor(x / Radar.CELL), floor(y / Radar.CELL)
  return ix, iy, (ix + 0.5) * Radar.CELL, (iy + 0.5) * Radar.CELL
end
-- The cells to keep for a player at (x, y): every cell whose centre is within the view plus a cell's half diagonal plus AHEAD yards (at most MAX_YARDS), the
-- nearest MAX_CELLS of them, nearest first: a list of { ix, iy, cx, cy, key, d }. An empty list for numbers that are not real ones.
function Radar.Wanted(x, y, size, scale)
  local out = {}
  local rv = Radar.Visible(size, scale)
  if rv and not Radar.FadeOn() then rv = rv * 1.42 end -- a hard edge shows the corners of the square too
  if not (rv and GN.GoodXY(x, y)) then return out end
  local rw = min(Radar.MAX_YARDS, rv + Radar.CELL * 0.71 + Radar.AHEAD)
  local C = Radar.CELL
  for ix = floor((x - rw) / C), floor((x + rw) / C) do
    for iy = floor((y - rw) / C), floor((y + rw) / C) do
      local cx, cy = (ix + 0.5) * C, (iy + 0.5) * C
      local d = sqrt((cx - x) ^ 2 + (cy - y) ^ 2)
      if d <= rw then out[#out + 1] = { ix = ix, iy = iy, cx = cx, cy = cy, key = ix .. ":" .. iy, d = d } end
    end
  end
  table.sort(out, function(a, b) return a.d < b.d end)
  for i = #out, Radar.MAX_CELLS + 1, -1 do out[i] = nil end
  return out
end
-- A length in frame units rounded to whole screen pixels, `pixel` being one pixel in those units (no pixel size known: the length as it is).
function Radar.Snap(v, pixel)
  if type(v) ~= "number" or not GN.Finite(v) then return 0 end
  if type(pixel) ~= "number" or not GN.Finite(pixel) or pixel <= 0 then return v end
  return floor(v / pixel + 0.5) * pixel
end

-- The source ----------------------------------------------------------------------------------------------------------------------------
local REQUIRED = { "Player", "Hidden", "Facing", "Surface", "Walls", "Blocked", "Routes" }
-- Gives the radar the source it draws from (see the top of this file). Returns true, or false and the name of the function it lacks.
function Radar.SetSource(src)
  if type(src) ~= "table" then return false, "not a table" end
  for _, name in ipairs(REQUIRED) do
    if type(src[name]) ~= "function" then return false, name end
  end
  Radar.source = src
  if Radar.ApplyLive then Radar.ApplyLive() end
  return true
end

-- The frame ---------------------------------------------------------------------------------------------------------------------------
local frame, world, driver
local worlds = {}          -- the two world frames: one is shown while the other is laid out for new settings
local old                -- while new settings are laid out: the generation still shown { cells, world, state, slid }
local cells = {}             -- key -> cell { field, fillF, wallF, fills, walls, ix, iy, cx, cy, ready, fade, building }
local free = {}              -- cells given back, with their frames and textures kept
local wanted, wantedSet, wantedAt = {}, {}, nil
local state = {}             -- what the cells are for: map, key, z, scale, and where the fields hang from (ox, oy)
local epoch                  -- the walkable ground: { map, x, y, surface }
local job, failedAt
local routePool = { n = 0, tex = {} }
local leadPool = { n = 0, tex = {} }   -- the first leg of each route, from you to its second point, placed again every frame
local leadsN = 0
local routeBeads = { n = 0, tex = {}, mk = {} }   -- the dots of the route, on the route frame
local leadBeads = { n = 0, tex = {}, mk = {} }    -- the dots of the first legs, on the radar frame
local growR, routeKey, routeGrowing = 0, nil, false -- yards of route drawn from you outward; what the route is (its goals); whether it is still growing
local targets = { n = 0, x = {}, y = {}, glyph = {}, age = 0, t = 0, color = nil }   -- the X where each route ends: places in pixels from the route frame, its textures
local routeSt = {}                    -- where the route was laid out around, as a world frame's state: ox, oy, scale
local leads = {}                     -- what the first legs are drawn from: { x, y, color } in world yards
local hideTargets                   -- takes the X marks down (defined with them)
local leadHost                      -- the frame the first legs hang from
local routeWorld                     -- the frame the route hangs from; it slides and zooms like a world frame
local routeSlid                      -- where it was put last (see slide)
local unlocked = false
local acc, routeAcc = 0, 0
local routeAt                -- where the route was placed: { map, x, y, scale }
local last                   -- the last position seen
local vx, vy = 0, 0          -- yards a second
local slid                   -- where the world frame was put last: { x, y }
local pixelSize, pixelAge = nil, 0
local lost, zAway = 0, 0   -- seconds without a position; seconds away from the cells' height
local pending                -- { key, since }: a key the cells are not laid out for yet
local counts = { textures = 0, masked = 0 }
local leaving            -- the shatter in progress: { t = seconds so far, dur = seconds in all }
local visible = false    -- whether the radar is being drawn (the shatter starts from drawn to hidden)
local hide

local function place()
  local p = opts().radarAt
  if not Radar.ValidPlace(p) then p = Radar.DEFAULT_PLACE end
  frame:ClearAllPoints()
  frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

-- One screen pixel in the units of the radar's frame, or nil when the client does not say. Worked out from the physical screen height and the height of UIParent
-- (the frame is a child of UIParent with no scale of its own); read again now and then, because the UI scale can change.
local function pixel(dt)
  pixelAge = pixelAge + (dt or 0)
  if pixelSize and pixelAge < 2 then return pixelSize end
  pixelAge, pixelSize = 0, nil
  local physical = GN.Global("GetPhysicalScreenSize")
  if physical and frame and UIParent then
    local ok, w, h = pcall(physical)
    local ph = ok and UIParent:GetHeight()
    local fs, us = frame:GetEffectiveScale(), UIParent:GetEffectiveScale()
    if type(h) == "number" and h > 0 and type(ph) == "number" and ph > 0 and type(fs) == "number" and fs > 0 and type(us) == "number" then
      pixelSize = ph / h * (us / fs)
    end
  end
  return pixelSize
end

-- Puts the mask on a texture, or takes it off, as the fade setting says.
local function mask(tex)
  if not (frame and frame.mask and tex.AddMaskTexture) then return end
  local want = Radar.FadeOn()
  if want and not tex.masked then
    tex:AddMaskTexture(frame.mask); tex.masked = true; counts.masked = counts.masked + 1
  elseif not want and tex.masked and tex.RemoveMaskTexture then
    tex:RemoveMaskTexture(frame.mask); tex.masked = false; counts.masked = counts.masked - 1
  end
end

-- The next texture of a pool, made the first time it is needed (a solid colour, or the pool's picture tinted with it; masked); shown.
local function texture(pool)
  pool.n = pool.n + 1
  local t = pool.tex[pool.n]
  if not t then
    t = pool.parent:CreateTexture(nil, "ARTWORK")
    if pool.file then
      t:SetTexture(pool.file)
      t:SetVertexColor(pool.color[1], pool.color[2], pool.color[3], 1)
    else
      t:SetColorTexture(pool.color[1], pool.color[2], pool.color[3], 1)
    end
    pool.tex[pool.n] = t
    counts.textures = counts.textures + 1
    mask(t)
  end
  if pool.want and t.col ~= pool.want then
    t.col = pool.want
    t:SetColorTexture(pool.want[1], pool.want[2], pool.want[3], 1)
  end
  if not t.on then t:Show(); t.on = true end
  return t
end
-- Hides the textures of a pool after the first n.
local function trim(pool, n)
  for i = n + 1, #pool.tex do
    local t = pool.tex[i]
    if t.on then t:Hide(); t.on = false end
  end
  pool.n = min(pool.n, n)
end
-- An axis-aligned rectangle from (x0, y0) to (x1, y1), in pixels from the pool's anchor, on whole pixels. Nothing placed for one less than a pixel across.
local function rect(pool, x0, y0, x1, y1, u)
  local ax, ay, bx, by = Radar.Snap(min(x0, x1), u), Radar.Snap(min(y0, y1), u), Radar.Snap(max(x0, x1), u), Radar.Snap(max(y0, y1), u)
  if bx <= ax or by <= ay or pool.n >= pool.max then return end
  local t = texture(pool)
  t:SetRotation(0)
  t:SetSize(bx - ax, by - ay)
  t:SetPoint("BOTTOMLEFT", pool.anchor, "CENTER", ax, ay)
end
-- A segment from (x0, y0) to (x1, y1) as a thin rectangle `px` pixels wide turned to lie along it, in pixels from the pool's anchor; `ext` pixels longer at each end.
local function segment(pool, x0, y0, x1, y1, px, u, ext)
  if pool.n >= pool.max then return end
  local ax, ay, bx, by = Radar.Snap(x0, u), Radar.Snap(y0, u), Radar.Snap(x1, u), Radar.Snap(y1, u)
  local dx, dy = bx - ax, by - ay
  local len = sqrt(dx * dx + dy * dy)
  local unit = u or 1
  if len < unit * 0.5 then return end
  local t = texture(pool)
  t:SetRotation(atan2(dy, dx))
  t:SetSize(len + (ext or 0) * 2 * unit, px * unit)
  t:SetPoint("CENTER", pool.anchor, "CENTER", (ax + bx) / 2, (ay + by) / 2)
end

local function build()
  if frame or not CreateFrame then return end
  frame = CreateFrame("Frame", "GrandNavigatorRadar", UIParent)
  frame:SetFrameStrata("LOW")
  frame:SetMovable(true)
  frame:SetClampedToScreen(false)
  if frame.SetClipsChildren then frame:SetClipsChildren(true) end
  frame:EnableMouse(false) -- the mouse goes through to the game until the radar is unlocked
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(self) if unlocked then self:StartMoving() end end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    local p = { point, relPoint, x, y }
    if Radar.ValidPlace(p) then opts().radarAt = p end
  end)
  if frame.CreateMaskTexture then
    frame.mask = frame:CreateMaskTexture()
    frame.mask:SetAllPoints(frame)
    frame.mask:SetTexture(Radar.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  end
  for i = 1, 2 do
    worlds[i] = CreateFrame("Frame", nil, frame)
    worlds[i]:SetSize(1, 1)
    worlds[i]:SetPoint("CENTER", frame, "CENTER", 0, 0)
  end
  world = worlds[1]
  routeWorld = CreateFrame("Frame", nil, frame)
  routeWorld:SetSize(1, 1)
  routeWorld:SetPoint("CENTER", frame, "CENTER", 0, 0)
  routePool.parent, routePool.anchor, routePool.max, routePool.color = routeWorld, routeWorld, Radar.MAX_ROUTE, { 1, 0.82, 0.22 }
  leadHost = CreateFrame("Frame", nil, frame) -- the first legs hang from this one, so the opacity of the terrain and route reaches them
  leadHost:SetSize(1, 1)
  leadHost:SetPoint("CENTER", frame, "CENTER", 0, 0)
  leadPool.parent, leadPool.anchor, leadPool.max, leadPool.color = leadHost, frame, Radar.MAX_LEAD, { 1, 0.82, 0.22 }
  routeBeads.parent, routeBeads.anchor, routeBeads.max, routeBeads.color = routeWorld, routeWorld, Radar.MAX_BEADS, { 1, 0.82, 0.22 }
  leadBeads.parent, leadBeads.anchor, leadBeads.max, leadBeads.color = leadHost, frame, Radar.MAX_LEAD * 60, { 1, 0.82, 0.22 }
  frame.arrowRim = frame:CreateTexture(nil, "OVERLAY", nil, 3) -- a black copy of the arrow behind it, a little larger: an outline that shows on pale ground
  frame.arrowRim:SetTexture("Interface\\Minimap\\MinimapArrow")
  frame.arrowRim:SetVertexColor(0, 0, 0, 1)
  frame.arrowRim:SetPoint("CENTER")
  frame.arrow = frame:CreateTexture(nil, "OVERLAY", nil, 4)
  frame.arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
  frame.arrow:SetSize(Radar.Arrow(), Radar.Arrow())
  frame.arrowRim:SetSize(Radar.Arrow() * Radar.RIM, Radar.Arrow() * Radar.RIM)
  frame.arrow:SetPoint("CENTER")
  frame.cone = frame:CreateTexture(nil, "OVERLAY", nil, 3)
  frame.cone:SetTexture(Radar.CONE)
  frame.cone:SetPoint("CENTER")
  frame.box = frame:CreateTexture(nil, "BACKGROUND")
  frame.box:SetAllPoints()
  frame.box:SetColorTexture(0.2, 0.5, 1, 0.12)
  frame.box:Hide()
  frame.label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  frame.label:SetPoint("TOP", frame, "TOP", 0, -8)
  frame:Hide()
  place()
end

-- Cells ----------------------------------------------------------------------------------------------------------------------------------
local function cancelJob()
  if job then GN.Cancel(job); job = nil end
end

-- Gives a cell back: its frame is hidden (and its textures with it) and kept for the next cell.
local function release(cell)
  cell.field:Hide()
  cell.ready, cell.building, cell.fade = false, false, 0
  free[#free + 1] = cell
end
-- Gives every cell back and forgets what they were laid out for.
local function reset()
  cancelJob()
  for key, cell in pairs(cells) do release(cell); cells[key] = nil end
  if old then
    for key, cell in pairs(old.cells) do release(cell) end
    old.world:Hide()
    old = nil
  end
  wanted, wantedSet, wantedAt, epoch, slid, pending = {}, {}, nil, nil, nil, nil
  state.map, state.key, state.z, state.ox, state.oy = nil, nil, nil, nil, nil
  zAway = 0
end
local function acquire()
  local cell = table.remove(free)
  if cell then return cell end
  local field = CreateFrame("Frame", nil, world)
  field:SetSize(1, 1)
  field:Hide()
  local fillF, roadF, slopeF, wallF = CreateFrame("Frame", nil, field), CreateFrame("Frame", nil, field), CreateFrame("Frame", nil, field), CreateFrame("Frame", nil, field)
  for _, f in ipairs({ fillF, roadF, slopeF, wallF }) do f:SetSize(1, 1); f:SetPoint("CENTER", field, "CENTER", 0, 0) end
  return {
    field = field, fillF = fillF, roadF = roadF, slopeF = slopeF, wallF = wallF,
    roads = { n = 0, tex = {}, parent = roadF, anchor = field, max = Radar.CELL_FILL, color = Radar.ROAD_COLOR },
    slopes = { n = 0, tex = {}, parent = slopeF, anchor = field, max = Radar.CELL_FILL, color = Radar.SLOPE_COLOR },
    fills = { n = 0, tex = {}, parent = fillF, anchor = field, max = Radar.CELL_FILL, color = Radar.COLOR },
    walls = { n = 0, tex = {}, parent = wallF, anchor = field, max = Radar.CELL_WALLS, color = Radar.WALL_COLOR, file = Radar.LINE },
  }
end

-- Where a cell hangs from the world frame: whole pixels.
local function anchorCell(cell)
  local px, py = Radar.Project(cell.cx - state.ox, cell.cy - state.oy, state.scale)
  if not px then return end
  local u = pixel()
  cell.bx, cell.by = Radar.Snap(px, u), Radar.Snap(py, u)
  cell.field:ClearAllPoints()
  cell.field:SetPoint("CENTER", world, "CENTER", cell.bx, cell.by)
end

-- The key the cells are valid for: what they were laid out with.
function Radar.Key()
  return Radar.Scale() .. "|" .. Radar.Size() .. "|" .. Radar.Detail() .. "|" .. (Radar.Fill() > 0 and "f" or "-") .. (Radar.Walls() > 0 and "w" or "-") .. (Radar.Slopes() > 0 and "s" or "-") .. (Radar.Roads() > 0 and "r" or "-")
end

-- Job step: asks the source for the walkable ground again when the player has walked away from where it was asked for.
local function ensureReach(src, map, rw)
  local px, py = state.px, state.py
  rw = min(rw, Radar.MAX_YARDS) + Radar.REACH_YARDS + 30 -- cells beyond MAX_YARDS are never laid out, so the ground is not asked for further
  if epoch and epoch.map == map and epoch.rw >= rw and sqrt((epoch.x - px) ^ 2 + (epoch.y - py) ^ 2) <= Radar.REACH_YARDS then return end
  if state.cz then state.z = state.cz end -- the height the walkable ground is found from follows you
  epoch = { map = map, x = px, y = py, rw = rw, surface = src.Surface(map, px, py, state.z, rw) }
end

-- Job step: lays out one cell from the source, a few rectangles at a time.
local function buildCell(src, cell, map)
  local C, scale, u = Radar.CELL, state.scale, pixel()
  local detail = Radar.Detail()
  local cx, cy = cell.cx, cell.cy
  local rects, steep = {}, {}
  if Radar.Fill() > 0 or Radar.Slopes() > 0 then rects, steep = src.Blocked(map, cx, cy, C, detail, state.z, epoch.surface) end
  if Radar.Fill() <= 0 or type(rects) ~= "table" then rects = {} end
  if Radar.Slopes() <= 0 or type(steep) ~= "table" then steep = {} end
  local fills = cell.fills
  fills.n = 0
  for i, r in ipairs(rects) do
    local ax, ay = Radar.Project(r[1] - cx, r[2] - cy, scale)
    local bx, by = Radar.Project(r[3] - cx, r[4] - cy, scale)
    if ax and bx then rect(fills, ax, ay, bx, by, u) end
    if i % Radar.PLACE_EVERY == 0 then GN.Slice() end
  end
  trim(fills, fills.n)
  local slopes = cell.slopes
  slopes.n = 0
  for i, r in ipairs(steep) do
    local ax, ay = Radar.Project(r[1] - cx, r[2] - cy, scale)
    local bx, by = Radar.Project(r[3] - cx, r[4] - cy, scale)
    if ax and bx then rect(slopes, ax, ay, bx, by, u) end
    if i % Radar.PLACE_EVERY == 0 then GN.Slice() end
  end
  trim(slopes, slopes.n)
  local roads = cell.roads
  roads.n = 0
  if Radar.Roads() > 0 and src.Roads then
    local list = src.Roads(map, cx, cy, C, detail, state.z, epoch.surface)
    for i, r in ipairs(type(list) == "table" and list or {}) do
      local ax, ay = Radar.Project(r[1] - cx, r[2] - cy, scale)
      local bx, by = Radar.Project(r[3] - cx, r[4] - cy, scale)
      if ax and bx then rect(roads, ax, ay, bx, by, u) end
      if i % Radar.PLACE_EVERY == 0 then GN.Slice() end
    end
  end
  trim(roads, roads.n)
  local edges = Radar.Walls() > 0 and src.Walls(map, cx, cy, C, detail, state.z, epoch.surface) or {}
  local walls = cell.walls
  walls.n = 0
  for i, e in ipairs(edges) do
    local ax, ay = Radar.Project(e[1] - cx, e[2] - cy, scale)
    local bx, by = Radar.Project(e[3] - cx, e[4] - cy, scale)
    if ax and bx then segment(walls, ax, ay, bx, by, Radar.WALL_PIXELS, u, Radar.WALL_EXTEND) end
    if i % Radar.PLACE_EVERY == 0 then GN.Slice() end
  end
  trim(walls, walls.n)
end

-- Puts a world frame where the player's position puts it and scales it to the zoom now; `memo` is what it was last given. Returns the new memo.
local function slide(w, st, memo, wx, wy, u)
  local px, py = Radar.Project(st.ox - wx, st.oy - wy, st.scale)
  if not px then return memo end
  local r = Radar.Scale() / st.scale
  if not (r > 0 and r < 1e6) then r = 1 end
  px, py = Radar.Snap(px, u), Radar.Snap(py, u)
  if memo and memo[1] == px and memo[2] == py and memo[3] == r then return memo end
  w:SetScale(r)
  w:ClearAllPoints()
  w:SetPoint("CENTER", frame, "CENTER", px, py)
  return { px, py, r }
end

-- Job: lays out the wanted cells that are not ready, the one nearest to where the player is heading first, until none is left.
local function runCells(src, map)
  while true do
    local tx, ty = state.px + vx * Radar.LOOK_SECONDS, state.py + vy * Radar.LOOK_SECONDS
    local pick, best
    for _, w in ipairs(wanted) do
      local c = cells[w.key]
      if not (c and c.ready) then
        local d = (w.cx - tx) ^ 2 + (w.cy - ty) ^ 2
        if not best or d < best then pick, best = w, d end
      end
    end
    if not pick then return end
    ensureReach(src, map, Radar.Visible(Radar.Size(), state.scale) + Radar.CELL + Radar.AHEAD)
    local cell = cells[pick.key]
    if not cell then
      cell = acquire()
      cells[pick.key] = cell
    end
    cell.field:SetParent(world)
    cell.ix, cell.iy, cell.cx, cell.cy, cell.building, cell.ready = pick.ix, pick.iy, pick.cx, pick.cy, true, false
    buildCell(src, cell, map)
    cell.building = false
    if wantedSet[pick.key] then -- a cell belongs to the layout in force (`state`), whatever the settings are being dragged to meanwhile
      anchorCell(cell)
      cell.ready, cell.fade = true, old and 1 or 0 -- a generation laid out behind the shown one appears whole, at the swap
      cell.field:SetAlpha(cell.fade)
      cell.fillF:SetAlpha(Radar.Fill())
      cell.roadF:SetAlpha(Radar.Roads())
      cell.slopeF:SetAlpha(Radar.Slopes())
      cell.wallF:SetAlpha(Radar.Walls())
      cell.field:Show()
    else
      cells[pick.key] = nil
      release(cell)
    end
  end
end

-- New settings (a zoom, a size) are laid out behind what is shown: the shown cells stay, zoomed by scaling their world frame, and when every wanted
-- cell of the new layout is ready the two swap at once, so nothing fades or flickers.
local function beginSwap()
  cancelJob()
  if old then -- a layout still being made is dropped; the shown one stays
    for key, cell in pairs(cells) do release(cell); cells[key] = nil end
  else
    old = { cells = cells, world = world, state = state, slid = slid }
    cells, state = {}, {}
    world = worlds[old.world == worlds[1] and 2 or 1]
    world:Hide()
  end
  wanted, wantedSet, wantedAt, epoch, slid, pending = {}, {}, nil, nil, nil, nil
end
-- Ends a swap: with `keep` the new layout is shown and the old one given back; without it the new layout is dropped and the old one is the one in use again.
local function endSwap(keep)
  if not old then return end
  cancelJob()
  local gone = old
  if keep then
    for _, cell in pairs(gone.cells) do release(cell) end
    gone.world:Hide()
    world:Show()
  else
    for key, cell in pairs(cells) do release(cell); cells[key] = nil end
    world:Hide()
    cells, world, state, slid = gone.cells, gone.world, gone.state, gone.slid
    wanted, wantedSet, wantedAt, epoch, pending = {}, {}, nil, nil, nil
  end
  old = nil
end

-- The shatter: when the radar goes (switched off, hidden by the world map or a flight, position lost) the finished cells break apart: each one waits a random
-- moment, then fades and drifts away from you, and the arrow and cone fade with them, over `radarDecay` seconds; then everything is given back. With the
-- setting at 0, or nothing drawn yet, the radar goes at once.
local function finishLeave()
  leaving = nil
  frame.arrow:SetAlpha(Radar.PlayerAlpha())
  frame.arrowRim:SetAlpha(Radar.PlayerAlpha())
  frame.cone:SetAlpha(Radar.Cone())
  hide()
  reset()
  visible = false
  frame:SetShown(Radar.On() or unlocked)
end
local function startLeave()
  if leaving then return end
  endSwap(false)
  local dur, any = Radar.Decay(), false
  for _, cell in pairs(cells) do if cell.ready then any = true break end end
  if dur <= 0 or not any then finishLeave() return end
  cancelJob() -- no cell is laid out any more: one finished after this would have no place in the shatter
  if Radar.Marks then Radar.Marks.Hide() end
  leaving = { t = 0, dur = dur, shatter = Radar.ShatterOn() }
  local shatter = leaving.shatter
  trim(routePool, 0)
  trim(leadPool, 0)
  trim(routeBeads, 0)
  trim(leadBeads, 0)
  hideTargets()
  routeAt = nil
  for _, cell in pairs(cells) do
    if cell.ready then
      local east, north = GN.Vec(cell.cx - (state.px or cell.cx), cell.cy - (state.py or cell.cy))
      local len = sqrt(east * east + north * north)
      if len < 1 then east, north, len = math.random() - 0.5, math.random() - 0.5, 1 end
      local push = shatter and 14 + math.random() * 26 or 0
      cell.sx, cell.sy = east / len * push + (math.random() - 0.5) * 14 * (shatter and 1 or 0), north / len * push + (math.random() - 0.5) * 14 * (shatter and 1 or 0)
      cell.delay, cell.gone = shatter and math.random() * 0.45 * dur or 0, false
    end
  end
end
-- One step of the shatter.
local function stepLeave(step)
  leaving.t = leaving.t + step
  local t, dur = leaving.t, leaving.dur
  for _, cell in pairs(cells) do
    if cell.ready and cell.delay and not cell.gone then
      local p = max(0, min(1, (t - cell.delay) / (dur * (leaving.shatter and 0.55 or 1))))
      if p >= 1 then
        cell.field:Hide()
        cell.gone = true
      elseif p > 0 then
        cell.field:SetAlpha(cell.fade * (1 - p))
        cell.field:ClearAllPoints()
        cell.field:SetPoint("CENTER", world, "CENTER", (cell.bx or 0) + cell.sx * p * p, (cell.by or 0) + cell.sy * p * p)
      end
    end
  end
  local a = max(0, 1 - t / dur)
  frame.arrow:SetAlpha(a * Radar.PlayerAlpha())
  frame.arrowRim:SetAlpha(a * Radar.PlayerAlpha())
  frame.cone:SetAlpha(a * Radar.Cone())
  if t >= dur then finishLeave() end
end

-- Applies the settings that act at once: the size, the opacity of everything, of the fill and of the walls (the cells are asked again when a setting that changes
-- them has settled: see the loop). Called whenever a setting changes.
function Radar.ApplyLive()
  if not frame then return end
  local want = Radar.On() or unlocked
  if want and leaving then finishLeave() end -- switched on again in the middle of the shatter
  if not want and visible and not leaving then startLeave() end -- before the frame is hidden: the shatter is played on it
  local size = Radar.Size()
  frame:SetSize(size, size)
  frame:SetAlpha(1) -- the opacities are set on the parts: the terrain and route together (`alpha`), the icons, the names and your arrow each on their own
  for _, f in ipairs({ worlds[1], worlds[2] }) do f:SetAlpha(Radar.Alpha()) end
  for _, f in ipairs({ routeWorld, leadHost }) do f:SetAlpha(Radar.Alpha() * Radar.RouteAlpha()) end
  if not leaving then
    frame.arrow:SetAlpha(Radar.PlayerAlpha())
    frame.arrowRim:SetAlpha(Radar.PlayerAlpha())
  end
  frame:EnableMouse(unlocked)
  frame.box:SetShown(unlocked)
  frame.label:SetText(unlocked and "radar: drag me with the left button, then /gn radar lock" or "")
  frame:SetShown(want or leaving ~= nil)
  for _, list in ipairs({ cells, old and old.cells or {} }) do
    for _, cell in pairs(list) do
      cell.fillF:SetAlpha(Radar.Fill())
      cell.roadF:SetAlpha(Radar.Roads())
      cell.slopeF:SetAlpha(Radar.Slopes())
      cell.wallF:SetAlpha(Radar.Walls())
    end
  end
  frame.arrow:SetSize(Radar.Arrow(), Radar.Arrow())
  frame.arrowRim:SetSize(Radar.Arrow() * Radar.RIM, Radar.Arrow() * Radar.RIM)
  local cone = min(Radar.Size(), max(Radar.Arrow() * 3, Radar.CONE_YARDS * Radar.Scale() * 2))
  frame.cone:SetSize(cone, cone)
  if not leaving then frame.cone:SetAlpha(Radar.Cone()) end
  frame.cone:SetShown(Radar.Cone() > 0)
  if not want and not leaving then
    trim(routePool, 0)
    trim(leadPool, 0)
    trim(routeBeads, 0)
    trim(leadBeads, 0)
    hideTargets()
    routeAt = nil
    reset()
  end
end
-- The radar's frame, for the tests.
function Radar.Frame() return frame end
Radar.Apply = Radar.ApplyLive
-- Puts the mask on every texture or takes it off (the fade setting changed).
function Radar.ApplyFade()
  if not frame then return end
  for _, list in ipairs({ cells, free, old and old.cells or {} }) do
    for _, cell in pairs(list) do
      for _, t in ipairs(cell.fills.tex) do mask(t) end
      for _, t in ipairs(cell.roads.tex) do mask(t) end
      for _, t in ipairs(cell.slopes.tex) do mask(t) end
      for _, t in ipairs(cell.walls.tex) do mask(t) end
    end
  end
  for _, g in ipairs(targets.glyph) do for _, t in pairs(g) do mask(t) end end
  for _, t in ipairs(routePool.tex) do mask(t) end
  for _, t in ipairs(leadPool.tex) do mask(t) end
  for _, t in ipairs(routeBeads.tex) do mask(t) end
  for _, t in ipairs(leadBeads.tex) do mask(t) end
end

-- Lets the radar be dragged (and shows it even when it is off); lock puts it back to click-through.
function Radar.Unlock(on)
  unlocked = on and true or false
  Radar.isUnlocked = unlocked
  build()
  Radar.ApplyLive()
  return unlocked
end
function Radar.Unlocked() return Radar.isUnlocked and true or false end
-- Puts the radar back in the middle of the screen, as saved places go.
function Radar.Reset()
  opts().radarAt = nil
  build()
  if frame then place() end
end

-- The route ---------------------------------------------------------------------------------------------------------------------------
-- Where a segment from (ax, ay) to (bx, by) (pixels from the middle) lies inside the square of half-side `half`: the two fractions of the way along it, or nothing
-- when it lies outside (a route of thousands of yards must not become a rectangle of thousands of pixels). Liang-Barsky, no allocation.
local function clip(ax, ay, bx, by, half)
  local t0, t1, dx, dy = 0, 1, bx - ax, by - ay
  for side = 1, 4 do
    local p, q
    if side == 1 then p, q = -dx, ax + half elseif side == 2 then p, q = dx, half - ax elseif side == 3 then p, q = -dy, ay + half else p, q = dy, half - ay end
    if p == 0 then
      if q < 0 then return nil end
    else
      local r = q / p
      if p < 0 then
        if r > t1 then return nil end
        if r > t0 then t0 = r end
      else
        if r < t0 then return nil end
        if r < t1 then t1 = r end
      end
    end
  end
  return t0, t1
end
-- A route's colour: the one it names when it is three numbers, else the default.
local function routeColor(route)
  local color = route.color
  if type(color) ~= "table" or type(color[1]) ~= "number" or type(color[2]) ~= "number" or type(color[3]) ~= "number" then return Radar.ROUTE_COLOR end
  return color
end
-- One dot of the dotted look: a round texture (a colour with its own round mask, besides the soft edge) `size` pixels across, `pool.want` in colour, at (x, y)
-- pixels from the pool's anchor.
local function bead(pool, x, y, size)
  if pool.n >= pool.max then return end
  local t = texture(pool)
  local m = pool.mk[pool.n]
  if not m and pool.parent.CreateMaskTexture then
    m = pool.parent:CreateMaskTexture()
    m:SetTexture(Radar.BEAD_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    t:AddMaskTexture(m)
    pool.mk[pool.n] = m
  end
  t:SetRotation(0)
  t:SetSize(size, size)
  t:ClearAllPoints()
  t:SetPoint("CENTER", pool.anchor, "CENTER", x, y)
  if m then m:SetSize(size, size); m:ClearAllPoints(); m:SetPoint("CENTER", pool.anchor, "CENTER", x, y) end
end
-- The look of route lines the player chose for the maps (solid, dots or dashes), so the radar draws the same.
local function lookName()
  local O = GN.Overlay
  local look = O and O.Look and O.Look()
  return (look == "dots" or look == "dashes") and look or "solid"
end
-- Draws the part of a stretch from (x0, y0) to (x1, y1) (pixels from the pool's anchor) that lies between the distances lo and hi from its start, in the look: a
-- thin rectangle, dashes of it or dots. `phase` is where in the pattern the stretch starts; the pattern position after it is returned (so a pattern runs on along
-- a route, and stays where it is on the ground).
local function stretch(look, solid, beads, x0, y0, x1, y1, lo, hi, phase, u)
  local rs = Radar.RouteSize()
  local rp = Radar.ROUTE_PIXELS * rs
  local dx, dy = x1 - x0, y1 - y0
  local len = sqrt(dx * dx + dy * dy)
  if not (len > 0) then return phase end
  if look == "dots" then
    local P = Radar.BEAD_PIXELS * 4
    local first = (P - (phase % P)) % P
    local d = first + (lo > first and ceil((lo - first) / P) or 0) * P
    while d <= hi and beads.n < beads.max do
      bead(beads, x0 + dx * d / len, y0 + dy * d / len, Radar.BEAD_PIXELS * 2.2 * rs)
      d = d + P
    end
    return (phase + len) % P
  end
  if look == "dashes" then
    local spans, after = GN.Overlay.DashSpans(len, rp, "dashes", phase)
    for _, sp in ipairs(spans) do
      local a, b = max(sp[1], lo), min(sp[2], hi)
      if b > a then segment(solid, x0 + dx * a / len, y0 + dy * a / len, x0 + dx * b / len, y0 + dy * b / len, rp * 1.5, u) end
    end
    return after
  end
  if hi > lo then segment(solid, x0 + dx * lo / len, y0 + dy * lo / len, x0 + dx * hi / len, y0 + dy * hi / len, rp, u) end
  return phase
end
-- The X at the end of a route: two crossed bars with a dark outline, which pops in when the route has grown out to it and then breathes. Made the first time one
-- is needed, on the route frame, with the soft edge like the rest.
Radar.TARGET_PIXELS, Radar.TARGET_MAX = 18, 3     -- the length of a bar at the default route size, and the most X marks at once
Radar.MARK, Radar.MARK_PIXELS = "Interface\\AddOns\\GrandNavigator\\media\\mark_x", 28   -- the drawn X (64 x 64, the cross fills about 90%), and its side at the default route size
local function glyphAt(i)
  local g = targets.glyph[i]
  if not g then
    g = {}
    for k, def in ipairs({ { "ra", 1, 0, 0, 0, 0.8 }, { "rb", 1, 0, 0, 0, 0.8 }, { "a", 2, 1, 0.9, 0.35, 1 }, { "b", 2, 1, 0.9, 0.35, 1 } }) do
      local t = routeWorld:CreateTexture(nil, "OVERLAY", nil, def[2])
      t:SetColorTexture(def[3], def[4], def[5], def[6])
      t:SetRotation((k % 2 == 1 and 1 or -1) * math.pi / 4)
      t:Hide()
      counts.textures = counts.textures + 1
      mask(t)
      g[def[1]] = t
    end
    local icon = routeWorld:CreateTexture(nil, "OVERLAY", nil, 2)
    icon:SetTexture(Radar.MARK)
    icon:Hide()
    counts.textures = counts.textures + 1
    mask(icon)
    g.icon = icon
    targets.glyph[i] = g
  end
  return g
end
hideTargets = function()
  for _, g in ipairs(targets.glyph) do for _, t in pairs(g) do t:Hide() end end
  targets.shown = false
end
-- Notes where the routes end (the last point of each, inside the view, not within 5 yd of one noted already), in pixels from the player's place at (wx, wy).
local function collectTargets(routes, wx, wy, scale, half)
  targets.n = 0
  for _, route in ipairs(routes) do
    local pts = route.points
    local last = type(pts) == "table" and #pts >= 2 and pts[#pts]
    if last and GN.GoodXY(last.x, last.y) and targets.n < Radar.TARGET_MAX then
      local px, py = Radar.Project(last.x - wx, last.y - wy, scale)
      if px and abs(px) <= half - 12 and abs(py) <= half - 12 then
        local dup = false
        for k = 1, targets.n do if abs(targets.x[k] - px) < 5 * scale and abs(targets.y[k] - py) < 5 * scale then dup = true end end
        if not dup then
          targets.n = targets.n + 1
          targets.x[targets.n], targets.y[targets.n] = px, py
        end
      end
    end
  end
end
-- How many X marks are up now (the tests and /gn info read it).
function Radar.TargetsShown() return targets.shown and targets.n or 0 end
-- Every frame: the X marks (the drawn X, or two crossed bars as the mark setting says) are shown when the routes have finished growing, pop in (larger and
-- clear, settling in a quarter of a second) and breathe.
local function paintTargets(step)
  if targets.n == 0 or routeGrowing or leaving or not routeWorld:IsShown() then
    if targets.shown then hideTargets() end
    if targets.n == 0 or not leaving then targets.age = 0 end
    return
  end
  targets.shown = true
  targets.age, targets.t = targets.age + step, targets.t + step
  local pop = min(1, targets.age / 0.25)
  local grow = 1 + (1 - pop) * (1 - pop) * 0.9
  local breathe = 0.85 + 0.15 * math.sin(targets.t * 3.2)
  local rs = Radar.RouteSize()
  local len = Radar.TARGET_PIXELS * (0.6 + 0.6 * rs) * grow * (0.94 + 0.06 * breathe)
  local wid = max(2, 3 * (0.6 + 0.6 * rs)) * grow
  local side = Radar.MARK_PIXELS * (0.6 + 0.6 * rs) * grow * (0.94 + 0.06 * breathe)
  local pirate = Radar.MarkStyle() == "pirate"
  for i = 1, targets.n do
    local g = glyphAt(i)
    local x, y = targets.x[i], targets.y[i]
    if pirate then
      g.ra:Hide(); g.rb:Hide(); g.a:Hide(); g.b:Hide()
      local icon = g.icon
      icon:SetSize(side, side); icon:SetAlpha(pop)
      icon:ClearAllPoints(); icon:SetPoint("CENTER", routeWorld, "CENTER", x, y); icon:Show()
    else
      g.icon:Hide()
      for _, k in ipairs({ "ra", "rb" }) do
        g[k]:SetSize(len + 4, wid + 3); g[k]:SetAlpha(pop * 0.9)
        g[k]:ClearAllPoints(); g[k]:SetPoint("CENTER", routeWorld, "CENTER", x, y); g[k]:Show()
      end
      for _, k in ipairs({ "a", "b" }) do
        g[k]:SetSize(len, wid); g[k]:SetAlpha(pop * breathe)
        g[k]:ClearAllPoints(); g[k]:SetPoint("CENTER", routeWorld, "CENTER", x, y); g[k]:Show()
      end
    end
  end
  for i = targets.n + 1, #targets.glyph do for _, t in pairs(targets.glyph[i]) do t:Hide() end end
end

-- What the routes are, as one number from where they end: it changes when the goal does, not when the same route is worked out again.
local function routeSignature(routes)
  local key = 0
  for _, route in ipairs(routes) do
    local pts = route.points
    local last = type(pts) == "table" and pts[#pts]
    if type(last) == "table" and GN.GoodXY(last.x, last.y) then key = key + floor(last.x / 5) * 31 + floor(last.y / 5) + 7 end
  end
  return key
end
-- Places the routes the source gives on the route frame, in pixels from the player's place at (wx, wy) now, cut to the square with a margin for the walking
-- until the next time, and only as far from you as the route has grown (`growR`: a new route grows outward from you). The frame slides with the map, so the
-- routes stay on the ground between two calls. The first leg of a route that starts at you (from its first point to its second) is left out and kept in
-- `leads`, drawn from your live place.
local function paintRoute(src, map, wx, wy)
  routePool.n, routeBeads.n, leadsN = 0, 0, 0
  local routes = src.Routes(map) or {}
  local key = routeSignature(routes)
  if key ~= routeKey then routeKey, growR, targets.age = key, 0, 0 end
  local scale, u, look = Radar.Scale(), pixel(), lookName()
  local half = Radar.Size() / 2 + 20 + Radar.ROUTE_YARDS * scale
  routeSt.ox, routeSt.oy, routeSt.scale = wx, wy, scale
  local longest = 0
  for _, route in ipairs(routes) do
    local pts = route.points
    if type(pts) == "table" and #pts >= 2 and GN.GoodXY(pts[1].x, pts[1].y) then
      local color = routeColor(route)
      routePool.want, routeBeads.want = color, color
      local cum, phase = sqrt((pts[1].x - wx) ^ 2 + (pts[1].y - wy) ^ 2), 0 -- yards along the route from you to the start of the stretch
      for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        if not (GN.GoodXY(a.x, a.y) and GN.GoodXY(b.x, b.y)) then break end
        local yards = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
        if not (a.kind == "drop" and b.kind == "land") then
          if i == 1 and leadsN < Radar.MAX_LEAD and (a.x - wx) ^ 2 + (a.y - wy) ^ 2 < Radar.LEAD_YARDS ^ 2 then
            leadsN = leadsN + 1
            local lead = leads[leadsN] or {}
            leads[leadsN] = lead
            lead.x, lead.y, lead.color = b.x, b.y, color
          else
            local ax, ay = Radar.Project(a.x - wx, a.y - wy, scale)
            local bx, by = Radar.Project(b.x - wx, b.y - wy, scale)
            if ax and bx then
              local t0, t1 = clip(ax, ay, bx, by, half)
              local len = sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
              if t0 then
                phase = stretch(look, routePool, routeBeads, ax, ay, bx, by, t0 * len, min(t1 * len, (growR - cum) * scale), phase, u)
              else
                phase = (phase + len) % (Radar.BEAD_PIXELS * 4) -- (dots keep their place on the ground whether the stretch is seen or not)
              end
            end
          end
        end
        cum = cum + yards
      end
      longest = max(longest, cum)
    end
  end
  routeGrowing = growR < longest
  collectTargets(routes, wx, wy, scale, half)
  trim(routePool, routePool.n)
  trim(routeBeads, routeBeads.n)
end
-- Draws the first legs from the player's live place (wx, wy) to where each route's second point is: a few segments or dots, every frame. A dotted or dashed leg
-- is measured from its far end, so it stays on the ground as you walk along it.
local function paintLeads(wx, wy)
  leadPool.n, leadBeads.n = 0, 0
  local scale, u, look = Radar.Scale(), pixel(), lookName()
  local half = Radar.Size() / 2 + 20
  for i = 1, leadsN do
    local lead = leads[i]
    local bx, by = Radar.Project(lead.x - wx, lead.y - wy, scale)
    if bx then
      local len = sqrt(bx * bx + by * by)
      local t0, t1 = clip(0, 0, bx, by, half)
      if t0 and len > 0 then
        leadPool.want, leadBeads.want = lead.color, lead.color
        local lo = max((1 - t1) * len, len - growR * scale)
        if look == "dots" then lo = max(lo, 1) end -- (the route's own first dot lies at this end)
        stretch(look, leadPool, leadBeads, bx, by, 0, 0, lo, (1 - t0) * len, 0, u)
      end
    end
  end
  trim(leadPool, leadPool.n)
  trim(leadBeads, leadBeads.n)
end

-- The frame loop --------------------------------------------------------------------------------------------------------------------
hide = function()
  frame.arrow:Hide()
  frame.arrowRim:Hide()
  frame.cone:Hide()
  trim(routePool, 0)
  trim(leadPool, 0)
  trim(routeBeads, 0)
  trim(leadBeads, 0)
  hideTargets()
  if Radar.Marks then Radar.Marks.Hide() end
  routeAt, last = nil, nil
  worlds[1]:Hide()
  worlds[2]:Hide()
end

local statusAcc = 0
-- While debug is on: the cells drawn, the soft-edge masks in use and the floor height the ground was found from, one line every 3 s when any of it changed.
local function traceStatus(step)
  statusAcc = statusAcc + step
  if statusAcc < 3 then return end
  statusAcc = 0
  if not (GN.Debug and GN.Debug.on) then return end
  local _, _, _, ready, masked, textures = Radar.Drawn()
  GN.Trace("radar", "%d cells drawn, %d of %d textures with the soft edge (fade %s), ground found from z %s", ready, masked, textures, Radar.FadeOn() and "on" or "off", state.z and string.format("%.1f", state.z) or "unknown")
end
local function update(dt)
  acc, routeAcc = acc + dt, routeAcc + dt
  if acc < 0.033 then return end
  local step = acc
  acc = 0
  if leaving then stepLeave(step) return end
  local src = Radar.source
  if not (Radar.On() or unlocked) or not src then return end
  traceStatus(step)
  local map, wx, wy, z = src.Player()
  if src.Hidden() then
    lost = 0
    if visible then visible = false; startLeave() end
    if not leaving then hide() end
    return
  end
  if not map or not GN.GoodXY(wx, wy) then
    -- the client loses the position for a moment at a zone border; keep what is drawn for LOST_SECONDS, then let it go
    lost = lost + step
    if lost >= Radar.LOST_SECONDS then
      if visible then visible = false; startLeave() end
      if not leaving then hide() end
    end
    return
  end
  lost = 0
  if not visible then growR, routeKey = 0, nil end -- shown again: the route grows out from you again
  visible = true
  if old then old.world:Show() else world:Show() end
  frame.arrow:Show()
  frame.arrowRim:Show()
  local face = src.Facing()
  if not GN.GoodNumber(face) then face = 0 end
  frame.arrow:SetRotation(face)
  frame.arrowRim:SetRotation(face)
  if Radar.Cone() > 0 then frame.cone:Show(); frame.cone:SetRotation(face) end
  local u = pixel(step)
  if not (type(z) == "number" and GN.GoodNumber(z)) then z = nil end
  -- what the cells are for: a new map, another floor (a cave under a hill) or new settings that have stopped changing start them over
  local key = Radar.Key()
  local over = state.map ~= map
  if over and state.map then GN.Trace("radar", "restart: map %s to %s", tostring(state.map), tostring(map)) end
  -- another floor (a lift, a cave under a hill): a height this far from the one the cells were laid out at, for FLOOR_SECONDS on end; a hillside climbed is not
  -- cells laid out while the floor memory knew no height (the first seconds after login or a reload) found their ground without a floor, which in a city of stacked
  -- floors can be the wrong one: they start over once a height is known
  if not over and state.key and z and not state.z then
    over = true
    GN.Trace("radar", "restart: the floor became known (z %.1f), the cells were laid out without one", z)
  elseif not over and z and state.z and abs(z - state.z) > Radar.FLOOR_GAP then
    zAway = zAway + step
    over = zAway >= Radar.FLOOR_SECONDS
    if over then GN.Trace("radar", "restart: another floor, z %.1f against %.1f", z, state.z) end
  else
    zAway = 0
  end
  local relay = false -- new settings that have stopped changing: laid out behind what is shown
  if not over and state.key and state.key ~= key then
    if not pending or pending.key ~= key then pending = { key = key, since = 0 } end
    pending.since = pending.since + step
    relay = pending.since >= Radar.SETTLE
  end
  if over or not state.key then
    reset()
  elseif relay then
    beginSwap()
  end
  if over or relay or not state.key then
    state.map, state.key, state.z, state.ox, state.oy, state.scale = map, key, z, wx, wy, Radar.Scale()
  end
  state.z = state.z or z
  state.cz = z
  -- speed, for laying out the cells ahead first
  if last and step > 0 then
    local k = min(1, step * 2)
    vx, vy = vx + ((wx - last[1]) / step - vx) * k, vy + ((wy - last[2]) / step - vy) * k
  end
  last = { wx, wy }
  state.px, state.py = wx, wy
  -- the cells to keep: worked out again when the player enters another cell
  local ix, iy = Radar.CellOf(wx, wy)
  if ix and (not wantedAt or wantedAt[1] ~= ix or wantedAt[2] ~= iy) then
    wantedAt = { ix, iy }
    wanted = Radar.Wanted(wx, wy, Radar.Size(), state.scale)
    wantedSet = {}
    for _, w in ipairs(wanted) do wantedSet[w.key] = true end
    for k, cell in pairs(cells) do
      if not wantedSet[k] and not cell.building then release(cell); cells[k] = nil end
    end
  end
  -- more cells to lay out: a job does them, a few rectangles a frame
  if not job and (not failedAt or GetTime() - failedAt > Radar.RETRY_SECONDS) then
    for _, w in ipairs(wanted) do
      local c = cells[w.key]
      if not (c and c.ready) then
        job = GN.Run(function() runCells(src, map) end, function(ok, err)
          job = nil
          if not ok then failedAt = GetTime(); GN.Fail("radar", err) end
        end)
        break
      end
    end
  end
  -- the new layout is shown once every cell it wants is ready
  if old and not job and #wanted > 0 then
    local done = true
    for _, w in ipairs(wanted) do
      local c = cells[w.key]
      if not (c and c.ready) then done = false break end
    end
    if done then endSwap(true) end
  end
  -- the world frames slide under the radar: one call each, to a whole pixel, and are scaled to the zoom now (cells laid out at another zoom stretch until
  -- the new layout is ready)
  if abs(state.ox - wx) > Radar.REBASE_YARDS or abs(state.oy - wy) > Radar.REBASE_YARDS then
    state.ox, state.oy = wx, wy
    for _, cell in pairs(cells) do if cell.ready then anchorCell(cell) end end
  end
  slid = slide(world, state, slid, wx, wy, u)
  if old then old.slid = slide(old.world, old.state, old.slid, wx, wy, u) end
  -- finished cells fade in
  for _, cell in pairs(cells) do
    if cell.ready and cell.fade < 1 then
      cell.fade = min(1, cell.fade + step / Radar.FADE_IN)
      cell.field:SetAlpha(cell.fade)
    end
  end
  if routeGrowing then growR = growR + Radar.GROW_YARDS * step end
  if not routeAt or routeGrowing or routeAcc >= Radar.ROUTE_SECONDS or routeAt[1] ~= map or routeAt[4] ~= Radar.Scale() or routeAt[5] ~= Radar.RouteSize() or sqrt((routeAt[2] - wx) ^ 2 + (routeAt[3] - wy) ^ 2) > Radar.ROUTE_YARDS then
    routeAcc = 0
    routeAt = { map, wx, wy, Radar.Scale(), Radar.RouteSize() }
    paintRoute(src, map, wx, wy)
  end
  routeSlid = slide(routeWorld, routeSt, routeSlid, wx, wy, u)
  paintTargets(step)
  paintLeads(wx, wy)
  if Radar.Marks then Radar.Marks.Update(map, wx, wy, step, u) end
end

-- How many fill rectangles and wall segments are on the screen, how many route segments, how many cells are ready, and how many textures are masked of all made
-- (the tests and /gn info read it).
function Radar.Drawn()
  local fills, walls, ready = 0, 0, 0
  for _, cell in pairs(old and old.cells or cells) do if cell.ready then fills = fills + cell.fills.n + cell.slopes.n + cell.roads.n; walls = walls + cell.walls.n; ready = ready + 1 end end
  return fills, walls, routePool.n + leadPool.n + routeBeads.n + leadBeads.n, ready, counts.masked, counts.textures
end

-- What the marks module (tools/RadarMarks.lua) needs of the engine: the frame, the sliding of a world frame, the size of a screen pixel.
-- Whether the cell a point lies in is drawn (laid out and in the generation on show): marks are shown only on ground the radar has drawn.
local function ready(x, y)
  local ix, iy = Radar.CellOf(x, y)
  if not ix then return false end
  local c = (old and old.cells or cells)[ix .. ":" .. iy]
  return c ~= nil and c.ready == true
end
Radar.Host = { frame = function() return frame end, slide = slide, pixel = pixel, ready = ready }

function Radar.Start()
  if driver or not CreateFrame then return end
  build()
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("radar", function(_, dt) update(dt) end))
  Radar.ApplyLive()
end

GN.On("PLAYER_LOGIN", function() Radar.Start() end)
