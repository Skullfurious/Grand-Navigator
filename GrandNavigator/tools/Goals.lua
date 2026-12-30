-- Grand Navigator goals: where a route can be asked to go besides the map pin and the bar.
--   /gn way [zone] x y [title]   a place by zone name and map coordinates, in the common /way form
--   /gn corpse                   your corpse, with an automatic route when you release as a ghost
--   /gn arrive [yards]           how close counts as arrived (5 to 50)
--   /gn tolerance [yards]        how far off the drawn line before the route is planned again (5 to 100)
-- Nothing in here searches: every goal ends in Nav.GoTo, so it is planned, followed and repaired like a pin is.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local Nav = GN.Nav
local floor, min, max = math.floor, math.min, math.max
local P = function(...) GN.Print(...) end

local Goals = {}
GN.Goals = Goals

Goals.ARRIVE_MIN, Goals.ARRIVE_MAX, Goals.ARRIVE_DEFAULT = 5, 50, 10
Goals.OFF_MIN, Goals.OFF_MAX, Goals.OFF_DEFAULT = 5, 100, 8
Goals.CORPSE_ARRIVE = 30   -- a corpse can be reclaimed from about 40 yards: arriving at 30 leaves room for the walk-up
Goals.SAME_SPOT = 20       -- a /way to within this many yards of the goal being followed only renames it
Goals.NPC_CLEAR_RANGE = 80 -- yards within which talking to the matching target NPC clears the active destination

local function clamp(v, lo, hi) return max(lo, min(hi, v)) end

-- Settings -------------------------------------------------------------------------------------------------------------------------
-- Saved in GrandNavigatorDB.opts; a value equal to the default is not saved, so an add-on update that moves a default reaches everyone who never changed it.
function Goals.SetArrive(v)
  v = tonumber(v)
  if not (v and GN.Finite(v)) then return false, LocKey("not a number") end
  v = clamp(floor(v + 0.5), Goals.ARRIVE_MIN, Goals.ARRIVE_MAX)
  local db = GN.DB()
  db.opts.arrive = v ~= Goals.ARRIVE_DEFAULT and v or nil
  Nav.ARRIVE = v
  return true, v
end

function Goals.SetTolerance(v)
  v = tonumber(v)
  if not (v and GN.Finite(v)) then return false, LocKey("not a number") end
  v = clamp(floor(v + 0.5), Goals.OFF_MIN, Goals.OFF_MAX)
  local db = GN.DB()
  db.opts.tolerance = v ~= Goals.OFF_DEFAULT and v or nil
  Nav.OFF = v
  return true, v
end

function Goals.CorpseAuto() return GN.DB().opts.corpseAuto ~= false end
function Goals.SetCorpseAuto(on)
  if on == false then GN.DB().opts.corpseAuto = false else GN.DB().opts.corpseAuto = nil end
  return Goals.CorpseAuto()
end

-- Whether a loose corpse-walk path from the nearest graveyard is slowly pre-calculated in the background while alive (default on).
function Goals.CorpsePrepOn() return GN.DB().opts.corpsePrep ~= false end
function Goals.SetCorpsePrep(on)
  if on == false then GN.DB().opts.corpsePrep = false; Goals.CancelCorpsePrep() else GN.DB().opts.corpsePrep = nil end
  return Goals.CorpsePrepOn()
end

-- Puts the saved settings in force (login, and the tests after they change something).
function Goals.Apply()
  local o = GN.DB().opts
  local a, t = tonumber(o.arrive), tonumber(o.tolerance)
  Nav.ARRIVE = (a and GN.Finite(a)) and clamp(floor(a + 0.5), Goals.ARRIVE_MIN, Goals.ARRIVE_MAX) or Goals.ARRIVE_DEFAULT
  Nav.OFF = (t and GN.Finite(t)) and clamp(floor(t + 0.5), Goals.OFF_MIN, Goals.OFF_MAX) or Goals.OFF_DEFAULT
end

