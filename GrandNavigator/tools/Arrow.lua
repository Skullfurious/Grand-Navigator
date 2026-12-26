-- Grand Navigator arrow: a direction arrow on the screen that turns with you toward the next stretch of the route.
--   /gn arrow [on | off | unlock | lock | reset]
-- It aims at the point 15 yards along the drawn line (the line starts where you stand), so it turns into a bend before you reach it. While no line
-- exists yet (a search is running or has failed) it points straight at the goal in orange, as Shortest Path Forever does; a goal on another map or a ride
-- in progress hides it. A gap of up to 3 s in the player's position or facing (a map border, a zone change) does not hide a shown arrow; /gn info says
-- why it is hidden. When the aim is behind you the arrow fades to a dim one (and back) over about a second. The picture is the client's own minimap arrow, rotated; the maths below is plain and tested.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local Nav, Goals = GN.Nav, GN.Goals
local sqrt, pi, abs, min, max, floor = math.sqrt, math.pi, math.abs, math.min, math.max, math.floor
local atan2 = math.atan2 or function(y, x) return math.atan(y / x) + ((x < 0) and (y >= 0 and pi or -pi) or 0) end

local Arrow = {}
GN.Arrow = Arrow

Arrow.AHEAD = 15                 -- yards along the drawn line that the arrow aims at on open terrain
Arrow.AHEAD_STAIR = 5            -- tighter lookahead on spiral staircases, switchbacks, and steep climbs
Arrow.BEHIND = math.rad(100)     -- an aim further than this from straight ahead dims the arrow
Arrow.DIM_ALPHA = 0.35           -- how bright the arrow is while dimmed (1 = fully bright)
Arrow.FADE_OUT, Arrow.FADE_IN = 1.2, 1.0 -- seconds the whole way between bright and dimmed: going dim, coming back
Arrow.SIZE = 44
Arrow.EASE = 12                  -- how fast the arrow turns to a new bearing (the share of the remaining turn taken each second, capped at 1 a frame)
-- A new route moves the point the arrow aims at (Arrow.AHEAD along the line) at once, and the arrow snapped to it. A jump of the aim point of more than JUMP_YD
-- between two looks (far faster than any walk or ride along the line) is glided over instead: the shown aim moves toward the new one by dt / SETTLE of the way each
-- look (about a third of a second to settle). Walking moves the aim point a little at a time, so it is followed exactly (corners at a cliff edge are not smoothed
-- over), and turning yourself moves the arrow at once, because the bearing is worked out from the shown aim point and your facing on every look.
Arrow.JUMP_YD, Arrow.SETTLE, Arrow.SETTLED_YD = 3, 0.12, 0.5
Arrow.AIM_TAU = 0.16             -- continuous world-space aim low-pass time constant (s); smooths sub-3 yd path jitter without lagging player turns
Arrow.AIM_TAU_INDOOR = 0.06      -- snappier aim filter inside buildings/tunnels for immediate doorway turns
Arrow.DEADBAND = 1.5             -- degrees of angular hysteresis around 7.5-degree 3D sprite frame boundaries to stop two-frame flicker
Arrow.TEXTURE = "Interface\\Minimap\\MinimapArrow"
Arrow.COLOR_ROUTE = { 1, 0.82, 0.1 }     -- gold: following the drawn route
Arrow.COLOR_DIRECT = { 1, 0.5, 0.15 }    -- orange: no route yet, pointing straight at the goal (kept apart from the gold)
Arrow.KINDS = { route = "COLOR_ROUTE", direct = "COLOR_DIRECT" }
local override = {}                      -- colours set by other addons (GrandNavigatorAPI.SetArrowColor); not saved, the addon that wants one sets it again at login
-- The colour of a kind of arrow as r, g, b: what another addon set, else the default. nil for a kind that does not exist.
function Arrow.Color(kind)
  local key = Arrow.KINDS[kind]
  if not key then return nil end
  local c = override[kind] or Arrow[key]
  return c[1], c[2], c[3]
