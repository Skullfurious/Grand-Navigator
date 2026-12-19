-- Grand Navigator on-screen beacon: draws the active quest objective or tracked node marker on screen (1.60.2-safe hybrid).
--   1. Syncs the active target to Blizzard's native open-world UserWaypoint (when Beacon.PinOn() is true and the player has not placed a
--      separate manual pin) so the client engine itself renders a true 3D world-projected pin without touching C_Navigation or SuperTrackedFrame.
--   2. Draws a custom radial HUD beacon (icon, title, distance, elevation indicator) orbiting around screen center using GetPlayerFacing and
--      world coordinates — completely independent of C_Navigation.GetFrame / SuperTrackedFrame.
--   /gn beacon [on|off|pin on|off|hud on|off|radius N|alpha N]

local GN = GrandNavigator
local Nav, Arrow = GN.Nav, GN.Arrow
local sqrt, sin, cos, abs, min, max, floor = math.sqrt, math.sin, math.cos, math.abs, math.min, math.max, math.floor
local format = string.format

local Beacon = {}
GN.Beacon = Beacon

Beacon.RADIUS_DEFAULT = 180   -- horizontal ring radius in pixels (vertical uses 0.65x for widescreen comfort)
Beacon.RADIUS_MIN, Beacon.RADIUS_MAX = 80, 380
Beacon.ALPHA_DEFAULT = 0.92
Beacon.HIDE_DIST = 6          -- yards within which the HUD beacon fades out so it never crowds your character
Beacon.ASPECT = 0.65
Beacon.DIM_ALPHA = 0.45       -- brightness multiplier when target is behind the player (> 100 deg)
Beacon.EASE = 14              -- smoothing factor for screen position updates

Beacon.ICONS = {
  turnin = "Interface\\GossipFrame\\ActiveQuestIcon",
  quest  = "Interface\\GossipFrame\\AvailableQuestIcon",
  corpse = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull",
  pin    = "Interface\\Minimap\\Tracking\\None",
  node   = "Interface\\Minimap\\Tracking\\None",
}

local function clamp(v, lo, hi) return max(lo, min(hi, v)) end

-- Settings (defaults are not saved) -----------------------------------------------------------------------------------------------
function Beacon.On() return GN.DB().opts.beacon ~= false end
function Beacon.SetOn(on)
  if on == false then GN.DB().opts.beacon = false else GN.DB().opts.beacon = nil end
  if not Beacon.On() then Beacon.ClearPin() end
  return Beacon.On()
end

function Beacon.PinOn() return GN.DB().opts.beaconPin ~= false end
function Beacon.SetPin(on)
  if on == false then GN.DB().opts.beaconPin = false; Beacon.ClearPin() else GN.DB().opts.beaconPin = nil end
  return Beacon.PinOn()
end

function Beacon.HudOn() return GN.DB().opts.beaconHud ~= false end
function Beacon.SetHud(on)
  if on == false then GN.DB().opts.beaconHud = false else GN.DB().opts.beaconHud = nil end
  return Beacon.HudOn()
end

function Beacon.Radius()
  local v = tonumber(GN.DB().opts.beaconRadius)
  if v and GN.Finite(v) then return clamp(floor(v + 0.5), Beacon.RADIUS_MIN, Beacon.RADIUS_MAX) end
  return Beacon.RADIUS_DEFAULT
end
function Beacon.SetRadius(v)
  v = tonumber(v)
  if not (v and GN.Finite(v)) then return false, "not a number" end
  v = clamp(floor(v + 0.5), Beacon.RADIUS_MIN, Beacon.RADIUS_MAX)
  GN.DB().opts.beaconRadius = v ~= Beacon.RADIUS_DEFAULT and v or nil
  return true, v
end

function Beacon.Alpha()
  local v = tonumber(GN.DB().opts.beaconAlpha)
  if v and GN.Finite(v) then return clamp(v, 0.1, 1) end
  return Beacon.ALPHA_DEFAULT
end
function Beacon.SetAlpha(v)
  v = tonumber(v)
  if not (v and GN.Finite(v)) then return false, "not a number" end
  v = clamp(floor(v * 100 + 0.5) / 100, 0.1, 1)
  GN.DB().opts.beaconAlpha = abs(v - Beacon.ALPHA_DEFAULT) > 0.005 and v or nil
  return true, v
