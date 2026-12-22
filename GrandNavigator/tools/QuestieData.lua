-- Grand Navigator: QuestieDB as a source of places. Questie's database (the add-on QuestieDB, read through its public library LibQuestieDB, contract 2) knows where
-- quest givers, quest objectives and service NPCs stand. Nothing is copied: it is read while the game runs, and every part is checked before it is used, so a
-- QuestieDB that is missing, still starting or not the version this was written for gives nil and a reason instead of an error.
-- The library is asked for with GetLibQuestieDB(contract, addon name), as QuestieDB's docs/api.md asks; the LibQuestieDB global is read only when that
-- function does not exist (a QuestieDB from before contract 6). A refused contract does not fall back to the global.
-- Spawns are listed by area id with coordinates in percent of the area's map; the area is turned into a map the game knows with QuestieDB's own tables
-- (areaIdToUiMapId and subZoneToParentZone, each with its override), as Shortest Path Forever reads them, and the point into the world with GN.World.

local GN = GrandNavigator
local QDB = {}
GN.QDB = QDB

QDB.CONTRACT = 6         -- asked for through GetLibQuestieDB
QDB.OLD_CONTRACT = 2     -- checked on the global of a QuestieDB without that function
QDB.MAX_POINTS = 400     -- the most points taken from one entity

-- A zone table QuestieDB keeps as Lua source; nil when it does not read as a table.
local function tableFrom(source)
  if type(source) == "table" then return source end
  local chunk = type(source) == "string" and loadstring(source)
  if not chunk then return nil end
  if setfenv then setfenv(chunk, {}) end
  local ok, value = pcall(chunk)
  return ok and type(value) == "table" and value or nil
end
QDB.TableFrom = tableFrom

local fit
function QDB.Forget() fit = nil end

-- The library, or nil and "missing" or "failed".
local function library()
  local get = GN.Global("GetLibQuestieDB")
  if type(get) == "function" then
    local ok, lib = pcall(get, QDB.CONTRACT, "GrandNavigator")
    if ok and type(lib) == "table" then return lib end
    return nil, "failed" -- refused: QuestieDB tells the player what to update
  end
  local lib = GN.Global("LibQuestieDB")
  if lib == nil then return nil, "missing" end
  if type(lib) ~= "table" or type(lib.RequireContract) ~= "function" then return nil, "failed" end
  local ok, fits = pcall(lib.RequireContract, QDB.OLD_CONTRACT)
  if not (ok and fits) then return nil, "failed" end
  return lib
end

-- QuestieDB as this file reads it, or nil and "missing" (not installed), "waiting" (Questie has not finished starting) or "failed" (not the version this fits).
function QDB.Fit()
  if fit then return fit end
  local Q = GN.Global("Questie")
  if type(Q) == "table" and type(Q.API) == "table" and Q.API.isReady == false then return nil, "waiting" end -- Questie's corrections change what the database says
  local lib, why = library()
  if not lib then return nil, why end
  local support = lib.Support
  local zoneDB
  if type(support) == "table" and type(support.Get) == "function" then
    local ok2, got = pcall(support.Get, "ZoneDB")
    zoneDB = ok2 and got or nil
  end
  local private = type(zoneDB) == "table" and zoneDB.private
  if type(private) ~= "table" then return nil, "failed" end
  local area, parent = tableFrom(private.areaIdToUiMapId), tableFrom(private.subZoneToParentZone)
  local flags = type(lib.Enum) == "table" and lib.Enum.npcFlags
  if not (area and parent and type(flags) == "table") then return nil, "failed" end
  for _, name in ipairs({ "Quest", "Npc", "Object", "Item" }) do
    if type(lib[name]) ~= "table" then return nil, "failed" end
  end
  if type(lib.Npc.GetAllIds) ~= "function" or type(lib.Npc.spawns) ~= "function" then return nil, "failed" end
  fit = {
    lib = lib, flags = flags, area = area, parent = parent,
    areaOver = tableFrom(private.areaIdToUiMapIdOverride) or {}, parentOver = tableFrom(private.subZoneToParentZoneOverride) or {},
  }
  return fit
end

-- The map the game knows for an area id: the area's own, else its parent zone's. An override of 0 means "show nowhere" (a tram, a hall).
function QDB.UiMap(area)
  local f = QDB.Fit()
  if not (f and type(area) == "number") then return nil end
  local id = area
  for _ = 1, 3 do
    local ui = f.areaOver[id]
    if ui == nil then ui = f.area[id] end
    if type(ui) == "number" then return ui > 0 and ui or nil end
    id = f.parentOver[id] or f.parent[id]
    if type(id) ~= "number" then return nil end
  end
end

-- World points { map, x, y } for a spawn list { [area] = { {x, y[, phase]}, ... } }, at most MAX_POINTS.
function QDB.Points(spawns, out)
  if type(out) ~= "table" then out = {} end
  if type(spawns) ~= "table" then return out end
  local n = 0
  for area, list in pairs(spawns) do
    local ui = QDB.UiMap(area)
    if ui and type(list) == "table" then
      for _, c in ipairs(list) do
        if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number" and c[1] >= 0 and c[1] <= 100 and c[2] >= 0 and c[2] <= 100 then
          local map, x, y = GN.World(ui, c[1] / 100, c[2] / 100)
          if map and GN.GoodXY(x, y) then
            out[#out + 1] = { map = map, x = x, y = y }
            n = n + 1
            if n >= QDB.MAX_POINTS then return out end
          end
        end
      end
    end
  end
  return out
end

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return v end
end

-- Where an NPC or an object stands.
function QDB.NpcPoints(id, out)
  local f = QDB.Fit()
  if not f then return type(out) == "table" and out or {} end
  return QDB.Points(call(f.lib.Npc.spawns, id), out)
end
function QDB.ObjectPoints(id, out)
  local f = QDB.Fit()
  if not f then return type(out) == "table" and out or {} end
  return QDB.Points(call(f.lib.Object.spawns, id), out)
end