end
-- Whether r, g, b are numbers; they are brought into 0..1.
function Arrow.CleanColor(r, g, b)
  if not (type(r) == "number" and type(g) == "number" and type(b) == "number" and GN.Finite(r) and GN.Finite(g) and GN.Finite(b)) then return nil end
  return max(0, min(1, r)), max(0, min(1, g)), max(0, min(1, b))
end
-- Sets (or, with r == nil, clears) the colour of "route" or "direct". Returns true, or false and "bad_kind" | "bad_args". A table { r, g, b } works for r.
function Arrow.SetColor(kind, r, g, b)
  if not Arrow.KINDS[kind] then return false, "bad_kind" end
  if r == nil then override[kind] = nil; return true end
  if type(r) == "table" then r, g, b = r[1] or r.r, r[2] or r.g, r[3] or r.b end
  r, g, b = Arrow.CleanColor(r, g, b)
  if not r then return false, "bad_args" end
  override[kind] = { r, g, b }
  return true
end

-- Shapes. "flat" is the game's own minimap arrow, rotated. The others are sprite sheets in media/: 1024 x 1024 px, slots of 128 px, 7 to a row (the art is 896 px wide
-- and sits at the top left), the first 48 used, frames 7.5 degrees apart. Frame 0 points at the viewer (down the screen) and every next frame is turned 7.5
-- degrees counter-clockwise (the way the game counts), so frame 24 points away (up the screen, straight ahead), 36 points left and 12 points right. The art is light grey with a dark outline and is
-- tinted in game like the flat arrow (gold for the route, orange for straight at the goal).
Arrow.SHAPES = { { "flat", LocKey("Flat arrow") }, { "classic", LocKey("3D classic") }, { "dart", LocKey("3D dart") }, { "chevron", LocKey("3D chevron") }, { "circle", LocKey("3D teardrop") } }
Arrow.SHAPE_DEFAULT = "classic"
Arrow.FRAMES, Arrow.STEP, Arrow.UP_FRAME = 48, 7.5, 24
Arrow.SHEET_PX, Arrow.CELL_PX, Arrow.COLS = 1024, 128, 7
function Arrow.SheetPath(shape) return "Interface\\AddOns\\GrandNavigator\\media\\arrow_" .. tostring(shape) end
-- The frame that shows an aim `rel` radians from straight ahead (positive to the left): the nearest 7.5 degrees. Anything that is not a number is straight ahead.
function Arrow.Frame(rel)
  if type(rel) ~= "number" or not GN.Finite(rel) then rel = 0 end
  return floor(Arrow.UP_FRAME + rel * 180 / pi / Arrow.STEP + 0.5) % Arrow.FRAMES
end
-- Hysteretic frame selection for 3D sprite sheets: holds `prev` until `rel` moves more than STEP/2 + DEADBAND away from `prev`'s center angle.
function Arrow.FrameHyst(rel, prev)
  if type(rel) ~= "number" or not GN.Finite(rel) then rel = 0 end
  if type(prev) ~= "number" or not GN.Finite(prev) then return Arrow.Frame(rel) end
  local deg = rel * 180 / pi
  local prevDeg = (prev - Arrow.UP_FRAME) * Arrow.STEP
  local diff = (deg - prevDeg + 180) % 360 - 180
  if abs(diff) <= Arrow.STEP * 0.5 + Arrow.DEADBAND then return prev end
  return Arrow.Frame(rel)
end
-- left, right, top, bottom texture coordinates of a frame, pulled in half a texel so a neighbouring frame never bleeds in.
function Arrow.TexCoords(i)
  if type(i) ~= "number" or not GN.Finite(i) then i = Arrow.UP_FRAME end
  i = floor(i) % Arrow.FRAMES
  local col, row = i % Arrow.COLS, floor(i / Arrow.COLS)
  local cell, inset = Arrow.CELL_PX / Arrow.SHEET_PX, 0.5 / Arrow.SHEET_PX
  return col * cell + inset, (col + 1) * cell - inset, row * cell + inset, (row + 1) * cell - inset
