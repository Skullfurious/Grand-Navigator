-- Grand Navigator radar settings window ("Radar Settings"), in the style of Grand Compass HUD's settings (tools/UI.lua): three columns of sliders under gold-ruled headings
-- (the map, the layers, you and the marks), a check box for each switch (showing the radar, the edge fade, dragging the view, the pictures waiting to load, merging walls, hiding
-- the cells out of view, the shatter, the drawn X, placing the radar, the recorder, the four kinds of marks) and a row of buttons (your arrow and the detail, which cycle a choice,
-- and putting the radar back in the middle, the diagnostics, a rebuild, the defaults). Every control has a tooltip. Every change is applied while the slider is dragged: the opacities
-- and the zoom at once, the size after the short wait in Radar.SETTLE, so the radar can be watched while it is tuned; a value can be typed into the box beside a slider. Open it with
-- /gn radar config or from the menu or the options page. It reads and writes the radar's settings only.

local GN = GrandNavigator
local Radar = GN.Radar
local UI = GN.UI

local Panel = {}
GN.RadarPanel = Panel

local frame, page
local COLUMN = 296   -- pixels across a column of sliders
local ROW = 32       -- pixels from one slider to the next

-- The sliders in each column, by the name of the setting (every name of Radar.ORDER is in one of them).
local COLUMNS = {
  { "Map", { "scale", "size", "alpha", "route", "routeSize", "budget", "recenter" } },
  { "Layers", { "backdrop", "fill", "walls", "floors", "contours", "streets", "wallWidth", "lineWidth" } },
  { "You And The Marks", { "player", "arrow", "cone", "coneSize", "icons", "labels", "decay" } },
}

-- What each slider does, for its tooltip.
local TIPS = {
  scale = "How many pixels a yard takes. Larger shows less ground, bigger. The mouse wheel over the radar changes it too. Zooming draws nothing again: the laid-out map is only scaled.",
  size = "How many pixels across the radar is. A larger radar lays out more cells; the change is applied a moment after you stop moving the slider.",
  alpha = "How solid the whole map is: the layers, the route and the marks together. Each layer keeps its own opacity under this one.",
  route = "How solid the route line and the target marks are.",
  routeSize = "How thick the route line and its dots are, as a multiple of their normal size.",
  budget = "The most line pieces laid out at once. The client stops drawing past about 16,000, so a smaller budget is safer and a larger one shows more at a big size or when zoomed out.",
  recenter = "Seconds after you let go of a dragged view before it comes back onto you. 0 leaves it where it is.",
  backdrop = "A dark blue plate under the map, for contrast. 0 turns it off.",
  fill = "A soft picture over the ground that cannot be walked (buildings, rock, interiors). 0 turns it off and the picture is not laid out.",
  walls = "The walls of buildings on the main walkable level and the edges of the ground (cliffs, water). 0 turns the layer off.",
  floors = "Walls of upper floors, cellars and rooftops. 0 turns the layer off. About half of the pieces on screen in a city are these.",
  contours = "Terrain contour lines every 4 yards, every fifth one stronger. 0 turns the layer off.",
  streets = "Contour lines of the street surface every 2 yards (ramps, stairs, mounds). 0 turns the layer off.",
  wallWidth = "How wide the wall lines are, in pixels at 4 pixels a yard. They are magnified with the zoom.",
  lineWidth = "How wide the contour lines are, in pixels at 4 pixels a yard. The stronger index lines are one pixel wider.",
  player = "How solid your arrow is.",
  arrow = "How big your arrow is, in pixels.",
  cone = "How solid the cone of vision in front of you is. 0 turns it off.",
  coneSize = "How far the cone reaches, in pixels. It is tied to neither the arrow nor the zoom.",
  icons = "How solid the quest and service icons are. 0 turns them off.",
  labels = "How solid the names beside the icons are. 0 turns them off.",
  decay = "Seconds the radar takes to shatter apart when it hides. 0 turns the effect off.",
}

-- A number as the slider shows it: with the decimals its setting has.
local function show(spec, v) return string.format("%." .. spec[5] .. "f", v) end

