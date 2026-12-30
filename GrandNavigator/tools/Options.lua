-- Grand Navigator options page: one page in the game's Options, under AddOns ("Grand Navigator"), laid out like Grand Compass HUD's settings: a heading, three columns
-- under gold-ruled headings (the arrow; routing & beacon; trips, performance and tools), a tooltip on every control and a bar of resets at the bottom.
--   Options.Register()   makes the page and puts it in the client's settings (once, at login); returns true when the client took it
--   Options.Build()      fills the page with its controls (once; done when it is first shown); returns the page frame
--   Options.Open()       opens the client's Options on this page; returns true when it could
--   Options.Page()       the page's controls (for the tests); Options.Frame() the page frame, nil before Register
-- /gn options opens it. The right-click menu holds only what is wanted at a glance and a button for this page.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local Options = {}
GN.Options = Options

local panel, page, built, registered
Options.NAME = "Grand Navigator"

-- A fraction shown as a percent (0.25 as 25%).
local function pct(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end

-- The name for a choice in a list of { id, name } pairs, in the language in use, or the id when it is not there.
local function nameOf(list, id)
  for _, e in ipairs(list) do if e[1] == id then return L[e[2]] end end
  return tostring(id)
end

-- Fills the page. Column A: the arrow. Column B: routing & beacon. Column C: trips, performance, tools. Returns the page frame.
function Options.Build()
  if built or not panel then return panel end
  built = true
  local UI = GN.UI
  page = UI.Page()
  Options.page = page
  local A, P, T, S, O, G, B, Q = GN.Arrow, GN.Party, GN.Transport, GN.Search, GN.Overlay, GN.Goals, GN.Beacon, GN.Quest
  local ROW = 24 -- the step from one check box to the next, in every column

  UI.Label(panel, LocKey("Grand Navigator Settings"), 16, -14, "GameFontNormalHuge", 310)
  local hint = UI.Label(panel, LocKey("/gn opens Options  |  /gn [help | menu | arrow | beacon | corpse | silent]"), 16, -44, "GameFontHighlightSmall")
  hint:SetWidth(210)
  hint:SetWordWrap(true)

  UI.Label(panel, LocKey("Language"), 346, -19, "GameFontNormal", 94)
  page:List(panel, 446, -14, 170, GN.LanguageList, function() return GN.DB().opts.language or "auto" end, GN.SetLanguage, GN.LanguageLabel,
    "Language", "The language of Grand Navigator's own windows, tooltips and messages. Automatic follows the language of your game client. Slash commands and reports for the author stay in English.")

  -- the route: how it is chosen and drawn
  -- (on the line of the hint: the title in the huge font runs to about x 290 and covered the label when it sat on the title's line)
  UI.Label(panel, LocKey("Route Style"), 236, -49, "GameFontNormal", 76)
  local styleNames = S and S.STYLE_ORDER or {}
  page:Cycle(panel, 316, -44, 110, styleNames, function() return S.StyleName() end, function(name) GN.Cmd("style " .. name) end, UI.Word,
    "Route Style", "Fastest takes the shortest way. Balanced is the default: it takes roads and avoids steep ground when that costs little.")
  UI.Label(panel, LocKey("Line Look"), 440, -49, "GameFontNormal", 62)
  local lookNames = O and O.LOOKS or {}
  page:Cycle(panel, 506, -44, 110, lookNames, function() return O.Look() end, function(name) GN.Cmd("look " .. name) end, UI.Word,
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
    page:Cycle(panel, ax, y, 190, shapeIds, function() return A.Shape() end, function(id) A.SetShape(id) end, function(id) return string.format(L["Shape: %s"], nameOf(A.SHAPES, id)) end,
      "Arrow Shape", "The picture the arrow is drawn with: flat, or one of four 3D shapes.")
    y = y - 28
    local sizeIds = {}
    for _, e in ipairs(A.SIZES) do sizeIds[#sizeIds + 1] = e[2] end
    local function sizeText(px)
      for _, e in ipairs(A.SIZES) do if e[2] == px then return string.format(L["Size: %s"], L[e[1]]) end end
      return string.format(L["Size: %s px"], tostring(px))
    end
    page:Cycle(panel, ax, y, 190, sizeIds, function() return A.GetSize() end, function(px) A.SetSize(px) end, sizeText, "Arrow Size", "How big the arrow is drawn: small, normal, large or huge.")
    y = y - 28
  end
  if P then
    local scaleIds = {}
    for _, e in ipairs(P.SCALES) do scaleIds[#scaleIds + 1] = e[1] end
    page:Cycle(panel, ax, y, 190, scaleIds, function() return (P.Scale()) end, function(id) P.SetScale(id) end, function(id) return string.format(L["Party Arrows: %s"], UI.Word(id)) end,
      "Party Arrow Size", "How big the arrows on the party portraits are.")
    y = y - 28
  end
  if A then
    y = y - 8
    arrowCheck("Lock Arrow Position", function() return not A.Unlocked() end, function(locked) A.Unlock(not locked) end, "Lock Arrow Position",
      "When checked (default), the arrow is locked in place and cannot be accidentally dragged. Uncheck to show and drag it with the left mouse button.")
    page:Button(panel, "Center On The Screen", ax, y, 190, function() A.Center() end, "Center The Arrow", "Puts the arrow in the middle of the screen.")
    y = y - 28
    page:Button(panel, "Center Left To Right", ax, y, 190, function() A.Center(true) end, "Center Left To Right", "Centers the arrow across the screen and keeps its height.")
    y = y - 28
    page:Button(panel, "Back To The Top", ax, y, 190, function() A.Reset() end, "Arrow Back To The Top", "Puts the arrow back at its first place, at the top of the screen.")
  end

  -- Column B: routing & on-screen beacon -------------------------------------------------------------------------------------
  local bx = 228
  UI.Header(panel, "Routing & Beacon", bx, -72, 170)
  y = -108
  local function bcheck(text, get, set, tipTitle, body)
    page:Check(panel, text, bx, y, get, set, tipTitle, body, 145)
    y = y - ROW
  end
  if G then
    bcheck("Auto-Route To Corpse", function() return G.CorpseAuto() end, function(on) G.SetCorpseAuto(on) end,
      "Auto-Route To Corpse", "Automatically routes back to your body when you release spirit.")
    bcheck("Pre-Cache Corpse Path", function() return G.CorpsePrepOn() end, function(on) G.SetCorpsePrep(on) end,
      "Background Loose Corpse Pre-Cache", "Quietly pre-computes a loose path from the nearest graveyard in the background for instant switching on release.")
    bcheck("Show Distance Tracker", function() return G.TrackerOn() end, function(on) G.SetTracker(on) end,
      "Distance Tracker", "Shows remaining yards and estimated travel time along the active route.")
  end
  if Q then
    bcheck("Auto-Route Focused Quest", function() return Q.On() end, function(on) Q.SetOn(on) end,
      "Auto-Route Focused Quest", "Automatically routes to your focused quest objective when no manual waypoint is active.")
  end
  if B then
    bcheck("Show On-Screen Beacon", function() return B.On() end, function(on) B.SetOn(on) end,
      "On-Screen Beacon", "Shows a chevron on screen pointing along the route to your goal, with the distance.")
    bcheck("Show Radial HUD Ring", function() return B.HudOn() end, function(on) B.SetHud(on) end,
      "Radial HUD Ring", "Shows the chevron on a ring around the middle of the screen.")
    y = y - 6
    page:Slider(panel, "Beacon Ring Radius", bx, y, 108, B.RADIUS_MIN, B.RADIUS_MAX, 5,
      function() return B.Radius() end, function(v) B.SetRadius(v) end,
      function(v) return string.format(L["%d px"], math.floor(v + 0.5)) end, B.RADIUS_DEFAULT,
      "Distance in pixels from screen center to the directional beacon ring.", 1)
    y = y - 48
    page:Slider(panel, "Beacon Opacity", bx, y, 108, 0.1, 1.0, 0.05,
      function() return B.Alpha() end, function(v) B.SetAlpha(v) end, pct, B.ALPHA_DEFAULT,
      "Opacity of the radial HUD beacon ring.", 100)
    y = y - 48
  end
  if G and GN.Nav then
    page:Slider(panel, "Arrive Distance (yd)", bx, y, 108, G.ARRIVE_MIN, G.ARRIVE_MAX, 1,
      function() return GN.Nav.ARRIVE end, function(v) G.SetArrive(v) end,
      function(v) return string.format(L["%d yd"], math.floor(v + 0.5)) end, G.ARRIVE_DEFAULT,
      "Yards from your destination that count as arrived.", 1)
    y = y - 48
    page:Slider(panel, "Replan Tolerance (yd)", bx, y, 108, G.OFF_MIN, G.OFF_MAX, 1,
      function() return GN.Nav.OFF end, function(v) G.SetTolerance(v) end,
      function(v) return string.format(L["%d yd"], math.floor(v + 0.5)) end, G.OFF_DEFAULT,
      "How many yards off the planned line you can drift before a new route is calculated.", 1)
  end

  -- Column C: trips, performance, tools ---------------------------------------------------------------------------------------
  local cx = 412
  UI.Header(panel, "Rides To Use", cx, -72, 232)
  y = -108
  if T then
    -- two columns of three: six rows in one column pushed the bottom buttons off the page
    local rides = {
      { "flight", LocKey("Flight Paths"), LocKey("Use Flight Paths") }, { "zeppelin", LocKey("Zeppelins"), LocKey("Use Zeppelins") }, { "boat", LocKey("Boats"), LocKey("Use Boats") },
      { "tram", LocKey("The Tram"), LocKey("Use The Tram") }, { "teleport", LocKey("Portals"), LocKey("Use Portals") }, { "lift", LocKey("Lifts"), LocKey("Use Lifts") },
    }
    for i, e in ipairs(rides) do
      local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
      page:Check(panel, e[2], cx + col * 116, y - row * ROW, function() return not T.Disabled(e[1]) end, function(on)
        if (T.Disabled(e[1]) and true or false) == on then T.Toggle(e[1]) end
      end, e[3], e[1] == "lift" and "Lets routes ride lifts (Undercity, Thunder Bluff, the Great Lift and others) when that beats walking round." or
        "Lets the trip planner use this kind of ride when it beats walking. Turn it off to see the walking route or to compare.", 90)
    end
    y = y - 3 * ROW
  end
  y = y - 12
  UI.Header(panel, "Performance", cx, y, 232)
  y = y - 36
  page:Check(panel, "Frame Guard", cx, y, function() return GN.GuardOn() end, function(on) GN.SetGuard(on) end, "Frame Guard",
    "Searches take only a share of each frame as your game runs it, and ease off for a moment after a frame that ran long. Off, they top a frame up to 20 ms as before.", 200)
  y = y - ROW
  page:Check(panel, "Load Map Data At Loading Screens", cx, y, function() return GN.Preload.On() end, function(on) GN.Preload.SetOn(on) end, "Load Map Data At Loading Screens",
    "Loads the map data of the continent you are on while the game's loading screen is up, so a route never waits for the client to read it in the middle of play. It keeps 40 to 55 MB in memory. Off, the data loads when a route first needs it, which can stall the game for a moment.", 200)
  y = y - ROW
  page:Slider(panel, "Share Of A Frame", cx, y, 160, GN.JOB_SHARE_MIN, GN.JOB_SHARE_MAX, 0.05, function() return GN.JobShare() end, function(v) GN.SetJobShare(v) end, pct, GN.JOB_SHARE,
    "How much of a frame the searches may take (never more than 2.5 ms). A smaller share keeps the game smoother and makes a long search take longer.", 100)
  y = y - 52
  UI.Header(panel, "Tools", cx, y, 232)
  y = y - 36
  page:Check(panel, "Silent Mode (No Chat Output)", cx, y, function() return GN.SilentOn() end, function(on) GN.SetSilent(on) end,
    "Silent Mode", "Silences routine chat output whenever Grand Navigator plans, updates, or clears routes. Explicit queries like /gn help or /gn silent still reply.", 200)
  y = y - ROW
  if GN.Hazards then
    page:Check(panel, "Avoid Enemy Towns", cx, y, function() return GN.Hazards.On() end, function(on) GN.Hazards.SetOn(on) end,
      "Avoid Enemy Towns", "Softly routes around opposing-faction hubs and guards (such as Sun Rock Retreat for Alliance) when passing through a zone. Routes starting or ending inside an enemy town still work.", 200)
    y = y - ROW
  end
  if GN.Menu then
    page:Check(panel, "Show Minimap Button", cx, y, function() return GN.Menu.MinimapOn() end, function(on) GN.Menu.SetMinimap(on) end, "Minimap Button",
      "Shows a Grand Navigator button on the minimap (and in FlareUI's minimap drawer). Left-click opens Options; right-click opens the Quick Menu; drag to move around the rim.", 200)
    y = y - ROW
  end
  page:Check(panel, "Dots At Route Ends On World Map", cx, y, function() return GN.Overlay.WorldEnds() end, function(on) GN.Overlay.SetWorldEnds(on) end, "Dots At Route Ends On The World Map",
    "Draws a dot at the start and the end of the route on the world map. Off by default: the route line is enough, and a dot beside the game's own pin can look like a second waypoint. The minimap keeps its dots.", 200)
  y = y - ROW
  y = y - 4
  page:Button(panel, "Route Info", cx, y, 112, function() GN.Cmd("info") end, "Route Info", "Opens a compact route snapshot (position, floor, mesh, local route window) ready to copy.")
  page:Button(panel, "Status", cx + 120, y, 112, function() GN.Cmd("status") end, "Status", "Prints what is loaded and what the engine is doing.")
  y = y - 28
  page:Button(panel, "Tests", cx, y, 112, function() GN.Cmd("test") end, "Tests", "Runs the unified fast in-game test suite (core regression + edge cases). /gn test all runs everything.")

  page:Check(panel, "Grand Minimap Button", cx, -522, function() return GN.ThemeKit.HubShown() end, function(on) GN.ThemeKit.SetHubShown(on) end,
    "Grand Minimap Button", function() return GN.ThemeKit.HubHelp() end, 200)
  page:Check(panel, "Match All Grand Addons", cx, -546, function() return GN.ThemeKit.Linked() end, function(on) GN.ThemeKit.SetLinked(on) end,
    "Match All Grand Addons", function() return GN.ThemeKit.LinkHelp() end, 200)
  UI.Label(panel, LocKey("Search Theme"), 284, -594, "GameFontNormal", 92)
  local themes = GN.SearchTheme
  page:List(panel, 380, -588, 160, function()
    local out = {}
    for i, name in ipairs(themes.Names()) do out[i] = { value = name, text = themes.Label(name) } end
    return out
  end, themes.Name, themes.Set, function() return themes.Label(themes.Name()) end,
    "Search Theme", "Colors and font of the search box (Ctrl+Space or /gn find).")

  page:Button(panel, "Create Themes", 546, -588, 98, function() GN.ThemeKit.OpenCreator(themes.Name()) end, "Create Themes", function() return GN.ThemeKit.CreateHelp() end)

  -- the bottom bar
  local rule = panel:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 16, -576)
  rule:SetSize(628, 1)
  rule:SetColorTexture(unpack(UI.RULE))
  page:Button(panel, "Reset All Routes", 16, -588, 130, function() GN.Reset() end, "Reset All Routes", "Stops the route in progress and clears every line this addon has drawn.")
  page:Button(panel, "Guard Defaults", 152, -588, 120, function() GN.SetGuard(true); GN.SetJobShare(GN.JOB_SHARE) end, "Frame Guard Defaults", "Turns the frame guard on and sets its share back to two fifths of a frame.")

  panel:SetScript("OnShow", GN.Guard("options", function() page.Refresh() end))
  page.Refresh()
  return panel
end

-- A change of language: the texts of the controls follow by themselves, the ones with a value in them are written again here.
GN.OnLocaleChange(function() if page then page.Refresh() end end)

-- Makes the page and gives it to the client's settings, under AddOns (again, when the client did not take it the first time). The controls are made when the page
-- is first shown. Returns true when the client took it (false on a client without the settings API; /gn options then says so).
function Options.Register()
  if registered then return true end
  if not CreateFrame then return false end
  if not panel then
    panel = CreateFrame("Frame")
    panel.name = Options.NAME
    panel:SetScript("OnShow", GN.Guard("options", function() Options.Build() end))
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
  GN.Print("options: this client has no settings page for add-ons; the same switches are on the right-click menu")
  return false
end

GN.On("PLAYER_LOGIN", function() Options.Register() end)