end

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
-- Fades `cur` toward `want` (both 1 = bright .. Arrow.DIM_ALPHA = dimmed) at a steady rate: the whole way takes Arrow.FADE_OUT going dim and Arrow.FADE_IN
-- coming back, and it never passes `want`. Nothing shown yet (or a bad value) starts at `want`.
function Arrow.Fade(cur, want, dt)
  if not (type(want) == "number" and GN.Finite(want)) then want = 1 end
  if not (type(cur) == "number" and GN.Finite(cur)) then return want end
  if not (type(dt) == "number" and GN.Finite(dt)) or dt <= 0 or cur == want then return cur end
  local step = dt / (want < cur and Arrow.FADE_OUT or Arrow.FADE_IN) * (1 - Arrow.DIM_ALPHA)
  if want < cur then return max(want, cur - step) end
  return min(want, cur + step)
end

-- One look of the aim point's glide. (ax, ay) is the aim shown so far (nil at first), (tx, ty) the aim the route gives now, gliding whether a glide is under way.
-- Returns the aim to show and whether it is still gliding. A jump over Arrow.JUMP_YD starts a glide; it ends within Arrow.SETTLED_YD of the target.
function Arrow.Glide(ax, ay, tx, ty, dt, gliding)
  if not (GN.Finite(tx) and GN.Finite(ty)) then return tx, ty, false end
  if not (GN.Finite(ax) and GN.Finite(ay)) or not Arrow.SmoothOn() then return tx, ty, false end
  local d = sqrt((tx - ax) ^ 2 + (ty - ay) ^ 2)
  if not gliding and d <= Arrow.JUMP_YD then return tx, ty, false end
  if d <= Arrow.SETTLED_YD then return tx, ty, false end
  local k = min(1, max(0, GN.Finite(dt) and dt or 0) / Arrow.SETTLE)
  return ax + (tx - ax) * k, ay + (ty - ay) * k, true
end

-- Continuous exponential low-pass filter on the world-space aim point (smooths sub-3 yd corner/replan jitter while keeping player turns crisp).
function Arrow.FilterAim(ax, ay, tx, ty, dt, tau)
  if not (GN.Finite(tx) and GN.Finite(ty)) then return tx, ty end
  if not (GN.Finite(ax) and GN.Finite(ay)) or not Arrow.SmoothOn() then return tx, ty end
  if not (type(dt) == "number" and GN.Finite(dt) and dt > 0) then return ax, ay end
  local k = 1 - math.exp(-dt / (tau or Arrow.AIM_TAU))
  return ax + (tx - ax) * k, ay + (ty - ay) * k
end

function Arrow.Ease(cur, want, dt)
  if not GN.Finite(want) then return GN.Finite(cur) and cur or 0 end
  if not GN.Finite(cur) then return want end
  local diff = (want - cur + pi) % (2 * pi) - pi
  local step = diff * min(1, max(0, dt or 0) * Arrow.EASE)
  return cur + step
end

-- Adaptive lookahead: keeps Arrow.AHEAD (15 yd) on straight/open ground, but tightens down toward Arrow.AHEAD_STAIR (5 yd) when the upcoming
-- path bends sharply (circular staircases, hairpins) or climbs/descends steeply so the arrow follows the steps instead of pointing across a pillar.
function Arrow.SmartAhead(points, ahead)
  ahead = ahead or Arrow.AHEAD
  if type(points) ~= "table" or #points < 3 then return ahead end
  local walked, turnSum, dzSum = 0, 0, 0
  local prevAng
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if type(a) ~= "table" or type(b) ~= "table" or not GN.Finite(a.x) or not GN.Finite(a.y) or not GN.Finite(b.x) or not GN.Finite(b.y) then break end
    local dx, dy = b.x - a.x, b.y - a.y
    local len = sqrt(dx * dx + dy * dy)
    if len > 0.25 then
      local ang = atan2(dy, dx)
      if prevAng then
        local d = (ang - prevAng + pi) % (2 * pi) - pi
        turnSum = turnSum + abs(d)
      end
      prevAng = ang
    end
    if a.z and b.z and GN.Finite(a.z) and GN.Finite(b.z) then
      local frac = len > 0 and min(1, max(0, (ahead - walked) / len)) or 1
      dzSum = dzSum + abs(b.z - a.z) * frac
    end
    walked = walked + len
    if walked >= ahead then break end
  end
  local curveFactor = min(1, max(0, (turnSum - 0.55) / 0.85)) -- ramps 0 -> 1 between ~32 deg and ~80 deg cumulative turn
  local climbFactor = min(1, max(0, (dzSum - 1.5) / 2.5))      -- ramps 0 -> 1 between 1.5 yd and 4.0 yd climb/drop
  local tight = max(curveFactor, climbFactor)
  if tight <= 0 then return ahead end
  return ahead - (ahead - Arrow.AHEAD_STAIR) * tight
