-- Grand Navigator test suite: a list of hard routes run one after another from any two points in the world (not only from where you stand).
-- Each is planned the way the autopath plans it (a trip when rides beat walking, else a walk), drawn on the minimap and the maps, timed, and shown
-- to you with two buttons: Correct, or Incorrect with a note on what was wrong. When the list is done (or when you press Log) every result,
-- the time it took and the route points of the wrong ones are written as text to copy, and saved in GrandNavigatorDB.suite.

local GN = GrandNavigator
local Suite = {}
GN.Suite = Suite
local sqrt, floor, format = math.sqrt, math.floor, string.format
local clock = GN.clock

local WHITE = "Interface\\Buttons\\WHITE8X8"
local YELLOW = { 1, 0.82, 0.22 }

-- Where the routes go -----------------------------------------------------------------------------------------------------------
-- A place is a flight master's name (the first stop whose name starts with it) or { map, x, y, z, label }. Coordinates are the world frame
-- (x north, y west). walk = true forces a walk even when a trip would be faster.
local IF_TRAM = { 0, -4840, -1318, 501.9, "Ironforge, tram arrival" }
local WETLANDS_PIN = { 0, -3340, -1485, nil, "Wetlands pin" }
local CASES = {
  { "Leave walled-in Ironforge", "From the city flight master to the next zone: the city has one way out, the mountain above it is not walkable.", "Ironforge", "Menethil Harbor" },
  { "Ironforge tram exit to the Wetlands pin", "Walk only. The old routes climbed over the mountain behind Ironforge.", IF_TRAM, WETLANDS_PIN, walk = true },
  { "Stormwind to the Wetlands pin", "A trip: flights or boats, then a walk.", "Stormwind", WETLANDS_PIN },
  { "Stormwind to Darkshire", "Crossing water south of Elwynn is fine, flights too.", "Stormwind", "Darkshire" },
  { "Stormwind to Goldshire (short walk)", "A city walk of about a thousand yards.", "Stormwind", { 0, -9462, 64, nil, "Goldshire" }, walk = true },
  { "Stormwind to Lakeshire", "Across Elwynn into Redridge.", "Stormwind", "Lakeshire", walk = true },
  { "Ironforge to Thelsamar (walk)", "Out of the city, through Dun Morogh into Loch Modan.", "Ironforge", "Thelsamar", walk = true },
  { "Thelsamar to Menethil Harbor (walk)", "Loch Modan to the Wetlands on foot, a long overland route.", "Thelsamar", "Menethil Harbor", walk = true },
  { "Ironforge to Southshore", "Mountains between; flights or a long walk.", "Ironforge", "Southshore" },
  { "Southshore to Refuge Pointe", "Hillsbrad to Arathi.", "Southshore", "Refuge Pointe" },
  { "Sentinel Hill to Stormwind", "Westfall back to the city.", "Sentinel Hill", "Stormwind" },
  { "Thorium Point to Ironforge", "Searing Gorge: cliffs all round.", "Thorium Point", "Ironforge" },
  { "Morgan's Vigil to Lakeshire (walk)", "Burning Steppes down into Redridge.", "Morgan's Vigil", "Lakeshire", walk = true },
  { "Nethergarde Keep to Lakeshire", "Blasted Lands to Redridge.", "Nethergarde", "Lakeshire" },
  { "Booty Bay to Darkshire", "Stranglethorn to Duskwood, rides or a long walk.", "Booty Bay", "Darkshire" },
  { "Aerie Peak to Southshore", "The Hinterlands to Hillsbrad.", "Aerie Peak", "Southshore" },
  { "Light's Hope Chapel to Chillwind Camp", "Eastern to Western Plaguelands.", "Light's Hope", "Chillwind" },
  { "Stormwind to Auberdine", "Across the sea to Kalimdor: boats, flights, walks.", "Stormwind", "Auberdine" },
  { "Ironforge to Rut'theran Village", "Across the sea to Teldrassil.", "Ironforge", "Rut'theran" },
  { "Auberdine to Astranaar", "Darkshore to Ashenvale.", "Auberdine", "Astranaar" },
  { "Astranaar to Stonetalon Peak (walk)", "The walk that once searched for minutes.", "Astranaar", "Stonetalon Peak", walk = true },
  { "Stonetalon Peak to Nijel's Point", "Stonetalon to Desolace.", "Stonetalon Peak", "Nijel's Point" },
  { "Stonetalon Peak to Astranaar (walk)", "Stonetalon down to Ashenvale on foot.", "Stonetalon Peak", "Astranaar", walk = true },
  { "Ratchet to Booty Bay", "The boat between the two neutral ports is the only ride an Alliance player may take there.", "Ratchet", "Booty Bay" },
  { "Gadgetzan to Marshal's Refuge", "Tanaris to Un'Goro.", "Gadgetzan", "Marshal's Refuge" },
  { "Feathermoon Stronghold to Thalanaar", "Feralas, island to mainland.", "Feathermoon", "Thalanaar" },
  { "Theramore to Gadgetzan", "Dustwallow Marsh to Tanaris.", "Theramore", "Gadgetzan" },
  { "Everlook to Moonglade", "Winterspring to Moonglade.", "Everlook", "Moonglade" },
  { "Cenarion Hold to Gadgetzan", "Silithus to Tanaris.", "Cenarion Hold", "Gadgetzan" },
  { "Ratchet to Gadgetzan (walk)", "Barrens to Tanaris on foot, past a Horde town.", "Ratchet", "Gadgetzan", walk = true },
  { "Talonbranch Glade to Astranaar", "Felwood to Ashenvale.", "Talonbranch", "Astranaar" },
  -- The same hard routes as the other faction (f = "H" or "A" pretends to be that faction: only its flight masters, zeppelins and boats are used).
  { "Orgrimmar to Thunder Bluff (walk)", "Durotar, the Barrens and Mulgore on foot, long.", "Orgrimmar", "Thunder Bluff", walk = true, f = "H" },
  { "Orgrimmar to Undercity", "The zeppelin; an Alliance player never gets it.", "Orgrimmar", "Undercity", f = "H" },
  { "Undercity to Grom'gol", "Zeppelin to Stranglethorn.", "Undercity", "Grom'gol", f = "H" },
  { "Orgrimmar to Booty Bay", "Zeppelin to Grom'gol, then a flight or a walk.", "Orgrimmar", "Booty Bay", f = "H" },
  { "Crossroads to Ratchet (walk)", "A plain Barrens walk.", "Crossroads", "Ratchet", walk = true, f = "H" },
  { "Sun Rock Retreat to Crossroads (walk)", "Stonetalon to the Barrens on foot.", "Sun Rock", "Crossroads", walk = true, f = "H" },
  { "Tarren Mill to Hammerfall", "Hillsbrad to Arathi, Horde side.", "Tarren Mill", "Hammerfall", f = "H" },
  { "Undercity to Kargath", "Tirisfal to the Badlands.", "Undercity", "Kargath", f = "H" },
  { "Ratchet to Booty Bay", "The neutral boat: the same for both factions.", "Ratchet", "Booty Bay", f = "H" },
  { "Stormwind to Auberdine", "Alliance boats and flights are not Horde's: expect no trip, or a long way round.", { 0, -8833, 479, nil, "Stormwind" }, { 1, 6341, 557, nil, "Auberdine" }, f = "H" },
  { "Orgrimmar to Gadgetzan", "Starting in a Horde city: no Horde flights or zeppelins.", { 1, 1678, -4316, nil, "Orgrimmar" }, "Gadgetzan", f = "A" },
  { "Orgrimmar to Ratchet", "Starting in a Horde city, on foot or by the Alliance's own rides only.", { 1, 1678, -4316, nil, "Orgrimmar" }, "Ratchet", f = "A" },
  { "Gadgetzan to Ratchet", "Flights to the neutral port.", "Gadgetzan", "Ratchet", f = "H" },
}
Suite.cases = CASES

