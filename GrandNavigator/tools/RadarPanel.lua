-- Grand Navigator radar settings window ("Radar Settings"): a slider for each number the radar has (Radar.NUMBERS), a check box for each switch (showing the radar, the edge fade, dragging the
-- view, the pictures waiting to load, hiding the cells out of view, the shatter, the drawn X, the marks, placing the radar, the recorder), a button that cycles each choice (your arrow, how much of the faint layers) and the
-- buttons for the diagnostics, a rebuild, putting the radar back in the middle and the defaults. Every change is applied while the slider is dragged: the opacities and the zoom at once,
-- the size after the short wait in Radar.SETTLE, so the radar can be watched while it is tuned. Open it with /gn radar config or from the menu. It reads and writes the radar's settings only.

local GN = GrandNavigator
local Radar = GN.Radar

local Panel = {}
GN.RadarPanel = Panel

local frame
local rows = {}

-- A number as the slider shows it: with the decimals its setting has.
local function show(spec, v) return string.format("%." .. spec[5] .. "f", v) end

-- A slider with its label and value, in the window: a plain Slider frame with a track of its own, so nothing depends on a template the client may not have. `x` is the left of its column.
local function slider(parent, name, x, y)
  local spec = Radar.NUMBERS[name]
  local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 12, y)
  label:SetText(spec[7])
  local value = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  value:SetPoint("TOPRIGHT", parent, "TOPLEFT", x + Panel.COLUMN - 12, y)
  local s = CreateFrame("Slider", nil, parent)
  s:SetOrientation("HORIZONTAL")
  s:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 12, y - 14)
  s:SetSize(Panel.COLUMN - 24, 14)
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

Panel.COLUMNS = 3     -- columns of sliders
Panel.COLUMN = 300   -- pixels across a column of sliders
Panel.ROW = 30       -- pixels from one slider to the next

