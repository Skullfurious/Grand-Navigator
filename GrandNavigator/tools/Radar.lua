-- Grand Navigator radar: a see-through map laid over the game view and kept centred on you, in the manner of Path of Exile's overlay map. It draws lines and fills: solid
-- ground you cannot walk (the buildings, the water's edge), the walls of the buildings you can be stopped by (doorways are gaps in them), the walls of other floors, the edge of
-- the ground you cannot walk (a cliff, the water), the contour lines of the terrain and of the street surface. Each layer is a setting with its own opacity, 0 being off.
-- Your route is drawn over them, and an arrow marks you in the middle. North is up. Nothing in it can be clicked: the mouse goes through to the game. With the radar key held,
-- the left button drags the view away from you (up to MAX_PAN yards) and letting go puts it back.
--   /gn radar [on | off | config | scale N | alpha N | size N | fill N | walls N | floors N | contours N | streets N | wallWidth N | lineWidth N | drag on|off | recenter | fade on|off | unlock | lock | reset]
-- THIS FILE KNOWS NOTHING OF NAVIGATION. It draws what a source gives it (Radar.SetSource; tools/RadarSource.lua is the one that reads the atlas and the routes) and needs
-- only the add-on's plumbing (jobs, saved options, the world frame). A source is a table of functions:
--   Player()                              -> map, x, y      the player's place; nil map: nothing to draw
--   Hidden()                              -> true while nothing should be drawn (combat, an instance, the world map open)
--   Facing()                              -> radians        the way the player faces
--   Lines(map, cx, cy, size, detail, merge, fillRes) -> { walls, floors, edges, contours, index, streets, sindex, fill }   what is in the square of `size` yards round (cx, cy). Every
--                                          list but `fill` holds segments { x1, y1, x2, y2 } in world yards, each in one square only: the walls, the walls of other floors,
--                                          the edge of the ground that cannot be walked, the terrain contour lines and every fifth of them, the street contour lines and
--                                          every fifth of them. `fill` is the picture of the unwalkable ground in the square: { file = texture path, left, right, top, bottom } (the part of the texture that is the
--                                          square, as texture coordinates, north up), or nil. `detail` ("full", "balanced" or "light") says how much of the faint layers to give; the walls on the main level are always whole. `merge` (true) asks for wall pieces that lie on one line and touch or overlap to be given as one. `fillRes` (4, 2 or 1) says how many pixels to the yard the fill picture should have. May yield (GN.Slice)
--   Routes(map)                           -> { { points = { {x, y, ...}, ... }, color = {r, g, b} }, ... }   the routes to draw
-- How it stays cheap. The world is cut into cells of Radar.CELL yards. A background job asks the source for each cell once (nearest to where you are heading
-- first, so cells are ready before they come into view) and lays it out on frames of its own, one for each layer, as thin rotated rectangles (the fill as one picture, soft at its edges, on
-- whole screen pixels). A finished cell is anchored, then shown at alpha 0 and fades in. Walking only moves one frame, by whole screen pixels. A soft round mask
-- (media/radar_mask.tga, `fade`) fades everything toward the edge of the square. Only the route is placed again as you move. Settings that change the cells (scale, size,
-- a layer on or off, line widths) are applied after they have stopped changing for Radar.SETTLE seconds, so a slider can be dragged and watched. Nothing depends on the
-- height of the player. Saved in GrandNavigatorDB.opts: radar, radarScale, radarAlpha, radarSize, radarFill, radarWalls, radarFloors, radarContours, radarStreets,
-- radarWallWidth, radarLineWidth, radarDrag, radarFade, radarShatter, radarMark, radarAt; defaults are not saved.
-- The idea follows Path of Exile's overlay map; the code is written for this add-on.

local GN = GrandNavigator
local sqrt, floor, ceil, abs, min, max, exp = math.sqrt, math.floor, math.ceil, math.abs, math.min, math.max, math.exp
local atan2 = math.atan2 or function(y, x) return math.atan(y / x) + ((x < 0) and (y >= 0 and math.pi or -math.pi) or 0) end

local Radar = {}
GN.Radar = Radar

Radar.CELL = 64                  -- yards: the side of a cell
Radar.CULL_MARGIN = 10           -- yards beyond the edge of the view at which a cell is shown, so it is drawn before it can be seen
Radar.AHEAD = 64                 -- yards beyond the edge of the view that cells are laid out, so they are ready before you get there
Radar.MAX_YARDS = 230            -- cells further from you than this are never laid out
Radar.MAX_CELLS = 64             -- cells kept at once; the nearest ones
Radar.CELL_WALLS, Radar.CELL_LINES = 1500, 900   -- wall segments and contour segments of each kind in one cell
Radar.LOOK_SECONDS = 3           -- cells are laid out in the order of their distance from where you will be in this many seconds
Radar.FADE_IN = 0.4              -- seconds a finished cell takes to fade in
Radar.SETTLE = 0.15              -- seconds a setting that changes the cells must stay as it is before they are laid out again
Radar.LOST_SECONDS = 2           -- the picture is kept this long when the client does not give the position
Radar.RETRY_SECONDS = 5          -- a failed job is not started again for this long
Radar.MAX_ROUTE = 400            -- route segments drawn
Radar.PLACE_EVERY = 25           -- segments placed between two checks of the frame budget
Radar.ROUTE_YARDS, Radar.ROUTE_SECONDS = 8, 0.5   -- the route is placed again after this much walking, or this long (it slides with the map in between)
Radar.UPDATE_STEP, Radar.STRAIN_STEP, Radar.STRAIN_ROUTE = 0.033, 0.066, 3   -- seconds between two redraws; the same while the game is under strain (GN.Strained); how many times longer the route waits then to be placed again for the time alone
Radar.LEAD_YARDS = 60            -- a route whose first point is this near you starts at you
Radar.MAX_LEAD = 6               -- live first legs (from you to the route) drawn
Radar.MAX_BEADS = 600            -- dots of a route drawn at once (the dotted look)
Radar.BEAD_PIXELS = 4            -- the dotted look: a dot is 2.2 times this wide, one every 4 times this
Radar.GROW_YARDS = 160           -- yards a second that a new route grows outward from you
Radar.BEAD_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"   -- the round mask of a dot
Radar.REBASE_YARDS = 2500        -- the fields hang from a point; when you are this far from it the point is moved to you
Radar.DEFAULT_PLACE = { "CENTER", "CENTER", 0, 0 }
Radar.WALL_COLOR = { 0.55, 0.82, 0.95 } -- walls and the edge of the ground: pale blue, drawn with the soft strip Radar.LINE
Radar.CONTOUR_COLOR = { 0.5, 0.78, 0.62 } -- contour lines: a soft green, so they read apart from the walls
Radar.ROUTE_COLOR = { 1, 0.82, 0.22 } -- a route with no colour of its own
Radar.BACKDROP_COLOR = { 0.02, 0.05, 0.13 } -- the backdrop: a dark blue the lines read well over
Radar.LOAD_FRAMES = 30               -- frames a cell waits for its fill picture to load before it is shown without it
Radar.LAYOUT_SCALE = 4             -- pixels a yard the cells are laid out at, whatever the zoom: zooming scales the frames the cells hang from (a cell is never laid out again for a zoom)
Radar.FILL_COLOR = { 0.16, 0.24, 0.32 } -- the unwalkable ground: a dark blue-grey, so the lines read over it
Radar.ROUTE_PIXELS = 3                         -- the width of a route in screen pixels; the width of the lines is a setting (wallWidth, lineWidth: a crisp core of about half of it)
Radar.RECENTER_TAU = 0.5                          -- seconds: a dragged view that is let go of comes back like exp(-t / this), and is put on you for the last yard
Radar.MAX_PAN = 400                            -- yards the view can be dragged away from you
Radar.WALL_EXTEND = 1.5                        -- pixels a line runs past each end, so the corners of a chain of lines are closed
Radar.LINE = "Interface\\AddOns\\GrandNavigator\\media\\radar_line"
Radar.MASK = "Interface\\AddOns\\GrandNavigator\\media\\radar_mask"
-- The numbers a user can change: name -> { saved key, lowest, highest, default, decimals, step, label }. The settings window and the slash command read this.
Radar.NUMBERS = {
  scale = { "radarScale", 1.5, 12, 3.11, 2, 0.5, "Zoom (pixels a yard)" },
  size = { "radarSize", 200, 1400, 650, 0, 50, "Size (pixels)" },
  alpha = { "radarAlpha", 0.1, 1, 1, 2, 0.05, "Terrain and route (all of it)" },
  route = { "radarRoute", 0.1, 1, 0.6, 2, 0.05, "Route and target" },
  routeSize = { "radarRouteSize", 0.4, 2, 0.7, 2, 0.05, "Route thickness and dots" },
  backdrop = { "radarBackdrop", 0, 1, 0.2, 2, 0.05, "Dark blue backdrop (0 = off)" },
  fill = { "radarFill", 0, 1, 0.5, 2, 0.05, "Unwalkable ground fill (0 = off)" },
  walls = { "radarWalls", 0, 1, 0.5, 2, 0.05, "Walls and ground edges (0 = off)" },
  floors = { "radarFloors", 0, 1, 0.1, 2, 0.05, "Walls of other floors (0 = off)" },
  contours = { "radarContours", 0, 1, 0.15, 2, 0.05, "Terrain contour lines (0 = off)" },
  streets = { "radarStreets", 0, 1, 0.25, 2, 0.05, "Street contour lines (0 = off)" },
  wallWidth = { "radarWallWidth", 1, 12, 2, 0, 1, "Wall line width (pixels)" },
  lineWidth = { "radarLineWidth", 1, 10, 2, 0, 1, "Contour line width (pixels)" },
  icons = { "radarIcons", 0, 1, 0.8, 2, 0.05, "Quest and service icons (0 = off)" },
  labels = { "radarLabels", 0, 1, 0.55, 2, 0.05, "Names beside the icons (0 = off)" },
  player = { "radarPlayer", 0, 1, 0.5, 2, 0.05, "Your arrow" },
  arrow = { "radarArrow", 16, 120, 18, 0, 2, "Your arrow (pixels)" },
  cone = { "radarCone", 0, 1, 0.25, 2, 0.05, "Cone of vision (0 = off)" },
  coneSize = { "radarConeSize", 40, 800, 240, 0, 10, "Cone of vision size (pixels)" },
  decay = { "radarDecay", 0, 2, 0.8, 1, 0.1, "Shatter time (s, 0 = off)" },
  budget = { "radarBudget", 2000, 40000, 12000, 0, 500, "Most line pieces drawn at once" },
  recenter = { "radarRecenter", 0, 30, 5, 1, 0.5, "Recentre after (s, 0 = never)" },
}
Radar.ORDER = { "scale", "size", "alpha", "route", "routeSize", "backdrop", "fill", "walls", "floors", "contours", "streets", "wallWidth", "lineWidth", "icons", "labels", "player", "arrow", "cone", "coneSize", "decay", "budget", "recenter" }
-- The pictures your arrow can be: name -> { texture (in media, 512 x 512, pointing up and turned about its middle with your facing), the black outline behind it is this much larger }.
-- Every one is drawn `arrow` pixels across, whatever is in the picture.
Radar.ARROWS = {
  classic = { "Interface\\AddOns\\GrandNavigator\\media\\marker_classic", 1.3 },   -- a plain golden arrowhead, drawn at 512 x 512
  minimap = { "Interface\\Minimap\\MinimapArrow", 1.3 },                              -- the client's own arrow from the minimap
}
Radar.ARROW_NAMES = { "classic", "minimap" }   -- in the order the menu and the settings window list them
Radar.CONE = "Interface\\AddOns\\GrandNavigator\\media\\radar_cone"

local function opts() return GN.DB().opts end

local pan = { 0, 0 }   -- yards east and north the view is dragged from you
local panAt = 0          -- when the view was last dragged

-- The recorder (the "Record the last 20 seconds" setting): the state of the engine twice a second and what happened (zooms, setting changes, swaps, jobs), kept for the last
-- RECORD_SECONDS and RECORD_EVENTS lines, so a radar that stopped drawing can be inspected afterwards. Off by default; it costs a string a half second.
Radar.RECORD_SECONDS = 20
Radar.RECORD_EVERY = 0.5
Radar.RECORD_EVENTS = 80
local recFrames, recEvents, recAcc = {}, {}, 0
-- Whether the recorder is on.
function Radar.Recording() return opts().radarRecord == true end
-- Turns the recorder on or off (true or false; anything else changes nothing); turning it on starts it empty. Returns whether it is on.
function Radar.SetRecord(on)
  if on == true then
    if not Radar.Recording() then recFrames, recEvents = {}, {} end
    opts().radarRecord = true
  elseif on == false then
    opts().radarRecord = nil
  end
  return Radar.Recording()
end
-- Adds a line (format and values, as string.format) to the recorder's events when it is on. Returns nothing.
function Radar.Note(text, ...)
  if not Radar.Recording() then return end
  local ok, line = pcall(string.format, tostring(text), ...)
  recEvents[#recEvents + 1] = string.format("%.2f %s", GetTime(), ok and line or tostring(text))
  if #recEvents > Radar.RECORD_EVENTS then table.remove(recEvents, 1) end
end
-- Settings ---------------------------------------------------------------------------------------------------------------------------
function Radar.On() return opts().radar == true end
function Radar.SetOn(on)
  opts().radar = on and true or nil
  pan[1], pan[2] = 0, 0 -- shown or hidden, the view is on you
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
-- The name of the number setting a word stands for, whatever its case (the command line is lower case: routesize for routeSize); nil when there is none.
function Radar.NumberName(word)
  if type(word) ~= "string" then return nil end
  word = word:lower()
  for name in pairs(Radar.NUMBERS) do if name:lower() == word then return name end end
  return nil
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
  if Radar.OnSet then Radar.OnSet(name) end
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
function Radar.Walls() return Radar.Get("walls") end
function Radar.Contours() return Radar.Get("contours") end
function Radar.Backdrop() return Radar.Get("backdrop") end
function Radar.Fill() return Radar.Get("fill") end
function Radar.Floors() return Radar.Get("floors") end
function Radar.Streets() return Radar.Get("streets") end
function Radar.WallWidth() return floor(Radar.Get("wallWidth") + 0.5) end
function Radar.LineWidth() return floor(Radar.Get("lineWidth") + 0.5) end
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
  Radar.Note("zoom %s: %.2f -> %s", tostring(why or "call"), before, tostring(now))
  return now
end
-- Puts every number setting back to its default.
function Radar.Defaults()
  for _, spec in pairs(Radar.NUMBERS) do opts()[spec[1]] = nil end
  opts().radarFade, opts().radarShatter, opts().radarMark, opts().radarDrag, opts().radarArrowStyle, opts().radarWait = nil, nil, nil, nil, nil, nil
  opts().radarCull, opts().radarDetail, opts().radarMerge, opts().radarFillRes, opts().radarSeam = nil, nil, nil, nil, nil
  opts().radarGivers, opts().radarObjectives, opts().radarServices, opts().radarNames = nil, nil, nil, nil
  pan[1], pan[2] = 0, 0
  if Radar.ApplyLive then Radar.ApplyLive() end
  if Radar.ApplyFade then Radar.ApplyFade() end
end
-- Whether holding the radar key and dragging with the left button pans the view, and letting go puts it back (on by default).
function Radar.DragOn() return opts().radarDrag ~= false end
-- Turns the dragging on or off (true or false; anything else changes nothing). Returns whether it is on.
function Radar.SetDrag(on)
  if on == true then opts().radarDrag = nil elseif on == false then opts().radarDrag = false end
  return Radar.DragOn()
end
-- Whether a cell waits for its fill picture to load before it is shown (on by default): no black square while zooming, at the cost of a frame or more of delay.
function Radar.WaitOn() return opts().radarWait ~= false end
-- Turns the waiting on or off (true or false; anything else changes nothing). Returns whether it is on.
function Radar.SetWait(on)
  if on == true then opts().radarWait = nil elseif on == false then opts().radarWait = false end
  return Radar.WaitOn()
end
-- Whether the cells outside the view are hidden (on by default): the cells laid out ahead of you, and the ones kept so that zooming back out finds them, are not drawn until they can
-- be seen. Off draws every cell that is laid out.
function Radar.CullOn() return opts().radarCull ~= false end
-- Turns the hiding on or off (true or false; anything else changes nothing). Returns whether it is on.
function Radar.SetCull(on)
  if on == true then opts().radarCull = nil elseif on == false then opts().radarCull = false end
  if Radar.OnSet then Radar.OnSet("cull") end
  return Radar.CullOn()
end
-- Whether wall pieces that lie on one line and touch or overlap are merged into one piece before they are laid out (off by default; see Source.Merge): fewer pieces to draw, and no
-- piece drawn twice over another.
function Radar.MergeOn() return opts().radarMerge == true end
-- Turns the merging on or off (true or false; anything else changes nothing). Returns whether it is on. The cells are laid out again when it changes.
function Radar.SetMerge(on)
  if on == true then opts().radarMerge = true elseif on == false then opts().radarMerge = nil end
  if Radar.OnSet then Radar.OnSet("merge") end
  return Radar.MergeOn()
end
-- How much of the faintly drawn layers is laid out: "balanced" (the default: every second plain contour and street line, and none of the walls of other floors shorter than 2 yards),
-- "full" (everything) or "light" (index lines only, and no wall of another floor under 4 yards). The walls on the main level and the edges of the ground are always whole (see
-- Source.Lines). The names, in the order the cycle button goes through them.
Radar.DETAILS = { "balanced", "full", "light" }
function Radar.Detail()
  local d = opts().radarDetail
  return (d == "full" or d == "light") and d or "balanced"
end
-- Chooses the detail by name. Returns the one in force, or false and a reason for a name that is not one. The cells are laid out again when it changes.
function Radar.SetDetail(name)
  if type(name) ~= "string" then return false, "no such detail" end
  name = name:lower()
  if name ~= "balanced" and name ~= "full" and name ~= "light" then return false, "no such detail" end
  opts().radarDetail = name ~= "balanced" and name or nil
  if Radar.OnSet then Radar.OnSet("detail") end
  return Radar.Detail()
end
-- How many pixels to the yard the picture of the unwalkable ground has: 1 (the default: the smallest files and the least texture memory, with the softest edge), 2 or 4 (sharper;
-- they need 4 and 16 times the texture memory of 1). Radar.FILL_RES holds the names the cycle button goes through.
Radar.FILL_RES = { "4", "2", "1" }
function Radar.FillRes()
  local r = opts().radarFillRes
  return (r == 2 or r == 4) and r or 1
end
-- Chooses the resolution of the fill picture: 4, 2 or 1 (a number or its text). Returns the one in force, or false and a reason for anything else. The cells are laid out again when it changes.
function Radar.SetFillRes(res)
  if type(res) == "string" then res = tonumber(res) end
  if res ~= 4 and res ~= 2 and res ~= 1 then return false, "no such resolution" end
  opts().radarFillRes = res ~= 1 and res or nil
  if Radar.OnSet then Radar.OnSet("fillRes") end
  return Radar.FillRes()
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
-- The picture of your arrow in use: a name of Radar.ARROWS (classic unless another was chosen).
function Radar.ArrowStyle()
  local name = opts().radarArrowStyle
  return Radar.ARROWS[name] and name or "classic"
end
-- Chooses the picture of your arrow by name. Returns the one in force, or false and a reason for a name that is not one.
function Radar.SetArrowStyle(name)
  if type(name) ~= "string" or not Radar.ARROWS[name:lower()] then return false, "no such arrow" end
  name = name:lower()
  opts().radarArrowStyle = name ~= "classic" and name or nil
  if Radar.ApplyLive then Radar.ApplyLive() end
  if Radar.OnSet then Radar.OnSet("arrowStyle") end
  return Radar.ArrowStyle()
end
-- The side of the cone of vision in pixels (`coneSize`, kept inside the radar).
function Radar.ConeSize() return min(Radar.Size(), floor(Radar.Get("coneSize") + 0.5)) end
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
local REQUIRED = { "Player", "Hidden", "Facing", "Lines", "Routes" }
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
local cells = {}             -- key -> cell { field, wallF, conF, idxF, walls, cons, idx, ix, iy, cx, cy, ready, fade, building }
local free = {}              -- cells given back, with their frames and textures kept
local wanted, wantedSet, wantedAt = {}, {}, nil
local state = {}             -- what the cells are for: map, key, scale, and where the fields hang from (ox, oy)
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
local lost = 0   -- seconds without a position
local arrowMemo        -- where your arrow, its outline and the cone were last put (pixels from the middle)
local pending                -- { key, since }: a key the cells are not laid out for yet
local counts = { textures = 0, masked = 0 }
local leaving            -- the shatter in progress: { t = seconds so far, dur = seconds in all }
local visible = false    -- whether the radar is being drawn (the shatter starts from drawn to hidden)
local beat = { at = 0, n = 0, exit = "never ran" }   -- the frame loop: when it last ran past its throttle, how often, and how the last run ended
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
  frame.backdrop = frame:CreateTexture(nil, "BACKGROUND") -- behind the cells: they are children of the frame and lie above its own textures
  frame.backdrop:SetAllPoints(frame)
  frame.backdrop:SetColorTexture(Radar.BACKDROP_COLOR[1], Radar.BACKDROP_COLOR[2], Radar.BACKDROP_COLOR[3], 1)
  frame.backdrop:SetAlpha(Radar.Backdrop())
  mask(frame.backdrop)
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
  frame.arrowRim:SetVertexColor(0, 0, 0, 1)
  frame.arrowRim:SetPoint("CENTER")
  frame.arrow = frame:CreateTexture(nil, "OVERLAY", nil, 4)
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

-- Sets the opacity of each layer of a cell from the settings.
local function setLayerAlphas(cell)
  cell.fillF:SetAlpha(Radar.Fill())
  cell.wallF:SetAlpha(Radar.Walls())
  cell.w2F:SetAlpha(Radar.Floors())
  -- the index lines are stronger than the plain ones
  local cc, sc = Radar.Contours(), Radar.Streets()
  cell.conF:SetAlpha(cc)
  cell.idxF:SetAlpha(min(1, cc * 1.8))
  cell.scF:SetAlpha(sc)
  cell.sidxF:SetAlpha(min(1, sc * 1.8))
end
-- Gives a cell back: its frame is hidden (and its textures with it) and kept for the next cell.
local function release(cell)
  cell.field:Hide()
  cell.ready, cell.building, cell.fade = false, false, 0
  free[#free + 1] = cell
end
-- Gives every cell back and forgets what they were laid out for.
local function reset(why)
  Radar.Note("reset: %s", why or "no reason given")
  cancelJob()
  for key, cell in pairs(cells) do release(cell); cells[key] = nil end
  if old then
    for key, cell in pairs(old.cells) do release(cell) end
    old.world:Hide()
    old = nil
  end
  wanted, wantedSet, wantedAt, slid, pending = {}, {}, nil, nil, nil
  state.map, state.key, state.ox, state.oy = nil, nil, nil, nil
  pan[1], pan[2] = 0, 0
end
local function acquire()
  local reused = table.remove(free)
  if reused then return reused end
  local field = CreateFrame("Frame", nil, world)
  field:SetSize(1, 1)
  field:Hide()
  -- one frame a layer, so a slider moves a layer's opacity at once; made in the order they lie in, the last on top
  local names = { "fillF", "conF", "idxF", "scF", "sidxF", "w2F", "wallF" }
  local made = { field = field }
  for _, name in ipairs(names) do
    local f = CreateFrame("Frame", nil, field)
    f:SetSize(1, 1); f:SetPoint("CENTER", field, "CENTER", 0, 0)
    made[name] = f
  end
  local function pool(f, max, color, file) return { n = 0, tex = {}, parent = f, anchor = field, max = max, color = color, file = file } end
  made.fill = pool(made.fillF, 1, Radar.FILL_COLOR)
  made.cons = pool(made.conF, Radar.CELL_LINES, Radar.CONTOUR_COLOR, Radar.LINE)
  made.idx = pool(made.idxF, Radar.CELL_LINES, Radar.CONTOUR_COLOR, Radar.LINE)
  made.scons = pool(made.scF, Radar.CELL_LINES, Radar.CONTOUR_COLOR, Radar.LINE)
  made.sidx = pool(made.sidxF, Radar.CELL_LINES, Radar.CONTOUR_COLOR, Radar.LINE)
  made.w2 = pool(made.w2F, Radar.CELL_WALLS, Radar.WALL_COLOR, Radar.LINE)
  made.walls = pool(made.wallF, Radar.CELL_WALLS, Radar.WALL_COLOR, Radar.LINE)
  made.pools = { made.fill, made.cons, made.idx, made.scons, made.sidx, made.w2, made.walls }
  return made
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

-- The key the cells are valid for: what they were laid out with (not the zoom: a zoom scales the cells).
function Radar.Key()
  return Radar.Size() .. "|" .. (Radar.Walls() > 0 and "w" or "-") .. (Radar.Contours() > 0 and "c" or "-") .. (Radar.Fill() > 0 and "f" or "-")
    .. (Radar.Floors() > 0 and "o" or "-") .. (Radar.Streets() > 0 and "s" or "-") .. "|" .. Radar.WallWidth() .. "|" .. Radar.LineWidth() .. "|" .. Radar.Budget() .. "|" .. Radar.FillRes() .. "|" .. Radar.Detail():sub(1, 1) .. (Radar.MergeOn() and "m" or "-")
end

-- Lays the segments of a list out in a pool, in pixels from the cell's middle; with `keep` after what the pool holds already. Yields through GN.Slice.
local function lay(pool, list, cx, cy, scale, px, u, keep)
  if not keep then pool.n = 0 end
  for i, e in ipairs(list) do
    local ax, ay = Radar.Project(e[1] - cx, e[2] - cy, scale)
    local bx, by = Radar.Project(e[3] - cx, e[4] - cy, scale)
    if ax and bx then segment(pool, ax, ay, bx, by, px, u, Radar.WALL_EXTEND) end
    if i % Radar.PLACE_EVERY == 0 then GN.Slice() end
  end
end

-- Turns the client's snapping of a texture to the screen's pixel grid off (`on` true) or puts it back the way it was found (false). Each cell's fill is its own texture, and with the
-- snapping on the client rounds the edges of neighbours on its own, which can leave a gap of a pixel where two meet at a zoom that is not a whole number. The client's own
-- values are read first and kept here (`original`, by texture); a client without these calls, or one that refuses them, is left as it is (a pcall: there is nothing to report, the seam just stays).
local original = setmetatable({}, { __mode = "k" })
local function snapping(t, on)
  if type(t) ~= "table" then return end
  local saved = original[t]
  if on then
    if not saved then
      saved = {}
      if type(t.IsSnappingToPixelGrid) == "function" then local ok, v = pcall(t.IsSnappingToPixelGrid, t); if ok then saved.snap = v end end
      if type(t.GetTexelSnappingBias) == "function" then local ok, v = pcall(t.GetTexelSnappingBias, t); if ok then saved.bias = v end end
      original[t] = saved
    end
    if type(t.SetSnapToPixelGrid) == "function" then pcall(t.SetSnapToPixelGrid, t, false) end
    if type(t.SetTexelSnappingBias) == "function" then pcall(t.SetTexelSnappingBias, t, 0) end
  elseif saved then
    if saved.snap ~= nil and type(t.SetSnapToPixelGrid) == "function" then pcall(t.SetSnapToPixelGrid, t, saved.snap) end
    if saved.bias ~= nil and type(t.SetTexelSnappingBias) == "function" then pcall(t.SetTexelSnappingBias, t, saved.bias) end
    original[t] = nil
  end
end

-- Whether the fill pictures of neighbouring cells are kept from leaving a pixel-wide seam by switching the client's pixel snapping off for them (on by default).
function Radar.SeamOn() return opts().radarSeam ~= false end
-- Turns that on or off (true or false; anything else changes nothing). Applies to the cells already laid out at once. Returns whether it is on.
function Radar.SetSeam(on)
  if on == true then opts().radarSeam = nil elseif on == false then opts().radarSeam = false end
  for _, cell in pairs(cells) do
    if type(cell.fill) == "table" and type(cell.fill.tex) == "table" then
      for _, t in ipairs(cell.fill.tex) do snapping(t, Radar.SeamOn()) end
    end
  end
  if Radar.OnSet then Radar.OnSet("seam") end
  return Radar.SeamOn()
end

-- Lays the picture of the unwalkable ground out in a pool: one texture over the whole cell, on whole screen pixels (so neighbours share their edges and no seam shows), in
-- pixels from the cell's middle. `fill` is { file, left, right, top, bottom } or nil.
local function layFill(pool, fill, cx, cy, scale, u)
  pool.n = 0
  if type(fill) ~= "table" or type(fill.file) ~= "string" then return end
  local h = Radar.CELL / 2
  local ax, ay = Radar.Project(-h, -h, scale)
  local bx, by = Radar.Project(h, h, scale)
  if not (ax and bx and GN.GoodXY(fill[1], fill[2]) and GN.GoodXY(fill[3], fill[4])) then return end
  local x0, x1, y0, y1 = Radar.Snap(min(ax, bx), u), Radar.Snap(max(ax, bx), u), Radar.Snap(min(ay, by), u), Radar.Snap(max(ay, by), u)
  if x1 <= x0 or y1 <= y0 then return end
  local t = texture(pool)
  t:SetTexture(fill.file)
  snapping(t, Radar.SeamOn())
  t:SetVertexColor(pool.color[1], pool.color[2], pool.color[3], 1)
  t:SetTexCoord(fill[1], fill[2], fill[3], fill[4])
  t:SetSize(x1 - x0, y1 - y0)
  t:ClearAllPoints()
  t:SetPoint("CENTER", pool.anchor, "CENTER", (x0 + x1) / 2, (y0 + y1) / 2)
end

-- Whether a texture has finished loading: the client loads a texture file in the background after SetTexture and draws a black square until it has. True when the texture
-- says so, and when it cannot be asked (no IsObjectLoaded, or an error from it): then there is nothing to wait for.
function Radar.Loaded(tex)
  if type(tex) ~= "table" or type(tex.IsObjectLoaded) ~= "function" then return true end
  local ok, loaded = pcall(tex.IsObjectLoaded, tex)
  return not ok or loaded ~= false
end
-- What the load gate has done (the dump shows it): frames waited, cells that waited, timeouts, and whether it gave up; and the files seen loaded.
local gate = { frames = 0, cells = 0, timeouts = 0, off = false }
local seenLoaded = {}
-- Inside a job: gives the frame back until the picture of a cell (its fill) has loaded, so a cell is never shown with a black square where a
-- picture should be. `items` is a list of { pool, picture } where the picture is { file, ... } or nil (nothing to wait for). The cell is put in its place and shown nearly clear
-- meanwhile, so the client loads the files. Files that were seen loaded, pictures the client says are loaded, a setting that is off and a gate that has given up (two cells waited the
-- whole Radar.LOAD_FRAMES: the client does not report these pictures as loaded, so waiting would only slow the radar down) all end it at once.
local function awaitLoaded(cell, items)
  if not Radar.WaitOn() or gate.off or not GN.InJob() then return end
  local pending = {}
  for _, it in ipairs(items) do
    local pool, picture = it[1], it[2]
    local t = pool.tex[1]
    if picture and pool.n > 0 and t and not seenLoaded[picture.file] then
      if Radar.Loaded(t) then seenLoaded[picture.file] = true else pending[#pending + 1] = { t, picture.file } end
    end
  end
  if #pending == 0 then return end
  local function loaded()
    for _, p in ipairs(pending) do if not Radar.Loaded(p[1]) then return false end end
    return true
  end
  anchorCell(cell)
  cell.field:SetAlpha(0.02)
  cell.field:Show()
  local waited = 0
  while not loaded() and waited < Radar.LOAD_FRAMES do
    coroutine.yield()
    waited = waited + 1
  end
  cell.field:Hide()
  gate.frames, gate.cells = gate.frames + waited, gate.cells + 1
  if waited >= Radar.LOAD_FRAMES then
    gate.timeouts = gate.timeouts + 1
    if gate.timeouts >= 2 then gate.off = true end
    Radar.Note("%d pictures were not loaded after %d frames%s", #pending, waited, gate.off and ": the gate gives up for this session" or "")
  else
    for _, p in ipairs(pending) do seenLoaded[p[2]] = true end
    Radar.Note("%d pictures took %d frames to load", #pending, waited)
  end
  GN.Trace("radar", "%d pictures took %d frames to load%s", #pending, waited, gate.off and " (the gate gave up)" or "")
end

-- The most line pieces the radar puts on the screen at once (`budget`). The client stops drawing a frame that holds too many pieces (about 16,000 are drawn at
-- size 650 and the radar is gone at 850 with 17,800), so the cells nearest to you are laid out in full and the farther ones with what is left.
function Radar.Budget() return floor(Radar.Get("budget") + 0.5) end
-- How many textures a cell uses. Returns a number.
local function cellTextures(cell)
  local n = 0
  for _, pool in ipairs(cell.pools) do n = n + pool.n end
  return n
end
-- How many textures are on the screen apart from the cell with this key: the ready cells, and the cells of the layout being replaced that no ready cell has taken the place of. Returns a number.
local function drawnTextures(key)
  local n = 0
  for k, c in pairs(cells) do if c.ready and k ~= key then n = n + cellTextures(c) end end
  if old then for k, c in pairs(old.cells) do if c.ready and k ~= key and not (cells[k] and cells[k].ready) then n = n + cellTextures(c) end end end
  return n
end
-- Lays a layer out in a pool with at most `room` pieces (the pool's own limit if smaller); notes in the cell when pieces were left out for lack of room. Returns what is left of the room.
local function layRoom(cell, pool, room, list, cx, cy, scale, px, u, keep)
  pool.cap = pool.cap or pool.max
  pool.max = max(0, min(pool.cap, room))
  lay(pool, list, cx, cy, scale, px, u, keep)
  if pool.max < pool.cap and pool.n >= pool.max then cell.starved = true end
  return room - pool.n
end

-- Job step: lays out one cell from the source: its fill, then its lines as pieces, a few at a time. A layer whose setting is 0
-- is not laid out at all.
local function buildCell(src, cell, map)
  local C, scale, u = Radar.CELL, state.scale, pixel()
  local cx, cy = cell.cx, cell.cy
  local want = { walls = Radar.Walls() > 0, contours = Radar.Contours() > 0, fill = Radar.Fill() > 0, floors = Radar.Floors() > 0, streets = Radar.Streets() > 0 }
  local lines = (want.walls or want.contours or want.fill or want.floors or want.streets) and src.Lines(map, cx, cy, C, Radar.Detail(), Radar.MergeOn(), Radar.FillRes()) or {}
  if type(lines) ~= "table" then lines = {} end
  local none = {}
  local ww, lw = Radar.WallWidth(), Radar.LineWidth()
  layFill(cell.fill, want.fill and lines.fill or nil, cx, cy, scale, u)
  trim(cell.fill, cell.fill.n)
  awaitLoaded(cell, { { cell.fill, want.fill and lines.fill or nil } })
  -- the layers in the order they matter, each with what the budget leaves
  cell.starved = false
  local room = Radar.Budget() - drawnTextures(cell.ix .. ":" .. cell.iy) - cell.fill.n
  room = layRoom(cell, cell.walls, room, want.walls and lines.walls or none, cx, cy, scale, ww, u)
  room = layRoom(cell, cell.walls, room + cell.walls.n, want.walls and lines.edges or none, cx, cy, scale, ww, u, true)
  trim(cell.walls, cell.walls.n)
  room = layRoom(cell, cell.scons, room, want.streets and lines.streets or none, cx, cy, scale, lw, u)
  trim(cell.scons, cell.scons.n)
  room = layRoom(cell, cell.sidx, room, want.streets and lines.sindex or none, cx, cy, scale, lw + 1, u)
  trim(cell.sidx, cell.sidx.n)
  room = layRoom(cell, cell.cons, room, want.contours and lines.contours or none, cx, cy, scale, lw, u)
  trim(cell.cons, cell.cons.n)
  room = layRoom(cell, cell.idx, room, want.contours and lines.index or none, cx, cy, scale, lw + 1, u)
  trim(cell.idx, cell.idx.n)
  layRoom(cell, cell.w2, room, want.floors and lines.floors or none, cx, cy, scale, ww, u)
  trim(cell.w2, cell.w2.n)
end

-- Whether a cell can be seen from the middle of the view: its centre is within the radius of the view, plus a cell's half diagonal and Radar.CULL_MARGIN (the same sum as Radar.Wanted
-- without the AHEAD yards). `reach` is that radius squared, from `cullReach`. Always true with the hiding off.
local function cullReach()
  local rv = Radar.Visible(Radar.Size(), Radar.Scale())
  if not rv then return nil end
  if not Radar.FadeOn() then rv = rv * 1.42 end
  local r = rv + Radar.CELL * 0.71 + Radar.CULL_MARGIN
  return r * r
end
local function seen(cell, reach)
  if not reach or not state.px then return true end
  return (cell.cx - state.px) ^ 2 + (cell.cy - state.py) ^ 2 <= reach
end
-- Shows the ready cells that can be seen and hides the ones that cannot (setting `cull`); a call to SetShown only when a cell changes.
local function cull()
  local reach = Radar.CullOn() and cullReach() or nil
  for _, cell in pairs(cells) do
    if cell.ready and not cell.building then
      local want = seen(cell, reach)
      if cell.field:IsShown() ~= want then cell.field:SetShown(want) end
    end
  end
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
      local under = old and old.cells[pick.key]
      cell.ready, cell.fade = true, under and 1 or 0 -- a cell that replaces one already shown appears whole; one on new ground fades in
      cell.field:SetAlpha(cell.fade)
      setLayerAlphas(cell)
      cell.field:SetShown(seen(cell, Radar.CullOn() and cullReach() or nil))
      if under then under.field:Hide() end -- the sharp cell takes the place of the stretched one at once
    else
      cells[pick.key] = nil
      release(cell)
    end
  end
end

-- New settings (a zoom, a size) are laid out over what is shown: the shown cells stay, zoomed by scaling their world frame, and each cell of the new layout replaces the
-- stretched one under it the moment it is ready (the ones nearest to where you are heading first), so the picture sharpens cell by cell; when every wanted cell is ready the
-- old layout is given back.
local function beginSwap()
  Radar.Note("swap begins%s", old and " again (the layout in the making is dropped)" or "")
  cancelJob()
  if old then -- a layout still being made is dropped; the stretched one is shown again whole
    for key, cell in pairs(cells) do release(cell); cells[key] = nil end
    for _, cell in pairs(old.cells) do if cell.ready then cell.field:Show() end end
  else
    old = { cells = cells, world = world, state = state, slid = slid }
    cells, state = {}, {}
    world = worlds[old.world == worlds[1] and 2 or 1]
    world:Hide()
  end
  wanted, wantedSet, wantedAt, slid, pending = {}, {}, nil, nil, nil
end
-- Ends a swap: with `keep` the new layout is shown and the old one given back; without it the new layout is dropped and the old one is the one in use again.
local function endSwap(keep)
  if not old then return end
  Radar.Note("swap ends, the new layout is %s", keep and "kept" or "dropped")
  cancelJob()
  local gone = old
  if keep then
    for _, cell in pairs(gone.cells) do release(cell) end
    gone.world:Hide()
    world:Show()
  else
    for key, cell in pairs(cells) do release(cell); cells[key] = nil end
    world:Hide()
    for _, cell in pairs(gone.cells) do if cell.ready then cell.field:Show() end end
    cells, world, state, slid = gone.cells, gone.world, gone.state, gone.slid
    wanted, wantedSet, wantedAt, pending = {}, {}, nil, nil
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
  frame.backdrop:SetAlpha(Radar.Backdrop())
  hide()
  reset("the radar was hidden (the shatter ended)")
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
  frame.backdrop:SetAlpha(a * Radar.Backdrop())
  if t >= dur then finishLeave() end
end

-- Applies the settings that act at once: the size, the opacity of everything, of the walls and of the contour lines (the cells are asked again when a setting that changes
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
    frame.backdrop:SetAlpha(Radar.Backdrop())
    frame.arrow:SetAlpha(Radar.PlayerAlpha())
    frame.arrowRim:SetAlpha(Radar.PlayerAlpha())
  end
  frame:EnableMouse(unlocked)
  frame.box:SetShown(unlocked)
  frame.label:SetText(unlocked and "radar: drag me with the left button, then /gn radar lock" or "")
  frame:SetShown(want or leaving ~= nil)
  for _, list in ipairs({ cells, old and old.cells or {} }) do
    for _, cell in pairs(list) do
      setLayerAlphas(cell)
    end
  end
  local style = Radar.ARROWS[Radar.ArrowStyle()]
  frame.arrow:SetTexture(style[1])
  frame.arrowRim:SetTexture(style[1])
  frame.arrow:SetSize(Radar.Arrow(), Radar.Arrow())
  frame.arrowRim:SetSize(Radar.Arrow() * style[2], Radar.Arrow() * style[2])
  frame.cone:SetSize(Radar.ConeSize(), Radar.ConeSize())
  if not leaving then frame.cone:SetAlpha(Radar.Cone()) end
  frame.cone:SetShown(Radar.Cone() > 0)
  if not want and not leaving then
    trim(routePool, 0)
    trim(leadPool, 0)
    trim(routeBeads, 0)
    trim(leadBeads, 0)
    hideTargets()
    routeAt = nil
    reset("the radar is off")
  end
end
-- The radar's frame, for the tests.
function Radar.Frame() return frame end
Radar.Apply = Radar.ApplyLive
-- Puts the mask on every texture or takes it off (the fade setting changed).
function Radar.ApplyFade()
  if not frame then return end
  mask(frame.backdrop)
  for _, list in ipairs({ cells, free, old and old.cells or {} }) do
    for _, cell in pairs(list) do
      for _, pool in ipairs(cell.pools) do for _, t in ipairs(pool.tex) do mask(t) end end
    end
  end
  for _, g in ipairs(targets.glyph) do for _, t in pairs(g) do mask(t) end end
  for _, t in ipairs(routePool.tex) do mask(t) end
  for _, t in ipairs(leadPool.tex) do mask(t) end
  for _, t in ipairs(routeBeads.tex) do mask(t) end
  for _, t in ipairs(leadBeads.tex) do mask(t) end
end

-- Pans the view: it is centred `east` and `north` yards from you (kept within MAX_PAN of you). Returns the pan in force, or false and a reason for numbers that are not real.
function Radar.Pan(east, north)
  if not GN.GoodXY(east, north) then return false, "not numbers" end
  local m = Radar.MAX_PAN
  pan[1], pan[2] = max(-m, min(m, east)), max(-m, min(m, north))
  panAt = GetTime()
  return pan[1], pan[2]
end
-- Brings a view that has not been dragged for `recenter` seconds back toward you: each step takes it the part exp(-step / RECENTER_TAU) of the way it is left from you (an exponential
-- approach, quick at first and slower near you), and within a yard it lands on you, which ends the movement. `now` is the time (the clock when left out). Returns whether the view is
-- still away from you.
function Radar.EaseBack(step, now)
  if pan[1] == 0 and pan[2] == 0 then return false end
  local after = Radar.Get("recenter")
  if after <= 0 or type(step) ~= "number" or not GN.Finite(step) or step <= 0 then return true end
  if (now or GetTime()) - panAt < after then return true end
  local k = exp(-step / Radar.RECENTER_TAU)
  pan[1], pan[2] = pan[1] * k, pan[2] * k
  if pan[1] * pan[1] + pan[2] * pan[2] < 1 then pan[1], pan[2] = 0, 0 return false end
  return true
end
-- The pan now: yards east and north.
function Radar.GetPan() return pan[1], pan[2] end
-- Puts the view back on you.
function Radar.Recenter()
  pan[1], pan[2] = 0, 0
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
local function paintLeads(wx, wy, panned)
  leadPool.n, leadBeads.n = 0, 0
  if panned then trim(leadPool, 0); trim(leadBeads, 0) return end -- the first legs start at you, who are not in the middle of a dragged view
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
  GN.Trace("radar", "%d cells drawn, %d of %d textures with the soft edge (fade %s))", ready, masked, textures, Radar.FadeOn() and "on" or "off")
end
local function update(dt)
  acc, routeAcc = acc + dt, routeAcc + dt
  local strained = GN.Strained() -- a game that stutters or runs under 30 fps is given less to do: fewer redraws, and the route is not placed again just because time passed
  if acc < (strained and Radar.STRAIN_STEP or Radar.UPDATE_STEP) then return end
  local step = acc
  acc = 0
  beat.at, beat.n, beat.exit = GetTime(), beat.n + 1, "drawing"
  if leaving then
    beat.exit = "in the shatter"
    if leaving.t > leaving.dur + 2 then -- a shatter that an error stopped for good would keep the radar off the screen: end it
      Radar.Note("the shatter overran and was ended")
      finishLeave()
    else
      stepLeave(step)
    end
    return
  end
  local src = Radar.source
  if not (Radar.On() or unlocked) or not src then beat.exit = "switched off"; return end
  traceStatus(step)
  if Radar.Recording() then
    recAcc = recAcc + step
    if recAcc >= Radar.RECORD_EVERY then
      recAcc = 0
      recFrames[#recFrames + 1] = string.format("%.2f %s", GetTime(), Radar.StateLine())
      if #recFrames > Radar.RECORD_SECONDS / Radar.RECORD_EVERY then table.remove(recFrames, 1) end
    end
  end
  local map, wx, wy = src.Player()
  if src.Hidden() then
    beat.exit = "hidden by the source"
    lost = 0
    if visible then Radar.Note("hidden by the source: instance, taxi or the world map"); visible = false; startLeave() end
    if not leaving then hide() end
    return
  end
  if not map or not GN.GoodXY(wx, wy) then
    -- the client loses the position for a moment at a zone border; keep what is drawn for LOST_SECONDS, then let it go
    lost = lost + step
    beat.exit = "no position"
    if lost >= Radar.LOST_SECONDS then
      if visible then Radar.Note("no position for %.1f s: hidden", lost); visible = false; startLeave() end
      if not leaving then hide() end
    end
    return
  end
  lost = 0
  if not visible then growR, routeKey = 0, nil end -- shown again: the route grows out from you again
  visible = true
  if not frame:IsShown() then frame:Show(); Radar.Note("the frame was hidden while the radar was meant to show: shown again") end
  world:Show()
  if old then old.world:Show() end
  frame.arrow:Show()
  frame.arrowRim:Show()
  local face = src.Facing()
  if not GN.GoodNumber(face) then face = 0 end
  frame.arrow:SetRotation(face)
  frame.arrowRim:SetRotation(face)
  if Radar.Cone() > 0 then frame.cone:Show(); frame.cone:SetRotation(face) end
  local u = pixel(step)
  -- what the cells are for: a new map or new settings that have stopped changing start them over
  local key = Radar.Key()
  local over = state.map ~= map
  if over and state.map then GN.Trace("radar", "restart: map %s to %s", tostring(state.map), tostring(map)) end
  local relay = false -- new settings that have stopped changing: laid out behind what is shown
  if not over and state.key and state.key ~= key then
    if not pending or pending.key ~= key then pending = { key = key, since = 0 }; Radar.Note("settings changed: %s", key) end
    pending.since = pending.since + step
    relay = pending.since >= Radar.SETTLE
  end
  if over or not state.key then
    reset(over and string.format("the map is %s, was %s", tostring(map), tostring(state.map)) or "no layout yet")
  elseif relay then
    beginSwap()
  end
  -- the centre of the view: you, or where the view has been dragged to (a view let go of comes back by itself)
  Radar.EaseBack(step)
  local ex, ey = wx + pan[2], wy - pan[1]
  local panned = pan[1] ~= 0 or pan[2] ~= 0
  -- your arrow and the cone lie where you are, which is not the middle of a dragged view
  local ax, ay = 0, 0
  if panned then ax, ay = Radar.Project(wx - ex, wy - ey, Radar.Scale()) end
  if ax and (not arrowMemo or arrowMemo[1] ~= ax or arrowMemo[2] ~= ay) then
    arrowMemo = { ax, ay }
    for _, t in ipairs({ frame.arrow, frame.arrowRim, frame.cone }) do t:ClearAllPoints(); t:SetPoint("CENTER", frame, "CENTER", ax, ay) end
  end
  if over or relay or not state.key then
    state.map, state.key, state.ox, state.oy, state.scale = map, key, ex, ey, Radar.LAYOUT_SCALE
  end
  -- speed, for laying out the cells ahead first
  if last and step > 0 then
    local k = min(1, step * 2)
    vx, vy = vx + ((wx - last[1]) / step - vx) * k, vy + ((wy - last[2]) / step - vy) * k
  end
  last = { wx, wy }
  state.px, state.py = ex, ey
  -- the cells to keep: worked out again when the player enters another cell or the zoom changes (zooming in keeps the cells that are still near, zooming out adds the ones outside;
  -- no cell is laid out again for a zoom)
  local ix, iy = Radar.CellOf(ex, ey)
  local zoom = Radar.Scale()
  if ix and (not wantedAt or wantedAt[1] ~= ix or wantedAt[2] ~= iy or wantedAt[3] ~= zoom) then
    wantedAt = { ix, iy, zoom }
    wanted = Radar.Wanted(ex, ey, Radar.Size(), zoom)
    wantedSet = {}
    for _, w in ipairs(wanted) do wantedSet[w.key] = true end
    -- zooming in gives no cell back that the radar at its default zoom would show: zooming back out finds them still there
    local keepSet = wantedSet
    if zoom > Radar.NUMBERS.scale[4] then
      keepSet = {}
      for _, w in ipairs(Radar.Wanted(ex, ey, Radar.Size(), Radar.NUMBERS.scale[4])) do keepSet[w.key] = true end
    end
    local room = Radar.Budget() - drawnTextures(nil)
    for k, cell in pairs(cells) do
      if not cell.building and (not keepSet[k] or (cell.starved and room > 300 and (cell.cx - ex) ^ 2 + (cell.cy - ey) ^ 2 < (Radar.CELL * 1.5) ^ 2)) then release(cell); cells[k] = nil end -- a cell laid out short of room gets another try once it is near the middle and there is room
    end
  end
  -- more cells to lay out: a job does them, a few rectangles a frame
  if not job and (not failedAt or GetTime() - failedAt > Radar.RETRY_SECONDS) then
    for _, w in ipairs(wanted) do
      local c = cells[w.key]
      if not (c and c.ready) then
        job = GN.Run(function() runCells(src, map) end, function(ok, err)
          job = nil
          Radar.Note("cell job ended: %s", ok and "ok" or tostring(err))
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
  -- the world frames slide under the radar: one call each, to a whole pixel, and are scaled to the zoom now (the cells are laid out at Radar.LAYOUT_SCALE)
  if abs(state.ox - ex) > Radar.REBASE_YARDS or abs(state.oy - ey) > Radar.REBASE_YARDS then
    state.ox, state.oy = ex, ey
    for _, cell in pairs(cells) do if cell.ready then anchorCell(cell) end end
  end
  slid = slide(world, state, slid, ex, ey, u)
  cull()
  if old then old.slid = slide(old.world, old.state, old.slid, ex, ey, u) end
  -- finished cells fade in
  for _, cell in pairs(cells) do
    if cell.ready and cell.fade < 1 then
      cell.fade = min(1, cell.fade + step / Radar.FADE_IN)
      cell.field:SetAlpha(cell.fade)
    end
  end
  if routeGrowing then growR = growR + Radar.GROW_YARDS * step end
  if not routeAt or routeGrowing or routeAcc >= Radar.ROUTE_SECONDS * (strained and Radar.STRAIN_ROUTE or 1) or routeAt[1] ~= map or routeAt[4] ~= Radar.Scale() or routeAt[5] ~= Radar.RouteSize() or sqrt((routeAt[2] - ex) ^ 2 + (routeAt[3] - ey) ^ 2) > Radar.ROUTE_YARDS then
    routeAcc = 0
    routeAt = { map, ex, ey, Radar.Scale(), Radar.RouteSize() }
    paintRoute(src, map, ex, ey)
  end
  routeSlid = slide(routeWorld, routeSt, routeSlid, ex, ey, u)
  paintTargets(step)
  paintLeads(ex, ey, panned)
  if Radar.Marks then Radar.Marks.Update(map, ex, ey, step, u) end
end

-- One line with the engine's state (cells, swap, job, shatter, textures, the frame loop, memory): what the recorder keeps twice a second and the dump begins with. Returns text.
function Radar.StateLine()
  local nc, nr, nb, nw, nf = 0, 0, 0, #wanted, #free
  for _, cell in pairs(cells) do nc = nc + 1; if cell.ready then nr = nr + 1 end; if cell.building then nb = nb + 1 end end
  local no, nor = 0, 0
  if old then for _, cell in pairs(old.cells) do no = no + 1; if cell.ready then nor = nor + 1 end end end
  local jobText = "none"
  if job then jobText = string.format("%s%s%d frames %.0f ms", job.cancelled and "CANCELLED " or "", job.dead and "DEAD " or "", job.frames or 0, job.cpu or 0) end
  local fps = GN.Global("GetFramerate")
  return string.format("scale %.2f size %d | cells %d ready %d building %d wanted %d free %d | old %d ready %d | job %s | failed %s | leaving %s visible %s lost %.1f | textures %d masked %d | loop #%d %.1f s ago, %s | lua %.0f KB fps %.0f",
    Radar.Scale(), Radar.Size(), nc, nr, nb, nw, nf, no, nor, jobText, failedAt and string.format("%.0f s ago", GetTime() - failedAt) or "never", leaving and string.format("%.1f/%.1f", leaving.t, leaving.dur) or "no",
    tostring(visible), lost, counts.textures, counts.masked, beat.n, GetTime() - beat.at, beat.exit, collectgarbage("count"), fps and fps() or 0)
end

-- Everything there is to know about the radar as text lines, for a report: the settings, the engine, every cell, the job, memory, the errors caught and the recorder. A part that
-- fails is reported in place and the others still come. Returns the text.
function Radar.Dump()
  local out = {}
  local function L(fmt, ...) out[#out + 1] = select("#", ...) > 0 and string.format(fmt, ...) or fmt end
  local function part(name, fn)
    L("")
    L("== %s", name)
    local ok, err = pcall(fn)
    if not ok then L("(this part failed: %s)", tostring(err)) end
  end
  L("Grand Navigator RADAR DIAGNOSTICS  %s  v%s  atlas format %s", date("%Y-%m-%d %H:%M:%S"), tostring(GN.version), tostring(GN.Atlas and GN.Atlas.FORMAT))
  part("settings in force", function()
    local names = {}
    for name in pairs(Radar.NUMBERS) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do L("  %s = %s", name, tostring(Radar.Get(name))) end
    L("  on %s  unlocked %s  fade %s  shatter %s  drag %s  arrow %s  recording %s", tostring(Radar.On()), tostring(unlocked), tostring(Radar.FadeOn()), tostring(Radar.ShatterOn()),
      tostring(Radar.DragOn()), Radar.ArrowStyle(), tostring(Radar.Recording()))
    L("  key %s  zoom %.3f (cells laid out at %.2f, frames scaled %.3f)  pan %.1f, %.1f", Radar.Key(), Radar.Scale(), Radar.LAYOUT_SCALE, Radar.Scale() / Radar.LAYOUT_SCALE, pan[1], pan[2])
    local saved = {}
    for name, v in pairs(opts()) do if type(name) == "string" and name:find("^radar") then saved[#saved + 1] = name .. "=" .. tostring(v) end end
    table.sort(saved)
    L("  saved: %s", table.concat(saved, " "))
  end)
  part("engine", function()
    L("  %s", Radar.StateLine())
    L("  a swap to new settings is in progress: %s", tostring(Radar.Swapping()))
    local starved = 0
    for _, cell in pairs(cells) do if cell.starved then starved = starved + 1 end end
    L("  pieces laid out: %d of the budget of %d (%d cells laid out short of room)", drawnTextures(nil), Radar.Budget(), starved)
    local shown, drawn = Radar.OnScreen()
    L("  drawn now: %d cells, %d pieces (hiding cells out of view: %s; detail: %s; merging walls: %s; fill picture: %d px/yd; seam fix: %s)", shown, drawn, Radar.CullOn() and "on" or "off", Radar.Detail(), Radar.MergeOn() and "on" or "off", Radar.FillRes(), Radar.SeamOn() and "on" or "off")
    L("  load gate: %s; %d cells waited %d frames in all, %d timeouts%s", Radar.WaitOn() and "on" or "off", gate.cells, gate.frames, gate.timeouts, gate.off and " (gave up for this session)" or "")
    L("  frame shown %s visible %s alpha %s size %s | world 1 shown %s, world 2 shown %s | current world is %s, the old one %s", tostring(frame:IsShown()), tostring(frame:IsVisible()), tostring(frame:GetAlpha()),
      tostring(frame:GetWidth()), tostring(worlds[1]:IsShown()), tostring(worlds[2]:IsShown()), world == worlds[1] and "1" or (world == worlds[2] and "2" or "NEITHER"), old and (old.world == worlds[1] and "1" or "2") or "none")
    local hiddenOk, hidden = pcall(Radar.source.Hidden)
    L("  source hides the radar: %s  (restricted: %s, on a taxi: %s)", hiddenOk and tostring(hidden) or "ERROR", tostring(GN.Restricted and select(2, GN.Restricted())), tostring(GN.Env.onTaxi()))
    local map, px, py = Radar.source.Player()
    L("  player: map %s  %.1f, %.1f  (cell %s)  speed %.1f, %.1f yd/s", tostring(map), px or 0, py or 0, tostring(Radar.CellOf(px or 0, py or 0)), vx, vy)
    L("  state: map %s key %s scale %s origin %s, %s | pending %s | wanted at %s", tostring(state.map), tostring(state.key), tostring(state.scale), tostring(state.ox), tostring(state.oy),
      pending and (pending.key .. " for " .. string.format("%.2f s", pending.since)) or "none", wantedAt and (wantedAt[1] .. ":" .. wantedAt[2] .. " at zoom " .. tostring(wantedAt[3])) or "none")
    L("  jobs in the add-on: %s", select(3, GN.JobInfo()) or "none")
    local scale, nHitches, base, budget = GN.GuardInfo()
    L("  frame guard: %s, jobs may take %d%% of a frame; budget scale %.2f after %d hitches; the game costs %.1f ms a frame without them, the jobs' budget is %.1f ms; under strain: %s", GN.GuardOn() and "on" or "off", floor(GN.JobShare() * 100 + 0.5), scale, nHitches, base, budget, GN.Strained() and "yes" or "no")
    local mem = GN.Global("GetAddOnMemoryUsage")
    local upd = GN.Global("UpdateAddOnMemoryUsage")
    if mem then
      if upd then upd() end
      L("  memory: this add-on %.1f MB, Lua %.1f MB", (mem("GrandNavigator") or 0) / 1024, collectgarbage("count") / 1024)
    end
  end)
  part("cells on screen (up to 70)", function()
    local n = 0
    for _, g in ipairs({ { "now", cells }, { "old", old and old.cells or {} } }) do
      for key, cell in pairs(g[2]) do
        n = n + 1
        if n <= 70 then
          L("  %s %s ready %s building %s fade %.2f shown %s | fill %d walls %d floors %d contours %d idx %d streets %d sidx %d", g[1], key, tostring(cell.ready), tostring(cell.building), cell.fade or 0,
            tostring(cell.field:IsShown()), cell.fill.n, cell.walls.n, cell.w2.n, cell.cons.n, cell.idx.n, cell.scons.n, cell.sidx.n)
        end
      end
    end
    L("  %d cells in all, %d wanted", n, #wanted)
  end)
  part("errors caught", function()
    L("  since load: %d (%d different)", GN.errorCount or 0, #(GN.errors or {}))
    for _, e in ipairs(GN.errors or {}) do L("  %s %s x%d: %s", e.at, e.name, e.count, e.msg) end
    local saved = GN.DB().errors
    if saved and #saved > 0 then for _, e in ipairs(saved) do L("  earlier session %s %s x%s: %s", tostring(e.at), tostring(e.name), tostring(e.count), tostring(e.msg)) end end
  end)
  part(string.format("recorder (%s): %d states, %d events", Radar.Recording() and "on" or "off", #recFrames, #recEvents), function()
    L("  now is %.2f", GetTime())
    for _, line in ipairs(recFrames) do L("  S %s", line) end
    for _, line in ipairs(recEvents) do L("  E %s", line) end
  end)
  return table.concat(out, "\n")
end

-- Makes the dump and keeps it in the saved variables (the last three, read after a /reload or a log out), so it can be looked at when the game is closed. Returns the text.
function Radar.Diagnose()
  local ok, text = pcall(Radar.Dump)
  if not ok then GN.Fail("radar dump", text); text = "the dump failed: " .. tostring(text) end
  local db = GN.DB()
  db.radarDumps = type(db.radarDumps) == "table" and db.radarDumps or {}
  db.radarDumps[#db.radarDumps + 1] = { at = date("%Y-%m-%d %H:%M:%S"), text = text }
  while #db.radarDumps > 3 do table.remove(db.radarDumps, 1) end
  return text
end

-- Lays the radar out again from nothing: ends a shatter, gives every cell back, forgets a failure and what was waiting. The way back for a radar that stopped drawing, without a
-- /reload. Returns whether there was a radar to rebuild.
function Radar.Rebuild()
  if not frame then return false end
  Radar.Note("rebuilt by hand")
  if leaving then finishLeave() end
  reset("rebuilt by hand")
  failedAt = nil
  visible = false
  Radar.ApplyLive()
  return true
end

-- How many contour segments and wall segments are on the screen, how many route segments, how many cells are ready, and how many textures are masked of all made
-- (the tests and /gn info read it).
function Radar.Drawn()
  local fills, walls, ready = 0, 0, 0
  for _, cell in pairs(old and old.cells or cells) do if cell.ready then fills = fills + cell.cons.n + cell.idx.n + cell.scons.n + cell.sidx.n; walls = walls + cell.walls.n + cell.w2.n; ready = ready + 1 end end
  return fills, walls, routePool.n + leadPool.n + routeBeads.n + leadBeads.n, ready, counts.masked, counts.textures
end

-- How many cells are drawn now and how many pieces they hold (the hidden cells are laid out but cost nothing to draw). Returns cells, textures.
function Radar.OnScreen()
  local n, t = 0, 0
  for _, cell in pairs(old and old.cells or cells) do
    if cell.ready and cell.field:IsShown() then n = n + 1; t = t + cellTextures(cell) end
  end
  return n, t
end

-- Whether a zoom or size change is still being laid out over the cells shown (the stretched ones are on screen until the sharp ones are ready and loaded). Returns a boolean.
function Radar.Swapping() return old ~= nil end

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
