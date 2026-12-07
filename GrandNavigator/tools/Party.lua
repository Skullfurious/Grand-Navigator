-- Grand Navigator party arrows: a small arrow on each party member's portrait that points at where the member is, coloured by the member's class.
--   /gn arrow party [on | off]
-- The arrow turns with you like the route arrow (straight up means the member is straight ahead) and uses the shape chosen for it. The members' tiles are
-- FlareUI's (FlareUI_Party1 to 4) or the game's own PartyFrame; they are only read and anchored to, never changed. No arrow is drawn for a member who is
-- offline or in another zone the client cannot place, nor while the client hides positions (combat, instances). A member standing next to you keeps
-- an arrow (its direction is only as steady as the two positions are).

local GN = GrandNavigator
local Arrow = GN.Arrow
local Party = {}
GN.Party = Party
local min, max, floor = math.min, math.max, math.floor

Party.TICK = 0.1         -- seconds between two updates
Party.MAX = 4            -- party1 to party4
Party.SIZE_MIN, Party.SIZE_MAX = 14, 72
-- The arrow's size as a share of the portrait's width (the art fills about three quarters of its square, so 100% is a little under the portrait's width).
Party.SCALES = { { "small", 0.7 }, { "medium", 1.0 }, { "large", 1.3 }, { "huge", 1.6 } }
Party.SCALE_DEFAULT = "medium"

function Party.On() return GN.DB().opts.partyArrows ~= false end
-- Switches the arrows; returns the new state. Off hides them at once.
function Party.SetOn(on)
  if on then GN.DB().opts.partyArrows = nil else GN.DB().opts.partyArrows = false end
  if not on and Party.HideAll then Party.HideAll() end
  return Party.On()
end

-- The tile that shows `unit` and the region of it that holds the portrait (the tile itself when it has none shown): FlareUI's, else the game's own.
-- nil when no visible tile shows the unit.
function Party.Target(unit)
  for i = 1, Party.MAX do
    local f = GN.Global("FlareUI_Party" .. i)
    if f and f.fuiUnit == unit and f:IsVisible() then
      local p = f.Portrait
      return f, (p and p:IsShown()) and p or f
    end
  end
  local pf = GN.Global("PartyFrame")
  if pf then
    for i = 1, Party.MAX do
      local f = pf["MemberFrame" .. i]
      if f and f.unit == unit and f:IsVisible() then
        local p = f.Portrait
        return f, (p and p:IsShown()) and p or f
      end
    end
  end
  return nil
end

-- The class colour of a unit as r, g, b; white when the client does not say.
function Party.ClassColor(unit)
  local uc = GN.Global("UnitClass")
  local ok, _, file = false, nil, nil
  if uc then ok, _, file = pcall(uc, unit) end
  local c = ok and type(file) == "string" and RAID_CLASS_COLORS and RAID_CLASS_COLORS[file]
  if c then return c.r, c.g, c.b end
  return 1, 1, 1
end

-- A colour another addon asked for (GrandNavigatorAPI.SetArrowColor("party", ...)): { r, g, b } for every arrow, or a function(unit) -> r, g, b. Not saved.
local override
function Party.SetColor(c)
  if c == nil then override = nil; return true end
  if type(c) == "function" then override = c; return true end
  if type(c) ~= "table" then return false, "bad_args" end
  local r, g, b = Arrow.CleanColor(c[1] or c.r, c[2] or c.g, c[3] or c.b)
  if not r then return false, "bad_args" end
  override = { r, g, b }
  return true
end
-- What the arrow of `unit` is painted: the colour set by another addon, else the class colour. A function that fails or answers badly falls back to the class colour.
function Party.Color(unit)
  if type(override) == "function" then
    local ok, r, g, b = pcall(override, unit)
    if ok then
      r, g, b = Arrow.CleanColor(r, g, b)
      if r then return r, g, b end
    end
  elseif override then
    return override[1], override[2], override[3]
  end
  return Party.ClassColor(unit)
end
-- The colour set for every party arrow: r, g, b, or the function, or nil while the class colours are used.
function Party.GetColor()
  if type(override) == "function" then return override end
  if override then return override[1], override[2], override[3] end
  return nil
end

-- How the aim at `unit` looks from the player: radians from straight ahead (positive to the left, as Arrow.Angle) and the yards. nil and a reason when
-- there is nothing to draw: no position or another map.
function Party.Bearing(unit, uiMap, map, px, py, facing)
  local cont, x, y = GN.UnitWorld(unit, uiMap)
  if not cont then return nil, "no position" end
  if cont ~= map then return nil, "other map" end
  local rel, dist = Arrow.Angle(px, py, facing, x, y)
  if not rel then return nil, "bad position" end
  return rel, dist
end

-- The chosen size name (damaged saved values read as the default) and its share of the portrait.
function Party.Scale()
  local v = GN.DB().opts.partyArrowScale
  for _, e in ipairs(Party.SCALES) do if e[1] == v then return v, e[2] end end
  for _, e in ipairs(Party.SCALES) do if e[1] == Party.SCALE_DEFAULT then return e[1], e[2] end end
end
-- Chooses the size by name (any case); false for a name that is not one. The default is not saved.
function Party.SetScale(name)
  if type(name) ~= "string" then return false end
  name = name:lower()
  for _, e in ipairs(Party.SCALES) do
    if e[1] == name then GN.DB().opts.partyArrowScale = name ~= Party.SCALE_DEFAULT and name or nil; return true end
  end
  return false
end

-- The size of the arrow over a region `width` wide.
function Party.Size(width)
  if type(width) ~= "number" or not GN.Finite(width) then return Party.SIZE_MIN end
  local _, share = Party.Scale()
  return floor(min(Party.SIZE_MAX, max(Party.SIZE_MIN, width * share)) + 0.5)
end

-- The frames ----------------------------------------------------------------------------------------------------------------------------
local slots = {}
local function slot(i)
  local s = slots[i]
  if s then return s end
  s = CreateFrame("Frame", nil, UIParent)
  s:SetSize(Party.SIZE_MIN, Party.SIZE_MIN)
  s.tex = s:CreateTexture(nil, "OVERLAY")
  s.tex:SetAllPoints()
  s:Hide()
  slots[i] = s
  return s
end
-- Hides every arrow.
function Party.HideAll()
  for _, s in pairs(slots) do if s:IsShown() then s:Hide() end end
end

-- The picture for the aim `rel` on a slot: the nearest sheet frame, or the rotated flat arrow. Only what changed is set.
local function paint(s, rel)
  local shape = Arrow.Shape()
  if s.shape ~= shape then
    s.shape, s.idx, s.rot = shape, nil, nil
    if shape == "flat" then s.tex:SetTexture(Arrow.TEXTURE); s.tex:SetTexCoord(0, 1, 0, 1)
    else s.tex:SetTexture(Arrow.SheetPath(shape)); s.tex:SetRotation(0) end
  end
  if shape == "flat" then
    if s.rot ~= rel then s.tex:SetRotation(rel); s.rot = rel end
    return
  end
  local n = Arrow.Frame(rel)
  if n ~= s.idx then s.tex:SetTexCoord(Arrow.TexCoords(n)); s.idx = n end
end

-- Puts the arrow of slot i on the member's portrait (nothing is changed when it already sits there).
local function attach(s, tile, anchor)
  if s.anchor ~= anchor then
    s.anchor = anchor
    s:ClearAllPoints()
    s:SetPoint("CENTER", anchor, "CENTER", 0, 0)
    s:SetFrameStrata(tile:GetFrameStrata())
    s:SetFrameLevel(min(tile:GetFrameLevel() + 50, 10000))
  end
  local size = Party.Size(anchor:GetWidth())
  if s.size ~= size then s.size = size; s:SetSize(size, size) end
end

-- The player's side of an update: the map, position and facing, and the UI map the member is looked up on. nil while the client hides them (combat,
-- instances) or does not give them.
function Party.Context()
  if GN.Restricted() then return nil end
  local map, px, py = GN.PlayerWorld()
  local facing = GN.Facing()
  local uiMap = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if not (map and facing and uiMap) then return nil end
  return map, px, py, facing, uiMap
