-- Grand Navigator slash commands: /gn (and /grandnav). /diag and /debug live in Debug.lua; the buttons of the action bar call these same commands.
-- Everything that matters is written to GrandNavigatorDB (log, walks, paths, anchors, debug, diag) so the results can be checked offline.

local GN = GrandNavigator
local Overlay, Floor, Mesh, API, Test = GN.Overlay, GN.Floor, GN.Mesh, GN.API, GN.Test
local sqrt, floor, abs, max = math.sqrt, math.floor, math.abs, math.max

local L, LocKey = GN.L, GN.LocKey

local P = function(...) GN.Print(...) end
local D = P -- a diagnostic line for the author: it has no translation and is always in English
local function onOff(on) return on and L["on"] or L["off"] end
local function ONOFF(on) return on and L["ON"] or L["OFF"] end
local function r1(v) return floor(v * 10 + 0.5) / 10 end

-- Text popup (copyable) -------------------------------------------------------------------------------------------------------
local popup
function GN.ShowText(title, text)
  if not popup then
    local ok, f = pcall(CreateFrame, "Frame", "GrandNavigatorText", UIParent, "BasicFrameTemplateWithInset")
    if not ok then
      f = CreateFrame("Frame", "GrandNavigatorText", UIParent)
      local bg = f:CreateTexture(nil, "BACKGROUND")
      bg:SetAllPoints(); bg:SetTexture("Interface\\Buttons\\WHITE8X8"); bg:SetVertexColor(0.05, 0.05, 0.07, 0.96)
      local close = CreateFrame("Button", nil, f)
      close:SetSize(50, 18); close:SetPoint("TOPRIGHT", -6, -4)
      local ct = close:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      ct:SetPoint("CENTER"); GN.LocText(ct, "Close")
      close:SetScript("OnClick", function() f:Hide() end)
    end
    popup = f
    popup:SetSize(760, 500); popup:SetPoint("CENTER"); popup:SetFrameStrata("DIALOG")
    popup:EnableMouse(true); popup:SetMovable(true); popup:RegisterForDrag("LeftButton"); popup:SetClampedToScreen(true)
    popup:SetScript("OnDragStart", popup.StartMoving); popup:SetScript("OnDragStop", popup.StopMovingOrSizing)
    popup.title = popup:CreateFontString(nil, "OVERLAY", "GameFontNormal"); popup.title:SetPoint("TOP", 0, -6)
    local sf = CreateFrame("ScrollFrame", "GrandNavigatorTextScroll", popup, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 12, -30); sf:SetPoint("BOTTOMRIGHT", -32, 12)
    local eb = CreateFrame("EditBox", nil, sf)
    eb:SetMultiLine(true); eb:SetFontObject("ChatFontNormal"); eb:SetWidth(700); eb:SetHeight(400); eb:SetAutoFocus(false)
    pcall(eb.SetMaxLetters, eb, 2000000)
    eb:SetScript("OnEscapePressed", function() popup:Hide() end)
    eb:SetScript("OnTextChanged", function() if sf.UpdateScrollChildRect then sf:UpdateScrollChildRect() end end)
    sf:SetScrollChild(eb)
    popup.edit = eb
    if UISpecialFrames then table.insert(UISpecialFrames, "GrandNavigatorText") end
  end
  popup.title:SetText(title)
  popup.edit:SetText(text)
  popup.edit:HighlightText()
  popup:Show()
  popup.edit:SetFocus()
end

-- Helpers ------------------------------------------------------------------------------------------------------------------------
local function playerPoint()
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  return { map = map, x = x, y = y, player = true }
end

