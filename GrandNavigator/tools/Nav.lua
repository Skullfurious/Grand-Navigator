-- Grand Navigator autopath: set a pin on the world map (or give a goal by command, quest or the API) and the route from where you stand to that spot
-- is drawn and kept up to date while you walk. It stops when you arrive or on /gn stop. The waypoint path (Test.lua) is separate and unaffected.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local API, Overlay = GN.API, GN.Overlay
local sqrt, abs, floor, min, max = math.sqrt, math.abs, math.floor, math.min, math.max
local format = string.format
local P = function(...) GN.Print(...) end

local Nav = {}
GN.Nav = Nav

Nav.ARRIVE = 10       -- yards from the goal that count as arrived (a goal may carry its own: dest.arrive; /gn arrive changes this one)
Nav.OFF = 8           -- yards from the drawn line that make a new plan necessary
Nav.EVERY = 40        -- seconds between tries while there is no route yet
Nav.TRIM = 4          -- yards walked before the drawn line is shortened to the player
Nav.dest = nil        -- { map, x, y, z, failed }
Nav.fromPin = false   -- whether the route (and the rides of a trip that took it over) began as a pin set on the map: taking the pin away ends it

local planning, lastPlan, lastX, lastY = false, 0, nil, nil
function Nav.Planning() return planning end
-- Carried: on a flight path, or on a boat, zeppelin or tram. The player's position then changes while the character itself is not moving (the game
-- reports its own speed as 0), so a walking route from there leads into the sea or across the continent. Nothing is planned until they are set down.
local carriedUntil, cpx, cpy, cpt, cmap, cui, chits = 0, nil, nil, 0, nil, nil, 0
-- now: clock seconds; own: the character's own movement speed; taxi: on a flight path; falling: in free fall; ui: the map the client puts the player on.
-- Fast movement must be seen in two samples in a row (a ride is steady; a single jump is not a ride) and never across a change of ui map: a character
-- standing at the edge of a city, where the client changes from the city's map to the zone's, was read as carried for 2 s each time the position
-- jumped by the difference between the two maps' conversions, and the arrow and the repairs stopped.
local function sampleCarriedWith(now, map, px, py, own, taxi, falling, ui)
  if taxi then
    carriedUntil, cpx, chits = now + 2, nil, 0
    Nav.carriedWhy = "the client says you are on a flight path"
    return
  end
  if cpx and now - cpt < 0.5 then return end
  if not map then return end
  if cpx and cmap == map and cui == ui then
    local v = sqrt((px - cpx) ^ 2 + (py - cpy) ^ 2) / (now - cpt)
    if v > 4 and own and own < 1 and not falling then -- own is nil when the client hides it
      chits = chits + 1
      if chits >= 2 then
        carriedUntil = now + 2
        Nav.carriedWhy = format("moved %.1f yd in %.2f s = %.1f yd/s twice in a row with your own speed %s (map %s, ui map %s)", v * (now - cpt), now - cpt, v, tostring(own), tostring(map), tostring(ui))
      end
    else
      chits = 0
    end
  else
    chits = 0
  end
  cpx, cpy, cpt, cmap, cui = px, py, now, map, ui
end
-- The client hides some values from addons (secret values: speed in combat or instances, for one) and any comparison on them raises an error.
-- A hidden value reads as nil, which sampleCarriedWith treats as "unknown".
local function open(v)
  if GN.Env.secret(v) then return nil end
  return v
end
local function sampleCarried()
  local E = GN.Env
  local map, px, py = GN.PlayerWorld()
  local ui
  if C_Map and C_Map.GetBestMapForUnit then
    local ok, v = pcall(C_Map.GetBestMapForUnit, "player")
    if ok and type(v) == "number" then ui = v end
  end
  sampleCarriedWith(GetTime(), map, px, py, open(E.speed()), open(E.onTaxi()), open(E.falling()), ui)
end
local function isCarried(now) return (now or GetTime()) < carriedUntil end
function Nav.IsCarried() return isCarried() end

local function opts(log)
  local o = GN.Test and GN.Test.opts or {}
  local r = { log = log, audit = log } -- the audit and the log record cost time: first plan only
  if o.cliffs then r.cliffs = true end
  if o.drops == false then r.drops = false end
  if o.noWater then r.noWater = true end
  return r
end

-- Where the player stands along the route drawn now: distance off it, the length still to walk, and the index of the next point.
-- Optional pz (player's known floor z) penalizes vertically overlapping segments (spiral staircases, stacked bridges) so route progression
-- never snaps onto a turn directly above or below the player. Optional maxArc caps cumulative arc length scanned from i0.
Nav.FLOOR_Z = 3.5 -- yards of vertical slack before a stacked route segment is penalized
local function along(points, px, py, i0, i1, pz, maxArc)
  local bestScore, best, bi, bq = math.huge, math.huge, nil, nil
  local arc = 0
  for i = i0 or 1, i1 or #points - 1 do
    local a, b = points[i], points[i + 1]
    if not (a.kind == "drop" and b.kind == "land") then
      local dx, dy = b.x - a.x, b.y - a.y
      local l2 = dx * dx + dy * dy
      local u = l2 > 0 and ((px - a.x) * dx + (py - a.y) * dy) / l2 or 0
      if u < 0 then u = 0 elseif u > 1 then u = 1 end
      local qx, qy = a.x + dx * u, a.y + dy * u
      local qz = (a.z or 0) + ((b.z or 0) - (a.z or 0)) * u
      local ex, ey = px - qx, py - qy
      local d = sqrt(ex * ex + ey * ey)
      local score = d
      if pz and a.z and b.z then
        local dz = abs(qz - pz)
        if dz > Nav.FLOOR_Z then score = score + (dz - Nav.FLOOR_Z) * 4 end
      end
      if score < bestScore then
        bestScore, best, bi, bq = score, d, i, { x = qx, y = qy, z = qz, wet = a.wet }
      end
      if maxArc then
        arc = arc + sqrt(l2)
        if arc >= maxArc and bi then break end
      end
    end
  end
  if not bi then return nil end
  local lx, ly = points[bi + 1].x - bq.x, points[bi + 1].y - bq.y
  local left = sqrt(lx * lx + ly * ly)
  for i = bi + 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if not (a.kind == "drop" and b.kind == "land") then local dx, dy = b.x - a.x, b.y - a.y; left = left + sqrt(dx * dx + dy * dy) end
  end
  return best, left, bi, bq
end

-- On-screen state of the route search: orange "calculating" with a running clock (shown once a search takes over half a second), then green or red for a few seconds.
local status = { state = nil, t0 = 0, text = "", untilT = 0 }
local statusFrame
-- Sized to its text and placed under the bar (under the auto-test progress line while one runs).
local function place(f)
  local Bar = GN.Bar
  if Bar and Bar.Anchor then
    local pr = Bar.progress
    Bar.Anchor(f, (pr and pr:IsShown()) and pr or nil)
  end
  local tw = f.text:GetStringWidth()
  f:SetWidth(min(520, max(120, (type(tw) == "number" and tw or 100) + 14)))
end
local function statusUpdate()
  local f = statusFrame
  if not f then return end
  local now = GetTime()
  if status.state == "calc" then
    if now - status.t0 < 0.5 then return f:Hide() end
    f.text:SetText(format(L["Calculating route... %.1f s"], now - status.t0))
    f.text:SetTextColor(1, 0.75, 0.2)
    place(f)
    f:Show()
  elseif status.state and now < status.untilT then
    f.text:SetText(status.text)
    if status.state == "done" then f.text:SetTextColor(0.4, 1, 0.4) elseif status.state == "info" then f.text:SetTextColor(0.5, 0.8, 1) else f.text:SetTextColor(1, 0.4, 0.4) end
    place(f)
    f:Show()
  else
    status.state = nil
    local trip = GN.Transport and GN.Transport.StatusText and GN.Transport.StatusText()
    if not trip and GN.Goals and GN.Goals.TrackerText then trip = GN.Goals.TrackerText() end -- the route's own line: distance and time left
    if trip then
      f.text:SetText(trip)
      f.text:SetTextColor(0.5, 0.8, 1)
      place(f)
      f:Show()
    else
      f:Hide()
    end
  end
end
-- Applies the active ThemeKit palette, scanlines and corner ornaments to the route status strip.
function Nav.ApplyTheme()
  local f = statusFrame
  if not f then return end
  local Kit = GN.ThemeKit
  local p = GN.SearchTheme and GN.SearchTheme.Palette and GN.SearchTheme.Palette()
  if not (Kit and p) then return end
  local bg = p.bg or { 0.08, 0.08, 0.10 }
  local edge = p.edge or p.accent or { 1.00, 0.82, 0.00 }
  if f.bg then f.bg:SetColorTexture(bg[1], bg[2], bg[3], math.max(0.75, p.alpha or 0.88)) end
  if f.border then f.border:SetColorTexture(edge[1], edge[2], edge[3], 0.85) end
  if f.text and GN.LocFont then
    GN.LocFont(f.text, p.font, 11, p.outline == false and "" or "OUTLINE")
  end
  Kit.ApplyScanlines(f, p, { inset = 1, height = 18, layer = "BACKGROUND", sublevel = 1 })
  Kit.ApplyCornerOrnaments(f, p, { size = 6, thickness = 1, inset = 2, alpha = 0.85 })
end

function Nav.Status(state, text, seconds)
  status.state, status.text = state, text
  if state == "calc" then status.t0 = GetTime() else status.untilT = GetTime() + (seconds or 5) end
  if not statusFrame and CreateFrame then
    local f = CreateFrame("Frame", "GrandNavigatorStatus", UIParent)
    f:SetSize(260, 18)
    f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 6, -40)
    f:SetFrameStrata("HIGH")
    f.border = f:CreateTexture(nil, "BACKGROUND", nil, -1)
    f.border:SetPoint("TOPLEFT", -1, 1); f.border:SetPoint("BOTTOMRIGHT", 1, -1)
    f.border:SetColorTexture(1, 0.82, 0, 0.85)
    f.bg = f:CreateTexture(nil, "BACKGROUND", nil, 0)
    f.bg:SetAllPoints()
    f.bg:SetColorTexture(0, 0, 0, 0.6)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.text:SetPoint("LEFT", 6, 0)
    f:Hide()
    f:SetScript("OnUpdate", statusUpdate)
    statusFrame = f
    Nav.ApplyTheme()
    if GN.ThemeKit and GN.ThemeKit.RegisterWeatherBox then
      GN.ThemeKit.RegisterWeatherBox("navigator.status", f, { insetX = 2, topOffset = 0, priority = 50 })
    end
    -- a hidden frame gets no OnUpdate: a second always-shown driver wakes it
    local d = CreateFrame("Frame")
    d:SetScript("OnUpdate", statusUpdate)
  end
  statusUpdate()