end

-- Active target resolution --------------------------------------------------------------------------------------------------------
local function activeTarget()
  local d = Nav and Nav.dest
  if d and type(d.map) == "number" and GN.GoodXY(d.x, d.y) then
    local kind = "node"
    if d.src == "corpse" then
      kind = "corpse"
    elseif d.src == "quest" then
      local title = type(d.title) == "string" and d.title or ""
      kind = title:find("(turn in)", 1, true) and "turnin" or "quest"
    elseif d.src == "pin" or Nav.fromPin then
      kind = "pin"
    end
    local z = d.z
    local route = GN.lastRoute
    if not z and route and route.ok and route.map == d.map and type(route.points) == "table" and #route.points >= 1 then
      local last = route.points[#route.points]
      if last and GN.Finite(last.z) then z = last.z end
    end
    return {
      map = d.map, x = d.x, y = d.y, z = z,
      src = d.src or "go", fromPin = Nav.fromPin,
      kind = kind, title = d.title, questID = d.questID,
    }
  end
  return nil
end
Beacon.Target = activeTarget

-- Native 3D UserWaypoint sync (1.60.2-safe: never calls C_Navigation or reads SuperTrackedFrame) ----------------------------------
local ownPin = nil     -- { uiMap, u, v, map, x, y, at }
local ownPinAt = 0

local function worldToUiPoint(worldMap, wx, wy, hintMap)
  if not (C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return nil end
  local pt = CreateVector2D(wx, wy)
  local function tryMap(m)
    local ok, ui, pos = pcall(C_Map.GetMapPosFromWorldPos, worldMap, pt, m)
    if not (ok and type(ui) == "number" and pos and pos.GetXY) then return nil end
    local u, v = pos:GetXY()
    if not (GN.Finite(u) and GN.Finite(v)) or u < 0 or u > 1 or v < 0 or v > 1 then return nil end
    local okC, can = pcall(C_Map.CanSetUserWaypointOnMap, ui)
    if okC and can then return ui, u, v end
    if not m and C_Map.GetMapInfoAtPosition then
      local okI, child = pcall(C_Map.GetMapInfoAtPosition, ui, u, v)
      if okI and child and child.mapID and child.mapID ~= ui then
        return tryMap(child.mapID)
      end
    end
  end
  if hintMap then
    local ui, u, v = tryMap(hintMap)
    if ui then return ui, u, v end
  end
  return tryMap(nil)
end

-- Returns true if the current client UserWaypoint matches the pin Beacon placed (so Nav.lua ignores our own USER_WAYPOINT_UPDATED).
function Beacon.IsOwnPin()
  if not ownPin then return false end
  local now = GetTime and GetTime() or 0
  if now - ownPinAt < 0.35 then return true end
  if not (C_Map and C_Map.GetUserWaypoint) then return false end
  local ok, wp = pcall(C_Map.GetUserWaypoint)
  if not (ok and wp and wp.position) then return false end
  return wp.uiMapID == ownPin.uiMap and abs(wp.position.x - ownPin.u) < 0.002 and abs(wp.position.y - ownPin.v) < 0.002
end

function Beacon.ClearPin()
  if not ownPin then return end
  local wasOwn = Beacon.IsOwnPin()
  ownPin = nil
  if wasOwn and C_Map and C_Map.ClearUserWaypoint and not (GN.Restricted and GN.Restricted()) then
    ownPinAt = GetTime and GetTime() or 0
    pcall(C_Map.ClearUserWaypoint)
  end
end

local function syncNativePin(target)
  if not (Beacon.On() and Beacon.PinOn()) then return Beacon.ClearPin() end
  if GN.Restricted and GN.Restricted() then return end
  if not target or target.src == "pin" or target.fromPin then
    -- Player manually placed a map pin (or no destination): release ownership without clearing a manual pin.
    if not target then Beacon.ClearPin() else ownPin = nil end
    return
  end
  if not (C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates) then return end
  if ownPin and ownPin.map == target.map and abs(ownPin.x - target.x) < 1 and abs(ownPin.y - target.y) < 1 then
    return
  end
  -- If the player already has an unrelated manual pin set, do not clobber it.
  if C_Map.HasUserWaypoint then
    local okH, has = pcall(C_Map.HasUserWaypoint)
    if okH and has and not Beacon.IsOwnPin() then return end
  end
  local hint
  if C_Map.GetBestMapForUnit then
    local okB, bm = pcall(C_Map.GetBestMapForUnit, "player")
    if okB and type(bm) == "number" then hint = bm end
  end
  local ui, u, v = worldToUiPoint(target.map, target.x, target.y, hint)
  if not ui then return end
  ownPin = { uiMap = ui, u = u, v = v, map = target.map, x = target.x, y = target.y }
  ownPinAt = GetTime and GetTime() or 0
  pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(ui, u, v))
  if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
    pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
  end
end

-- Pure calculation for the radial HUD marker (unit-testable offline) --------------------------------------------------------------
-- Returns { sx, sy, rel, dist, alpha, kind, title, elev } or nil, reason.
function Beacon.Compute(target, route, map, px, py, facing, playerZ)
  if not target or type(target.map) ~= "number" or not GN.GoodXY(target.x, target.y) then return nil, "goal" end
  if map ~= target.map then return nil, map == nil and "position" or "map" end
  if not GN.Finite(facing) then return nil, "facing" end
  if not GN.GoodXY(px, py) then return nil, "position" end
  local straight = sqrt((target.x - px) ^ 2 + (target.y - py) ^ 2)
  if straight < Beacon.HIDE_DIST then return nil, "arrived" end
  local rel = Arrow and Arrow.Angle and Arrow.Angle(px, py, facing, target.x, target.y)
  if not rel then return nil, "angle" end
  local rx = Beacon.Radius()
  local ry = rx * Beacon.ASPECT
  -- rel is positive counter-clockwise (left of facing): screen X is -sin(rel), screen Y is cos(rel)
  local sx = -sin(rel) * rx
  local sy = cos(rel) * ry
  local behind = abs(rel) > (Arrow and Arrow.BEHIND or 1.745)
  local dist = straight
  if route and route.ok and route.map == target.map and type(route.length) == "number" and GN.Finite(route.length) then
    dist = route.length
  end
  local elev = 0
  if playerZ and target.z and GN.Finite(playerZ) and GN.Finite(target.z) then
    local dz = target.z - playerZ
    if dz >= 4 then elev = 1 elseif dz <= -4 then elev = -1 end
  end
  return {
    sx = sx, sy = sy, rel = rel, dist = dist, straight = straight,
    behind = behind, alpha = Beacon.Alpha() * (behind and Beacon.DIM_ALPHA or 1),
    kind = target.kind or "node", title = target.title, elev = elev,
  }
end

-- HUD Frame -----------------------------------------------------------------------------------------------------------------------
local frame, driver
local curX, curY, curA
local syncAcc = 0

local function formatDist(d, elev)
  local s = d >= 1000 and format("%.1fk yd", d / 1000) or format("%d yd", floor(d + 0.5))
  if elev > 0 then return s .. " ^" elseif elev < 0 then return s .. " v" end
  return s
end

local function ensureFrame()
  if frame or not CreateFrame then return frame end
  local f = CreateFrame("Frame", "GrandNavigatorBeacon", UIParent)
  f:SetSize(44, 44)
  f:SetFrameStrata("MEDIUM")
  f:SetFrameLevel(40)
  f:EnableMouse(false)

  -- Subtle dark backing disc so icon and text pop over any terrain
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(30, 30)
  bg:SetPoint("CENTER")
  bg:SetColorTexture(0.05, 0.06, 0.08, 0.72)
  bg:SetRotation(math.pi / 4)
  f.bg = bg

  local rim = f:CreateTexture(nil, "BORDER")
  rim:SetSize(34, 34)
  rim:SetPoint("CENTER")
  rim:SetColorTexture(1, 0.82, 0.15, 0.85)
  rim:SetRotation(math.pi / 4)
  f.rim = rim

  -- Inner rotated diamond for generic waypoints/nodes
  local dia = f:CreateTexture(nil, "ARTWORK")
  dia:SetSize(14, 14)
  dia:SetPoint("CENTER")
  dia:SetColorTexture(1, 0.85, 0.2, 1)
  dia:SetRotation(math.pi / 4)
  f.dia = dia

  -- Icon texture for quests / corpse
  local ic = f:CreateTexture(nil, "OVERLAY")
  ic:SetSize(22, 22)
  ic:SetPoint("CENTER")
  f.icon = ic

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  title:SetPoint("BOTTOM", f, "TOP", 0, 5)
  title:SetShadowOffset(1, -1)
  f.title = title

  local dist = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  dist:SetPoint("TOP", f, "BOTTOM", 0, -4)
  dist:SetShadowOffset(1, -1)
  f.dist = dist

  f:Hide()
  frame = f
  return f
end

local lastKind, lastTitle, lastDistText
local function paint(res, dt)
  local f = ensureFrame()
  if not f then return end
  if not curX then
    curX, curY, curA = res.sx, res.sy, res.alpha
  else
    local k = min(1, max(0, (dt or 0.03) * Beacon.EASE))
    curX = curX + (res.sx - curX) * k
    curY = curY + (res.sy - curY) * k
    curA = curA + (res.alpha - curA) * k
  end
  f:ClearAllPoints()
  f:SetPoint("CENTER", UIParent, "CENTER", curX, curY)
  f:SetAlpha(curA)

  if res.kind ~= lastKind then
    lastKind = res.kind
    if res.kind == "turnin" or res.kind == "quest" or res.kind == "corpse" then
      f.icon:SetTexture(Beacon.ICONS[res.kind])
      f.icon:Show()
      f.dia:Hide()
      if res.kind == "corpse" then f.rim:SetColorTexture(1, 0.3, 0.3, 0.9)
      else f.rim:SetColorTexture(1, 0.82, 0.15, 0.9) end
    else
      f.icon:Hide()
      f.dia:Show()
      if res.kind == "pin" then
        f.rim:SetColorTexture(0.35, 0.8, 1, 0.9)
        f.dia:SetColorTexture(0.55, 0.9, 1, 1)
      else
        f.rim:SetColorTexture(1, 0.82, 0.15, 0.9)
        f.dia:SetColorTexture(1, 0.9, 0.35, 1)
      end
    end
  end

  local t = type(res.title) == "string" and res.title ~= "" and res.title or (res.kind == "corpse" and "Corpse" or "Waypoint")
  if #t > 28 then t = t:sub(1, 27) .. "..." end
  if t ~= lastTitle then
    lastTitle = t
    f.title:SetText(t)
    if res.kind == "corpse" then f.title:SetTextColor(1, 0.45, 0.45, 1)
    elseif res.kind == "pin" then f.title:SetTextColor(0.55, 0.88, 1, 1)
    else f.title:SetTextColor(1, 0.85, 0.25, 1) end
  end

  local ds = formatDist(res.dist, res.elev)
  if ds ~= lastDistText then
    lastDistText = ds
    f.dist:SetText(ds)
  end
  if not f:IsShown() then f:Show() end
end

local function hideFrame()
  curX, curY, curA = nil, nil, nil
  if frame and frame:IsShown() then frame:Hide() end
end

local function tick(dt)
  local target = activeTarget()
  syncAcc = syncAcc + (dt or 0)
  if syncAcc >= 0.4 then
    syncAcc = 0
    syncNativePin(target)
  end
  if not (Beacon.On() and Beacon.HudOn()) or not target then return hideFrame() end
  if (GN.Restricted and GN.Restricted()) or (Nav and Nav.IsCarried and Nav.IsCarried()) then return hideFrame() end
  local map, px, py = GN.PlayerWorld()
  local facing = GetPlayerFacing and GetPlayerFacing()
  if issecretvalue and issecretvalue(facing) then facing = nil end
  local pz = GN.Floor and GN.Floor.state and GN.Floor.state.known and GN.Floor.state.z or nil
  local res = Beacon.Compute(target, GN.lastRoute, map, px, py, facing, pz)
  if not res then return hideFrame() end
  paint(res, dt)
end

if CreateFrame then
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("on-screen beacon", function(_, dt) tick(dt) end))
end
