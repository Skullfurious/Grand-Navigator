-- Grand Navigator anchors: places whose floor is known, used to settle which layer the player stands on.
--  * NPC interaction: talking to a vendor, trainer, quest giver or flight master puts the player within a few yards of an NPC
--    that stands still at a spawn whose surface height is known (creature id from UnitGUID; the data is generated offline).
--  * Player anchors: /gn anchor stores the layer you are on now (the one /gn floor chose or you forced) at this spot.
-- An anchor tells Floor the player's height within TOL yards at a position; Floor keeps the layers consistent with it.

local GN = GrandNavigator
local Anchors, Floor = GN.Anchors, GN.Floor
local sqrt, huge = math.sqrt, math.huge

local spawns = {} -- map -> { [creature id] = "x y z ..." }
Anchors.TOL = 4.5 -- yards: an NPC you can talk to is within about 5 yd, so its floor is yours within this
Anchors.REACH = 28 -- yards of horizontal distance within which a spawn can be the NPC (talk range plus a margin)

function Anchors.Register(map, rows) spawns[map] = rows end

local function isSecret(v) return GN.Env and GN.Env.secret(v) or (issecretvalue ~= nil and issecretvalue(v) == true) end

local function nearest(map, npc, px, py)
  local row = spawns[map] and spawns[map][npc]
  if not row then return nil end
  local best, bx, by, bz = Anchors.REACH ^ 2
  for sx, sy, sz in row:gmatch("(%S+) (%S+) (%S+)") do
    local x, y = tonumber(sx), tonumber(sy)
    local d = (x - px) ^ 2 + (y - py) ^ 2
    if d <= best then best, bx, by, bz = d, x, y, tonumber(sz) end
  end
  if bz then return bx, by, bz, sqrt(best) end
end

-- A stationary NPC within interaction distance of a requested destination
-- supplies a better floor than a generic tower or cave preference.
function Anchors.GoalHeight(map, npc, x, y)
  local _, _, z, d = nearest(map, npc, x, y)
  if d and d <= Anchors.TOL then return z end
end

-- Creature id of a unit's GUID (guarded against 1.60.2 / 12.1.7 secret values).
function Anchors.NpcId(guid)
  if isSecret(guid) or type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
  return tonumber(id)
end

