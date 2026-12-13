-- Grand Navigator debug tools, all in one place:
--   /debug   starts recording (everything GN prints, every audit record, your position and floor once a second, clicks, events,
--            Lua errors that mention GrandNavigator, and a walk recording); /debug again stops and opens the log in a copy window.
--   /diag    runs every check that can be run from here (client API, data, position source, projection maths, click hooks, the
--            five built-in test routes, a route from where you stand) and opens the report.
-- Both also save their text to GrandNavigatorDB.debug / .diag so the files can be read offline after /reload.

local GN = GrandNavigator
local Debug, Floor, Mesh, Overlay = {}, GN.Floor, GN.Mesh, GN.Overlay
GN.Debug = Debug
local floor, abs, sqrt, max = math.floor, math.abs, math.sqrt, math.max

local P = function(...) GN.Print(...) end
-- Lua memory of Grand Navigator's own addons (the main one and its data packs), in MB: collectgarbage("count") is every addon together
function GN.AddonMemory()
  local upd = UpdateAddOnMemoryUsage or (C_AddOns and C_AddOns.UpdateAddOnMemoryUsage)
  local get = GetAddOnMemoryUsage or (C_AddOns and C_AddOns.GetAddOnMemoryUsage)
  local num = GetNumAddOns or (C_AddOns and C_AddOns.GetNumAddOns)
  local info = GetAddOnInfo or (C_AddOns and C_AddOns.GetAddOnInfo)
  if not (upd and get and num and info) then return nil end
  pcall(upd)
  local kb, list = 0, {}
  for i = 1, num() do
    local name = info(i)
    if type(name) == "table" then name = name.name end
    if type(name) == "string" and name:sub(1, 13) == "GrandNavigato" then
      local k = get(i) or 0
      kb = kb + k
      list[#list + 1] = { name, k / 1024 }
    end
  end
  table.sort(list, function(a, b) return a[2] > b[2] end)
  return kb / 1024, list -- the second value: { name, MB } per Grand Navigator addon, largest first
end

local function r1(v) return floor(v * 10 + 0.5) / 10 end

-- The five routes of the offline comparison: { name, from, to, raw navmesh length, expected length with the cliff filter }.
GN.SUITE = {
  { "Stormwind -> Goldshire", { -8855, 644 }, { -9464, 62 }, 886, 897 },
  { "Duskwood ore (hill)", { -10960, -192 }, { -10935, -128 }, 85, 97 },
  { "Duskwood ore 2", { -10959, -188 }, { -10942, -122 }, 83, 104 },
  { "Log case 4", { -10314, 531 }, { -10323, 488 }, 44, 44 },
  { "Stormwind goal floor", { -8686, 872 }, { -8807, 812 }, 138, 202 },
}

-- Walk recorder ---------------------------------------------------------------------------------------------------------------
local Rec = {}
GN.Rec = Rec
local rec, recAcc = nil, 0

function Rec.Active() return rec ~= nil end
function Rec.Name() return rec and rec.name end

function Rec.Start(name)
  local db = GN.DB()
  name = (name and name ~= "") and name or ("walk" .. (#db.log + 1))
  rec = { name = name, t0 = GetTime(), samples = {}, build = select(4, GetBuildInfo()) }
  Floor.want = true
  return name
end

-- Stops, saves and audits the walk; done(summary string) is called when the audit has finished.
function Rec.Stop(done)
  if not rec then return false end
  local r = rec
  rec = nil
  local db = GN.DB()
  db.walks[r.name] = { map = r.map, samples = r.samples, build = r.build }
  local pts = {}
  for i, s in ipairs(r.samples) do pts[i] = { x = s[2], y = s[3], z = s[7] or 0 } end
  Overlay.Set("walk", pts, { map = r.map, dots = false, thick = 2 })
  GN.Run(function()
    local off, n = 0, 0
    for _, s in ipairs(r.samples) do
      n = n + 1
      if #Mesh.Candidates(r.map, s[2], s[3], nil, 0) == 0 then off = off + 1 end
      GN.Slice()
    end
    local text = format("recorded '%s': %d samples, %d with no mesh under them (%.1f%%)", r.name, n, off, n > 0 and off * 100 / n or 0)
    GN.Log("walk", { name = r.name, map = r.map, samples = n, offMesh = off })
    return text
  end, function(ok, text)
    if not ok then text = "walk audit error: " .. tostring(text) end
    P("%s", text)
    if done then done(text) end
  end)
  return true
end

local recFrame = CreateFrame and CreateFrame("Frame")
if recFrame then
  recFrame:SetScript("OnUpdate", function(_, dt)
    if not rec then return end
    recAcc = recAcc + dt
    if recAcc < 0.5 then return end
    recAcc = 0
    if GN.Restricted() then return end
    local map, x, y = GN.PlayerWorld()
    if not map then return end
    local s = Floor.state
    rec.samples[#rec.samples + 1] = { r1(GetTime() - rec.t0), r1(x), r1(y), r1(GetPlayerFacing and GetPlayerFacing() or 0), s.known and 1 or 0, s.layers or 0, s.known and r1(s.z or 0) or nil }
    rec.map = map
  end)
end

-- Debug recording ---------------------------------------------------------------------------------------------------------------
Debug.on = false
local MAX_LINES = 6000
local lines, dropped, t0, startedAt, stopping = {}, 0, 0, "", false
local oldHandler

function Debug.Add(tag, text)
  if not Debug.on then return end
  if #lines >= MAX_LINES then dropped = dropped + 1 return end
  lines[#lines + 1] = format("%8.2f %-6s %s", GetTime() - t0, tag, text)
end

local function summarize(kind, record)
  local keys = {}
  for k in pairs(record) do if k ~= "kind" and k ~= "at" and k ~= "v" then keys[#keys + 1] = k end end
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do
    local v = record[k]
    local t = type(v)
    if t == "number" then parts[#parts + 1] = k .. "=" .. (floor(v * 100 + 0.5) / 100)
    elseif t == "string" or t == "boolean" then parts[#parts + 1] = k .. "=" .. tostring(v)
    elseif t == "table" then parts[#parts + 1] = k .. "=#" .. #v end
  end
  local s = kind .. " " .. table.concat(parts, " ")
  if #s > 320 then s = s:sub(1, 317) .. "..." end
  return s
end
GN.OnLog = function(kind, record) if Debug.on then Debug.Add("log", summarize(kind, record)) end end

local lastSig, lastX, lastY, posAcc = "", nil, nil, 0
local function samplePos()
  local map, x, y = GN.PlayerWorld()
  local s = Floor.state
  local n = Mesh.Loaded(map or 0)
  local sig = format("%s|%s|%s|%s", tostring(map), tostring(s.known), tostring(s.layers), tostring(s.how))
  if map and lastX and sig == lastSig and (x - lastX) ^ 2 + (y - lastY) ^ 2 < 0.25 then return end
  lastSig, lastX, lastY = sig, x, y
  if not map then return Debug.Add("pos", "no position from the map API") end
  Debug.Add("pos", format("map %s %.1f,%.1f  floor %s (%s) layers %s z %s  tiles %d  mem %.1f MB", tostring(map), x, y, s.known and "known" or "ambiguous", tostring(s.how), tostring(s.layers or "-"), s.known and format("%.1f", s.z or 0) or "-", n, collectgarbage("count") / 1024))
end

local dbgFrame = CreateFrame and CreateFrame("Frame")
if dbgFrame then
  dbgFrame:SetScript("OnUpdate", function(_, dt)
    if not Debug.on or stopping then return end
    posAcc = posAcc + dt
    if posAcc < 1 then return end
    posAcc = 0
    if GN.Restricted() then return end
    pcall(samplePos)
  end)
end

for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "GOSSIP_SHOW", "MERCHANT_SHOW", "TAXIMAP_OPENED", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do
  GN.On(ev, function(event) if Debug.on and not stopping then Debug.Add("event", event) end end)
end

local function hookErrors()
  if not (seterrorhandler and geterrorhandler) then return end
  oldHandler = geterrorhandler()
  local mine
  mine = function(err)
    local e = tostring(err)
    if Debug.on and (e:find("GrandNavigator", 1, true) or e:find("Grand Navigator", 1, true)) then Debug.Add("ERROR", e:gsub("\n", " | ")) end
    return oldHandler and oldHandler(err)
  end
  Debug.handler = mine
  seterrorhandler(mine)
end
local function unhookErrors()
  if oldHandler and geterrorhandler and geterrorhandler() == Debug.handler then seterrorhandler(oldHandler) end
  oldHandler, Debug.handler = nil, nil
end

local function header()
  local v, b, d, toc = GetBuildInfo()
  local map, x, y = GN.PlayerWorld()
  local f, cal = GN.FrameInfo()
  local rn = (C_Minimap and C_Minimap.GetViewRadius) and select(2, pcall(C_Minimap.GetViewRadius)) or "?"
  return {
    format("Grand Navigator %s (API %s)   client %s build %s (%s) interface %s", GN.version, GN.API_VERSION, tostring(v), tostring(b), tostring(d), tostring(toc)),
    format("map %s  %s  tiles loaded %d  data %s", tostring(map), x and format("%.1f, %.1f", x, y) or "no position", (Mesh.Loaded(map or 0)), tostring(map and Mesh.Has(map))),
    format("axis frame %d (%s)  minimap radius %s  rotate %s  shape %s  OpenMap %s stitched %s", f, cal and "confirmed" or "not confirmed", tostring(rn), tostring(GetCVar and GetCVar("rotateMinimap")),
      tostring(GetMinimapShape and GetMinimapShape() or "?"), tostring(OpenMapAPI ~= nil), tostring(OpenMapAPI and OpenMapAPI.IsStitched and OpenMapAPI.IsStitched())),
    format("test mode %s  waypoints %d  options cliffs=%s drops=%s noWater=%s", tostring(GN.Test.on), #GN.Test.wps, tostring(GN.Test.opts.cliffs), tostring(GN.Test.opts.drops), tostring(GN.Test.opts.noWater)),
  }
end

function Debug.Start()
  if Debug.on then return end
  lines, dropped, stopping = {}, 0, false
  t0, startedAt = GetTime(), date("%Y-%m-%d %H:%M:%S")
  lastSig, lastX = "", nil
  Debug.on = true
  Floor.want = true
  hookErrors()
  for _, l in ipairs(header()) do Debug.Add("start", l) end
  Debug.walk = Rec.Active() and Rec.Name() or Rec.Start("debug " .. date("%H:%M:%S"))
  P("debug recording ON (walk '%s'): do what you want to check, then /debug again to stop and copy the log", Debug.walk)
  if GN.Bar and GN.Bar.Update then GN.Bar.Update() end
end

function Debug.Stop()
  if not Debug.on or stopping then return end
  stopping = true
  Debug.Add("stop", "stopping")
  for _, l in ipairs(header()) do Debug.Add("end", l) end
  local function finish(walkText)
    Debug.on, stopping = false, false
    unhookErrors()
    local out = { "Grand Navigator debug log", "recorded " .. startedAt .. ", " .. format("%.0f s", GetTime() - t0) .. ", " .. #lines .. " lines" .. (dropped > 0 and (", " .. dropped .. " more dropped (log is capped)") or ""), "" }
    for _, l in ipairs(lines) do out[#out + 1] = l end
    out[#out + 1] = ""
    out[#out + 1] = "-- walk -- " .. tostring(walkText)
    out[#out + 1] = "Full records (route points, audits, floor trail) are in WTF\\...\\SavedVariables\\GrandNavigator.lua after /reload."
    local text = table.concat(out, "\n")
    local db = GN.DB()
    db.debug = { at = startedAt, build = select(4, GetBuildInfo()), text = text:sub(1, 240000) }
    local shown = text
    if #shown > 250000 then shown = shown:sub(1, 250000) .. "\n... (cut; the full text is in SavedVariables)" end
    GN.ShowText("Grand Navigator: debug log (Ctrl+A, Ctrl+C to copy)", shown)
    P("debug recording OFF: %d lines (%d dropped). Copy window open; saved to GrandNavigatorDB.debug", #lines, dropped)
    if GN.Bar and GN.Bar.Update then GN.Bar.Update() end
  end
  if Rec.Active() and Rec.Name() == Debug.walk then Rec.Stop(finish) else finish("(walk recording was stopped separately)") end
end

function Debug.Toggle() if Debug.on then Debug.Stop() else Debug.Start() end end

-- Diagnostics -------------------------------------------------------------------------------------------------------------------
local function has(path)
  local o = _G
  for part in path:gmatch("[^.]+") do
    if type(o) ~= "table" then return false end
    o = o[part]
  end
  return o ~= nil
end

local function readable(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local R
local function add(level, name, detail) R[#R + 1] = { level, name, detail or "" } end
local function pass(n, d) add("PASS", n, d) end
local function warn(n, d) add("WARN", n, d) end
local function fail(n, d) add("FAIL", n, d) end
local function info(n, d) add("INFO", n, d) end

local checks = {}
local function check(name, fn) checks[#checks + 1] = { name, fn } end

check("client and addon", function()
  local v, b, d, toc = GetBuildInfo()
  info("client", format("%s build %s (%s) interface %s, locale %s", tostring(v), tostring(b), tostring(d), tostring(toc), tostring(GetLocale and GetLocale())))
  info("Grand Navigator", format("version %s, API %s, Lua memory %.1f MB (all addons)", GN.version, GN.API_VERSION, collectgarbage("count") / 1024))
  if toc and toc ~= 16001 then warn("interface number", format("this build was written for 16001, the client reports %s", tostring(toc))) end
end)

check("client API", function()
  local required = { "C_Map.GetBestMapForUnit", "C_Map.GetPlayerMapPosition", "C_Map.GetWorldPosFromMapPos", "C_Map.GetMapPosFromWorldPos", "C_Map.GetMapWorldSize",
    "C_EncodingUtil.DecodeBase64", "C_EncodingUtil.DecompressString", "Enum.CompressionMethod", "CreateVector2D", "GetCursorPosition", "C_Minimap.GetViewRadius" }
  local optional = { "C_AddOns.LoadAddOn", "C_AddOns.IsAddOnLoaded", "GetPlayerFacing", "GetMinimapShape", "C_Timer.After", "UnitPosition", "GetMouseFoci", "GetMouseFocus",
    "IsControlKeyDown", "seterrorhandler", "issecretvalue", "C_Map.GetUserWaypoint", "UnitGUID" }
  local missing = {}
  for _, n in ipairs(required) do if not has(n) then missing[#missing + 1] = n end end
  if #missing > 0 then fail("required API", "missing: " .. table.concat(missing, ", ")) else pass("required API", #required .. " functions present") end
  missing = {}
  for _, n in ipairs(optional) do if not has(n) then missing[#missing + 1] = n end end
  if #missing > 0 then info("optional API absent", table.concat(missing, ", ")) else pass("optional API", #optional .. " functions present") end
  local ok, f = pcall(CreateFrame, "Frame")
  if ok and f then
    local need = { "CreateLine", "CreateMaskTexture", "CreateTexture", "CreateFontString" }
    local lack = {}
    for _, m in ipairs(need) do if type(f[m]) ~= "function" then lack[#lack + 1] = m end end
    if #lack > 0 then fail("frame methods", "missing: " .. table.concat(lack, ", ")) else pass("frame methods", "Line, mask, texture, font string") end
  else
    fail("frame methods", "CreateFrame failed")
  end
  local okT = pcall(CreateFrame, "Frame", nil, UIParent, "BasicFrameTemplateWithInset")
  if okT then pass("copy window template", "BasicFrameTemplateWithInset exists") else warn("copy window template", "BasicFrameTemplateWithInset missing: the copy window uses a plain frame") end
end)

check("cursor and camera API probe", function()
  local hits = {}
  local function consider(prefix, k)
    local l = k:lower()
    if l:find("raycast") or l:find("unproject") or l:find("screentoworld") or l:find("cursorworld") or l:find("worldcursor") or l:find("camera") or l:find("terrain") or l:find("mouseoverpos") then
      hits[#hits + 1] = prefix .. k
    end
  end
  local n = 0
  for k, v in pairs(_G) do
    if type(k) == "string" then
      consider("", k)
      if k:sub(1, 2) == "C_" and type(v) == "table" then for kk in pairs(v) do if type(kk) == "string" then consider(k .. ".", kk) end end end
    end
    n = n + 1
  end
  table.sort(hits)
  if #hits == 0 then info("cursor/camera API", "no raycast, unproject or camera-position function found") else info("cursor/camera API", #hits .. " names: " .. table.concat(hits, ", ", 1, math.min(#hits, 60))) end
  info("overworld click", "no cursor-to-terrain call exists in the standard API, so a 3D-world click places the waypoint where you stand")
end)

check("addons and data", function()
  local map = GN.PlayerWorld()
  local loaded = function(n) return (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(n)) or (IsAddOnLoaded and IsAddOnLoaded(n)) end
  info("other addons", format("OpenMap %s, CHUD %s, Pathlab %s, ShortestPathForever %s", tostring(loaded("OpenMap")), tostring(loaded("CHUD")), tostring(loaded("Pathlab")), tostring(loaded("ShortestPathForever"))))
  if Mesh.Has(0) then
    local info0 = Mesh.Info(0)
    local n = 0
    for _ in pairs(info0.tiles or {}) do n = n + 1 end
    local rg = Mesh.regions[0]
    local state = rg and loaded(rg.addon) and format("loaded, %d tiles", n) or "not loaded yet (it loads in a loading screen, or when a route first needs it)"
    pass("mesh data (Eastern Kingdoms)", format("addon %s: %s; build %s", rg and rg.addon or "?", state, tostring(info0.build)))
  else
    fail("mesh data (Eastern Kingdoms)", "no region table (Regions.lua) for the Eastern Kingdoms: is the GrandNavigator folder complete?")
  end
  if not map then return warn("player map", "the client gives no map for the player right now") end
  if not Mesh.Has(map) then warn("mesh data here", format("no data for map %s: routes only work on Eastern Kingdoms (map 0) for now", tostring(map))) end
end)

check("position source", function()
  local map, x, y = GN.PlayerWorld()
  if not map then return fail("player position", "C_Map.GetPlayerMapPosition gave nothing (instance, loading, or a secret value)") end
  pass("player position", format("map %s  x %.2f  y %.2f", tostring(map), x, y))
  local a, b, c, d = GN.UnitPositionRaw()
  a, b = readable(a), readable(b)
  if type(a) ~= "number" or type(b) ~= "number" then return warn("UnitPosition", "returns " .. tostring(a) .. ", " .. tostring(b) .. ": the map position is the only source") end
  local same = sqrt((a - x) ^ 2 + (b - y) ^ 2)
  local swapped = sqrt((b - x) ^ 2 + (a - y) ^ 2)
  local best = math.min(same, swapped)
  if best < 5 then pass("UnitPosition agreement", format("%s order, %.1f yd apart (z %s)", same <= swapped and "same (x, y)" or "swapped (y, x)", best, tostring(c)))
  else warn("UnitPosition agreement", format("disagrees with the map position: %.0f yd (same order) / %.0f yd (swapped); GN uses the map position", same, swapped)) end
end)

check("axis frame", function()
  local map, x, y = GN.PlayerWorld()
  local pm = C_Map.GetBestMapForUnit("player")
  if map and pm then GN.CalibrateOn(pm, map, x, y) end
  local f, cal, votes = GN.FrameInfo()
  if not cal then warn("axis frame", format("frame %d, not confirmed (%d votes): the minimap overlay may be rotated or mirrored", f, votes))
  elseif f ~= 1 then warn("axis frame", format("frame %d confirmed; the expected frame is 1 (x north, y west)", f))
  else pass("axis frame", "frame 1 (x north, y west) confirmed against the map") end
end)

check("projection maths", function()
  -- minimap: world offset -> pixels -> world offset
  local worst = 0
  for _, facing in ipairs({ 0, 1.0, 2.7, 5.5 }) do
    for _, o in ipairs({ { 40, 0 }, { 0, -33 }, { -57, 12 }, { 3, 3 } }) do
      local px, py = Overlay.MiniFromOffset(o[1], o[2], facing, 100, 70, 70)
      local dx, dy = Overlay.MiniToOffset(px, py, facing, 100, 70, 70)
      worst = max(worst, sqrt((dx - o[1]) ^ 2 + (dy - o[2]) ^ 2))
    end
  end
  if worst < 0.01 then pass("minimap click maths", format("round trip error %.5f yd over 16 cases", worst)) else fail("minimap click maths", format("round trip error %.3f yd", worst)) end
  -- world map: world point -> canvas -> world point
  local map, x, y = GN.PlayerWorld()
  if not map then return info("world map click maths", "needs a player position") end
  local u, v = Overlay.CanvasPoint(map, x + 150, y - 90)
  if not u then return warn("world map click maths", "the world map gives no canvas position for this continent (open the map to the right continent and run /diag again)") end
  local m2, x2, y2, err = Overlay.CanvasToWorld(u, v)
  if not m2 then return warn("world map click maths", tostring(x2)) end
  local e = sqrt((x2 - (x + 150)) ^ 2 + (y2 - (y - 90)) ^ 2)
  if e < 0.5 then pass("world map click maths", format("round trip error %.3f yd (%s)", e, OpenMapAPI and OpenMapAPI.IsStitched and OpenMapAPI.IsStitched() and "OpenMap stitched" or "standard map")) else fail("world map click maths", format("round trip error %.1f yd", e)) end
end)

check("overlay", function()
  local s = Overlay.Stats()
  local okR, radius = pcall(C_Minimap.GetViewRadius)
  info("minimap", format("view radius %s yd, size %.0f x %.0f, rotate %s, shape %s", okR and tostring(radius) or "ERROR", Minimap:GetWidth(), Minimap:GetHeight(), tostring(GetCVar("rotateMinimap")), tostring(GetMinimapShape and GetMinimapShape() or "?")))
  if s.failed then fail("overlay", "drawing stopped after an error (/gn overlay restarts it)") else pass("overlay", format("minimap frame %s, world frame %s; pools minimap %d dots %d lines %d labels, world %d/%d/%d", tostring(s.miniFrame), tostring(s.worldFrame), s.mini[1], s.mini[2], s.mini[3], s.world[1], s.world[2], s.world[3])) end
  local wm = WorldMapFrame
  info("world map", format("%s, map id %s, OpenMap stitched %s", wm and (wm:IsShown() and "shown" or "hidden") or "missing", tostring(wm and wm.GetMapID and wm:GetMapID()), tostring(OpenMapAPI and OpenMapAPI.IsStitched and OpenMapAPI.IsStitched())))
end)

check("click hooks", function()
  local h, st = GN.Test.hooks, GN.Test.stats
  info("hooks", format("minimap %s, world map %s, 3D world %s, GLOBAL_MOUSE_UP event %s", tostring(h.mini), tostring(h.world), tostring(h.world3d), tostring(h.globalEvent)))
  info("clicks seen", format("minimap %d, world map %d, 3D world %d; accepted %d, rejected %d, ignored %d", st.mini, st.world, st.world3d, st.accepted, st.rejected, st.ignored))
  if not (h.mini or h.globalEvent) then fail("minimap click", "no way to see a minimap click") end
  if not (h.world or h.globalEvent) then fail("world map click", "no way to see a world map click") end
  if h.mini and h.world and h.world3d then pass("click hooks", "all three surfaces hooked") end
  if GN.Test.on then pass("test mode", "on") else info("test mode", "off: /gn test turns it on; clicks are only read while it is on") end
end)

check("action bar", function()
  local B = GN.Bar
  if not (B and B.frame) then return fail("action bar", "not built (see the chat for an error at login; /gn bar tries again)") end
  local w, h = B.frame:GetWidth(), B.frame:GetHeight()
  local left, top = B.frame:GetLeft(), B.frame:GetTop()
  local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
  local sc = B.frame:GetScale() or 1
  local onScreen = left and top and left * sc >= -1 and top * sc <= sh + 1 and (left + w) * sc <= sw + 1
  local detail = format("%d buttons, %.0f x %.0f, %s, top left %s", #B.buttons, w, h, B.frame:IsShown() and "shown" or "hidden", left and format("%.0f, %.0f", left, top) or "unknown")
  if not B.frame:IsShown() then info("action bar", detail .. " (/gn bar shows it)")
  elseif onScreen == false then warn("action bar", detail .. ": partly off screen (/gn bar reset)")
  else pass("action bar", detail) end
end)

check("slash commands", function()
  local owners = {}
  for k, v in pairs(_G) do
    if type(k) == "string" and type(v) == "string" and k:match("^SLASH_") and (v:lower() == "/diag" or v:lower() == "/debug") then owners[#owners + 1] = k .. "=" .. v end
  end
  table.sort(owners)
  if #owners > 2 then warn("slash conflicts", "more than one addon registers /diag or /debug: " .. table.concat(owners, ", ") .. "; the last loaded wins (use /gndiag and /gndebug)") else pass("slash commands", table.concat(owners, ", ")) end
end)

check("tile decode", function()
  local map, x, y = GN.PlayerWorld()
  if not (map and Mesh.Has(map)) then return info("tile decode", "not on a map with data") end
  local r, c = Mesh.TileOf(x, y)
  if not Mesh.HasTile(map, r, c) then return warn("tile decode", format("no tile %d_%d in the data", r, c)) end
  Mesh.Drop(map)
  collectgarbage()
  local m0 = collectgarbage("count")
  local t0 = GN.clock()
  local ok, t = pcall(GN.RunSync, Mesh.Tile, map, r, c)
  local ms = GN.clock() - t0
  if not (ok and t) then return fail("tile decode", "tile " .. r .. "_" .. c .. " would not decode: " .. tostring(t)) end
  -- retained size is counted from the tile's arrays (16 bytes a slot); the heap figure also holds decode garbage the collector frees
  local slots = 0
  for _, k in ipairs({ "vx", "vy", "vz", "pa", "ps", "pi", "ls", "nb", "ea", "eb" }) do if t[k] then slots = slots + #t[k] end end
  for _, list in pairs(t.bk or {}) do slots = slots + #list + 4 end
  local lvl = ms > 250 and warn or pass
  lvl("tile decode", format("tile %d_%d: %.0f ms in one go (the engine spreads it over frames), %d polygons, about %.1f MB kept (heap grew %.0f KB including garbage)", r, c, ms, t.np, slots * 16 / 1048576, collectgarbage("count") - m0))
end)

check("mesh and floor under you", function()
  local map, x, y = GN.PlayerWorld()
  if not (map and Mesh.Has(map)) then return info("mesh under you", "not on a map with data") end
  local cands = Mesh.Candidates(map, x, y, nil, Floor.SNAP)
  if #cands == 0 then return warn("mesh under you", "no walkable polygon within " .. Floor.SNAP .. " yd of you (outside the precomputed area, or somewhere the mesh does not cover)") end
  local layers = Mesh.Layers(cands)
  local zs = {}
  for i, l in ipairs(layers) do zs[i] = format("%.1f", l.z) end
  pass("mesh under you", format("%d polygon(s), %d layer(s) at z %s", #cands, #layers, table.concat(zs, " / ")))
  local okF, errF = pcall(GN.RunSync, Floor.Update, map, x, y)
  if not okF then return fail("floor", "Floor.Update failed: " .. tostring(errF)) end
  local s = Floor.state
  info("floor", format("%s (%s), %s layers, z %s", s.known and "known" or "ambiguous", tostring(s.how), tostring(s.layers), s.known and format("%.1f", s.z) or "-"))
  if #layers > 1 and not s.known then warn("floor", "ambiguous here: place an anchor (/gn floor N then /gn anchor) or talk to a nearby NPC") end
end)

for i, case in ipairs(GN.SUITE) do
  check("suite " .. i, function()
    local map = 0
    if not Mesh.Has(map) then return fail("suite: " .. case[1], "no data") end
    local ok, res = pcall(GN.RunSync, function()
      local r = GN.Search.Find(map, { x = case[2][1], y = case[2][2] }, { x = case[3][1], y = case[3][2] }, {})
      if r.ok then r.audit = GN.Audit.Path(map, r.points, 1) end
      return r
    end)
    if not ok then return fail("suite: " .. case[1], tostring(res)) end
    if not res.ok then return fail("suite: " .. case[1], "no route: " .. tostring(res.reason)) end
    local a = res.audit
    local detail = format("%.0f yd (expected %d, raw navmesh %d), %d points, %d expansions, %.0f ms, %d tiles, audit %d/%d off", res.length, case[5], case[4], #res.points, res.expansions or 0, res.ms or 0, res.tiles or 0, a.off, a.samples)
    local diff = abs(res.length - case[5]) / case[5]
    if a.off > 0 then fail("suite: " .. case[1], detail)
    elseif diff > 0.04 then warn("suite: " .. case[1], detail .. format("; %.0f%% from the offline result", diff * 100))
    else pass("suite: " .. case[1], detail) end
  end)
end

check("route from where you stand", function()
  local map, x, y = GN.PlayerWorld()
  if not (map and Mesh.Has(map)) then return info("route from you", "not on a map with data") end
  local start = Mesh.Candidates(map, x, y, nil, Floor.SNAP)
  if #start == 0 then return info("route from you", "no mesh under you") end
  local zRef = Floor.state.known and Floor.state.z or nil
  local target
  for k = 0, 7 do
    local ang = k * math.pi / 4
    local tx, ty = x + 40 * math.cos(ang), y + 40 * math.sin(ang)
    local c = Mesh.Candidates(map, tx, ty, zRef, 0)
    if #c > 0 then target = { x = tx, y = ty, z = c[1].z } break end
  end
  if not target then return info("route from you", "no walkable spot 40 yd around you to aim at") end
  local ok, res = pcall(GN.RunSync, function()
    local o = {}
    if Floor.state.known or #Floor.state.hyp > 0 then o.fromPolys = Floor.Polys() end
    local r = GN.Search.Find(map, { x = x, y = y, z = zRef }, target, o)
    if r.ok then r.audit = GN.Audit.Path(map, r.points, 1) end
    return r
  end)
  if not ok then return fail("route from you", tostring(res)) end
  if not res.ok then return warn("route from you", "no route to a spot 40 yd away: " .. tostring(res.reason)) end
  local detail = format("%.0f yd to a spot 40 yd away, %d points, %.0f ms, audit %d/%d off, floor %s", res.length, #res.points, res.ms or 0, res.audit.off, res.audit.samples, Floor.state.known and "known" or "ambiguous")
  if res.audit.off > 0 then fail("route from you", detail) else pass("route from you", detail) end
end)

check("saved data", function()
  local db = GN.DB()
  local np = 0
  for _ in pairs(db.paths) do np = np + 1 end
  local nw = 0
  for _ in pairs(db.walks) do nw = nw + 1 end
  info("saved data", format("%d log records, %d saved paths, %d walks, %d anchors, Lua memory %.1f MB", #db.log, np, nw, #db.anchors, collectgarbage("count") / 1024))
  local n, polys = Mesh.Loaded(0)
  info("tile cache", format("%d tiles (%d polygons) in memory, cap %d", n, polys, Mesh.maxTiles))
  info("recording", format("debug %s, walk recorder %s, test waypoints %d", Debug.on and "ON" or "off", Rec.Active() and "ON" or "off", #GN.Test.wps))
end)

local diagBusy = false
function Debug.Diag()
  if diagBusy then return P("diag is already running") end
  diagBusy = true
  R = {}
  P("diag running: %d checks, a few brief stalls are expected while tiles decode", #checks)
  GN.Run(function()
    for _, ck in ipairs(checks) do
      local ok, err = GN.PCall(ck[2]) -- the checks call code that gives the frame back; a plain pcall cannot be yielded through
      if not ok then fail(ck[1], "check crashed: " .. tostring(err)) end
      coroutine.yield()
    end
  end, function(ok, err)
    diagBusy = false
    if not ok then fail("diag", "stopped early: " .. tostring(err)) end
    local counts = { PASS = 0, WARN = 0, FAIL = 0, INFO = 0 }
    local out = { "Grand Navigator diagnostics  " .. date("%Y-%m-%d %H:%M:%S"), "" }
    for _, r in ipairs(R) do
      counts[r[1]] = counts[r[1]] + 1
      out[#out + 1] = format("[%s] %s%s", r[1], r[2], r[3] ~= "" and (": " .. r[3]) or "")
    end
    out[#out + 1] = ""
    out[#out + 1] = format("%d pass, %d warn, %d fail, %d info", counts.PASS, counts.WARN, counts.FAIL, counts.INFO)
    local text = table.concat(out, "\n")
    local db = GN.DB()
    db.diag = { at = date("%Y-%m-%d %H:%M:%S"), build = select(4, GetBuildInfo()), text = text }
    GN.Log("diag", { pass = counts.PASS, warn = counts.WARN, fail = counts.FAIL })
    P("diag: %d pass, %d warn, %d fail (report window open; saved to GrandNavigatorDB.diag)", counts.PASS, counts.WARN, counts.FAIL)
    GN.ShowText("Grand Navigator: diagnostics (Ctrl+A, Ctrl+C to copy)", text)
    if GN.Debug.on then Debug.Add("diag", format("%d pass %d warn %d fail", counts.PASS, counts.WARN, counts.FAIL)) end
  end)
end

-- Route info report ---------------------------------------------------------------------------------------------------------------
-- One press to write down the route for reference (also when it cannot be walked): records where you are, which way you face, the floor state, the
-- route on screen (every point), what the mesh is under you, around you and at the next route points, and whether the straight
-- line to the next point stays on the mesh. Opens as text and is saved to GrandNavigatorDB.bad (last 20) for offline analysis.
local function deg(rad) return rad * 180 / math.pi end

-- A general health snapshot: what is loaded, what is being followed, the recent decisions. Used by /gn status, the Status button and every route info report.
function Debug.StatusLines()
  local out = {}
  local function L(f, ...) out[#out + 1] = format(f, ...) end
  local map = GN.PlayerWorld()
  local n, polys = GN.Mesh.Loaded(map or 0)
  L("status: v%s  map %s  mesh %s  tiles in memory %d (%d polys)  Lua %.1f MB (all addons), Grand Navigator %s", tostring(GN.version), tostring(map), tostring(map and GN.Mesh.Has(map)), n, polys, collectgarbage("count") / 1024, GN.AddonMemory() and format("%.1f MB", GN.AddonMemory()) or "?")
  local gl = GN.Gates and { GN.Gates.Has(0), GN.Gates.Has(1) }
  L("shortcut table: %s   coarse graph: %s   transport data: %s", gl and (tostring(gl[1]) .. "/" .. tostring(gl[2]) .. " (EK/KA)") or "no module", GN.Coarse and (tostring(GN.Coarse.Has(0)) .. "/" .. tostring(GN.Coarse.Has(1))) or "no module", tostring(GN.Transport and GN.Transport.Has and GN.Transport.Has()))
  if GN.Transport and GN.Transport.Known then
    local k, c = GN.Transport.Known(), 0
    for _ in pairs(k) do c = c + 1 end
    L("flight masters known: %d%s", c, c == 0 and " (none stored: every master is assumed known)" or "")
    local fp = GN.Transport.FlightPaths and GN.Transport.FlightPaths()
    if fp then
      L("flight paths unlocked (%d): %s", #fp.known, #fp.known > 0 and table.concat(fp.known, "; ") or "none recorded")
      if #fp.assumed > 0 then L("flight paths assumed unlocked (no flight map opened there yet): %s", table.concat(fp.assumed, ", ")) end
    end
  end
  local d = GN.Nav and GN.Nav.dest
  L("destination: %s", d and format("%s %d, %d (%s)%s", tostring(d.map), d.x, d.y, tostring(d.src), d.failed and (" FAILED " .. tostring(d.reason)) or "") or "none")
  local f = GN.Transport and GN.Transport.Following and GN.Transport.Following()
  local nv = GN.Nav
  if nv and nv.calcSince then L("CALCULATING NOW: %.1f s so far for %s %d, %d (a search stops after 25 s of its own work)", GetTime() - nv.calcSince, tostring(nv.calcDest.map), nv.calcDest.x, nv.calcDest.y) else L("calculating: nothing running") end
  if GN.JobInfo then
    local n, age = GN.JobInfo()
    local pr = GN.Search and GN.Search.progress
    L("jobs running: %d, oldest %.1f s%s", n, age, pr and n > 0 and format("; last search progress: %d steps after %.1f s (%.1f s ago)", pr.expansions, pr.ms / 1000, (GN.clock() - pr.at) / 1000) or "")
  end
  L("route score: %s", GN.Nav and GN.Nav.score and (GN.Nav.score .. " / 100") or "no route")
  L("trip being followed: %s", f and format("leg %s of %s", tostring(f.i), tostring(f.legs and #f.legs)) or "none")
  for _, t in ipairs(GN.tripLog or {}) do L("  trip check %s: %s, walk about %s, trip %s (%s, %d legs), planned in %s ms", t.at, t.dist >= 0 and (t.dist .. " yd") or "other continent", t.walk >= 0 and (t.walk .. "s") or "-", tostring(t.trip and (t.trip .. "s") or "-"), t.why, t.legs, tostring(t.ms or "?")) end
  local perf = GN.perf or {}
  for i = math.max(1, #perf - 4), #perf do
    local p = perf[i]
    L("  search %s %s %d yd, %d ms, exp %s%s", p.at, p.ok and "ok" or tostring(p.reason), p.dist, p.ms, tostring(p.exp), p.stitched and " (from the shortcut table)" or "")
  end
  -- errors the add-on caught in itself (GN.Fail): this session's, then the last saved ones from earlier sessions
  L("errors caught since load: %d (%d different)", GN.errorCount or 0, #(GN.errors or {}))
  for _, e in ipairs(GN.errors or {}) do L("  %s %s x%d: %s", e.at, e.name, e.count, e.msg) end
  local saved = GN.DB().errors
  if saved and #saved > 0 and #(GN.errors or {}) == 0 then
    for _, e in ipairs(saved) do L("  earlier session %s %s x%s (v%s): %s", tostring(e.at), tostring(e.name), tostring(e.count), tostring(e.v), tostring(e.msg)) end
  end
  return out
end

function Debug.RouteInfo(note)
  local map, px, py = GN.PlayerWorld()
  if not map then return P("route info: no player position") end
  GN.Run(function()
    local out, rec = {}, { at = date("%Y-%m-%d %H:%M:%S"), note = note, map = map, x = r1(px), y = r1(py) }
    local function L(fmt, ...) out[#out + 1] = select("#", ...) > 0 and format(fmt, ...) or fmt end
    local v, b, _, toc = GetBuildInfo()
    L("Grand Navigator ROUTE INFO report  %s  v%s  client %s build %s", rec.at, GN.version, tostring(v), tostring(b))
    if note and note ~= "" then L("note: %s", note) end
    for _, line in ipairs(Debug.StatusLines()) do L("%s", line) end
    -- player
    local facing = GetPlayerFacing and GetPlayerFacing() or nil
    local cw = facing and (360 - deg(facing)) % 360 or nil
    rec.facing = facing and r1(facing) or nil
    rec.facingCW = cw and r1(cw) or nil
    local flags = {}
    for _, f in ipairs({ "IsSwimming", "IsFalling", "IsMounted", "IsFlying", "IsIndoors", "IsStealthed" }) do
      if _G[f] and _G[f]() then flags[#flags + 1] = f:sub(3) end
    end
    local gus = GN.Global("GetUnitSpeed")
    local speed = gus and select(2, gus("player"))
    if issecretvalue and issecretvalue(speed) then speed = nil end
    L("YOU ARE AT map coordinates %s (the numbers under your minimap)", GN.Zone(map, px, py) or "unknown")
    L("position: map %s  x %.2f  y %.2f   facing %s rad (%s deg clockwise from north)  speed %s yd/s  %s", tostring(map), px, py,
      facing and format("%.3f", facing) or "?", cw and format("%.0f", cw) or "?", speed and format("%.1f", speed) or "?", #flags > 0 and table.concat(flags, ",") or "on foot")
    L("zone: %s / %s", tostring(GetRealZoneText and GetRealZoneText() or "?"), tostring(GetSubZoneText and GetSubZoneText() or "?"))
    Floor.Update(map, px, py)
    local fs = Floor.state
    local hz = {}
    for _, h in ipairs(fs.hyp) do hz[#hz + 1] = format("%.1f", h.z) end
    L("floor: %s (%s), %s layer(s), z %s, hypotheses at z %s", fs.known and "known" or "AMBIGUOUS", tostring(fs.how), tostring(fs.layers), fs.known and format("%.1f", fs.z) or "-", table.concat(hz, " / "))
    rec.floor = { known = fs.known, how = fs.how, layers = fs.layers, z = fs.z and r1(fs.z), hyp = hz }
    -- mesh under and around the player
    if Mesh.Has(map) then
      local seen, polys = {}, {}
      local function sample(sx, sy, tag)
        for _, c in ipairs(Mesh.Candidates(map, sx, sy, nil, 0)) do
          if not seen[c.gid] then
            seen[c.gid] = true
            local t, pp = Mesh.Of(map, c.gid)
            if t then
              local cx, cy, cz = Mesh.Centre(t, pp)
              polys[#polys + 1] = { gid = c.gid, z = r1(c.z), cx = r1(cx), cy = r1(cy), cz = r1(cz), cliff = Mesh.Cliff(t, pp) and true or false, steep = Mesh.Steep(t, pp) and true or false,
                water = Mesh.Water(t, pp) and true or false, verts = t.ps[pp + 1] - t.ps[pp], links = t.ls[pp + 1] - t.ls[pp], drops = t.drops[pp] and #t.drops[pp] or 0, tag = tag,
                dist = r1(sqrt((cx - px) ^ 2 + (cy - py) ^ 2)) }
            end
          end
        end
      end
      sample(px, py, "under you")
      for _, rr in ipairs({ 3, 6, 10 }) do
        for k = 0, 7 do
          local a = k * math.pi / 4
          sample(px + rr * math.cos(a), py + rr * math.sin(a), "ring " .. rr)
        end
        GN.Slice()
      end
      table.sort(polys, function(a, b) return a.dist < b.dist end)
      L("mesh around you (%d polygons within about 10 yd; z = surface height at the sample, cz = polygon centre height):", #polys)
      for i, q in ipairs(polys) do
        if i > 40 then break end
        L("  poly %d  z %.1f  centre %.1f,%.1f z %.1f  %.1f yd away  verts %d links %d drops %d  %s%s%s  (%s)", q.gid, q.z, q.cx, q.cy, q.cz, q.dist, q.verts, q.links, q.drops,
          q.cliff and "CLIFF " or "", q.steep and "steep " or "", q.water and "water " or "", q.tag)
      end
      rec.polys = polys
    else
      L("no mesh data for map %s", tostring(map))
    end
    -- destination, options, waypoints
    local nav = GN.Nav and GN.Nav.dest
    if nav then L("destination (autopath): map %s (world %.1f, %.1f)  %s", GN.Zone(map, nav.x, nav.y) or "?", nav.x, nav.y, nav.failed and "(last plan FAILED: " .. tostring(nav.reason) .. (nav.cliffRoute and format("; a route of %.0f yd exists with cliffs allowed", nav.cliffRoute) or "") .. ")" or "") rec.dest = { x = r1(nav.x), y = r1(nav.y), reason = nav.reason, cliffRoute = nav.cliffRoute } end
    L("route options: style %s, cliffs allowed %s, drops %s, avoid water %s; mesh view %s %s", GN.Search.StyleName(), tostring(GN.Test.opts.cliffs), tostring(GN.Test.opts.drops), tostring(GN.Test.opts.noWater),
      tostring(Overlay.mesh), tostring(Overlay.meshStyle))
    rec.opts = { style = GN.Search.StyleName(), cliffs = GN.Test.opts.cliffs, drops = GN.Test.opts.drops, noWater = GN.Test.opts.noWater }
    if #GN.Test.wps > 0 then
      local w = {}
      for i, q in ipairs(GN.Test.wps) do w[i] = format("%d: %.1f,%.1f z %.1f L%s/%s", i, q.x, q.y, q.z, tostring(q.layer), tostring(q.layers)) end
      L("test waypoints: %s", table.concat(w, "  "))
    end
    -- the route on screen
    local route = GN.lastRoute
    if route and route.points and #route.points > 0 then
      local pts = route.points
      L("route on screen: %.0f yd, %d points%s", route.length or 0, #pts, route.audit and (", audit " .. GN.Audit.Summary(route.audit)) or "")
      local okShape, shape = GN.PCall(GN.Audit.Shape, map, pts)
      if okShape and shape then
        L("route shape: %s", GN.Audit.ShapeText(shape))
        rec.shape = { bends = shape.bends, bendPer100 = r1(shape.bendPer100), steep20 = r1(shape.steep20 * 100), steep35 = r1(shape.steep35 * 100), road = shape.road and r1(shape.road * 100) or nil, climb = r1(shape.climb) }
      end
      local cp = {}
      -- nearest segment
      local bestI, bestD, bestT = 1, math.huge, 0
      for i = 1, #pts - 1 do
        local a, bpt = pts[i], pts[i + 1]
        if not (a.kind == "drop" and bpt.kind == "land") then
          local dx, dy = bpt.x - a.x, bpt.y - a.y
          local l2 = dx * dx + dy * dy
          local t = l2 > 0 and ((px - a.x) * dx + (py - a.y) * dy) / l2 or 0
          t = t < 0 and 0 or (t > 1 and 1 or t)
          local d = sqrt((a.x + dx * t - px) ^ 2 + (a.y + dy * t - py) ^ 2)
          if d < bestD then bestI, bestD, bestT = i, d, t end
        end
      end
      L("you are %.1f yd from the route, nearest segment %d>%d (%.0f%% along it)", bestD, bestI, bestI + 1, bestT * 100)
      local nxt = pts[bestI + 1]
      if nxt then
        local east, north = GN.Vec(nxt.x - px, nxt.y - py)
        local brg = (deg(math.atan2(east, north))) % 360
        local turn = cw and ((brg - cw + 540) % 360 - 180) or nil
        L("next route point %d at map %s (world %.1f,%.1f z %.1f) (%s): %.1f yd away, bearing %.0f deg%s", bestI + 1, GN.Zone(map, nxt.x, nxt.y) or "?", nxt.x, nxt.y, nxt.z, tostring(nxt.kind or "corner"), sqrt(east * east + north * north), brg,
          turn and format(", %s %.0f deg from where you face", turn >= 0 and "turn right" or "turn left", abs(turn)) or "")
        rec.next = { i = bestI + 1, x = r1(nxt.x), y = r1(nxt.y), z = r1(nxt.z), kind = nxt.kind, dist = r1(sqrt(east * east + north * north)), bearing = r1(brg) }
        -- straight line from you to that point
        local zNow = fs.known and fs.z or nil
        if not zNow then
          local cands = Mesh.Candidates(map, px, py, nxt.z, Floor.SNAP)
          zNow = cands[1] and cands[1].z or nxt.z
        end
        local a = GN.Audit.Path(map, { { x = px, y = py, z = zNow }, { x = nxt.x, y = nxt.y, z = nxt.z } }, 1)
        L("straight line from you to that point: %s", GN.Audit.Summary(a))
        rec.lineToNext = { samples = a.samples, off = a.off, longestOff = a.longestOff, first = a.first }
      end
      L("route points (index, map coordinates | world x y z kind | layers under the point, z of each, cliff polygons):")
      for i, q in ipairs(pts) do
        local zs, cliffs = {}, 0
        if Mesh.Has(map) then
          local cands = Mesh.Candidates(map, q.x, q.y, nil, 0.3)
          for _, c in ipairs(cands) do
            zs[#zs + 1] = format("%.1f", c.z)
            local t, pp = Mesh.Of(map, c.gid)
            if t and Mesh.Cliff(t, pp) then cliffs = cliffs + 1 end
          end
        end
        cp[i] = { r1(q.x), r1(q.y), r1(q.z), q.kind }
        L("  %d  map %s | world %.2f  %.2f  %.2f  %s | %s%s%s", i, GN.Zone(map, q.x, q.y) or "?", q.x, q.y, q.z, q.kind or "", #zs > 0 and table.concat(zs, "/") or "NO MESH",
          cliffs > 0 and (" CLIFF x" .. cliffs) or "", i == bestI + 1 and "  <- next" or "")
        if i % 8 == 0 then GN.Slice() end
      end
      rec.route = { length = route.length and r1(route.length), points = cp, audit = route.audit and { samples = route.audit.samples, off = route.audit.off } or nil }
    else
      L("no route on screen")
    end
    -- PathLab's line to the same goal (PathlabAPI.GetLine, read-only), compared point by point with ours
    if PathlabAPI and PathlabAPI.GetLine then
      local okp, pl = pcall(PathlabAPI.GetLine)
      if okp and pl and pl.map == map then
        local ours = GN.lastRoute and GN.lastRoute.points or {}
        local function segDist(px, py, ax, ay, bx, by)
          local dx, dy = bx - ax, by - ay
          local l2 = dx * dx + dy * dy
          local u = l2 > 0 and ((px - ax) * dx + (py - ay) * dy) / l2 or 0
          if u < 0 then u = 0 elseif u > 1 then u = 1 end
          local qx, qy = ax + dx * u, ay + dy * u
          return sqrt((px - qx) ^ 2 + (py - qy) ^ 2)
        end
        local function toLine(px, py, xs, ys, n)
          local best = math.huge
          for i = 1, n - 1 do
            local d = segDist(px, py, xs[i], ys[i], xs[i + 1], ys[i + 1])
            if d < best then best = d end
          end
          return n == 1 and sqrt((px - xs[1]) ^ 2 + (py - ys[1]) ^ 2) or best
        end
        local ox, oy = {}, {}
        for i, q in ipairs(ours) do ox[i], oy[i] = q.x, q.y end
        L("PathLab line: %d points, %.0f yd to go%s%s (ours: %s yd, %d points)", pl.n, pl.length, pl.stale and ", stale" or "", "", route and route.length and format("%.0f", route.length) or "none", #ours)
        local plmax, plsum, ourmax, oursum = 0, 0, 0, 0
        if #ours > 0 then
          for i = 1, pl.n do local d = toLine(pl.x[i], pl.y[i], ox, oy, #ours) plsum = plsum + d if d > plmax then plmax = d end end
          for i = 1, #ours do local d = toLine(ox[i], oy[i], pl.x, pl.y, pl.n) oursum = oursum + d if d > ourmax then ourmax = d end end
          L("distance of PathLab's points from our line: max %.1f yd, mean %.1f; of our points from PathLab's line: max %.1f yd, mean %.1f", plmax, plsum / pl.n, ourmax, oursum / #ours)
        end
        L("PathLab points (index, map coordinates | world x y | tile triangle | our polygons under it: z, W water, S steep, C cliff | off our line):")
        local plp = {}
        for i = 1, pl.n do
          local flags = {}
          if Mesh.Has(map) then
            for _, c in ipairs(Mesh.Candidates(map, pl.x[i], pl.y[i], nil, 0.3)) do
              local t, pp = Mesh.Of(map, c.gid)
              flags[#flags + 1] = format("%.1f%s%s%s", c.z, t and Mesh.Water(t, pp) and "W" or "", t and Mesh.Steep(t, pp) and "S" or "", t and Mesh.Cliff(t, pp) and "C" or "")
            end
          end
          local off = #ours > 0 and toLine(pl.x[i], pl.y[i], ox, oy, #ours) or 0
          plp[i] = { r1(pl.x[i]), r1(pl.y[i]), pl.tile[i] or false, pl.triangle[i] or false }
          L("  %d  map %s | world %.1f  %.1f | %s %s | %s | %.1f", i, GN.Zone(map, pl.x[i], pl.y[i]) or "?", pl.x[i], pl.y[i], tostring(pl.tile[i]), tostring(pl.triangle[i]), #flags > 0 and table.concat(flags, "/") or "NO MESH", off)
          if i % 8 == 0 then GN.Slice() end
        end
        rec.pathlab = { length = r1(pl.length), n = pl.n, points = plp, maxFromOurs = r1(plmax), maxOursFrom = r1(ourmax) }
      else
        L("PathLab line: %s", okp and (pl and "for another map" or "none (PathLab has no route right now)") or "error: " .. tostring(pl))
      end
    elseif PathlabAPI then
      L("PathLab line: not available (PathLab's Way.lua is the old one; /reload loads the new one)")
    else
      L("PathLab line: PathLab is not loaded")
    end
    rec.layerHistory = Overlay.WhyText(25)
    L("overlay layer history (what drew or removed each layer, newest last):")
    for line in rec.layerHistory:gmatch("[^\n]+") do L("  " .. line) end
    L("recent searches (newest last; ms = time until the route came back, exp = search steps, mem = KB of Lua memory the search used; Lua total now %.0f KB):", collectgarbage("count"))
    for _, p in ipairs(GN.perf or {}) do
      L("  %s %s  %d yd straight, route %s yd, %d ms, exp %s of limit %s (heuristic x%.2f), tiles %s, mem %d KB%s%s", p.at, p.ok and "ok" or tostring(p.reason), p.dist, tostring(p.len), p.ms, tostring(p.exp), tostring(p.limit), p.hw or 1, tostring(p.tiles), p.memKB or 0, p.cliffs and " (cliffs retry)" or "", p.climbed and " (climbs steep ground)" or "")
    end
    L("recent map clicks (what the click was turned into; zone = the same point in your current zone's map coordinates):")
    local shownClicks = 0
    local db0 = GN.DB().log
    for i = #db0, 1, -1 do
      local r = db0[i]
      if r.kind == "click" then
        L("  %s %s -> world %s, %s  zone %s  uiMap %s", tostring(r.at), tostring(r.surface), tostring(r.x), tostring(r.y), tostring(r.zone), tostring(r.uiMap))
        shownClicks = shownClicks + 1
        if shownClicks >= 4 then break end
      end
    end
    L("recent map pins (map the pin sits on, its position there, the zone under it, where Menethil Harbor lies on that map):")
    local shownPins = 0
    for i = #GN.DB().log, 1, -1 do
      local r = GN.DB().log[i]
      if r.kind == "pin" then
        L("  %s uiMap %s (%s) at %s, %s under %s -> world %s, %s ; Menethil on that map is %s, %s", tostring(r.at), tostring(r.uiMap), tostring(r.mapName), tostring(r.mu), tostring(r.mv), tostring(r.under), tostring(r.x), tostring(r.y), tostring(r.menethilU), tostring(r.menethilV))
        shownPins = shownPins + 1
        if shownPins >= 4 then break end
      end
    end
    L("pin events the client sent (a repeat within 0.3 s at the same spot starts no second route):")
    for _, e in ipairs(GN.Nav and GN.Nav.pinEvents or {}) do
      if e.cleared then L("  %s pin removed", e.at) else L("  %s pin on map %s at world %s, %s%s", e.at, tostring(e.map), tostring(e.x), tostring(e.y), e.repeated and "  (repeat, ignored)" or "") end
    end
    do
      local A = GN.Arrow
      if A then
        local now = GetTime()
        if A.last then L("arrow: showing (%s, %d yd)", A.last.mode, math.floor((A.last.dist or 0) + 0.5))
        elseif A.why then
          L("arrow: %s - %s%s", A.held and "held through a gap" or "hidden", A.WHY[A.why] or tostring(A.why), (not A.held and A.hiddenAt) and format(" (for %.0f s)", now - A.hiddenAt) or "")
        else L("arrow: not run yet") end
        local log = A.Log()
        if #log > 0 then
          L("arrow log (every change, newest last):")
          for i = max(1, #log - 11), #log do L("  %s", log[i]) end
        end
      end
    end
    if GN.Radar and GN.Radar.On() then
      local fills, walls, route, ready, masked, textures = GN.Radar.Drawn()
      L("radar: on, %d cells ready with %d contour lines and %d wall lines, %d route lines, %g pixels a yard, size %d, fill %g, walls %g, floors %g, contours %g, streets %g, view %+d east %+d north, edge fade %s (%d of %d textures masked)", ready, fills, walls, route, GN.Radar.Scale(), GN.Radar.Size(), GN.Radar.Fill(), GN.Radar.Walls(), GN.Radar.Floors(), GN.Radar.Contours(), GN.Radar.Streets(), (GN.Radar.GetPan()), select(2, GN.Radar.GetPan()), GN.Radar.FadeOn() and "on" or "off", masked, textures)
    end
    -- the walk so far if recording
    if Rec.Active() then L("walk recorder is running ('%s')", tostring(Rec.Name())) end
    local text = table.concat(out, "\n")
    rec.text = text
    local db = GN.DB()
    db.bad = db.bad or {}
    db.bad[#db.bad + 1] = rec
    while #db.bad > 20 do table.remove(db.bad, 1) end
    GN.Log("badroute", { map = map, x = rec.x, y = rec.y, facingCW = rec.facingCW, note = note, floorKnown = fs.known, routePoints = route and route.points and #route.points or 0, offRoute = rec.next and rec.next.dist })
    GN.ShowText("Grand Navigator: route info (Ctrl+A, Ctrl+C to copy; also saved)", text)
    P("route info saved (%d lines). It is in the copy window and in GrandNavigatorDB.bad: /reload so Claude can read it", #out)
  end, function(ok, err) if not ok then P("route info error: %s", tostring(err)) end end)
end

-- Slash commands -------------------------------------------------------------------------------------------------------------------
SLASH_GNDEBUG1, SLASH_GNDEBUG2 = "/debug", "/gndebug"
SlashCmdList["GNDEBUG"] = function() Debug.Toggle() end
SLASH_GNDIAG1, SLASH_GNDIAG2 = "/diag", "/gndiag"
SlashCmdList["GNDIAG"] = function() Debug.Diag() end
