-- Grand Navigator radar settings window: a slider for each number the radar has (Radar.NUMBERS), check boxes for showing it, the edge fade and dragging the view, and a defaults button. Every change is
-- applied while the slider is dragged: the opacities at once, the zoom and size after the short wait in Radar.SETTLE, so the radar can be watched while
-- it is tuned. Open it with /gn radar config or from the menu. It reads and writes the radar's settings only.

local GN = GrandNavigator
local Radar = GN.Radar

local Panel = {}
GN.RadarPanel = Panel

local frame
local rows = {}

-- A number as the slider shows it: with the decimals its setting has.
local function show(spec, v) return string.format("%." .. spec[5] .. "f", v) end

-- A slider with its label and value, in the window: a plain Slider frame with a track of its own, so nothing depends on a template the client may not have.
local function slider(parent, name, y)
  local spec = Radar.NUMBERS[name]
  local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  label:SetPoint("TOPLEFT", parent, "TOPLEFT", 16, y)
  label:SetText(spec[7])
  local value = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  value:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -16, y)
  local s = CreateFrame("Slider", nil, parent)
  s:SetOrientation("HORIZONTAL")
  s:SetPoint("TOPLEFT", parent, "TOPLEFT", 16, y - 18)
  s:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -16, y - 18)
  s:SetHeight(16)
  s:SetMinMaxValues(spec[2], spec[3])
  s:SetValueStep(spec[6])
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
  s:EnableMouse(true)
  local track = s:CreateTexture(nil, "BACKGROUND")
  track:SetColorTexture(0.25, 0.25, 0.3, 1)
  track:SetPoint("LEFT", s, "LEFT", 0, 0)
  track:SetPoint("RIGHT", s, "RIGHT", 0, 0)
  track:SetHeight(4)
  s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  local row = { slider = s, value = value, spec = spec, name = name }
  s:SetScript("OnValueChanged", GN.Guard("radar panel", function(self, v)
    if row.setting then return end
    Panel.busy = true -- the window is the one changing the setting: it does not show it back, which would fight the slider under the mouse
    local ok, now = GN.PCall(Radar.Set, name, v)
    Panel.busy = false
    if not ok then return GN.Fail("radar panel", now) end
    if now then value:SetText(show(spec, now)) end
  end))
  rows[#rows + 1] = row
end

-- Shows the radar's settings on the sliders (without writing them back).
function Panel.Refresh()
  if not frame then return end
  for _, row in ipairs(rows) do
    local v = Radar.Get(row.name)
    row.setting = true
    row.slider:SetValue(v)
    row.setting = false
    row.value:SetText(show(row.spec, v))
  end
  frame.fade:SetChecked(Radar.FadeOn())
  frame.drag:SetChecked(Radar.DragOn())
  frame.record:SetChecked(Radar.Recording())
  frame.wait:SetChecked(Radar.WaitOn())
  frame.style:SetText("Your arrow: " .. Radar.ArrowStyle() .. " (click)")
  frame.on:SetChecked(Radar.On())
end

local function build()
  if frame or not CreateFrame then return end
  frame = CreateFrame("Frame", "GrandNavigatorRadarPanel", UIParent, "BackdropTemplate")
  local height = 40 + #Radar.ORDER * 40 + 226
  frame:SetSize(320, height)
  -- a tall window is shrunk to fit the screen
  local screen = UIParent.GetHeight and UIParent:GetHeight() or height
  if GN.GoodNumber(screen) and screen > 0 and height > screen - 40 then frame:SetScale((screen - 40) / height) end
  frame:SetPoint("CENTER", UIParent, "CENTER", 360, 0)
  frame:SetFrameStrata("DIALOG")
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  if frame.SetBackdrop then
    frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    frame:SetBackdropColor(0.05, 0.05, 0.08, 0.92)
    frame:SetBackdropBorderColor(0.4, 0.4, 0.5, 1)
  end
  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOP", frame, "TOP", 0, -10)
  title:SetText("Radar")
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 2, 2)
  for i, name in ipairs(Radar.ORDER) do slider(frame, name, -34 - (i - 1) * 40) end
  local base = -34 - #Radar.ORDER * 40
  frame.on = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  frame.on:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, base)
  frame.on.text = frame.on:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.on.text:SetPoint("LEFT", frame.on, "RIGHT", 2, 0)
  frame.on.text:SetText("Show the radar")
  frame.on:SetScript("OnClick", GN.Guard("radar panel", function(self) Radar.SetOn(self:GetChecked() and true or false) end))
  frame.fade = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  frame.fade:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, base - 26)
  frame.fade.text = frame.fade:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.fade.text:SetPoint("LEFT", frame.fade, "RIGHT", 2, 0)
  frame.fade.text:SetText("Fade out toward the edge")
  frame.fade:SetScript("OnClick", GN.Guard("radar panel", function(self) Radar.SetFade(self:GetChecked() and true or false) end))
  frame.drag = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  frame.drag:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, base - 52)
  frame.drag.text = frame.drag:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.drag.text:SetPoint("LEFT", frame.drag, "RIGHT", 2, 0)
  frame.drag.text:SetText("Radar key + left button drags the view, snaps back")
  frame.drag:SetScript("OnClick", GN.Guard("radar panel", function(self) Radar.SetDrag(self:GetChecked() and true or false) end))
  frame.record = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  frame.record:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, base - 104)
  frame.record.text = frame.record:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.record.text:SetPoint("LEFT", frame.record, "RIGHT", 2, 0)
  frame.record.text:SetText("Record the last 20 seconds (for the diagnostics)")
  frame.record:SetScript("OnClick", GN.Guard("radar panel", function(self) Radar.SetRecord(self:GetChecked() and true or false) end))
  frame.wait = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  frame.wait:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, base - 78)
  frame.wait.text = frame.wait:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.wait.text:SetPoint("LEFT", frame.wait, "RIGHT", 2, 0)
  frame.wait.text:SetText("Wait for pictures to load when zooming")
  frame.wait:SetScript("OnClick", GN.Guard("radar panel", function(self) Radar.SetWait(self:GetChecked() and true or false) end))
  local diag = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  diag:SetSize(150, 22)
  diag:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 40)
  diag:SetText("Diagnostics")
  diag:SetScript("OnClick", GN.Guard("radar panel", function() GN.ShowText("Grand Navigator: radar diagnostics (Ctrl+A, Ctrl+C to copy; also saved)", Radar.Diagnose()) end))
  local rebuild = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  rebuild:SetSize(150, 22)
  rebuild:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 40)
  rebuild:SetText("Rebuild the radar")
  rebuild:SetScript("OnClick", GN.Guard("radar panel", function() Radar.Rebuild() end))
  frame.style = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.style:SetSize(190, 22)
  frame.style:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 12)
  frame.style:SetScript("OnClick", GN.Guard("radar panel", function()
    local names = Radar.ARROW_NAMES
    local at = 1
    for i, name in ipairs(names) do if name == Radar.ArrowStyle() then at = i end end
    Radar.SetArrowStyle(names[at % #names + 1])
    Panel.Refresh()
  end))
  local reset = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  reset:SetSize(110, 22)
  reset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 12)
  reset:SetText("Defaults")
  reset:SetScript("OnClick", GN.Guard("radar panel", function() Radar.Defaults(); Panel.Refresh() end))
  frame:SetScript("OnShow", function() Panel.Refresh() end)
  frame:Hide()
end

-- Any other way of changing a setting (the mouse wheel zoom, the menu, a slash command) shows on the sliders at once. The window's own changes are not shown back.
Radar.OnSet = function() if not Panel.busy then Panel.Refresh() end end

-- Opens the window (shows the radar too, so the changes can be seen), or closes it when it is open.
function Panel.Toggle()
  build()
  if not frame then return false end
  if frame:IsShown() then frame:Hide() else
    if not Radar.On() then Radar.SetOn(true) end
    frame:Show()
  end
  return frame:IsShown()
end
