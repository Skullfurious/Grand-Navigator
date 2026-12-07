-- Grand Navigator action bar: every test tool as a button at the top left of the screen, each with a tooltip that says what it does
-- and which slash command it is. Drag the "GN" tab to move the bar; right-click the tab to hide it (/gn bar brings it back).
-- Buttons that are switches light up while they are on; Debug pulses red while recording.

local GN = GrandNavigator
local Bar = {}
GN.Bar = Bar
local Test, Overlay, Floor, Debug, Rec = GN.Test, GN.Overlay, GN.Floor, GN.Debug, GN.Rec
local min, max, floor = math.min, math.max, math.floor

local WHITE = "Interface\\Buttons\\WHITE8X8"
local BH, GAP, GROUP_GAP = 22, 3, 9
local COLORS = {
  path = { 0.25, 0.6, 0.95 }, route = { 0.95, 0.7, 0.2 }, view = { 0.35, 0.8, 0.5 }, floor = { 0.7, 0.5, 0.95 }, debug = { 0.95, 0.3, 0.3 },
}

local P = function(...) GN.Print(...) end
local function cmd(line) GN.Cmd(line) end

-- Button definitions: label, group, width, tip = { title, text, command, right = "what a right-click does" }, click(btn, mouse), lit() ------
local DEFS = {
  { id = "info", label = "Route info", group = "debug", w = 72,
    tip = { "Route info", "Writes down the route on screen for reference: it saves where you stand, which way you face, your floor, every point of the route and the mesh around you, and opens it as text to copy. /reload afterwards so the saved file can be read.", "/gn info [note]" },
    click = function() cmd("info") end },
  { id = "status", label = "Status", group = "debug", w = 48,
    tip = { "Status", "Prints what is loaded (map data, shortcut table, transport data), the destination, the trip being followed and the last trip checks and searches. The same lines open every route info report.", "/gn status" },
    click = function() cmd("status") end },
  { id = "suite", label = "Test suite", group = "debug", w = 66,
    tip = { "Test suite", "Runs a list of hard routes one by one (cities that are walled in, long walks, flights, boats, trams, water), draws each on the maps, times it and asks whether it is right. Anything wrong gets a note. At the end the whole run is written as a log to copy.", "/gn suite" },
    click = function() if GN.Suite then GN.Suite.Open() end end },
  { id = "auto", label = "Auto tests", group = "debug", w = 64,
    tip = { "Automatic tests", "Runs the checks that need nobody to judge them: route lengths and step counts against recorded values, the search deadline, frame-sliced jobs and cancel, a simulated walk (follow the line, repair, a boat ride, cancel, watchdog), the trip planner and the bad-route report. Ends in a report to copy. Stand still while it runs. A click runs the focused list (the tests being worked on right now, with in-game timings); right-click runs the full set including the slow tests.", "/gn auto [full | quick | focus | name]", right = "Run the full set (every test, slow routes and the watchdog test)" },
    click = function(btn, mouse) cmd(mouse == "RightButton" and "auto full" or "auto") end },
  { id = "switches", label = "Switches", group = "debug", w = 58,
    tip = { "Trip switches", "Shows or hides the test switches that stop the trip planner from using flight paths, zeppelins, boats or the Deeprun Tram. The button lights up while the switches are shown or while any of them is on.", "(no command)" },
    click = function() Bar.expanded = not Bar.expanded; Bar.Layout() end,
    lit = function()
      local T = GN.Transport
      return Bar.expanded or (T and (T.Disabled("flight") or T.Disabled("zeppelin") or T.Disabled("boat") or T.Disabled("tram"))) or false
    end },
  { id = "noflight", label = "No flights", group = "debug", w = 64, sub = true,
    tip = { "Disable flight paths", "Stops the trip planner from using flight paths. Test switch: it only changes what the trip planner may use. Press again to allow it.", "/gn noflight" },
    click = function() local off = GN.Transport.Toggle("flight"); P("Disable flight paths: %s", off and "OFF, the planner will not use them" or "allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("flight") end },
  { id = "nozeppelin", label = "No zeppelins", group = "debug", w = 76, sub = true,
    tip = { "Disable zeppelins", "Stops the trip planner from using zeppelins. Test switch: it only changes what the trip planner may use. Press again to allow it.", "/gn nozeppelin" },
    click = function() local off = GN.Transport.Toggle("zeppelin"); P("Disable zeppelins: %s", off and "OFF, the planner will not use them" or "allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("zeppelin") end },
  { id = "noboat", label = "No boats", group = "debug", w = 62, sub = true,
    tip = { "Disable boats", "Stops the trip planner from using boats and ships. Test switch: it only changes what the trip planner may use. Press again to allow it.", "/gn noboat" },
    click = function() local off = GN.Transport.Toggle("boat"); P("Disable boats: %s", off and "OFF, the planner will not use them" or "allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("boat") end },
  { id = "notram", label = "No tram", group = "debug", w = 56, sub = true,
    tip = { "Disable the tram", "Stops the trip planner from using the Deeprun Tram. Test switch: it only changes what the trip planner may use. Press again to allow it.", "/gn notram" },
    click = function() local off = GN.Transport.Toggle("tram"); P("Disable the tram: %s", off and "OFF, the planner will not use them" or "allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("tram") end },
  { id = "style", label = "Balanced", group = "route", w = 70,
    textf = function() local n = GN.Search.StyleName(); return n:sub(1, 1):upper() .. n:sub(2) end, -- the button names the style in use
    tip = { "Route style", "Fastest cuts across fields and goes straight over hills. Balanced takes roads when they are not much longer and goes round steep hills (the default). Click to switch between them; the route on screen is planned again.", "/gn style", right = "back to Balanced" },
    click = function(btn, mouse) cmd(mouse == "RightButton" and "style balanced" or "style next") end,
    lit = function() return GN.Search.StyleName() ~= "balanced" end },
  { id = "look", label = "Solid", group = "route", w = 56,
    textf = function() local n = GN.Overlay.Look(); return n:sub(1, 1):upper() .. n:sub(2) end, -- the button names the look in use
    tip = { "Line look", "How the route lines are drawn on the minimap and the world map: solid, dots (small round beads) or dashes (thicker rectangles with gaps). Click to step through them; right-click for solid.", "/gn look" },
    click = function(btn, mouse) cmd(mouse == "RightButton" and "look solid" or "look next") end,
    lit = function() return GN.Overlay.Look() ~= "solid" end },
  { id = "reset", label = "Reset", group = "route", w = 46,
    tip = { "Reset all routes", "Removes the route, the destination and every drawn line. Ctrl+Shift+Left-click on the minimap, World Map or OpenMap, or setting a pin on the world map, starts a new route from where you stand.", "/gn clear" },
    click = function() GN.Reset() end, lit = function() return GN.Nav and GN.Nav.dest ~= nil end },
}

-- Building -------------------------------------------------------------------------------------------------------------------------
local frame, buttons = nil, {}
Bar.buttons = buttons

local function showTip(self)
  local def = self.def
  local tip = type(def.tip) == "function" and def.tip() or def.tip
  GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
  GameTooltip:SetText(tip[1], 1, 1, 1)
  GameTooltip:AddLine(tip[2], 0.85, 0.85, 0.85, true)
  if def.lit then GameTooltip:AddLine("Now: " .. (def.lit() and "ON" or "off"), 0.4, 1, 0.5) end
  GameTooltip:AddLine("Command: " .. tip[3], 0.5, 0.8, 1)
  if tip.right and tip.right ~= "" then GameTooltip:AddLine("Right-click: " .. tip.right, 1, 0.82, 0.3, true) end
  GameTooltip:Show()
end

Bar.ShowTip = showTip

local function makeButton(parent, def)
  local b = CreateFrame("Button", nil, parent)
  b.def = def
  b:SetSize(def.w or 40, BH)
  local c = COLORS[def.group] or COLORS.path
  b.border = b:CreateTexture(nil, "BACKGROUND")
  b.border:SetPoint("TOPLEFT", -1, 1); b.border:SetPoint("BOTTOMRIGHT", 1, -1)
  b.border:SetTexture(WHITE); b.border:SetVertexColor(c[1] * 0.7, c[2] * 0.7, c[3] * 0.7, 1)
  b.bg = b:CreateTexture(nil, "BORDER")
  b.bg:SetAllPoints(); b.bg:SetTexture(WHITE); b.bg:SetVertexColor(0.07, 0.08, 0.1, 0.94)
  b.hl = b:CreateTexture(nil, "HIGHLIGHT")
  b.hl:SetAllPoints(); b.hl:SetTexture(WHITE); b.hl:SetVertexColor(1, 1, 1, 0.14)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  b.text:SetPoint("CENTER", 0, 0); b.text:SetText(def.label)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", function(self, mouse)
    local ok, err = pcall(def.click, self, mouse)
    if not ok then P("button %s: %s", def.label, tostring(err)) end
    Bar.Update()
  end)
  b:SetScript("OnEnter", showTip)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

function Bar.Layout()
  if not frame then return end
  local scale = frame:GetScale() or 1
  local maxW = min(1240, (UIParent:GetWidth() * 0.94) / scale)
  local x, y, rowW, lastGroup = 30, -3, 30, nil
  for _, b in ipairs(buttons) do
    if b.def.sub and not Bar.expanded then
      b:Hide()
    else
      b:Show()
      local w = b:GetWidth()
      local gap = (lastGroup and b.def.group ~= lastGroup) and GROUP_GAP or GAP
      if x + gap + w > maxW then x, y = 30, y - (BH + 3); gap = 0 end
      x = x + (x == 30 and 0 or gap)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y)
      x = x + w
      rowW = max(rowW, x)
      lastGroup = b.def.group
    end
  end
  frame:SetSize(rowW + 4, -y + BH + 3)
end

local function savePos()
  local db = GN.DB()
  local point, _, rel, x, y = frame:GetPoint(1)
  db.opts.bar = { point = point, rel = rel, x = x, y = y, hidden = not frame:IsShown(), v = 2 }
end

-- Frames that sit under the bar (the auto-test progress line, the trip and search status) anchor through here: under `below` when given, else under the bar,
-- else in the corner when the bar is hidden.
function Bar.Anchor(f, below)
  local anchor = below or ((frame and frame:IsShown()) and frame) or nil
  if f.gnAnchor == anchor and f.gnAnchored then return end
  f.gnAnchor, f.gnAnchored = anchor, true
  f:ClearAllPoints()
  if anchor then f:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2) else f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 6, -6) end
end

-- The auto-test progress line under the bar: "Auto tests 12/31", the test being run, a fill for the share done, red when something failed.
local function buildProgress()
  local f = CreateFrame("Frame", "GrandNavigatorProgress", UIParent)
  f:SetSize(300, 18)
  f:SetFrameStrata("HIGH")
  f.bg = f:CreateTexture(nil, "BACKGROUND")
  f.bg:SetAllPoints(); f.bg:SetTexture(WHITE); f.bg:SetVertexColor(0, 0, 0, 0.6)
  f.fill = f:CreateTexture(nil, "BORDER")
  f.fill:SetPoint("TOPLEFT"); f.fill:SetPoint("BOTTOMLEFT"); f.fill:SetWidth(1)
  f.fill:SetTexture(WHITE); f.fill:SetVertexColor(0.2, 0.45, 0.8, 0.55)
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  f.text:SetPoint("LEFT", 5, 0); f.text:SetPoint("RIGHT", -5, 0); f.text:SetJustifyH("LEFT")
  f:Hide()
  Bar.progress = f
  return f
end

local function updateProgress()
  local pr = GN.Auto and GN.Auto.Progress and GN.Auto.Progress()
  local f = Bar.progress
  if not pr then
    if f and f:IsShown() then f:Hide() end
    return
  end
  f = f or buildProgress()
  Bar.Anchor(f)
  local frac = pr.total > 0 and pr.done / pr.total or 0
  f.fill:SetWidth(max(1, 300 * frac))
  if pr.fail > 0 then f.fill:SetVertexColor(0.8, 0.25, 0.2, 0.55) elseif pr.warn > 0 then f.fill:SetVertexColor(0.8, 0.6, 0.15, 0.55) else f.fill:SetVertexColor(0.2, 0.45, 0.8, 0.55) end
  local extra = (pr.fail > 0 and (" |cffff5050" .. pr.fail .. " fail|r") or "") .. (pr.warn > 0 and (" |cffffc040" .. pr.warn .. " warn|r") or "")
  f.text:SetText(string.format("Auto %d/%d%s  %s", pr.done, pr.total, extra, pr.name or ""))
  f:Show()
end

function Bar.Build()
  if frame or not CreateFrame then return end
  frame = CreateFrame("Frame", "GrandNavigatorBar", UIParent)
  Bar.frame = frame
  frame:SetFrameStrata("HIGH")
  frame:SetClampedToScreen(true)
  frame:SetScale(0.95)
  frame:SetMovable(true)
  local pos = GN.DB().opts.bar
  -- the bar used to start at the top centre; a position saved before the top-left default (version 2) is dropped once
  if pos and (pos.v or 1) < 2 then pos = { hidden = pos.hidden, v = 2 } end
  frame:ClearAllPoints()
  if pos and pos.point then frame:SetPoint(pos.point, UIParent, pos.rel or pos.point, pos.x or 0, pos.y or 0) else frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 6, -6) end

  local bg = frame:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(); bg:SetTexture(WHITE); bg:SetVertexColor(0, 0, 0, 0.35)

  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(26, 22)
  grip:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -3)
  local gt = grip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  gt:SetPoint("CENTER"); gt:SetText("GN"); gt:SetTextColor(0.4, 0.8, 1)
  Bar.gripText = gt
  grip:RegisterForDrag("LeftButton")
  grip:RegisterForClicks("RightButtonUp")
  grip:SetScript("OnDragStart", function() frame:StartMoving() end)
  grip:SetScript("OnDragStop", function() frame:StopMovingOrSizing(); savePos() end)
  grip:SetScript("OnClick", function() frame:Hide(); savePos(); P("action bar hidden: /gn bar brings it back") end)
  grip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Grand Navigator " .. GN.version, 1, 1, 1)
    GameTooltip:AddLine("Drag to move the bar. Right-click to hide it (/gn bar shows it again, /gn bar reset puts it back at the top left).", 0.85, 0.85, 0.85, true)
    GameTooltip:Show()
  end)
  grip:SetScript("OnLeave", function() GameTooltip:Hide() end)

  for _, def in ipairs(DEFS) do buttons[#buttons + 1] = makeButton(frame, def) end
  Bar.Layout()

  local acc = 0
  frame:SetScript("OnUpdate", GN.Timed("bar", function(_, dt)
    acc = acc + dt
    if acc < 0.25 then return end
    acc = 0
    Bar.Update()
  end))
  if pos and pos.hidden then frame:Hide() end
  -- 2026-12-07: the tools moved into a right-click menu (the arrow or the minimap), so the bar is hidden once; its menu entry and /gn bar show it again
  local o = GN.DB().opts
  if not o.barMenu then
    o.barMenu = 1
    if frame:IsShown() then frame:Hide(); savePos(); P("the action bar is now in the right-click menu of the arrow and the minimap (the menu has a switch for the bar; /gn bar shows it)") end
  end
  -- the progress line follows the run even while the bar itself is hidden
  local pd, pacc = CreateFrame("Frame"), 0
  pd:SetScript("OnUpdate", GN.Timed("bar progress", function(_, dt)
    pacc = pacc + dt
    if pacc < 0.2 then return end
    pacc = 0
    updateProgress()
  end))
  Bar.Update()
end

local pulse = false
function Bar.Update()
  if not frame then return end
  pulse = not pulse
  for _, b in ipairs(buttons) do
    local def = b.def
    local on = def.lit and def.lit() or false
    if def.textf then b.text:SetText(def.textf()) end
    local c = COLORS[def.group] or COLORS.path
    if on then
      local k = (def.pulse and pulse) and 0.6 or 1
      b.bg:SetVertexColor(c[1] * 0.55 * k, c[2] * 0.55 * k, c[3] * 0.55 * k, 0.97)
      b.text:SetTextColor(1, 1, 1)
    else
      b.bg:SetVertexColor(0.07, 0.08, 0.1, 0.94)
      b.text:SetTextColor(1, 0.82, 0)
    end
  end
  updateProgress()
  local n = #Test.wps
  if Bar.gripText then Bar.gripText:SetText(n > 0 and ("GN " .. n) or "GN") end
end

function Bar.Show(on)
  if not frame then Bar.Build() end
  if not frame then return end
  if on == nil then on = not frame:IsShown() end
  frame:SetShown(on)
  savePos()
end

function Bar.Reset()
  if not frame then Bar.Build() end
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 6, -6)
  frame:Show()
  savePos()
end

GN.On("PLAYER_LOGIN", function()
  local ok, err = pcall(Bar.Build)
  if not ok then P("action bar could not be built: %s", tostring(err)) end
end)
