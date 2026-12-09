-- Grand Navigator radar: a see-through map laid over the game view and kept centred on you, in the manner of Path of Exile's overlay map. The walls of the
-- walkable ground around you (cliff feet, rock faces, building walls, shores) are drawn as thin lines from the navigation mesh, your route over them, and an
-- arrow for you in the middle. Nothing in it can be clicked: the mouse goes through to the game.
--   /gn radar [on | off | scale N | alpha N | size N | style walls|mesh | rotate on|off | unlock | lock | reset]
-- Only the layer you stand on is drawn (every layer while the floor is unknown), so a cave under a hill shows its own walls and not the hill's. The picture is
-- the mesh's, not the game's art: where the mesh has no data nothing is drawn. Settings are saved in GrandNavigatorDB.opts (radar, radarScale, radarAlpha,
-- radarSize, radarStyle, radarRotate, radarAt); defaults are not saved. The idea follows Path of Exile's overlay map; the code is written for this add-on.

local GN = GrandNavigator
local Overlay = GN.Overlay
local sqrt, floor, abs, min, max, cos, sin = math.sqrt, math.floor, math.abs, math.min, math.max, math.cos, math.sin

local Radar = {}
GN.Radar = Radar

Radar.SCALE_MIN, Radar.SCALE_MAX, Radar.SCALE = 0.8, 8, 2.5     -- pixels on the screen for one yard
Radar.ALPHA_MIN, Radar.ALPHA_MAX, Radar.ALPHA = 0.1, 1, 0.7     -- how opaque the whole radar is
Radar.SIZE_MIN, Radar.SIZE_MAX, Radar.SIZE = 200, 1400, 700     -- side of the square it fills, in pixels
Radar.STYLES = { { "walls", "Walls only" }, { "mesh", "Every polygon edge" } }
Radar.STYLE = "walls"
Radar.MAX_YARDS = 200            -- the mesh is read this far from you at most
Radar.MAX_LINES = 1000           -- lines drawn; the edges nearest to you come first
Radar.MAX_ROUTE = 400            -- route segments drawn
Radar.REBUILD_YARDS = 8          -- the edges are read again after you have moved this far, or after REBUILD_SECONDS
Radar.REBUILD_SECONDS = 2
Radar.REDRAW_YARDS = 0.75        -- the lines are placed again after you have moved this far (or turned, with rotate on)
Radar.DEFAULT_PLACE = { "CENTER", "CENTER", 0, 0 }
Radar.COLORS = {
  walk = { 0.82, 0.93, 1 }, other = { 0.82, 0.93, 1 }, cliff = { 1, 0.38, 0.32 }, water = { 0.35, 0.65, 1 }, steep = { 1, 0.72, 0.28 },
}
Radar.MESH_COLOR = { 0.5, 0.75, 1 }
Radar.ROUTE_THICK, Radar.WALL_THICK = 2.2, 1.5

local function opts() return GN.DB().opts end
local function number(v, lo, hi, default)
  if type(v) == "number" and GN.Finite(v) and v >= lo and v <= hi then return v end
  return default
end

-- Settings ---------------------------------------------------------------------------------------------------------------------------
function Radar.On() return opts().radar == true end
function Radar.SetOn(on)
  opts().radar = on and true or nil
  GN.Overlay.Refresh()
  if Radar.Apply then Radar.Apply() end
  return Radar.On()
end
function Radar.Scale() return number(opts().radarScale, Radar.SCALE_MIN, Radar.SCALE_MAX, Radar.SCALE) end
function Radar.Alpha() return number(opts().radarAlpha, Radar.ALPHA_MIN, Radar.ALPHA_MAX, Radar.ALPHA) end
function Radar.Size() return floor(number(opts().radarSize, Radar.SIZE_MIN, Radar.SIZE_MAX, Radar.SIZE) + 0.5) end
-- Each setter takes a number or a numeric string, clamps it to its range and saves it (a default is not saved). It returns the value now in force, or false and
-- a reason for something that is not a number.
local function setNumber(key, v, lo, hi, default, digits)
  if type(v) == "string" then v = tonumber(v) end
  if type(v) ~= "number" or not GN.Finite(v) then return false, "not a number" end
  v = max(lo, min(hi, v))
  if digits then v = floor(v * 10 ^ digits + 0.5) / 10 ^ digits end
  opts()[key] = v ~= default and v or nil
  if Radar.Apply then Radar.Apply() end
  return v
