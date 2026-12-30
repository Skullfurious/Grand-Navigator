-- Grand Navigator action bar: every test tool as a button at the top left of the screen, each with a tooltip that says what it does
-- and which slash command it is. Drag the "GN" tab to move the bar; right-click the tab to hide it (/gn bar brings it back).
-- Buttons that are switches light up while they are on; Debug pulses red while recording.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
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

-- Button definitions (texts in English, translated when shown): label, group, width, tip = { title, text, command, right = "what a right-click does" }, click(btn, mouse), lit() ------
local DEFS = {
  { id = "info", label = LocKey("Route info"), group = "debug", w = 72,
    tip = { LocKey("Route info"), LocKey("Opens a compact route snapshot (position, floor, mesh under you, active route local window, recent searches) ready to copy. Full data is also saved in GrandNavigatorDB.bad."), "/gn info [note]" },
    click = function() cmd("info") end },
  { id = "status", label = LocKey("Status"), group = "debug", w = 48,
    tip = { LocKey("Status"), LocKey("Prints what is loaded (map data, shortcut table, transport data), the destination, the trip being followed and the last trip checks and searches. The same lines open every route info report."), "/gn status" },
    click = function() cmd("status") end },
  { id = "auto", label = LocKey("Tests"), group = "debug", w = 44,
    tip = { LocKey("Tests"), LocKey("Runs the unified fast in-game test suite (core regression + edge cases) and opens a compact copyable report (counts + FAIL/WARN only). Stand still while it runs. Right-click runs every test across all groups."), "/gn test [all | verbose | list | group | words]", right = LocKey("Run all tests") },
    click = function(btn, mouse) cmd(mouse == "RightButton" and "test all" or "test") end },
  { id = "switches", label = LocKey("Switches"), group = "debug", w = 58,
    tip = { LocKey("Trip switches"), LocKey("Shows or hides the test switches that stop the trip planner from using flight paths, zeppelins, boats or the Deeprun Tram. The button lights up while the switches are shown or while any of them is on."), LocKey("(no command)") },
    click = function() Bar.expanded = not Bar.expanded; Bar.Layout() end,
    lit = function()
      local T = GN.Transport
      return Bar.expanded or (T and (T.Disabled("flight") or T.Disabled("zeppelin") or T.Disabled("boat") or T.Disabled("tram"))) or false
    end },
  { id = "noflight", label = LocKey("No flights"), group = "debug", w = 64, sub = true,
    tip = { LocKey("Disable flight paths"), LocKey("Stops the trip planner from using flight paths. Test switch: it only changes what the trip planner may use. Press again to allow it."), "/gn noflight" },
    click = function() local off = GN.Transport.Toggle("flight"); P(off and "Disable flight paths: OFF, the planner will not use them" or "Disable flight paths: allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("flight") end },
  { id = "nozeppelin", label = LocKey("No zeppelins"), group = "debug", w = 76, sub = true,
    tip = { LocKey("Disable zeppelins"), LocKey("Stops the trip planner from using zeppelins. Test switch: it only changes what the trip planner may use. Press again to allow it."), "/gn nozeppelin" },
    click = function() local off = GN.Transport.Toggle("zeppelin"); P(off and "Disable zeppelins: OFF, the planner will not use them" or "Disable zeppelins: allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("zeppelin") end },
  { id = "noboat", label = LocKey("No boats"), group = "debug", w = 62, sub = true,
    tip = { LocKey("Disable boats"), LocKey("Stops the trip planner from using boats and ships. Test switch: it only changes what the trip planner may use. Press again to allow it."), "/gn noboat" },
    click = function() local off = GN.Transport.Toggle("boat"); P(off and "Disable boats: OFF, the planner will not use them" or "Disable boats: allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("boat") end },
  { id = "notram", label = LocKey("No tram"), group = "debug", w = 56, sub = true,
    tip = { LocKey("Disable the tram"), LocKey("Stops the trip planner from using the Deeprun Tram. Test switch: it only changes what the trip planner may use. Press again to allow it."), "/gn notram" },
    click = function() local off = GN.Transport.Toggle("tram"); P(off and "Disable the tram: OFF, the planner will not use them" or "Disable the tram: allowed again"); if GN.Nav and GN.Nav.dest then local d = GN.Nav.dest; GN.Nav.GoTo(d.map, d.x, d.y, d.z, d.src) end end,
    lit = function() return GN.Transport and GN.Transport.Disabled("tram") end },
  { id = "style", label = LocKey("Balanced"), group = "route", w = 70,
    textf = function() return GN.UI.Word(GN.Search.StyleName()) end, -- the button names the style in use
    tip = { LocKey("Route style"), LocKey("Fastest cuts across fields and goes straight over hills. Balanced takes roads when they are not much longer and goes round steep hills (the default). Click to switch between them; the route on screen is planned again."), "/gn style", right = LocKey("back to Balanced") },
    click = function(btn, mouse) cmd(mouse == "RightButton" and "style balanced" or "style next") end,
    lit = function() return GN.Search.StyleName() ~= "balanced" end },
  { id = "look", label = LocKey("Solid"), group = "route", w = 56,
    textf = function() return GN.UI.Word(GN.Overlay.Look()) end, -- the button names the look in use
    tip = { LocKey("Line look"), LocKey("How the route lines are drawn on the minimap and the world map: solid, dots (small round beads) or dashes (thicker rectangles with gaps). Click to step through them; right-click for solid."), "/gn look" },
    click = function(btn, mouse) cmd(mouse == "RightButton" and "look solid" or "look next") end,
    lit = function() return GN.Overlay.Look() ~= "solid" end },
  { id = "reset", label = LocKey("Reset"), group = "route", w = 46,
    tip = { LocKey("Reset all routes"), LocKey("Removes the route, the destination and every drawn line. Setting a pin on the world map starts a new route from where you stand."), "/gn clear" },
    click = function() GN.Reset() end, lit = function() return GN.Nav and GN.Nav.dest ~= nil end },
}

-- Building -------------------------------------------------------------------------------------------------------------------------
local frame, buttons = nil, {}
Bar.buttons = buttons

local function showTip(self)
  local def = self.def
  local tip = type(def.tip) == "function" and def.tip() or def.tip
  GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
  GameTooltip:SetText(L[tip[1]], 1, 1, 1)
  GameTooltip:AddLine(L[tip[2]], 0.85, 0.85, 0.85, true)
  if def.lit then GameTooltip:AddLine(def.lit() and L["Now: ON"] or L["Now: off"], 0.4, 1, 0.5) end
  GameTooltip:AddLine(string.format(L["Command: %s"], L[tip[3]]), 0.5, 0.8, 1)
  if tip.right and tip.right ~= "" then GameTooltip:AddLine(string.format(L["Right-click: %s"], L[tip.right]), 1, 0.82, 0.3, true) end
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
  b.text:SetPoint("CENTER", 0, 0); GN.LocText(b.text, def.label)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", function(self, mouse)
    local ok, err = pcall(def.click, self, mouse)
    if not ok then P("button %s: %s", L[def.label], tostring(err)) end
    Bar.Update()
  end)
  b:SetScript("OnEnter", showTip)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

-- Widens a button whose translated label does not fit the width its English one has (never narrower, and English keeps its widths).
local function fitWidth(b)
  local w = b.def.w or 40
  if GN.CurrentLocale() ~= "enUS" then
    local tw = b.text:GetStringWidth()
    if type(tw) == "number" then w = max(w, floor(tw + 10.5)) end
  end
  b:SetWidth(w)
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
      if b.def.textf then b.text:SetText(b.def.textf()) end
      fitWidth(b)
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
  Bar.ApplyTheme()
end

-- Applies the active ThemeKit palette, scanlines and corner ornaments to the action bar and progress strip.
function Bar.ApplyTheme()
  local Kit = GN.ThemeKit
  local p = GN.SearchTheme and GN.SearchTheme.Palette and GN.SearchTheme.Palette()
  if not (Kit and p) then return end
  local bg = p.bg or { 0.08, 0.08, 0.10 }
  local edge = p.edge or p.accent or { 1.00, 0.82, 0.00 }
  if frame then
    if frame.border then frame.border:SetColorTexture(edge[1], edge[2], edge[3], 0.85) end
    if frame.bg then frame.bg:SetColorTexture(bg[1], bg[2], bg[3], math.max(0.75, p.alpha or 0.88)) end
    Kit.ApplyScanlines(frame, p, { inset = 1, layer = "BACKGROUND", sublevel = 1 })
    Kit.ApplyCornerOrnaments(frame, p, { size = 8, thickness = 1.5, inset = 3, alpha = 0.85 })
  end
  local pr = Bar.progress
  if pr then
    if pr.border then pr.border:SetColorTexture(edge[1], edge[2], edge[3], 0.85) end
    if pr.bg then pr.bg:SetColorTexture(bg[1], bg[2], bg[3], math.max(0.75, p.alpha or 0.88)) end
    Kit.ApplyScanlines(pr, p, { inset = 1, height = 18, layer = "BACKGROUND", sublevel = 1 })
    Kit.ApplyCornerOrnaments(pr, p, { size = 6, thickness = 1, inset = 2, alpha = 0.85 })
  end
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
  f.border = f:CreateTexture(nil, "BACKGROUND", nil, -1)
  f.border:SetPoint("TOPLEFT", -1, 1); f.border:SetPoint("BOTTOMRIGHT", 1, -1)
  f.border:SetColorTexture(1, 0.82, 0, 0.85)
  f.bg = f:CreateTexture(nil, "BACKGROUND", nil, 0)
  f.bg:SetAllPoints(); f.bg:SetColorTexture(0, 0, 0, 0.6)
  f.fill = f:CreateTexture(nil, "BORDER")
  f.fill:SetPoint("TOPLEFT"); f.fill:SetPoint("BOTTOMLEFT"); f.fill:SetWidth(1)
  f.fill:SetTexture(WHITE); f.fill:SetVertexColor(0.2, 0.45, 0.8, 0.55)
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  f.text:SetPoint("LEFT", 5, 0); f.text:SetPoint("RIGHT", -5, 0); f.text:SetJustifyH("LEFT")
  f:Hide()
  Bar.progress = f
  Bar.ApplyTheme()
  if GN.ThemeKit and GN.ThemeKit.RegisterWeatherBox then
    GN.ThemeKit.RegisterWeatherBox("navigator.progress", f, { insetX = 2, topOffset = 0, priority = 45 })
  end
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

  local border = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
  border:SetPoint("TOPLEFT", -1, 1); border:SetPoint("BOTTOMRIGHT", 1, -1); border:SetColorTexture(1, 0.82, 0, 0.85)
  frame.border = border
  local bg = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
  bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 0.35)
  frame.bg = bg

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
    GameTooltip:AddLine(L["Drag to move the bar. Right-click to hide it (/gn bar shows it again, /gn bar reset puts it back at the top left)."], 0.85, 0.85, 0.85, true)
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
  -- Hidden by default; open explicitly with /gn bar show when needed for testing.
  if not (pos and pos.hidden == false) then frame:Hide() end
  -- the progress line follows the run even while the bar itself is hidden
  local pd, pacc = CreateFrame("Frame"), 0
  pd:SetScript("OnUpdate", GN.Timed("bar progress", function(_, dt)
    pacc = pacc + dt
    if pacc < 0.2 then return end
    pacc = 0
    updateProgress()
  end))
  Bar.Update()
  if GN.ThemeKit and GN.ThemeKit.RegisterWeatherBox then
    GN.ThemeKit.RegisterWeatherBox("navigator.bar", frame, { insetX = 2, topOffset = 0, priority = 70 })
  end
end

local pulse = false
function Bar.Update()
  if not frame then return end
  pulse = not pulse
  local relayout = false
  for _, b in ipairs(buttons) do
    local def = b.def
    local on = def.lit and def.lit() or false
    if def.textf then
      local now = def.textf()
      if b.shownText ~= now then b.shownText = now; b.text:SetText(now); relayout = true end
    end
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
  if relayout and GN.CurrentLocale() ~= "enUS" then Bar.Layout() end -- the new word may need another width
  updateProgress()
  local n = #Test.wps
  if Bar.gripText then Bar.gripText:SetText(n > 0 and ("GN " .. n) or "GN") end
end

GN.OnLocaleChange(function() Bar.Layout(); Bar.Update() end)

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
