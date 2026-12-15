-- Grand Navigator test mode: build a path by placing waypoints, route through them, audit it, see every point on the maps.
--
-- With test mode on, Ctrl+Shift+Left-click places a waypoint:
--   * on the minimap and on the world map (also OpenMap's stitched map): the point under the cursor, found by inverting exactly what
--     the overlay draws, so the dot appears under the cursor;
--   * in the 3D world: the client has no call that turns a cursor position into a terrain position, so the waypoint goes where you
--     stand (or where the mouseover unit stands, when the client reports a position for it).
-- A waypoint is snapped onto the mesh. Where several layers stack at that spot (bridge over road, floors of a building) the layer
-- nearest the previous waypoint (or your floor) is taken; clicking the same spot again steps to the next layer.
-- The waypoints are drawn as blue numbered dots joined by thin straight lines (what a naive router would walk). The engine's route
-- between each pair is drawn over them in green, audited and written to the saved log, so a test path can be checked offline.

local GN = GrandNavigator
local Test, Overlay, Mesh, Floor, Audit = {}, GN.Overlay, GN.Mesh, GN.Floor, GN.Audit
GN.Test = Test
local sqrt, floor, abs, huge = math.sqrt, math.floor, math.abs, math.huge

Test.on = false
Test.wps = {}     -- { map, x, y, z, layer, layers, src, kind = "wp", label }
Test.opts = { cliffs = false, drops = true, noWater = false }
Test.stats = { mini = 0, world = 0, world3d = 0, accepted = 0, rejected = 0, ignored = 0 }
Test.hooks = { mini = false, world = false, world3d = false, globalEvent = false }
Test.last = nil   -- last combined route { points, length, length3d, segs }

local SNAP = 2.5      -- yards a click may miss the mesh by and still be snapped onto it
local CYCLE = 2.5     -- a second click this close to the last waypoint steps its layer
local ISLAND = 100    -- polygons: a layer whose connected mesh is smaller than this is an isolated patch
local DRAG = 8        -- pixels the cursor may travel between press and release for it to count as a click

local P = function(...) GN.Print(...) end
local function dbg(tag, fmt, ...)
  if GN.Debug and GN.Debug.on then GN.Debug.Add(tag, select("#", ...) > 0 and format(fmt, ...) or fmt) end
end
local function r1(v) return floor(v * 10 + 0.5) / 10 end

-- Saved state --------------------------------------------------------------------------------------------------------------------
local function saveState()
  local db = GN.DB()
  local pts = {}
  for i, w in ipairs(Test.wps) do pts[i] = { x = w.x, y = w.y, z = w.z, layer = w.layer, layers = w.layers, src = w.src, size = w.size } end
  db.opts.draft = { map = Test.wps[1] and Test.wps[1].map, points = pts }
  db.opts.test = { on = Test.on, cliffs = Test.opts.cliffs, drops = Test.opts.drops, noWater = Test.opts.noWater, dropsOn = true }
end

local function label(w, i)
  if (w.layers or 1) > 1 then return format("%d L%d/%d", i, w.layer or 1, w.layers) end
  return tostring(i)
end

local function fromSaved(map, p, i)
  local w = { map = map, x = p.x, y = p.y, cx = p.x, cy = p.y, z = p.z or 0, layer = p.layer or 1, layers = p.layers or 1, src = p.src or "saved", kind = "wp", size = p.size }
  w.label = label(w, i)
  return w
end

-- Display ------------------------------------------------------------------------------------------------------------------------
local routeLayers = {}
local function clearRoute()
  for _, name in ipairs(routeLayers) do Overlay.Clear(name) end
  routeLayers = {}
end

function Test.Draw()
  local wps = Test.wps
  for i, w in ipairs(wps) do w.label = label(w, i) end
  if #wps > 0 then Overlay.Set("draft", wps, { map = wps[1].map, thick = 2, labels = true }) else Overlay.Clear("draft") end
end

-- Routing through the waypoints --------------------------------------------------------------------------------------------------
local gen = 0
local cache, cacheN = {}, 0

local function segKey(a, b)
  local o = Test.opts
  return format("%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f|%s%s%s", tostring(a.map), a.x, a.y, a.z, b.x, b.y, b.z, o.cliffs and "c" or "-", o.drops and "d" or "-", o.noWater and "w" or "-")
end

local function compact(res)
  local rec = { ok = res.ok, reason = res.reason, ms = res.ms and floor(res.ms * 10) / 10, expansions = res.expansions }
  if res.ok then
    rec.length, rec.length3d = r1(res.length), r1(res.length3d)
    local pts = {}
    for i, p in ipairs(res.points) do pts[i] = { r1(p.x), r1(p.y), r1(p.z), p.kind } end
    rec.points = pts
    rec.snapFrom, rec.snapTo = r1(res.snapFrom or 0), r1(res.snapTo or 0)
    if res.audit then
      local a = res.audit
      rec.audit = { samples = a.samples, off = a.off, offPct = floor(a.offPct * 10) / 10, longestOff = a.longestOff, cornerGap = r1(a.cornerGap), first = a.first }
    end
  end
  return rec
end

function Test.Log(why)
  local wps = Test.wps
  if #wps < 1 then return end
  local ws = {}
  for i, w in ipairs(wps) do ws[i] = { r1(w.x), r1(w.y), r1(w.z), w.layer, w.layers, w.src } end
  local segs = {}
  local last = Test.last
  if last then for i, s in ipairs(last.segs) do segs[i] = compact(s) end end
  GN.Log("testpath", { why = why, map = wps[1].map, waypoints = ws, opts = { cliffs = Test.opts.cliffs, drops = Test.opts.drops, noWater = Test.opts.noWater },
    segments = segs, length = last and r1(last.length) or nil, length3d = last and r1(last.length3d) or nil })
end

function Test.Recompute()
  gen = gen + 1
  local my = gen
  local snap = {}
  for i, w in ipairs(Test.wps) do snap[i] = w end
  if #snap < 2 then
    clearRoute()
    Test.last = nil
    return
  end
  GN.Run(function()
    local segs = {}
    local bad = 0
    for i = 1, #snap - 1 do
      if my ~= gen then return end
      local a, b = snap[i], snap[i + 1]
      local key = segKey(a, b)
      local res = cache[key]
      if not res then
        local o = { cliffs = Test.opts.cliffs or nil, noWater = Test.opts.noWater or nil }
        if not Test.opts.drops then o.drops = false end
        res = GN.Search.Find(a.map, { x = a.x, y = a.y, z = a.z }, { x = b.x, y = b.y, z = b.z }, o)
        if res.ok then res.audit = Audit.Path(a.map, res.points, 1) end
        if cacheN > 60 then cache, cacheN = {}, 0 end
        cache[key] = res
        cacheN = cacheN + 1
      end
      segs[i] = res
      if not res.ok then bad = bad + 1 end
    end
    if my ~= gen then return end
    clearRoute()
    local total, total3d, offAll, nAll = 0, 0, 0, 0
    local all = {}
    for i, res in ipairs(segs) do
      if res.ok then
        local name = "test:" .. i
        Overlay.Set(name, res.points, { map = snap[1].map, color = { 0.4, 1, 0.5 } })
        routeLayers[#routeLayers + 1] = name
        total, total3d = total + res.length, total3d + res.length3d
        for j, p in ipairs(res.points) do if not (i > 1 and j == 1) then all[#all + 1] = p end end
        if res.audit then offAll, nAll = offAll + res.audit.off, nAll + res.audit.samples end
      end
    end
    Test.last = { points = all, length = total, length3d = total3d, segs = segs, map = snap[1].map }
    GN.lastRoute = Test.last
    local parts = {}
    for i, res in ipairs(segs) do
      if res.ok then
        parts[#parts + 1] = format("%d>%d %.0f yd%s", i, i + 1, res.length, res.audit and res.audit.off > 0 and format(" (%d off)", res.audit.off) or "")
      else
        local why = ""
        if res.reason == "unreachable" then
          local a, b = snap[i], snap[i + 1]
          if a.size and a.size < ISLAND then why = format("; waypoint %d sits on an isolated patch (%d polygons): click it again for another layer", i, a.size)
          elseif b.size and b.size < ISLAND then why = format("; waypoint %d sits on an isolated patch (%d polygons): click it again for another layer", i + 1, b.size)
          elseif not Test.opts.cliffs then why = "; the mesh may only join them through cliff polygons: try the Cliffs button" end
        end
        parts[#parts + 1] = format("%d>%d NO ROUTE (%s%s)", i, i + 1, tostring(res.reason), why)
      end
    end
    P("path: %d waypoints, %.0f yd routed, audit %d/%d off the mesh%s", #snap, total, offAll, nAll, bad > 0 and format(", %d segment(s) failed", bad) or "")
    P("  %s", table.concat(parts, "   "))
    dbg("path", "%d wps %.0f yd audit %d/%d bad %d", #snap, total, offAll, nAll, bad)
    -- one saved record once the path has been left alone for 2 s
    local ct = GN.Global("C_Timer")
    if ct and ct.After then
      ct.After(2, function() if my == gen then Test.Log("auto") end end)
    else
      Test.Log("auto")
    end
  end, function(ok, err)
    if not ok then P("path error: %s", tostring(err)) end
  end)
end

function Test.Refresh()
  Test.Draw()
  Test.Recompute()
  saveState()
end

-- Placing waypoints ------------------------------------------------------------------------------------------------------------
local function refZ(src)
  if src == "here" and Floor.state.known and Floor.state.z then return Floor.state.z end
  local last = Test.wps[#Test.wps]
  if last then return last.z end
  if Floor.state.known and Floor.state.z then return Floor.state.z end
  return nil
end

-- How many polygons are connected to gid by walkable links (counted up to limit): tells the big walkable mesh from an isolated patch
-- (a sewer floor, a roof, a pocket a fall cannot leave), which no route can start from.
local function component(map, gid, limit)
  local seen = { [gid] = true }
  local q, head = { gid }, 1
  while head <= #q and #q < limit do
    local g = q[head]
    head = head + 1
    local t, p = Mesh.Of(map, g)
    if t then
      for k = t.ls[p], t.ls[p + 1] - 1 do
        local w = t.nb[k]
        if not seen[w] then seen[w] = true; q[#q + 1] = w end
      end
    end
    if head % 64 == 0 then GN.Slice() end
  end
  return #q
end

-- Places a waypoint at (x, y) on map. src: "mini" | "world" | "world3d" | "here" | "cmd".
function Test.Place(map, x, y, src, mode)
  GN.Run(function()
    if not Mesh.Has(map) then
      Test.stats.rejected = Test.stats.rejected + 1
      return P("no mesh data for map %s: nothing to place a waypoint on", tostring(map))
    end
    if Test.wps[1] and Test.wps[1].map ~= map then
      Test.stats.rejected = Test.stats.rejected + 1
      return P("this path is on map %s; clear it (/gn draw clear) before placing points on map %s", tostring(Test.wps[1].map), tostring(map))
    end
    if src == "here" then Floor.Update(map, x, y) end
    local cands = Mesh.Candidates(map, x, y, nil, SNAP)
    if #cands == 0 then
      Test.stats.rejected = Test.stats.rejected + 1
      dbg("click", "%s %.1f,%.1f rejected: no mesh within %.1f yd", src, x, y, SNAP)
      return P("no walkable mesh within %.1f yd of %.1f, %.1f: not placed (is that spot covered by the data? /gn mesh shows it)", SNAP, x, y)
    end
    local layers = Mesh.Layers(cands)
    for _, l in ipairs(layers) do
      local nearest = l.cands[1]
      for _, c in ipairs(l.cands) do if c.d < nearest.d then nearest = c end end
      l.size = component(map, nearest.gid, 600)
    end
    local idx
    local routes = {}   -- per layer: length of the engine's route from the previous waypoint, or false
    local lastW = Test.wps[#Test.wps]
    local at = mode == "a" and 1 or ((mode == "b" and #Test.wps >= 2) and #Test.wps or #Test.wps + 1)
    local prev = Test.wps[at - 1]
    if not mode and lastW and lastW.cx and #layers > 1 and (lastW.layers or 1) > 1 and sqrt((lastW.cx - x) ^ 2 + (lastW.cy - y) ^ 2) < CYCLE then
      idx = lastW.layer % #layers + 1
      Test.wps[#Test.wps] = nil
      at = #Test.wps + 1
      prev = Test.wps[at - 1]
    elseif #layers > 1 and src == "here" and Floor.state.known and Floor.state.z then
      -- you are standing here: your floor decides
      local best = huge
      for i, l in ipairs(layers) do local d = abs(l.z - Floor.state.z); if d < best then best, idx = d, i end end
    elseif #layers > 1 and prev then
      -- the layer the previous waypoint can walk to: the cheapest route wins; layers it cannot reach are named in the message
      local o = { limit = 40000, cliffs = Test.opts.cliffs or nil, noWater = Test.opts.noWater or nil }
      if not Test.opts.drops then o.drops = false end
      local bestLen = huge
      for i, l in ipairs(layers) do
        local cand = l.cands[1]
        for _, c in ipairs(l.cands) do if c.d < cand.d then cand = c end end
        local res = GN.Search.Find(map, { x = prev.x, y = prev.y, z = prev.z }, { x = cand.x, y = cand.y, z = cand.z }, o)
        routes[i] = res.ok and res.length or false
        if res.ok and res.length < bestLen then bestLen, idx = res.length, i end
      end
    end
    if not idx then
      -- no previous waypoint (or no layer is reachable from it): layers on the large walkable mesh first; among those the one nearest
      -- the reference height, or with none the largest and then the highest (street level over sewer)
      local z = refZ(src)
      local pool = {}
      for i, l in ipairs(layers) do if l.size >= ISLAND then pool[#pool + 1] = i end end
      if #pool == 0 then for i = 1, #layers do pool[i] = i end end
      idx = pool[1]
      if z then
        local best = huge
        for _, i in ipairs(pool) do local d = abs(layers[i].z - z); if d < best then best, idx = d, i end end
      else
        local bs = -1
        for _, i in ipairs(pool) do
          if layers[i].size > bs or (layers[i].size == bs and layers[i].z > layers[idx].z) then bs, idx = layers[i].size, i end
        end
      end
    end
    local layer = layers[idx]
    local best = layer.cands[1]
    for _, c in ipairs(layer.cands) do if c.d < best.d then best = c end end
    local w = { map = map, x = best.x, y = best.y, z = best.z, layer = idx, layers = #layers, src = src, kind = "wp", cx = x, cy = y, size = layer.size }
    Test.wps[at] = w
    Test.stats.accepted = Test.stats.accepted + 1
    Test.Refresh()
    local moved = best.d > 0.5 and format(", snapped %.1f yd onto the mesh", best.d) or ""
    if layer.size < ISLAND then moved = moved .. format(", ISOLATED patch of %d polygons: no route can start or end here", layer.size) end
    if #layers > 1 then
      local sizes = {}
      for i, l in ipairs(layers) do
        local r = routes[i]
        sizes[i] = format("L%d z %.0f%s%s", i, l.z, l.size < ISLAND and " (isolated)" or "", r == false and ", no route from waypoint " .. (at - 1) or (r and format(", %.0f yd from waypoint %d", r, at - 1) or ""))
      end
      P("waypoint %d: %.1f, %.1f z %.1f  layer %d of %d%s (%s; click the same spot again for the next layer)", at, w.x, w.y, w.z, idx, #layers, moved, table.concat(sizes, ", "))
    else
      P("waypoint %d: %.1f, %.1f z %.1f%s", at, w.x, w.y, w.z, moved)
    end
    dbg("wp", "%d %s click %.1f,%.1f -> %.1f,%.1f z %.1f layer %d/%d d %.2f component %d", at, src, x, y, w.x, w.y, w.z, idx, #layers, best.d, layer.size)
  end, function(ok, err) if not ok then P("waypoint error: %s", tostring(err)) end end)
end

-- Waypoint where the player stands.
function Test.Here()
  local map, x, y = GN.PlayerWorld()
  if not map then return P("no position from the map API") end
  Test.Place(map, x, y, "here")
end

-- Set waypoint 1 ("a") or the last waypoint ("b") to the player's spot, or to given coordinates.
function Test.SetEnd(which, x, y)
  local map, px, py = GN.PlayerWorld()
  map = map or (Test.wps[1] and Test.wps[1].map)
  if not map then return P("no position") end
  local src = "cmd"
  if not x then x, y, src = px, py, "here" end
  if not x then return P("no position") end
  Test.Place(map, x, y, src, which)
end

function Test.Undo()
  Test.wps[#Test.wps] = nil
  Test.Refresh()
  P("%d waypoints", #Test.wps)
end

function Test.Clear(quiet)
  Test.wps = {}
  clearRoute()
  Test.last = nil
  Overlay.Clear("draft")
  gen = gen + 1
  saveState()
  if not quiet then P("path cleared") end
end

function Test.SetOpt(name, value)
  Test.opts[name] = value
  P("%s %s%s", name == "noWater" and "avoid water" or name, tostring(value), #Test.wps >= 2 and ": re-routing" or "")
  saveState()
  if #Test.wps >= 2 then Test.Recompute() end
end

-- Straight-line audit of the waypoints (what a router that joins the dots would walk), plus the routed segments' audits.
function Test.Check()
  local wps = Test.wps
  if #wps < 2 then return P("place at least two waypoints") end
  GN.Run(function()
    local a = Audit.Path(wps[1].map, wps, 1)
    P("straight lines between waypoints: %s", Audit.Summary(a))
    for _, s in ipairs(a.segments) do
      if s.off > 0 then P("  waypoints %d>%d: %d of %d samples off the mesh", s.i, s.i + 1, s.off, s.n) end
    end
    if Test.last then
      for i, res in ipairs(Test.last.segs) do
        P("  engine route %d>%d: %s", i, i + 1, res.ok and format("%.0f yd, %d points, %s", res.length, #res.points, res.audit and Audit.Summary(res.audit) or "no audit") or ("no route: " .. tostring(res.reason)))
      end
    end
    GN.Log("draft", { map = wps[1].map, points = (function() local t = {} for i, w in ipairs(wps) do t[i] = { x = r1(w.x), y = r1(w.y), z = r1(w.z) } end return t end)(),
      audit = { samples = a.samples, off = a.off, offPct = r1(a.offPct), longestOff = a.longestOff, cornerGap = r1(a.cornerGap), first = a.first } })
    Test.Log("check")
  end, function(ok, err) if not ok then P("check error: %s", tostring(err)) end end)
end

function Test.Save(name)
  if not name or name == "" then return P("give it a name") end
  local db = GN.DB()
  local pts = {}
  for i, w in ipairs(Test.wps) do pts[i] = { x = w.x, y = w.y, z = w.z, layer = w.layer, layers = w.layers, src = w.src } end
  db.paths[name] = { map = Test.wps[1] and Test.wps[1].map, points = pts }
  P("saved '%s' (%d waypoints)", name, #pts)
end

function Test.Names()
  local out = {}
  for k in pairs(GN.DB().paths) do out[#out + 1] = k end
  table.sort(out)
  return out
end

function Test.Load(name)
  local rec = GN.DB().paths[name]
  if not rec then return P("no saved path '%s' (/gn draw list)", tostring(name)) end
  Test.wps = {}
  for i, p in ipairs(rec.points) do Test.wps[i] = fromSaved(rec.map or 0, p, i) end
  Test.Refresh()
  P("loaded '%s' (%d waypoints)", name, #Test.wps)
end

-- Click capture ------------------------------------------------------------------------------------------------------------------
local lastClick, downAt = 0, nil

local function mouseoverWorld()
  if not (UnitExists and UnitExists("mouseover") and UnitPosition) then return nil end
  local pa, pb = UnitPosition("player")
  local ma, mb = UnitPosition("mouseover")
  local map, wx, wy = GN.PlayerWorld()
  if not (map and type(pa) == "number" and type(pb) == "number" and type(ma) == "number" and type(mb) == "number") then return nil end
  -- UnitPosition's axis order is checked against the map-derived position (they have disagreed before)
  local same = abs(pa - wx) + abs(pb - wy)
  local swapped = abs(pb - wx) + abs(pa - wy)
  if same > 60 and swapped > 60 then return nil end
  if same <= swapped then return map, wx + (ma - pa), wy + (mb - pb) end
  return map, wx + (mb - pb), wy + (ma - pa)
end

function Test.OnClick(surface, button)
  if button ~= "LeftButton" or not (IsControlKeyDown() and IsShiftKeyDown()) or IsAltKeyDown() then return end
  local now = GetTime()
  if now - lastClick < 0.25 then return end
  lastClick = now
  if downAt then
    local cx, cy = GetCursorPosition()
    if abs(cx - downAt[1]) + abs(cy - downAt[2]) > DRAG * (UIParent and UIParent:GetEffectiveScale() or 1) then
      Test.stats.ignored = Test.stats.ignored + 1
      return dbg("click", "%s ignored: dragged", surface)
    end
  end
  Test.stats[surface] = (Test.stats[surface] or 0) + 1
  if surface == "world3d" then return P("route: click the minimap or a map to choose a destination (the 3D view cannot aim)") end
  local map, x, y
  if surface == "mini" then
    map, x, y = Overlay.MiniCursor()
  elseif surface == "world" then
    map, x, y = Overlay.WorldCursor()
  else
    map, x, y = mouseoverWorld()
    if not map then map, x, y = GN.PlayerWorld() end
    if not map then x = "no player position" end
  end
  if not map then
    Test.stats.rejected = Test.stats.rejected + 1
    dbg("click", "%s no point: %s", surface, tostring(x))
    return P("click not used: %s", tostring(x))
  end
  dbg("click", "%s -> map %s %.1f, %.1f", surface, tostring(map), x, y)
  GN.Log("click", { surface = surface, map = map, x = floor(x), y = floor(y), uiMap = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID() or nil, zone = GN.Zone(map, x, y) })
  -- every Ctrl+Shift+click starts a new route from where you stand (the 3D view cannot aim, so only the maps set a destination)
  if surface == "world3d" then return P("route: click the minimap or a map to choose a destination (the 3D view cannot aim)") end
  return GN.Nav.GoTo(map, x, y, nil, "click")
end

local function focusIsWorld()
  local f
  if GetMouseFoci then local t = GetMouseFoci(); f = t and t[1] elseif GetMouseFocus then f = GetMouseFocus() end
  return f ~= nil and f == WorldFrame
end

local function surfaceUnderMouse()
  local wm = WorldMapFrame
  if wm and wm:IsShown() and wm.ScrollContainer and wm.ScrollContainer:IsMouseOver() then return "world" end
  if Minimap and Minimap:IsVisible() and Minimap:IsMouseOver() then return "mini" end
  if focusIsWorld() then return "world3d" end
end

function Test.InstallHooks()
  local h = Test.hooks
  if not h.mini and type(Minimap) == "table" and Minimap.HookScript then
    h.mini = pcall(Minimap.HookScript, Minimap, "OnMouseUp", function(_, b) Test.OnClick("mini", b) end)
    pcall(Minimap.HookScript, Minimap, "OnMouseDown", function() downAt = { GetCursorPosition() } end)
  end
  local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
  if not h.world and type(sc) == "table" and sc.HookScript then
    h.world = pcall(sc.HookScript, sc, "OnMouseUp", function(_, b) Test.OnClick("world", b) end)
    pcall(sc.HookScript, sc, "OnMouseDown", function() downAt = { GetCursorPosition() } end)
  end
  if not h.world3d and type(WorldFrame) == "table" and WorldFrame.HookScript then
    h.world3d = pcall(WorldFrame.HookScript, WorldFrame, "OnMouseUp", function(_, b) Test.OnClick("world3d", b) end)
    pcall(WorldFrame.HookScript, WorldFrame, "OnMouseDown", function() downAt = { GetCursorPosition() } end)
  end
  if not Test.frame and CreateFrame then
    Test.frame = CreateFrame("Frame")
    h.globalEvent = pcall(Test.frame.RegisterEvent, Test.frame, "GLOBAL_MOUSE_UP") and true or false
    pcall(Test.frame.RegisterEvent, Test.frame, "GLOBAL_MOUSE_DOWN")
    Test.frame:SetScript("OnEvent", function(_, event, button)
      if event == "GLOBAL_MOUSE_DOWN" then downAt = { GetCursorPosition() } return end
      local surface = surfaceUnderMouse()
      if surface then Test.OnClick(surface, button) end
    end)
  end
end

-- Mode ---------------------------------------------------------------------------------------------------------------------------
function Test.Toggle(on)
  if on == nil then on = not Test.on end
  Test.on = on and true or false
  Test.InstallHooks()
  saveState()
  if Test.on then
    P("test mode ON: Ctrl+Shift+Left-click the minimap, the world map or OpenMap to place a waypoint; in the 3D world it places one where you stand")
    local h = Test.hooks
    if not (h.mini or h.world or h.globalEvent) then P("warning: no click hook could be installed (/diag shows which)") end
  else
    P("test mode off (waypoints stay; /gn draw clear removes them)")
  end
  if GN.Bar and GN.Bar.Update then GN.Bar.Update() end
end

-- Reads the saved route options. Falls were switched off in the saved options of anyone who had tried the Drops button while testing, and stayed off for
-- every route (the pit jump, the precomputed drops): the switch is turned on once, by the `dropsOn` mark, and kept as the player sets it after that.
function Test.LoadOpts()
  local db = GN.DB()
  local o = db.opts.test
  if o then
    if not o.dropsOn then o.dropsOn = true; o.drops = true end
    Test.opts.cliffs, Test.opts.drops, Test.opts.noWater = o.cliffs and true or false, o.drops ~= false, o.noWater and true or false
  end
end
GN.On("PLAYER_LOGIN", function()
  Test.LoadOpts()
  Test.InstallHooks()
  -- test mode and the waypoint path are no longer restored at login; clicks always start a new route
end)
GN.On("PLAYER_ENTERING_WORLD", function() Test.InstallHooks() end)