-- Stops are looked up for your faction: a Horde flight master is never a start or a goal for an Alliance player (and the other way round).
local function myFaction()
  local fg = GN.Global("UnitFactionGroup")
  local f = fg and fg("player")
  return f == "Horde" and "H" or f == "Alliance" and "A" or ""
end
local function cname(c) return (c.f == "H" and "[AS HORDE] " or c.f == "A" and "[AS ALLIANCE] " or "") .. c[1] end
local function node(name)
  local T = GN.Transport
  if not (T and T.Has and T.Has() and T.data) then return nil end
  local best
  local mine = Suite.faction or myFaction()
  for _, n in pairs(T.data.nodes) do
    if n[5]:sub(1, #name) == name and (n[6] == "" or mine == "" or n[6] == mine) and (not best or (best[6] ~= "" and n[6] == "")) then best = n end
  end
  if not best then return nil end
  return { map = best[1], x = best[2], y = best[3], z = best[4], label = best[5] }
end
local function resolve(p)
  if type(p) == "string" then return node(p) end
  return { map = p[1], x = p[2], y = p[3], z = p[4], label = p[5] }
end
local function place(p)
  if not p then return "?" end
  return format("%s (%d, %d)%s", p.label or "point", p.x, p.y, GN.ZoneTag and p.map == (GN.PlayerWorld()) and GN.ZoneTag(p.map, p.x, p.y) or "")
end

-- Running one -------------------------------------------------------------------------------------------------------------------
local token = 0
local function clearDrawing()
  if GN.Overlay then GN.Overlay.Clear("suite") end
  if GN.Transport and GN.Transport.ClearTrip then GN.Transport.ClearTrip() end
end

local function execute(c, done)
  local API, TR, O = GN.API, GN.Transport, GN.Overlay
  local rec = { t0 = clock(), faction = c.f }
  Suite.faction = c.f
  local a, b = resolve(c[3]), resolve(c[4])
  Suite.faction = nil
  if not (a and b) then rec.ok, rec.reason, rec.kind = false, "a stop of this test is not in the transport data", "none"; rec.ms = 0; return done(rec) end
  rec.a, rec.b = a, b
  rec.dist = a.map == b.map and sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) or nil
  local my = token
  local function fin()
    if my ~= token then return end
    rec.ms = clock() - rec.t0
    done(rec)
  end
  local function walk()
    API.Route({ map = a.map, x = a.x, y = a.y, z = a.z }, { map = b.map, x = b.x, y = b.y, z = b.z }, {}, function(res)
      if my ~= token then return end
      rec.kind, rec.ok, rec.reason, rec.length, rec.points = "walk", res.ok, res.reason == "error" and ("error: " .. tostring(res.error)) or res.reason, res.length, res.points
      rec.searchMs, rec.exp, rec.stitched, rec.ring, rec.climbed = res.ms, res.expansions, res.stitched, res.ring, res.climbed
      if res.ok and O then O.Set("suite", res.points, { map = a.map, color = YELLOW, dots = "ends", thick = 1.2, plain = true }) end
      fin()
    end)
  end
  local gp = a.map == b.map and GN.Gates and GN.Gates.Has(a.map) and GN.Gates.Plan(a.map, a, b)
  local far = a.map ~= b.map or rec.dist > 1200 or (gp and gp.length > 1200 and gp.length > 1.8 * rec.dist)
  if a.map == b.map and (c.walk or not far or not (TR and TR.Has and TR.Has())) then return walk() end
  TR.Refresh()
  TR.Trip({ map = a.map, x = a.x, y = a.y, z = a.z }, { map = b.map, x = b.x, y = b.y }, { faction = c.f }, function(res)
    if my ~= token then return end
    rec.tripMs = clock() - rec.t0
    if not res.ok then
      rec.tripFail = tostring(res.reason)
      if a.map == b.map then return walk() end
      rec.kind, rec.ok, rec.reason = "trip", false, tostring(res.reason)
      return fin()
    end
    local rides = false
    for _, l in ipairs(res.legs) do if l.kind ~= "walk" then rides = true end end
    local walkSec
    if a.map == b.map then
      local gp = GN.Gates and GN.Gates.Has(a.map) and GN.Gates.Plan(a.map, a, b)
      walkSec = (gp and gp.length or rec.dist * 1.35) / TR.Speed()
    end
    rec.tripSec, rec.walkSec = res.seconds, walkSec
    if a.map == b.map and not (rides and res.seconds < walkSec * 0.8) then return walk() end
    rec.kind, rec.ok, rec.legs, rec.walks = "trip", true, res.legs, {}
    TR.DrawTrip(res.legs, true, function(i, r)
      if my ~= token then return end
      if i then
        rec.walks[i] = { ok = r.ok, reason = r.reason, length = r.length, ms = r.ms, exp = r.expansions, stitched = r.stitched, points = r.points }
        if not r.ok then rec.ok = false; rec.reason = "walking leg " .. i .. ": " .. tostring(r.reason) end
      else
        fin()
      end
    end)
  end)
