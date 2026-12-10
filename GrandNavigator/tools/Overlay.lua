-- Grand Navigator overlay: draws routes, hand-made paths, recorded walks and (optionally) the mesh itself on the minimap and the world map.
-- Own frames only: a child of the Minimap and a child of the world map's canvas; nothing is added to the map's data providers.
-- Every point of a path is drawn as a dot (start green, end gold, corners red, a fall's ledge orange, its landing cyan) and, with
-- labels on, numbered as in the audit log, so what is on screen can be checked against what the engine says.
-- On the world map the points go through OpenMapAPI.CanvasFromWorldPos while OpenMap's stitched map is showing, otherwise through
-- C_Map.GetMapPosFromWorldPos.

local GN = GrandNavigator
local Overlay, Mesh = GN.Overlay, GN.Mesh
local sqrt, sin, cos, atan2, floor, abs, min, max = math.sqrt, math.sin, math.cos, math.atan2, math.floor, math.abs, math.min, math.max

local WHITE = "Interface\\Buttons\\WHITE8X8"
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local EDGE = 0.94
local MAX_LINES, MAX_DOTS, MAX_LABELS = 420, 240, 90

local layers = {}   -- name -> { points, color, thick, labels }
local failed = false -- set when a draw pass errors; the overlay stays off until Overlay.Retry
Overlay.layers = layers
Overlay.labels = false
Overlay.mesh = nil    -- radius in yards while the mesh view is on
Overlay.dotSize = 9

local COLORS = {
  route = { 1, 0.82, 0.22 }, draft = { 0.3, 0.7, 1 }, walk = { 0.8, 0.45, 1 }, test = { 0.4, 1, 0.5 }, other = { 1, 0.4, 0.4 },
}
local KIND = { wp = { 0.3, 0.7, 1 }, start = { 0.3, 1, 0.3 }, goal = { 1, 0.82, 0.1 }, corner = { 1, 0.2, 0.15 }, drop = { 1, 0.55, 0.1 }, land = { 0.2, 0.9, 1 } }

-- History of every layer change (what set or removed it, and which file and line asked), newest last. /gn why prints it; the route info
-- report and the debug log include it, so a route that vanishes can be traced to its cause.
Overlay.history = {}
local function who()
  local ok, s = pcall(function() return debugstack and debugstack(4, 1, 0) end)
  local line = ok and type(s) == "string" and s:match("[^\n]+") or nil
  return line and line:gsub("^.*[\\/]GrandNavigator[\\/]", ""):gsub("^%s+", ""):sub(1, 70) or "?"
end
local function note(action, name, extra)
  local h = Overlay.history
  h[#h + 1] = { t = GetTime and GetTime() or 0, at = date and date("%H:%M:%S") or "", action = action, name = name, extra = extra, who = who() }
  if #h > 60 then table.remove(h, 1) end
  if GN.Debug and GN.Debug.Add and action ~= "set" then GN.Debug.Add("layer", "%s %s %s (%s)", action, tostring(name), extra or "", h[#h].who) end
end

function Overlay.Set(name, points, opts)
  opts = opts or {}
  layers[name] = { points = points, map = opts.map, color = opts.color or COLORS[name] or COLORS.other,
    -- every line is thin and flat with a dot at each end; only the draft (waypoints being placed) shows a dot at every point
    thick = opts.thick or (name == "draft" and 2 or 1.2), dots = opts.dots == nil and (name == "draft" or "ends") or opts.dots, plain = opts.plain == nil and name ~= "draft" or opts.plain, labels = opts.labels }
  note("set", name, #points .. " points")
  Overlay.Refresh()
end
function Overlay.Clear(name)
  if layers[name] then note("clear", name) end
  layers[name] = nil
  Overlay.Refresh()
end
function Overlay.ClearAll()
  local n = 0
  for k in pairs(layers) do layers[k] = nil n = n + 1 end
  note("clearall", "*", n .. " layers")
  Overlay.Refresh()
end
function Overlay.WhyText(n)
  local out, h = {}, Overlay.history
  for i = math.max(1, #h - (n or 20) + 1), #h do
    local e = h[i]
    out[#out + 1] = string.format("%s %-8s %-10s %s  <- %s", e.at, e.action, tostring(e.name), e.extra or "", e.who)
  end
  return table.concat(out, "\n")
end

-- Pools ---------------------------------------------------------------------------------------------------------------------
local function NewPool() return { dots = {}, nd = 0, lines = {}, nl = 0, labels = {}, ns = 0, beads = {}, nb = 0 } end
local mini, world, meshpool = NewPool(), NewPool(), NewPool()
local meshMini, meshWorld = NewPool(), NewPool()
meshMini.max, meshWorld.max = 900, 2600

local function Clear(pool)
  for i = 1, pool.nd do local d = pool.dots[i]; d.border:Hide(); d.fill:Hide() end
  for i = 1, pool.nl do local l = pool.lines[i]; l.case:Hide(); l.line:Hide() end
  for i = 1, pool.ns do pool.labels[i]:Hide() end
  for i = 1, pool.nb do pool.beads[i].rim:Hide(); pool.beads[i].tex:Hide() end
  pool.nd, pool.nl, pool.ns, pool.nb = 0, 0, 0, 0
end

local function Dot(pool, anchor, x, y, size, c, rim)
  if pool.nd >= MAX_DOTS then return end
  pool.nd = pool.nd + 1
  local d = pool.dots[pool.nd]
  if not d then
    d = { border = pool.frame:CreateTexture(nil, "OVERLAY", nil, 3), fill = pool.frame:CreateTexture(nil, "OVERLAY", nil, 4) }
    for key, tex in pairs({ border = d.border, fill = d.fill }) do
      tex:SetTexture(WHITE)
      if pool.frame.CreateMaskTexture then
        local m = pool.frame:CreateMaskTexture()
        m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        tex:AddMaskTexture(m)
        d[key .. "Mask"] = m
      end
    end
    pool.dots[pool.nd] = d
  end
  local r = rim or { 0.05, 0.03, 0.02 }
  d.border:SetVertexColor(r[1], r[2], r[3], 1); d.fill:SetVertexColor(c[1], c[2], c[3], 1)
  d.border:ClearAllPoints(); d.fill:ClearAllPoints()
  d.border:SetSize(size, size); d.fill:SetSize(size - 3, size - 3)
  d.border:SetPoint("CENTER", pool.frame, anchor, x, y); d.fill:SetPoint("CENTER", pool.frame, anchor, x, y)
  -- each mask gets its own size and point every time instead of following its texture: a mask that lagged behind showed the dot as a plain square
  if d.borderMask then
    d.borderMask:ClearAllPoints(); d.borderMask:SetSize(size, size); d.borderMask:SetPoint("CENTER", pool.frame, anchor, x, y)
    d.fillMask:ClearAllPoints(); d.fillMask:SetSize(size - 3, size - 3); d.fillMask:SetPoint("CENTER", pool.frame, anchor, x, y)
  end
  d.border:Show(); d.fill:Show()
end

local function Seg(pool, anchor, x0, y0, x1, y1, c, thick, plain)
  if pool.nl >= (pool.max or MAX_LINES) then return end
  pool.nl = pool.nl + 1
  local l = pool.lines[pool.nl]
  if not l then
    l = { case = pool.frame:CreateLine(nil, "OVERLAY", nil, 1), line = pool.frame:CreateLine(nil, "OVERLAY", nil, 2) }
    pool.lines[pool.nl] = l
  end
  if plain then
    l.line:SetColorTexture(c[1], c[2], c[3], 0.85); l.line:SetThickness(thick)
  else
    l.case:SetColorTexture(0, 0, 0, 1); l.case:SetThickness(thick * 1.6 + thick * 0.2)
    l.line:SetColorTexture(c[1], c[2], c[3], 1); l.line:SetThickness(thick)
  end
  l.case:ClearAllPoints(); l.line:ClearAllPoints()
  l.line:SetStartPoint(anchor, pool.frame, x0, y0); l.line:SetEndPoint(anchor, pool.frame, x1, y1)
  if plain then
    l.case:Hide()
  else
    l.case:SetStartPoint(anchor, pool.frame, x0, y0); l.case:SetEndPoint(anchor, pool.frame, x1, y1)
    l.case:Show()
  end
  l.line:Show()
end

-- Line looks ---------------------------------------------------------------------------------------------------------------------
-- Route lines can be solid, as dots (small round beads) or as dashes (thicker thin rectangles with gaps). Saved in GrandNavigatorDB.opts.look (solid, the
-- default, is not saved). The pattern runs on along a layer's corners. Every size is a multiple of the line's width (which the world map already scales
-- against the zoom): a size in map units would grow with the zoom.
Overlay.LOOKS = { "solid", "dots", "dashes" }
local DASH_BODY = 1.5 -- dashes are this much thicker than a solid line
local BEAD_MAX = 700
function Overlay.Look()
  local db = GrandNavigatorDB
  local l = db and db.opts and db.opts.look
  return (l == "dots" or l == "dashes") and l or "solid"
end
function Overlay.SetLook(name)
  local db = GrandNavigatorDB
  if not (db and db.opts) then return false end
  if name ~= "solid" and name ~= "dots" and name ~= "dashes" then return false end
  db.opts.look = name ~= "solid" and name or nil
  Overlay.dirty = true -- both maps redraw on their next pass
  return true
end
-- The dashes of a stretch of line len long, for a line thick wide: { { from, to }, ... } and the pattern position after it. phase is where in the pattern the
-- stretch starts (0 at the start of a layer). Any look but dashes is one span. Pure arithmetic, so the tests can check it.
function Overlay.DashSpans(len, thick, look, phase, maxSpans)
  if look ~= "dashes" then return { { 0, len } }, phase or 0 end
  if type(thick) ~= "number" or not GN.Finite(thick) or thick <= 0 or thick > 1e6 then return {}, 0 end
  local D, G = thick * 6, thick * 3.5
  local period = D + G
  local out, pos, ph = {}, 0, phase or 0
  maxSpans = maxSpans or 400
  -- (a remainder too small to move pos, or a NaN, must end the loop: gaps add no span, so the span cap alone does not stop it. This looped for ever once.)
  local guard = 0
  if not (GN.Finite(len) and len < 1e9 and GN.Finite(ph) and ph > -1e9 and ph < 1e12) then return {}, 0 end
  while len - pos > 1e-6 and #out < maxSpans and guard < 4 * maxSpans + 8 do
    guard = guard + 1
    local m = ph % period
    if m < D - 1e-7 then
      local d = min(D - m, len - pos)
      out[#out + 1] = { pos, pos + d }
      pos, ph = pos + d, (ph + d) % period
    else
      local d = min(period - m, len - pos)
      pos, ph = pos + d, (ph + d) % period
    end
  end
  return out, (ph + max(0, len - pos)) % period -- (a stretch cut short still moves the pattern on; the phase is kept small so no step is lost to rounding)
end
-- Where the beads of the dotted look lie along a stretch len long: distances from its start, one every 4 line widths, the pattern continuing from phase.
-- Returns the positions and the phase after the stretch. Closed form (no loop that can fail to advance).
function Overlay.BeadPositions(len, thick, phase, maxN)
  if type(thick) ~= "number" or not GN.Finite(thick) or thick <= 0 or thick > 1e6 then return {}, 0 end
  if not (GN.Finite(len) and len > 0 and len < 1e9 and GN.Finite(phase) and phase > -1e9 and phase < 1e12) then return {}, 0 end
  local P = thick * 4
  local first = (P - (phase % P)) % P
  local out = {}
  if first < len then
    local n = min(floor((len - first) / P) + 1, maxN or 300)
    for k = 0, n - 1 do out[#out + 1] = first + k * P end
  end
  return out, (phase + len) % P
end
local strokePhase = 0
local function StrokeStart() strokePhase = 0 end

-- One bead: a filled circle (a texture with the round mask), with a dark rim behind it unless the line is plain.
local function Bead(pool, anchor, x, y, size, c, plain)
  if pool.nb >= BEAD_MAX then return end
  pool.nb = pool.nb + 1
  local b = pool.beads[pool.nb]
  if not b then
    b = { rim = pool.frame:CreateTexture(nil, "OVERLAY", nil, 1), tex = pool.frame:CreateTexture(nil, "OVERLAY", nil, 2) }
    for _, key in ipairs({ "rim", "tex" }) do
      local tex = b[key]
      tex:SetTexture(WHITE)
      if pool.frame.CreateMaskTexture then
        local m = pool.frame:CreateMaskTexture()
        m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        tex:AddMaskTexture(m)
        b[key .. "Mask"] = m
      end
    end
    pool.beads[pool.nb] = b
  end
  b.tex:SetVertexColor(c[1], c[2], c[3], plain and 0.9 or 1)
  b.tex:ClearAllPoints(); b.tex:SetSize(size, size); b.tex:SetPoint("CENTER", pool.frame, anchor, x, y)
  if b.texMask then b.texMask:ClearAllPoints(); b.texMask:SetSize(size, size); b.texMask:SetPoint("CENTER", pool.frame, anchor, x, y) end
  b.tex:Show()
  if plain then
    b.rim:Hide()
  else
    local rs = size * 1.45
    b.rim:SetVertexColor(0, 0, 0, 1)
    b.rim:ClearAllPoints(); b.rim:SetSize(rs, rs); b.rim:SetPoint("CENTER", pool.frame, anchor, x, y)
    if b.rimMask then b.rimMask:ClearAllPoints(); b.rimMask:SetSize(rs, rs); b.rimMask:SetPoint("CENTER", pool.frame, anchor, x, y) end
    b.rim:Show()
  end
end

-- Seg, in the chosen look.
local function Stroke(pool, anchor, x0, y0, x1, y1, c, thick, plain)
  local look = Overlay.Look()
  if look == "solid" then return Seg(pool, anchor, x0, y0, x1, y1, c, thick, plain) end
  local dx, dy = x1 - x0, y1 - y0
  local len = sqrt(dx * dx + dy * dy)
  if not (len > 1e-6) then return end
  if look == "dots" then
    local at
    at, strokePhase = Overlay.BeadPositions(len, thick, strokePhase)
    for _, d in ipairs(at) do Bead(pool, anchor, x0 + dx * d / len, y0 + dy * d / len, thick * 2.2, c, plain) end
    return
  end
  local spans
  spans, strokePhase = Overlay.DashSpans(len, thick, look, strokePhase)
  for _, sp in ipairs(spans) do
    local a, b = sp[1] / len, sp[2] / len
    Seg(pool, anchor, x0 + dx * a, y0 + dy * a, x0 + dx * b, y0 + dy * b, c, thick * DASH_BODY, plain)
  end
end

-- k: the label's scale. On the world map the canvas is zoomed, and a label on it grows with it unless it is scaled by 1 / the zoom (as the dots and
-- the line widths are); the offsets are in the label's own scaled units.
local function Label(pool, anchor, x, y, text, k)
  if pool.ns >= MAX_LABELS then return end
  pool.ns = pool.ns + 1
  local fs = pool.labels[pool.ns]
  if not fs then
    fs = pool.frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetTextColor(1, 1, 1, 1)
    pool.labels[pool.ns] = fs
  end
  k = (k and k > 0) and k or 1
  fs:SetScale(k)
  fs:ClearAllPoints()
  fs:SetPoint("BOTTOMLEFT", pool.frame, anchor, x / k + 3, y / k + 3)
  fs:SetText(text)
  fs:Show()
end

-- Minimap ---------------------------------------------------------------------------------------------------------------------

-- Clips segment (ax, ay)-(bx, by) (pixels from the centre) to the minimap's face; returns the clipped ends or nil.
local function ClipCircle(ax, ay, bx, by, R)
  local dx, dy = bx - ax, by - ay
  local A = dx * dx + dy * dy
  if A < 1e-9 then if ax * ax + ay * ay <= R * R then return ax, ay, bx, by end return nil end
  local B = 2 * (ax * dx + ay * dy)
  local C = ax * ax + ay * ay - R * R
  local disc = B * B - 4 * A * C
  if disc < 0 then return nil end
  local s = sqrt(disc)
  local t0, t1 = (-B - s) / (2 * A), (-B + s) / (2 * A)
  if t1 < 0 or t0 > 1 then return nil end
  t0, t1 = max(t0, 0), min(t1, 1)
  return ax + dx * t0, ay + dy * t0, ax + dx * t1, ay + dy * t1
end
local function ClipBox(ax, ay, bx, by, hw, hh)
  local t0, t1 = 0, 1
  local dx, dy = bx - ax, by - ay
  for _, p in ipairs({ { -dx, ax + hw }, { dx, hw - ax }, { -dy, ay + hh }, { dy, hh - ay } }) do
    local pp, q = p[1], p[2]
    if pp == 0 then if q < 0 then return nil end
    else
      local r = q / pp
      if pp < 0 then if r > t1 then return nil end if r > t0 then t0 = r end
      else if r < t0 then return nil end if r < t1 then t1 = r end end
    end
  end
  return ax + dx * t0, ay + dy * t0, ax + dx * t1, ay + dy * t1
end

Overlay.ClipBox = ClipBox -- exposed for the automatic tests

-- Draw order: later layers lie on top (waypoints over the straight draft, the engine's route over both).
local PRIORITY = { walk = 1, test = 2, route = 3, draft = 4 }
local function Ordered()
  local list = {}
  for name, layer in pairs(layers) do list[#list + 1] = { name, layer } end
  table.sort(list, function(a, b) local pa, pb = PRIORITY[a[1]:match("^(%a+)") or a[1]] or 0, PRIORITY[b[1]:match("^(%a+)") or b[1]] or 0; if pa ~= pb then return pa < pb end return a[1] < b[1] end)
  return list
end

Overlay.GREEN = { 0.25, 0.9, 0.35 } -- rides: flights, boats, trams
Overlay.WATER = { 0.2, 0.55, 1 } -- a stretch of the route through water

local function pointColor(layer, points, i)
  local p = points[i]
  if p.water then return Overlay.WATER end
  if p.kind == "wp" then return KIND.wp end
  if p.kind == "drop" then return KIND.drop end
  if p.kind == "land" then return KIND.land end
  if i == 1 then return KIND.start end
  if i == #points then return KIND.goal end
  return KIND.corner
end

-- The minimap draws its own player arrow beneath every frame added to it, so lines run over it. A copy of the arrow in a frame above the lines
-- keeps the player visible (same texture, same spot, so it reads as the original).
function Overlay.PlayerArrow()
  if not mini.frame then return end
  if not mini.arrow then
    local f = CreateFrame("Frame", nil, Minimap)
    f:SetAllPoints(Minimap)
    f:SetFrameLevel(mini.frame:GetFrameLevel() + 3)
    f:EnableMouse(false)
    local t = f:CreateTexture(nil, "OVERLAY")
    t:SetTexture("Interface\\Minimap\\MinimapArrow")
    t:SetSize(40, 40)
    t:SetPoint("CENTER", f, "CENTER", 0, 0)
    mini.arrow = { frame = f, tex = t }
  end
  local rotating = GetCVar("rotateMinimap") == "1"
  local facing = not rotating and Overlay.Facing() or 0
  mini.arrow.tex:SetRotation(facing)
  mini.arrow.frame:Show()
end

-- The way the player faces, in radians; 0 when the client hides it (a secret value in combat) or does not give it.
function Overlay.Facing() return GN.Facing() or 0 end

local function DrawMini(map, wx, wy)
  Clear(mini)
  Clear(meshMini)
  Overlay.PlayerArrow()
  local okR, radius = pcall(C_Minimap.GetViewRadius)
  if not (okR and type(radius) == "number" and radius > 0) then return end
  local facing = 0
  if GetCVar("rotateMinimap") == "1" then facing = Overlay.Facing() end
  local cf, sf = cos(facing), sin(facing)
  local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
  local hw, hh = mini.frame:GetWidth() / 2, mini.frame:GetHeight() / 2
  local function Raw(x, y) return Overlay.MiniFromOffset(x - wx, y - wy, facing, radius, hw, hh) end
  local function Inside(px, py)
    local u, v = px / hw, py / hh
    if square then return abs(u) <= EDGE and abs(v) <= EDGE end
    return u * u + v * v <= EDGE * EDGE
  end
  local function Clip(ax, ay, bx, by)
    if square then return ClipBox(ax, ay, bx, by, hw * EDGE, hh * EDGE) end
    return ClipCircle(ax, ay, bx, by, hw * EDGE)
  end
  mini.max = Overlay.Look() ~= "solid" and 1500 or nil -- (a dashed line is many short ones)
  -- mesh view first, so paths lie over it
  if Overlay.mesh and meshpool.edges and meshpool.map == map then
    for _, e in ipairs(meshpool.edges) do
      local ax, ay = Raw(e[1], e[2])
      local bx, by = Raw(e[3], e[4])
      local x0, y0, x1, y1 = Clip(ax, ay, bx, by)
      if x0 then Seg(meshMini, "CENTER", x0, y0, x1, y1, e[5], 1, true) end
    end
  end
  for _, item in ipairs(Ordered()) do
    local layer = item[2]
    local pts = layer.points
    if pts and pts[1] and (layer.map == nil or layer.map == map) then
      StrokeStart()
      for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        if not (a.kind == "drop" and b.kind == "land") then
          local ax, ay = Raw(a.x, a.y)
          local bx, by = Raw(b.x, b.y)
          local x0, y0, x1, y1 = Clip(ax, ay, bx, by)
          if x0 then Stroke(mini, "CENTER", x0, y0, x1, y1, a.wet and Overlay.WATER or layer.color, layer.thick, layer.plain) end
        end
      end
      if layer.dots then
        for i = 1, #pts do
          local px, py = Raw(pts[i].x, pts[i].y)
          -- the route's first point is where the player stands: the arrow marks it, a dot there is only clutter
          local underPlayer = i == 1 and px * px + py * py < 18 * 18
          if Inside(px, py) and not underPlayer and (layer.dots ~= "ends" or i == 1 or i == #pts) then
            Dot(mini, "CENTER", px, py, (i == 1 or i == #pts or pts[i].kind == "wp") and Overlay.dotSize + 3 or Overlay.dotSize, pointColor(layer, pts, i), { 1, 1, 1 })
            if Overlay.labels or layer.labels then Label(mini, "CENTER", px, py, pts[i].label or i) end
          end
        end
      end
    end
  end
end

-- World map ---------------------------------------------------------------------------------------------------------------------

-- The frame level the world-map lines sit at: above everything that covers ground (the map's own exploration, fog of war, quest blob,
-- scenario blob and highlight layers, which are pins raised while the map zooms, and OpenMap's stitched art), below the icons. A level
-- only 30 above the canvas let those layers cover the line's left part after a fast zoom out. Set only when it changes: a level change
-- re-levels every child frame.
local AREA_PINS = { "PIN_FRAME_LEVEL_MAP_EXPLORATION", "PIN_FRAME_LEVEL_FOG_OF_WAR", "PIN_FRAME_LEVEL_QUEST_BLOB", "PIN_FRAME_LEVEL_SCENARIO_BLOB", "PIN_FRAME_LEVEL_MAP_HIGHLIGHT" }
local function WorldLevel(wm, canvas)
  local level = canvas:GetFrameLevel() + 500
  local mgr = wm.GetPinFrameLevelsManager and wm:GetPinFrameLevelsManager()
  if mgr and mgr.GetFrameLevelStart and mgr.GetFrameLevelRange then
    for _, kind in ipairs(AREA_PINS) do
      local ok1, start = pcall(mgr.GetFrameLevelStart, mgr, kind)
      local ok2, range = pcall(mgr.GetFrameLevelRange, mgr, kind)
      if ok1 and ok2 and type(start) == "number" and type(range) == "number" and level < start + range then level = start + range end
    end
  end
  if OpenMapAPI and OpenMapAPI.ArtTopLevel then
    local ok, top = pcall(OpenMapAPI.ArtTopLevel)
    if ok and type(top) == "number" and level <= top then level = top + 1 end
  end
  return level
end
local function SetLevel(pool, level)
  if pool.frame:GetFrameLevel() ~= level then pool.frame:SetFrameLevel(level) end -- (compared with the real level: another addon may have re-levelled the frame)
end

-- The part of the world map's canvas the scroll window shows: { xmin, xmax, ymin, ymax } in the units the lines are drawn in (x right, y up, the canvas's
-- top left at 0, 0), or nil when the frames give no numbers.
function Overlay.VisibleBox(wm, canvas)
  local sc = wm and wm.ScrollContainer
  if type(sc) ~= "table" or type(canvas) ~= "table" or not (sc.GetLeft and canvas.GetLeft) then return nil end
  local cs, ss = canvas:GetEffectiveScale(), sc:GetEffectiveScale()
  local cl, ct, sl, sr, st, sb = canvas:GetLeft(), canvas:GetTop(), sc:GetLeft(), sc:GetRight(), sc:GetTop(), sc:GetBottom()
  for _, v in ipairs({ cs, ss, cl, ct, sl, sr, st, sb }) do if type(v) ~= "number" or v ~= v then return nil end end
  if cs <= 0 or ss <= 0 or sr <= sl or st <= sb then return nil end
  local x0, x1 = (sl * ss - cl * cs) / cs, (sr * ss - cl * cs) / cs
  local y1, y0 = (st * ss - ct * cs) / cs, (sb * ss - ct * cs) / cs
  return { x0, x1, y0, y1 }
end

local function DrawWorld(map)
  Clear(world)
  local wm = WorldMapFrame
  if not (wm and wm:IsShown() and wm.GetMapID) then return end
  local mapID = wm:GetMapID()
  local canvas = wm.GetCanvas and wm:GetCanvas()
  if not (mapID and canvas) then return end
  local cw, ch = canvas:GetWidth(), canvas:GetHeight()
  local scale = (wm.GetCanvasScale and wm:GetCanvasScale()) or 1
  if not (cw and ch and cw > 0 and scale and scale > 0) then return end
  SetLevel(world, WorldLevel(wm, canvas))
  -- A point's canvas position, even far outside the map (a flight leg or a long route runs past the shown zone); nil only when it has
  -- no position on this map at all. Segments are clipped to a box instead of being dropped when one end is outside. On OpenMap's stitched
  -- map the view shows far beyond the canvas rectangle (the map's own is only the host map), so the box is 1000 canvas widths each way
  -- (the same as Pathlab's); on the client's map it is the canvas and 20% more.
  local stitched = OpenMapAPI and OpenMapAPI.IsStitched and OpenMapAPI.IsStitched() and true or false
  local over = stitched and 1000 or 0.2
  local hw, hh = cw * (0.5 + over), ch * (0.5 + over)
  local bcx, bcy = cw / 2, -ch / 2 -- the clip box's centre
  local look = Overlay.Look()
  world.max = look ~= "solid" and 1500 or nil
  if look ~= "solid" then
    -- a dashed line is many short ones, so only the part on screen is drawn: the map's scroll window in canvas units, with a margin
    local okV, vb = pcall(Overlay.VisibleBox, wm, canvas)
    if not okV then vb = nil end
    if vb then
      local mx, my = (vb[2] - vb[1]) * 0.1, (vb[4] - vb[3]) * 0.1
      bcx, bcy, hw, hh = (vb[1] + vb[2]) / 2, (vb[3] + vb[4]) / 2, (vb[2] - vb[1]) / 2 + mx, (vb[4] - vb[3]) / 2 + my
    else
      hw, hh = cw * 2, ch * 2
    end
  end
  local dhw, dhh = cw * (0.5 + (stitched and 3 or 0.2)), ch * (0.5 + (stitched and 3 or 0.2)) -- dots and labels: a few canvases around
  local function Project(lm, x, y)
    local u, v = Overlay.CanvasPoint(lm, x, y)
    if not (u and v) or u ~= u or v ~= v or u < -over - 50 or u > over + 51 or v < -over - 50 or v > over + 51 then return nil end
    return u * cw, -v * ch
  end
  local function Inside(x, y) return x >= cw / 2 - dhw and x <= cw / 2 + dhw and y >= -ch / 2 - dhh and y <= -ch / 2 + dhh end
  local px = 1 / scale
  for _, item in ipairs(Ordered()) do
    local layer = item[2]
    local pts = layer.points
    -- a layer is projected with its own map: a trip's far leg lies on another continent than the player, and shows when that continent's map is open
    if pts then
      local lm = layer.map or map
      StrokeStart()
      local prevX, prevY
      for i = 1, #pts do
        local x, y = Project(lm, pts[i].x, pts[i].y)
        if prevX and x and not (pts[i - 1].kind == "drop" and pts[i].kind == "land") then
          local cx0, cy0, cx1, cy1 = ClipBox(prevX - bcx, prevY - bcy, x - bcx, y - bcy, hw, hh)
          if cx0 then Stroke(world, "TOPLEFT", cx0 + bcx, cy0 + bcy, cx1 + bcx, cy1 + bcy, pts[i - 1].wet and Overlay.WATER or layer.color, layer.thick * px * 1.2, layer.plain) end
        end
        if x and Inside(x, y) and layer.dots and (layer.dots ~= "ends" or i == 1 or i == #pts) then
          Dot(world, "TOPLEFT", x, y, ((i == 1 or i == #pts or pts[i].kind == "wp") and 14 or 9) * px, pointColor(layer, pts, i), { 1, 1, 1 })
          if Overlay.labels or layer.labels then Label(world, "TOPLEFT", x, y, pts[i].label or i, px) end
        end
        prevX, prevY = x, y
      end
    end
  end
end

-- Mesh view. Default: the outline of the walkable ground on your layer (edges no other polygon shares), which reads like a floor plan;
-- "tri" draws every polygon edge. Cliff polygons are always drawn in full (red), steep orange, water blue. Other layers only with
-- Overlay.meshAll (grey). Shared edges are found by their quantised end points, so an interior edge cancels out.
Overlay.meshStyle = "outline"
Overlay.meshAll = false
meshpool.ver = 0

-- The polygon edges within R yards of (wx, wy): { x1, y1, x2, y2, colour, n = polygons sharing the edge, always, kind = "cliff" | "water" | "steep" | "other" |
-- "walk" }. An edge only one polygon has is the outline of the walkable ground (a wall, a cliff foot, a shore); `tri` keeps every edge. `own` keeps only the polygons
-- within 3.5 yd of `floorZ`, the layer the player is on; `reach` (a set of global polygon ids, Mesh.Reach) keeps only those polygons instead. `noSeams` leaves out
-- an outline edge that lies on a tile border with walkable ground of another polygon across it at about the same height: the precomputed mesh does not always link
-- the two tiles there, and that is a gap in the data, not a wall. At most 6000 edges.
-- Yields through GN.Slice inside a job.
local function CollectEdges(map, wx, wy, R, floorZ, own, tri, reach, noSeams)
  local recs, list = {}, {}
  local function add(x1, y1, z1, x2, y2, z2, col, always, kind, gid)
    local a1, b1, a2, b2 = floor(x1 * 16 + 0.5), floor(y1 * 16 + 0.5), floor(x2 * 16 + 0.5), floor(y2 * 16 + 0.5)
    if a1 > a2 or (a1 == a2 and b1 > b2) then a1, b1, a2, b2 = a2, b2, a1, b1 end
    local key = a1 .. "," .. b1 .. "," .. a2 .. "," .. b2 .. "," .. floor((z1 + z2) / 6)
    local r = recs[key]
    if r then r.n = r.n + 1; if always then r.always = true end
    elseif #list < 6000 then
      r = { x1, y1, x2, y2, col, n = 1, always = always, kind = kind, gid = gid, z = (z1 + z2) / 2 }
      recs[key] = r
      list[#list + 1] = r
    end
  end
  local r0, c0 = Mesh.TileOf(wx - R, wy - R)
  local r1, c1 = Mesh.TileOf(wx + R, wy + R)
  for r = min(r0, r1), max(r0, r1) do
    for c = min(c0, c1), max(c0, c1) do
      local t = Mesh.Tile(map, r, c)
      if t then
        local b0x, b1x = floor((wx - R - t.xmin) / 16), floor((wx + R - t.xmin) / 16)
        local b0y, b1y = floor((wy - R - t.ymin) / 16), floor((wy + R - t.ymin) / 16)
        local seen = {}
        for bx = b0x, b1x do
          for by = b0y, b1y do
            local bucket = Mesh.Buckets(t)[bx * 64 + by]
            if bucket then
              for _, p in ipairs(bucket) do
                if not seen[p] then
                  seen[p] = true
                  local cx, cy, cz = Mesh.Centre(t, p)
                  local sameLayer = not floorZ or abs(cz - floorZ) <= 3.5
                  GN.Slice()
                  if (cx - wx) ^ 2 + (cy - wy) ^ 2 <= R * R and (reach and reach[Mesh.Gid(t, p)] or (not reach and (sameLayer or not own))) then
                    local cliff = Mesh.Cliff(t, p)
                    local gidp = Mesh.Gid(t, p)
                    local col, kind
                    if cliff then col, kind = { 1, 0.1, 0.1 }, "cliff"
                    elseif Mesh.Water(t, p) then col, kind = { 0.25, 0.55, 1 }, "water"
                    elseif Mesh.Steep(t, p) then col, kind = { 1, 0.6, 0.15 }, "steep"
                    elseif not sameLayer then col, kind = { 0.5, 0.5, 0.55 }, "other"
                    else col, kind = { 0.3, 1, 0.5 }, "walk" end
                    local ps, pi, vx, vy, vz = t.ps, t.pi, t.vx, t.vy, t.vz
                    local a, b = ps[p], ps[p + 1] - 1
                    local j = pi[b]
                    local x1, y1, z1 = vx[j], vy[j], vz[j]
                    for k = a, b do
                      local i = pi[k]
                      local x2, y2, z2 = vx[i], vy[i], vz[i]
                      add(x1, y1, z1, x2, y2, z2, col, cliff, kind, gidp)
                      x1, y1, z1 = x2, y2, z2
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  -- an edge on a tile border: both ends on the same line of the tile grid (the grid lines are multiples of Mesh.T)
  local T = Mesh.T
  local function onGrid(v) return abs(v / T - floor(v / T + 0.5)) * T < 0.05 end
  local function seam(e)
    local alongX = abs(e[1] - e[3]) < 0.05 and onGrid(e[1])
    local alongY = abs(e[2] - e[4]) < 0.05 and onGrid(e[2])
    if not (alongX or alongY) then return false end
    local mx, my = (e[1] + e[3]) / 2, (e[2] + e[4]) / 2
    for _, off in ipairs({ -0.4, 0.4 }) do
      local cands = Mesh.Candidates(map, alongX and mx + off or mx, alongY and my + off or my, nil, 0.1, true)
      for _, cd in ipairs(cands) do
        if cd.gid ~= e.gid and abs(cd.z - e.z) <= 2 and not cd.water then return true end
      end
    end
    return false
  end
  local edges = {}
  for _, e in ipairs(list) do
    if tri or e.n == 1 or e.always then
      if not (noSeams and not tri and e.n == 1 and not e.always and seam(e)) then edges[#edges + 1] = e end
      GN.Slice()
    end
  end
  return edges
end

-- Fills meshpool with the edges around the player for the mesh view.
local function BuildMesh(map, wx, wy, R)
  local floorZ = GN.Floor.state.known and GN.Floor.state.z or nil
  meshpool.edges, meshpool.map = CollectEdges(map, wx, wy, R, floorZ, floorZ and not Overlay.meshAll, Overlay.meshStyle == "tri"), map
  meshpool.ver = meshpool.ver + 1
end

-- The edges of the surface connected to (wx, wy) within R yards, for the screen radar (see CollectEdges and Mesh.Reach): the layer `z` is on when z is given,
-- every layer under the point otherwise, and everything within R when no polygon lies under the point. `reach` is a set Mesh.Reach found already (`false`: no
-- filter); nil finds it here. `tri` keeps every polygon edge instead of the outline. `keepSeams` keeps the outline edges on tile borders that CollectEdges
-- calls seams (the mesh view's rule; the radar leaves them out). Yields through GN.Slice inside a job.
function Overlay.EdgesJob(map, wx, wy, R, tri, z, reach, keepSeams)
  if not (GN.GoodNumber(map) and GN.GoodXY(wx, wy) and GN.GoodNumber(R) and R > 0 and R <= 1000) then return {} end
  if z ~= nil and not GN.GoodNumber(z) then z = nil end
  if type(reach) ~= "table" then reach = reach == false and false or nil end
  if reach == nil then reach = Mesh.Reach(map, wx, wy, z, R) end
  return CollectEdges(map, wx, wy, R, nil, false, tri and true or false, reach or nil, not keepSeams)
end
-- The same, run to completion at once (the tests).
function Overlay.Edges(map, wx, wy, R, tri, z, reach, keepSeams) return GN.RunSync(Overlay.EdgesJob, map, wx, wy, R, tri, z, reach, keepSeams) end

-- Cursor -> world ---------------------------------------------------------------------------------------------------------------
-- The inverse of what is drawn above, so a waypoint placed under the cursor sits where the dot is drawn.

-- Where a world point lies on the world map's canvas (0..1 each way), or nil. Same projection DrawWorld uses.
function Overlay.CanvasPoint(map, x, y)
  local wm = WorldMapFrame
  if not (wm and wm.GetMapID) then return nil end
  if OpenMapAPI and OpenMapAPI.IsStitched and OpenMapAPI.IsStitched() then
    return OpenMapAPI.CanvasFromWorldPos(map, x, y)
  end
  local mapID = wm:GetMapID()
  if not mapID then return nil end
  local ok, _, pos = pcall(C_Map.GetMapPosFromWorldPos, map, CreateVector2D(x, y), mapID)
  if ok and pos then return pos:GetXY() end
end

-- World point under a canvas position (u, v). The projection is a plain scale and shift per continent, so it is fitted around a
-- reference point (the player, else the shown map's centre) from two probes 400 yd away and inverted. Returns map, x, y and the
-- error in canvas units after projecting the answer forward again (a sound answer is under 0.001).
function Overlay.CanvasToWorld(u, v)
  local wm = WorldMapFrame
  local mapID = wm and wm.GetMapID and wm:GetMapID()
  local refs = {}
  local pm, px, py = GN.PlayerWorld()
  if pm then refs[#refs + 1] = { pm, px, py } end
  if mapID then
    local cm, cx, cy = GN.World(mapID, 0.5, 0.5)
    if cm then refs[#refs + 1] = { cm, cx, cy } end
  end
  local S = 400
  for _, r in ipairs(refs) do
    local ref, rx, ry = r[1], r[2], r[3]
    local u0, v0 = Overlay.CanvasPoint(ref, rx, ry)
    local u1, v1 = Overlay.CanvasPoint(ref, rx + S, ry)
    local u2, v2 = Overlay.CanvasPoint(ref, rx, ry + S)
    if u0 and u1 and u2 then
      local a, c = (u1 - u0) / S, (v1 - v0) / S
      local b, d = (u2 - u0) / S, (v2 - v0) / S
      local det = a * d - b * c
      if abs(det) > 1e-18 then
        local du, dv = u - u0, v - v0
        local x, y = rx + (d * du - b * dv) / det, ry + (-c * du + a * dv) / det
        local uu, vv = Overlay.CanvasPoint(ref, x, y)
        if uu then return ref, x, y, sqrt((uu - u) ^ 2 + (vv - v) ^ 2) end
      end
    end
  end
  return nil, "the map gives no projection for any known position"
end

-- Canvas position (0..1) of the cursor on the world map, or nil and a reason.
function Overlay.CanvasCursor()
  local wm = WorldMapFrame
  if not (wm and wm:IsShown()) then return nil, "the world map is not shown" end
  local canvas = wm.GetCanvas and wm:GetCanvas()
  if not canvas then return nil, "the world map has no canvas" end
  local cx, cy = GetCursorPosition()
  local s = canvas:GetEffectiveScale()
  local left, top, cw, ch = canvas:GetLeft(), canvas:GetTop(), canvas:GetWidth(), canvas:GetHeight()
  if not (left and top and cw and ch and cw > 0 and ch > 0 and s and s > 0) then return nil, "the canvas has no size yet" end
  return (cx / s - left) / cw, (top - cy / s) / ch
end

-- World point under the cursor on the world map (stitched or not): map, x, y, error  or  nil, reason.
function Overlay.WorldCursor()
  local u, v = Overlay.CanvasCursor()
  if not u then return nil, v end
  if u < 0 or u > 1 or v < 0 or v > 1 then return nil, "the cursor is outside the map" end
  local map, x, y, err = Overlay.CanvasToWorld(u, v)
  if not map then return nil, x end
  if err and err > 0.003 then return nil, format("the projection does not round-trip (%.4f)", err) end
  return map, x, y, err
end

-- Pure minimap maths, shared by drawing and clicking: world offset from the player -> pixels from the centre, and back.
function Overlay.MiniFromOffset(dx, dy, facing, radius, hw, hh)
  local east, north = GN.Vec(dx, dy)
  local cf, sf = cos(facing), sin(facing)
  return (east * cf + north * sf) / radius * hw, (-east * sf + north * cf) / radius * hh
end
function Overlay.MiniToOffset(px, py, facing, radius, hw, hh)
  local a, b = px / hw * radius, py / hh * radius
  local cf, sf = cos(facing), sin(facing)
  return GN.VecInv(a * cf - b * sf, a * sf + b * cf)
end

-- World point under the cursor on the minimap: map, x, y  or  nil, reason.
function Overlay.MiniCursor()
  if not (Minimap and Minimap:IsVisible()) then return nil, "the minimap is hidden" end
  local map, wx, wy = GN.PlayerWorld()
  if not map then return nil, "no player position" end
  local okR, radius = pcall(C_Minimap.GetViewRadius)
  if not (okR and type(radius) == "number" and radius > 0) then return nil, "no minimap radius" end
  local s = Minimap:GetEffectiveScale()
  local mx, my = Minimap:GetCenter()
  local cx, cy = GetCursorPosition()
  local hw, hh = Minimap:GetWidth() / 2, Minimap:GetHeight() / 2
  if not (mx and s and s > 0 and hw > 0) then return nil, "the minimap has no size yet" end
  local px, py = cx / s - mx, cy / s - my
  local u, v = px / hw, py / hh
  local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
  if (square and (abs(u) > 1 or abs(v) > 1)) or (not square and u * u + v * v > 1) then return nil, "the cursor is outside the minimap" end
  local facing = GetCVar("rotateMinimap") == "1" and Overlay.Facing() or 0
  local dx, dy = Overlay.MiniToOffset(px, py, facing, radius, hw, hh)
  return map, wx + dx, wy + dy
end

-- Pool sizes and state, for /diag.
function Overlay.Stats()
  return { failed = failed and true or false, beads = mini.nb, mini = { mini.nd, mini.nl, mini.ns }, world = { world.nd, world.nl, world.ns },
    miniFrame = mini.frame ~= nil, worldFrame = world.frame ~= nil, meshEdges = meshpool.edges and #meshpool.edges or 0,
    meshMini = meshMini.nl, meshWorld = meshWorld.nl }
end

-- The mesh on the world map (OpenMap included): edges are projected with a fit of the map's own projection (scale and shift) made around
-- the player, and only redrawn when the edges, the map or the canvas change; the lines belong to the canvas, so panning and zooming
-- need no redraw.
local worldKey
function Overlay.DrawWorldMesh(map, wx, wy)
  local wm = WorldMapFrame
  if not (Overlay.mesh and meshpool.edges and meshpool.map == map and wm and wm:IsShown() and wm.GetCanvas and meshWorld.frame) then
    if worldKey then Clear(meshWorld); worldKey = nil end
    return
  end
  local canvas = wm:GetCanvas()
  local cw, ch = canvas:GetWidth(), canvas:GetHeight()
  local stitched = OpenMapAPI and OpenMapAPI.IsStitched and OpenMapAPI.IsStitched() and true or false
  local key = format("%d|%s|%s|%.0f|%.0f", meshpool.ver, tostring(wm:GetMapID()), tostring(stitched), cw, ch)
  SetLevel(meshWorld, WorldLevel(wm, canvas) - 1)
  if key == worldKey then return end
  local S = 400
  local u0, v0 = Overlay.CanvasPoint(map, wx, wy)
  local u1, v1 = Overlay.CanvasPoint(map, wx + S, wy)
  local u2, v2 = Overlay.CanvasPoint(map, wx, wy + S)
  Clear(meshWorld)
  worldKey = key
  if not (u0 and u1 and u2) then return end
  local a, c, b, d = (u1 - u0) / S, (v1 - v0) / S, (u2 - u0) / S, (v2 - v0) / S
  local scale = (wm.GetCanvasScale and wm:GetCanvasScale()) or 1
  local thick = 1.4 / max(scale, 0.01)
  for _, e in ipairs(meshpool.edges) do
    local dx1, dy1, dx2, dy2 = e[1] - wx, e[2] - wy, e[3] - wx, e[4] - wy
    Seg(meshWorld, "TOPLEFT", (u0 + a * dx1 + b * dy1) * cw, -(v0 + c * dx1 + d * dy1) * ch, (u0 + a * dx2 + b * dy2) * cw, -(v0 + c * dx2 + d * dy2) * ch, e[5], thick, true)
  end
end

-- Frames ---------------------------------------------------------------------------------------------------------------------
local elapsed, worldElapsed, worldViewKey, worldDirty, openMapWatched = 0, 0, nil, false, false

local function Active() return next(layers) ~= nil or Overlay.mesh ~= nil end

local meshAcc = 0
local function Draw(dt)
  local map, wx, wy = GN.PlayerWorld()
  if not map then Clear(mini); Clear(world); return end
  if not GN.FrameInfo then return end
  if select(2, GN.FrameInfo()) == false then
    local pm = C_Map.GetBestMapForUnit("player")
    if pm then GN.CalibrateOn(pm, map, wx, wy) end
  end
  if Overlay.mesh then
    meshAcc = meshAcc + dt
    local wmShown = WorldMapFrame and WorldMapFrame:IsShown()
    local R = wmShown and max(Overlay.mesh, 140) or Overlay.mesh
    local fz = GN.Floor.state.known and floor(GN.Floor.state.z or 0) or "?"
    local key = format("%s|%d|%d|%d|%s|%s|%s", tostring(map), floor(wx / 5), floor(wy / 5), R, tostring(fz), Overlay.meshStyle, tostring(Overlay.meshAll))
    if (key ~= meshpool.key and meshAcc > 0.15) or not meshpool.edges or meshAcc > 3 then
      meshAcc = 0
      meshpool.key = key
      GN.RunSync(BuildMesh, map, wx, wy, R)
    end
  else
    meshpool.edges = nil
  end
  DrawMini(map, wx, wy)
  worldElapsed = worldElapsed + dt
  -- the lines are children of the map canvas, so they scale with it while zooming; their widths and dots are set for one scale, so a
  -- redraw every 0.1 s left them pulsing thick and thin through a zoom. While the view changes, redraw every frame.
  local wmv = WorldMapFrame
  local viewKey
  if wmv and wmv:IsShown() and wmv.GetCanvasScale then
    local cv = wmv.GetCanvas and wmv:GetCanvas()
    local cl, ct = cv and cv.GetLeft and cv:GetLeft(), cv and cv.GetTop and cv:GetTop()
    viewKey = format("%.4f|%.1f|%.1f|%s|%d|%d", wmv:GetCanvasScale() or 1, cv and cv:GetWidth() or 0, cv and cv:GetHeight() or 0, tostring(wmv.GetMapID and wmv:GetMapID()),
      type(cl) == "number" and floor(cl * 2) or 0, type(ct) == "number" and floor(ct * 2) or 0) -- (a pan moves the canvas under the dashes' visible window)
  end
  local viewMoved = viewKey ~= worldViewKey or worldDirty or Overlay.dirty
  worldViewKey, worldDirty, Overlay.dirty = viewKey, false, nil
  if OpenMapAPI and OpenMapAPI.RegisterCallback and not openMapWatched then
    -- OpenMap moves and re-hosts its stitched view without changing the canvas's scale or size: it says so, and the line is redrawn at once
    openMapWatched = true
    local mark = function() worldDirty = true end
    pcall(OpenMapAPI.RegisterCallback, Overlay, "OpenMap_ViewChanged", mark)
    pcall(OpenMapAPI.RegisterCallback, Overlay, "OpenMap_StitchedChanged", mark)
  end
  if worldElapsed > 0.1 or viewMoved then
    worldElapsed = 0
    DrawWorld(map)
    Overlay.DrawWorldMesh(map, wx, wy)
  end
end

function Overlay.Refresh()
  if not CreateFrame or not Minimap then return end
  if not mini.frame then
    mini.frame = CreateFrame("Frame", nil, Minimap)
    mini.frame:SetAllPoints(Minimap)
    mini.frame:SetFrameLevel(Minimap:GetFrameLevel() + 8)
    mini.frame:EnableMouse(false)
    meshMini.frame = CreateFrame("Frame", nil, Minimap)
    meshMini.frame:SetAllPoints(Minimap)
    meshMini.frame:SetFrameLevel(Minimap:GetFrameLevel() + 6)
    meshMini.frame:EnableMouse(false)
    mini.frame:SetScript("OnUpdate", GN.Timed("overlay", function(_, dt)
      elapsed = elapsed + dt
      if elapsed < 0.033 then return end
      local step = elapsed
      elapsed = 0
      if failed or not Active() or select(2, GN.Restricted()) == "instance" then Clear(mini); Clear(world); Clear(meshMini); Clear(meshWorld); return end
      local ok, err = pcall(Draw, step)
      if not ok then note("ERROR", "draw", tostring(err)); failed = true; Clear(mini); Clear(world); Clear(meshMini); Clear(meshWorld); GN.Print("overlay stopped: %s (/gn overlay to retry)", tostring(err)) end
    end))
  end
  if not world.frame and WorldMapFrame and WorldMapFrame.GetCanvas then
    local canvas = WorldMapFrame:GetCanvas()
    if canvas then
      world.frame = CreateFrame("Frame", nil, canvas)
      world.frame:SetAllPoints(canvas)
      world.frame:EnableMouse(false)
      meshWorld.frame = CreateFrame("Frame", nil, canvas)
      meshWorld.frame:SetAllPoints(canvas)
      meshWorld.frame:EnableMouse(false)
    end
  end
  GN.Floor.want = Active() or (GN.Radar ~= nil and GN.Radar.On())
  mini.frame:SetShown(Active())
  if mini.arrow then mini.arrow.frame:SetShown(Active()) end
  if meshMini.frame then meshMini.frame:SetShown(Active()) end
  if world.frame then world.frame:SetShown(Active()) end
  if meshWorld.frame then meshWorld.frame:SetShown(Active()) end
  if not Active() then Clear(mini); Clear(world); Clear(meshMini); Clear(meshWorld) end
end

function Overlay.Retry() failed = false; Overlay.Refresh() end

GN.On("PLAYER_LOGIN", function() Overlay.Refresh() end)
GN.On("PLAYER_ENTERING_WORLD", function() Overlay.Refresh() end)
