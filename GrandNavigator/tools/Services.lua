-- Grand Navigator services: the nearest repair vendor, inn, flight master, bank, auction house, stable master, battlemaster, trainer or spirit healer, and a route to it.
--   /gn near repair | inn | flight | bank | auction | stable | battle | vendor | trainer | spirit     the nearest of that kind, routed to
--   /gn near trainer mining                                                                            a word after the kind narrows it (name or title)
--   /gn near blacksmithing                                                                             a word alone looks through every service
-- The places come from QuestieDB (tools/QuestieData.lua), so this needs QuestieDB installed; each NPC's service flags and spawns are read while the game runs
-- and the list is kept only in memory (it is built in slices over some frames the first time, about a second of game time). Your faction decides which NPCs count.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local Nav, QDB = GN.Nav, GN.QDB
local sqrt, floor, lower, format = math.sqrt, math.floor, string.lower, string.format
local P = GN.Print

local Services = {}
GN.Services = Services

Services.ARRIVE = 10    -- yards from the NPC that count as arrived
Services.SLICE = 60     -- NPCs read between two checks of the frame budget
Services.CHECK = 6      -- nearest places looked at for a walkable way before one is chosen
Services.MAX_POINTS = 8 -- spawn points kept per NPC

-- kind -> QuestieDB flag name; words people type -> kind
Services.KINDS = {
  repair = "REPAIR", inn = "INNKEEPER", flight = "FLIGHT_MASTER", bank = "BANKER", auction = "AUCTIONEER",
  stable = "STABLEMASTER", battle = "BATTLEMASTER", vendor = "VENDOR", trainer = "TRAINER", spirit = "SPIRIT_HEALER",
}
local ALIASES = {
  repairs = "repair", smith = "repair", armorer = "repair",
  innkeeper = "inn", hearth = "inn", rest = "inn",
  fp = "flight", flightmaster = "flight", gryphon = "flight", taxi = "flight", wyvern = "flight",
  banker = "bank", ah = "auction", auctioneer = "auction", stables = "stable", stablemaster = "stable",
  bg = "battle", battlemaster = "battle", merchant = "vendor", trainers = "trainer",
  healer = "spirit", graveyard = "spirit", spirithealer = "spirit",
}
Services.ORDER = { "repair", "inn", "flight", "bank", "auction", "stable", "battle", "vendor", "trainer", "spirit" }

-- The kind a word names, or nil.
function Services.Kind(word)
  word = type(word) == "string" and lower(word) or nil
  if not word then return nil end
  if Services.KINDS[word] then return word end
  return ALIASES[word]
end

-- Splits "trainer mining" into kind "trainer" and filter "mining"; a first word that is no kind makes the whole text the filter.
function Services.Parse(text)
  text = type(text) == "string" and text:gsub("^%s+", ""):gsub("%s+$", "") or ""
  if text == "" then return nil, nil end
  local first, rest = text:match("^(%S+)%s*(.-)$")
  local kind = Services.Kind(first)
  if kind then return kind, rest ~= "" and lower(rest) or nil end
  return nil, lower(text)
end

-- The index ----------------------------------------------------------------------------------------------------------------------------------------
-- Every NPC with a service flag: { id, flags, name, sub, fac }. Built once per session (QDB.Forget or Services.Forget drops it).
local index, building
local points = {} -- npc id -> { {map, x, y}, ... }

function Services.Forget() index, building, points = nil, nil, {} end
function Services.Ready() return index ~= nil end

-- A service flag is one bit, so a flag is set when the bit above the lower bits is odd.
local function hasBit(flags, mask)
  if type(flags) ~= "number" or type(mask) ~= "number" or not GN.Finite(flags) or not GN.Finite(mask) then return false end
  return mask > 0 and floor(flags / mask) % 2 == 1
end
Services.HasBit = hasBit

local function build()
  local f, why = QDB.Fit()
  if not f then return nil, why end
  local lib, flagOf = f.lib, f.flags
  local masks = {}
  for _, flag in pairs(Services.KINDS) do
    local m = flagOf[flag]
    if type(m) == "number" and m > 0 then masks[flag] = m end
  end
  local ids = lib.Npc.GetAllIds()
  if type(ids) ~= "table" then return nil, "failed" end
  local out = {}
  for i = 1, #ids do
    local id = ids[i]
    local ok, flags = pcall(lib.Npc.npcFlags, id)
    if ok and type(flags) == "number" and flags > 0 then
      local any = false
      for _, m in pairs(masks) do if hasBit(flags, m) then any = true break end end
      if any then
        local ok2, name = pcall(lib.Npc.name, id)
        local _, sub = pcall(lib.Npc.subName, id)
        local _, fac = pcall(lib.Npc.friendlyToFaction, id)
        out[#out + 1] = {
          id = id, flags = flags, name = ok2 and type(name) == "string" and name or ("npc " .. id),
          sub = type(sub) == "string" and sub or nil, fac = type(fac) == "string" and fac or nil,
        }
      end
    end
    if i % Services.SLICE == 0 then GN.Slice() end
  end
  return out, masks
