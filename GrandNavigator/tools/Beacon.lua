-- Grand Navigator on-screen beacon: a chevron on a ring around the middle of the screen that points along the route, with the yards left under it.
-- Outdoors it aims along the drawn line (Beacon.Aim), indoors where the arrow aims, and straight at the goal while there is no route.
--   /gn beacon [on|off|hud on|off|radius N|alpha N]

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local Nav, Arrow = GN.Nav, GN.Arrow
local sqrt, sin, cos, abs, min, max, floor = math.sqrt, math.sin, math.cos, math.abs, math.min, math.max, math.floor
local format = string.format
local rad = math.rad

local Beacon = {}
GN.Beacon = Beacon

Beacon.RADIUS_DEFAULT = 180   -- horizontal ring radius in pixels (vertical uses 0.65x for widescreen comfort)
Beacon.RADIUS_MIN, Beacon.RADIUS_MAX = 80, 380
Beacon.ALPHA_DEFAULT = 0.92
Beacon.HIDE_DIST = 6          -- yards within which the HUD beacon fades out so it never crowds your character
Beacon.ASPECT = 0.65
Beacon.DIM_ALPHA = 0.45       -- brightness multiplier when target is behind the player (> 100 deg)
Beacon.EASE = 14              -- smoothing factor for brightness updates
Beacon.AHEADS = { 38, 30, 22, 16, 11, 8 } -- yards along the drawn line to try aiming at, farthest first
Beacon.SLACK = 4              -- yards the line may bow away from the straight path to an aim point before a nearer one is tried
Beacon.AIM_TAU = 0.35         -- seconds the aim point takes to follow the line outdoors (higher is calmer); turning yourself is not delayed
Beacon.CALM_IN = rad(5)       -- an aim this close to straight ahead shows as straight ahead
Beacon.CALM_OUT = rad(25)     -- from this far off the aim shows as it is; in between, the chevron eases out from the middle
Beacon.CALM_NEAR = 7          -- yards to the aim point at or under which nothing is calmed (corners, doors, stairs)
Beacon.CALM_FAR = 14          -- yards to the aim point from which the calming has its full width

Beacon.SIZE = 44              -- chevron size in pixels
Beacon.SHAPE = "chevron"      -- the sprite sheet in media/ (see Arrow.SheetPath)

local function clamp(v, lo, hi) return max(lo, min(hi, v)) end

-- Settings (defaults are not saved) -----------------------------------------------------------------------------------------------
function Beacon.On() return GN.DB().opts.beacon ~= false end
function Beacon.SetOn(on)
  if on == false then GN.DB().opts.beacon = false else GN.DB().opts.beacon = nil end
  return Beacon.On()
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
  if not (v and GN.Finite(v)) then return false, LocKey("not a number") end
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
  if not (v and GN.Finite(v)) then return false, LocKey("not a number") end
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

-- Pure calculation for the radial HUD marker (unit-testable offline) --------------------------------------------------------------
-- The screen offset from the middle for an aim `rel` radians from straight ahead (positive to the left). Returns sx, sy.
function Beacon.Place(rel)
  local rx = Beacon.Radius()
  return -sin(rel) * rx, cos(rel) * rx * Beacon.ASPECT
end

-- Whether the drawn line stays within Beacon.SLACK yards of the straight path from (px, py) to (tx, ty), the point `ahead` yards along it.
local function straightTo(points, ahead, px, py, tx, ty)
  local dx, dy = tx - px, ty - py
  local len2 = dx * dx + dy * dy
  local walked = 0
  for i = 2, #points - 1 do
    local a, b = points[i - 1], points[i]
    walked = walked + sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    if walked >= ahead then break end
    local u = len2 > 0 and clamp(((b.x - px) * dx + (b.y - py) * dy) / len2, 0, 1) or 0
    if (b.x - px - u * dx) ^ 2 + (b.y - py - u * dy) ^ 2 > Beacon.SLACK ^ 2 then return false end
  end
  return true
end

-- The point of the drawn line to aim at from (px, py): far ahead on a straight stretch, which keeps the chevron calm, and near in bends so it does not
-- cut a corner. Returns x, y, or nil when there is no line.
function Beacon.Aim(points, px, py)
  for _, ahead in ipairs(Beacon.AHEADS) do
    local tx, ty = Arrow.Aim(points, ahead)
    if not tx then return nil end
    if straightTo(points, ahead, px, py, tx, ty) then return tx, ty end
  end
  return Arrow.Aim(points, Arrow.AHEAD_STAIR)
end

-- Calms the chevron while the aim is only slightly off, so steps and small turns do not wobble it. The shown angle grows smoothly from straight ahead
-- into the true angle, with no point where it jumps. The closer the aim point (bends, indoors), the less is calmed. Takes the aim angle and the yards
-- to the aim point; returns the angle to show.
function Beacon.Steady(rel, aimDist)
  local width = clamp((aimDist - Beacon.CALM_NEAR) / (Beacon.CALM_FAR - Beacon.CALM_NEAR), 0, 1)
  if width <= 0 then return rel end
  local t = clamp((abs(rel) - Beacon.CALM_IN * width) / ((Beacon.CALM_OUT - Beacon.CALM_IN) * width), 0, 1)
  return rel * t * t * (3 - 2 * t)
