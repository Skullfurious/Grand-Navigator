-- Grand Navigator radar: a see-through map laid over the game view and kept centred on you, in the manner of Path of Exile's overlay map. The walls of the
-- ground connected to you (cliff feet, rock faces, building walls, shores) are drawn as thin lines in one colour from the navigation mesh, your route over them,
-- and an arrow for you in the middle. North is up. Nothing in it can be clicked: the mouse goes through to the game.
--   /gn radar [on | off | scale N | alpha N | size N | style walls|mesh | fade on|off | unlock | lock | reset]
-- How it stays cheap. The world is cut into cells of Radar.CELL yards. A background job lays out the walls of each cell once (the polygons reachable from yours,
-- so a cave shows its own walls and a slope is not cut by height) on a field frame of that cell, nearest to you and ahead of you first, so cells are ready before
-- they come into view; a finished cell fades in. Walking only moves one frame, the one all the fields hang from; the lines are not touched. Every offset and
-- line end is a whole screen pixel and the lines are Radar.WALL_PIXELS pixels wide, so thin lines do not shimmer as they slide. A soft round mask (media/
-- radar_mask.tga, `fade`) fades the lines out toward the edge of the square, so cells come into view smoothly; the square also clips what lies outside it.
-- Only the route is placed again as you move (a few dozen lines). The picture is the mesh's, not the game's art: where the mesh has no data nothing is drawn.
-- Settings are saved in GrandNavigatorDB.opts (radar, radarScale, radarAlpha, radarSize, radarStyle, radarFade, radarAt); defaults are not saved.
-- The idea follows Path of Exile's overlay map; the code is written for this add-on.

local GN = GrandNavigator
local Overlay, Mesh = GN.Overlay, GN.Mesh
local sqrt, floor, abs, min, max = math.sqrt, math.floor, math.abs, math.min, math.max

local Radar = {}
GN.Radar = Radar