-- The switches, each { text, get, set }: what the check boxes show and do. `set` takes true or false. The marks are the quest and service icons of tools/Places.lua.
local function mark(name) return function() return GN.Places and GN.Places.On(name) or false end, function(on) if GN.Places then GN.Places.Set(name, on) end end end
local function toggles()
  local list = {
    { "Show the radar", function() return Radar.On() end, function(on) Radar.SetOn(on) end },
    { "Fade out toward the edge", function() return Radar.FadeOn() end, function(on) Radar.SetFade(on) end },
    { "Radar key + left button drags the view", function() return Radar.DragOn() end, function(on) Radar.SetDrag(on) end },
    { "Wait for pictures to load (no black squares)", function() return Radar.WaitOn() end, function(on) Radar.SetWait(on) end },
    { "Merge overlapping wall pieces", function() return Radar.MergeOn() end, function(on) Radar.SetMerge(on) end },
    { "Hide cells out of view (faster)", function() return Radar.CullOn() end, function(on) Radar.SetCull(on) end },
    { "Shatter apart when it hides", function() return Radar.ShatterOn() end, function(on) Radar.SetShatter(on) end },
    { "Drawn X at the end of a route", function() return Radar.MarkStyle() == "pirate" end, function(on) Radar.SetMarkStyle(on and "pirate" or "classic") end },
    { "Show it now, to place it (drag it)", function() return Radar.Unlocked() end, function(on) Radar.Unlock(on) end },
    { "Record the last 20 seconds (diagnostics)", function() return Radar.Recording() end, function(on) Radar.SetRecord(on) end },
  }
  for _, e in ipairs({ { "givers", "Quest givers and turn-ins" }, { "objectives", "Quest objectives" }, { "services", "Vendors and services" }, { "names", "Names beside the icons" } }) do
    local get, set = mark(e[1])
    list[#list + 1] = { e[2], get, set }
  end
  return list
end

-- The text of the buttons that cycle a choice.
local function cycleTexts()
  return "Your arrow: " .. Radar.ArrowStyle(), "Detail: " .. Radar.Detail()
end

-- Shows the radar's settings on the sliders and the boxes (without writing them back).
function Panel.Refresh()
  if not frame then return end
  for _, row in ipairs(rows) do
    local v = Radar.Get(row.name)
    row.setting = true
    row.slider:SetValue(v)
    row.setting = false
    row.value:SetText(show(row.spec, v))
  end
  for _, box in ipairs(frame.boxes) do box:SetChecked(box.entry[2]() and true or false) end
  frame.style:SetText((cycleTexts()))
  frame.detail:SetText(select(2, cycleTexts()))
end

-- A check box with its text at (x, y) from the window's top left.
local function check(parent, entry, x, y)
  local box = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  box:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  box:SetSize(24, 24)
  box.text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  box.text:SetPoint("LEFT", box, "RIGHT", 2, 0)
  box.text:SetText(entry[1])
  box.entry = entry
  box.onClick = function(self) entry[3](self:GetChecked() and true or false); Panel.Refresh() end -- kept on the box so a test can click it
  box:SetScript("OnClick", GN.Guard("radar panel", box.onClick))
  return box
end

-- A button of the window's at (x, y) from its top left, `w` pixels across.
local function button(parent, text, x, y, w, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 22)
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  b:SetText(text)
  b.onClick = fn -- kept on the button so a test can click it
  b:SetScript("OnClick", GN.Guard("radar panel", fn))
  return b
end

local function build()
  if frame or not CreateFrame then return end
  frame = CreateFrame("Frame", "GrandNavigatorRadarPanel", UIParent, "BackdropTemplate")
  local perColumn = math.ceil(#Radar.ORDER / Panel.COLUMNS)
  local list = toggles()
  local boxRows = math.ceil(#list / 3)
  local width = Panel.COLUMN * Panel.COLUMNS + 20
  local top = 32 + perColumn * Panel.ROW + 6        -- where the switches begin
  local height = top + boxRows * 24 + 12 + 2 * 26 + 14
  frame:SetSize(width, height)
  -- a window too big for the screen is shrunk to fit it
  local sh = UIParent.GetHeight and UIParent:GetHeight() or height
  local sw = UIParent.GetWidth and UIParent:GetWidth() or width
  local fit = math.min(GN.GoodNumber(sh) and sh > 0 and (sh - 40) / height or 1, GN.GoodNumber(sw) and sw > 0 and (sw - 40) / width or 1)
  if fit < 1 then frame:SetScale(fit) end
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
  title:SetText("Radar Settings")
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 2, 2)
  for i, name in ipairs(Radar.ORDER) do
    local col, rowAt = math.floor((i - 1) / perColumn), (i - 1) % perColumn
    slider(frame, name, 10 + col * Panel.COLUMN, -32 - rowAt * Panel.ROW)
  end
  frame.boxes = {}
  local cw = math.floor((width - 20) / 3)
  for i, entry in ipairs(list) do
    local col, rowAt = (i - 1) % 3, math.floor((i - 1) / 3)
    frame.boxes[i] = check(frame, entry, 10 + col * cw, -top - rowAt * 24)
  end
  local by = -(top + boxRows * 24 + 12)
  local bw = math.floor((width - 40) / 3)
  frame.style = button(frame, "", 14, by, bw, function()
    local names = Radar.ARROW_NAMES
    local at = 1
    for i, name in ipairs(names) do if name == Radar.ArrowStyle() then at = i end end
    Radar.SetArrowStyle(names[at % #names + 1])
    Panel.Refresh()
  end)
  frame.detail = button(frame, "", 14 + bw + 6, by, bw, function()
    local names = Radar.DETAILS
    local at = 1
    for i, name in ipairs(names) do if name == Radar.Detail() then at = i end end
    Radar.SetDetail(names[at % #names + 1])
    Panel.Refresh()
  end)
  button(frame, "Put it back in the middle", 14 + 2 * (bw + 6), by, bw, function() Radar.Reset() end)
  button(frame, "Diagnostics", 14, by - 26, bw, function() GN.ShowText("Grand Navigator: radar diagnostics (Ctrl+A, Ctrl+C to copy; also saved)", Radar.Diagnose()) end)
  button(frame, "Rebuild the radar", 14 + bw + 6, by - 26, bw, function() Radar.Rebuild() end)
  button(frame, "Defaults", 14 + 2 * (bw + 6), by - 26, bw, function() Radar.Defaults(); Panel.Refresh() end)
  frame:SetScript("OnShow", function() Panel.Refresh() end)
  frame:Hide()
end

-- The window's frame, or nil before it has been opened.
function Panel.Frame() return frame end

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
