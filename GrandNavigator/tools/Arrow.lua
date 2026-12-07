-- Grand Navigator arrow: a direction arrow on the screen that turns with you toward the next stretch of the route.
--   /gn arrow [on | off | unlock | lock | reset]
-- It aims at the point 15 yards along the drawn line (the line starts where you stand), so it turns into a bend before you reach it. While no line
-- exists yet (a search is running or has failed) it points straight at the goal in orange, as Shortest Path Forever does; a goal on another map or a ride
-- in progress hides it. A gap of up to 3 s in the player's position or facing (a map border, a zone change) does not hide a shown arrow; /gn info says
-- why it is hidden. When the aim is behind you the arrow dims. The picture is Blizzard's own minimap arrow, rotated; the maths below is plain and tested.
-- The idea follows the arrows of Shortest Path Forever and Polestar; the code is written for this add-on.

local GN = GrandNavigator
local Nav, Goals = GN.Nav, GN.Goals
local sqrt, pi, abs, min, max, floor = math.sqrt, math.pi, math.abs, math.min, math.max, math.floor
local atan2 = math.atan2 or function(y, x) return math.atan(y / x) + ((x < 0) and (y >= 0 and pi or -pi) or 0) end

local Arrow = {}
GN.Arrow = Arrow

Arrow.AHEAD = 15                 -- yards along the drawn line that the arrow aims at
Arrow.BEHIND = math.rad(100)     -- an aim further than this from straight ahead dims the arrow
Arrow.SIZE = 44
Arrow.EASE = 12                  -- how fast the arrow turns to a new bearing (the share of the remaining turn taken each second, capped at 1 a frame)
Arrow.TEXTURE = "Interface\\Minimap\\MinimapArrow"

-- The angle from straight ahead (positive to the left, as the game turns), in (-pi, pi], and the yards, from (px, py) facing `facing` to (tx, ty).
-- The world's x runs north and y west; a facing of 0 is north and grows to the left. nil for anything that is not a finite number.
function Arrow.Angle(px, py, facing, tx, ty)
  local given = { px, py, facing, tx, ty }
  for i = 1, 5 do if type(given[i]) ~= "number" or not GN.Finite(given[i]) then return nil end end -- a loop to 5: ipairs would stop at a nil
  local dx, dy = tx - px, ty - py
  local dist = sqrt(dx * dx + dy * dy)
  if dist < 0.01 then return 0, 0 end
  local rel = (atan2(dy, dx) - facing + pi) % (2 * pi) - pi
  if rel <= -pi then rel = pi end
  return rel, dist
end