end

-- What the arrow shows now: nil (hidden) plus the reason (a key of Arrow.WHY), or { rel, dist, mode = "route" | "straight", dim, tx, ty (the point aimed at) }.
-- dest is Nav.dest, route is GN.lastRoute, (px, py, map) the player, facing the player's facing.
function Arrow.Compute(dest, route, map, px, py, facing)
  if type(dest) ~= "table" or not GN.GoodXY(dest.x, dest.y) then return nil, "goal" end
  if map ~= dest.map then return nil, map == nil and "position" or "map" end
  if not GN.Finite(facing) then return nil, "facing" end
  if not GN.GoodXY(px, py) then return nil, "position" end
  local tx, ty, mode, left
  if route and route.ok and route.map == dest.map and type(route.points) == "table" and #route.points >= 2 then
    if route.base and Nav and Nav.Steer then
      local fz = GN.Floor and GN.Floor.state and GN.Floor.state.known and GN.Floor.state.z or nil
      tx, ty, left = Nav.Steer(route, px, py, fz)
    end
    if not tx then
      local indoors = GN.Env and GN.Env.indoors and GN.Env.indoors()
      local ahead = indoors and Arrow.AHEAD_STAIR or Arrow.SmartAhead(route.points, Arrow.AHEAD)
      tx, ty = Arrow.Aim(route.points, ahead)
      left = route.length
    end
    mode = "route"
  end
  if not tx then tx, ty, mode = dest.x, dest.y, "straight" end
  local rel, dist = Arrow.Angle(px, py, facing, tx, ty)
  if not rel then return nil, "angle" end
  local out = { rel = rel, mode = mode, dim = abs(rel) > Arrow.BEHIND, tx = tx, ty = ty }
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
Arrow.SIZES = { { LocKey("Small"), 30 }, { LocKey("Normal"), 44 }, { LocKey("Large"), 64 }, { LocKey("Huge"), 88 } }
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
-- Whether a jump of the aim point (a new route) is glided over (Arrow.Glide). On by default; saved as opts.arrowSmooth = false when off. Returns a boolean.
function Arrow.SmoothOn() return GN.DB().opts.arrowSmooth ~= false end
function Arrow.SetSmooth(on) if on then GN.DB().opts.arrowSmooth = nil else GN.DB().opts.arrowSmooth = false end return Arrow.SmoothOn() end
function Arrow.Shape()
  local v = GN.DB().opts.arrowShape
  for _, e in ipairs(Arrow.SHAPES) do if e[1] == v then return v end end
  return Arrow.SHAPE_DEFAULT
end
function Arrow.SetShape(name)
  if type(name) ~= "string" then return false end
  name = name:lower()
  for _, e in ipairs(Arrow.SHAPES) do
    if e[1] == name then
      GN.DB().opts.arrowShape = name ~= Arrow.SHAPE_DEFAULT and name or nil
      if Arrow.Apply then Arrow.Apply() end
      return true
    end
  end
  return false
end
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
local shownRel, fadeA -- fadeA: the brightness shown now (it fades toward the wanted one)
local aimX, aimY, gliding -- the point the arrow aims at now and whether it is gliding to a new one (Arrow.Glide)
local unlocked = false

