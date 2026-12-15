-- Grand Navigator options page: one page in the game's Options, under AddOns ("Grand Navigator"), laid out like Grand Compass HUD's settings: a heading, three columns
-- under gold-ruled headings (the arrow; the radar; trips, performance and tools), a tooltip on every control and a bar of resets at the bottom. The radar's many other numbers
-- stay in the Radar Settings window (the button on this page opens it). It reads and writes the same settings as the commands and the menu.
--   Options.Register()   makes the page and puts it in the client's settings (once, at login); returns true when the client took it
--   Options.Build()      fills the page with its controls (once; done when it is first shown); returns the page frame
--   Options.Open()       opens the client's Options on this page; returns true when it could
--   Options.Page()       the page's controls (for the tests); Options.Frame() the page frame, nil before Register
-- /gn options opens it. The right-click menu holds only what is wanted at a glance and a button for this page.

local GN = GrandNavigator
local Options = {}
GN.Options = Options

local panel, page, built, registered
Options.NAME = "Grand Navigator"

-- A fraction shown as a percent (0.25 as 25%).
local function pct(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end

-- A word with its first letter in capitals.
local function title(word) return tostring(word):sub(1, 1):upper() .. tostring(word):sub(2) end

-- The name for a choice in a list of { id, name } pairs, or the id when it is not there.
local function nameOf(list, id)
  for _, e in ipairs(list) do if e[1] == id then return e[2] end end
  return tostring(id)
end

-- A slider for one of the radar's number settings (Radar.NUMBERS): its range, step and default come from there. `percent` shows it as a percent. Returns the slider.
local function radarSlider(parent, name, text, x, y, width, percent, body)
  local R = GN.Radar
  local spec = R.NUMBERS[name]
  local function fmt(v) if percent then return pct(v) end return string.format("%." .. spec[5] .. "f", v) end
  return page:Slider(parent, text, x, y, width, spec[2], spec[3], spec[6], function() return R.Get(name) end, function(v) R.Set(name, v) end, fmt, spec[4], body, percent and 100 or 1)
end

-- Fills the page. Column A: the arrow. Column B: the radar. Column C: trips, performance, tools. Returns the page frame.
function Options.Build()
  if built or not panel then return panel end
  built = true
  local UI = GN.UI
  page = UI.Page()
  Options.page = page
  local A, R, P, T, S, O = GN.Arrow, GN.Radar, GN.Party, GN.Transport, GN.Search, GN.Overlay
  local ROW = 24 -- the step from one check box to the next, in every column

  UI.Label(panel, "Grand Navigator Settings", 16, -14, "GameFontNormalHuge")
  local hint = UI.Label(panel, "/gn [options | menu | radar | arrow | guard | help]", 16, -44, "GameFontHighlightSmall")
  hint:SetWidth(210)
  hint:SetWordWrap(true)

  -- the route: how it is chosen and drawn
  -- (on the line of the hint: the title in the huge font runs to about x 290 and covered the label when it sat on the title's line)
  UI.Label(panel, "Route Style", 236, -49, "GameFontNormal")
  local styleNames = S and S.STYLE_ORDER or {}
  page:Cycle(panel, 316, -44, 110, styleNames, function() return S.StyleName() end, function(name) GN.Cmd("style " .. name) end, title,
    "Route Style", "Fastest takes the shortest way. Balanced is the default: it takes roads and avoids steep ground when that costs little.")
  UI.Label(panel, "Line Look", 440, -49, "GameFontNormal")
  local lookNames = O and O.LOOKS or {}
  page:Cycle(panel, 506, -44, 110, lookNames, function() return O.Look() end, function(name) GN.Cmd("look " .. name) end, title,
    "Line Look", "How route lines are drawn on the minimap and the maps: a solid line, dots or dashes.")

  -- Column A: the arrow ------------------------------------------------------------------------------------------------------
  local ax = 16
  UI.Header(panel, "Arrow", ax, -72, 190)
  local y = -108
  local function arrowCheck(text, get, set, tipTitle, body)
    page:Check(panel, text, ax, y, get, set, tipTitle, body, 150)
    y = y - ROW
  end
  if A then
    arrowCheck("Show The Arrow", function() return A.On() end, function(on) A.SetOn(on) end, "Show The Arrow", "The arrow near the top of the screen that turns toward the next stretch of the route.")
    arrowCheck("Distance Under It", function() return A.LabelOn() end, function(on) A.SetLabel(on) end, "Distance Under The Arrow", "Shows the yards left to the goal under the arrow.")
    arrowCheck("Smooth Route Changes", function() return A.SmoothOn() end, function(on) A.SetSmooth(on) end, "Smooth Route Changes",
      "When a new route comes in, the arrow glides to its new aim over about a third of a second instead of snapping. Turning yourself still moves it at once.")
    arrowCheck("Dim When Way Is Behind", function() return A.DimOn() end, function(on) A.SetDim(on) end, "Dim The Arrow", "Fades the arrow to a dim look when the way lies behind you.")
  end
  if P then
    arrowCheck("Party Portrait Arrows", function() return P.On() end, function(on) P.SetOn(on) end, "Party Portrait Arrows", "Draws a class-coloured arrow on each party member's portrait that points to them.")
  end
  if A then
    local shapeIds = {}
    for _, e in ipairs(A.SHAPES) do shapeIds[#shapeIds + 1] = e[1] end
    page:Cycle(panel, ax, y, 190, shapeIds, function() return A.Shape() end, function(id) A.SetShape(id) end, function(id) return "Shape: " .. nameOf(A.SHAPES, id) end,
      "Arrow Shape", "The picture the arrow is drawn with: flat, or one of four 3D shapes.")
    y = y - 28
    local sizeIds = {}
    for _, e in ipairs(A.SIZES) do sizeIds[#sizeIds + 1] = e[2] end
    page:Cycle(panel, ax, y, 190, sizeIds, function() return A.GetSize() end, function(px) A.SetSize(px) end, function(px)
      for _, e in ipairs(A.SIZES) do if e[2] == px then return "Size: " .. e[1] end end
      return "Size: " .. tostring(px) .. " px"
    end, "Arrow Size", "How big the arrow is drawn: small, normal, large or huge.")
    y = y - 28
  end
  if P then
    local scaleIds = {}
    for _, e in ipairs(P.SCALES) do scaleIds[#scaleIds + 1] = e[1] end
    page:Cycle(panel, ax, y, 190, scaleIds, function() return (P.Scale()) end, function(id) P.SetScale(id) end, function(id) return "Party Arrows: " .. title(id) end,
      "Party Arrow Size", "How big the arrows on the party portraits are.")
    y = y - 28
  end
  if A then
    y = y - 8
    arrowCheck("Unlock To Move It", function() return A.Unlocked() end, function(on) A.Unlock(on) end, "Unlock The Arrow To Move It",
      "Shows the arrow even with no route so that you can drag it with the left button. Untick it to lock the arrow where it is (also on the right-click menu: Move the arrow).")
    page:Button(panel, "Center On The Screen", ax, y, 190, function() A.Center() end, "Center The Arrow", "Puts the arrow in the middle of the screen.")
    y = y - 28
    page:Button(panel, "Center Left To Right", ax, y, 190, function() A.Center(true) end, "Center Left To Right", "Centers the arrow across the screen and keeps its height.")
    y = y - 28
    page:Button(panel, "Back To The Top", ax, y, 190, function() A.Reset() end, "Arrow Back To The Top", "Puts the arrow back at its first place, at the top of the screen.")
  end

  -- Column B: the radar ------------------------------------------------------------------------------------------------------
  local bx = 228
  UI.Header(panel, "Radar", bx, -72, 170)
  y = -108
  if R then
    page:Check(panel, "Show The Radar", bx, y, function() return R.On() end, function(on) R.SetOn(on) end, "Show The Radar",
      "A see-through line map over the game view, centred on you: walls, ground edges, contour lines and your route.", 140)
    y = y - ROW - 4
    radarSlider(panel, "scale", "Zoom", bx, y, 108, false, "How many pixels a yard takes. Larger shows less ground, bigger. The mouse wheel over the radar changes it too.")
    y = y - 44
    radarSlider(panel, "size", "Size", bx, y, 108, false, "How many pixels across the radar is. A larger radar draws more pieces; the change applies after you stop moving the slider.")
    y = y - 44
    radarSlider(panel, "alpha", "Opacity", bx, y, 108, true, "How solid the whole map is. The layers in Radar Settings keep their own opacity under this one.")
    y = y - 44
    local function rcheck(text, get, set, tipTitle, body)
      page:Check(panel, text, bx, y, get, set, tipTitle, body, 140)
      y = y - ROW
    end
    rcheck("Fade Toward The Edge", function() return R.FadeOn() end, function(on) R.SetFade(on) end, "Fade Out Toward The Edge", "Fades the map out toward the rim of the radar.")
    rcheck("Drag The View", function() return R.DragOn() end, function(on) R.SetDrag(on) end, "Drag The View", "Holding the radar key (the backtick) and dragging with the left button moves the view up to 400 yards from you. It comes back after a few seconds.")
    rcheck("Hide Cells Out Of View", function() return R.CullOn() end, function(on) R.SetCull(on) end, "Hide Cells Out Of View",
      "Squares of the map that lie outside the circle are laid out but not drawn. Faster, and nothing shows that you would have seen. Turn it off to compare.")
    rcheck("Merge Touching Walls", function() return R.MergeOn() end, function(on) R.SetMerge(on) end, "Merge Overlapping Walls",
      "Wall pieces that lie on one line and touch or overlap are drawn as one piece (no end moves more than a quarter of a yard). Fewer pieces to draw; the map is laid out again when you change it.")
    local detailNames = R.DETAILS
    page:Cycle(panel, bx, y, 170, detailNames, function() return R.Detail() end, function(name) R.SetDetail(name) end, function(name) return "Detail: " .. name end, "Detail",
      "Balanced leaves out every other faint contour line and the tiniest walls of other floors. Light leaves out more. Full draws everything. The main walls are never thinned.")
    y = y - 28
    page:Button(panel, "All Radar Settings...", bx, y, 170, function() if GN.RadarPanel then GN.RadarPanel.Toggle() end end, "All Radar Settings",
      "Opens the window with every radar number: the opacity of each layer, line widths, icons, the arrow and cone, the budget and the diagnostics.")
  end

  -- Column C: trips, performance, tools ---------------------------------------------------------------------------------------
  local cx = 412
  UI.Header(panel, "Rides To Use", cx, -72, 232)
  y = -108
  if T then
    -- two columns of three: six rows in one column pushed the bottom buttons off the page
    local rides = { { "flight", "Flight Paths" }, { "zeppelin", "Zeppelins" }, { "boat", "Boats" }, { "tram", "The Tram" }, { "teleport", "Portals" }, { "lift", "Lifts" } }
    for i, e in ipairs(rides) do
      local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
      page:Check(panel, e[2], cx + col * 116, y - row * ROW, function() return not T.Disabled(e[1]) end, function(on)
        if (T.Disabled(e[1]) and true or false) == on then T.Toggle(e[1]) end
      end, "Use " .. e[2], e[1] == "lift" and "Lets routes ride lifts (Undercity, Thunder Bluff, the Great Lift and others) when that beats walking round." or
        "Lets the trip planner use this kind of ride when it beats walking. Turn it off to see the walking route or to compare.", 90)
    end
    y = y - 3 * ROW
  end
  y = y - 12
  UI.Header(panel, "Performance", cx, y, 232)
  y = y - 36
  page:Check(panel, "Frame Guard", cx, y, function() return GN.GuardOn() end, function(on) GN.SetGuard(on) end, "Frame Guard",
    "Searches and the radar's layout take only a share of each frame as your game runs it, and ease off for a moment after a frame that ran long. Off, they top a frame up to 20 ms as before.", 200)
  y = y - ROW
  page:Check(panel, "Load Map Data At Loading Screens", cx, y, function() return GN.Preload.On() end, function(on) GN.Preload.SetOn(on) end, "Load Map Data At Loading Screens",
    "Loads the map data of the continent you are on while the game's loading screen is up, so a route never waits for the client to read it in the middle of play. It keeps 40 to 55 MB in memory. Off, the data loads when a route first needs it, which can stall the game for a moment.", 200)
  y = y - ROW
  page:Slider(panel, "Share Of A Frame", cx, y, 160, GN.JOB_SHARE_MIN, GN.JOB_SHARE_MAX, 0.05, function() return GN.JobShare() end, function(v) GN.SetJobShare(v) end, pct, GN.JOB_SHARE,
    "How much of a frame the searches and the radar's layout may take together (never more than 2.5 ms). A smaller share keeps the game smoother and makes a long search take longer.", 100)
  y = y - 52
  UI.Header(panel, "Tools", cx, y, 232)
  y = y - 36
  page:Check(panel, "Show The Action Bar", cx, y, function() return GN.Bar and GN.Bar.frame and GN.Bar.frame:IsShown() or false end, function(on) if GN.Bar then GN.Bar.Show(on) end end,
    "Action Bar", "The small bar of tools. Everything on it is also on the right-click menu.", 200)
  y = y - ROW
  if GN.Menu then
    page:Check(panel, "Right-Click Menu On Minimap", cx, y, function() return GN.Menu.MinimapOn() end, function(on) GN.Menu.SetMinimap(on) end, "Right-Click Menu On The Minimap",
      "Right-clicking the minimap opens Grand Navigator's menu after the game's own. Turn it off to leave the minimap alone. Right-clicking the arrow opens it either way.", 200)
    y = y - ROW
  end
  page:Check(panel, "Dots At Route Ends On World Map", cx, y, function() return GN.Overlay.WorldEnds() end, function(on) GN.Overlay.SetWorldEnds(on) end, "Dots At Route Ends On The World Map",
    "Draws a dot at the start and the end of the route on the world map. Off by default: the route line is enough, and a dot beside the game's own pin can look like a second waypoint. The minimap and the radar keep their dots.", 200)
  y = y - ROW
  y = y - 4
  page:Button(panel, "Route Info", cx, y, 112, function() GN.Cmd("info") end, "Route Info", "Opens a report of your position, facing, route and the mesh around you, ready to copy.")
  page:Button(panel, "Status", cx + 120, y, 112, function() GN.Cmd("status") end, "Status", "Prints what is loaded and what the engine is doing.")
  y = y - 28
  page:Button(panel, "Test Suite", cx, y, 112, function() if GN.Suite then GN.Suite.Open() end end, "Test Suite", "Opens the test suite window.")
  page:Button(panel, "Tests", cx + 120, y, 112, function() GN.Cmd("test") end, "Tests", "Runs the core tests and the focus list. /gn test all runs everything.")

  -- the bottom bar
  local rule = panel:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 16, -576)
  rule:SetSize(628, 1)
  rule:SetColorTexture(unpack(UI.RULE))
  page:Button(panel, "Reset All Routes", 16, -588, 130, function() GN.Reset() end, "Reset All Routes", "Stops the route in progress and clears every line this addon has drawn.")
  if R then
    page:Button(panel, "Radar Defaults", 152, -588, 120, function() R.Defaults() end, "Radar Defaults", "Puts every radar setting back to its default. Where the radar sits on screen is kept.")
  end
  page:Button(panel, "Guard Defaults", 278, -588, 120, function() GN.SetGuard(true); GN.SetJobShare(GN.JOB_SHARE) end, "Frame Guard Defaults", "Turns the frame guard on and sets its share back to two fifths of a frame.")

  panel:SetScript("OnShow", GN.Guard("options", function() page.Refresh() end))
  page.Refresh()
  return panel
end

-- The Radar settings the page shows change from the mouse wheel and the Radar Settings window too; the page follows them while it is open.
local function follow()
  local R = GN.Radar
  if not R then return end
  local prev = R.OnSet
  R.OnSet = function(...)
    if prev then prev(...) end
    if page and panel and panel:IsShown() then page.Refresh() end
  end
end

-- Makes the page and gives it to the client's settings, under AddOns (again, when the client did not take it the first time). The controls are made when the page
-- is first shown. Returns true when the client took it (false on a client without the settings API; /gn options then says so).
function Options.Register()
  if registered then return true end
  if not CreateFrame then return false end
  if not panel then
    panel = CreateFrame("Frame")
    panel.name = Options.NAME
    panel:SetScript("OnShow", GN.Guard("options", function() Options.Build() end))
    follow()
  end
  local settings = GN.Global("Settings")
  if type(settings) ~= "table" or not (settings.RegisterCanvasLayoutCategory and settings.RegisterAddOnCategory) then return false end
  local ok, category = pcall(settings.RegisterCanvasLayoutCategory, panel, panel.name)
  if not (ok and category) then return false end
  ok = pcall(settings.RegisterAddOnCategory, category)
  if not ok then return false end
  local idOk, id = pcall(category.GetID, category)
  Options.categoryID = idOk and id or nil
  registered = true
  return true
end

-- The page frame, nil before Register. The controls of the page (for the tests), nil before it is built.
function Options.Frame() return panel end
function Options.Page() return page end

-- Opens the client's Options on this page. Returns true when the client could (the page is registered and the client has the call), false with a chat line when not.
function Options.Open()
  Options.Register()
  local settings = GN.Global("Settings")
  if Options.categoryID and type(settings) == "table" and settings.OpenToCategory then
    local ok = pcall(settings.OpenToCategory, Options.categoryID)
    if ok then return true end
  end
  GN.Print("options: this client has no settings page for add-ons; the same switches are on the right-click menu and /gn radar config")
  return false
end

GN.On("PLAYER_LOGIN", function() Options.Register() end)