end
function Radar.SetScale(v) return setNumber("radarScale", v, Radar.SCALE_MIN, Radar.SCALE_MAX, Radar.SCALE, 2) end
function Radar.SetAlpha(v) return setNumber("radarAlpha", v, Radar.ALPHA_MIN, Radar.ALPHA_MAX, Radar.ALPHA, 2) end
function Radar.SetSize(v) return setNumber("radarSize", v, Radar.SIZE_MIN, Radar.SIZE_MAX, Radar.SIZE, 0) end
function Radar.Style()
  local v = opts().radarStyle
  for _, e in ipairs(Radar.STYLES) do if e[1] == v then return v end end
  return Radar.STYLE
end
function Radar.SetStyle(name)
  if type(name) ~= "string" then return false end
  name = name:lower()
  for _, e in ipairs(Radar.STYLES) do
    if e[1] == name then
      opts().radarStyle = name ~= Radar.STYLE and name or nil
      if Radar.Apply then Radar.Apply() end
      return true
    end
  end
  return false
end
-- Whether the radar turns with you (what you face is up) instead of keeping north up.
function Radar.Rotate() return opts().radarRotate == true end
function Radar.SetRotate(on) opts().radarRotate = on and true or nil; if Radar.Apply then Radar.Apply() end return Radar.Rotate() end

-- Where a place saved by a drag is usable: { point, relPoint, x, y } with known anchor names and offsets within the screen.
local POINTS = { CENTER = true, TOP = true, BOTTOM = true, LEFT = true, RIGHT = true, TOPLEFT = true, TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true }
function Radar.ValidPlace(p)
  return type(p) == "table" and POINTS[p[1]] == true and POINTS[p[2]] == true and type(p[3]) == "number" and type(p[4]) == "number"
    and GN.Finite(p[3]) and GN.Finite(p[4]) and abs(p[3]) <= 4000 and abs(p[4]) <= 4000 and true or false
end

-- Maths ---------------------------------------------------------------------------------------------------------------------------------
-- Where a world offset (yards from you) lies on the radar: pixels right and up from its centre. `facing` is 0 for north up, or the way you face to turn the
-- radar with you. Same projection as the minimap's.
-- Nothing for numbers that are not real ones.
function Radar.Project(dx, dy, facing, scale)
  if not (GN.GoodXY(dx, dy) and GN.GoodNumber(facing or 0) and GN.GoodNumber(scale)) then return nil end
  return Overlay.MiniFromOffset(dx, dy, facing or 0, 1, scale, scale)
end
-- The colour an edge is drawn in for a style: walls take their kind's colour; the mesh style is one dim colour.
function Radar.EdgeColor(kind, style)
  if style == "mesh" and kind ~= "cliff" and kind ~= "water" then return Radar.MESH_COLOR end
  return Radar.COLORS[kind] or Radar.COLORS.walk
end
-- The yards from you to the edge of the square at the radar's scale and size, corners included, capped at MAX_YARDS: how far the mesh is read.
-- Nothing for numbers that are not real ones, or a scale that is not above zero.
function Radar.Reach(size, scale)
  if not (GN.GoodNumber(size) and GN.GoodNumber(scale) and scale > 0) then return nil end
  return min(Radar.MAX_YARDS, (size / 2) * 1.42 / scale)
end

-- The frame ---------------------------------------------------------------------------------------------------------------------------
local frame, driver
local pool, routePool = { n = 0, lines = {} }, { n = 0, lines = {} }
local unlocked = false
local edges, edgesAt, edgesAge, edgesKey
local drawn = {}         -- the position, facing and settings the lines were placed for
local dirty = true

