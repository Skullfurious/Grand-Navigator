-- Grand Navigator anchors: places whose floor is known, used to settle which layer the player stands on.
--  * NPC interaction: talking to a vendor, trainer, quest giver or flight master puts the player within a few yards of an NPC
--    that stands still at a spawn whose surface height is known (creature id from UnitGUID; the data is generated offline).
--  * Player anchors: /gn anchor stores the layer you are on now (the one /gn floor chose or you forced) at this spot.
-- An anchor tells Floor the player's height within TOL yards at a position; Floor keeps the layers consistent with it.

local GN = GrandNavigator
local Anchors, Floor = GN.Anchors, GN.Floor
local sqrt = math.sqrt

local spawns = {} -- map -> { [creature id] = "x y z ..." }
Anchors.TOL = 4.5 -- yards: an NPC you can talk to is within about 5 yd, so its floor is yours within this
Anchors.REACH = 28 -- yards of horizontal distance within which a spawn can be the NPC (talk range plus a margin)

function Anchors.Register(map, rows) spawns[map] = rows end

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

-- Creature id of a unit's GUID.
function Anchors.NpcId(guid)
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
  return tonumber(id)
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