end

-- Returns { sx, sy, rel, tx, ty, dist, alpha, behind, mode = "route" | "straight" } or nil and a reason.
function Beacon.Compute(target, route, map, px, py, facing)
  local aim, why = Arrow.Compute(target, route, map, px, py, facing)
  if not aim then return nil, why end
  if sqrt((target.x - px) ^ 2 + (target.y - py) ^ 2) < Beacon.HIDE_DIST then return nil, "arrived" end
  -- outdoors, follow the line the player sees; indoors the arrow's aim stays, which stops at each doorway
  if aim.mode == "route" and not (GN.Env and GN.Env.indoors and GN.Env.indoors()) then
    local tx, ty = Beacon.Aim(route.points, px, py)
    local rel = tx and Arrow.Angle(px, py, facing, tx, ty)
    if rel then aim.tx, aim.ty, aim.rel = tx, ty, rel end
  end
  local sx, sy = Beacon.Place(aim.rel)
  local behind = abs(aim.rel) > Arrow.BEHIND
  return {
    sx = sx, sy = sy, rel = aim.rel, tx = aim.tx, ty = aim.ty, dist = aim.dist, mode = aim.mode,
    behind = behind, alpha = Beacon.Alpha() * (behind and Beacon.DIM_ALPHA or 1),
  }
end

-- HUD Frame -----------------------------------------------------------------------------------------------------------------------
local frame, driver
local curRel, curA, curIdx
local aimX, aimY -- the smoothed aim point

local function formatDist(d)
  return d >= 1000 and format(L["%.1fk yd"], d / 1000) or format(L["%d yd"], floor(d + 0.5))
end

-- Builds the chevron and its distance line on first use. Returns the frame, or nil outside the game.
local function ensureFrame()
  if frame or not CreateFrame then return frame end
  local f = CreateFrame("Frame", "GrandNavigatorBeacon", UIParent)
  f:SetSize(Beacon.SIZE, Beacon.SIZE)
  f:SetFrameStrata("MEDIUM")
  f:SetFrameLevel(40)
  f:EnableMouse(false)

  local tex = f:CreateTexture(nil, "ARTWORK")
  tex:SetAllPoints()
  tex:SetTexture(Arrow.SheetPath(Beacon.SHAPE))
  f.tex = tex

  local dist = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  dist:SetPoint("TOP", f, "BOTTOM", 0, -2)
  dist:SetShadowOffset(1, -1)
  f.dist = dist

  f:Hide()
  frame = f
  return f
end

-- Moves, turns and tints the chevron for a Compute result, easing from where it was.
local lastDistText
local function paint(res, dt)
  local f = ensureFrame()
  if not f then return end
  if not curRel then
    curRel, curA = res.rel, res.alpha
  else
    curRel = Arrow.Ease(curRel, res.rel, dt or 0.03)
    curA = curA + (res.alpha - curA) * min(1, max(0, (dt or 0.03) * Beacon.EASE))
  end
  f:ClearAllPoints()
  f:SetPoint("CENTER", UIParent, "CENTER", Beacon.Place(curRel))
  f:SetAlpha(curA)

  local idx = Arrow.FrameHyst(curRel, curIdx)
  if idx ~= curIdx then curIdx = idx; f.tex:SetTexCoord(Arrow.TexCoords(idx)) end
  f.tex:SetVertexColor(Arrow.Color(res.mode == "route" and "route" or "direct"))

  local ds = formatDist(res.dist)
  if ds ~= lastDistText then
    lastDistText = ds
    f.dist:SetText(ds)
  end
  if not f:IsShown() then f:Show() end
end

local function hideFrame()
  curRel, curA = nil, nil
  aimX, aimY = nil, nil
  if frame and frame:IsShown() then frame:Hide() end
end

local function tick(dt)
  local target = activeTarget()
  if not (Beacon.On() and Beacon.HudOn()) or not target then return hideFrame() end
  if (GN.Restricted and GN.Restricted()) or (Nav and Nav.IsCarried and Nav.IsCarried()) then return hideFrame() end
  local map, px, py = GN.PlayerWorld()
  local facing = GN.Facing()
  local res = Beacon.Compute(target, GN.lastRoute, map, px, py, facing)
  if not res then return hideFrame() end
  -- smooth the aim point (a new route or a change of lookahead slides over), then take the bearing from the live facing
  local tau = (GN.Env and GN.Env.indoors and GN.Env.indoors()) and Arrow.AIM_TAU_INDOOR or Beacon.AIM_TAU
  aimX, aimY = Arrow.FilterAim(aimX, aimY, res.tx, res.ty, dt, tau)
  local rel = Arrow.Angle(px, py, facing, aimX, aimY) or res.rel
  res.rel = Beacon.Steady(rel, sqrt((res.tx - px) ^ 2 + (res.ty - py) ^ 2))
  paint(res, dt)
end

if CreateFrame then
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("on-screen beacon", function(_, dt) tick(dt) end))
end
