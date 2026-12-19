-- Grand Navigator menu: one short right-click menu (the arrow and the radar on or off, the options page, the radar window, the reports, the tests). Right-click the
-- arrow or the minimap, or /gn menu, opens it at the cursor. The settings live on the options page (tools/Options.lua).
--   Menu.Entries()   the menu as plain data (title / button / check / divider / sub), so it can be tested without a client
--   Menu.Open()   shows it with the client's own menu (MenuUtil), or UIDropDownMenu on a client without that
-- The minimap's own right-click (the tracking menu) is closed when this one opens; the options page has a switch to leave the minimap alone.

local GN = GrandNavigator
local Menu = {}
GN.Menu = Menu

local function cmd(line) GN.Cmd(line) end

local minimapBtn
local function placeMinimapButton()
  if not (minimapBtn and Minimap) then return end
  local angle = tonumber(GN.DB().opts.minimapAngle) or 215
  local rad = math.rad(angle)
  local cos, sin = math.cos(rad), math.sin(rad)
  local w = (Minimap.GetWidth and Minimap:GetWidth() or 140) * 0.5 + 5
  local h = (Minimap.GetHeight and Minimap:GetHeight() or 140) * 0.5 + 5
  local shapeFn = GN.Global("GetMinimapShape")
  local shape = shapeFn and shapeFn() or "ROUND"
  local x, y
  if shape == "SQUARE" then
    local qx = math.max(-w, math.min(w, cos * w * 1.414))
    local qy = math.max(-h, math.min(h, sin * h * 1.414))
    x, y = qx, qy
  else
    x, y = cos * w, sin * h
  end
  minimapBtn:ClearAllPoints()
  minimapBtn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

function Menu.MinimapOn() return GN.DB().opts.minimapMenu ~= false end
function Menu.SetMinimap(on)
  if on then GN.DB().opts.minimapMenu = nil else GN.DB().opts.minimapMenu = false end
  if minimapBtn then minimapBtn:SetShown(Menu.MinimapOn()) end
  return Menu.MinimapOn()
end
function Menu.Button() return minimapBtn end

-- The menu holds what is wanted at a glance: the arrow on or off, unlocking the arrow, silent mode, Options, diagnostics and reset.
-- Everything else is on the options page (/gn). Open via the minimap button (right-click), arrow (right-click), or /gn menu.
function Menu.Entries()
  local A = GN.Arrow
  local out = { { kind = "title", text = "Grand Navigator " .. tostring(GN.version or "") } }
  if A then out[#out + 1] = { kind = "check", text = "Show the arrow", get = function() return A.On() end, set = function() A.SetOn(not A.On()) end } end
  -- ticked while the arrow can be dragged: unticking it locks the arrow where it is (the arrow's own hint points here)
  if A then out[#out + 1] = { kind = "check", text = "Move the arrow (untick to lock)", get = function() return A.Unlocked() end, set = function() A.Unlock(not A.Unlocked()) end } end
  out[#out + 1] = { kind = "check", text = "Silent mode", get = function() return GN.SilentOn() end, set = function() GN.SetSilent(not GN.SilentOn()) end }
  out[#out + 1] = { kind = "button", text = "Options...", fn = function() if GN.Options then GN.Options.Open() end end }
  out[#out + 1] = { kind = "divider" }
  out[#out + 1] = { kind = "button", text = "Route info", fn = function() cmd("info") end }
  out[#out + 1] = { kind = "button", text = "Status", fn = function() cmd("status") end }
  out[#out + 1] = { kind = "button", text = "Tests", fn = function() cmd("test") end }
  out[#out + 1] = { kind = "divider" }
  out[#out + 1] = { kind = "button", text = "Reset all routes", fn = function() GN.Reset() end }
  return out
end

-- Keeps a check box open after a click (the client's menu closes on any click otherwise) and re-reads its tick. A client without the response codes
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
    elseif e.kind == "check" then
      info.checked, info.isNotRadio, info.keepShownOnClick = e.get, true, true
      info.func = function() e.set(); if UIDropDownMenu_Refresh then UIDropDownMenu_Refresh(dropDown) end end
    elseif e.kind == "sub" then info.hasArrow, info.notCheckable, info.menuList = true, true, e.items end
    UIDropDownMenu_AddButton(info, level)
  end
end

-- `owner` is accepted for old callers and ignored: the menu belongs to UIParent. A menu owned by the arrow was closed by the client the moment the arrow
-- hid itself, and the arrow hides whenever its aim is missing for a moment.
function Menu.Open()
  local items = Menu.Entries()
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
  GN.Print("menu: this client has no menu API; the same tools are /gn info, status, test, style, look, bar")
  return false
end

-- Standard minimap button: Left-click opens Options, Right-click opens the quick Menu, Drag moves around the rim.
-- Works on Blizzard's minimap AND is automatically picked up by FlareUI's Minimap Button Bag / Sundial Drawer.
local function buildMinimapButton()
  if minimapBtn or not (CreateFrame and Minimap) then return end
  local b = CreateFrame("Button", "GrandNavigatorMinimapButton", Minimap)
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local overlay = b:CreateTexture(nil, "OVERLAY")
  overlay:SetSize(53, 53)
  overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  overlay:SetPoint("TOPLEFT")
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(20, 20)
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetPoint("CENTER")
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetSize(18, 18)
  icon:SetTexture("Interface\\AddOns\\GrandNavigator\\media\\icon")
  icon:SetPoint("CENTER")
  b.icon = icon
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnClick", GN.Guard("minimap btn", function(_, button)
    if button == "RightButton" then Menu.Open() else if GN.Options then GN.Options.Open() end end
  end))
  b:SetScript("OnDragStart", GN.Guard("minimap drag", function(self)
    self:SetScript("OnUpdate", function()
      local getC = GN.Global("GetCursorPosition")
      if not (getC and Minimap.GetCenter) then return end
      local cx, cy = getC()
      local scale = Minimap.GetEffectiveScale and Minimap:GetEffectiveScale() or 1
      local mx, my = Minimap:GetCenter()
      if not (mx and my and cx and cy and scale > 0) then return end
      local dx, dy = cx / scale - mx, cy / scale - my
      local atan2 = math.atan2 or function(y, x) return math.atan(y / x) + ((x < 0) and (y >= 0 and math.pi or -math.pi) or 0) end
      GN.DB().opts.minimapAngle = math.floor(math.deg(atan2(dy, dx)) + 0.5)
      placeMinimapButton()
    end)
  end))
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnEnter", GN.Guard("minimap tip", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Grand Navigator", 1, 1, 1)
    GameTooltip:AddLine("Left-click: Open Options", 0.85, 0.85, 0.85)
    GameTooltip:AddLine("Right-click: Quick Menu", 0.85, 0.85, 0.85)
    GameTooltip:AddLine("Drag: Move around minimap", 0.65, 0.65, 0.65)
    GameTooltip:Show()
  end))
  b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  minimapBtn = b
  placeMinimapButton()
  b:SetShown(Menu.MinimapOn())
end
GN.On("PLAYER_LOGIN", buildMinimapButton)