-- /way ------------------------------------------------------------------------------------------------------------------------------
-- "[zone words] x y [title words]": the first two numbers in a row are the coordinates (0 to 100, as the game shows them), the words before are
-- the zone, the words after are the title. A comma may separate the numbers. Returns { zone = text or nil, x =, y =, title = text or nil }, or
-- nil and the reason.
function Goals.ParseWay(text)
  text = (tostring(text or ""):gsub("(%d),%s*(%d)", "%1 %2"):gsub("[%c|]", " "))
  local words = {}
  for w in text:gmatch("%S+") do words[#words + 1] = w end
  for i = 1, #words - 1 do
    local x, y = tonumber(words[i]), tonumber(words[i + 1])
    if x and y and GN.GoodNumber(x) and GN.GoodNumber(y) then
      if x < 0 or x > 100 or y < 0 or y > 100 then return nil, LocKey("coordinates run from 0 to 100") end
      local zone = table.concat(words, " ", 1, i - 1)
      local title = table.concat(words, " ", i + 2)
      return { zone = zone ~= "" and zone or nil, x = x, y = y, title = title ~= "" and title:sub(1, 60) or nil }
    end
  end
  return nil, "no coordinates"
end

-- Zone names as the game spells them, found by asking the client about every map once. Map types: 3 zone, 4 dungeon, 5 micro (a part of a city).
local zoneIndex
local MAP_ID_MAX = 3500
local TYPE_RANK = { [3] = 1, [4] = 2, [5] = 3, [2] = 4 }
function Goals.ForgetZones() zoneIndex = nil end
local function buildZones()
  zoneIndex = {}
  if not (C_Map and C_Map.GetMapInfo) then return end
  for id = 1, MAP_ID_MAX do
    local ok, info = pcall(C_Map.GetMapInfo, id)
    if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
      local rank = TYPE_RANK[info.mapType]
      if rank then
        local key = info.name:lower()
        local old = zoneIndex[key]
        if not old or rank < old.rank then zoneIndex[key] = { id = id, rank = rank, name = info.name } end
      end
    end
  end
end

-- The map for a zone name: an exact name wins, then a name that starts with the words, then one that contains them. Several matches of the same
-- kind are refused (nil, "ambiguous", names) so a goal is never set in the wrong zone.
function Goals.ZoneMap(name)
  name = tostring(name or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  if name == "" then return nil, "no name" end
  if not zoneIndex then buildZones() end
  if zoneIndex[name] then return zoneIndex[name].id, zoneIndex[name].name end
  for _, test in ipairs({ function(k) return k:sub(1, #name) == name end, function(k) return k:find(name, 1, true) ~= nil end }) do
    local hits = {}
    for k, v in pairs(zoneIndex) do if test(k) then hits[#hits + 1] = v end end
    if #hits == 1 then return hits[1].id, hits[1].name end
    if #hits > 1 then
      table.sort(hits, function(a, b) return a.name < b.name end)
      local names = {}
      for i = 1, min(#hits, 5) do names[#names + 1] = hits[i].name end
      return nil, "ambiguous", names
    end
  end
  return nil, "unknown zone"
end

-- Sets the goal: zone words (or the zone you stand in), map coordinates and a title. Returns true, or false and a sentence.
function Goals.Way(text)
  local r, why = Goals.ParseWay(text)
  if not r then
    if why == "no coordinates" then
      return false, L["usage: /gn way [zone] x y [title]   e.g. /gn way Elwynn Forest 42.1 65.8 Goldshire   (no zone: the zone you are in)"]
    end
    return false, L[why]
  end
  local zone, x, y, title = r.zone, r.x, r.y, r.title
  local ui, name
  if zone then
    local names
    ui, name, names = Goals.ZoneMap(zone)
    if not ui then
      if name == "ambiguous" then return false, format(L["'%s' fits several zones: %s"], zone, table.concat(names, ", ")) end
      return false, format(L["no zone called '%s'"], zone)
    end
  else
    local ok, here = pcall(C_Map.GetBestMapForUnit, "player")
    if not (ok and here) then return false, L["no zone given and the client cannot say where you are"] end
    ui = here
    local okI, info = pcall(C_Map.GetMapInfo, here)
    name = okI and info and info.name or nil
  end
  local map, wx, wy = GN.World(ui, x / 100, y / 100)
  if not map then return false, format(L["the client has no world position for %s %.1f, %.1f"], tostring(name or ui), x, y) end
  if not GN.GoodXY(wx, wy) then return false, L["that place is outside the world"] end
  local d = Nav.dest
  local label = title or (name and format("%s %.1f, %.1f", name, x, y)) or format("%.1f, %.1f", x, y)
  if d and d.src == "way" and d.map == map and (d.x - wx) ^ 2 + (d.y - wy) ^ 2 <= Goals.SAME_SPOT ^ 2 then
    Goals.Decorate(label, d.arrive) -- the same place again: keep the route being followed
    return true, label, "same"
  end
  local ok, err = Nav.GoTo(map, wx, wy, nil, "way")
  if not ok then return false, format(L["cannot route there: %s"], tostring(err)) end
  Goals.Decorate(label, nil)
  return true, label
end

-- Tracker ----------------------------------------------------------------------------------------------------------------------------
-- One line under the action bar while a route is followed: the title (if the goal has one), the yards of line left and the time at your speed.
-- A trip is followed by its own line (Transport.StatusText), so this one stays quiet then.
function Goals.TrackerOn() return GN.DB().opts.tracker ~= false end
function Goals.SetTracker(on)
  if on == false then GN.DB().opts.tracker = false else GN.DB().opts.tracker = nil end
  return Goals.TrackerOn()
end

-- Yards a second: the run speed the client reports (a mount raises it), else the 7 of a character on foot.
Goals.FOOT_SPEED = 7
function Goals.Speed()
  local gus = GN.Global("GetUnitSpeed")
  if gus then
    local ok, _, run = pcall(gus, "player")
    if ok and type(run) == "number" and GN.Finite(run) and run >= 1 and run <= 60 then return run end
  end
  return Goals.FOOT_SPEED
end

-- 75 seconds is "1:15", 3725 seconds "1:02:05"; anything that is not a time is "?".
function Goals.Clock(seconds)
  if type(seconds) ~= "number" or not GN.Finite(seconds) or seconds < 0 or seconds > 359999 then return "?" end -- (%d raises for a number too big for an integer)
  seconds = floor(seconds + 0.5)
  if seconds >= 3600 then return format("%d:%02d:%02d", floor(seconds / 3600), floor(seconds % 3600 / 60), seconds % 60) end
  return format("%d:%02d", floor(seconds / 60), seconds % 60)
end

local trackCache, trackAt = nil, -1
function Goals.TrackerText()
  local now = GetTime()
  if now - trackAt < 0.5 then return trackCache end
  trackAt, trackCache = now, nil
  local d = Nav.dest
  if not (d and Goals.TrackerOn()) then return nil end
  if GN.Transport and GN.Transport.Following and GN.Transport.Following() then return nil end
  local r = GN.lastRoute
  if not (r and r.ok and type(r.length) == "number" and GN.Finite(r.length) and r.map == d.map) then return nil end
  local left = r.length
  local text = format(L["%d yd, about %s"], floor(left + 0.5), Goals.Clock(left / Goals.Speed()))
  if type(d.title) == "string" and d.title ~= "" then text = Goals.ShownTitle(d.title) .. ": " .. text end
  if type(r.partial) == "number" and r.partial >= 1 then text = text .. format(L[" (ends %d yd short)"], floor(r.partial + 0.5)) end
  trackCache = text
  return text
end

-- A goal's title as the player reads it. Titles are saved and compared, so the ones Grand Navigator makes itself are kept in English: "your corpse",
-- "<quest> (turn in)" and "quest <id>". Any other title is a name and stays as it is.
Goals.CORPSE_TITLE = LocKey("your corpse")
function Goals.ShownTitle(title)
  if type(title) ~= "string" then return tostring(title) end
  if title == Goals.CORPSE_TITLE then return L[title] end
  local quest = title:match("^(.*) %(turn in%)$")
  if quest then return format(L["%s (turn in)"], quest) end
  local id = title:match("^quest (%d+)$")
  if id then return format(L["quest %s"], id) end
  return title
end

-- A goal's title, arrival distance and optional target NPC metadata also go into the saved destination, so a /reload carries on with them.
function Goals.Decorate(title, arrive, meta)
  if type(title) ~= "string" then title = nil end
  if type(arrive) ~= "number" or not GN.Finite(arrive) then arrive = nil end
  local hasMeta = type(meta) == "table"
  local npcId, npcName
  if hasMeta then
    if type(meta.npcId) == "number" and GN.Finite(meta.npcId) and meta.npcId > 0 and floor(meta.npcId) == meta.npcId then
      npcId = meta.npcId
    end
    if type(meta.npcName) == "string" then
      local n = meta.npcName:gsub("[%c|]", ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 60)
      if n ~= "" then npcName = n end
    end
  end
  for _, d in ipairs({ Nav.dest or false, GN.DB().dest or false }) do
    if d then
      d.title, d.arrive = title, arrive
      if hasMeta then d.npcId, d.npcName = npcId, npcName end
    end
  end
end

-- Puts back what a saved destination carried (title, arrival distance, target NPC metadata) after a /reload; damaged values are dropped.
function Goals.Restore(saved)
  if type(saved) ~= "table" then return end
  local title = type(saved.title) == "string" and saved.title:gsub("[%c|]", ""):sub(1, 60) or nil
  if title == "" then title = nil end
  local arrive = type(saved.arrive) == "number" and GN.Finite(saved.arrive) and clamp(saved.arrive, Goals.ARRIVE_MIN, Goals.ARRIVE_MAX + 0) or nil
  if saved.src == "corpse" then arrive = arrive or Goals.CORPSE_ARRIVE end
  local meta
  if saved.npcId ~= nil or saved.npcName ~= nil then meta = { npcId = saved.npcId, npcName = saved.npcName } end
  if title or arrive or meta then Goals.Decorate(title, arrive, meta) end
end

-- NPC interaction auto-clear ---------------------------------------------------------------------------------------------------------
local function isSecret(v)
  return (GN.Env and GN.Env.secret and GN.Env.secret(v)) or (issecretvalue ~= nil and issecretvalue(v) == true)
end

-- Normalizes an NPC name for matching (strips formatting, trailing <Subtitle>, and outer whitespace, lowercased).
local function cleanNpcName(name)
  if type(name) ~= "string" then return nil end
  name = name:gsub("[%c|]", ""):gsub("%s*<[^>]+>%s*$", ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  return name ~= "" and name or nil
end

-- Safely inspects the currently interacted NPC unit ("npc", then "questnpc") and returns creatureId, name (either may be nil).
function Goals.InteractedNpc()
  local unitExists = GN.Global("UnitExists")
  local unitGUID = GN.Global("UnitGUID")
  local unitName = GN.Global("UnitName")
  if not unitExists then return nil, nil end
  for _, unit in ipairs({ "npc", "questnpc" }) do
    local okE, exists = pcall(unitExists, unit)
    if okE and not isSecret(exists) and exists then
      local id, name
      if unitGUID then
        local okG, guid = pcall(unitGUID, unit)
        if okG and not isSecret(guid) and type(guid) == "string" then
          if GN.Anchors and GN.Anchors.NpcId then
            id = GN.Anchors.NpcId(guid)
          else
            local kind, _, _, _, _, cid = strsplit("-", guid)
            if kind == "Creature" or kind == "Vehicle" then id = tonumber(cid) end
          end
        end
      end
      if unitName then
        local okN, raw = pcall(unitName, unit)
        if okN and not isSecret(raw) and type(raw) == "string" and raw ~= "" then name = raw end
      end
      if id or name then return id, name end
    end
  end
  return nil, nil
end

-- Clears the active destination when the player talks to the target NPC (matching creature ID or name within NPC_CLEAR_RANGE).
function Goals.OnNpcInteract()
  local d = Nav.dest
  if not d or d.src == "quest" or d.src == "corpse" or d.src == "trip" then return false end
  local wantId = type(d.npcId) == "number" and GN.Finite(d.npcId) and d.npcId or nil
  local wantName = cleanNpcName(d.npcName or d.title)
  if not wantId and not wantName then return false end
  local id, name = Goals.InteractedNpc()
  if not id and not name then return false end
  local map, px, py = GN.PlayerWorld()
  if map then
    if map ~= d.map then return false end
    if GN.GoodXY(px, py) and (d.x - px) ^ 2 + (d.y - py) ^ 2 > Goals.NPC_CLEAR_RANGE ^ 2 then return false end
  end
  local matched = false
  if wantId then
    if id then
      matched = (id == wantId)
    elseif wantName and name then
      matched = (cleanNpcName(name) == wantName)
    end
  elseif wantName and name then
    matched = (cleanNpcName(name) == wantName)
  end
  if not matched then return false end
  P("autopath: arrived")
  GN.Log("nav", { event = "arrived_npc", map = d.map, npcId = id, npcName = name })
  GN.API.Fire("arrived")
  Nav.Stop(true)
  return true
end

for _, e in ipairs({
  "GOSSIP_SHOW", "MERCHANT_SHOW", "TRAINER_SHOW",
  "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
  "TAXIMAP_OPENED", "BANKFRAME_OPENED", "AUCTION_HOUSE_SHOW", "PET_STABLE_SHOW", "MAIL_SHOW",
}) do
  GN.On(e, function() Goals.OnNpcInteract() end)
end

-- Dungeon entrances -----------------------------------------------------------------------------------------------------------------
-- Inside an instance the client gives no outdoor position, so the spot you were last outside is kept and saved as the way back in
-- (GrandNavigatorDB.entrance). A summon or teleport into an instance saves where you left from, so the client's corpse marker always comes first.
local outside = nil

function Goals.TrackOutside()
  if GN.Env.inInstance() or GN.IsGhost() then return end
  local map, x, y = GN.PlayerWorld()
  if map and GN.GoodXY(x, y) then outside = { map = map, x = x, y = y } end
end

function Goals.EnteredWorld()
  if GN.Env.inInstance() and outside then GN.DB().entrance = outside end
end

function Goals.Entrance()
  local db = GN.DB()
  local e = db.diedInside and db.entrance
  if type(e) == "table" and type(e.map) == "number" and GN.GoodXY(e.x, e.y) then return e.map, e.x, e.y end
end

-- Corpse ----------------------------------------------------------------------------------------------------------------------------
-- The corpse as a world point (map, x, y), or nil, reason. Asks the client for the corpse on the map you are on and, failing that, on that
-- map's parent maps (a continent map shows the corpse of a ghost who stands in another zone).
function Goals.CorpsePoint()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil, "no map API" end
  local okM, ui = pcall(C_Map.GetBestMapForUnit, "player")
  if not (okM and ui) then return nil, "the client cannot say where you are" end
  local tried = {}
  local function try(id)
    if not id or tried[id] then return nil end
    tried[id] = true
    local cdi = GN.Global("C_DeathInfo")
    local fn = cdi and cdi.GetCorpseMapPosition
    local ok, pos = false, nil
    if fn then ok, pos = pcall(fn, id) end
    if ok and pos then
      local ok2, u, v = pcall(pos.GetXY, pos)
      if ok2 and type(u) == "number" and type(v) == "number" and (u ~= 0 or v ~= 0) then return GN.World(id, u, v) end
    end
  end
  local map, x, y = try(ui)
  if not map and C_Map.GetMapInfo then
    local id, hops = ui, 0
    while id and hops < 4 do
      local okI, info = pcall(C_Map.GetMapInfo, id)
      id = okI and info and info.parentMapID or nil
      hops = hops + 1
      map, x, y = try(id)
      if map then break end
    end
  end
  if not map and GN.IsGhost() then map, x, y = Goals.Entrance() end -- died in an instance and no marker: back to the way in
  if not map then return nil, "no corpse on this map" end
  return map, x, y
end

-- Loose background corpse-walk pre-caching ------------------------------------------------------------------------------------------
-- While alive and moving around the open world, a slow low-priority job (GN.RunLow, 0.5 ms slice, weighted loose A*) pre-computes
-- a rough route from the nearest known graveyard/Spirit Healer to the player's area. On death/release, switching to that cached path
-- is instant (< 1 ms) instead of waiting several seconds for a cold continent search from the graveyard.
Goals.CORPSE_PREP_EVERY = 10     -- seconds between background freshness checks
Goals.CORPSE_PREP_MOVE = 90      -- yards moved before refreshing the loose cached path
Goals.CORPSE_PREP_MATCH = 160    -- yards tolerance for matching graveyard start and corpse end on release
Goals.CORPSE_PREP_HWEIGHT = 1.25 -- weighted heuristic: 3x-5x fewer expansions, loose enough to stay cheap
local GY_DEDUP_YD = 60
local GY_MAX_PER_MAP = 64

local corpsePrepJob = nil
local corpseCache = nil -- { map, gx, gy, tx, ty, route, at }
local deathSpot = nil   -- { map, x, y, z, at }

function Goals.CorpseCache() return corpseCache end
function Goals.CancelCorpsePrep()
  if corpsePrepJob then GN.Cancel(corpsePrepJob); corpsePrepJob = nil end
end

-- Records a graveyard spawn location learned when releasing as a ghost (works on every map, including custom zones without QuestieDB).
function Goals.RecordGraveyard(map, x, y)
  if type(map) ~= "number" or not GN.GoodXY(x, y) then return false end
  local db = GN.DB()
  db.graveyards = db.graveyards or {}
  local list = db.graveyards[map]
  if not list then list = {}; db.graveyards[map] = list end
  for i = 1, #list do
    local g = list[i]
    if (g[1] - x) ^ 2 + (g[2] - y) ^ 2 <= GY_DEDUP_YD * GY_DEDUP_YD then return false end
  end
  list[#list + 1] = { floor(x + 0.5), floor(y + 0.5) }
  while #list > GY_MAX_PER_MAP do table.remove(list, 1) end
  return true
end

-- Nearest known graveyard/Spirit Healer on `map` within 2500 yd of (x, y), from learned graveyards and Services (QuestieDB).
function Goals.NearestGraveyard(map, x, y)
  if type(map) ~= "number" or not GN.GoodXY(x, y) then return nil end
  local best, bestD2 = nil, 2500 * 2500
  local gys = GN.DB().graveyards
  local list = gys and gys[map]
  if type(list) == "table" then
    for i = 1, #list do
      local g = list[i]
      if type(g) == "table" and GN.GoodXY(g[1], g[2]) then
        local dx, dy = g[1] - x, g[2] - y
        local d2 = dx * dx + dy * dy
        if d2 < bestD2 then best, bestD2 = { x = g[1], y = g[2], src = "learned" }, d2 end
      end
    end
  end
  if GN.Services and GN.Services.NearestSpirit then
    local sp = GN.Services.NearestSpirit(map, x, y)
    if sp and sp.dist * sp.dist < bestD2 then
      best, bestD2 = { x = sp.x, y = sp.y, name = sp.name, src = "spirit" }, sp.dist * sp.dist
    end
  end
  return best
end

-- Starts a slow, loose low-priority search from nearest graveyard -> (tx, ty). Safe to call periodically or on PLAYER_DEAD.
function Goals.CorpsePrepStep(forceMap, forceX, forceY)
  if not (Goals.CorpsePrepOn() and Goals.CorpseAuto()) then return false end
  if corpsePrepJob then return false end
  if not forceMap and (GN.Restricted and GN.Restricted() or GN.IsGhost()) then return false end
  if GN.Strained and GN.Strained() then return false end
  if not forceMap and GN.Busy and GN.Busy() then return false end
  if not forceMap and Nav and Nav.IsCarried and Nav.IsCarried() then return false end
  local map, tx, ty = forceMap, forceX, forceY
  if not map then map, tx, ty = GN.PlayerWorld() end
  if not (map and GN.GoodXY(tx, ty) and GN.Mesh and GN.Mesh.Has(map)) then return false end
  local gy = Goals.NearestGraveyard(map, tx, ty)
  if not gy then
    if GN.Services and GN.Services.WarmLow then GN.Services.WarmLow() end
    return false
  end
  local gdx, gdy = tx - gy.x, ty - gy.y
  if gdx * gdx + gdy * gdy < 50 * 50 then return false end -- standing right next to the graveyard: no pre-bake needed
  if corpseCache and corpseCache.map == map
    and (corpseCache.gx - gy.x) ^ 2 + (corpseCache.gy - gy.y) ^ 2 <= 40 * 40
    and (corpseCache.tx - tx) ^ 2 + (corpseCache.ty - ty) ^ 2 <= Goals.CORPSE_PREP_MOVE * Goals.CORPSE_PREP_MOVE then
    return false
  end
  local snapMap, snapGx, snapGy, snapTx, snapTy = map, gy.x, gy.y, tx, ty
  corpsePrepJob = GN.RunLow(function()
    GN.Mark("corpse prep")
    return GN.Search.Find(snapMap, { x = snapGx, y = snapGy }, { x = snapTx, y = snapTy }, {
      loose = true, hweight = Goals.CORPSE_PREP_HWEIGHT, single = true, steepUp = GN.Search.STEEP_UP, roads = false, comfort = 1,
      limit = 25000, maxMs = 2000,
    })
  end, function(ok, res)
    corpsePrepJob = nil
    if ok and res and res.ok and res.points and #res.points >= 2 then
      corpseCache = { map = snapMap, gx = snapGx, gy = snapGy, tx = snapTx, ty = snapTy, route = res, at = GetTime and GetTime() or 0 }
    end
  end)
  return true
end

local preCorpseDest = nil
local ghostYielded = false

function Goals.Corpse(quiet)
  local dead = GN.IsGhost() or (UnitIsDead and UnitIsDead("player") == true)
  local map, x, y = Goals.CorpsePoint()
  if not map then
    if not quiet then return false, dead and L["the client shows no corpse on this map"] or L["you are alive: there is no corpse to find"] end
    return false
  end
  -- Instant switch if a loose background corpse path covers this graveyard -> corpse pair.
  local pmap, px, py = GN.PlayerWorld()
  local c = corpseCache
  if c and c.map == map and pmap == map and GN.GoodXY(px, py) and Nav.UseCachedCorpse then
    local dStart = (c.gx - px) ^ 2 + (c.gy - py) ^ 2
    local dEnd = (c.tx - x) ^ 2 + (c.ty - y) ^ 2
    local lim2 = Goals.CORPSE_PREP_MATCH * Goals.CORPSE_PREP_MATCH
    if dStart <= lim2 and dEnd <= lim2 and Nav.UseCachedCorpse(map, x, y, c.route, px, py) then
      ghostYielded = false
      Goals.Decorate(Goals.CORPSE_TITLE, Goals.CORPSE_ARRIVE)
      return true, "cached"
    end
  end
  local ok, err = Nav.GoTo(map, x, y, nil, "corpse")
  if not ok then return false, format(L["cannot route there: %s"], tostring(err)) end
  ghostYielded = false
  Goals.Decorate(Goals.CORPSE_TITLE, Goals.CORPSE_ARRIVE)
  return true
end

-- Releasing at the graveyard makes you a ghost (PLAYER_ALIVE); the position is not always ready that moment, so the route is asked for quickly
-- when a pre-recorded loose path is warm (0.35 s) or after 1 s otherwise. Reaching the corpse takes priority over any pre-death map marker or
-- route; a suspended pin/waypoint is resumed once you are alive again unless you stopped or replaced the corpse route while dead.
local function ghostNow() return GN.IsGhost() end

-- Called by Nav.Stop when the player explicitly cancels a route; clears any suspended pre-death goal and yields auto-corpse for this death.
function Goals.OnManualStop()
  preCorpseDest = nil
  if ghostNow() then ghostYielded = true end
end

-- Called by Nav.GoTo when a non-corpse goal is explicitly started while already a ghost; yields auto-corpse for this death.
function Goals.OnGhostGoal()
  preCorpseDest = nil
  ghostYielded = true
end

-- Clears internal corpse-priority session state (used when alive and by offline tests).
function Goals.ResetCorpseState()
  preCorpseDest = nil
  ghostYielded = false
end

local function resumePreCorpse()
  local r = preCorpseDest
  preCorpseDest = nil
  if not r then return false end
  if r.src == "pin" or r.fromPin then
    local pin = GN.MapPin and GN.MapPin()
    if not (pin and pin.map == r.map and math.abs(pin.x - r.x) < 2 and math.abs(pin.y - r.y) < 2) then return false end
    local ok = Nav.GoTo(pin.map, pin.x, pin.y, nil, "pin")
    return ok == true
  end
  local pmap, px, py = GN.PlayerWorld()
  if not (pmap and pmap == r.map and GN.GoodXY(px, py)) then return false end
  local arrive = r.arrive or Nav.ARRIVE or Goals.ARRIVE_DEFAULT
  if (r.x - px) ^ 2 + (r.y - py) ^ 2 <= arrive * arrive then return false end
  local ok = Nav.GoTo(r.map, r.x, r.y, r.z, r.src)
  if ok and (r.title or r.arrive or r.npcId or r.npcName) then
    Goals.Decorate(r.title, r.arrive, (r.npcId or r.npcName) and { npcId = r.npcId, npcName = r.npcName } or nil)
  end
  return ok == true
end

local function autoCorpse(tries)
  if not Goals.CorpseAuto() or not ghostNow() or ghostYielded then return end
  local pmap, px, py = GN.PlayerWorld()
  if pmap and GN.GoodXY(px, py) then Goals.RecordGraveyard(pmap, px, py) end
  if Nav.dest and Nav.dest.src == "corpse" then return end
  local prev = Nav.dest
  if prev and prev.src ~= "quest" and prev.src ~= "corpse" then
    if prev.src == "pin" or Nav.fromPin then
      local pin = GN.MapPin and GN.MapPin()
      if pin then
        preCorpseDest = { map = pin.map, x = pin.x, y = pin.y, src = "pin", fromPin = true }
      else
        preCorpseDest = { map = prev.map, x = prev.x, y = prev.y, z = prev.z, src = prev.src, fromPin = Nav.fromPin or nil, title = prev.title, arrive = prev.arrive, npcId = prev.npcId, npcName = prev.npcName }
      end
    elseif prev.src ~= "trip" then
      preCorpseDest = { map = prev.map, x = prev.x, y = prev.y, z = prev.z, src = prev.src, title = prev.title, arrive = prev.arrive, npcId = prev.npcId, npcName = prev.npcName }
    end
  end
  if Nav.RememberPin then Nav.RememberPin() end
  local ok, mode = Goals.Corpse(true)
  if ok then
    if mode == "cached" then
      P("corpse: instant loose route ready to your body (/gn stop to cancel, /gn corpse auto off to stop this)")
    else
      P("corpse: routing to your body (/gn stop to cancel, /gn corpse auto off to stop this)")
    end
  elseif tries < 3 and GN.Global("C_Timer") and GN.Global("C_Timer").After then
    GN.Global("C_Timer").After(3, function() autoCorpse(tries + 1) end)
  else
    P("corpse: no route to your body: %s (/gn corpse tries again)", tostring(mode))
  end
end
function Goals.AutoCorpse() autoCorpse(0) end

local function onDead()
  ghostYielded = false
  GN.DB().diedInside = GN.Env.inInstance() and true or nil
  local map, px, py = GN.PlayerWorld()
  if map and GN.GoodXY(px, py) then
    deathSpot = { map = map, x = px, y = py, at = GetTime and GetTime() or 0 }
    -- Kick off a quiet background refresh right on the death screen before the player even clicks Release Spirit.
    Goals.CorpsePrepStep(map, px, py)
  end
end

local function onLife()
  if ghostNow() then
    local pmap, px, py = GN.PlayerWorld()
    if pmap and GN.GoodXY(px, py) then Goals.RecordGraveyard(pmap, px, py) end
    if Nav.RememberPin then Nav.RememberPin() end
    local ct = GN.Global("C_Timer")
    local delay = (corpseCache and corpseCache.map == (pmap or (deathSpot and deathSpot.map))) and 0.35 or 1
    if ct and ct.After then ct.After(delay, Goals.AutoCorpse) else Goals.AutoCorpse() end
  else
    ghostYielded = false
    if Nav.dest and Nav.dest.src == "corpse" then
      P("corpse: you are alive again")
      if not resumePreCorpse() then Nav.Stop(true) end
    else
      preCorpseDest = nil
    end
  end
end
-- Releasing inside a dungeon goes through a loading screen, where the requests made on PLAYER_ALIVE can all fail: ask again once the world is in.
local function onWorld()
  Goals.EnteredWorld()
  local ct = GN.Global("C_Timer")
  if GN.IsGhost() and ct and ct.After then ct.After(2, Goals.AutoCorpse) end
end
GN.On("PLAYER_LEAVING_WORLD", Goals.TrackOutside)
GN.On("PLAYER_ENTERING_WORLD", onWorld)
GN.On("PLAYER_DEAD", onDead)
GN.On("PLAYER_ALIVE", onLife)
GN.On("PLAYER_UNGHOST", onLife)
GN.On("PLAYER_REGEN_DISABLED", Goals.CancelCorpsePrep)

if CreateFrame then
  local prepAcc, outAcc = 0, 0
  local pf = CreateFrame("Frame")
  pf:SetScript("OnUpdate", GN.Timed("corpse prep check", function(_, dt)
    outAcc = outAcc + (dt or 0)
    if outAcc >= 1 then outAcc = 0; Goals.TrackOutside() end
    prepAcc = prepAcc + (dt or 0)
    if prepAcc < Goals.CORPSE_PREP_EVERY then return end
    prepAcc = 0
    Goals.CorpsePrepStep()
  end))
end

GN.On("PLAYER_LOGIN", Goals.Apply)

-- /way for those who have no other add-on using it (an add-on that already owns it keeps it).
GN.On("PLAYER_LOGIN", function()
  if SlashCmdList and not SlashCmdList["GRANDNAVIGATORWAY"] then
    local taken = false
    for key in pairs(SlashCmdList) do
      local i = 1
      local word = _G["SLASH_" .. key .. i]
      while word do
        if word:lower() == "/way" then taken = true end
        i = i + 1
        word = _G["SLASH_" .. key .. i]
      end
    end
    if not taken then
      SLASH_GRANDNAVIGATORWAY1 = "/way"
      SlashCmdList["GRANDNAVIGATORWAY"] = function(msg) GN.Cmd("way " .. (msg or "")) end
    end
  end
end)

-- Key bindings --------------------------------------------------------------------------------------------------------------------------
-- Key Bindings > AddOns > Grand Navigator (Bindings.xml calls GrandNavigator_Binding with one of these words).
-- (the names are read by the client from globals, so they are written again after a change of language)
local function nameBindings()
  BINDING_NAME_GRANDNAVIGATOR_STOP = L["Grand Navigator: stop the route"]
  BINDING_NAME_GRANDNAVIGATOR_PIN = L["Grand Navigator: route to the map pin"]
  BINDING_NAME_GRANDNAVIGATOR_CORPSE = L["Grand Navigator: route to your corpse"]
  BINDING_NAME_GRANDNAVIGATOR_STYLE = L["Grand Navigator: next route style"]
  BINDING_NAME_GRANDNAVIGATOR_TRACKER = L["Grand Navigator: show or hide the distance line"]
end
nameBindings()
GN.OnLocaleChange(nameBindings)
Goals.BINDINGS = { stop = "stop", pin = "go", corpse = "corpse", style = "style next" }
function GrandNavigator_Binding(word)
  if word == "tracker" then
    GN.Cmd("tracker " .. (Goals.TrackerOn() and "off" or "on"))
  elseif Goals.BINDINGS[word] then
    GN.Cmd(Goals.BINDINGS[word])
  end
end