local function place()
  local p = opts().radarAt
  if not Radar.ValidPlace(p) then p = Radar.DEFAULT_PLACE end
  frame:ClearAllPoints()
  frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

local function hideLines(p)
  for i = 1, p.n do p.lines[i]:Hide() end
  p.n = 0
end

-- Puts the next line of a pool from (x0, y0) to (x1, y1), in pixels from the centre, in a colour; makes the line the first time it is needed.
local function line(p, x0, y0, x1, y1, c, thick, a)
  if p.n >= (p.max or Radar.MAX_LINES) then return end
  p.n = p.n + 1
  local l = p.lines[p.n]
  if not l then l = frame:CreateLine(nil, "OVERLAY", nil, p == routePool and 2 or 1); p.lines[p.n] = l end
  a = a or 0.9
  -- the colour and width are set only when they differ from what the line has: most lines keep theirs from one placing to the next
  if l.r ~= c[1] or l.g ~= c[2] or l.b ~= c[3] or l.a ~= a then l:SetColorTexture(c[1], c[2], c[3], a); l.r, l.g, l.b, l.a = c[1], c[2], c[3], a end
  if l.th ~= thick then l:SetThickness(thick); l.th = thick end
  l:SetStartPoint("CENTER", frame, x0, y0)
  l:SetEndPoint("CENTER", frame, x1, y1)
  l:Show()
end

local function build()
  if frame or not CreateFrame then return end
  frame = CreateFrame("Frame", "GrandNavigatorRadar", UIParent)
  frame:SetFrameStrata("LOW")
  frame:SetMovable(true)
  frame:SetClampedToScreen(false)
  frame:EnableMouse(false) -- the mouse goes through to the game until the radar is unlocked
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(self) if unlocked then self:StartMoving() end end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    local p = { point, relPoint, x, y }
    if Radar.ValidPlace(p) then opts().radarAt = p end
  end)
  frame.arrow = frame:CreateTexture(nil, "OVERLAY", nil, 4)
  frame.arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
  frame.arrow:SetSize(26, 26)
  frame.arrow:SetPoint("CENTER")
  frame.box = frame:CreateTexture(nil, "BACKGROUND")
  frame.box:SetAllPoints()
  frame.box:SetColorTexture(0.2, 0.5, 1, 0.12)
  frame.box:Hide()
  frame.label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  frame.label:SetPoint("TOP", frame, "TOP", 0, -8)
  frame:Hide()
  place()
end

-- Applies the size, alpha and unlock state to the frame (called when a setting changes) and has the lines placed again.
function Radar.Apply()
  dirty = true
  edgesKey = nil
  if not frame then return end
  local size = Radar.Size()
  frame:SetSize(size, size)
  frame:SetAlpha(Radar.Alpha())
  frame:EnableMouse(unlocked)
  frame.box:SetShown(unlocked)
  frame.label:SetText(unlocked and "radar: drag me with the left button, then /gn radar lock" or "")
  frame:SetShown(Radar.On() or unlocked)
  if not (Radar.On() or unlocked) then hideLines(pool); hideLines(routePool) end
end

-- Lets the radar be dragged (and shows it even when it is off); lock puts it back to click-through.
function Radar.Unlock(on)
  unlocked = on and true or false
  Radar.isUnlocked = unlocked
  build()
  Radar.Apply()
  return unlocked
end
function Radar.Unlocked() return Radar.isUnlocked and true or false end
-- Puts the radar back in the middle of the screen, as saved places go.
function Radar.Reset()
  opts().radarAt = nil
  build()
  if frame then place() end
end

-- Placing the lines ---------------------------------------------------------------------------------------------------------------
-- Reads the edges around (wx, wy) again and sorts them by their distance from it so the cap keeps the nearest ones.
local function readEdges(map, wx, wy)
  local size, scale = Radar.Size(), Radar.Scale()
  local list = Overlay.Edges(map, wx, wy, Radar.Reach(size, scale), Radar.Style() == "mesh") or {}
  for _, e in ipairs(list) do
    local mx, my = (e[1] + e[3]) / 2 - wx, (e[2] + e[4]) / 2 - wy
    e.d = mx * mx + my * my
  end
  table.sort(list, function(a, b) return a.d < b.d end)
  edges, edgesAt, edgesAge, edgesKey = list, { map, wx, wy }, 0, Radar.Style() .. "|" .. size .. "|" .. scale