-- The switches, each { text, get, set, tip }: what the check boxes show and do. `set` takes true or false. The marks are the quest and service icons of tools/Places.lua.
local function mark(name) return function() return GN.Places and GN.Places.On(name) or false end, function(on) if GN.Places then GN.Places.Set(name, on) end end end
local function toggles()
  local list = {
    { "Show the radar", function() return Radar.On() end, function(on) Radar.SetOn(on) end, "Shows the radar. The radar key is the backtick." },
    { "Fade out toward the edge", function() return Radar.FadeOn() end, function(on) Radar.SetFade(on) end, "Fades the map out toward the rim, so the circle has no hard edge. Off, the map is a square cut to the circle." },
    { "Radar key + left button drags the view", function() return Radar.DragOn() end, function(on) Radar.SetDrag(on) end, "Holding the radar key and dragging with the left button moves the view up to 400 yards from you. It comes back after the Recentre time." },
    { "Wait for pictures to load (no black squares)", function() return Radar.WaitOn() end, function(on) Radar.SetWait(on) end, "A cell is shown only after the client has loaded its fill picture, so no black square shows. It gives up after 30 frames, and for the session after two timeouts." },
    { "Merge overlapping wall pieces", function() return Radar.MergeOn() end, function(on) Radar.SetMerge(on) end, "Wall pieces on one line that touch or overlap are laid out as one piece (no end moves more than a quarter of a yard; a gap of half a yard or more stays open). Fewer pieces to draw." },
    { "Close pixel seams between squares", function() return Radar.SeamOn() end, function(on) Radar.SetSeam(on) end, "Stops the client rounding the edges of neighbouring squares of the fill on its own, which can leave a one pixel line where two meet. Untick it to compare." },
    { "Hide cells out of view (faster)", function() return Radar.CullOn() end, function(on) Radar.SetCull(on) end, "Cells outside the circle are laid out but not drawn. Faster, and nothing shows that you would have seen." },
    { "Shatter apart when it hides", function() return Radar.ShatterOn() end, function(on) Radar.SetShatter(on) end, "The map breaks apart for a moment when the radar hides (in an instance, on a taxi, on the world map), instead of vanishing. Its length is the Shatter time." },
    { "Drawn X at the end of a route", function() return Radar.MarkStyle() == "pirate" end, function(on) Radar.SetMarkStyle(on and "pirate" or "classic") end, "Marks the end of a route with a drawn red X. Off, two crossed bars." },
    { "Show it now, to place it (drag it)", function() return Radar.Unlocked() end, function(on) Radar.Unlock(on) end, "Shows the radar and lets you drag its frame with the left button to move it. Untick it when it sits where you want it." },
    { "Record the last 20 seconds (diagnostics)", function() return Radar.Recording() end, function(on) Radar.SetRecord(on) end, "Keeps the state twice a second and the last 80 events, for the Diagnostics report. Turn it on, walk, then press Diagnostics." },
  }
  for _, e in ipairs({ { "givers", "Quest givers and turn-ins", "Quest-giver and turn-in icons on the radar." }, { "objectives", "Quest objectives", "Icons where the objectives of your tracked quests are." },
    { "services", "Vendors and services", "Icons for vendors, repair, flight masters, inns and the like." }, { "names", "Names beside the icons", "Writes the name beside each icon (its opacity is the Labels slider)." } }) do
    local get, set = mark(e[1])
    list[#list + 1] = { e[2], get, set, e[3] }
  end
  return list
end

-- Shows the radar's settings on the sliders and the boxes (without writing them back).
function Panel.Refresh()
  if page then page.Refresh() end
end

-- Makes the window, hidden, the first time it is wanted.
local function build()
  if frame or not CreateFrame then return end
  local list = toggles()
  local boxRows = math.ceil((#list + 1) / 3) -- the switches and, in the next place, the fill picture button
  local perColumn = 0
  for _, col in ipairs(COLUMNS) do perColumn = math.max(perColumn, #col[2]) end
  local width = COLUMN * 3 + 28
  local top = 70 + perColumn * ROW + 8          -- where the switches begin
  local height = top + boxRows * 24 + 8 + 24 + 14
  frame = CreateFrame("Frame", "GrandNavigatorRadarPanel", UIParent)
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
  local edge = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
  edge:SetPoint("TOPLEFT", -1, 1)
  edge:SetPoint("BOTTOMRIGHT", 1, -1)
  edge:SetColorTexture(unpack(UI.BORDER))
  local back = frame:CreateTexture(nil, "BACKGROUND")
  back:SetAllPoints()
  back:SetColorTexture(0.06, 0.06, 0.07, 0.97)
  if UISpecialFrames then table.insert(UISpecialFrames, "GrandNavigatorRadarPanel") end -- Escape closes it
  UI.Label(frame, "Radar Settings", 14, -10, "GameFontNormalLarge")
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 2, 2)

  page = UI.Page()
  frame.sliders = {}
  for c, col in ipairs(COLUMNS) do
    local x = 14 + (c - 1) * COLUMN
    UI.Header(frame, col[1], x, -36, COLUMN - 20)
    for i, name in ipairs(col[2]) do
      local spec = Radar.NUMBERS[name]
      frame.sliders[name] = page:Slider(frame, spec[7], x, -70 - (i - 1) * ROW, COLUMN - 82, spec[2], spec[3], spec[6], function() return Radar.Get(name) end, function(v)
        Panel.busy = true -- the window is the one changing the setting: it does not show it back, which would fight the slider under the mouse
        local ok, err = pcall(Radar.Set, name, v)
        Panel.busy = false
        if not ok then GN.Fail("radar panel", err) end
      end, function(v) return show(spec, v) end, spec[4], TIPS[name], 1, true)
    end
  end

  local rule = frame:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 14, -(top - 6))
  rule:SetSize(width - 28, 1)
  rule:SetColorTexture(unpack(UI.RULE))
  frame.boxes = {}
  local cw = math.floor((width - 28) / 3)
  for i, entry in ipairs(list) do
    local col, rowAt = (i - 1) % 3, math.floor((i - 1) / 3)
    local box = page:Check(frame, entry[1], 14 + col * cw, -top - rowAt * 24, entry[2], entry[3], entry[1], entry[4], cw - 36)
    box.entry = entry -- kept on the box so a test can read its text and setting
    frame.boxes[i] = box
  end

  local n = #list
  frame.fill = page:Cycle(frame, 14 + (n % 3) * cw, -top - math.floor(n / 3) * 24, cw - 36, Radar.FILL_RES, function() return tostring(Radar.FillRes()) end, function(name) Radar.SetFillRes(name) end,
    function(name) return "Fill Picture: " .. name .. " px/yd" end, "Fill Picture",
    "How sharp the picture of the unwalkable ground is, in pixels to the yard. 1 is the default and the lightest; 2 and 4 are sharper and need 4 and 16 times the texture memory. The map is laid out again when you change it.")

  local by = -(top + boxRows * 24 + 8)
  local bw = math.floor((width - 28 - 5 * 6) / 6)
  frame.style = page:Cycle(frame, 14, by, bw, Radar.ARROW_NAMES, function() return Radar.ArrowStyle() end, function(name) Radar.SetArrowStyle(name) end,
    function(name) return "Arrow: " .. name end, "Your Arrow", "The picture your arrow is drawn with: classic (a golden arrowhead) or minimap (the client's own arrow).")
  frame.detail = page:Cycle(frame, 14 + (bw + 6), by, bw, Radar.DETAILS, function() return Radar.Detail() end, function(name) Radar.SetDetail(name) end,
    function(name) return "Detail: " .. name end, "Detail", "Balanced leaves out every other faint contour line and the tiniest walls of other floors. Light leaves out more. Full draws everything. The main walls are never thinned.")
  page:Button(frame, "Back To The Middle", 14 + 2 * (bw + 6), by, bw, function() Radar.Reset() end, "Back To The Middle", "Puts the radar back in the middle of the screen and shows the view on you. Its settings are kept.")
  page:Button(frame, "Diagnostics", 14 + 3 * (bw + 6), by, bw, function() GN.ShowText("Grand Navigator: radar diagnostics (Ctrl+A, Ctrl+C to copy; also saved)", Radar.Diagnose()) end,
    "Diagnostics", "Opens a report of every radar setting and state (cells, jobs, memory, errors, the recorder) that you can copy. The last three are also saved.")
  page:Button(frame, "Rebuild The Radar", 14 + 4 * (bw + 6), by, bw, function() Radar.Rebuild() end, "Rebuild The Radar", "Throws the laid-out map away and lays it out again. Use it if the radar looks wrong.")
  page:Button(frame, "Defaults", 14 + 5 * (bw + 6), by, bw, function() Radar.Defaults() end, "Defaults", "Puts every radar setting back to its default (where the radar sits is kept).")
  frame:SetScript("OnShow", GN.Guard("radar panel", function() Panel.Refresh() end))
  page.Refresh()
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
