-- Grand Navigator radar: a see-through map laid over the game view and kept centred on you, in the manner of Path of Exile's overlay map. The walls of the
-- ground connected to you (cliff feet, rock faces, building walls, shores) are drawn as thin lines from the navigation mesh, your route over them, and an
-- arrow for you in the middle. North is up. Nothing in it can be clicked: the mouse goes through to the game.
--   /gn radar [on | off | scale N | alpha N | size N | style walls|mesh | unlock | lock | reset]
-- How it stays cheap. The walls are laid out once per chunk: a background job reads the edges around you (the polygons reachable from yours, so a cave shows
-- its own walls and a slope is not cut by height), places the lines on a field frame hidden until it is complete, and then swaps it in. Walking only moves that
-- field's anchor, one call per tick; the lines are not touched. A new chunk is built after you have walked Radar.REBUILD_YARDS from the middle of the shown one.
-- The square clips what lies outside it (SetClipsChildren); on a client without that, lines run past the square by up to Radar.MARGIN yards.
-- Only the route is placed again as you move (a few dozen lines). The picture is the mesh's, not the game's art: where the mesh has no data nothing is drawn.
-- Settings are saved in GrandNavigatorDB.opts (radar, radarScale, radarAlpha, radarSize, radarStyle, radarAt); defaults are not saved.
-- The idea follows Path of Exile's overlay map; the code is written for this add-on.

local GN = GrandNavigator
local Overlay = GN.Overlay
local sqrt, floor, abs, min, max = math.sqrt, math.floor, math.abs, math.min, math.max

local Radar = {}
GN.Radar = Radar

Radar.SCALE_MIN, Radar.SCALE_MAX, Radar.SCALE = 1.5, 12, 5      -- pixels on the screen for one yard
Radar.ALPHA_MIN, Radar.ALPHA_MAX, Radar.ALPHA = 0.1, 1, 0.7     -- how opaque the whole radar is
Radar.SIZE_MIN, Radar.SIZE_MAX, Radar.SIZE = 200, 1400, 700     -- side of the square it fills, in pixels
Radar.STYLES = { { "walls", "Walls only" }, { "mesh", "Every polygon edge" } }
Radar.STYLE = "walls"
Radar.MAX_YARDS = 220            -- the mesh is read this far from you at most
Radar.MARGIN = 40                -- yards read and placed beyond the square, so a chunk lasts while you walk
Radar.REBUILD_YARDS = 24         -- a new chunk is built after you have walked this far from the middle of the shown one
Radar.MAX_LINES = 1400           -- wall lines in a chunk; the edges nearest to you come first
Radar.MAX_ROUTE = 400            -- route segments drawn
Radar.PLACE_EVERY = 40           -- lines placed between two checks of the frame budget
Radar.ROUTE_YARDS, Radar.ROUTE_SECONDS = 0.5, 0.5 -- the route is placed again after this much walking, or this long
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

-- Where a place saved by a drag is usable: { point, relPoint, x, y } with known anchor names and offsets within the screen.
local POINTS = { CENTER = true, TOP = true, BOTTOM = true, LEFT = true, RIGHT = true, TOPLEFT = true, TOPRIGHT = true, BOTTOMLEFT = true, BOTTOMRIGHT = true }
function Radar.ValidPlace(p)
  return type(p) == "table" and POINTS[p[1]] == true and POINTS[p[2]] == true and type(p[3]) == "number" and type(p[4]) == "number"
    and GN.Finite(p[3]) and GN.Finite(p[4]) and abs(p[3]) <= 4000 and abs(p[4]) <= 4000 and true or false
end