end

-- Places every line for the player at (wx, wy) facing `facing` (0 when north is up).
local function paint(map, wx, wy, facing)
  hideLines(pool); hideLines(routePool)
  local half, scale, style = Radar.Size() / 2, Radar.Scale(), Radar.Style()
  local clip, project = Overlay.ClipBox, Radar.Project
  local thick = Radar.WALL_THICK
  for _, e in ipairs(edges or {}) do
    local ax, ay = project(e[1] - wx, e[2] - wy, facing, scale)
    local bx, by = project(e[3] - wx, e[4] - wy, facing, scale)
    local x0, y0, x1, y1 = clip(ax, ay, bx, by, half, half)
    if x0 then line(pool, x0, y0, x1, y1, Radar.EdgeColor(e.kind, style), thick, style == "mesh" and e.kind ~= "cliff" and 0.45 or 0.9) end
  end
  routePool.max = Radar.MAX_ROUTE
  for _, layer in pairs(Overlay.layers) do
    local pts = layer.points
    if pts and pts[1] and (layer.map == nil or layer.map == map) then
      for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        if not (a.kind == "drop" and b.kind == "land") then
          local ax, ay = project(a.x - wx, a.y - wy, facing, scale)
          local bx, by = project(b.x - wx, b.y - wy, facing, scale)
          local x0, y0, x1, y1 = clip(ax, ay, bx, by, half, half)
          if x0 then line(routePool, x0, y0, x1, y1, layer.color, Radar.ROUTE_THICK, 1) end
        end
      end
    end
  end
end

local acc = 0
local function update(dt)
  acc = acc + dt
  if acc < 0.05 then return end
  local step = acc
  acc = 0
  if not (Radar.On() or unlocked) then return end
  local map, wx, wy = GN.PlayerWorld()
  local restricted, why = GN.Restricted()
  if not map or (restricted and why == "instance") or (WorldMapFrame and WorldMapFrame:IsShown()) then
    if drawn.hidden ~= true then hideLines(pool); hideLines(routePool); frame.arrow:Hide(); drawn.hidden = true; dirty = true end
    return
  end
  drawn.hidden = false
  frame.arrow:Show()
  local facing = GN.Facing() or 0
  local view = Radar.Rotate() and facing or 0
  frame.arrow:SetRotation(Radar.Rotate() and 0 or facing)
  edgesAge = (edgesAge or 0) + step
  local moved = edgesAt and (edgesAt[1] ~= map and math.huge or sqrt((edgesAt[2] - wx) ^ 2 + (edgesAt[3] - wy) ^ 2)) or math.huge
  local key = Radar.Style() .. "|" .. Radar.Size() .. "|" .. Radar.Scale()
  if not edges or key ~= edgesKey or moved > Radar.REBUILD_YARDS or edgesAge > Radar.REBUILD_SECONDS then
    readEdges(map, wx, wy)
    dirty = true
  end
  local shift = drawn.map == map and sqrt((drawn.x - wx) ^ 2 + (drawn.y - wy) ^ 2) or math.huge
  if dirty or shift > Radar.REDRAW_YARDS or abs(view - (drawn.view or 0)) > 0.01 or Overlay.dirty then
    dirty = false
    drawn.map, drawn.x, drawn.y, drawn.view = map, wx, wy, view
    paint(map, wx, wy, view)
  end
end

-- How many wall lines and route lines are on the screen now (the tests and /gn info read it).
function Radar.Drawn() return pool.n, routePool.n end

function Radar.Start()
  if driver or not CreateFrame then return end
  build()
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("radar", function(_, dt) update(dt) end))
  Radar.Apply()
end

GN.On("PLAYER_LOGIN", function() Radar.Start() end)