Radar.SCALE_MIN, Radar.SCALE_MAX, Radar.SCALE = 1.5, 12, 5      -- pixels on the screen for one yard
Radar.ALPHA_MIN, Radar.ALPHA_MAX, Radar.ALPHA = 0.1, 1, 0.7     -- how opaque the whole radar is
Radar.SIZE_MIN, Radar.SIZE_MAX, Radar.SIZE = 200, 1400, 700     -- side of the square it fills, in pixels
Radar.STYLES = { { "walls", "Walls only" }, { "mesh", "Every polygon edge" } }
Radar.STYLE = "walls"
Radar.CELL = 64                  -- yards: the side of a cell
Radar.AHEAD = 64                 -- yards beyond the edge of the view that cells are laid out, so they are ready before you get there
Radar.MAX_YARDS = 230            -- cells further from you than this are never laid out
Radar.MAX_CELLS = 64             -- cells kept at once; the nearest ones
Radar.CELL_LINES = 400           -- wall lines in one cell
Radar.LOOK_SECONDS = 3           -- cells are laid out in the order of their distance from where you will be in this many seconds
Radar.REACH_YARDS = 40           -- the walkable surface is found again after you have walked this far from where it was found
Radar.FADE_IN = 0.4              -- seconds a finished cell takes to fade in
Radar.RETRY_SECONDS = 5          -- a failed job is not started again for this long
Radar.MAX_ROUTE = 400            -- route segments drawn
Radar.PLACE_EVERY = 40           -- lines placed between two checks of the frame budget
Radar.ROUTE_YARDS, Radar.ROUTE_SECONDS = 0.5, 0.5 -- the route is placed again after this much walking, or this long
Radar.REBASE_YARDS = 2500        -- the fields hang from a point; when you are this far from it the point is moved to you
Radar.DEFAULT_PLACE = { "CENTER", "CENTER", 0, 0 }
Radar.WALL_COLOR = { 0.82, 0.93, 1 }   -- every wall, in one solid colour
Radar.WALL_PIXELS, Radar.ROUTE_PIXELS = 2, 3   -- line widths in screen pixels
Radar.MASK = "Interface\\AddOns\\GrandNavigator\\media\\radar_mask"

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
-- Whether the lines fade out toward the edge of the square (on by default); off leaves a hard edge.
function Radar.FadeOn() return opts().radarFade ~= false end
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
-- Where a world offset (yards from a point) lies on the radar: pixels right and up from its centre, north up, `scale` pixels a yard (the minimap's projection).
-- Nothing for numbers that are not real ones.
function Radar.Project(dx, dy, scale)
  if not (GN.GoodXY(dx, dy) and GN.GoodNumber(scale)) then return nil end
  return Overlay.MiniFromOffset(dx, dy, 0, 1, scale, scale)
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
-- A length in frame units rounded to whole screen pixels, `pixel` being one pixel in those units (nothing to round to: the length as it is).
function Radar.Snap(v, pixel)
  if type(v) ~= "number" or not GN.Finite(v) then return 0 end
  if type(pixel) ~= "number" or not GN.Finite(pixel) or pixel <= 0 then return v end
  return floor(v / pixel + 0.5) * pixel
end

-- The frame ---------------------------------------------------------------------------------------------------------------------------
local frame, world, driver
local cells = {}             -- key -> cell { field, pool, ix, iy, cx, cy, ready, fade, building }
local free = {}              -- cells given back, with their frames and lines kept
local wanted, wantedSet, wantedAt = {}, {}, nil
local state = {}             -- what the cells are for: map, key, z, and where the fields hang from (ox, oy)
local epoch                  -- the walkable surface: { map, x, y, z, reach }
local job, failedAt
local routePool = { n = 0, lines = {} }
local unlocked = false
local acc, routeAcc = 0, 0
local routeAt                -- where the route was placed: { map, x, y }
local last                   -- the last position seen: { t, x, y }, for the speed
local vx, vy = 0, 0          -- yards a second
local slid                   -- where the world frame was put last: { x, y } in pixels
local pixelSize, pixelAge = nil, 0

local function place()
  local p = opts().radarAt
  if not Radar.ValidPlace(p) then p = Radar.DEFAULT_PLACE end
  frame:ClearAllPoints()
  frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

-- One screen pixel in the units of the radar's frame, or nil when the client does not say. Read again now and then: the UI scale can change.
local function pixel(dt)
  pixelAge = pixelAge + (dt or 0)
  if pixelSize and pixelAge < 2 then return pixelSize end
  pixelAge, pixelSize = 0, nil
  local PU = GN.Global("PixelUtil")
  local scale = frame and frame:GetEffectiveScale()
  if PU and PU.GetPixelToUIUnitFactor and type(scale) == "number" and scale > 0 then
    local ok, u = pcall(PU.GetPixelToUIUnitFactor)
    if ok and type(u) == "number" and GN.Finite(u) and u > 0 then pixelSize = u / scale end
  end
  return pixelSize
end

-- Puts the mask on a line, or takes it off, as the fade setting says.
local function mask(l)
  if not (frame and frame.mask and l.AddMaskTexture) then return end
  local want = Radar.FadeOn()
  if want and not l.masked then l:AddMaskTexture(frame.mask); l.masked = true
  elseif not want and l.masked and l.RemoveMaskTexture then l:RemoveMaskTexture(frame.mask); l.masked = false end
end

-- Puts the next line of a pool from (x0, y0) to (x1, y1), in pixels from the pool's anchor, `px` pixels wide. The colour is set only when it differs from what
-- the line has: most lines keep theirs from one placing to the next.
local function line(pool, x0, y0, x1, y1, c, px, a)
  if pool.n >= pool.max then return end
  pool.n = pool.n + 1
  local l = pool.lines[pool.n]
  if not l then
    l = pool.anchor:CreateLine(nil, "OVERLAY", nil, pool == routePool and 2 or 1)
    pool.lines[pool.n] = l
    mask(l)
  end
  if l.r ~= c[1] or l.g ~= c[2] or l.b ~= c[3] or l.a ~= a then l:SetColorTexture(c[1], c[2], c[3], a); l.r, l.g, l.b, l.a = c[1], c[2], c[3], a end
  local unit = pixelSize or 1
  local th = px * unit
  if l.th ~= th then l:SetThickness(th); l.th = th end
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
  if frame.CreateMaskTexture then
    frame.mask = frame:CreateMaskTexture()
    frame.mask:SetAllPoints(frame)
    frame.mask:SetTexture(Radar.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  end
  world = CreateFrame("Frame", nil, frame)
  world:SetSize(1, 1)
  world:SetPoint("CENTER", frame, "CENTER", 0, 0)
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

-- Cells ----------------------------------------------------------------------------------------------------------------------------------
local function cancelJob()
  if job then GN.Cancel(job); job = nil end
end

-- Gives a cell back: its frame is hidden (and its lines with it) and kept for the next cell.
local function release(cell)
  cell.field:Hide()
  cell.ready, cell.building, cell.fade = false, false, 0
  free[#free + 1] = cell
end
-- Gives every cell back and forgets what they were built for.
local function reset()
  cancelJob()
  for key, cell in pairs(cells) do release(cell); cells[key] = nil end
  wanted, wantedSet, wantedAt, epoch, slid = {}, {}, nil, nil, nil
  state.map, state.key, state.z, state.ox, state.oy = nil, nil, nil, nil, nil
end
local function acquire()
  local cell = table.remove(free)
  if cell then return cell end
  local field = CreateFrame("Frame", nil, world)
  field:SetSize(1, 1)
  field:Hide()
  return { field = field, pool = { n = 0, lines = {}, anchor = field, max = Radar.CELL_LINES } }
end

-- Where the fields hang from the world frame, for a cell: whole pixels.
local function anchorCell(cell)
  local px, py = Radar.Project(cell.cx - state.ox, cell.cy - state.oy, state.scale)
  if not px then return end
  local u = pixel()
  cell.field:ClearAllPoints()
  cell.field:SetPoint("CENTER", world, "CENTER", Radar.Snap(px, u), Radar.Snap(py, u))
end

-- Job step: finds the walkable surface around the player again when the player has walked away from where it was found.
local function ensureReach(map, rw)
  local px, py = state.px, state.py
  if epoch and epoch.map == map and sqrt((epoch.x - px) ^ 2 + (epoch.y - py) ^ 2) <= Radar.REACH_YARDS then return end
  local r = Mesh.Reach(map, px, py, state.z, rw + Radar.REACH_YARDS + 30)
  epoch = { map = map, x = px, y = py, reach = r or false }
end

-- Job step: lays out the walls of one cell on its field, a few lines at a time, then lets it fade in.
local function buildCell(cell, map, style, scale)
  local C = Radar.CELL
  local edges = Overlay.EdgesJob(map, cell.cx, cell.cy, C * 0.71 + 30, style == "mesh", state.z, epoch.reach)
  local pool = cell.pool
  pool.n = 0
  local x0, x1, y0, y1 = cell.ix * C, (cell.ix + 1) * C, cell.iy * C, (cell.iy + 1) * C
  local u = pixel()
  local alpha = style == "mesh" and 0.45 or 0.9
  for i, e in ipairs(edges or {}) do
    local mx, my = (e[1] + e[3]) / 2, (e[2] + e[4]) / 2
    -- an edge belongs to the cell its middle lies in, so no wall is drawn twice
    if mx >= x0 and mx < x1 and my >= y0 and my < y1 then
      local ax, ay = Radar.Project(e[1] - cell.cx, e[2] - cell.cy, scale)
      local bx, by = Radar.Project(e[3] - cell.cx, e[4] - cell.cy, scale)
      line(pool, Radar.Snap(ax, u), Radar.Snap(ay, u), Radar.Snap(bx, u), Radar.Snap(by, u), Radar.WALL_COLOR, Radar.WALL_PIXELS, alpha)
    end
    if i % Radar.PLACE_EVERY == 0 then GN.Slice() end
  end
  trim(pool, pool.n)
end

-- Job: lays out the wanted cells that are not ready, the one nearest to where the player is heading first, until none is left.
local function runCells(map)
  while true do
    local size, scale, style = Radar.Size(), Radar.Scale(), Radar.Style()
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
    ensureReach(map, Radar.Visible(size, scale) + Radar.CELL + Radar.AHEAD)
    local cell = cells[pick.key]
    if not cell then
      cell = acquire()
      cells[pick.key] = cell
    end
    cell.ix, cell.iy, cell.cx, cell.cy, cell.building, cell.ready = pick.ix, pick.iy, pick.cx, pick.cy, true, false
    buildCell(cell, map, style, scale)
    cell.building = false
    if wantedSet[pick.key] and state.key == Radar.Key() then
      anchorCell(cell)
      cell.ready, cell.fade = true, 0
      cell.field:SetAlpha(0)
      cell.field:Show()
    else
      cells[pick.key] = nil
      release(cell)
    end
  end
end

-- The key the cells are valid for: what they were laid out with. Cells with another key are given back.
function Radar.Key() return Radar.Style() .. "|" .. Radar.Size() .. "|" .. Radar.Scale() end

-- Applies the size, alpha and unlock state to the frame (called when a setting changes) and gives the cells back, to be laid out again for the new settings.
function Radar.Apply()
  if not frame then return end
  reset()
  local size = Radar.Size()
  frame:SetSize(size, size)
  frame:SetAlpha(Radar.Alpha())
  frame:EnableMouse(unlocked)
  frame.box:SetShown(unlocked)
  frame.label:SetText(unlocked and "radar: drag me with the left button, then /gn radar lock" or "")
  frame:SetShown(Radar.On() or unlocked)
  if not (Radar.On() or unlocked) then
    trim(routePool, 0)
    routePool.n, routeAt = 0, nil
  end
end
-- Puts the mask on every line or takes it off (the fade setting changed).
function Radar.ApplyFade()
  if not frame then return end
  for _, cell in pairs(cells) do for _, l in ipairs(cell.pool.lines) do mask(l) end end
  for _, cell in ipairs(free) do for _, l in ipairs(cell.pool.lines) do mask(l) end end
  for _, l in ipairs(routePool.lines) do mask(l) end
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

-- The route ---------------------------------------------------------------------------------------------------------------------------
-- Places the route layers again around the player at (wx, wy): a few dozen lines, so they may move with every step.
local function paintRoute(map, wx, wy)
  routePool.n = 0
  local half, scale, u = Radar.Size() / 2, Radar.Scale(), pixel()
  for _, layer in pairs(Overlay.layers) do
    local pts = layer.points
    if pts and pts[1] and (layer.map == nil or layer.map == map) then
      for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        if not (a.kind == "drop" and b.kind == "land") then
          local ax, ay = Radar.Project(a.x - wx, a.y - wy, scale)
          local bx, by = Radar.Project(b.x - wx, b.y - wy, scale)
          local x0, y0, x1, y1 = Overlay.ClipBox(ax, ay, bx, by, half, half)
          if x0 then line(routePool, Radar.Snap(x0, u), Radar.Snap(y0, u), Radar.Snap(x1, u), Radar.Snap(y1, u), layer.color, Radar.ROUTE_PIXELS, 1) end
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
  local step = acc
  acc = 0
  if not (Radar.On() or unlocked) then return end
  local map, wx, wy = GN.PlayerWorld()
  local restricted, why = GN.Restricted()
  if not map or (restricted and why == "instance") or (WorldMapFrame and WorldMapFrame:IsShown()) then
    frame.arrow:Hide(); trim(routePool, 0); routePool.n, routeAt = 0, nil
    world:Hide()
    last = nil
    return
  end
  world:Show()
  frame.arrow:Show()
  frame.arrow:SetRotation(GN.Facing() or 0)
  local u = pixel(step)
  -- what the cells are for: a new map, new settings or another floor (a cave under a hill) start them over
  local fs = GN.Floor.state
  local z = fs and fs.known and GN.GoodNumber(fs.z) and fs.z or nil
  local key = Radar.Key()
  if state.map ~= map or state.key ~= key or (z and state.z and abs(z - state.z) > 8) then
    reset()
    state.map, state.key, state.z, state.ox, state.oy, state.scale = map, key, z, wx, wy, Radar.Scale()
  end
  state.z = state.z or z
  -- speed, for laying out the cells ahead first
  if last and step > 0 then
    local k = min(1, step * 2)
    vx, vy = vx + ((wx - last[2]) / step - vx) * k, vy + ((wy - last[3]) / step - vy) * k
  end
  last = { 0, wx, wy }
  state.px, state.py = wx, wy
  -- the cells to keep: worked out again when the player enters another cell
  local ix, iy = Radar.CellOf(wx, wy)
  if ix and (not wantedAt or wantedAt[1] ~= ix or wantedAt[2] ~= iy) then
    wantedAt = { ix, iy }
    wanted = Radar.Wanted(wx, wy, Radar.Size(), Radar.Scale())
    wantedSet = {}
    for _, w in ipairs(wanted) do wantedSet[w.key] = true end
    for k, cell in pairs(cells) do
      if not wantedSet[k] and not cell.building then release(cell); cells[k] = nil end
    end
  end
  -- more cells to lay out: a job does them, a few lines a frame
  if not job and (not failedAt or GetTime() - failedAt > Radar.RETRY_SECONDS) then
    for _, w in ipairs(wanted) do
      local c = cells[w.key]
      if not (c and c.ready) then
        job = GN.Run(function() runCells(map) end, function(ok, err)
          job = nil
          if not ok then failedAt = GetTime(); GN.Fail("radar", err) end
        end)
        break
      end
    end
  end
  -- the world frame slides under the radar: one call, to a whole pixel
  if abs(state.ox - wx) > Radar.REBASE_YARDS or abs(state.oy - wy) > Radar.REBASE_YARDS then
    state.ox, state.oy = wx, wy
    for _, cell in pairs(cells) do if cell.ready then anchorCell(cell) end end
  end
  local px, py = Radar.Project(state.ox - wx, state.oy - wy, state.scale)
  if px then
    px, py = Radar.Snap(px, u), Radar.Snap(py, u)
    if not slid or slid[1] ~= px or slid[2] ~= py then
      world:ClearAllPoints()
      world:SetPoint("CENTER", frame, "CENTER", px, py)
      slid = { px, py }
    end
  end
  -- finished cells fade in
  for _, cell in pairs(cells) do
    if cell.ready and cell.fade < 1 then
      cell.fade = min(1, cell.fade + step / Radar.FADE_IN)
      cell.field:SetAlpha(cell.fade)
    end
  end
  if not routeAt or routeAcc >= Radar.ROUTE_SECONDS or routeAt[1] ~= map or sqrt((routeAt[2] - wx) ^ 2 + (routeAt[3] - wy) ^ 2) > Radar.ROUTE_YARDS then
    routeAcc = 0
    routeAt = { map, wx, wy }
    paintRoute(map, wx, wy)
  end
end

-- How many wall lines are on the screen, how many route lines, and how many cells are ready (the tests and /gn info read it).
function Radar.Drawn()
  local walls, ready = 0, 0
  for _, cell in pairs(cells) do if cell.ready then walls = walls + cell.pool.n; ready = ready + 1 end end
  return walls, routePool.n, ready
end

function Radar.Start()
  if driver or not CreateFrame then return end
  build()
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("radar", function(_, dt) update(dt) end))
  Radar.Apply()
end

GN.On("PLAYER_LOGIN", function() Radar.Start() end)
