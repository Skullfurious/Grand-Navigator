-- Grand Navigator spotlight: one search box for NPCs, enemies, rares, services, ammunition vendors and places. Enter routes to the picked result.
--   /gn find [words]      open the box (also a key binding: Key Bindings > AddOns > Grand Navigator)
-- Words are matched against names and titles. These words also name a kind: repair inn flight bank auction stable battle vendor trainer spirit (and the
-- other words /gn near reads), ammo, rare, elite, boss. So "rare", "ammo", "warrior trainer" and "hogger" all work.
-- Creatures come from QuestieDB (tools/QuestieData.lua); places come from the transport data and the town list, so those work without it.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local Nav, QDB, Services = GN.Nav, GN.QDB, GN.Services
local sqrt, floor, lower, format, min, max = math.sqrt, math.floor, string.lower, string.format, math.min, math.max

local Spotlight = { ROWS = 8, SLICE = 40, MAX_PLACED = 600, DELAY = 0.2, ARRIVE = 10, ARRIVE_CREATURE = 25, PROJECTILE = 6 }
GN.Spotlight = Spotlight

local AMMO = { ammo = true, ammunition = true, arrows = true, arrow = true, bullets = true, bullet = true }
local AMMO_TITLES = { "gunsmith", "bowyer", "bow merchant", "gun merchant", "ammunition", "fletcher" }
local RANKS = { [1] = LocKey("elite"), [2] = LocKey("rare elite"), [3] = LocKey("boss"), [4] = LocKey("rare") }
local RANK_WORDS = { rare = { [2] = true, [4] = true }, elite = { [1] = true, [2] = true }, boss = { [3] = true } }

local index, ammo

-- What can be typed, shown while the box is empty. The words that name a kind are read in English, so they are shown that way.
local function hint() return format(L["%s, a name or a place"], "repair, ammo, warrior trainer, rare") end

function Spotlight.Forget() index, ammo = nil, nil end