end

local lastMsg, lastMsgT = nil, 0
-- A chat line about the route; fmt is given in English and translated here.
local function say(fmt, ...)
  local m = select("#", ...) > 0 and format(L[fmt], ...) or L[fmt]
  if m == lastMsg and GetTime() - lastMsgT < 60 then return end -- the same line twice in a minute is noise
  lastMsg, lastMsgT = m, GetTime()
  P(m)
end

-- A search that has not come back in WATCH seconds (a repair 8, a trip 60, a route 90) is dropped; planSince/planKind are set where planning starts.
local planSince, planKind = 0, nil
local WATCH = { repair = 8, trip = 60, route = 90 }
local planCpu, planAlive = 0, 0 -- the work the planning job had done when last seen, and when

-- A long walk takes seconds to search. Meanwhile the shortcut table's route as far as its last gate (one short search) is drawn, so the walker can set off
-- in the right direction; the full route replaces it when it comes. Only from Search.GATES_YD on, where the full route comes from the same table: below it
-- the full search finds its own way, and the table's (Stormwind to Elwynn, 2121 yd: 3084 yd through the city against 2244) was a different and worse line. Nothing is drawn when the full route came first or the destination changed. Returns nothing.
function Nav.Quick(d, map, px, py, tok)
  local G = GN.Gates
  if not (G and G.Has(map) and map == d.map) then return end
  local st = GN.Floor and GN.Floor.state
  local from = { x = px, y = py, z = st and st.known and st.z or nil }
  GN.Run(function() return G.Route(map, from, { x = d.x, y = d.y, z = d.z }, { quick = true }) end, function(ok, q)
    if not ok then return GN.Fail("quick route", q) end
    if tok ~= Nav.planToken or not planning or Nav.dest ~= d or not (q and q.ok and q.points and #q.points > 1) then return end
    local key = d.map .. ":" .. d.x .. ":" .. d.y
    local cur = GN.lastRoute
    if cur and cur.goalKey == key and not cur.provisional then return end
    q.map, q.goalKey, q.base = map, key, q.points
    GN.lastRoute = q
    Overlay.Set("route", q.points, { map = map, dots = "ends", thick = 1.2, plain = true })
    GN.API.Fire("route", GN.API.Current())
    Nav.Status("info", format(L["Showing the first %.0f yd while the rest of the route is worked out"], q.length), 60)
  end)
end

-- Finishes the active destination on arrival, logs it, notifies API listeners, and stops autopath.
local function arriveNow(map, px, py, msg)
  P(msg or LocKey("autopath: arrived"))
  GN.Log("nav", { event = "arrived", map = map, x = floor(px), y = floor(py) })
  GN.API.Fire("arrived")
  return Nav.Stop(true)
end

-- Sanitizes optional destination metadata (title, arrive radius, target NPC id/name) onto a destination table.
local function applyMeta(d, meta)
  if type(d) ~= "table" or type(meta) ~= "table" then return end
  if type(meta.title) == "string" then
    local t = meta.title:gsub("[%c|]", ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 60)
    if t ~= "" then d.title = t end
  end
  if type(meta.arrive) == "number" and GN.Finite(meta.arrive) then
    local lo = GN.Goals and GN.Goals.ARRIVE_MIN or 5
    local hi = GN.Goals and GN.Goals.ARRIVE_MAX or 50
    d.arrive = max(lo, min(hi, floor(meta.arrive + 0.5)))
  end
  if type(meta.npcId) == "number" and GN.Finite(meta.npcId) and meta.npcId > 0 and floor(meta.npcId) == meta.npcId then
    d.npcId = meta.npcId
  end
  if type(meta.npcName) == "string" then
    local n = meta.npcName:gsub("[%c|]", ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 60)
    if n ~= "" then d.npcName = n end
  end
end

-- The status line for a finished search, by route style.
local READY = { fastest = LocKey("Route ready: %.0f yd (%.1f s), fastest style"), balanced = LocKey("Route ready: %.0f yd (%.1f s), balanced style") }

-- Until a route resolves a pin, only a surveyed tower or explicit target has
-- a known goal height. A non-final preview never supplies the arrival floor.
local function sameFloor(d, px, py)
  if not d.vertical then return true end
  if not (d.routeZ or d.z or d.deck) and not d.failed then return false end
  return GN.Floor.AtHeight(d.map, px, py, d.routeZ or d.z or d.deck)
end

-- Plan the current walk or compare transport options for a new destination.
local function plan(first)
  local d = Nav.dest
  if not d or planning then return end
  if not first and d.retryAt and GetTime() < d.retryAt then return end -- the last plan failed and the line was kept: wait before asking again
  if isCarried() and d.src ~= "trip" then
    if first then
      d.waitLand = true -- planned as soon as the player is set down
      Nav.Status("info", L["Waiting until you are off the boat or flight path to plan the route"], 600)
    end
    return
  end
  local map, px, py = GN.PlayerWorld()
  if not map then return end
  local TR = GN.Transport
  -- a destination on another continent can only be reached by a trip (boat, zeppelin, portal); a leg of a trip never leaves its map
  local other = map ~= d.map
  local mayRide = d.src ~= "trip" and d.src ~= "corpse" -- a ghost cannot fly or take a portal: the way back to a corpse is walked
  if other and not (first and mayRide and TR and TR.Has and TR.Has() and not d.tripChecked) then
    P("autopath: the destination is on another map; stopped")
    return Nav.Stop(true)
  end
  local dist = other and math.huge or sqrt((d.x - px) ^ 2 + (d.y - py) ^ 2)
  -- a quest route does not end on arrival: the line stays to the place until the quest moves on (an objective done, the turn-in; tools/Quest.lua)
  if dist <= (d.arrive or Nav.ARRIVE) and d.src == "quest" and sameFloor(d, px, py) then return end
  if dist <= (d.arrive or Nav.ARRIVE) and sameFloor(d, px, py) then
    return arriveNow(map, px, py)
  end
  -- A far destination: a trip (flights, boats, tram, portals) may beat walking; if it does, follow it instead of drawing a walk.
  -- far by the straight line, or near but a long way round on foot (out of Ironforge): rides may beat the walk
  local around = not other and first and not d.tripChecked and GN.Gates and GN.Gates.Has(map) and GN.Gates.Plan(map, { x = px, y = py }, { x = d.x, y = d.y })
  local far = other or dist > 1200 or (around and around.length > 1200 and around.length > 1.8 * dist)
  if first and far and mayRide and TR and TR.Has and TR.Has() and not d.tripChecked then
    d.tripChecked = true
    planning = true
    planSince, planKind, planCpu, planAlive = GetTime(), "trip", 0, 0
    Nav.Status("calc")
    TR.Refresh()
    local tokT = Nav.planToken
    local tripT0 = GetTime()
    Nav.job = TR.Trip({ map = map, x = px, y = py }, { map = d.map, x = d.x, y = d.y }, {}, function(res)
      if tokT ~= Nav.planToken or not Nav.dest then return end
      planning = false
      Nav.Status(nil)
      -- walking time: the shortcut table's length of the way round hills and water when it has one, else the straight line plus a quarter
      local gp = around
      local walk = other and math.huge or (gp and gp.length or dist * 1.35) / TR.Speed()
      local rides = false
      GN.tripLog = GN.tripLog or {}
      if res.ok then for _, l in ipairs(res.legs) do if l.kind ~= "walk" then rides = true end end end
      local tl = GN.tripLog
      tl[#tl + 1] = { at = date and date("%H:%M:%S") or "", dist = other and -1 or floor(dist), walk = other and -1 or floor(walk), trip = res.ok and floor(res.seconds) or nil, ms = floor((GetTime() - tripT0) * 1000), why = res.ok and (rides and "rides" or "walk only") or tostring(res.reason), legs = res.ok and #res.legs or 0 }
      if #tl > 8 then table.remove(tl, 1) end
      if res.ok and rides and res.seconds < walk * 0.8 then
        Nav.Status(nil)
        GN.trip = res
        if other then
          P("a trip of about %s to the other continent: following it (/gn stop cancels; /gn trip lists the legs)", TR.Clock(res.seconds))
        else
          P("a trip of about %s beats walking (about %s): following it (/gn stop cancels; /gn trip %d %d lists the legs)", TR.Clock(res.seconds), TR.Clock(walk), floor(d.x), floor(d.y))
        end
        return TR.Follow(res)
      end
      if other then
        P("no trip found to the other continent (%s)", tostring(res.reason))
        return Nav.Stop(true)
      end
      plan(true)
    end)
    return
  end
  planning = true
  planSince, planKind, planCpu, planAlive = GetTime(), "route", 0, 0
  lastPlan, lastX, lastY = GetTime(), px, py
  local planT0 = GetTime()
  Nav.calcSince, Nav.calcDest = planT0, { map = d.map, x = d.x, y = d.y }
  Nav.planToken = (Nav.planToken or 0) + 1
  local tok = Nav.planToken
  Nav.Status("calc")
  GN.Floor.want = true
  local o1 = opts(first)
  if GN.Hazards and d.src ~= "corpse" then
    o1.live = GN.Hazards.Snapshot(map, px, py, d)
    GN.Hazards.pending = nil
  end
  if (first and dist < 1500) or d.nearest then o1.nearest = true end -- a goal this close that the search cannot reach ends at the closest spot it did reach, in this same search
  if d.boosted then o1.limit, o1.maxMs = 300000, 20000 end -- the search before this one stopped at its step or time limit: it gets four times the room, once
  if first and dist > GN.Search.GATES_YD then Nav.Quick(d, map, px, py, tok) end
  if first then
    o1.onDraft = function(q)
      if tok ~= Nav.planToken or not planning or Nav.dest ~= d or not (q and q.ok and q.points and #q.points > 1) then return end
      local key = d.map .. ":" .. d.x .. ":" .. d.y
      local cur = GN.lastRoute
      if cur and cur.goalKey == key and not cur.provisional then return end
      q.map, q.goalKey, q.base = map, key, q.points
      GN.lastRoute = q
      Overlay.Set("route", q.points, { map = map, dots = "ends", thick = 1.2, plain = true })
      GN.API.Fire("route", GN.API.Current())
    end
  end
  o1.refine = "borders" -- a route from the shortcut table is smoothed round its gates only; the stretch ahead of the walker is polished as he goes (polish below)
  Nav.job = API.Route(nil, { map = d.map, x = d.x, y = d.y, z = d.z }, o1, function(res)
    if tok ~= Nav.planToken then return end -- the destination changed while this search ran: its result is for another goal
    planning = false
    Nav.calcSince = nil
    if not Nav.dest then return end
    -- A search that stopped at its step or time limit proves nothing about the goal (a 865 yd walk round a ridge needs 130k steps, the default allows 100k):
    -- it is run once more with a larger limit before the route is called cut off. A partial route that ended because the ground is cut off has no `limited`.
    if not d.boosted and ((res.ok and res.limited and (res.partial or 0) > 3) or (not res.ok and res.reason == "limit")) then
      d.boosted = true
      GN.Log("nav", { event = "boost", reason = tostring(res.reason), partial = res.partial and floor(res.partial), ms = floor((GetTime() - planT0) * 1000) })
      return plan(first)
    end
    local took = GetTime() - planT0
    -- A later plan that fails (the player stood for a moment on a sliver of mesh the rest does not join, or a tile was not there) must not take away the
    -- line the player is following: it is kept, and the plan is tried again after a few seconds, a little longer each time (six tries).
    local kept = not first and not res.ok and GN.lastRoute and GN.lastRoute.ok and GN.lastRoute.points and #GN.lastRoute.points > 1
      and GN.lastRoute.goalKey == d.map .. ":" .. d.x .. ":" .. d.y and (d.misses or 0) < 6
    if res.ok then
      if first or took > 0.5 then Nav.Status("done", format(L[READY[GN.Search.StyleName(o1.style)]], res.length, took)) else Nav.Status(nil) end
    elseif not kept then
      Nav.Status("fail", format(L["No walking route (%s) after %.1f s"], tostring(res.reason), took))
    end
    if not res.ok then
      local fx, fy = select(2, GN.PlayerWorld())
      GN.Log("nav", { event = "plan_failed", reason = tostring(res.reason), steps = res.expansions and floor(res.expansions), kept = kept and true or false, misses = d.misses or 0,
        x = fx and floor(fx), y = fy and floor(fy), gx = floor(d.x), gy = floor(d.y), tiles = GN.Mesh.Loaded and GN.Mesh.Loaded(d.map) })
    end
    if kept then
      d.misses = (d.misses or 0) + 1
      d.retryAt = GetTime() + 3 * d.misses
      return
    end
    if res.ok then
      d.failed, d.misses, d.retryAt = nil, nil, nil
      d.planMs = floor((Nav.job and Nav.job.cpu) or took * 1000) -- the work the search did (ms): the wait for frames is not what it costs
      -- Keep the line already drawn while it is still about as short as the new one: a new plan from a slightly different spot reshapes
      -- the first corners or flips between equal-length detours, which looks like jitter. When the walker is still within Nav.OFF of the
      -- existing line and the new plan saves less than 4% (min 4 yd), the old line stands and further freshness checks back off.
      local old = not first and GN.lastRoute
      if old and not d.floorChanged and not o1.live and not d.nearest and not old.provisional and not old.cachedCorpse and old.ok and old.points and old.map == res.map and old.goalKey == d.map .. ":" .. d.x .. ":" .. d.y then
        local currentMap, ppx, ppy = GN.PlayerWorld()
        local obase = old.base or old.points
        local off, left, bi, q
        if currentMap == res.map then
          local st = GN.Floor and GN.Floor.state
          off, left, bi, q = along(obase, ppx, ppy, 1, #obase - 1, st and st.known and st.z or nil)
        end
        local margin = max(4, (res.length or 0) * 0.04)
        if off and off <= Nav.OFF and (left + off) <= res.length + margin then
          if off <= 3 then
            local kept = { { x = q.x, y = q.y, z = q.z, wet = q.wet } }
            for i = bi + 1, #obase do kept[#kept + 1] = obase[i] end
            old.points, old.length = kept, left
            Overlay.Set("route", kept, { map = res.map, dots = "ends", thick = 1.2, plain = true })
          end
          if dist > Nav.STALE_MIN and res.length then
            local rRatio = res.length / dist
            if not d.baseRatio or rRatio > d.baseRatio then d.baseRatio = rRatio end
          end
          d.freshAt = GetTime() + Nav.FRESH_BACKOFF -- the search found nothing clearly better: the line stands, and it is not asked again at once
          return
        end
      end
      d.baseRatio = (dist > Nav.STALE_MIN and res.length) and res.length / dist or nil -- what a search reaches from here: the line is stale when it falls well short of it
      d.floorChanged = nil
      d.nearest = nil -- only the newly accepted route can authorize arrival short of the goal
      res.goalKey = d.map .. ":" .. d.x .. ":" .. d.y
      Overlay.Set("route", res.points, { map = res.map, dots = "ends", thick = 1.2, plain = true })
      res.base = res.points -- the planned line as searched; the drawn line (res.points) follows the player, the score is measured against this one
      local endpoint = res.points[#res.points]
      d.routeZ = endpoint and endpoint.z
      res.live = o1.live
      GN.lastRoute = res
      GN.API.Fire("route", GN.API.Current())
      if first then
        P("route: %.0f yd, %d points, %s style%s", res.length, #res.points, GN.StyleTag(), res.audit and res.audit.off > 0 and format(L[" (audit: %d of %d samples off the mesh)"], res.audit.off, res.audit.samples) or "")
      end
      if res.steepRisk then
        Nav.Status("warn", L["No route over walkable ground was found; this one climbs steep ground that may not be walkable"])
        say("route to map %s: no route without a steep climb; the route drawn climbs steep ground and may not be walkable", GN.Zone(d.map, d.x, d.y) or "?")
      end
      if res.shore and res.shore > 3 and not (res.partial and res.partial > 3) then
        d.nearest = true -- the goal is in water: the route ends on the shore above it, and arriving there ends the route
        Nav.Status("fail", format(L["The spot is in the water; the route ends on the shore %.0f yd from it"], res.shore))
        say("route to map %s: the spot is in the water - routing to the shore %.0f yd from it instead of swimming round", GN.Zone(d.map, d.x, d.y) or "?", res.shore)
      end
      if res.partial and res.partial > 3 then
        d.nearest = true -- later plans for this pin end at the closest spot too, and arriving there ends the route
        -- the pin is on ground the walker cannot reach: the route ends at the closest spot that can be reached
        Nav.Status("fail", format(L["The pin cannot be reached on foot; the route ends %.0f yd short of it"], res.partial))
        say("route to map %s: the pin cannot be reached on foot - routing to the closest walkable spot instead, %.0f yd short of the pin", GN.Zone(d.map, d.x, d.y) or "?", res.partial)
      end
    else
      d.failed, d.reason = true, tostring(res.reason)
      Overlay.Clear("route")
      GN.lastRoute = nil
      if first then
        local base = format(L["route to map %s: none (%s)"], GN.Zone(d.map, d.x, d.y) or "?", d.reason)
        if dist < 400 then base = base .. format(L[" - only %.0f yd away, so the spot is probably on ground too steep to walk up (the mesh treats very steep slopes as down-only)"], dist) end
        if dist > 3000 and d.reason == "limit" then base = base .. L[" - gave up: too long to search on foot, or the mesh does not join the two spots"]
        elseif dist >= 400 and d.reason == "limit" then base = base .. L[" - no walkable way found: the spot is probably cut off (water, steep ground or a closed area)"] end
        if dist > 1500 and d.src ~= "trip" and GN.Transport and GN.Transport.Has and GN.Transport.Has() then
          say(base)
          return GN.Transport.Suggest({ map = d.map, x = px, y = py }, { map = d.map, x = d.x, y = d.y })
        end
        -- the pin is on ground the walker cannot reach: go to the closest spot that can be reached, and say how far short it ends
        if dist < 4000 and not d.nearTried then
          d.nearTried = true
          local o2 = opts(false)
          o2.nearest, o2.steepUp, o2.limit, o2.maxMs = true, GN.Search.STEEP_UP, 60000, 6000
          Nav.job = API.Route(nil, { map = d.map, x = d.x, y = d.y, z = d.z }, o2, function(r3)
            if tok ~= Nav.planToken or not Nav.dest then return end
            if r3.ok and r3.partial then
              GN.lastRoute = r3
              d.nearest = true
              r3.base, r3.goalKey = r3.points, d.map .. ":" .. d.x .. ":" .. d.y
              Overlay.Set("route", r3.points, { map = r3.map, dots = "ends", thick = 1.2, plain = true })
              GN.API.Fire("route", GN.API.Current())
              Nav.Status("fail", format(L["The pin cannot be reached on foot; the route ends %.0f yd short of it"], r3.partial))
              say("%s - routing to the closest walkable spot instead, %.0f yd short of the pin", base, r3.partial)
            else
              say(base)
            end
          end)
        end
        if opts(false).cliffs then return say(base) end
        -- one more try with cliff polygons allowed, so the message says whether the cliff filter is what blocks it
        local o = opts(false)
        o.cliffs = true
        o.limit = 30000 -- a second full-size search only repeats the first one's wait
        Nav.job = API.Route(nil, { map = d.map, x = d.x, y = d.y, z = d.z }, o, function(r2)
          if tok ~= Nav.planToken or not Nav.dest then return end
          if r2.ok then
            d.cliffRoute = r2.length
            say("%s. With cliff polygons allowed there is a route of %.0f yd (Cliffs button to use it); the direct distance is %.0f yd", base, r2.length, dist)
          else
            say("%s, also with cliffs allowed. The mesh does not join the two spots", base)
          end
          GN.Log("nav", { event = "noroute", reason = d.reason, cliffRoute = r2.ok and r2.length or nil, map = d.map, x = floor(px), y = floor(py), gx = floor(d.x), gy = floor(d.y) })
        end)
      end
    end
  end)
end

-- Returns true, or false and "bad_args" when the destination is not a map and a finite point (the current route and destination stay as they were).
function Nav.GoTo(map, x, y, z, src, meta)
  if type(map) ~= "number" or not GN.GoodXY(x, y) then return false, "bad_args" end
  if z ~= nil and not GN.GoodNumber(z) then z = nil end
  if GN.Goals and GN.Goals.CancelCorpsePrep then GN.Goals.CancelCorpsePrep() end
  if src == "corpse" then
    Nav.RememberPin()
  elseif GN.IsGhost() and GN.Goals and GN.Goals.OnGhostGoal then
    GN.Goals.OnGhostGoal()
  end
  if src ~= "trip" and GN.Transport and GN.Transport.StopFollow then GN.Transport.StopFollow() end
  if GN.Test and GN.Test.Clear then GN.Test.Clear(true) end
  GN.lastRoute, Nav.score = nil, nil
  Overlay.Clear("route")
  if src == "pin" then Nav.fromPin = true elseif src ~= "trip" then Nav.fromPin = false end -- a ride's leg keeps the pin's claim on the route
  Nav.dest = { map = map, x = x, y = y, z = z, src = src or "go" }
  GN.DB().dest = { map = map, x = x, y = y, z = z, src = src or "go", fromPin = Nav.fromPin or nil } -- kept so a /reload carries on with the same route
  if type(meta) == "table" then
    applyMeta(Nav.dest, meta)
    applyMeta(GN.DB().dest, meta)
  end
  local d = Nav.dest
  if not z and d.npcId and GN.Anchors.GoalHeight then
    d.z = GN.Anchors.GoalHeight(map, d.npcId, x, y)
    GN.DB().dest.z = d.z
  end
  if not d.z then d.deck = GN.Floor.Deck(map, x, y) end
  d.vertical = d.z ~= nil or GN.Floor.Stacked(map, x, y)
  if Nav.job then GN.Cancel(Nav.job) Nav.job = nil end
  Nav.planToken = (Nav.planToken or 0) + 1
  planning = false
  if status.state == "calc" then Nav.Status(nil) end
  GN.API.Fire("destination", GN.API.Current() and GN.API.Current().destination)
  plan(true)
  Nav.Install()
  return true
end

-- Instant switch to a pre-recorded loose background corpse path (zero wait on release): stitches the player's current graveyard spot
-- and exact corpse coordinates onto the cached route, draws it immediately, and only triggers a quiet background refinement if an endpoint shifted.
function Nav.UseCachedCorpse(map, cx, cy, cached, px, py)
  if type(map) ~= "number" or not GN.GoodXY(cx, cy) or type(cached) ~= "table" or type(cached.points) ~= "table" or #cached.points < 2 then
    return false
  end
  if GN.Goals and GN.Goals.CancelCorpsePrep then GN.Goals.CancelCorpsePrep() end
  Nav.RememberPin()
  if GN.Transport and GN.Transport.StopFollow then GN.Transport.StopFollow() end
  if GN.Test and GN.Test.Clear then GN.Test.Clear(true) end
  if Nav.job then GN.Cancel(Nav.job); Nav.job = nil end
  Nav.planToken = (Nav.planToken or 0) + 1
  planning = false
  if status.state == "calc" then Nav.Status(nil) end

  local pts = {}
  local cpts = cached.points
  local first, last = cpts[1], cpts[#cpts]
  local startShift = (px and py) and sqrt((px - first.x) ^ 2 + (py - first.y) ^ 2) or 0
  local endShift = sqrt((cx - last.x) ^ 2 + (cy - last.y) ^ 2)
  if px and py and startShift > 3 then
    pts[#pts + 1] = { x = px, y = py, z = first.z or 0 }
  end
  for i = 1, #cpts do
    local p = cpts[i]
    pts[#pts + 1] = { x = p.x, y = p.y, z = p.z, kind = p.kind, wet = p.wet, lift = p.lift, liftSecs = p.liftSecs }
  end
  if endShift > 3 then
    pts[#pts + 1] = { x = cx, y = cy, z = last.z or 0 }
  end
  local length = 0
  for i = 2, #pts do
    local a, b = pts[i - 1], pts[i]
    if not (a.kind == "drop" and b.kind == "land") then
      local dx, dy = b.x - a.x, b.y - a.y
      length = length + sqrt(dx * dx + dy * dy)
    end
  end
  local d = { map = map, x = cx, y = cy, src = "corpse" }
  Nav.dest = d
  Nav.fromPin = false
  GN.DB().dest = { map = map, x = cx, y = cy, src = "corpse" }
  local key = map .. ":" .. cx .. ":" .. cy
  local route = {
    ok = true, map = map, goalKey = key, points = pts, base = pts, length = length, length3d = length,
    provisional = true, loose = true, cachedCorpse = true, ms = 0,
  }
  GN.lastRoute = route
  Overlay.Set("route", pts, { map = map, dots = "ends", thick = 1.2, plain = true })
  GN.API.Fire("destination", GN.API.Current() and GN.API.Current().destination)
  GN.API.Fire("route", GN.API.Current())
  Nav.Install()
  -- Always refine quietly in the background so the loose/stitched cache upgrades to the full walkable route while the player runs.
  plan(false)
  return true
end

function Nav.Stop(quiet)
  if not quiet and GN.Goals and GN.Goals.OnManualStop then GN.Goals.OnManualStop() end
  if not quiet and GN.Transport and GN.Transport.StopFollow then GN.Transport.StopFollow() end
  local had = Nav.dest ~= nil
  if had then -- who ended the route, for the arrow's log in /gn info
    local ok, from = pcall(function() return debugstack and debugstack(2, 2, 0) end)
    Nav.lastStop = { at = date("%H:%M:%S"), quiet = quiet and true or false, from = ok and type(from) == "string" and (from:gsub("%s+", " "):sub(1, 140)) or nil }
  end
  if Nav.dest and not quiet then P("autopath stopped") end
  Nav.dest = nil
  Nav.fromPin = false
  GN.DB().dest = nil
  if Nav.job then GN.Cancel(Nav.job) Nav.job = nil end
  Nav.planToken = (Nav.planToken or 0) + 1
  planning = false
  Nav.calcSince = nil
  if status.state == "calc" then Nav.Status(nil) end -- the orange "calculating" line must not outlive the search it showed
  Overlay.Clear("route")
  if had then GN.lastRoute, Nav.score = nil, nil end
  if had then GN.API.Fire("destination", nil) end
end

-- Route score: 100 while you stand on the planned line, falling to 0 at Nav.OFF yards away from it. The drawn line follows you every tenth of a second
-- (its first point is where you stand, the part behind you is dropped) without any search. The planned line (route.base) is never touched by that, so
-- the distance off it stays honest. When you leave it for 0.3 s, only the stretch of about REPAIR yards around you is searched again (a short search
-- from you to a point of the planned line ahead, spread over frames like any search) and joined to the rest of the line; if that fails, the whole
-- route is searched again. The destination or map changing, or the line being used up, also start a full search.
Nav.score = nil
Nav.REPAIR = 150
Nav.DRIFT = 100        -- yards a repaired line may be longer than the line was at the first repair
Nav.BACK = 25          -- yards a repair target may lie further from the pin than the player does
-- A line can outlive the start it was made for. Easing back and repairs join the walker to the stretch of line ahead of him; a walker who takes the
-- straight way (he cut the corner the line goes round) is joined to that old corner again and again. The Maclure Vineyards report (2026-12-05) showed 175 yd
-- of line for a pin 100 yd away, where a search from the spot gives 108. While the walker is off the line, the pin is near and the line is much longer
-- than the straight way, the whole route is searched again (tens of milliseconds at that range) instead of eased back or repaired, at most every
-- FRESH_EVERY seconds. Longer routes keep the repair, because a whole search there takes seconds.
Nav.FRESH_MAX = 500                    -- straight yards to the pin up to which the whole route is searched again
Nav.STALE_RATIO, Nav.STALE_YD = 1.25, 15 -- the line is stale when it is longer than STALE_RATIO times the straight way plus STALE_YD
Nav.FRESH_EVERY = 8
-- The same for a line that has been repaired and eased back so often that it follows an old plan a long way round (the Wetlands report, 2026-12-07: a 1576 yd
-- line for a pin 1334 yd away, where a search from the spot gives 1377; the walker stood on the line, so the "off the line" rule never looked, and the pin
-- was too far for FRESH_MAX). The whole route is searched again when the line is longer than the ratio the last full search reached (route length over the
-- straight way) plus STALE_SLACK, with STALE_YD2 yards of room. A search that does not beat the line leaves it alone (the plan keeps the drawn line while it
-- is as short) and the next look waits FRESH_BACKOFF seconds. Searches of more than FRESH_FAR straight yards, or after one that needed more than FRESH_MS of work,
-- are not started for this (FRESH_MS is the search's own work in ms).
Nav.STALE_SLACK, Nav.STALE_YD2, Nav.STALE_MIN = 0.08, 20, 60
Nav.FRESH_FAR, Nav.FRESH_MS, Nav.FRESH_BACKOFF = 3000, 1000, 45
-- Whether the line (`line` yards from the walker, who is `off` yards from it) is stale for a pin `straight` yards away.
local function stale(d, line, off, straight)
  if off > Nav.BLEND and straight <= Nav.FRESH_MAX then
    -- a legitimate obstacle detour already has a high baseRatio; only treat the line as stale when it exceeds that detour plus slack
    local ratio = d.baseRatio and max(Nav.STALE_RATIO, d.baseRatio + Nav.STALE_SLACK) or Nav.STALE_RATIO
    if line > ratio * straight + Nav.STALE_YD then return true end
  end
  if straight < Nav.STALE_MIN or straight > Nav.FRESH_FAR or (d.planMs or 0) > Nav.FRESH_MS then return false end
  return line > (math.max(1, d.baseRatio or 1) + Nav.STALE_SLACK) * straight + Nav.STALE_YD2
end
local offTicks = 0
local offSince -- when the easing back last failed to find a straight walk (the repair waits for it to keep failing: the floor tracker and tiles may need a moment)
-- The point `Nav.REPAIR` yards along the line from q, the nearest point of segment bi to the player (inside a long segment when need be; a corner 300 yd
-- ahead made a 45 yd repair a 430 yd search). Returns the point and the index of the last line point before it, or nil when less than that is left.
local function repairTarget(base, bi, q, dist)
  dist = dist or Nav.REPAIR
  local from = q or base[bi]
  local cx, cy, cz, acc = from.x, from.y, from.z or 0, 0
  for j = bi + 1, #base do
    local b = base[j]
    local seg = sqrt((b.x - cx) ^ 2 + (b.y - cy) ^ 2)
    if acc + seg >= dist then
      local u = seg > 0 and (dist - acc) / seg or 0
      return { x = cx + (b.x - cx) * u, y = cy + (b.y - cy) * u, z = cz + ((b.z or 0) - cz) * u }, j - 1
    end
    acc = acc + seg
    cx, cy, cz = b.x, b.y, b.z or 0
  end
end

-- True when the line comes back to a spot it has already passed: within its first 300 yd, a point 60 yd or more further along lies within 10 yd (and 5 yd
-- of height) of an earlier one. A real line never does that (switchbacks are further apart or at another height); a line joined to a point behind the
-- player does, because the way back and the old line meet again. Returns the arc length where it closes, or nil.
local function wraps(points)
  local samples, acc, n = {}, 0, #points
  if n < 2 then return nil end
  samples[1] = { x = points[1].x, y = points[1].y, z = points[1].z or 0, s = 0 }
  local carry = 0
  for i = 1, n - 1 do
    local a, b = points[i], points[i + 1]
    local seg = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    local pos = 5 - carry
    while pos <= seg do
      local u = seg > 0 and pos / seg or 0
      samples[#samples + 1] = { x = a.x + (b.x - a.x) * u, y = a.y + (b.y - a.y) * u, z = (a.z or 0) + ((b.z or 0) - (a.z or 0)) * u, s = acc + pos }
      pos = pos + 5
    end
    carry = seg - (pos - 5)
    acc = acc + seg
    if acc > 300 then break end
  end
  for i = 1, #samples do
    local p = samples[i]
    for j = i + 12, #samples do -- 12 samples = 60 yd of line between the two
      local q = samples[j]
      if (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 < 100 and abs(p.z - q.z) < 5 then return q.s end
    end
  end
end

-- Easing back onto the line. A player who is off the planned line is not sent to its nearest corner (that can be behind him, or off to a side, and in open
-- ground it is slower than walking towards a point of the line further on): the drawn line runs from him to a point of the planned line ahead, 2.5 times
-- as far along as he is off it (14 to 90 yd), then follows the planned line. That needs no search. It is used when the straight way to that point is
-- walkable (ground followed sample by sample, no slope over about 40 degrees, no tile that is not loaded); otherwise the repair search below runs.
Nav.REPAIR_WAIT = 1.4 -- seconds the easing back must keep failing before a repair search starts
Nav.REPAIR_WAIT_INDOOR = 0.4 -- tighter repair delay inside interiors/buildings so doorway/room changes re-path promptly
Nav.REPAIR_INDOOR = 35 -- shorter repair anchor distance indoors so re-joins hug hallways instead of cutting across rooms
Nav.BLEND = 3                          -- yards off the line from which it eases back in
Nav.BLEND_MIN, Nav.BLEND_MAX = 14, 90  -- how far along the line the easing aims
Nav.STEER_MAX = 48                     -- cap on continuous Pure-Pursuit lookahead along the macro spine (yd)
Nav.STEER_INDOOR = 4.5                 -- tight interior lookahead (yd) when IsIndoors() is true so guidance never cuts through walls

local function isIndoors()
  return GN.Env and GN.Env.indoors and GN.Env.indoors() == true or false
end

-- Continuous Pure-Pursuit steering directly against the immutable macro spine (route.base) from the player's live position.
-- Decouples arrow guidance from 10 Hz / 1 yd map-line redraws and eliminates the 3 yd blendTarget mode-flip snap.
-- Automatically switches to tight corner-accurate guidance indoors (IsIndoors()) so it never cuts across doorway/room walls.
function Nav.Steer(route, px, py, fz)
  local base = route and (route.base or route.points)
  if type(base) ~= "table" or #base < 2 then return nil end
  local lo = max(1, (route.bi or 1) - 1)
  local off, left, bi, q = along(base, px, py, lo, min(#base - 1, lo + 40), fz, 28)
  if not off or off > Nav.OFF * 2 or (fz and q.z and abs(fz-q.z) > Nav.FLOOR_Z) then off, left, bi, q = along(base, px, py, 1, #base - 1, fz) end
  if not off or not q then return nil end
  if isIndoors() or GN.Floor.Stacked(route.map, px, py) then
    -- Fine-grained interior mode: never cut past the next doorway/hallway corner, and cap lookahead to STEER_INDOOR.
    local nxt = base[bi + 1]
    if nxt then
      local dx, dy = nxt.x - q.x, nxt.y - q.y
      local d2 = dx * dx + dy * dy
      if d2 >= 1 and d2 <= Nav.STEER_INDOOR * Nav.STEER_INDOOR then
        return nxt.x, nxt.y, left + off, off, bi
      end
    end
    local target = repairTarget(base, bi, q, Nav.STEER_INDOOR)
    if not target then target = base[#base] end
    return target.x, target.y, left + off, off, bi
  end
  -- Build a small upcoming slice starting from the live projection q for adaptive curvature/climb lookahead.
  local baseAhead = GN.Arrow and GN.Arrow.AHEAD or 15
  if GN.Arrow and GN.Arrow.SmartAhead then
    local slice = { q }
    local acc = 0
    for i = bi + 1, min(#base, bi + 12) do
      local p = base[i]
      local prev = slice[#slice]
      acc = acc + sqrt((p.x - prev.x) ^ 2 + (p.y - prev.y) ^ 2)
      slice[#slice + 1] = p
      if acc >= baseAhead + 4 then break end
    end
    baseAhead = GN.Arrow.SmartAhead(slice, baseAhead)
  end
  -- Continuous lookahead grows smoothly with off-line distance: running parallel to the spine yields a smooth diagonal rejoin.
  local look = min(Nav.STEER_MAX, baseAhead + 1.4 * max(0, off - 1))
  local target = repairTarget(base, bi, q, look)
  if not target then target = base[#base] end
  return target.x, target.y, left + off, off, bi
end
local function straightWalk(map, x0, y0, z0, target)
  local Mesh, Audit = GN.Mesh, GN.Audit
  if not (Mesh and Audit and Mesh.Peek) then return false end
  local dx, dy = target.x - x0, target.y - y0
  local len = sqrt(dx * dx + dy * dy)
  local n = math.max(1, floor(len / 3))
  local zNow = z0
  for k = 0, n do
    local x, y = x0 + dx * k / n, y0 + dy * k / n
    local r, c = Mesh.TileOf(x, y)
    if not Mesh.Peek(map, r, c) then return false, "tile " .. k end -- never decode a tile from the frame loop
    local z
    if k == 0 then
      -- where the walker stands: the surface under him nearest the height the line has there (the ground may be well above or below the line)
      local gap = math.huge
      for _, cand in ipairs(Mesh.Candidates(map, x, y, z0, 0)) do
        if abs(cand.z - z0) < gap then z, gap = cand.z, abs(cand.z - z0) end
      end
    else
      z = Audit.Surface(map, x, y, zNow, 1.3) -- reach of 3.2 yd per 3 yd: about 46 degrees with the margin
    end
    if not z then return false, "surface " .. k .. " of " .. n end
    zNow = z
  end
  -- the line's height at the target is interpolated between its corners, so rolling ground differs from it by a few yards; another layer (a bridge, a cave) by 10 or more
  return abs(zNow - (target.z or zNow)) <= 7, "end gap " .. floor(abs(zNow - (target.z or zNow)))
end
-- True when target (at segment index tj on base) still lies at least 6 yd ahead of the player's projection q on segment bi.
-- Prevents blendTarget's cache and hysteresis from holding an interpolated point on the same long segment after the player rides past it.
local function targetAhead(base, bi, q, target, tj)
  if not (target and tj) or tj < bi then return false end
  if tj > bi then return true end
  local a, b = base[bi], base[bi + 1]
  if not (a and b) then return false end
  local sx, sy = b.x - a.x, b.y - a.y
  local sl = sqrt(sx * sx + sy * sy)
  if sl < 1e-6 then return false end
  return ((target.x - q.x) * sx + (target.y - q.y) * sy) / sl >= 6
end
-- A straight rejoin has no swim or fall instructions. Keep the planned crossing intact.
local function crossing(base, first, last)
  for i = first, last do
    local p = base[i]
    if p.wet or p.water or p.kind == "drop" or p.kind == "land" then return true end
  end
  return false
end

-- The point of the line to ease back to: the line's nearest point q is often behind a walker who took another way (the road beside it), and a join to a
-- point 14 to 90 yd along from q then makes a V: back to the line, then on (Azurelode to Alterac report, 2026-12-06: 35 yd south-east, then north-east
-- again). The farthest point that the walker reaches by a straight walk, up to Nav.BLEND_FAR yards along, is tried first; the nearer ones follow.
Nav.BLEND_FAR = 160
local function blendTarget(route, base, bi, q, off, px, py, map)
  if isIndoors() then return nil end -- inside buildings/tunnels, never shortcut across doorway corners or walls
  local A = min(Nav.BLEND_MAX, max(Nav.BLEND_MIN, off * 2.5))
  local now = GetTime()
  local c = route.blend
  local function last()
    local l = base[#base]
    return { x = l.x, y = l.y, z = l.z or 0 }, #base - 1
  end
  local cacheValid = c and now - c.t < (c.ok and 0.8 or 0.25) and (c.px - px) ^ 2 + (c.py - py) ^ 2 < 64
    and (not c.ok or targetAhead(base, bi, q, c.target, c.tj))
  if not cacheValid then -- (hysteresis: keep valid ahead blend longer; retry failed sooner; never hold a point behind q)
    local st = GN.Floor and GN.Floor.state
    local z0 = st and st.known and st.z or q.z
    -- Hysteresis: if the previously chosen rejoin target is still ahead of q on base and still walkable, keep it instead of jumping distances.
    if c and c.ok and targetAhead(base, bi, q, c.target, c.tj) then
      local dx, dy = c.target.x - px, c.target.y - py
      local d2 = dx * dx + dy * dy
      if d2 >= 100 and d2 <= Nav.BLEND_FAR * Nav.BLEND_FAR and straightWalk(map, px, py, z0, c.target) then
        c.t, c.px, c.py = now, px, py
        return c.target, c.tj
      end
    end
    c = { t = now, px = px, py = py }
    -- Try farthest smooth rejoin first (prevents V-bends on curved roads); hysteresis above holds the chosen target so it never oscillates.
    for _, dist in ipairs({ max(A, Nav.BLEND_FAR), max(A, Nav.BLEND_FAR * 0.6), A }) do
      local target, tj = repairTarget(base, bi, q, dist)
      if not target then target, tj = last() end
      if crossing(base, bi, tj) then break end
      if not c.tx or (c.tx ~= target.x or c.ty ~= target.y) then
        local ok = straightWalk(map, px, py, z0, target)
        -- the floor tracker may hold another layer for a moment (it follows the mesh as you move): the line's own height here is the next guess
        if not ok and q.z and z0 and abs(q.z - z0) > 1 then ok = straightWalk(map, px, py, q.z, target) end
        if ok then c.tx, c.ty, c.tj, c.ok = target.x, target.y, tj, true c.target = target break end
        c.tx, c.ty = target.x, target.y
        c.ok = false
      end
    end
    route.blend = c
  end
  if c.ok and c.target then return c.target, c.tj end
end

-- Nav.Shortcut(map, pts, maxYd): a joined line (a repair, then the old line) can run back and forth round the corner where it was joined. The farthest corner of pts
-- within maxYd along the line that the first point reaches by a straight walk replaces everything between, when that saves 3 yd or more. Few corners are tried:
-- every try walks the ground a sample at a time.
function Nav.Shortcut(map, pts, maxYd)
  if #pts < 3 then return pts, false end
  local a = pts[1]
  local acc, arcs = 0, {}
  for i = 2, #pts do
    if crossing(pts, i - 1, i) then break end
    acc = acc + sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].y - pts[i - 1].y) ^ 2)
    if acc > (maxYd or 200) then break end
    arcs[#arcs + 1] = { i = i, arc = acc }
  end
  local tried = 0
  for k = #arcs, 2, -1 do
    local e = arcs[k]
    local b = pts[e.i]
    if e.arc - sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) >= 3 then
      tried = tried + 1
      if tried > 6 then break end
      if straightWalk(map, a.x, a.y, a.z or 0, b) then
        local out = { a }
        for i = e.i, #pts do out[#out + 1] = pts[i] end
        return out, true
      end
    end
  end
  return pts, false
end

local function repair(route, bi, px, py, q, dist)
  local d = Nav.dest
  local base = route.base
  if d.retryAt and GetTime() < d.retryAt then return end
  local target, tj = repairTarget(base, bi, q, dist)
  if target and base[tj].kind == "drop" then return plan(false) end
  if not target then return plan(false) end -- less than REPAIR yards of line left
  -- The old line is only worth joining when it leads on. A player who took another way (the road beside a line that goes down a hill) is soon past the
  -- stretch of line the repair was made for, and its point 45 yd along lies behind him: the join then runs back to it and the line grows a loop round the
  -- spot. A point further from the pin than the player is by more than BACK yards is not joined; the whole route is searched from where he stands.
  local dx, dy = d.x - px, d.y - py
  local tx, ty = d.x - target.x, d.y - target.y
  if sqrt(tx * tx + ty * ty) > sqrt(dx * dx + dy * dy) + Nav.BACK then return plan(false) end
  planning = true
  planSince, planKind, planCpu, planAlive = GetTime(), "repair", 0, 0
  Nav.calcSince, Nav.calcDest = GetTime(), { map = d.map, x = target.x, y = target.y }
  local o = opts(false)
  o.live = GN.Hazards and GN.Hazards.Snapshot(d.map, px, py, d)
  o.limit = 4000
  o.maxMs = 1500
  o.noCoarse = true
  local tok = Nav.planToken
  Nav.job = API.Route(nil, { map = d.map, x = target.x, y = target.y, z = target.z }, o, function(res)
    if tok ~= Nav.planToken then return end
    planning = false
    Nav.calcSince = nil
    if not Nav.dest then return end
    if not (res.ok and res.points and #res.points > 0) or res.steepRisk then return plan(false) end
    local new = {}
    for _, p in ipairs(res.points) do new[#new + 1] = p end
    -- The search ends at the join. The outgoing segment belongs to the original route.
    new[#new].wet = base[tj].wet
    for i = tj + 1, #base do new[#new + 1] = base[i] end
    route.live = o.live
    if not route.live and not GN.Floor.Stacked(route.map, px, py) then new = Nav.Shortcut(route.map, new, 200) end
    if wraps(new) then return plan(false) end -- the join comes back to a spot the line has passed: search the whole route instead
    local left = 0
    for i = 1, #new - 1 do left = left + sqrt((new[i + 1].x - new[i].x) ^ 2 + (new[i + 1].y - new[i].y) ^ 2) end
    -- Repairs only ever shorten a line (the player moves on) or swap a stretch of it for a similar one. A line longer than the one the first repair found,
    -- by more than a stretch of detour, has drifted (a report once showed 1900 yd of line for a pin 110 yd away): search the whole route.
    route.cap = route.cap or (route.length or left) + Nav.DRIFT
    if left > route.cap then return plan(false) end
    route.base, route.points, route.length, route.bi, route.blend = new, new, left, 1, nil
    d.misses, d.retryAt = nil, nil -- a repair that worked: the next failed plan starts counting again
    GN.lastRoute = route
    Overlay.Set("route", new, { map = route.map, dots = "ends", thick = 1.2, plain = true })
  end)
end

-- Internals the automatic tests call (tools/AutoTest.lua).
Nav.Test = {
  along = along, repairTarget = repairTarget, blendTarget = blendTarget, wraps = wraps, straightWalk = straightWalk,
  sample = sampleCarriedWith, isCarried = isCarried,
  resetCarried = function() carriedUntil, cpx, cpy, cpt, cmap, cui, chits = 0, nil, nil, 0, nil, nil, 0 end,
  planInfo = function() return planning, planKind, planSince end,
}

-- A route from the shortcut table comes smoothed round its gates only (route.rough). The stretch ahead of the walker is searched again here, a window at a
-- time, and the new points are kept where they are clearly shorter, so the far parts cost nothing until the walker nears them. The walker's own segment is
-- never touched. Returns nothing.
Nav.POLISH_AHEAD = 1200 -- yards of route ahead of the walker that are kept polished
local function polish(route, base, bi, map)
  local st = route.polish
  if not st or st.base ~= base then st = { base = base, idx = bi + 2 }; route.polish = st end
  if st.idx < bi + 2 then st.idx = bi + 2 end
  if st.idx >= #base - 1 then route.rough = nil return end
  local ahead = 0
  for i = bi + 1, st.idx - 1 do
    local a, b = base[i], base[i + 1]
    if not (a.kind == "drop" and b.kind == "land") then ahead = ahead + sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) end
    if ahead > Nav.POLISH_AHEAD then return end
  end
  local a = st.idx
  Nav.polishJob = GN.Run(function() return GN.Gates.Polish(map, base, a, { live = route.live }) end, function(ok, res)
    Nav.polishJob = nil
    if not ok then st.idx = #base return GN.Fail("route polish", res) end
    if GN.lastRoute ~= route or route.base ~= base then return end
    if not res then st.idx = #base return end
    -- the window was found from a on (points with a drop are stepped over); the walker must still be before it
    local n = res.points and #res.points or 0
    local from = res.b - (res.span or 0)
    if n >= 2 and res.span and (route.bi or 1) + 1 < from then
      local tail = {}
      for i = res.b + 1, #base do tail[#tail + 1] = base[i] end
      for i = #base, from, -1 do base[i] = nil end
      for _, p in ipairs(res.points) do base[#base + 1] = p end
      st.idx = #base
      for _, p in ipairs(tail) do base[#base + 1] = p end
      if route.length and res.saved then route.length = route.length - res.saved end
      route.redraw = true
    else
      st.idx = res.b
    end
  end)
end

-- The chat line for a search the watch stopped, by kind.
local STOPPED = {
  repair = LocKey("autopath: the repair search ran %.0f s without an answer and was stopped"), trip = LocKey("autopath: the trip search ran %.0f s without an answer and was stopped"),
  route = LocKey("autopath: the route search ran %.0f s without an answer and was stopped"),
}

function Nav.Install()
  if Nav.frame or not CreateFrame then return end
  Nav.frame = CreateFrame("Frame")
  local acc, lastDrawX, lastDrawY = 0, nil, nil
  local sacc = 0
  Nav.frame:SetScript("OnUpdate", GN.Timed("autopath", function(_, dt)
    -- Instances: the client hides the player entirely, so nothing runs. Combat: the route stays and its line to the next node keeps following the
    -- player (when the position can be read), but nothing is planned, repaired or started.
    local blocked, why = GN.Restricted()
    if blocked and why ~= "combat" then return end
    local combat = blocked
    sacc = sacc + dt
    if sacc >= 0.5 then sacc = 0; sampleCarried() end
    local d = Nav.dest
    if not d then Nav.score = nil return end
    if isCarried() then return end
    -- A search that is being run is alive however slowly the frames give it its turn (a few milliseconds a frame on a busy client): the watch only
    -- counts the time since it last ran. It still stops at 15 minutes in all; searches are bounded by their own step and work limits.
    local jb = Nav.job
    if planning and jb and jb.cpu and jb.cpu > planCpu then planCpu, planAlive = jb.cpu, GetTime() end
    if planning and planKind and (GetTime() - math.max(planSince, planAlive) > WATCH[planKind] or GetTime() - planSince > 900) then
      local kind = planKind
      P(STOPPED[kind] or STOPPED.route, GetTime() - planSince)
      GN.Log("nav", { event = "watchdog", kind = kind, secs = floor(GetTime() - planSince) })
      if Nav.job then GN.Cancel(Nav.job) Nav.job = nil end
      Nav.planToken = (Nav.planToken or 0) + 1
      planning, planKind, Nav.calcSince = false, nil, nil
      if status.state == "calc" then Nav.Status(nil) end
      if kind == "repair" then offTicks = 0; offSince = nil; acc = 0; return plan(false) end
      d.failed, d.reason = true, "timeout"
      lastPlan, lastX, lastY = GetTime(), select(2, GN.PlayerWorld()) or 0, select(3, GN.PlayerWorld()) or 0
      Nav.Status("fail", L["The route search took too long and was stopped; it will try again after you move on"])
      return
    end
    acc = acc + dt
    if acc < 0.1 then return end
    acc = 0
    local map, px, py = GN.PlayerWorld()
    if not map then return end
    local arrive = d.arrive or Nav.ARRIVE
    if map == d.map and d.src ~= "quest" and sqrt((d.x - px) ^ 2 + (d.y - py) ^ 2) <= arrive and sameFloor(d, px, py) then
      return arriveNow(map, px, py)
    end
    if GN.Floor.state.airborne and GN.Floor.state.map == map then return end
    if planning then
      -- A preview drawn from a previous position must not keep steering through
      -- buildings while the complete route or local repair is still running.
      local old = GN.lastRoute
      if old and old.ok and old.points and old.map == map and #old.points > 1 then
        local first = old.points[1]
        if (px-first.x)^2 + (py-first.y)^2 > Nav.OFF^2 then
          local st = GN.Floor and GN.Floor.state
          local off = along(old.base or old.points, px, py, nil, nil, st and st.known and st.z or nil)
          if off and off > Nav.OFF then
            GN.lastRoute, Nav.score = nil, nil
            Overlay.Clear("route")
          end
        end
      end
      return
    end
    if combat and d.waitLand then return end
    if d.waitLand then
      d.waitLand = nil
      Nav.Status(nil)
      return plan(true)
    end
    local route = GN.lastRoute
    local timeUp = GetTime() - lastPlan >= Nav.EVERY
    if not (route and route.ok and route.points) then
      Nav.score = nil
      if combat then return end
      if d.failed then
        -- a failed search costs 10 to 20 seconds of work: try again only after the player has moved well away from where it failed
        if timeUp and sqrt((px - lastX) ^ 2 + (py - lastY) ^ 2) > 300 then plan(false) end
      elseif timeUp then plan(false) end -- no route yet: try again now and then
      return
    end
    local base = route.base or route.points
    -- the segments around where you were last: the line may pass close to itself (hairpins, spiral stairs, bridges), so stay within a tight
    -- local arc window and prefer segments matching the player's known floor z before falling back to a full scan
    local st = GN.Floor.state
    local fz = st.known and st.map == map and not st.off and st.x and (px-st.x)^2+(py-st.y)^2 <= 36 and st.z or nil
    local lo = math.max(1, (route.bi or 1) - 1)
    local off, left, bi, q = along(base, px, py, lo, math.min(#base - 1, lo + 40), fz, 28)
    if not off or off > Nav.OFF or (fz and q.z and abs(fz-q.z) > Nav.FLOOR_Z) then off, left, bi, q = along(base, px, py, 1, #base - 1, fz) end
    if not off or map ~= d.map then Nav.score = 0; if combat then return end return plan(false) end
    if fz and q.z and abs(fz-q.z) > 5 and GN.Floor.Stacked(map, px, py) and not combat and not GN.Floor.state.airborne
      and timeUp and not (base[bi].lift or base[bi+1].lift) then
      d.floorChanged = true
      return plan(false)
    end
    route.bi = bi
    -- Replan only for a new threat on the next 45 yards of an inexpensive local walk.
    local H = GN.Hazards
    if not combat and H and H.pending and d.src ~= "corpse" and not route.rough
      and (d.planMs or 0) <= Nav.FRESH_MS and GetTime() - lastPlan >= 6 then
      H.pending = nil
      local risk = H.liveCosts[H.Snapshot(map, px, py, d)]
      if risk then
        local previous = H.liveCosts[route.live]
        for yards = 5, 45, 5 do
          local pt = repairTarget(base, bi, q, yards)
          if not pt then break end
          if risk(pt.x, pt.y) > (previous and previous(pt.x, pt.y) or 1) + 0.5 then return plan(false) end
        end
      end
    end
    Nav.score = math.max(0, math.min(100, floor(100 * (1 - math.max(0, off - 1.5) / (Nav.OFF - 1.5)))))
    if not combat and GetTime() >= (d.freshAt or 0) then
      local straight = sqrt((d.x - px) ^ 2 + (d.y - py) ^ 2)
      if stale(d, left + off, off, straight) then
        d.freshAt = GetTime() + Nav.FRESH_EVERY
        GN.Log("nav", { event = "fresh", line = floor(left + off), straight = floor(straight), off = floor(off), ratio = d.baseRatio and floor(d.baseRatio * 100) / 100 })
        return plan(false)
      end
    end
    local indoor = isIndoors() or GN.Floor.Stacked(map, px, py)
    local blendT, blendJ
    if off > Nav.BLEND and not indoor and not route.live then blendT, blendJ = blendTarget(route, base, bi, q, off, px, py, map) end
    local offCap = indoor and min(Nav.OFF, 4.5) or Nav.OFF
    if off > offCap and not combat and not blendT then
      offTicks = offTicks + 1
      offSince = offSince or GetTime()
      local waitNeed = indoor and Nav.REPAIR_WAIT_INDOOR or Nav.REPAIR_WAIT
      local tickNeed = indoor and 2 or 3
      if offTicks >= tickNeed and GetTime() - offSince >= waitNeed then
        offTicks = 0; offSince = nil
        return repair(route, bi, px, py, q, indoor and Nav.REPAIR_INDOOR or nil)
      end
      return
    end
    if not combat then offTicks = 0; offSince = nil end
    if left <= arrive and d.src ~= "quest" then -- (a quest route stays, and its line is trimmed to you below)
      if combat then return end
      if d.vertical and not GN.Floor.AtHeight(map, px, py, base[#base].z) then
        -- Rebuild a guessed route once movement identifies a different floor.
        if fz and not GN.Floor.state.airborne and timeUp then d.floorChanged = true; return plan(false) end
        return
      end
      if d.nearest and not route.provisional and (base[#base].x - px) ^ 2 + (base[#base].y - py) ^ 2 <= arrive * arrive then return arriveNow(map, px, py, LocKey("autopath: arrived at the closest walkable spot to the pin")) end
      if not route.provisional and type(route.snapTo) == "number" and route.snapTo > 0 then
        local lastPt = base[#base]
        if lastPt and sqrt((lastPt.x - px) ^ 2 + (lastPt.y - py) ^ 2) <= arrive then
          return arriveNow(map, px, py)
        end
      end
      return plan(false)
    end
    if route.rough and not combat and not Nav.polishJob and GN.Gates then polish(route, base, bi, map) end
    if not lastDrawX or route.redraw or (px - lastDrawX) ^ 2 + (py - lastDrawY) ^ 2 >= 1 then
      lastDrawX, lastDrawY, route.redraw = px, py, nil
      -- The first point is where the walker stands: wet only when the line is wet where he is on it. A walker beside a river whose nearest line point is in
      -- the ford drew the whole first leg in the water colour (2026-12-06 report: "thinks we're in water"), with the ford's height (37) for ground at 45.
      local onLine = off <= Nav.BLEND
      local kept = { { x = px, y = py, z = (not onLine and fz) or q.z, wet = onLine and q.wet or false } }
      local from = bi + 1
      if blendT then
        kept[2] = { x = blendT.x, y = blendT.y, z = blendT.z, wet = base[blendJ] and base[blendJ].wet or false }
        from = blendJ + 1
      end
      for i = from, #base do kept[#kept + 1] = base[i] end
      route.points, route.length = kept, left + off
      Overlay.Set("route", kept, { map = route.map, dots = "ends", thick = 1.2, plain = true })
    end
  end))
end

local lastPin

-- Records the current world map pin so a later re-emitted USER_WAYPOINT_UPDATED for the same spot is not mistaken for a new click.
function Nav.RememberPin()
  local pin = GN.MapPin and GN.MapPin()
  if pin then
    lastPin = { map = pin.map, x = pin.x, y = pin.y, t = lastPin and lastPin.map == pin.map and abs(lastPin.x - pin.x) < 2 and abs(lastPin.y - pin.y) < 2 and lastPin.t or 0 }
  end
end

-- After a /reload or login the saved destination is routed again (a pin only if it is still set). Waits a moment for the player
-- position and map data to be ready.
GN.On("PLAYER_LOGIN", function() Nav.Install(); Nav.RememberPin() end) -- the carried-by-a-vehicle check runs from login
GN.On("PLAYER_ENTERING_WORLD", function(_, initialLogin, reloading)
  if not lastPin then Nav.RememberPin() end
  local d = GN.DB().dest
  if not d or Nav.dest then return end
  -- Trip itineraries are session-only. API destinations survive UI reloads but expire on a new login.
  if type(d) ~= "table" or d.src == "trip" or (d.src == "api" and initialLogin == true and not reloading) then
    GN.DB().dest = nil
    return
  end
  if (d.src == "pin" or d.fromPin) and not (GN.MapPin and GN.MapPin()) then GN.DB().dest = nil return end
  if d.src == "corpse" and not GN.IsGhost() then GN.DB().dest = nil return end -- the way back to a body is over once you are alive
  if GN.IsGhost() and d.src ~= "corpse" and GN.Goals and GN.Goals.CorpseAuto and GN.Goals.CorpseAuto() then return end -- corpse takes priority over a leftover pre-death goal
  Nav.Install()
  local waited = 0
  local f = CreateFrame("Frame")
  f:SetScript("OnUpdate", function(self, dt)
    waited = waited + dt
    if waited < 2 then return end
    self:SetScript("OnUpdate", nil)
    if Nav.dest or not GN.DB().dest then return end
    local map = GN.PlayerWorld()
    local dd = GN.DB().dest
    if type(dd) ~= "table" or type(dd.map) ~= "number" or not GN.GoodXY(dd.x, dd.y) then GN.DB().dest = nil return end -- a damaged save is dropped, not replayed on every login
    if GN.IsGhost() and dd.src ~= "corpse" and GN.Goals and GN.Goals.CorpseAuto and GN.Goals.CorpseAuto() then return end
    if map and map == dd.map then
      P("autopath: carrying on to map %s", GN.Zone(dd.map, dd.x, dd.y) or "?")
      Nav.fromPin = dd.fromPin == true -- (a trip's leg does not change it in GoTo, so the saved claim is put back first)
      Nav.GoTo(dd.map, dd.x, dd.y, dd.z, dd.src)
      if GN.Goals and GN.Goals.Restore then GN.Goals.Restore(dd) end
    end
  end)
end)

-- A pin set on the world map becomes the destination at once; removing the pin stops that route.
Nav.pinEvents = {} -- the last few pin events the client sent (shown in the route info report)
GN.On("USER_WAYPOINT_UPDATED", function()
  local pin = GN.MapPin and GN.MapPin()
  if pin then
    -- Another addon that also sets a pin on a map click makes the client send this event twice for one spot: the second does not start the route again.
    -- While running back to a corpse as a ghost, a re-emitted event for a pin that was already set (zone load, spirit release, addon refresh) must not override the corpse route.
    local now = GetTime()
    local samePin = lastPin and lastPin.map == pin.map and abs(lastPin.x - pin.x) < 2 and abs(lastPin.y - pin.y) < 2
    local dup = samePin and now - lastPin.t < 0.3
    local staleGhostPin = samePin and GN.IsGhost() and Nav.dest and Nav.dest.src == "corpse"
    lastPin = { map = pin.map, x = pin.x, y = pin.y, t = now }
    local ev = Nav.pinEvents
    ev[#ev + 1] = { at = date("%H:%M:%S"), map = pin.map, x = floor(pin.x), y = floor(pin.y), repeated = (dup or staleGhostPin) and true or false }
    if #ev > 6 then table.remove(ev, 1) end
    if dup or staleGhostPin then return end
    local wpc = C_Map.GetUserWaypoint()
    if wpc and wpc.position and (wpc.position.x <= 0.0005 or wpc.position.y <= 0.0005 or wpc.position.x >= 0.9995 or wpc.position.y >= 0.9995) then
      -- the client clamps a pin set beyond a map's edge onto the edge; it is still where you pointed, so route there and say so
      GN.Log("pin", { edge = "edge of the map", map = pin.map, x = floor(pin.x), y = floor(pin.y) })
      P("pin on the edge of its map: routing to world %d, %d", floor(pin.x), floor(pin.y))
    end
    -- With /debug on, record what the client says the pin is and where a known landmark (Menethil Harbor, -3792, -783) lies on the same map:
    -- a pin placed on the landmark must come out near it. This is how the pin-to-world conversion is checked.
    if GN.Debug and GN.Debug.on then
      local wp = C_Map.GetUserWaypoint()
      local rec = { map = pin.map, x = floor(pin.x), y = floor(pin.y) }
      if wp and wp.position then
        rec.uiMap, rec.mu, rec.mv = wp.uiMapID, floor(wp.position.x * 10000) / 100, floor(wp.position.y * 10000) / 100
        local okI, info = pcall(C_Map.GetMapInfo, wp.uiMapID)
        rec.mapName = okI and info and info.name or nil
        local okA, at = pcall(C_Map.GetMapInfoAtPosition, wp.uiMapID, wp.position.x, wp.position.y)
        rec.under = okA and at and at.name or nil
        local okM, _, mp = pcall(C_Map.GetMapPosFromWorldPos, 0, CreateVector2D(-3792.3, -783.3), wp.uiMapID)
        if okM and mp then rec.menethilU, rec.menethilV = floor(mp.x * 10000) / 100, floor(mp.y * 10000) / 100 end
      end
      GN.Log("pin", rec)
      local line = "pin on %s %s,%s (%s) -> world %d, %d" -- (for the author, so it has no translation)
      P(line, tostring(rec.mapName), tostring(rec.mu), tostring(rec.mv), tostring(rec.under or "?"), rec.x, rec.y)
    end
    Nav.GoTo(pin.map, pin.x, pin.y, nil, "pin")
  elseif Nav.dest and (Nav.dest.src == "pin" or Nav.fromPin) then
    lastPin = nil
    local ev = Nav.pinEvents
    ev[#ev + 1] = { at = date("%H:%M:%S"), cleared = true }
    if #ev > 6 then table.remove(ev, 1) end
    Nav.Stop()
  end
end)

-- Remove every route, destination and drawn line.
function GN.Reset()
  if GN.Transport and GN.Transport.StopFollow then GN.Transport.StopFollow() end
  Nav.Stop(true)
  if GN.Test and GN.Test.Clear then GN.Test.Clear(true) end
  Overlay.ClearAll()
  GN.lastRoute = nil
  P("all routes cleared")
end