end

-- Where an NPC stands: up to MAX_POINTS world points, cached.
local function placesOf(id)
  local p = points[id]
  if p then return p end
  p = {}
  local all = QDB.NpcPoints(id, {})
  for i = 1, math.min(#all, Services.MAX_POINTS) do p[i] = all[i] end
  points[id] = p
  return p
end

local function playerFaction()
  local fg = GN.Global("UnitFactionGroup")
  local f = fg and fg("player")
  if f == "Alliance" then return "A" elseif f == "Horde" then return "H" end
end

local function playerClassWord()
  local uc = GN.Global("UnitClass")
  local name = uc and select(1, uc("player"))
  return type(name) == "string" and name ~= "" and lower(name) or nil
end

-- Fast cached lookup of the nearest Spirit Healer on `map` from (px, py) for background corpse pre-caching.
-- Does not build the index synchronously; returns { x, y, dist, name } or nil when not ready/none on map.
function Services.NearestSpirit(map, px, py)
  if not (index and type(map) == "number" and GN.GoodXY(px, py)) then return nil end
  local f = QDB.Fit()
  local mask = f and f.flags and f.flags.SPIRIT_HEALER
  if type(mask) ~= "number" or mask <= 0 then return nil end
  local mine = playerFaction()
  local best, bestD2
  for i = 1, #index do
    local e = index[i]
    if hasBit(e.flags, mask) and (not mine or not e.fac or e.fac == "AH" or e.fac == mine) then
      for _, pt in ipairs(placesOf(e.id)) do
        if pt.map == map then
          local dx, dy = pt.x - px, pt.y - py
          local d2 = dx * dx + dy * dy
          if not bestD2 or d2 < bestD2 then best, bestD2 = { x = pt.x, y = pt.y, name = e.name, dist = sqrt(d2) }, d2 end
        end
      end
    end
  end
  return best
end

-- Lazily warms the Services index inside a low-priority coroutine if QuestieDB is ready (used by background corpse pre-caching).
function Services.WarmLow()
  if index or building then return false end
  if not QDB.Fit() then return false end
  building = GN.RunLow(function()
    GN.Mark("services warm")
    local list = build()
    if list then index = list end
  end, function() building = nil end)
  return true
end

-- Finding -------------------------------------------------------------------------------------------------------------------------------------------
-- Looks for the nearest place for `query` ("repair", "trainer mining", "mining") from the player. Runs as a job over some frames; done(result) gets
--   { ok = true, best = { id, name, sub, map, x, y, dist, kind }, others = { ...the next nearest... }, query = {kind, filter} }
--   or { ok = false, reason = "no_data" | "waiting" | "failed" | "missing" | "bad_query" | "no_position" | "none" | "none_here" }
function Services.Find(query, done)
  local kind, filter = Services.Parse(query)
  if type(done) ~= "function" then done = nil end
  if not kind and not filter then if done then done({ ok = false, reason = "bad_query" }) end return end
  if building then GN.Cancel(building) end
  local job
  job = GN.Run(function()
    local masks
    if not index then
      local list, m = build()
      if not list then return { ok = false, reason = m or "failed" } end
      index, masks = list, m
    else
      local f = QDB.Fit()
      if not f then return { ok = false, reason = "failed" } end
      masks = {}
      for _, flag in pairs(Services.KINDS) do if type(f.flags[flag]) == "number" then masks[flag] = f.flags[flag] end end
    end
    local map, px, py = GN.PlayerWorld()
    if not (map and px and py) then return { ok = false, reason = "no_position" } end
    local mine = playerFaction()
    local wantMask = kind and masks[Services.KINDS[kind]] or nil
    if kind and not wantMask then return { ok = false, reason = "no_data" } end
    local function matches(e, word)
      if wantMask and not hasBit(e.flags, wantMask) then return false end
      if mine and e.fac and e.fac ~= "AH" and e.fac ~= mine then return false end
      if word and not (lower(e.name):find(word, 1, true) or (e.sub and lower(e.sub):find(word, 1, true))) then return false end
      return true
    end
    local function candidates(word)
      local near, elsewhere = {}, 0
      local n = 0
      for _, e in ipairs(index) do
        if matches(e, word) then
          local best
          for _, pt in ipairs(placesOf(e.id)) do
            if pt.map == map then
              local d = sqrt((pt.x - px) ^ 2 + (pt.y - py) ^ 2)
              if not best or d < best.dist then best = { id = e.id, name = e.name, sub = e.sub, map = pt.map, x = pt.x, y = pt.y, dist = d, kind = kind } end
            else
              elsewhere = elsewhere + 1
            end
          end
          if best then near[#near + 1] = best end
          n = n + 1
          if n % 25 == 0 then GN.Slice() end
        end
      end
      return near, elsewhere
    end
    local list, elsewhere
    if kind == "trainer" and not filter then
      -- no word: the trainers of your own class (their title carries the class name), else every trainer
      local cls = playerClassWord()
      if cls then list, elsewhere = candidates(cls) end
      if not list or #list == 0 then list, elsewhere = candidates(nil) end
    else
      list, elsewhere = candidates(filter)
    end
    if #list == 0 then return { ok = false, reason = elsewhere > 0 and "none_here" or "none" } end
    table.sort(list, function(a, b) if a.dist ~= b.dist then return a.dist < b.dist end return a.id < b.id end)
    -- of the nearest few, the first with a walkable way (the tile graph says false only when the two spots are cut apart)
    local pick = 1
    local check = math.min(#list, Services.CHECK)
    for i = 1, check do
      local ok, walk = pcall(GN.API.CanWalk, { map = map, x = px, y = py }, { map = list[i].map, x = list[i].x, y = list[i].y })
      if not (ok and walk == false) then pick = i break end
    end
    local best = table.remove(list, pick)
    local others = {}
    local seen = { [best.name] = true }
    for _, e in ipairs(list) do
      if not seen[e.name] and #others < 2 then others[#others + 1] = e; seen[e.name] = true end
    end
    return { ok = true, best = best, others = others, query = { kind = kind, filter = filter } }
  end, function(ok, res)
    if building == job then building = nil end
    if job and job.cancelled then return end
    if not ok then res = { ok = false, reason = "failed", error = tostring(res) } end
    if done then done(res) end
  end)
  building = job
  return job
end

local REASONS = {
  missing = LocKey("QuestieDB is not installed, and it holds the places of the services"),
  waiting = LocKey("Questie is still starting; try again in a moment"),
  failed = LocKey("QuestieDB is not a version this reads"),
  no_data = LocKey("QuestieDB has no such service in this game version"),
  bad_query = LocKey("say what to look for: %s, or a word from a name"),
  no_position = LocKey("your position is not known yet"),
  none = LocKey("none found"),
  none_here = LocKey("none on this continent"),
}
-- The sentence for a reason, in the language in use; the words /gn near reads are commands and stay as they are typed.
function Services.Reason(r)
  if r == "bad_query" then return format(L[REASONS.bad_query], table.concat(Services.ORDER, ", ")) end
  return REASONS[r] and L[REASONS[r]] or tostring(r)
end

-- Finds the nearest place and routes to it; say(text) gets one line for the player.
function Services.Go(query, say)
  if type(say) ~= "function" then say = function(text) P("near: " .. text) end end
  return Services.Find(query, function(res)
    if not res.ok then return say(Services.Reason(res.reason)) end
    local b = res.best
    local ok, err = Nav.GoTo(b.map, b.x, b.y, nil, "near")
    if not ok then return say(format(L["cannot route there: %s"], tostring(err))) end
    local title = b.name .. (b.sub and (" <" .. b.sub .. ">") or "")
    if GN.Goals and GN.Goals.Decorate then GN.Goals.Decorate(title, Services.ARRIVE, { npcId = b.id, npcName = b.name }) end
    local more = ""
    if #res.others > 0 then
      local names = {}
      for _, o in ipairs(res.others) do names[#names + 1] = format(L["%s %d yd"], o.name, floor(o.dist + 0.5)) end
      more = format(L["; next: %s"], table.concat(names, ", "))
    end
    say(format(L["%s, %d yd away%s%s (/gn stop to cancel)"], title, floor(b.dist + 0.5), GN.ZoneTag(b.map, b.x, b.y), more))
  end)
end