end

-- Text of a result ---------------------------------------------------------------------------------------------------------------
local function secs(ms) return format("%.1f s", (ms or 0) / 1000) end
local function clockText(s) s = floor(s + 0.5); return format("%d:%02d", floor(s / 60), s % 60) end

local function summary(rec)
  local out = {}
  local function L(...) out[#out + 1] = format(...) end
  L("From %s", place(rec.a))
  L("To   %s", place(rec.b))
  if rec.dist then L("Straight line %.0f yd", rec.dist) end
  if rec.kind == "none" then L("%s", rec.reason) return table.concat(out, "\n") end
  if rec.tripFail then L("Trip planner: no trip (%s), walked instead", rec.tripFail) end
  if rec.kind == "walk" then
    if rec.ok then
      L("WALK %.0f yd, search %s%s%s", rec.length, secs(rec.searchMs), rec.stitched and ", from the shortcut table" or "", rec.climbed and ", climbs steep ground" or "")
      if rec.exp then L("%d search steps%s", rec.exp, rec.ring and (", corridor ring " .. rec.ring) or "") end
    else
      L("NO WALKING ROUTE (%s), gave up after %s", tostring(rec.reason), secs(rec.searchMs or rec.ms))
    end
  else
    if rec.ok == false and not rec.legs then L("NO TRIP (%s)", tostring(rec.reason)) end
    if rec.legs then
      L("TRIP about %s%s", clockText(rec.tripSec or 0), rec.walkSec and (" (walking would be about " .. clockText(rec.walkSec) .. ")") or "")
      for i, l in ipairs(rec.legs) do
        local from, to = l.a.name or "start", l.b.name or "goal"
        local w = rec.walks and rec.walks[i]
        if l.kind == "walk" then
          L("  %d walk %s -> %s %s", i, from, to, w and (w.ok and format("%.0f yd (search %s)", w.length, secs(w.ms)) or ("NO ROUTE (" .. tostring(w.reason) .. ")")) or "(short)")
        else
          L("  %d %s %s -> %s about %s", i, l.kind, from, to, clockText(l.seconds or 0))
        end
      end
    end
  end
  L("Time to answer: %s%s", secs(rec.ms), rec.tripMs and (" (trip planning " .. secs(rec.tripMs) .. ")") or "")
  return table.concat(out, "\n")
end

local function routeText(rec)
  local pts = rec.points
  local lines = {}
  local function dump(label, p)
    if not p or #p == 0 then return end
    local step = math.max(1, floor(#p / 70))
    local s = {}
    for i = 1, #p, step do s[#s + 1] = format("%d,%d,%d", p[i].x, p[i].y, p[i].z or 0) end
    local last = p[#p]
    s[#s + 1] = format("%d,%d,%d", last.x, last.y, last.z or 0)
    lines[#lines + 1] = "    " .. label .. " (" .. #p .. " points, x y z): " .. table.concat(s, " ")
  end
  dump("route", pts)
  if rec.walks then for i, w in pairs(rec.walks) do if w.points then dump("walk leg " .. i, w.points) end end end
  return table.concat(lines, "\n")
end

-- Window ---------------------------------------------------------------------------------------------------------------------------
local frame
local state = { i = 0, results = {}, rec = nil, running = false }

local function button(parent, label, w, fn)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, 22)
  local edge = b:CreateTexture(nil, "BACKGROUND"); edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1); edge:SetTexture(WHITE); edge:SetVertexColor(0.5, 0.5, 0.55, 1)
  local bg = b:CreateTexture(nil, "BORDER"); bg:SetAllPoints(); bg:SetTexture(WHITE); bg:SetVertexColor(0.1, 0.11, 0.14, 0.96)
  local hl = b:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetTexture(WHITE); hl:SetVertexColor(1, 1, 1, 0.14)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.text:SetPoint("CENTER"); b.text:SetText(label)
  b:SetScript("OnClick", function() local ok, err = pcall(fn); if not ok then GN.Print("suite: %s", tostring(err)) end end)
  return b
end

local show
local function vis(f, on) if on then f:Show() else f:Hide() end end

local function buildLog(final)
  local out = {}
  local function L(...) out[#out + 1] = format(...) end
  L("Grand Navigator test suite  %s  %s", date("%Y-%m-%d %H:%M:%S"), final and "(complete)" or "(partial)")
  if GN.Debug and GN.Debug.StatusLines then for _, line in ipairs(GN.Debug.StatusLines()) do out[#out + 1] = line end end
  local ok, bad, skipped, total = 0, 0, 0, 0
  for _, r in ipairs(state.results) do
    if r.verdict == "ok" then ok = ok + 1 elseif r.verdict == "bad" then bad = bad + 1 else skipped = skipped + 1 end
    total = total + (r.rec and r.rec.ms or 0)
  end
  L("")
  L("%d tests: %d correct, %d incorrect, %d skipped; answers took %s in all", #CASES, ok, bad, skipped, secs(total))
  for i, r in ipairs(state.results) do
    L("")
    L("#%d %s  [%s]", i, cname(CASES[r.idx]), r.verdict == "ok" and "CORRECT" or r.verdict == "bad" and "INCORRECT" or "SKIPPED")
    L("  intent: %s", CASES[r.idx][2])
    if r.rec then
      for line in summary(r.rec):gmatch("[^\n]+") do L("  %s", line) end
    end
    if r.note and r.note ~= "" then L("  NOTE: %s", r.note) end
    if r.verdict == "bad" and r.rec then
      local t = routeText(r.rec)
      if t ~= "" then L("%s", t) end
    end
  end
  return table.concat(out, "\n")
end

local function saveLog(text)
  local db = GN.DB()
  db.suite = { at = date("%Y-%m-%d %H:%M:%S"), text = text }
end

function Suite.Log(final)
  local text = buildLog(final)
  saveLog(text)
  GN.ShowText("Grand Navigator: test suite log (Ctrl+A, Ctrl+C to copy; also saved)", text)
end

local function nextCase()
  token = token + 1
  clearDrawing()
  state.rec = nil
  while true do
    state.i = state.i + 1
    if state.i > #CASES then break end
    break
  end
  if state.i > #CASES then
    state.running = false
    show("done")
    Suite.Log(true)
    return
  end
  state.running = true
  show("running")
  local idx = state.i
  local ok, err = pcall(execute, CASES[idx], function(rec)
    state.rec = rec
    state.running = false
    show("result")
  end)
  if not ok then
    state.rec = { ok = false, kind = "none", reason = "error: " .. tostring(err), ms = 0, a = {}, b = {} }
    state.running = false
    show("result")
  end
end

local function record(verdict)
  local note = frame.note:GetText()
  state.results[#state.results + 1] = { idx = state.i, verdict = verdict, note = note, rec = state.rec }
  frame.note:SetText("")
  nextCase()
end

function Suite.Build()
  if frame or not CreateFrame then return end
  frame = CreateFrame("Frame", "GrandNavigatorSuite", UIParent)
  frame:SetSize(560, 330)
  frame:SetPoint("TOP", UIParent, "TOP", 0, -100)
  frame:SetFrameStrata("DIALOG")
  frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton"); frame:SetClampedToScreen(true)
  frame:SetScript("OnDragStart", frame.StartMoving); frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  local edge = frame:CreateTexture(nil, "BACKGROUND"); edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1); edge:SetTexture(WHITE); edge:SetVertexColor(0.95, 0.3, 0.3, 1)
  local bg = frame:CreateTexture(nil, "BORDER"); bg:SetAllPoints(); bg:SetTexture(WHITE); bg:SetVertexColor(0.05, 0.05, 0.07, 0.96)
  -- a strip across the top of the screen while a test pretends to be the other faction
  local ban = CreateFrame("Frame", nil, UIParent)
  ban:SetSize(520, 34); ban:SetPoint("TOP", UIParent, "TOP", 0, -56); ban:SetFrameStrata("FULLSCREEN_DIALOG")
  ban.bg = ban:CreateTexture(nil, "BACKGROUND"); ban.bg:SetAllPoints(); ban.bg:SetTexture(WHITE)
  ban.text = ban:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"); ban.text:SetPoint("CENTER")
  ban:Hide()
  Suite.banner = ban
  frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal"); frame.title:SetPoint("TOPLEFT", 12, -10)
  frame.intent = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); frame.intent:SetPoint("TOPLEFT", 12, -30); frame.intent:SetWidth(536); frame.intent:SetJustifyH("LEFT")
  frame.body = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); frame.body:SetPoint("TOPLEFT", 12, -62); frame.body:SetWidth(536); frame.body:SetJustifyH("LEFT"); frame.body:SetJustifyV("TOP")
  frame.noteLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); frame.noteLabel:SetPoint("BOTTOMLEFT", 12, 66)
  local nb = CreateFrame("Frame", nil, frame)
  nb:SetPoint("BOTTOMLEFT", 12, 38); nb:SetSize(536, 24)
  local nbg = nb:CreateTexture(nil, "BACKGROUND"); nbg:SetAllPoints(); nbg:SetTexture(WHITE); nbg:SetVertexColor(0.14, 0.15, 0.18, 1)
  local eb = CreateFrame("EditBox", nil, nb)
  eb:SetPoint("TOPLEFT", 4, -3); eb:SetPoint("BOTTOMRIGHT", -4, 3)
  eb:SetFontObject("ChatFontNormal"); eb:SetAutoFocus(false); eb:SetMaxLetters(400)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  frame.note = eb
  frame.btnStart = button(frame, "Start", 80, function() state = { i = 0, results = {} }; nextCase() end)
  frame.btnOk = button(frame, "Correct", 80, function() record("ok") end)
  frame.btnBad = button(frame, "Incorrect", 80, function()
    if frame.note:GetText() == "" then
      frame.noteLabel:SetText("|cffff6060Type what was wrong first, then press Incorrect again.|r")
      frame.note:SetFocus()
      return
    end
    record("bad")
  end)
  frame.btnSkip = button(frame, "Skip", 60, function() record("skip") end)
  frame.btnRerun = button(frame, "Rerun", 60, function()
    token = token + 1; clearDrawing(); state.i = state.i - 1; nextCase()
  end)
  frame.btnMap = button(frame, "Map", 50, function()
    if not WorldMapFrame then return end
    -- routes lie on the continent of their own start and end: the button opens the map on the case's first continent, a second press shows the
    -- other one (a trip across the sea), a press after that closes it
    local UI = { [0] = 1415, [1] = 1414 }
    local rec = state.rec
    local want = {}
    for _, p in ipairs({ rec and rec.a or {}, rec and rec.b or {} }) do
      local ui = p.map and UI[p.map]
      if ui and not tContains(want, ui) then want[#want + 1] = ui end
    end
    if not WorldMapFrame:IsShown() then
      ShowUIPanel(WorldMapFrame)
      if want[1] and WorldMapFrame.SetMapID then WorldMapFrame:SetMapID(want[1]) end
      Suite.mapStep = 1
    else
      Suite.mapStep = (Suite.mapStep or 1) + 1
      if want[Suite.mapStep] and WorldMapFrame.SetMapID then WorldMapFrame:SetMapID(want[Suite.mapStep]) else HideUIPanel(WorldMapFrame) end
    end
  end)
  frame.btnLog = button(frame, "Log", 50, function() Suite.Log(false) end)
  Suite.frame = frame
  frame.btnClose = button(frame, "Close", 56, function() token = token + 1; clearDrawing(); Suite.banner:Hide(); frame:Hide() end)
  local x = 12
  for _, b in ipairs({ frame.btnStart, frame.btnOk, frame.btnBad, frame.btnSkip, frame.btnRerun, frame.btnMap, frame.btnLog, frame.btnClose }) do
    b:SetPoint("BOTTOMLEFT", x, 10); x = x + b:GetWidth() + 6
  end
  frame:Hide()
end

show = function(mode)
  local f = frame
  local bc = (mode == "running" or mode == "result") and CASES[state.i]
  if bc and bc.f then
    Suite.banner.bg:SetVertexColor(bc.f == "H" and 0.7 or 0.1, bc.f == "H" and 0.08 or 0.3, bc.f == "H" and 0.08 or 0.75, 0.92)
    Suite.banner.text:SetText(format("TESTING AS %s (this character is %s)", bc.f == "H" and "HORDE" or "ALLIANCE", (GN.Global("UnitFactionGroup") and GN.Global("UnitFactionGroup")("player")) or "?"))
    Suite.banner:Show()
  else
    Suite.banner:Hide()
  end
  vis(f.btnStart, mode == "idle" or mode == "done")
  local res = mode == "result"
  vis(f.btnOk, res); vis(f.btnBad, res); vis(f.btnRerun, res)
  vis(f.btnSkip, res or mode == "running")
  f.noteLabel:SetText(res and "What was wrong? (leave empty if Correct; optional notes are kept either way)" or "")
  if mode == "idle" then
    f.title:SetText("Test suite: " .. #CASES .. " routes")
    f.intent:SetText("Each route is planned from one place to another, drawn on the minimap and maps (open the world map with the Map button), and timed. Press Start.")
    f.body:SetText("Correct = the route could be walked and is sensible. Incorrect = type what was wrong, then press Incorrect again. Log writes everything so far as text to copy.")
  elseif mode == "running" then
    local c = CASES[state.i]
    f.title:SetText(format("%d/%d  %s", state.i, #CASES, cname(c)))
    f.intent:SetText(c[2])
    f.body:SetText("Planning...")
  elseif mode == "result" then
    local c = CASES[state.i]
    f.title:SetText(format("%d/%d  %s", state.i, #CASES, cname(c)))
    f.intent:SetText(c[2])
    f.body:SetText(summary(state.rec) .. "\n\nThe route is drawn in yellow (blue in water, green for rides). Look at it on the map, then judge it.")
  else
    f.title:SetText("Suite finished")
    f.intent:SetText("The log is open and saved in GrandNavigatorDB.suite (it survives /reload; copy it with Ctrl+A, Ctrl+C).")
    f.body:SetText("")
  end
end

function Suite.Open()
  Suite.Build()
  if not frame then return end
  if GN.Transport and GN.Transport.StopFollow then GN.Transport.StopFollow() end
  if GN.Nav and GN.Nav.Stop then GN.Nav.Stop(true) end
  frame:Show()
  if state.i == 0 or not state.running and not state.rec then show("idle") else show(state.running and "running" or "result") end
end

Suite.Execute, Suite.Summary = execute, summary