-- The point `ahead` yards along a drawn line (its first point is the player), or the last point when the line is shorter. nil for no line.
function Arrow.Aim(points, ahead)
  if type(points) ~= "table" or #points < 2 then return nil end
  local walked = 0
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if type(a) ~= "table" or type(b) ~= "table" or not GN.Finite(a.x) or not GN.Finite(a.y) or not GN.Finite(b.x) or not GN.Finite(b.y) then return nil end
    local len = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    if walked + len >= ahead and len > 0 then
      local u = (ahead - walked) / len
      return a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u
    end
    walked = walked + len
  end
  local last = points[#points]
  return last.x, last.y
end

-- Turns `cur` toward `want` (both angles) by a share of the way that grows with dt, taking the short way round.
function Arrow.Ease(cur, want, dt)
  if not GN.Finite(want) then return GN.Finite(cur) and cur or 0 end
  if not GN.Finite(cur) then return want end
  local diff = (want - cur + pi) % (2 * pi) - pi
  local step = diff * min(1, max(0, dt or 0) * Arrow.EASE)
  return cur + step
end

-- What the arrow shows now: nil (hidden) plus the reason (a key of Arrow.WHY), or { rel, dist, mode = "route" | "straight", dim }.
-- dest is Nav.dest, route is GN.lastRoute, (px, py, map) the player, facing the player's facing.
function Arrow.Compute(dest, route, map, px, py, facing)
  if type(dest) ~= "table" or not GN.GoodXY(dest.x, dest.y) then return nil, "goal" end
  if map ~= dest.map then return nil, map == nil and "position" or "map" end
  if not GN.Finite(facing) then return nil, "facing" end
  if not GN.GoodXY(px, py) then return nil, "position" end
  local tx, ty, mode, left
  if route and route.ok and route.map == dest.map and type(route.points) == "table" and #route.points >= 2 then
    tx, ty = Arrow.Aim(route.points, Arrow.AHEAD)
    mode, left = "route", route.length
  end
  if not tx then tx, ty, mode = dest.x, dest.y, "straight" end
  local rel, dist = Arrow.Angle(px, py, facing, tx, ty)
  if not rel then return nil, "angle" end
  local out = { rel = rel, mode = mode, dim = abs(rel) > Arrow.BEHIND }
  out.dist = (mode == "route" and type(left) == "number" and GN.Finite(left)) and left or sqrt((dest.x - px) ^ 2 + (dest.y - py) ^ 2)
  return out
end

-- Why the arrow is hidden, in words for /gn info. The first group is meant (switched off, nothing to aim at, a ride, combat or an instance) and hides it
-- at once. The second group is what the client reports for a moment when you cross a map border, zone or load: the arrow stays up for Arrow.GRACE seconds.
Arrow.WHY = {
  off = "switched off (/gn arrow on)", goal = "no goal is set", carried = "you are being carried (flight, boat, zeppelin or tram)", restricted = "combat or an instance",
  map = "the goal is on another map than you (the client may be switching maps)", facing = "the client gave no facing", position = "the client gave no position",
  angle = "no bearing could be worked out",
}
Arrow.TRANSIENT = { map = true, facing = true, position = true, angle = true }
Arrow.GRACE = 3
-- Whether a shown arrow stays up through a gap: the reason is a passing one and the last good aim is at most Arrow.GRACE seconds old.
function Arrow.Holds(why, sinceGood, shown)
  return shown and Arrow.TRANSIENT[why] and type(sinceGood) == "number" and GN.Finite(sinceGood) and sinceGood >= 0 and sinceGood <= Arrow.GRACE and true or false
end

-- Settings ---------------------------------------------------------------------------------------------------------------------------
function Arrow.On() return GN.DB().opts.arrow ~= false end
function Arrow.SetOn(on)
  if on == false then GN.DB().opts.arrow = false else GN.DB().opts.arrow = nil end
  return Arrow.On()
end
-- Look settings (right-click the arrow): size in pixels, the distance under it, dimming while the aim is behind you. Defaults are not saved.
Arrow.SIZES = { { "Small", 30 }, { "Normal", 44 }, { "Large", 64 }, { "Huge", 88 } }
function Arrow.GetSize()
  local n = GN.DB().opts.arrowSize
  if type(n) == "number" and GN.Finite(n) and n >= 16 and n <= 160 then return n end
  return Arrow.SIZE
end
function Arrow.SetSize(n)
  if type(n) ~= "number" or not GN.Finite(n) then return false end
  n = max(16, min(160, floor(n + 0.5)))
  GN.DB().opts.arrowSize = n ~= Arrow.SIZE and n or nil
  Arrow.Apply()
  return true
end
function Arrow.LabelOn() return GN.DB().opts.arrowLabel ~= false end
function Arrow.SetLabel(on) if on then GN.DB().opts.arrowLabel = nil else GN.DB().opts.arrowLabel = false end if Arrow.Apply then Arrow.Apply() end return Arrow.LabelOn() end
function Arrow.DimOn() return GN.DB().opts.arrowDim ~= false end
function Arrow.SetDim(on) if on then GN.DB().opts.arrowDim = nil else GN.DB().opts.arrowDim = false end return Arrow.DimOn() end
function Arrow.Unlocked() return Arrow.isUnlocked and true or false end
-- A saved place is { point, relPoint, x, y } with the point names of the game; anything else is the default.
local POINTS = { TOP = 1, BOTTOM = 1, LEFT = 1, RIGHT = 1, CENTER = 1, TOPLEFT = 1, TOPRIGHT = 1, BOTTOMLEFT = 1, BOTTOMRIGHT = 1 }
function Arrow.ValidPlace(p)
  return type(p) == "table" and POINTS[p[1]] and POINTS[p[2]] and type(p[3]) == "number" and type(p[4]) == "number" and GN.Finite(p[3]) and GN.Finite(p[4])
    and abs(p[3]) <= 4000 and abs(p[4]) <= 4000 and true or false
end
Arrow.DEFAULT_PLACE = { "TOP", "TOP", 0, -150 }
Arrow.LABEL_ROOM = 18            -- the frame is this much taller than the arrow, for the distance

-- The frame ----------------------------------------------------------------------------------------------------------------------------
local frame, driver
local shownRel
local unlocked = false

local function place()
  local p = GN.DB().opts.arrowAt
  if not Arrow.ValidPlace(p) then p = Arrow.DEFAULT_PLACE end
  frame:ClearAllPoints()
  frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

local function build()
  if frame or not CreateFrame then return end
  frame = CreateFrame("Frame", "GrandNavigatorArrow", UIParent)
  local size = Arrow.GetSize()
  frame:SetSize(size + 20, size + Arrow.LABEL_ROOM)
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame.tex = frame:CreateTexture(nil, "ARTWORK")
  frame.tex:SetSize(size, size)
  frame.tex:SetPoint("TOP", 0, 0)
  frame.tex:SetTexture(Arrow.TEXTURE)
  frame.label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  frame.label:SetPoint("TOP", frame.tex, "BOTTOM", 0, -2)
  frame:SetScript("OnDragStart", function(self) self:StartMoving() end) -- always movable by the left button (it used to need /gn arrow unlock)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    local p = { point, relPoint, x, y }
    if Arrow.ValidPlace(p) then GN.DB().opts.arrowAt = p end
  end)
  -- Right-click: the menu with the arrow's settings and every tool of the action bar. Left-drag moves it.
  frame:EnableMouse(true)
  frame:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" and GN.Menu then GN.Menu.Open("arrow") end
  end)
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Grand Navigator arrow", 1, 1, 1)
    GameTooltip:AddLine("Drag it with the left button to move it. Right-click for its settings and the tools.", 0.85, 0.85, 0.85, true)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
  place()
  frame:Hide()