local function place()
  local p = GN.DB().opts.arrowAt
  if not Arrow.ValidPlace(p) then p = Arrow.DEFAULT_PLACE end
  frame:ClearAllPoints()
  frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

-- Puts the picture for the aim `rel` on the arrow, `alpha` being the dimming. "flat": the rotated texture. A sheet: the frame nearest to the aim. The
-- texture is swapped only when the shape changes, and a frame, rotation or alpha is set only when it differs from what the texture shows.
local texShape, idxA, rotA, alphaA
local function paint(rel, alpha)
  alpha = alpha or 1
  local shape = Arrow.Shape()
  if texShape ~= shape then
    if shape == "flat" then
      frame.tex:SetTexture(Arrow.TEXTURE); frame.tex:SetTexCoord(0, 1, 0, 1)
    else
      frame.tex:SetTexture(Arrow.SheetPath(shape)); frame.tex:SetRotation(0)
    end
    texShape, idxA, rotA, alphaA = shape, nil, 0, nil
  end
  if shape == "flat" then
    if rel ~= rotA then frame.tex:SetRotation(rel); rotA = rel end
  else
    local n = Arrow.FrameHyst(rel, idxA)
    if n ~= idxA then frame.tex:SetTexCoord(Arrow.TexCoords(n)); idxA = n end
  end
  if alpha ~= alphaA then frame.tex:SetAlpha(alpha); alphaA = alpha end