-- Words and matching --------------------------------------------------------------------------------------------------------------------------------
-- { words = {...}, kind = service kind or nil, ammo = true or nil, ranks = set or nil, rest = the words that are no kind }, or nil for under two letters.
function Spotlight.Parse(text)
  if type(text) ~= "string" then return nil end
  local q, n = { words = {}, rest = {} }, 0
  for w in lower(text):gmatch("[^%s]+") do
    q.words[#q.words + 1] = w
    n = n + #w
    if AMMO[w] then q.ammo = true
    elseif RANK_WORDS[w] or RANK_WORDS[w:gsub("s$", "")] then q.ranks = RANK_WORDS[w] or RANK_WORDS[w:gsub("s$", "")]
    elseif Services.Kind(w) then q.kind = Services.Kind(w)
    else q.rest[#q.rest + 1] = w end
  end
  if n < 2 then return nil end
  return q
end

local function holds(text, words)
  for _, w in ipairs(words) do if not text:find(w, 1, true) then return false end end
  return true
end

-- How well a name (lower case) with its title matches the typed words: 0 the whole name, 1 its start, 2 the start of a word, 3 anywhere; nil no match.
local function score(name, sub, words)
  local all = table.concat(words, " ")
  if name == all then return 0 end
  if name:sub(1, #all) == all then return 1 end
  if (" " .. name):find(" " .. all, 1, true) then return 2 end
  if holds(sub and (name .. " " .. sub) or name, words) then return 3 end
end

-- The index ----------------------------------------------------------------------------------------------------------------------------------------
local function call(fn, id)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, id)
  if ok then return v end
end

local function build(lib)
  local ids = lib.Npc.GetAllIds()
  if type(ids) ~= "table" then return nil end
  local out, npc = {}, lib.Npc
  for i = 1, #ids do
    local id = ids[i]
    local name = call(npc.name, id)
    if type(name) == "string" and name ~= "" then
      local sub, fac, flags, rank = call(npc.subName, id), call(npc.friendlyToFaction, id), call(npc.npcFlags, id), call(npc.rank, id)
      out[#out + 1] = {
        id = id, name = name, lname = lower(name), sub = type(sub) == "string" and sub or nil, lsub = type(sub) == "string" and lower(sub) or nil,
        fac = type(fac) == "string" and fac ~= "" and fac or nil, flags = type(flags) == "number" and flags or 0, rank = type(rank) == "number" and rank or 0,
      }
    end
    if i % Spotlight.SLICE == 0 then GN.Slice() end
  end
  return out
end

-- The NPCs that sell projectiles, from the item records: { [npc id] = true }. Empty when this QuestieDB has no such getters.
local function ammoSellers(lib)
  local out, item = {}, lib.Item
  local ids = type(item.GetAllIds) == "function" and item.GetAllIds() or nil
  if type(ids) ~= "table" or type(item.class) ~= "function" or type(item.vendors) ~= "function" then return out end
  for i = 1, #ids do
    if call(item.class, ids[i]) == Spotlight.PROJECTILE then
      local sellers = call(item.vendors, ids[i])
      if type(sellers) == "table" then for _, npcId in ipairs(sellers) do out[npcId] = true end end
    end
    if i % Spotlight.SLICE == 0 then GN.Slice() end
  end
  return out
end

local function playerFaction()
  local fg = GN.Global("UnitFactionGroup")
  local f = fg and fg("player")
  if f == "Alliance" then return "A" elseif f == "Horde" then return "H" end
end

local function friendly(e, mine) return e.fac ~= nil and (e.fac == "AH" or mine == nil or e.fac == mine) end

-- Does the entry match, and how well (lower is better)?
local function matchNpc(e, q, mine, masks)
  local byName = score(e.lname, e.lsub, q.words)
  if not (q.kind or q.ammo or q.ranks) then return byName end
  local text = e.lsub and (e.lname .. " " .. e.lsub) or e.lname
  local fits = holds(text, q.rest)
  if q.kind then
    local mask = masks[Services.KINDS[q.kind]]
    fits = fits and mask ~= nil and Services.HasBit(e.flags, mask) and (e.fac == nil or friendly(e, mine))
  end
  if q.ammo then
    local seller = ammo and ammo[e.id]
    if not seller and e.lsub then for _, t in ipairs(AMMO_TITLES) do if e.lsub:find(t, 1, true) then seller = true break end end end
    fits = fits and seller and (e.fac == nil or friendly(e, mine))
  end
  if q.ranks then fits = fits and q.ranks[e.rank] and not friendly(e, mine) end
  if fits then return 1 end
  return byName -- (a name that happens to hold a kind word)
end

-- Places: flight masters and transport stops of your side or neutral, and the listed towns and cities of either side.
local function places(q, mine, out)
  local seen = {}
  local function add(map, x, y, name, detail)
    local s = score(lower(name), nil, q.words)
    if s and not seen[lower(name)] then
      seen[lower(name)] = true
      out[#out + 1] = { score = s, place = true, name = name, detail = detail, map = map, x = x, y = y }
    end
  end
  for _, a in ipairs(GN.Hazards and GN.Hazards.AREAS or {}) do
    add(a[1], a[2], a[3], a[6], mine and a[5] ~= mine and L["enemy town"] or L["town"])
  end
  local nodes = GN.Transport and GN.Transport.data and GN.Transport.data.nodes
  for _, n in pairs(nodes or {}) do
    local name = n[5]
    if type(name) == "string" and name:sub(1, 5) ~= "near " and (n[6] == "" or not mine or n[6] == mine) then
      add(n[1], n[2], n[3], name, L["flight point"])
    end
  end
end

local function detailOf(e, lib)
  local parts = {}
  if e.sub then parts[#parts + 1] = e.sub end
  local lo, hi = call(lib.Npc.minLevel, e.id), call(lib.Npc.maxLevel, e.id)
  if type(lo) == "number" and lo > 0 then
    parts[#parts + 1] = (type(hi) == "number" and hi > lo) and format(L["level %d-%d"], lo, hi) or format(L["level %d"], lo)
  end
  if RANKS[e.rank] then parts[#parts + 1] = L[RANKS[e.rank]] end
  if e.fac == "A" then parts[#parts + 1] = L["Alliance"] elseif e.fac == "H" then parts[#parts + 1] = L["Horde"] end
  return table.concat(parts, ", ")
end

-- Same continent first, then the better match, then the nearer.
local function better(a, b)
  if a.here ~= b.here then return a.here end
  if a.score ~= b.score then return a.score < b.score end
  if a.here and a.dist ~= b.dist then return a.dist < b.dist end
  return a.name < b.name
end

-- Searching ----------------------------------------------------------------------------------------------------------------------------------------
local job
-- Runs over some frames; done({ rows = { { name, detail, map, x, y, dist, here, spawns, place } }, total, note }). A newer search cancels the older one.
function Spotlight.Search(text, done)
  if job then GN.Cancel(job) job = nil end
  local q = Spotlight.Parse(text)
  if not q then done({ rows = {}, total = 0, note = hint() }) return end
  local mine_job
  mine_job = GN.Run(function()
    local f, why = QDB.Fit()
    local mine = playerFaction()
    local found, masks, note = {}, {}, nil
    places(q, mine, found)
    if f then
      if not index then index = build(f.lib) end
      if q.ammo and not ammo then ammo = ammoSellers(f.lib) end
      for _, flag in pairs(Services.KINDS) do if type(f.flags[flag]) == "number" then masks[flag] = f.flags[flag] end end
      local hits = {}
      for i, e in ipairs(index or {}) do
        local s = matchNpc(e, q, mine, masks)
        if s then hits[#hits + 1] = { e = e, score = s } end
        if i % 500 == 0 then GN.Slice() end
      end
      table.sort(hits, function(a, b) if a.score ~= b.score then return a.score < b.score end return a.e.id < b.e.id end)
      if #hits > Spotlight.MAX_PLACED then note = L["too many matches; type more"] end
      for i = 1, min(#hits, Spotlight.MAX_PLACED) do
        local h = hits[i]
        local pts = QDB.NpcPoints(h.e.id, {})
        if #pts > 0 then found[#found + 1] = { score = h.score, npc = h.e, points = pts, name = h.e.name } end
        if i % 10 == 0 then GN.Slice() end
      end
    else
      note = Services.Reason(why)
    end
    local map, px, py = GN.PlayerWorld()
    for i, r in ipairs(found) do
      local pts = r.points or { r }
      local best, bestD
      for _, p in ipairs(pts) do
        if p.map == map and px then
          local d = sqrt((p.x - px) ^ 2 + (p.y - py) ^ 2)
          if not bestD or d < bestD then best, bestD = p, d end
        end
      end
      r.here, r.dist = best ~= nil, bestD or 0
      best = best or pts[1]
      r.map, r.x, r.y, r.spawns = best.map, best.x, best.y, #pts
      if i % 50 == 0 then GN.Slice() end
    end
    table.sort(found, better)
    local rows, seen, total = {}, {}, 0
    for _, r in ipairs(found) do
      local key = r.name .. "|" .. (r.npc and r.npc.sub or r.detail or "")
      if not seen[key] then
        seen[key] = true
        total = total + 1
        if #rows < Spotlight.ROWS then
          if r.npc then r.detail = detailOf(r.npc, f.lib) end
          rows[#rows + 1] = r
        end
      end
    end
    if total == 0 and not note then note = L["nothing found"] end
    return { rows = rows, total = total, note = note }
  end, function(ok, res)
    if mine_job and mine_job.cancelled then return end
    if job == mine_job then job = nil end
    done(ok and res or { rows = {}, total = 0, note = L["the search failed (see /gn errors)"] })
    if not ok then GN.Fail("find", res) end
  end)
  job = mine_job
end

-- Routes to a result row. Returns true, or false and why.
function Spotlight.Go(r)
  if type(r) ~= "table" then return false, "no result" end
  local ok, err = Nav.GoTo(r.map, r.x, r.y, nil, "near")
  if not ok then GN.Print("find: cannot route there: %s", tostring(err)) return false, err end
  if GN.Goals and GN.Goals.Decorate then GN.Goals.Decorate(r.name, r.npc and Spotlight.ARRIVE_CREATURE or Spotlight.ARRIVE) end
  GN.Print("find: routing to %s%s (/gn stop to cancel)", r.name, GN.ZoneTag(r.map, r.x, r.y))
  return true
end

-- The default key ----------------------------------------------------------------------------------------------------------------------------------
-- Ctrl+Space, claimed once for each binding set and only when it is free. macOS uses Ctrl+Space to switch keyboard input sources, so a Mac gets no default.
Spotlight.KEY = "CTRL-SPACE"
local ACTION = "GRANDNAVIGATOR_FIND"
local waiting = false

local function ask(name, ...)
  local fn = GN.Global(name)
  if not fn then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return v end
end

function Spotlight.ClaimKey()
  if ask("IsMacClient") then return end
  if ask("InCombatLockdown") then waiting = true return end
  waiting = false
  local set, bind = ask("GetCurrentBindingSet"), GN.Global("SetBinding")
  if not ((set == 1 or set == 2) and bind and GN.Global("GetBindingKey") and GN.Global("GetBindingAction")) then return end
  local id = "account"
  if set == 2 then
    local who, realm = ask("UnitName", "player"), ask("GetRealmName")
    if not (type(who) == "string" and type(realm) == "string") then return end
    id = who .. "-" .. realm
  end
  local o = GN.DB().opts
  if type(o.findKeySets) ~= "table" then o.findKeySets = {} end
  if o.findKeySets[id] then return end
  o.findKeySets[id] = true
  if ask("GetBindingKey", ACTION) then return end
  local owner = ask("GetBindingAction", Spotlight.KEY)
  if owner and owner ~= "" then
    GN.Print("find: Ctrl+Space is already in use; choose a key under Key Bindings > AddOns > Grand Navigator")
    return
  end
  if ask("SetBinding", Spotlight.KEY, ACTION) then
    ask("SaveBindings", set)
    GN.Print("find: Ctrl+Space opens the search box (change it under Key Bindings > AddOns)")
  end
end

GN.On("PLAYER_LOGIN", function() Spotlight.ClaimKey() end)
GN.On("PLAYER_REGEN_ENABLED", function() if waiting then Spotlight.ClaimKey() end end)

-- The window ---------------------------------------------------------------------------------------------------------------------------------------
local ui
Spotlight.results, Spotlight.selected = {}, 1

local function paint()
  if not ui then return end
  for i, row in ipairs(ui.rows) do
    local r = Spotlight.results[i]
    if r then
      local where = r.here and format(L["%d yd"], floor(r.dist + 0.5)) or L["other continent"]
      if r.spawns and r.spawns > 1 then where = where .. format(L[" (%d spawns)"], r.spawns) end
      row.name:SetText(r.name)
      row.detail:SetText(r.detail or "")
      row.where:SetText(where)
      if i == Spotlight.selected then row.mark:Show() else row.mark:Hide() end
      row:Show()
    else
      row:Hide()
    end
  end
  ui.note:SetText(Spotlight.note or "")
  ui.frame:SetHeight(60 + 34 * #Spotlight.results)
end

local function show(res)
  Spotlight.results, Spotlight.note, Spotlight.selected = res.rows, res.note, 1
  if res.total > #res.rows and not res.note then Spotlight.note = format(L["%d more; type more to narrow"], res.total - #res.rows) end
  paint()
end

local pending = 0
-- Searches for the box's text a moment after the last key, so a word is not searched letter by letter.
function Spotlight.Type(text)
  pending = pending + 1
  local mine = pending
  local function run()
    if mine ~= pending then return end
    Spotlight.note = L["searching..."]
    paint()
    Spotlight.Search(text, show)
  end
  local timer = GN.Global("C_Timer")
  if timer and timer.After then timer.After(Spotlight.DELAY, GN.Guard("find", run)) else run() end
end

function Spotlight.Move(by)
  local n = #Spotlight.results
  if n == 0 then return end
  Spotlight.selected = (Spotlight.selected - 1 + by) % n + 1
  paint()
end

function Spotlight.Close()
  pending = pending + 1
  if job then GN.Cancel(job) job = nil end
  if ui then ui.box:ClearFocus() ui.frame:Hide() end
end

function Spotlight.Pick(i)
  local r = Spotlight.results[i or Spotlight.selected]
  if not r then return false end
  Spotlight.Close()
  return Spotlight.Go(r)
end

local function text(parent, template, point, x, y, width)
  local s = parent:CreateFontString(nil, "OVERLAY", template)
  s:SetPoint(point, x, y)
  s:SetWidth(width)
  s:SetJustifyH(point:find("RIGHT") and "RIGHT" or "LEFT")
  s:SetWordWrap(false)
  return s
end

local function font(s, path, size)
  if path then GN.LocFont(s, path, size, "") end
end

local function colour(s, c, a)
  if s.SetTextColor then s:SetTextColor(c[1], c[2], c[3], a or 1) end
end

-- Puts the picked theme on the box.
function Spotlight.Skin()
  if not ui then return end
  local p = GN.SearchTheme.Palette()
  local bg, accent, ink = p.bg, p.accent, p.text
  local face = p.font or GN.Global("STANDARD_TEXT_FONT")
  ui.back:SetColorTexture(bg[1], bg[2], bg[3], p.alpha or 0.94)
  for _, line in ipairs(ui.lines) do line:SetColorTexture(accent[1], accent[2], accent[3], 0.9) end
  font(ui.box, face, 16)
  colour(ui.box, ink)
  for _, row in ipairs(ui.rows) do
    row.mark:SetColorTexture(accent[1], accent[2], accent[3], 0.22)
    font(row.name, face, 12) colour(row.name, accent)
    font(row.detail, face, 10) colour(row.detail, ink)
    font(row.where, face, 10) colour(row.where, ink)
  end
  font(ui.note, face, 10)
  colour(ui.note, ink, 0.6)
end

local function make()
  local f = CreateFrame("Frame", "GrandNavigatorFind", UIParent)
  f:SetSize(440, 60)
  f:SetPoint("TOP", 0, -160)
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  local back = f:CreateTexture(nil, "BACKGROUND")
  back:SetAllPoints()
  local lines = {}
  for i, side in ipairs({ "TOP", "BOTTOM" }) do
    local line = f:CreateTexture(nil, "BORDER")
    line:SetPoint(side .. "LEFT")
    line:SetPoint(side .. "RIGHT")
    line:SetHeight(1)
    lines[i] = line
  end
  local box = CreateFrame("EditBox", nil, f)
  box:SetPoint("TOPLEFT", 12, -8)
  box:SetSize(416, 24)
  box:SetFontObject("GameFontHighlightLarge")
  box:SetAutoFocus(false)
  box:SetMaxLetters(60)
  if box.SetAltArrowKeyMode then box:SetAltArrowKeyMode(false) end
  box:SetScript("OnTextChanged", GN.Guard("find", function(self) Spotlight.Type(self:GetText()) end))
  box:SetScript("OnEnterPressed", GN.Guard("find", function() Spotlight.Pick() end))
  box:SetScript("OnEscapePressed", GN.Guard("find", function() Spotlight.Close() end))
  box:SetScript("OnTabPressed", GN.Guard("find", function() Spotlight.Move(1) end))
  box:SetScript("OnArrowPressed", GN.Guard("find", function(_, key)
    if key == "UP" then Spotlight.Move(-1) elseif key == "DOWN" then Spotlight.Move(1) end
  end))
  local rows = {}
  for i = 1, Spotlight.ROWS do
    local row = CreateFrame("Button", nil, f)
    row:SetPoint("TOPLEFT", 6, -38 - 34 * (i - 1))
    row:SetSize(428, 32)
    row.mark = row:CreateTexture(nil, "BACKGROUND")
    row.mark:SetAllPoints()
    row.name = text(row, "GameFontNormal", "TOPLEFT", 6, -3, 290)
    row.detail = text(row, "GameFontHighlightSmall", "BOTTOMLEFT", 6, 3, 290)
    row.where = text(row, "GameFontHighlightSmall", "TOPRIGHT", -6, -3, 125)
    row:SetScript("OnClick", GN.Guard("find", function() Spotlight.Pick(i) end))
    row:Hide()
    rows[i] = row
  end
  local note = text(f, "GameFontDisableSmall", "BOTTOMLEFT", 12, 6, 416)
  f:Hide()
  ui = { frame = f, box = box, rows = rows, note = note, back = back, lines = lines }
  Spotlight.ui = ui
end

-- Opens the box, with `words` already typed when given.
function Spotlight.Open(words)
  if not ui then
    if not CreateFrame then return false end
    make()
  end
  Spotlight.Skin() -- every time: the compass's colours can change between two openings
  Spotlight.results, Spotlight.note, Spotlight.selected = {}, hint(), 1
  paint()
  ui.frame:Show()
  ui.box:SetText(type(words) == "string" and words or "")
  ui.box:SetFocus()
  if type(words) == "string" and words ~= "" then Spotlight.Type(words) end
  return true
end

function Spotlight.Toggle()
  if ui and ui.frame:IsShown() then Spotlight.Close() else Spotlight.Open() end
end