-- The waypoint set on the world map (the player's map pin), as a world point.
function GN.MapPin()
  if not (C_Map and C_Map.GetUserWaypoint) then return nil end
  local wp = C_Map.GetUserWaypoint()
  if not wp then return nil end
  local map, x, y = GN.World(wp.uiMapID, wp.position.x, wp.position.y)
  if map then return { map = map, x = x, y = y } end
end

local function parseTarget(args)
  local nums, flags = {}, {}
  for w in args:gmatch("%S+") do
    local n = tonumber(w)
    if n then nums[#nums + 1] = n else flags[#flags + 1] = w end
  end
  return nums, flags
end

local function optsFrom(flags)
  local o = {}
  for _, f in ipairs(flags) do
    local k, v = f:match("^(%w+)=([%d%.%-]+)$")
    if k then o[k] = tonumber(v)
    elseif f == "cliffs" then o.cliffs = true
    elseif f == "nodrops" then o.drops = false
    elseif f == "nowater" then o.noWater = true
    elseif f == "nosteep" then o.steepUp = false
    elseif f == "climb" then o.steepUp = GN.Search.STEEP_UP
    elseif f == "noaudit" then o.audit = false end
  end
  return o
end

-- The route options currently switched on in the bar, then the flags typed on top of them.
local function routeOpts(flags)
  local o = {}
  if Test.opts.cliffs then o.cliffs = true end
  if not Test.opts.drops then o.drops = false end
  if Test.opts.noWater then o.noWater = true end
  for k, v in pairs(optsFrom(flags or {})) do o[k] = v end
  return o
end

local function describe(res)
  if not res.ok then return "no route: " .. tostring(res.reason) .. (res.error and (" " .. res.error) or "") end
  local a = res.audit
  local s = format("%.0f yd (3D %.0f), %d points, %d polygons, %.0f ms, %d tiles, layers %d->%d%s%s",
    res.length, res.length3d, #res.points, #res.corridor, res.ms, res.tiles, res.fromLayers, res.toLayers,
    res.snapFrom > 0.5 and format(", start %.1f yd off the mesh", res.snapFrom) or "",
    res.snapTo > 0.5 and format(", goal %.1f yd off the mesh", res.snapTo) or "")
  if a then s = s .. "\n  audit: " .. GN.Audit.Summary(a) end
  if res.fromLayers > 1 and not res.floorKnown then s = s .. "\n  start floor unknown: cheapest layer used (see /gn floor)" end
  return s
end

local function show(name, res)
  if res.ok then
    Overlay.Set(name, res.points, { map = res.map })
    GN.lastRoute = res
  else
    Overlay.Clear(name)
  end
end

-- Commands --------------------------------------------------------------------------------------------------------------------
local C = {}
GN.Commands = C -- the command table, read by the offline checks that every command is in the help text and answers bad input without an error

function C.help()
  local S = GN.Say
  S("/gn opens Options. Commands:")
  S("  a [x y] | b [x y|pin]   set the first / last waypoint (your spot, coordinates, or your map pin)")
  S("  draw add|undo|clear|route|check|save N|load N|list   the waypoint path; check audits it against the mesh")
  S("  set a pin on the world map: autopath from you to the pin (remove the pin or /gn stop to end it)")
  S("  way [zone] x y [title]   route to a place by zone and map coordinates, e.g. /gn way Elwynn Forest 42.1 65.8 Goldshire (also /way when free)")
  S("  corpse [auto on|off|prep on|off]   route to your corpse (automatic when you release as a ghost; prep pre-bakes a loose path in the background);  arrive [N]   yards from the goal that count as arrived;  tolerance [N]   yards off the line before a new route;  tracker [on|off]   distance and time left;  arrow [on|off|unlock|lock|reset|shape [name]|party [on|off|size [name]]]   the direction arrow (shapes: flat, classic, dart, chevron, circle); party: arrows on the party portraits")
  S("  beacon [on|off|hud on|off|radius N|alpha N]   on-screen chevron pointing along the route")
  S("  quest [on|off|source auto|native|questie]   route to the focused quest when no other goal is set (on by default; Questie's data is used when installed)")
  S("  find [words]   search box for NPCs, enemies, rares, services, ammo vendors and places; Enter routes to the pick")
  S("  near repair|inn|flight|bank|auction|stable|battle|vendor|trainer|spirit [word]   route to the nearest of that service (places from QuestieDB); a word alone looks through every service")
  S("  silent [on|off]   silence routine chat output from Grand Navigator (explicit queries like /gn help still show)")
  S("  avoid [on|off]   skirt opposing-faction towns and guard hubs when routing (on by default)")
  S("  errors [clear]   the Lua errors the add-on caught in itself and kept going after")
  S("  style [fastest|balanced|next]   how routes trade length for roads and hills (balanced is the default)")
  S("  guard [on|off|share N]   the frame guard: how much of a frame searches may take (40% by default, at most 2.5 ms) and easing off after a hitch")
  S("  preload [on|off|now]   load the data of your continent during loading screens (on by default); now loads it here and says how long the client took")
  S("  options   open this addon's page in the game's Options (same as /gn)")
  S("  menu   open the quick menu at the cursor (also right-click the minimap button or arrow)")
  S("  look [solid|dots|dashes|next]   how route lines are drawn on the maps (solid is the default)")
  S("  ends [on|off]   dots at the two ends of a route on the world map (off by default; the route line is always drawn)")
  S("  why [n]   what drew or removed each overlay layer lately (use it when a route vanishes)")
  S("  info [note]   route info: position, facing, route and mesh around you, saved and opened for copying (/gn bad does the same)")
  S("  trip [x y] [go] [all] [noflight] [norides] [speed=N]   plan a trip with flights, boats, zeppelins, the tram, portals and teleports (no numbers: your map pin)")
  S("  go [x y [z]] [cliffs] [nodrops] [nowater] [climb] [inset=N] [swim=N]   route from you to coordinates (no numbers: your map pin)")
  S("  rec start [N] | stop | show N | list   record your walk (saved), compared with the mesh on stop")
  S("  test [all|verbose|list|group|words]   unified test suite: fast regression + edge cases by default, all tests, verbose output, one group, or matching words")
  S("  floor [N]   layers under you (lowest first), N forces one;  anchor   store your floor here;  track [on|off]")
  S("  mesh [yards|off] | labels on|off | clear | overlay | bar [show|hide|reset] | pos | status | cache N | log [n] | export | quick")
  S("  taxi   what the client says about flight paths now;  noflight | nozeppelin | noboat | notram | noteleport | nolift   switch a ride type off for the trip planner (nolift: routes);  help   this list")
  S("  diag (also /diag)   run every check and open the report;   debug (also /debug)   start recording, again to stop and open the log")
end

-- Route styles: the name as chat shows it and what each says to the player.
local STYLE_TEXT = {
  fastest = { LocKey("FASTEST"), LocKey("The shortest walk. Cuts across fields and goes straight over hills.") },
  balanced = { LocKey("BALANCED"), LocKey("Takes roads when they aren't much longer, and goes round steep hills. The default.") },
}
GN.STYLE_TEXT = STYLE_TEXT
-- The style in use as a coloured word for chat lines: fastest orange, balanced green.
local STYLE_COLOR = { fastest = "ffff8833", balanced = "ff55dd55" }
function GN.StyleTag(name)
  name = GN.Search.StyleName(name)
  local t = STYLE_TEXT[name]
  return format("|c%s%s|r", STYLE_COLOR[name] or "ffffffff", t and L[t[1]] or name:upper())
end
-- /gn style [fastest | balanced | next]: shows or sets the route style; a route being followed is planned again in the new one.
function C.style(args)
  local S = GN.Search
  local want = (args or ""):lower():match("^%s*(%S*)")
  if want == "next" then
    local cur = S.StyleName()
    for i, name in ipairs(S.STYLE_ORDER) do if name == cur then want = S.STYLE_ORDER[i % #S.STYLE_ORDER + 1] break end end
  end
  if want and want ~= "" then
    if want == "roads" then return P("the roads style is gone: Balanced already takes roads when they are not much longer (/gn style fastest | balanced)") end
    if not S.SetStyle(want) then return P("unknown style '%s': fastest or balanced", want) end
    local d = GN.Nav and GN.Nav.dest
    if d then GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end
  end
  local cur = S.StyleName()
  P("route style: %s. %s%s", GN.StyleTag(cur), L[STYLE_TEXT[cur][2]], (want and want ~= "") and "" or "  (/gn style fastest | balanced)")
  if want and want ~= "" and GN.Nav and GN.Nav.dest then P("the route is planned again in this style") end
end

-- /gn look [solid | dots | dashes | next]: how the route lines are drawn (saved).
local LOOK_TEXT = { solid = LocKey("unbroken lines"), dots = LocKey("small round beads"), dashes = LocKey("thicker rectangles with gaps") }
function C.look(args)
  local O = GN.Overlay
  local want = (args or ""):lower():match("^%s*(%S*)")
  if want == "next" then
    local cur = O.Look()
    for i, name in ipairs(O.LOOKS) do if name == cur then want = O.LOOKS[i % #O.LOOKS + 1] break end end
  end
  if want and want ~= "" and not O.SetLook(want) then return P("unknown look '%s': solid, dots or dashes", want) end
  local cur = O.Look()
  P("route lines: %s (%s)%s", cur, L[LOOK_TEXT[cur]], (want and want ~= "") and "" or "  (/gn look solid | dots | dashes)")
end

-- /gn ends [on|off]: the dots at the ends of a route on the world map (off by default; the minimap keeps its own).
function C.ends(args)
  local O = GN.Overlay
  local want = (args or ""):lower():match("^%s*(%S*)")
  if want == "on" or want == "off" then O.SetWorldEnds(want == "on")
  elseif want ~= "" then return P("ends: on or off") end
  P("dots at the ends of a route on the world map: %s%s", onOff(O.WorldEnds()), want ~= "" and "" or "  (/gn ends on | off)")
end

function C.menu() if GN.Menu then GN.Menu.Open() end end
-- /gn options: the page in the game's Options (under AddOns) with the arrow, routing, beacon, trip, performance and tool settings
function C.options() if GN.Options then GN.Options.Open() end end
-- /gn silent [on|off]: suppresses routine chat output from Grand Navigator
function C.silent(args)
  local w = (args or ""):lower():match("^%s*(%S*)")
  if w == "on" then GN.SetSilent(true)
  elseif w == "off" then GN.SetSilent(false)
  elseif w ~= "" then return GN.Say("silent: on or off (/gn silent on|off)") end
  GN.Say("silent mode: %s (routine chat output is %s)", ONOFF(GN.SilentOn()), GN.SilentOn() and L["hidden"] or L["shown"])
end
-- /gn avoid [on|off]: skirt opposing-faction towns and guard hubs when routing
function C.avoid(args)
  local H = GN.Hazards
  if not H then return end
  local w = (args or ""):lower():match("^%s*(%S*)")
  if w == "on" then H.SetOn(true)
  elseif w == "off" then H.SetOn(false)
  elseif w ~= "" then return GN.Say("avoid: on or off (/gn avoid on|off)") end
  GN.Say("avoid enemy towns: %s", ONOFF(H.On()))
end
-- /gn test [all | verbose | list | data | engine | jobs | nav | api | trip | edge | options | report | env | game | words]: unified testing (tools/AutoTest.lua).
function C.test(args)
  local word = (args or ""):lower():match("^%s*(.-)%s*$")
  if not GN.Auto then return end
  if word == "list" then return GN.Auto.List() end
  GN.Auto.Run(word)
end

function C.status()
  local map = GN.PlayerWorld()
  local n, polys = Mesh.Loaded(map or 0)
  local out = {}
  local function L(...) out[#out + 1] = format(...) end
  L("Grand Navigator status  %s", date("%Y-%m-%d %H:%M:%S"))
  L("v%s  map %s  mesh data: %s  tiles in memory: %d (%d polygons, cap %d)  Lua memory: %.1f MB", GN.version, tostring(map), tostring(map and Mesh.Has(map)), n, polys, Mesh.maxTiles, collectgarbage("count") / 1024)
  local f, cal = GN.FrameInfo()
  L("axis frame %d (%s), floor: %s", f, cal and "confirmed against the map" or "not yet confirmed", Floor.state.known and format("known z %.1f (%s)", Floor.state.z or 0, Floor.state.how) or format("%s, %d layers", Floor.state.how, Floor.state.layers or 0))
  L("%d waypoints, cliffs %s, drops %s, avoid water %s", #Test.wps, tostring(Test.opts.cliffs), tostring(Test.opts.drops), tostring(Test.opts.noWater))
  if GN.Debug and GN.Debug.StatusLines then for _, line in ipairs(GN.Debug.StatusLines()) do out[#out + 1] = line end end
  GN.ShowText(GN.L["Grand Navigator: status (Ctrl+A, Ctrl+C to copy)"], table.concat(out, "\n"))
end

function C.pos()
  local map, x, y = GN.PlayerWorld()
  if not map then return P("no position from the map API") end
  local ua, ub, uc, ud = GN.UnitPositionRaw()
  P("you are at map coordinates %s", GN.Zone(map, x, y) or L["unknown"])
  D("map %s  x %.2f  y %.2f   (UnitPosition: %s %s %s %s)", tostring(map), x, y, tostring(ua and r1(ua)), tostring(ub and r1(ub)), tostring(uc), tostring(ud))
  local r, c = Mesh.TileOf(x, y)
  D("tile %d_%d  data: %s", r, c, tostring(Mesh.HasTile(map, r, c)))
  if Mesh.Has(map) then
    GN.Run(function()
      local layers = Mesh.Layers(Mesh.Candidates(map, x, y, nil, Floor.SNAP))
      if #layers == 0 then return P("no mesh under you (nearest within %d yd: none)", Floor.SNAP) end
      for i, l in ipairs(layers) do D("  layer %d: z %.1f  (%d polygons)", i, l.z, #l.cands) end
    end)
  end
end

function C.floor(args)
  local n = tonumber(args)
  local map, x, y = GN.PlayerWorld()
  if not map then return P("no position") end
  GN.Run(function()
    Floor.Update(map, x, y)
    if n then
      local ok, err = Floor.Force(n)
      if not ok then return P("cannot: %s", err) end
      P("floor forced to layer %d (z %.1f)", n, Floor.state.z or 0)
      return
    end
    local layers = Floor.Layers()
    local s = Floor.state
    P("floor: %s (%s), %d layer(s) here", s.known and L["known"] or L["ambiguous"], s.how, #layers)
    for i, l in ipairs(layers) do D("  %d: z %.1f %s", i, l.z, l.current and L["<- you"] or "") end
  end)
end

function C.track(args)
  Floor.want = args ~= "off"
  P("floor tracking %s (samples your position 4 times a second to follow which layer you are on)", onOff(Floor.want))
end

function C.anchor()
  local s = Floor.state
  if not (s.map and s.known and s.z) then return P("floor not known: use /gn floor N first") end
  GN.Anchors.Add(s.map, s.x, s.y, s.z, 12)
  P("anchor stored at %.0f, %.0f z %.1f (12 yd)", s.x, s.y, s.z)
end

function C.stop() GN.Nav.Stop() end

-- Goals besides the map pin (tools/Goals.lua) ----------------------------------------------------------------------------------------
-- /gn way [zone] x y [title]: a place by zone name and map coordinates (also /way when no other add-on owns it)
function C.way(args)
  local ok, text, same = GN.Goals.Way(args)
  if not ok then return P(text) end
  if same then return P("way: %s is where you are already going", text) end
  P("way: routing to %s (/gn stop to cancel)", text)
end

-- /gn corpse [auto on|off]: route to your corpse; the automatic route when you release is on by default
function C.corpse(args)
  local word, value = (args or ""):lower():match("^%s*(%S*)%s*(%S*)")
  if word == "auto" then
    if value == "on" or value == "off" then GN.Goals.SetCorpseAuto(value == "on") end
    return P("corpse: the automatic route after you release is %s (/gn corpse auto on|off)", onOff(GN.Goals.CorpseAuto()))
  end
  if word == "prep" then
    if value == "on" or value == "off" then GN.Goals.SetCorpsePrep(value == "on") end
    local c = GN.Goals.CorpseCache()
    local warm = c and c.route and format(L[", cached %.0f yd route ready"], c.route.length or 0) or ""
    return P("corpse: loose background pre-caching is %s%s (/gn corpse prep on|off)", onOff(GN.Goals.CorpsePrepOn()), warm)
  end
  local ok, why = GN.Goals.Corpse()
  if not ok then return P("corpse: " .. why) end
  P(why == "cached" and "corpse: instant loose route ready to your body (/gn stop to cancel)" or "corpse: routing to your body (/gn stop to cancel)")
end

-- /gn quest [on|off|source auto|native|questie]: route to the focused quest now, or set how the focused quest is followed (tools/Quest.lua)
function C.quest(args)
  local Q = GN.Quest
  local word, value = (args or ""):lower():match("^%s*(%S*)%s*(%S*)")
  if word == "on" or word == "off" then
    Q.SetOn(word == "on")
    return P("quest: following the focused quest is %s", onOff(Q.On()))
  elseif word == "source" then
    if value ~= "" and not Q.SetSource(value) then return P("quest: source is auto, native (the game's own pins) or questie") end
    return P("quest: places come from %s (/gn quest source auto|native|questie)", Q.Source())
  end
  local id = Q.Focused()
  if not id then return P("quest: no quest is focused (focus one in the Questie tracker or the quest log)") end
  local ok, res = Q.Go(id, true)
  if not ok then return P("quest: " .. tostring(res)) end
  P("quest: routing to %s (%s; /gn stop to cancel)", GN.Goals.ShownTitle(res.title), L[res.how])
end

-- /gn near <kind> [word]: the nearest repair vendor, inn, flight master... and a route to it (tools/Services.lua)
function C.near(args)
  local S = GN.Services
  local text = (args or ""):match("^%s*(.-)%s*$")
  if text == "" then
    return P("near: %s, or a word from a name (for example /gn near trainer mining)", table.concat(S.ORDER, ", "))
  end
  if not S.Ready() then P("near: reading the service NPCs from QuestieDB (first time only)") end
  S.Go(text)
end

-- /gn find [words]: the search box (tools/Spotlight.lua)
function C.find(args)
  GN.Spotlight.Open((args or ""):match("^%s*(.-)%s*$"))
end

-- /gn errors [clear]: the Lua errors the add-on caught in itself (it keeps working after one; this is where they are listed)
function C.errors(args)
  local word = (args or ""):lower():match("^%s*(%S*)")
  if word == "clear" then
    GN.errors, GN.errorCount = {}, 0
    GN.DB().errors = nil
    return P("errors: cleared")
  end
  local list = GN.errors or {}
  P("errors: %d caught since load (%d different)%s", GN.errorCount or 0, #list, #list == 0 and L["; nothing to show"] or "")
  for _, e in ipairs(list) do D("  %s %s x%d: %s", e.at, e.name, e.count, e.msg) end
  local saved = GN.DB().errors
  if #list == 0 and saved and #saved > 0 then
    P("from earlier sessions:")
    for _, e in ipairs(saved) do D("  %s %s x%s (v%s): %s", tostring(e.at), tostring(e.name), tostring(e.count), tostring(e.v), tostring(e.msg)) end
  end
  if #list > 0 or (saved and #saved > 0) then P("(/gn errors clear forgets them; send them with /gn info, which includes them)") end
end

-- /gn tracker [on|off]: the line under the bar with the yards and time left (on by default)
function C.tracker(args)
  local v = (args or ""):lower():match("^%s*(%S*)")
  if v == "on" or v == "off" then GN.Goals.SetTracker(v == "on") end
  P("tracker: the line with the distance and time left is %s (/gn tracker on|off)", onOff(GN.Goals.TrackerOn()))
end

-- /gn guard [on|off|share N]: the frame guard. On (the default), work done over several frames (searches) takes N percent of a frame as the game runs it
-- (40 by default, 5 to 100), never more than 2.5 ms, and eases off after a hitch; off, it tops a frame up to 20 ms (still never more than 2.5 ms).
function C.guard(args)
  local v, rest = (args or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
  if v == "on" or v == "off" then GN.SetGuard(v == "on")
  elseif v == "share" then
    local n = tonumber(rest)
    if not n then return P("guard: share needs a number of percent (%d to %d), for example /gn guard share 25", GN.JOB_SHARE_MIN * 100, GN.JOB_SHARE_MAX * 100) end
    GN.SetJobShare(n / 100)
  end
  local scale, hitches, base, budget = GN.GuardInfo()
  P("guard: the frame guard is %s; jobs take %d%% of a frame (/gn guard on|off|share N); %.1f ms now (the game costs %.1f ms a frame, budget scale %.2f, %d hitches)",
    onOff(GN.GuardOn()), math.floor(GN.JobShare() * 100 + 0.5), budget, base, scale, hitches)
end

-- /gn preload [on|off|now]: whether the data addons of the continent are loaded while a loading screen hides the load (tools/../Preload.lua). `now` loads them for the
-- continent the player stands on and says how long the client took.
function C.preload(args)
  local PL = GN.Preload
  local v = (args or ""):lower():match("^%s*(%S*)")
  if v == "on" or v == "off" then PL.SetOn(v == "on")
  elseif v == "now" then
    local map = GN.PlayerWorld()
    if not map then return P("preload: the client gives no position for you right now") end
    local names = PL.Now(map)
    local ms = 0
    local loads = GN.prof.loads
    for i = #loads - #names + 1, #loads do ms = ms + loads[i].ms end
    return P("preload: map %s: %s", tostring(map), #names > 0 and string.format(L["%d data addons loaded in %.0f ms (%s)"], #names, ms, table.concat(names, ", ")) or L["nothing left to load (it was loaded already, or the map has no data)"])
  end
  P("preload: the data of your continent is loaded during loading screens: %s (/gn preload on|off|now)", onOff(PL.On()))
end

-- /gn arrow [on|off|unlock|lock|reset|shape [name]|party [on|off|size [name]]]: the direction arrow (tools/Arrow.lua) and the party arrows (tools/Party.lua)
function C.arrow(args)
  local A = GN.Arrow
  local v, rest, rest2 = (args or ""):lower():match("^%s*(%S*)%s*(%S*)%s*(%S*)")
  if v == "on" or v == "off" then A.SetOn(v == "on")
  elseif v == "party" then
    local names = {}
    for _, e in ipairs(GN.Party.SCALES) do names[#names + 1] = e[1] end
    if rest == "size" then
      if rest2 ~= "" and not GN.Party.SetScale(rest2) then return P("arrow: party arrow sizes are %s", table.concat(names, ", ")) end
      return P("arrow: the party arrows are %s (/gn arrow party size %s)", GN.Party.Scale(), table.concat(names, "|"))
    end
    if rest == "on" or rest == "off" then GN.Party.SetOn(rest == "on") end
    return P("arrow: the arrows on the party portraits are %s, size %s (/gn arrow party on|off|size)", onOff(GN.Party.On()), GN.Party.Scale())
  elseif v == "shape" then
    local names = {}
    for _, e in ipairs(A.SHAPES) do names[#names + 1] = e[1] end
    if rest ~= "" and not A.SetShape(rest) then return P("arrow: shapes are %s", table.concat(names, ", ")) end
    return P("arrow: shape is %s (/gn arrow shape %s)", A.Shape(), table.concat(names, "|"))
  elseif v == "unlock" then A.Unlock(true); return P("arrow: drag it where you want it, then /gn arrow lock")
  elseif v == "lock" then A.Unlock(false)
  elseif v == "reset" then A.Reset(); return P("arrow: back at the top of the screen") end
  P("arrow: the direction arrow is %s (/gn arrow on|off|unlock|lock|reset|shape|party)", onOff(A.On()))
end

-- /gn arrive [yards]: how close to the goal counts as arrived
function C.arrive(args)
  local G = GN.Goals
  if (args or "") ~= "" then
    local ok, v = G.SetArrive(args)
    if not ok then return P("arrive: %s (%d to %d yards)", L[tostring(v)], G.ARRIVE_MIN, G.ARRIVE_MAX) end
  end
  P("arrive: a route ends %d yards from its goal (%d to %d: /gn arrive N)", GN.Nav.ARRIVE, G.ARRIVE_MIN, G.ARRIVE_MAX)
end

-- /gn tolerance [yards]: how far off the drawn line you may walk before the route is planned again
function C.tolerance(args)
  local G = GN.Goals
  if (args or "") ~= "" then
    local ok, v = G.SetTolerance(args)
    if not ok then return P("tolerance: %s (%d to %d yards)", L[tostring(v)], G.OFF_MIN, G.OFF_MAX) end
  end
  P("tolerance: a new route is planned %d yards off the line (%d to %d: /gn tolerance N; a wider setting follows less strictly)", GN.Nav.OFF, G.OFF_MIN, G.OFF_MAX)
end

function C.why(args)
  local text = Overlay.WhyText(tonumber(args) or 30)
  P("layer history (newest last; set = drawn, clear = removed, with the file and line that asked):")
  for line in text:gmatch("[^\n]+") do D("  " .. line) end
end

function C.info(args) GN.Debug.RouteInfo(args) end
C.bad = C.info -- the old name still works

function C.go(args)
  local nums, flags = parseTarget(args)
  local from = playerPoint()
  if not from then return P("no position") end
  local to
  if #nums >= 2 then to = { map = from.map, x = nums[1], y = nums[2], z = nums[3] } else to = GN.MapPin() end
  if not to then return P("usage: /gn go x y [z]  (or set a waypoint on the world map)") end
  if #flags == 0 then return GN.Nav.GoTo(to.map, to.x, to.y, to.z) end
  Floor.want = true
  API.Route(from, to, routeOpts(flags), function(res)
    P("go: " .. describe(res))
    show("route", res)
  end)
end

-- Trips: walking, flight paths, boats, zeppelins, the tram and portals ---------------------------------------------------------------
function C.trip(args)
  local nums, flags = parseTarget(args)
  local from = playerPoint()
  if not from then return P("no position") end
  local to
  if #nums >= 2 then to = { map = from.map, x = nums[1], y = nums[2], z = nums[3] } else to = GN.MapPin() end
  if not to then return P("usage: /gn trip [x y] [go] [all] [noflight] [norides] [speed=N]  (no numbers: your map pin, which may be on another continent)") end
  local TR = GN.Transport
  if not (TR and TR.Has()) then return P("trip: the transport data (TransportData.lua) is not loaded") end
  local o, go = {}, false
  for _, f in ipairs(flags) do
    local k, v = f:match("^(%w+)=([%d%.]+)$")
    if k == "speed" then o.speed = tonumber(v)
    elseif f == "go" then go = true
    elseif f == "all" then o.allKnown = true
    elseif f == "noflight" then o.noFlight = true
    elseif f == "norides" then o.noRides = true end
  end
  TR.Refresh()
  TR.Trip(from, to, o, function(res)
    if not res.ok then return P("trip: no trip found (%s)", tostring(res.reason)) end
    local assumed = res.assumed and #res.assumed > 0 and format(L["; flight masters on %s are assumed available until you open a flight map there"], TR.MapNames(res.assumed)) or ""
    P("trip: about %s in all (walking %.1f yd/s%s)", TR.Clock(res.seconds), res.speed, assumed)
    for _, line in ipairs(TR.Describe(res)) do P("  " .. line) end
    GN.trip = res
    if go then TR.Follow(res) end
  end)
end

-- What the client says about flight paths right now (works with the flight master's map open or shut): /gn taxi
function C.taxi()
  local TR = GN.Transport
  local E = Enum and Enum.FlightPathState
  D("C_TaxiMap: %s, Enum.FlightPathState: %s, taxi map open: %s", tostring(C_TaxiMap and C_TaxiMap.GetAllTaxiNodes ~= nil), tostring(E ~= nil), tostring(NumTaxiNodes and NumTaxiNodes() or 0))
  for _, ui in ipairs({ 1414, 1415 }) do
    local ok, list = pcall(C_TaxiMap and C_TaxiMap.GetAllTaxiNodes or function() end, ui)
    local by, n = {}, 0
    if ok and type(list) == "table" then for _, nd in ipairs(list) do n = n + 1; by[tostring(nd.state)] = (by[tostring(nd.state)] or 0) + 1 end end
    local parts = {}
    for k, v in pairs(by) do parts[#parts + 1] = k .. "=" .. v end
    D("uiMap %d: %s, %d nodes (state:count) %s", ui, ok and "ok" or "error", n, table.concat(parts, " "))
  end
  -- the same list asked per zone map: Elwynn, Dun Morogh, Westfall, Durotar, the continents
  if C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap then
    for _, ui in ipairs({ 1429, 1426, 1436, 1411, 1414, 1415 }) do
      local ok, list = pcall(C_TaxiMap.GetTaxiNodesForMap, ui)
      local n, st = 0, {}
      if ok and type(list) == "table" then for _, nd in ipairs(list) do n = n + 1; st[#st + 1] = tostring(nd.state) end end
      D("GetTaxiNodesForMap %d: %s, %d nodes %s", ui, ok and "ok" or "error", n, table.concat(st, ",", 1, math.min(#st, 8)))
      if ui == 1429 and ok and type(list) == "table" then
        -- every field of the first nodes, and how many have each value of any flag-like field
        for k = 1, math.min(#list, 3) do
          local parts = {}
          for key, v in pairs(list[k]) do parts[#parts + 1] = tostring(key) .. "=" .. (type(v) == "table" and "{x=" .. tostring(v.x) .. ",y=" .. tostring(v.y) .. "}" or tostring(v)) end
          table.sort(parts)
          D("  node %d: %s", k, table.concat(parts, " "))
        end
        local tally = {}
        for _, nd in ipairs(list) do for key, v in pairs(nd) do if type(v) == "boolean" or key == "state" or key == "slotIndex" then local t = key .. "=" .. tostring(v); tally[t] = (tally[t] or 0) + 1 end end end
        local tl = {}
        for t, c in pairs(tally) do tl[#tl + 1] = t .. " x" .. c end
        table.sort(tl)
        D("  flags: %s", table.concat(tl, "  "))
      end
    end
  else
    D("C_TaxiMap.GetTaxiNodesForMap does not exist in this client")
  end
  local known = 0
  for _ in pairs(TR.Known()) do known = known + 1 end
  D("stored as discovered: %d (Reachable=%s Current=%s)", known, E and tostring(E.Reachable) or "?", E and tostring(E.Current) or "?")
end

-- Test switches for the trip planner: /gn noflight, /gn nozeppelin, /gn noboat, /gn notram, /gn noteleport; /gn nolift stops routes riding lifts
local RIDE_SWITCH = { -- what is said when a kind is switched off, and on again
  flight = { LocKey("flights are OFF for the trip planner"), LocKey("flights are allowed again for the trip planner") },
  zeppelin = { LocKey("zeppelins are OFF for the trip planner"), LocKey("zeppelins are allowed again for the trip planner") },
  boat = { LocKey("boats are OFF for the trip planner"), LocKey("boats are allowed again for the trip planner") },
  tram = { LocKey("trams are OFF for the trip planner"), LocKey("trams are allowed again for the trip planner") },
  teleport = { LocKey("teleports are OFF for the trip planner"), LocKey("teleports are allowed again for the trip planner") },
  lift = { LocKey("lifts are OFF for the trip planner"), LocKey("lifts are allowed again for the trip planner") },
}
for _, k in ipairs({ "flight", "zeppelin", "boat", "tram", "teleport", "lift" }) do
  C["no" .. k] = function()
    local off = GN.Transport.Toggle(k)
    P(RIDE_SWITCH[k][off and 1 or 2])
  end
end

-- The waypoint path ----------------------------------------------------------------------------------------------------------------
function C.a(args)
  local nums = parseTarget(args)
  if #nums >= 2 then Test.SetEnd("a", nums[1], nums[2]) else Test.SetEnd("a") end
end

function C.b(args)
  local nums = parseTarget(args)
  if #nums >= 2 then return Test.SetEnd("b", nums[1], nums[2]) end
  if args:find("pin") then
    local pin = GN.MapPin()
    if not pin then return P("no map pin: set a waypoint on the world map first") end
    return Test.SetEnd("b", pin.x, pin.y)
  end
  Test.SetEnd("b")
end

function C.draw(args)
  local sub, rest = args:match("^(%S*)%s*(.-)$")
  if sub == "start" or sub == "clear" then return Test.Clear() end
  if sub == "undo" then return Test.Undo() end
  if sub == "add" or sub == "" then return Test.Here() end
  if sub == "check" then return Test.Check() end
  if sub == "route" then Test.Recompute(); return P("routing %d waypoints", #Test.wps) end
  if sub == "save" then return Test.Save(rest) end
  if sub == "load" then return Test.Load(rest) end
  if sub == "list" then
    local names = Test.Names()
    if #names == 0 then return P("no saved paths") end
    for _, k in ipairs(names) do P("  %s (%d waypoints)", k, #GN.DB().paths[k].points) end
    return
  end
  P("/gn draw add|undo|clear|route|check|save N|load N|list")
end

-- Walk recorder ----------------------------------------------------------------------------------------------------------------
function C.rec(args)
  local sub, rest = args:match("^(%S*)%s*(.-)$")
  local db = GN.DB()
  if sub == "start" then
    local name = GN.Rec.Start(rest)
    return P("recording '%s' (every 0.5 s); /gn rec stop to finish", name)
  elseif sub == "stop" then
    if not GN.Rec.Stop() then return P("not recording") end
    return
  elseif sub == "show" and db.walks[rest] then
    local pts = {}
    for i, s in ipairs(db.walks[rest].samples) do pts[i] = { x = s[2], y = s[3], z = s[7] or 0 } end
    Overlay.Set("walk", pts, { map = db.walks[rest].map, dots = false, thick = 2 })
    return P("showing '%s'", rest)
  elseif sub == "list" then
    for k, v in pairs(db.walks) do P("  %s (%d samples)", k, #v.samples) end
    return
  end
  P("/gn rec start [name] | stop | show name | list")
end

-- Display toggles -------------------------------------------------------------------------------------------------------------
function C.labels(args) Overlay.labels = args ~= "off"; P("point labels %s", onOff(Overlay.labels)) end
function C.mesh(args)
  args = args or ""
  local n = tonumber(args:match("%d+%.?%d*"))
  if args:find("off") then Overlay.mesh = nil
  else
    Overlay.mesh = n or Overlay.mesh or 45
    if args:find("tri") then Overlay.meshStyle = "tri" elseif args:find("outline") then Overlay.meshStyle = "outline" end
    if args:find("all") then Overlay.meshAll = true elseif args:find("own") then Overlay.meshAll = false end
  end
  if Overlay.mesh then P("mesh view on, %d yd, style %s%s (/gn mesh off | N | tri | outline | all | own)", Overlay.mesh, tostring(Overlay.meshStyle or "outline"), Overlay.meshAll and L[", all layers"] or "")
  else P("mesh view off") end
  Overlay.Refresh()
end
function C.clear() GN.Reset() end
function C.beacon(args)
  local B = GN.Beacon
  if not B then return P("beacon module not loaded") end
  local a, b = (args or ""):lower():match("^%s*(%S*)%s*(%S*)")
  if a == "on" then B.SetOn(true); return P("beacon: ON") end
  if a == "off" then B.SetOn(false); return P("beacon: OFF") end
  if a == "hud" then
    if b == "on" then B.SetHud(true) elseif b == "off" then B.SetHud(false) else B.SetHud(not B.HudOn()) end
    return P("beacon HUD ring: %s", ONOFF(B.HudOn()))
  end
  if a == "radius" then
    local ok, v = B.SetRadius(b)
    if not ok then return P("beacon radius: %s (%d..%d)", L[tostring(v)], B.RADIUS_MIN, B.RADIUS_MAX) end
    return P("beacon HUD radius: %d px", v)
  end
  if a == "alpha" then
    local ok, v = B.SetAlpha(b)
    if not ok then return P("beacon alpha: %s (0.1..1.0)", L[tostring(v)]) end
    return P("beacon HUD alpha: %.2f", v)
  end
  P("beacon: %s (HUD ring %s, radius %d px, alpha %.2f)", ONOFF(B.On()), ONOFF(B.HudOn()), B.Radius(), B.Alpha())
end

function C.overlay() Overlay.Retry(); P("overlay restarted") end
function C.cache(args)
  local n = tonumber(args)
  if n and n >= 2 then Mesh.maxTiles = n end
  P("tile cache: %d tiles", Mesh.maxTiles)
end

function C.bar(args)
  if args == "reset" then return GN.Bar.Reset() end
  if args == "show" then return GN.Bar.Show(true) end
  if args == "hide" then return GN.Bar.Show(false) end
  GN.Bar.Show()
end

function C.diag() GN.Debug.Diag() end
function C.debug() GN.Debug.Toggle() end

function C.log(args)
  local db = GN.DB()
  local n = tonumber(args) or 8
  for i = max(1, #db.log - n + 1), #db.log do
    local r = db.log[i]
    if r.kind == "route" then
      D("%d route %s %.0f,%.0f -> %.0f,%.0f  %s", i, r.at, r.from.x, r.from.y, r.to.x, r.to.y, r.ok and format("%.0f yd %d pts, audit %s", r.length, #r.points, r.audit and (r.audit.off .. "/" .. r.audit.samples .. " off") or "-") or tostring(r.reason))
    elseif r.kind == "testpath" then
      D("%d testpath %s %d waypoints, %s yd", i, r.at, #r.waypoints, tostring(r.length))
    else
      D("%d %s %s", i, r.kind, r.at)
    end
  end
  D("%d records; /reload or log out writes them to WTF\\...\\SavedVariables\\GrandNavigator.lua", #db.log)
end

function C.export()
  local current = GN.lastRoute
  if not (current and current.points) then return P("no route yet") end
  local lines = { format("-- Grand Navigator route, %d points, %.1f yd", #current.points, current.length) }
  for i, p in ipairs(current.points) do lines[#lines + 1] = format("%d  %.2f  %.2f  %.2f  %s", i, p.x, p.y, p.z, p.kind or "") end
  GN.ShowText(L["Grand Navigator: last route"], table.concat(lines, "\n"))
end

-- The five routes of the offline comparison (GN.SUITE), so every build can be re-run in the same places. (/gn test suite opens the full Suite window.)
function C.quick(args)
  local _, flags = parseTarget(args)
  local o = optsFrom(flags)
  o.log = true
  local map = 0
  D("suite (raw navmesh length in brackets):")
  for _, case in ipairs(GN.SUITE) do
    API.Route({ map = map, x = case[2][1], y = case[2][2] }, { map = map, x = case[3][1], y = case[3][2] }, o, function(res)
      if res.ok then
        D("  %s: %.0f yd [%d], %d pts, %.0f ms, audit %s", case[1], res.length, case[4], #res.points, res.ms, res.audit and (res.audit.off .. "/" .. res.audit.samples .. " off") or "-")
      else
        D("  %s: %s", case[1], tostring(res.reason))
      end
    end)
  end
end

function GN.Cmd(line)
  local cmd, args = (line or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" then cmd = "options" end
  local fn = C[cmd]
  if not fn then return GN.Say("unknown command '%s' (/gn help)", cmd) end
  local ok, err = pcall(fn, args)
  if not ok then GN.Say("error in /gn %s: %s", cmd, tostring(err)) end
end

SLASH_GRANDNAVIGATOR1, SLASH_GRANDNAVIGATOR2 = "/gn", "/grandnav"
SlashCmdList["GRANDNAVIGATOR"] = function(msg) GN.Cmd(msg) end

GN.On("PLAYER_LOGIN", function()
  local map = GN.PlayerWorld()
  P("v%s loaded. /gn opens Options (/gn help for commands). Mesh data for this map: %s", GN.version, tostring(map and Mesh.Has(map) or false))
end)