end
-- The colour of the arrow.
local function tint(r, g, b)
  frame.tex:SetVertexColor(r, g, b)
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
  frame.label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  frame.label:SetPoint("TOP", frame.tex, "BOTTOM", 0, -2)
  frame:SetScript("OnDragStart", function(self) if unlocked then self:StartMoving() end end)
  frame:SetScript("OnDragStop", function(self)
    if not unlocked then return end
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    local p = { point, relPoint, x, y }
    if Arrow.ValidPlace(p) then GN.DB().opts.arrowAt = p end
  end)
  -- Right-click: quick menu. Left-drag moves it only when unlocked.
  frame:EnableMouse(true)
  frame:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" and GN.Menu then GN.Menu.Open() end
  end)
  frame:SetScript("OnEnter", function(self)
    if not unlocked then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText(L["Grand Navigator Arrow"], 1, 1, 1)
    GameTooltip:AddLine(L["Left-drag to move. Right-click and check 'Lock arrow' when done."], 0.85, 0.85, 0.85, true)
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
  texShape = nil -- the shape may have changed: paint() puts the right texture on at the next frame
  if frame:IsShown() then paint(shownRel or 0) end
  if not Arrow.LabelOn() then frame.label:SetText("") end
end

function Arrow.Unlock(on)
  unlocked = on and true or false
  Arrow.isUnlocked = unlocked
  build()
  if not frame then return unlocked end
  if unlocked then
    tint(0.5, 0.8, 1); paint(0, 1)
    frame.label:SetText(L["Drag to move  |  Right-click -> Lock arrow"])
    frame:Show()
  elseif not Arrow.last then
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
    frame:Hide()
  else
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
  end
  return unlocked
end
GN.OnLocaleChange(function() if frame and unlocked then frame.label:SetText(L["Drag to move  |  Right-click -> Lock arrow"]) end end)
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

-- A saved record of every change in what the arrow does (shown, held through a gap, hidden and why), newest last, for /gn info and the saved variables:
-- a vanishing arrow can then be explained afterwards. Entries are plain text.
Arrow.LOG_MAX = 40
local lastKey
local function trace(key, detail)
  if key == lastKey then return end
  lastKey = key
  local db = GN.DB()
  if type(db.arrowLog) ~= "table" then db.arrowLog = {} end
  local log = db.arrowLog
  local r, d = GN.lastRoute, Nav.dest
  local ctx = format("route %s, goal %s", r and (r.ok and ((type(r.points) == "table" and #r.points or 0) .. " pts") or "failed") or "none", d and tostring(d.src) or "none")
  log[#log + 1] = format("%s  %s%s  [%s]", date and date("%H:%M:%S") or "?", key, detail and (" - " .. detail) or "", ctx)
  while #log > Arrow.LOG_MAX do table.remove(log, 1) end
end
function Arrow.Log() return GN.DB().arrowLog or {} end

local acc = 0
local function update(dt)
  acc = acc + dt
  if acc < 0.05 then return end
  dt, acc = acc, 0
  if unlocked then return end
  local state, why, detail
  local now = GetTime()
  local restricted, rwhy = false, nil
  if GN.Restricted then restricted, rwhy = GN.Restricted() end
  if not Arrow.On() then why = "off"
  elseif not Nav.dest then
    why = "goal"
    local st = Nav.lastStop
    if st then detail = format("last stop %s%s %s", st.at, st.quiet and " (quiet)" or "", st.from or "") end
  elseif Nav.IsCarried and Nav.IsCarried() then why, detail = "carried", Nav.carriedWhy
  elseif restricted then why, detail = "restricted", rwhy
  else
    local facing = GN.Facing()
    local map, px, py = GN.PlayerWorld()
    if not map then why = "position"
    elseif not facing then why = "facing"
    else
      state, why = Arrow.Compute(Nav.dest, GN.lastRoute, map, px, py, facing)
      if why == "map" then detail = format("you are on map %s, the goal (%s) on map %s", tostring(map), tostring(Nav.dest.src), tostring(Nav.dest.map)) end
    end
  end
  Arrow.last = state
  if state then
    Arrow.lastGood, Arrow.why, Arrow.held, Arrow.hiddenAt = now, nil, false, nil
    trace("shown")
  else
    -- A passing gap (a map border, a zone change, a loading screen) keeps a shown arrow where it is instead of blinking it out.
    if frame and frame:IsShown() and Arrow.Holds(why, Arrow.lastGood and now - Arrow.lastGood, true) then
      Arrow.why, Arrow.held = why, true
      trace("held " .. why, detail)
      return
    end
    Arrow.why, Arrow.held, Arrow.hiddenAt = why, false, Arrow.hiddenAt or now
    trace("hidden " .. why, detail)
    if frame and frame:IsShown() then frame:Hide() end
    shownRel, fadeA, aimX, aimY, gliding = nil, nil, nil, nil, false
    return
  end
  build()
  if not frame then return end
  -- Continuously filter the world-space aim point (large jumps use Glide; small shifts use exponential low-pass),
  -- then compute the bearing from the player's LIVE facing so turning feels instant while path jitter is damped out.
  local gx, gy, gNow = Arrow.Glide(aimX, aimY, state.tx, state.ty, dt, gliding)
  if gNow then
    aimX, aimY, gliding = gx, gy, true
  else
    local tau = (GN.Env and GN.Env.indoors and GN.Env.indoors()) and Arrow.AIM_TAU_INDOOR or Arrow.AIM_TAU
    aimX, aimY = Arrow.FilterAim(aimX, aimY, state.tx, state.ty, dt, tau)
    gliding = false
  end
  if aimX and aimY then
    local map, px, py = GN.PlayerWorld()
    local rel = map and Arrow.Angle(px, py, GN.Facing(), aimX, aimY)
    if rel then state.rel = rel end
  end
  shownRel = Arrow.Ease(shownRel, state.rel, dt)
  fadeA = Arrow.Fade(fadeA, (state.dim and Arrow.DimOn()) and Arrow.DIM_ALPHA or 1, dt)
  paint(shownRel, fadeA)
  tint(Arrow.Color(state.mode == "route" and "route" or "direct"))
  frame.label:SetText(Arrow.LabelOn() and format(L["%d yd"], floor(state.dist + 0.5)) or "")
  if not frame:IsShown() then frame:Show() end
end

if CreateFrame then
  driver = CreateFrame("Frame")
  driver:SetScript("OnUpdate", GN.Timed("arrow", function(_, dt) update(dt) end))
end