-- Maths ---------------------------------------------------------------------------------------------------------------------------------
-- Where a world offset (yards from a point) lies on the radar: pixels right and up from its centre, north up, `scale` pixels a yard (the minimap's projection).
-- Nothing for numbers that are not real ones.
function Radar.Project(dx, dy, scale)
  if not (GN.GoodXY(dx, dy) and GN.GoodNumber(scale)) then return nil end
  return Overlay.MiniFromOffset(dx, dy, 0, 1, scale, scale)
end
-- The colour an edge is drawn in for a style: walls take their kind's colour; the mesh style is one dim colour.
function Radar.EdgeColor(kind, style)
  if style == "mesh" and kind ~= "cliff" and kind ~= "water" then return Radar.MESH_COLOR end
  return Radar.COLORS[kind] or Radar.COLORS.walk
end
-- The yards from you to the corner of the square at the radar's scale and size, capped at MAX_YARDS: how far the walls matter. Nothing for numbers that are not
-- real ones, or a scale that is not above zero.
function Radar.Reach(size, scale)
  if not (GN.GoodNumber(size) and GN.GoodNumber(scale) and scale > 0) then return nil end
  return min(Radar.MAX_YARDS, (size / 2) * 1.42 / scale)
end

-- The frame ---------------------------------------------------------------------------------------------------------------------------
local frame, driver
local chunks = {}            -- two chunks: the one shown and the one being built; each { field, n (lines used), lines, ox, oy, map, key, scale }
local shown                  -- the chunk on the screen
local job                    -- the background job building the other one
local routePool = { n = 0, lines = {} }
local unlocked = false
local acc, routeAcc = 0, 0
local routeAt                -- where the route was placed: { map, x, y }

local function place()
  local p = opts().radarAt
  if not Radar.ValidPlace(p) then p = Radar.DEFAULT_PLACE end
  frame:ClearAllPoints()
  frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

-- Puts the next line of a chunk or of the route pool from (x0, y0) to (x1, y1), in pixels from the pool's anchor, in a colour. The colour and width are set only
-- when they differ from what the line has: most lines keep theirs from one placing to the next.
local function line(pool, x0, y0, x1, y1, c, thick, a)
  if pool.n >= pool.max then return end
  pool.n = pool.n + 1
  local l = pool.lines[pool.n]
  if not l then l = pool.anchor:CreateLine(nil, "OVERLAY", nil, pool == routePool and 2 or 1); pool.lines[pool.n] = l end
  if l.r ~= c[1] or l.g ~= c[2] or l.b ~= c[3] or l.a ~= a then l:SetColorTexture(c[1], c[2], c[3], a); l.r, l.g, l.b, l.a = c[1], c[2], c[3], a end
  if l.th ~= thick then l:SetThickness(thick); l.th = thick end
  l:SetStartPoint("CENTER", pool.anchor, x0, y0)
  l:SetEndPoint("CENTER", pool.anchor, x1, y1)
  if not l.on then l:Show(); l.on = true end
end
-- Hides the lines of a pool after the first n.
local function trim(pool, n)
  for i = n + 1, #pool.lines do
    local l = pool.lines[i]
    if l.on then l:Hide(); l.on = false end
  end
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
  for i = 1, 2 do
    local field = CreateFrame("Frame", nil, frame)
    field:SetSize(1, 1)
    field:SetPoint("CENTER", frame, "CENTER", 0, 0)
    field:Hide()
    chunks[i] = { anchor = field, field = field, n = 0, max = Radar.MAX_LINES, lines = {} }
  end
  routePool.anchor, routePool.max = frame, Radar.MAX_ROUTE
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

local function cancelJob()
  if job then GN.Cancel(job); job = nil end
end

-- Applies the size, alpha and unlock state to the frame (called when a setting changes). A new chunk is built for the new settings; the shown one stays until it is
-- ready.
function Radar.Apply()
  cancelJob()
  if not frame then return end
  local size = Radar.Size()
  frame:SetSize(size, size)
  frame:SetAlpha(Radar.Alpha())
  frame:EnableMouse(unlocked)
  frame.box:SetShown(unlocked)
  frame.label:SetText(unlocked and "radar: drag me with the left button, then /gn radar lock" or "")
  frame:SetShown(Radar.On() or unlocked)
  if not (Radar.On() or unlocked) then
    for _, c in ipairs(chunks) do c.field:Hide() end
    shown = nil
    trim(routePool, 0)
    routePool.n, routeAt = 0, nil
  end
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

-- Building a chunk ----------------------------------------------------------------------------------------------------------------
-- The key a chunk is valid for: what it was drawn with. A chunk with another key is replaced.
local function keyOf() return Radar.Style() .. "|" .. Radar.Size() .. "|" .. Radar.Scale() end

-- Job: reads the walls around (wx, wy), places them on `chunk` (hidden) a few at a time, then shows it and hides the chunk that was shown.
local function buildChunk(chunk, map, wx, wy, z)
  local size, scale, style = Radar.Size(), Radar.Scale(), Radar.Style()
  local R = min(Radar.MAX_YARDS, Radar.Reach(size, scale) + Radar.MARGIN)
  local edges = Overlay.EdgesJob(map, wx, wy, R, style == "mesh", z) or {}
  for _, e in ipairs(edges) do
    local mx, my = (e[1] + e[3]) / 2 - wx, (e[2] + e[4]) / 2 - wy
    e.d = mx * mx + my * my
  end
  if #edges > Radar.MAX_LINES then
    table.sort(edges, function(a, b) return a.d < b.d end)
  end
  local half = size / 2 + Radar.MARGIN * scale
  chunk.n = 0
  for i, e in ipairs(edges) do
    local ax, ay = Radar.Project(e[1] - wx, e[2] - wy, scale)
    local bx, by = Radar.Project(e[3] - wx, e[4] - wy, scale)
    local x0, y0, x1, y1 = Overlay.ClipBox(ax, ay, bx, by, half, half)
    if x0 then
      line(chunk, x0, y0, x1, y1, Radar.EdgeColor(e.kind, style), Radar.WALL_THICK, style == "mesh" and e.kind ~= "cliff" and 0.45 or 0.9)
    end
    if i % Radar.PLACE_EVERY == 0 then GN.Slice() end
  end
  trim(chunk, chunk.n)
  chunk.ox, chunk.oy, chunk.map, chunk.key, chunk.scale = wx, wy, map, keyOf(), scale
  chunk.field:Show()
  if shown and shown ~= chunk then shown.field:Hide() end
  shown = chunk
end

local function startChunk(map, wx, wy)
  local other = (shown == chunks[1]) and chunks[2] or chunks[1]
  local fs = GN.Floor.state
  local z = fs and fs.known and GN.GoodNumber(fs.z) and fs.z or nil
  job = GN.Run(function() buildChunk(other, map, wx, wy, z) end, function(ok, err)
    job = nil
    if not ok then GN.Fail("radar", err) end
  end)
end

-- The route ---------------------------------------------------------------------------------------------------------------------------
-- Places the route layers again around the player at (wx, wy): a few dozen lines, so they may move with every step.
local function paintRoute(map, wx, wy)
  routePool.n = 0
  local half, scale = Radar.Size() / 2, Radar.Scale()
  for _, layer in pairs(Overlay.layers) do
    local pts = layer.points
    if pts and pts[1] and (layer.map == nil or layer.map == map) then
      for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        if not (a.kind == "drop" and b.kind == "land") then
          local ax, ay = Radar.Project(a.x - wx, a.y - wy, scale)
          local bx, by = Radar.Project(b.x - wx, b.y - wy, scale)
          local x0, y0, x1, y1 = Overlay.ClipBox(ax, ay, bx, by, half, half)
          if x0 then line(routePool, x0, y0, x1, y1, layer.color, Radar.ROUTE_THICK, 1) end
        end
      end
    end
  end
  trim(routePool, routePool.n)
end

-- The frame loop --------------------------------------------------------------------------------------------------------------------
local function update(dt)
  acc, routeAcc = acc + dt, routeAcc + dt
  if acc < 0.033 then return end
  acc = 0
  if not (Radar.On() or unlocked) then return end
  local map, wx, wy = GN.PlayerWorld()
  local restricted, why = GN.Restricted()
  if not map or (restricted and why == "instance") or (WorldMapFrame and WorldMapFrame:IsShown()) then
    frame.arrow:Hide(); trim(routePool, 0); routePool.n, routeAt = 0, nil
    if shown then shown.field:Hide() end
    shown = nil
    return
  end
  frame.arrow:Show()
  frame.arrow:SetRotation(GN.Facing() or 0)
  local c = shown
  if not job and (not c or c.map ~= map or c.key ~= keyOf() or sqrt((c.ox - wx) ^ 2 + (c.oy - wy) ^ 2) > Radar.REBUILD_YARDS) then startChunk(map, wx, wy) end
  if c then
    local px, py = Radar.Project(c.ox - wx, c.oy - wy, c.scale)
    if px then
      c.field:ClearAllPoints()
      c.field:SetPoint("CENTER", frame, "CENTER", px, py)
      c.field:Show()
    end
  end
  if not routeAt or routeAcc >= Radar.ROUTE_SECONDS or routeAt[1] ~= map or sqrt((routeAt[2] - wx) ^ 2 + (routeAt[3] - wy) ^ 2) > Radar.ROUTE_YARDS then
    routeAcc = 0
    routeAt = { map, wx, wy }
    paintRoute(map, wx, wy)
  end
end

-- How many wall lines and route lines are on the screen now (the tests read it).
function Radar.Drawn() return shown and shown.n or 0, routePool.n end

function Radar.Start()
  if driver or not CreateFrame then return end
  build()
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("radar", function(_, dt) update(dt) end))
  Radar.Apply()
end

GN.On("PLAYER_LOGIN", function() Radar.Start() end)