-- Passive 3D height bracketing from nearby stationary NPCs (target, mouseover, nameplates): compares 3D spell/item range checks against
-- 2D horizontal distance to the known spawn to derive a vertical height band [low, high] around the NPC's z without interacting with it.
local BAND_ITEMS = { 8149, 17202, 17626, 1251, 21519, 13289, 1180, 18904 }
local BAND_TOKENS = { "target", "mouseover" }
for i = 1, 40 do BAND_TOKENS[#BAND_TOKENS + 1] = "nameplate" .. i end
local bandChecks, bandWaiting, bandAt = nil, false, 0

local function readBandChecks()
  local now = GetTime and GetTime() or 0
  if bandChecks and (not bandWaiting or now - bandAt < 2) then return bandChecks end
  local found, count, missing = {}, {}, false
  local book, sp, it, en = C_SpellBook, C_Spell, C_Item, Enum
  if book and book.GetNumSpellBookSkillLines and sp and sp.GetSpellInfo and en and en.SpellBookSpellBank then
    local nLines = book.GetNumSpellBookSkillLines() or 0
    for line = 1, nLines do
      local li = book.GetSpellBookSkillLineInfo and book.GetSpellBookSkillLineInfo(line)
      local first, items = li and li.itemIndexOffset, li and li.numSpellBookItems
      if type(first) == "number" and type(items) == "number" and not isSecret(first) and not isSecret(items) then
        for slot = first + 1, first + items do
          local item = book.GetSpellBookItemInfo(slot, en.SpellBookSpellBank.Player)
          local sid = item and not item.isPassive and item.spellID
          local info = type(sid) == "number" and not isSecret(sid) and sp.GetSpellInfo(sid)
          local lo, hi = info and info.minRange, info and info.maxRange
          if type(lo) == "number" and type(hi) == "number" and not isSecret(lo) and not isSecret(hi) and hi > 5 then
            local k = lo .. " " .. hi
            count[k] = (count[k] or 0) + 1
            if count[k] <= 2 then found[#found + 1] = { spell = sid, min = lo, max = hi } end
          end
        end
      end
    end
  end
  if it and it.GetItemSpell and sp and sp.GetSpellInfo then
    for _, itemID in ipairs(BAND_ITEMS) do
      if it.RequestLoadItemDataByID then pcall(it.RequestLoadItemDataByID, itemID) end
      local _, sid = it.GetItemSpell(itemID)
      local info = type(sid) == "number" and not isSecret(sid) and sp.GetSpellInfo(sid)
      local lo, hi = info and info.minRange, info and info.maxRange
      if type(lo) == "number" and type(hi) == "number" and not isSecret(lo) and not isSecret(hi) and hi > 0 then
        found[#found + 1] = { item = itemID, min = lo, max = hi }
      else
        missing = true
        if type(sid) == "number" and not isSecret(sid) and sp.RequestLoadSpellData then pcall(sp.RequestLoadSpellData, sid) end
      end
    end
  end
  table.sort(found, function(a, b)
    if a.max ~= b.max then return a.max < b.max end
    return a.min < b.min
  end)
  bandChecks, bandWaiting, bandAt = found, missing, now
  return bandChecks
end

local function bandRange(chk, unit)
  local r
  if chk.spell and C_Spell and C_Spell.IsSpellInRange then
    local ok, v = pcall(C_Spell.IsSpellInRange, chk.spell, unit)
    if ok then r = v end
  elseif chk.item and C_Item and C_Item.IsItemInRange and not (InCombatLockdown and InCombatLockdown()) then
    local ok, v = pcall(C_Item.IsItemInRange, chk.item, unit)
    if ok then r = v end
  end
  if r == nil or isSecret(r) then return nil end
  return r and true or false
end

local bandCache
-- Returns a list of { z, low, high } height constraints from visible stationary NPCs, or nil when none apply.
function Anchors.Band(map, x, y)
  if not spawns[map] or not UnitExists or not UnitGUID then return nil end
  if InCombatLockdown and InCombatLockdown() then return nil end
  if GN.Env and GN.Env.falling and GN.Env.falling() then return nil end
  local now = GetTime and GetTime() or 0
  if bandCache and bandCache.map == map and now - bandCache.t < 0.2 and (bandCache.x - x) ^ 2 + (bandCache.y - y) ^ 2 < 0.25 then
    return bandCache.limits
  end
  local chks = readBandChecks()
  if not chks or #chks == 0 then return nil end
  local limits, seen = nil, {}
  for _, unit in ipairs(BAND_TOKENS) do
    if UnitExists(unit) and (not UnitIsPlayer or not UnitIsPlayer(unit)) and (not UnitIsDeadOrGhost or not UnitIsDeadOrGhost(unit))
      and (not UnitPlayerControlled or not UnitPlayerControlled(unit)) and (not UnitCanAttack or not UnitCanAttack("player", unit))
      and (not UnitAffectingCombat or not UnitAffectingCombat(unit)) then
      local guid = UnitGUID(unit)
      local id = Anchors.NpcId(guid)
      if id and not seen[guid] then
        seen[guid] = true
        local sx, sy, sz, d = nearest(map, id, x, y)
        if sz and d <= 45 then
          local hi, lo, shortT, longF = huge, 0, huge, -huge
          for _, chk in ipairs(chks) do
            local ir = bandRange(chk, unit)
            if ir and chk.item then
              local most = chk.max + 5.5
              if most < d - 1 then hi = -1 break end
              local near2 = d > 1 and (d - 1) ^ 2 or 0
              local h = sqrt(most * most - near2) + 1.5
              if h < hi then hi = h end
              if chk.max < shortT then shortT = chk.max end
            elseif ir == false and chk.min == 0 then
              local least = chk.max - 1.5
              if chk.max > longF then longF = chk.max end
              if least > d + 1 then
                local h = sqrt(least * least - (d + 1) ^ 2) - 1.5
                if h > lo then lo = h end
              end
            end
          end
          if hi >= 0 and longF < shortT and lo <= hi and (lo > 0 or hi < huge) then
            limits = limits or {}
            limits[#limits + 1] = { z = sz, low = lo, high = hi }
          end
        end
      end
    end
  end
  bandCache = { map = map, x = x, y = y, t = now, limits = limits }
  return limits
end

-- True when height z satisfies every passive NPC range band constraint.
function Anchors.BandAllows(limits, z)
  if not limits then return true end
  for _, lim in ipairs(limits) do
    local dz = math.abs(z - lim.z)
    if dz < lim.low or dz > lim.high then return false end
  end
  return true
end

if GN.On then
  GN.On("SPELLS_CHANGED", function() bandChecks = nil end)
  GN.On("GET_ITEM_INFO_RECEIVED", function() if bandWaiting then bandChecks = nil end end)
end

-- Called when the player opens an NPC window; returns the anchor used, or nil.
function Anchors.Interact()
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  for _, unit in ipairs({ "npc", "questnpc", "target" }) do
    local id = UnitExists and UnitExists(unit) and Anchors.NpcId(UnitGUID(unit))
    if id then
      local sx, sy, sz, d = nearest(map, id, x, y)
      if sz then
        local rec = Floor.Anchor(map, x, y, sz, Anchors.TOL, "npc:" .. id)
        rec.npc, rec.npcAt, rec.dist = id, { sx, sy, sz }, d
        return rec
      end
    end
  end
end

-- Anchors the player stored with /gn anchor.
function Anchors.Mine(map)
  local out = {}
  for _, a in ipairs(GN.DB().anchors) do if a.map == map then out[#out + 1] = a end end
  return out
end

function Anchors.Add(map, x, y, z, r)
  local db = GN.DB()
  db.anchors[#db.anchors + 1] = { map = map, x = x, y = y, z = z, r = r or 12 }
end

-- Player anchors within reach of (x, y): returns height tolerance 2 anchors in range, nearest first.
function Anchors.Near(map, x, y)
  local list = {}
  for _, a in ipairs(Anchors.Mine(map)) do
    local d = sqrt((a.x - x) ^ 2 + (a.y - y) ^ 2)
    if d <= a.r then list[#list + 1] = { a = a, d = d } end
  end
  table.sort(list, function(p, q) return p.d < q.d end)
  return list
end

for _, e in ipairs({ "GOSSIP_SHOW", "MERCHANT_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "TRAINER_SHOW", "TAXIMAP_OPENED", "BANKFRAME_OPENED" }) do
  GN.On(e, function() Anchors.Interact() end)
end