end

-- Applies the size and label settings to the frame (called when one changes).
function Arrow.Apply()
  if not frame then return end
  local size = Arrow.GetSize()
  frame:SetSize(size + 20, size + Arrow.LABEL_ROOM)
  frame.tex:SetSize(size, size)
  if not Arrow.LabelOn() then frame.label:SetText("") end
end

function Arrow.Unlock(on)
  unlocked = on and true or false
  Arrow.isUnlocked = unlocked
  build()
  if not frame then return unlocked end
  if unlocked then
    frame.tex:SetVertexColor(0.5, 0.8, 1); frame.tex:SetAlpha(1); frame.tex:SetRotation(0)
    frame.label:SetText("drag me; right-click for the menu, or /gn arrow lock")
    frame:Show()
  elseif not Arrow.last then
    frame:Hide()
  end
  return unlocked
end
-- Puts the arrow in the middle of the screen (the arrow itself, with its distance under it), or only in the middle left-right and where it is vertically.
-- Saved like a drag, so it stays after a /reload. Returns the saved place.
function Arrow.Center(horizontalOnly)
  local y = -(Arrow.LABEL_ROOM / 2) -- the frame is the arrow plus the room for the distance below it: this puts the arrow itself on the middle
  if horizontalOnly then
    build()
    if frame and frame.GetCenter and UIParent and UIParent.GetCenter then
      local ok, _, fy = pcall(frame.GetCenter, frame)
      local ok2, _, uy = pcall(UIParent.GetCenter, UIParent)
      if ok and ok2 and type(fy) == "number" and type(uy) == "number" and GN.Finite(fy) and GN.Finite(uy) then y = floor(fy - uy + 0.5) end
    end
  end
  local p = { "CENTER", "CENTER", 0, y }
  if not Arrow.ValidPlace(p) then p = { "CENTER", "CENTER", 0, 0 } end
  GN.DB().opts.arrowAt = p
  build()
  if frame then place() end
  return p
end
function Arrow.Reset()
  GN.DB().opts.arrowAt = nil
  build()
  if frame then place() end
end

local acc = 0
local function update(dt)
  acc = acc + dt
  if acc < 0.05 then return end
  dt, acc = acc, 0
  if unlocked then return end
  local state, why
  local now = GetTime()
  if not Arrow.On() then why = "off"
  elseif not Nav.dest then why = "goal"
  elseif Nav.IsCarried and Nav.IsCarried() then why = "carried"
  elseif GN.Restricted and GN.Restricted() then why = "restricted"
  else
    local facing = GN.Facing()
    local map, px, py = GN.PlayerWorld()
    if not map then why = "position"
    elseif not facing then why = "facing"
    else state, why = Arrow.Compute(Nav.dest, GN.lastRoute, map, px, py, facing) end
  end
  Arrow.last = state
  if state then
    Arrow.lastGood, Arrow.why, Arrow.held, Arrow.hiddenAt = now, nil, false, nil
  else
    -- A passing gap (a map border, a zone change, a loading screen) keeps a shown arrow where it is instead of blinking it out.
    if frame and frame:IsShown() and Arrow.Holds(why, Arrow.lastGood and now - Arrow.lastGood, true) then
      Arrow.why, Arrow.held = why, true
      return
    end
    Arrow.why, Arrow.held, Arrow.hiddenAt = why, false, Arrow.hiddenAt or now
    if frame and frame:IsShown() then frame:Hide() end
    shownRel = nil
    return
  end
  build()
  if not frame then return end
  shownRel = Arrow.Ease(shownRel, state.rel, dt)
  frame.tex:SetRotation(shownRel)
  if state.mode == "route" then frame.tex:SetVertexColor(0.3, 1, 0.4) else frame.tex:SetVertexColor(1, 0.75, 0.2) end
  frame.tex:SetAlpha(state.dim and Arrow.DimOn() and 0.35 or 1)
  frame.label:SetText(Arrow.LabelOn() and format("%d yd", floor(state.dist + 0.5)) or "")
  if not frame:IsShown() then frame:Show() end
end

if CreateFrame then
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("arrow", function(_, dt) update(dt) end))
end