end

-- The members to draw an arrow for: a list of { slot, unit, dead } for party1 to 4 that exist and are online. Empty in a raid, and while the arrows are off.
function Party.Members()
  local list = {}
  if not Party.On() or (IsInRaid and IsInRaid()) then return list end
  for i = 1, Party.MAX do
    local unit = "party" .. i
    if UnitExists(unit) and UnitIsConnected(unit) then list[#list + 1] = { slot = i, unit = unit, dead = UnitIsDeadOrGhost(unit) and true or false } end
  end
  return list
end

-- The arrow of slot i (nil before it was first needed); the tests look at it.
function Party.Slot(i) return slots[i] end

-- One pass over the party: positions, aims, colours. An arrow with nothing to show is hidden at once.
function Party.Update()
  local members = Party.Members()
  local map, px, py, facing, uiMap
  if #members > 0 then map, px, py, facing, uiMap = Party.Context() end
  local drawn = {}
  if map then
    for _, m in ipairs(members) do
      local rel = Party.Bearing(m.unit, uiMap, map, px, py, facing)
      if rel then
        local ok, tile, anchor = pcall(Party.Target, m.unit)
        if ok and tile then
          local s = slot(m.slot)
          attach(s, tile, anchor)
          paint(s, rel)
          local r, g, b = Party.Color(m.unit)
          if s.r ~= r or s.g ~= g or s.b ~= b then s.r, s.g, s.b = r, g, b; s.tex:SetVertexColor(r, g, b) end
          local alpha = m.dead and 0.5 or 1
          if s.alpha ~= alpha then s.alpha = alpha; s:SetAlpha(alpha) end
          if not s:IsShown() then s:Show() end
          drawn[m.slot] = true
        end
      end
    end
  end
  for i, s in pairs(slots) do if not drawn[i] and s:IsShown() then s:Hide() end end
end

if CreateFrame then
  local driver, waited = CreateFrame("Frame"), 0
  driver:SetScript("OnUpdate", GN.Timed("party", function(_, dt)
    waited = waited + dt
    if waited < Party.TICK then return end
    waited = 0
    Party.Update()
  end))
end
