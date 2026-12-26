-- Grand Navigator quests: with a quest focused (Questie's focus, or the client's super-tracked quest) and no other goal (no map pin, no /way, no corpse
-- run), the route goes to that quest. The place comes from the client first-hand (the quest's next waypoint, its map pin) and, when QuestieDB is installed,
-- from Questie's database: the nearest spawn of the creature, object or item drop an objective asks for, or the turn-in NPC once the quest is complete.
-- The client's pin is the quest's main place (the middle of its area); Questie's spawns are single points of one objective (one boar, one crate), so by default
-- (source "auto") the client is asked first and Questie answers when the client has no place.
--   /gn quest                  route to the focused quest now          /gn quest on | off      follow the focused quest by itself (on by default)
--   /gn quest source auto | native | questie      where the place comes from
-- Any other goal wins: a pin, /gn way, /gn go, a corpse. When that goal ends, the focused quest takes over again. Arriving does not end a quest route: the line
-- stays to the place, and comes back when you walk away, until the quest changes (an objective done, the quest complete, the turn-in). Stopping it yourself
-- ends it until the quest changes or you focus another.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local Nav, QDB = GN.Nav, GN.QDB
local sqrt, floor = math.sqrt, math.floor
local P = function(...) GN.Print(...) end

local Quest = {}
GN.Quest = Quest

Quest.SAME_SPOT = 40     -- a new place within this many yards of the one being walked to only renames it
Quest.EVERY = 1          -- seconds between looks at the focus
Quest.RETRY = 30         -- seconds before a quest with no place is looked at again
Quest.ARRIVE = 15        -- yards from a quest place that count as arrived: mobs wander and NPCs stand in doorways

-- Settings -------------------------------------------------------------------------------------------------------------------------
function Quest.On() return GN.DB().opts.quest ~= false end
function Quest.SetOn(on)
  if on == false then GN.DB().opts.quest = false else GN.DB().opts.quest = nil end
  return Quest.On()
end
local SOURCES = { auto = true, native = true, questie = true }
function Quest.Source() local s = GN.DB().opts.questSource; return SOURCES[s] and s or "auto" end
function Quest.SetSource(s)
  s = type(s) == "string" and s:lower() or nil
  if not (s and SOURCES[s]) then return false end
  GN.DB().opts.questSource = s ~= "auto" and s or nil
  return true
end

-- The focused quest ------------------------------------------------------------------------------------------------------------------
local function goodId(v) return type(v) == "number" and GN.Finite(v) and v > 0 and v == floor(v) and v or nil end

-- Questie's focus (Questie.db.char.TrackerFocus, a quest id) before the client's super-tracked quest; a quest that is not in the log is no focus, and then
-- the next source is asked.
local function inLog(id)
  local ql = GN.Global("C_QuestLog")
  local index = ql and ql.GetLogIndexForQuestID
  if not index then return true end
  local ok, i = pcall(index, id)
  return not ok or i ~= nil
end
function Quest.Focused()
  local Q = GN.Global("Questie")
  local id = type(Q) == "table" and type(Q.db) == "table" and type(Q.db.char) == "table" and goodId(Q.db.char.TrackerFocus)
  if id and inLog(id) then return id, "questie" end
  local st = GN.Global("C_SuperTrack")
  local get = st and st.GetSuperTrackedQuestID
  if get then
    local ok, v = pcall(get)
    id = ok and goodId(v) or nil
    if id and inLog(id) then return id, "client" end
  end
  return nil
end

-- What the log says of a quest ----------------------------------------------------------------------------------------------------
local function complete(id)
  local ql = GN.Global("C_QuestLog")
  local f = ql and ql.IsComplete
  if not f then return false end
  local ok, v = pcall(f, id)
  return ok and v == true
end
local function title(id)
  local ql = GN.Global("C_QuestLog")
  local f = ql and ql.GetTitleForQuestID
  if not f then return nil end
  local ok, v = pcall(f, id)
  return ok and type(v) == "string" and v ~= "" and v or nil
end
local function objectives(id)
  local ql = GN.Global("C_QuestLog")
  local f = ql and ql.GetQuestObjectives
  if not f then return {} end
  local ok, list = pcall(f, id)
  return ok and type(list) == "table" and list or {}
end

-- The log's title of a quest, or nil.
Quest.Title = title

-- A short text that changes when the quest does: complete or not, and how much of each objective is done. A change means a new place may be due.
function Quest.State(id)
  local parts = { tostring(id), complete(id) and "c" or "i" }
  for _, o in ipairs(objectives(id)) do parts[#parts + 1] = tostring(o.numFulfilled or (o.finished and 1) or 0) end
  return table.concat(parts, ":")
end

-- Is the objective that Questie names `name` already done in the log? An objective is done when a finished log line contains the name.
local function done(list, name)
  if type(name) ~= "string" or name == "" then return false end
  local lower = name:lower()
  for _, o in ipairs(list) do
    if o.finished and type(o.text) == "string" and o.text:lower():find(lower, 1, true) then return true end
  end
  return false
end

-- A place from Questie's database -------------------------------------------------------------------------------------------------------
local function distanceTo(p, map, px, py) return sqrt((p.x - px) ^ 2 + (p.y - py) ^ 2) end

-- The nearest of a list of world points to the player; points on the player's continent come first. Returns the point and how many were considered.
function Quest.Nearest(points, map, px, py)
  if type(points) ~= "table" then return nil, 0 end
  local best, bestD
  local here = {}
  for _, p in ipairs(points) do if type(p) == "table" and p.map == map then here[#here + 1] = p end end
  for _, p in ipairs(#here > 0 and here or points) do
    local d = (type(p) == "table" and map == p.map and GN.GoodXY(p.x, p.y)) and distanceTo(p, map, px, py) or 1e9
    if not bestD or d < bestD then best, bestD = p, d end
  end
  return best, #points
end

-- Every place Questie knows for a quest: the places of what is still to do, or the finishers when it is complete. Returns the world points (a list, empty when
-- there is none) and a word for what they are ("objective", "area" or "turn in").
function Quest.Points(id, isComplete)
  local points, name = {}, nil
  local f = QDB and QDB.Fit()
  if not f then return points end
  local lib = f.lib
  local function read(fn, ...) if type(fn) ~= "function" then return nil end local ok, v = pcall(fn, ...) if ok then return v end end
  if isComplete then
    local by = read(lib.Quest.finishedBy, id)
    if type(by) == "table" then
      for _, npc in ipairs(by[1] or {}) do QDB.NpcPoints(npc, points) end
      for _, obj in ipairs(by[2] or {}) do QDB.ObjectPoints(obj, points) end
      name = "turn in"
    end
  else
    local obj = read(lib.Quest.objectives, id)
    local log = objectives(id)
    if type(obj) == "table" then
      for _, o in ipairs(obj[1] or {}) do if not done(log, o[2]) then QDB.NpcPoints(o[1], points) end end
      for _, o in ipairs(obj[2] or {}) do if not done(log, o[2]) then QDB.ObjectPoints(o[1], points) end end
      for _, o in ipairs(obj[3] or {}) do
        if not done(log, o[2]) then
          local drops = read(lib.Item.npcDrops, o[1])
          for i, npc in ipairs(type(drops) == "table" and drops or {}) do if i <= 20 then QDB.NpcPoints(npc, points) end end
          local objs = read(lib.Item.objectDrops, o[1])
          for i, ob in ipairs(type(objs) == "table" and objs or {}) do if i <= 20 then QDB.ObjectPoints(ob, points) end end
        end
      end
      for _, o in ipairs(obj[5] or {}) do
        if not done(log, o[3]) then
          for _, npc in ipairs(type(o[1]) == "table" and o[1] or {}) do QDB.NpcPoints(npc, points) end
          if type(o[2]) == "number" then QDB.NpcPoints(o[2], points) end -- the credit's own creature
        end
      end
      name = "objective"
    end
    if #points == 0 then
      local trig = read(lib.Quest.triggerEnd, id) -- "go there" objectives: { text, spawn list }
      if type(trig) == "table" then QDB.Points(trig[2], points); name = "area" end
    end
  end
  return points, name
end

-- Where a place came from, in words for chat (English here, translated when it is said).
local FOUND = { objective = LocKey("Questie objective"), area = LocKey("Questie area"), ["turn in"] = LocKey("Questie turn in") }

function Quest.FromQuestie(id, isComplete, map, px, py)
  if not (QDB and QDB.Fit()) then return nil, L["no Questie data"] end
  local points, name = Quest.Points(id, isComplete)
  if #points == 0 then return nil, L["Questie has no place for it"] end
  local p = Quest.Nearest(points, map, px, py)
  return { map = p.map, x = p.x, y = p.y, how = FOUND[name] or "Questie" }
end

-- A place from the client ---------------------------------------------------------------------------------------------------------------------
local function pointOk(u, v) return type(u) == "number" and type(v) == "number" and GN.Finite(u) and GN.Finite(v) and u >= 0 and u <= 1 and v >= 0 and v <= 1 end

function Quest.FromClient(id, isComplete)
  local function mapOf(ignoreWaypoint)
    local gm = GN.Global("GetQuestUiMapID")
    if not gm then return nil end
    local ok, m = pcall(gm, id, ignoreWaypoint)
    return ok and type(m) == "number" and m > 0 and m or nil
  end
  local ui = mapOf(true) or mapOf(false)
  local waypoint
  local ql = GN.Global("C_QuestLog")
  if ql and ql.GetNextWaypoint then
    local ok, m, x, y = pcall(ql.GetNextWaypoint, id)
    if ok and type(m) == "number" and m > 0 and pointOk(x, y) then waypoint = { ui = m, x = x, y = y } end
  end
  local destination, start
  local function ask(mapId)
    if not (mapId and ql and ql.GetQuestsOnMap) then return false end
    local ok, pois = pcall(ql.GetQuestsOnMap, mapId)
    if not (ok and type(pois) == "table") then return false end
    local found = false
    for _, poi in ipairs(pois) do
      if poi.questID == id and pointOk(poi.x, poi.y) then
        found = true
        if not poi.isQuestStart then destination = { ui = mapId, x = poi.x, y = poi.y }; return true end
        start = start or { ui = mapId, x = poi.x, y = poi.y }
      end
    end
    return found
  end
  if not ask(ui) then
    local okHere, here = pcall(C_Map.GetBestMapForUnit, "player")
    if okHere and here and here ~= ui then ask(here) end
  end
  -- as the client's own quest pins: a waypoint (a door, a zone edge) leads while the quest is open; a finished quest prefers its turn-in pin
  local at = (waypoint and (not isComplete or not destination)) and waypoint or destination or start
  if not at then return nil, L["the client has no place for it"] end
  local map, x, y = GN.World(at.ui, at.x, at.y)
  if not (map and GN.GoodXY(x, y)) then return nil, L["the client has no world position for it"] end
  return { map = map, x = x, y = y, how = waypoint and at == waypoint and LocKey("client waypoint") or LocKey("client pin") }
end

-- Resolves where a quest goes: { map, x, y, title, how } or nil and a reason.
function Quest.Resolve(id, source)
  source = source or Quest.Source()
  local map, px, py = GN.PlayerWorld()
  local isComplete = complete(id)
  local pt, why
  if source ~= "questie" then pt, why = Quest.FromClient(id, isComplete) end
  if not pt and source ~= "native" then pt, why = Quest.FromQuestie(id, isComplete, map, px or 0, py or 0) end
  if not pt then return nil, why or L["no place"] end
  -- (saved with the destination and read by the beacon, so it is kept in English; Goals.ShownTitle translates it)
  pt.title = title(id) and (isComplete and (title(id) .. " (turn in)") or title(id)) or ("quest " .. id)
  return pt
end

-- Following -------------------------------------------------------------------------------------------------------------------------------------
local st = { id = nil, key = nil, running = false, suppress = nil, retryAt = 0, said = nil, seen = nil, looked = false }
Quest.state = st


-- Starts the route to the focused quest. force ignores a stop or an arrival (the command), and returns true or false and a sentence.
function Quest.Go(id, force)
  local pt, why = Quest.Resolve(id)
  if not pt then return false, why end
  local ok, err = Nav.GoTo(pt.map, pt.x, pt.y, nil, "quest")
  if not ok then return false, string.format(L["cannot route there: %s"], tostring(err)) end
  if Nav.dest then Nav.dest.questID = id end
  if GN.Goals and GN.Goals.Decorate then GN.Goals.Decorate(pt.title, Quest.ARRIVE) end
  st.id, st.key, st.running, st.suppress = id, Quest.State(id), true, nil
  return true, pt
end

-- One look at the focus. Cheap when nothing changed.
function Quest.Step()
  local d = Nav.dest
  local id = Quest.Focused()
  -- a quest focused just now (another one than at the last look, or one after none) is the newest thing the player asked for, so it replaces a pin, a /way or a
  -- trip that leads; the first look after login only notes the focus, so a goal restored from before a /reload is not replaced by a focus left over
  local changed = st.looked and id ~= nil and id ~= st.seen
  st.seen, st.looked = id, true
  -- a quest route that has ended: by arriving, by /gn stop, or because another goal took over
  if st.running and not (d and d.src == "quest" and d.questID == st.id) then
    st.running = false
    if not d then st.suppress = { id = st.id, key = st.key } end -- ended with nothing else set: stay quiet until the quest changes
  end
  if not Quest.On() or (GN.Restricted and GN.Restricted()) or GN.IsGhost() then return end
  if d and d.src ~= "quest" and not changed then return end -- a pin, a /way, a corpse run or a trip leads until another quest is focused
  if not d then -- a goal saved before a /reload is put back by Nav a moment after login; until then it still leads
    local saved = GN.DB().dest
    if type(saved) == "table" and saved.src ~= "quest" and not changed then return end
  end
  if not id then
    if d and d.src == "quest" then P("quest: no quest is focused any more; the route is stopped"); Nav.Stop(true) end
    st.id, st.key, st.suppress, st.running = nil, nil, nil, false
    return
  end
  local key = Quest.State(id)
  if d and d.src == "quest" and not st.running and not st.id then
    d.questID = id -- a route restored after /reload: take it over instead of starting it again
    st.id, st.key, st.running = id, key, true
    return
  end
  if st.suppress and st.suppress.id == id and st.suppress.key == key then return end
  if st.suppress and (st.suppress.id ~= id or st.suppress.key ~= key) then st.suppress = nil end
  if st.running and st.id == id and st.key == key then return end
  local now = GetTime()
  if now < st.retryAt then return end
  local pt, why = Quest.Resolve(id)
  if not pt then
    st.retryAt = now + Quest.RETRY
    if st.said ~= id then st.said = id; P("quest: no place for %s: %s", title(id) or string.format(L["quest %s"], id), tostring(why)) end
    return
  end
  if st.running and d and d.map == pt.map and (d.x - pt.x) ^ 2 + (d.y - pt.y) ^ 2 <= Quest.SAME_SPOT ^ 2 then
    st.key = key -- the quest moved on but the place did not: keep the route being walked
    if GN.Goals then GN.Goals.Decorate(pt.title, Quest.ARRIVE) end
    return
  end
  local ok, err = Nav.GoTo(pt.map, pt.x, pt.y, nil, "quest")
  if not ok then st.retryAt = now + Quest.RETRY; return end
  if Nav.dest then Nav.dest.questID = id end
  if GN.Goals and GN.Goals.Decorate then GN.Goals.Decorate(pt.title, Quest.ARRIVE) end
  st.id, st.key, st.running, st.said = id, key, true, nil
  P("quest: routing to %s (%s; /gn stop to cancel, /gn quest off to stop this)", GN.Goals.ShownTitle(pt.title), L[pt.how])
end

local acc = 0
if CreateFrame then
  local f = CreateFrame("Frame")
  f:SetScript("OnUpdate", GN.Timed("quest focus", function(_, dt)
    acc = acc + dt
    if acc < Quest.EVERY then return end
    acc = 0
    Quest.Step()
  end))
end
