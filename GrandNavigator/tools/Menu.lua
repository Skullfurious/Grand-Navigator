-- Grand Navigator menu: one right-click menu that holds every tool of the action bar, the route style, the line look, the trip switches and the
-- arrow's settings. Right-click the arrow (its settings come first) or the minimap. /gn menu opens it at the cursor.
--   Menu.Entries(context)   the menu as plain data (title / button / check / radio / divider / sub), so it can be tested without a client
--   Menu.Open(context)   shows it with the client's own menu (MenuUtil), or UIDropDownMenu on a client without that
-- The minimap's own right-click (the tracking menu) is closed when this one opens; the menu has a switch to leave the minimap alone.

local GN = GrandNavigator
local Menu = {}
GN.Menu = Menu

local function cmd(line) GN.Cmd(line) end

function Menu.MinimapOn() return GN.DB().opts.minimapMenu ~= false end
function Menu.SetMinimap(on) if on then GN.DB().opts.minimapMenu = nil else GN.DB().opts.minimapMenu = false end return Menu.MinimapOn() end

local function arrowItems()
  local A = GN.Arrow
  if not A then return {} end
  local sizes = {}
  for _, s in ipairs(A.SIZES) do
    sizes[#sizes + 1] = { kind = "radio", text = s[1], get = function() return A.GetSize() == s[2] end, set = function() A.SetSize(s[2]) end }
  end
  local shapes = {}
  for _, e in ipairs(A.SHAPES) do
    shapes[#shapes + 1] = { kind = "radio", text = e[2], get = function() return A.Shape() == e[1] end, set = function() A.SetShape(e[1]) end }
  end
  local partySizes = {}
  for _, e in ipairs(GN.Party and GN.Party.SCALES or {}) do
    partySizes[#partySizes + 1] = { kind = "radio", text = e[1]:sub(1, 1):upper() .. e[1]:sub(2) .. " party arrows", get = function() return GN.Party.Scale() == e[1] end, set = function() GN.Party.SetScale(e[1]) end }
  end
  return {
    { kind = "check", text = "Show the arrow", get = function() return A.On() end, set = function() A.SetOn(not A.On()) end },
    { kind = "check", text = "Show the distance under it", get = function() return A.LabelOn() end, set = function() A.SetLabel(not A.LabelOn()) end },
    { kind = "check", text = "Dim it while the way is behind you", get = function() return A.DimOn() end, set = function() A.SetDim(not A.DimOn()) end },
    { kind = "sub", text = "Shape", items = shapes },
    { kind = "sub", text = "Size", items = sizes },
    { kind = "check", text = "Arrows on the party portraits", get = function() return GN.Party and GN.Party.On() end, set = function() GN.Party.SetOn(not GN.Party.On()) end },
    { kind = "sub", text = "Size of the party arrows", items = partySizes },
    { kind = "check", text = "Show it now, to place it (drag with the left button)", get = function() return A.Unlocked() end, set = function() A.Unlock(not A.Unlocked()) end },
    { kind = "button", text = "Center it on the screen", fn = function() A.Center() end },
    { kind = "button", text = "Center it left-right (keep its height)", fn = function() A.Center(true) end },
    { kind = "button", text = "Put it back at the top", fn = function() A.Reset() end },
  }
end

-- The radar's part of the menu: whether it is shown, and the window that holds every other setting of it (the sliders, the switches, the buttons that cycle a choice).
local function radarItems()
  local R = GN.Radar
  if not R then return {} end
  return {
    { kind = "check", text = "Show the radar", get = function() return R.On() end, set = function() R.SetOn(not R.On()) end },
    { kind = "button", text = "Radar Settings...", fn = function() if GN.RadarPanel then GN.RadarPanel.Toggle() end end },
  }
end

local function toolItems()
  local S, O, T = GN.Search, GN.Overlay, GN.Transport
  local items = {
    { kind = "button", text = "Route info", fn = function() cmd("info") end },
    { kind = "button", text = "Status", fn = function() cmd("status") end },
    { kind = "button", text = "Test suite", fn = function() if GN.Suite then GN.Suite.Open() end end },
    { kind = "button", text = "Auto tests (the focused list)", fn = function() cmd("auto") end },
    { kind = "button", text = "Auto tests (everything)", fn = function() cmd("auto full") end },
    { kind = "divider" },
  }
  local styles = {}
  for _, name in ipairs(S.STYLE_ORDER) do
    styles[#styles + 1] = { kind = "radio", text = name:sub(1, 1):upper() .. name:sub(2), get = function() return S.StyleName() == name end, set = function() cmd("style " .. name) end }
  end
  items[#items + 1] = { kind = "sub", text = "Route style", items = styles }
  local looks = {}
  for _, name in ipairs(O.LOOKS) do
    looks[#looks + 1] = { kind = "radio", text = name:sub(1, 1):upper() .. name:sub(2), get = function() return O.Look() == name end, set = function() cmd("look " .. name) end }
  end
  items[#items + 1] = { kind = "sub", text = "Line look", items = looks }
  if T then
    local sw = {}
    for _, e in ipairs({ { "flight", "noflight", "No flights" }, { "zeppelin", "nozeppelin", "No zeppelins" }, { "boat", "noboat", "No boats" }, { "tram", "notram", "No tram" }, { "teleport", "noteleport", "No teleports" } }) do
      sw[#sw + 1] = { kind = "check", text = e[3], get = function() return T.Disabled(e[1]) and true or false end, set = function() cmd(e[2]) end }
    end
    items[#items + 1] = { kind = "sub", text = "Trip switches (test)", items = sw }
  end
  items[#items + 1] = { kind = "divider" }
  items[#items + 1] = { kind = "check", text = "Show the action bar", get = function() return GN.Bar and GN.Bar.frame and GN.Bar.frame:IsShown() or false end, set = function() if GN.Bar then GN.Bar.Show() end end }
  items[#items + 1] = { kind = "check", text = "Right-click on the minimap opens this menu", get = Menu.MinimapOn, set = function() Menu.SetMinimap(not Menu.MinimapOn()) end }
  items[#items + 1] = { kind = "button", text = "Reset all routes", fn = function() GN.Reset() end }
  return items
end

-- context "arrow": the arrow's settings first, flat, then the tools; anything else: the tools, with the arrow's settings in a submenu.
function Menu.Entries(context)
  local out = { { kind = "title", text = "Grand Navigator " .. tostring(GN.version or "") } }
  local tools = toolItems()
  if context == "arrow" then
    for _, e in ipairs(arrowItems()) do out[#out + 1] = e end
    for _, e in ipairs(radarItems()) do out[#out + 1] = e end
    out[#out + 1] = { kind = "divider" }
    for _, e in ipairs(tools) do out[#out + 1] = e end
  else
    for _, e in ipairs(tools) do out[#out + 1] = e end
    table.insert(out, 2, { kind = "sub", text = "Arrow", items = arrowItems() })
    for i, e in ipairs(radarItems()) do table.insert(out, 2 + i, e) end
  end
  return out
end

-- Keeps a check box or radio open after a click (the client's menu closes on any click otherwise) and re-reads its tick. A client without the response codes
-- keeps its own behaviour.
local function stayOpen(el)
  local mr = GN.Global("MenuResponse")
  if el and mr and mr.Refresh and el.SetResponse then pcall(el.SetResponse, el, mr.Refresh) end
  return el
end

-- Fills a native menu description (the object MenuUtil hands to a generator) from entries. Exposed so the tests can pass a recorder.
function Menu.Fill(root, items)
  for _, e in ipairs(items) do
    if e.kind == "title" then root:CreateTitle(e.text)
    elseif e.kind == "divider" then root:CreateDivider()
    elseif e.kind == "button" then root:CreateButton(e.text, e.fn)
    elseif e.kind == "check" then stayOpen(root:CreateCheckbox(e.text, e.get, e.set))
    elseif e.kind == "radio" then stayOpen(root:CreateRadio(e.text, e.get, e.set))
    elseif e.kind == "sub" then Menu.Fill(root:CreateButton(e.text), e.items) end
  end
end

-- The menu closes when the cursor has left it (and its submenus) for Menu.LEAVE seconds, after having been on it. Checked every 0.1 s while a menu of ours is open.
Menu.LEAVE = 0.3
local watcher
-- Whether the cursor is over a menu frame of the client's: the open menu, or a frame under the cursor that is a menu or hangs from one. The client makes every
-- menu and submenu a frame of its own with no parent (a submenu is only anchored to the entry that opened it), marks each with `isMenuProxy`, and `GetOpenMenu`
-- gives the first one only, so the submenus are found by that mark, not through the parent chain of the first menu.
function Menu.OverMenu(manager)
  local get = GN.Global("GetMouseFoci")
  local foci = get and get()
  if not foci then
    local one = GN.Global("GetMouseFocus")
    foci = one and { one() } or {}
  end
  local open = manager.GetOpenMenu and manager:GetOpenMenu()
  for _, f in ipairs(foci) do
    local depth = 0
    while type(f) == "table" and depth < 10 do
      if f == open or f.isMenuProxy or type(f.menuManager) == "table" then return true end
      f = f.GetParent and f:GetParent() or nil
      depth = depth + 1
    end
  end
  return open and open.IsMouseOver and open:IsMouseOver() or false
end
local function watch()
  if not (CreateFrame and Menu.Manager) then return end
  if not watcher then watcher = CreateFrame("Frame") end
  local armed, off = false, 0
  watcher:SetScript("OnUpdate", GN.Timed("menu watch", function(self, dt)
    local manager = Menu.Manager()
    if not (manager and manager:IsAnyMenuOpen()) then self:SetScript("OnUpdate", nil) return end
    if Menu.OverMenu(manager) then armed, off = true, 0
    elseif armed then
      off = off + dt
      if off >= Menu.LEAVE then
        self:SetScript("OnUpdate", nil)
        pcall(manager.CloseMenus, manager)
      end
    end
  end))
end
-- The client's menu manager, or nothing.
function Menu.Manager()
  local m = GN.Global("Menu")
  if type(m) == "table" and m.GetManager then
    local ok, manager = pcall(m.GetManager)
    if ok and type(manager) == "table" and manager.IsAnyMenuOpen and manager.CloseMenus then return manager end
  end
end

-- The older dropdown, for a client without MenuUtil.
local dropDown
local function legacyAdd(items, level)
  for _, e in ipairs(items) do
    local info = UIDropDownMenu_CreateInfo()
    info.text = e.text
    if e.kind == "title" then info.isTitle, info.notCheckable = true, true
    elseif e.kind == "divider" then info.text, info.disabled, info.notCheckable = " ", true, true
    elseif e.kind == "button" then info.notCheckable, info.func = true, e.fn
    elseif e.kind == "check" or e.kind == "radio" then
      info.checked, info.isNotRadio, info.keepShownOnClick = e.get, e.kind == "check", true
      info.func = function() e.set(); if UIDropDownMenu_Refresh then UIDropDownMenu_Refresh(dropDown) end end
    elseif e.kind == "sub" then info.hasArrow, info.notCheckable, info.menuList = true, true, e.items end
    UIDropDownMenu_AddButton(info, level)
  end
end

-- `owner` is accepted for old callers and ignored: the menu belongs to UIParent. A menu owned by the arrow was closed by the client the moment the arrow
-- hid itself, and the arrow hides whenever its aim is missing for a moment.
function Menu.Open(context)
  local items = Menu.Entries(context)
  if CloseDropDownMenus then pcall(CloseDropDownMenus) end
  local mu = GN.Global("MenuUtil")
  if mu and mu.CreateContextMenu then
    local ok, err = pcall(mu.CreateContextMenu, UIParent, function(_, root) Menu.Fill(root, items) end)
    if ok then watch() return true end
    GN.Fail("menu", err)
  end
  if UIDropDownMenu_Initialize and UIDropDownMenu_AddButton and UIDropDownMenu_CreateInfo and ToggleDropDownMenu and CreateFrame then
    if not dropDown then dropDown = CreateFrame("Frame", "GrandNavigatorMenu", UIParent, "UIDropDownMenuTemplate") end
    UIDropDownMenu_Initialize(dropDown, function(_, level, menuList) legacyAdd(menuList or items, level or 1) end, "MENU")
    ToggleDropDownMenu(1, nil, dropDown, "cursor", 0, 0)
    return true
  end
  GN.Print("menu: this client has no menu API; the same tools are /gn info, status, suite, auto, style, look, bar")
  return false
end

-- Right-click on the minimap. The client's own right-click (the tracking menu) has already run by the time this hook does, so it is closed first.
local hooked = false
local function hookMinimap()
  if hooked or type(Minimap) ~= "table" or not Minimap.HookScript then return end
  hooked = pcall(Minimap.HookScript, Minimap, "OnMouseUp", function(_, button)
    if button == "RightButton" and Menu.MinimapOn() and not (IsShiftKeyDown and IsShiftKeyDown() and IsControlKeyDown and IsControlKeyDown()) then Menu.Open("minimap", Minimap) end
  end)
end
GN.On("PLAYER_LOGIN", hookMinimap)
