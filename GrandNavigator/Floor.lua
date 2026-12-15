-- Grand Navigator floor: which layer of the mesh the player stands on. The client gives no player height, so this is inferred:
--  1. one layer under the player's (x, y): that one;
--  2. several: the player was on a layer a moment ago and may only have walked (or fallen) to a polygon the mesh connects to it, so
--     each hypothesis is followed along the mesh and those with no connection to the new position are dropped;
--  3. anchors (NPC interaction, /gn anchor) cut the hypotheses to those at the anchor's height;
--  4. /gn floor N forces a layer by hand;
--  5. a ride (flight path, boat, zeppelin, tram) that ends at a transport node narrows an unknown floor to the layer at the height of that node;
--  6. in a lift's shaft the player may be at any of its stops, so the hypotheses are the floors at every stop, followed from there once the player steps off.
-- Floor never guesses: while more than one layer remains the state says so, and a search starts from all of them (cheapest wins).
-- Teleports and loading screens end the trail: the hypotheses restart from every layer under the new position.

local GN = GrandNavigator
local Floor, Mesh = GN.Floor, GN.Mesh
local sqrt, abs, floor, huge = math.sqrt, math.abs, math.floor, math.huge

Floor.JUMP = 70   -- yards between two samples beyond which the trail is cut (hearth, teleport, summon, loading screen)
Floor.SNAP = 3    -- yards of mesh edge tolerated under the player
Floor.SHAFT = 5   -- yards from a lift's shaft within which the player may be riding it

-- The floors at the stops of a lift whose shaft the player stands in (the board points Search uses for the ride), or nil when there is none.
local function liftShaft(map, x, y)
  local near = GN.Search.LiftsNear and GN.Search.LiftsNear(map, x, y, Floor.SHAFT)
  if not near or #near == 0 then return nil end
  local list = {}
  for _, l in ipairs(near) do
    for _, b in pairs(l.boards) do if b then list[#list + 1] = { gid = b.gid, z = b.z } end end
  end
  return #list > 0 and list or nil
end

local state = { hyp = {}, known = false, how = "none" }
Floor.state = state
local lastLogged = { key = "" }

-- BFS over polygons from gid, never leaving radius yards of (x, y) (centre distance, plus the polygon's own size margin).
-- Returns a set of reachable gids. Walks links and drops (a fall goes down); steep ground only downhill is not checked: a short walk's
-- worth of connection is enough to tell layers apart.
local function reach(map, gid, x, y, radius, limit)
  local seen = { [gid] = true }
  local queue, head = { gid }, 1
  local count = 0
  local rr = (radius + 14) ^ 2
  while head <= #queue and count < limit do
    local g = queue[head]; head = head + 1
    count = count + 1
    local t, p = Mesh.Of(map, g)
    if t then
      for k = t.ls[p], t.ls[p + 1] - 1 do
        local w = t.nb[k]
        if not seen[w] then
          local tw, pw = Mesh.Of(map, w)
          if tw then
            local cx, cy = Mesh.Centre(tw, pw)
            if (cx - x) ^ 2 + (cy - y) ^ 2 <= rr then seen[w] = true; queue[#queue + 1] = w end
          end
        end
      end
      local dl = t.drops[p]
      if dl then for _, d in ipairs(dl) do if not seen[d.to] then seen[d.to] = true; queue[#queue + 1] = d.to end end end
    end
    if count % 64 == 0 then GN.Slice() end
  end
  return seen
end
Floor.Reach = reach

local function setHyp(map, cands, how)
  state.hyp = {}
  for _, c in ipairs(cands) do state.hyp[#state.hyp + 1] = { gid = c.gid, z = c.z } end
  local layers = Mesh.Layers(cands)
  state.layers = #layers
  state.known = #layers == 1
  state.how = how
  state.z = state.known and layers[1].z or nil
end

local function record()
  local key = (state.known and "K" or "A") .. state.how .. (state.layers or 0)
  local zs = {}
  for _, h in ipairs(state.hyp) do zs[#zs + 1] = floor(h.z * 10) / 10 end
  if key ~= lastLogged.key then
    lastLogged.key = key
    GN.Trace("floor", "%s (%s), %d layer(s)%s", state.known and "known" or "not known", tostring(state.how), state.layers or 0, state.known and state.z and string.format(", z %.1f", state.z) or "")
    GN.Log("floor", { map = state.map, x = state.x, y = state.y, known = state.known, how = state.how, layers = state.layers, heights = zs })
  end
end

-- A /reload or a login puts the player back where he stood, but the client still cannot say on which floor. The floor known at the last sample is
-- kept in the saved variables (GrandNavigatorDB.floorMemo) and used as an anchor when the first position of the new session is within RECALL_YD of
-- it, on the same map, and the memo is not older than RECALL_SECONDS. A teleport, a long absence or a damaged memo leaves the floor ambiguous as before.
Floor.RECALL_YD, Floor.RECALL_SECONDS = 12, 900
local function wall() return time and time() or 0 end
local lastMemoAt, lastMemoX, lastMemoY = -1e9, nil, nil
function Floor.Remember(force)
  if not (state.known and type(state.z) == "number" and state.map and state.x and state.y) then return false end
  local now = GetTime and GetTime() or 0
  local moved = lastMemoX and sqrt((state.x - lastMemoX) ^ 2 + (state.y - lastMemoY) ^ 2) or huge
  if not force and now - lastMemoAt < 5 and moved < 3 then return false end
  lastMemoAt, lastMemoX, lastMemoY = now, state.x, state.y
  GN.DB().floorMemo = { map = state.map, x = floor(state.x * 10) / 10, y = floor(state.y * 10) / 10, z = floor(state.z * 10) / 10, at = wall() }
  return true
end
-- Returns true when the memo narrowed the floor.
function Floor.Recall(map, x, y)
  local m = GN.DB().floorMemo
  if type(m) ~= "table" or m.map ~= map then return false end
  if not (GN.Finite(m.x) and GN.Finite(m.y) and GN.Finite(m.z) and GN.Finite(m.at)) then return false end
  if wall() - m.at > Floor.RECALL_SECONDS or wall() < m.at then return false end
  if (m.x - x) ^ 2 + (m.y - y) ^ 2 > Floor.RECALL_YD ^ 2 then return false end
  local rec = Floor.Anchor(map, x, y, m.z, 2.5, "memory")
  return rec.kept > 0 and state.how == "memory"
end
GN.On("PLAYER_LOGOUT", function() Floor.Remember(true) end)

-- Feeds a position. Must run where yielding is allowed (a GN.Run job) or accept a decode hitch.
function Floor.Update(map, x, y)
  local prevX, prevY, prevMap = state.x, state.y, state.map
  local cands = Mesh.Candidates(map, x, y, nil, Floor.SNAP)
  state.map, state.x, state.y, state.t = map, x, y, GetTime and GetTime() or 0
  local shaft = liftShaft(map, x, y)
  if shaft then
    state.off = false
    state.wasOff = true -- the step off the lift is followed from these floors even if it is short
    setHyp(map, shaft, "lift")
    record()
    return state
  end
  if #cands == 0 then
    state.off = true
    state.wasOff = true -- the next update on the mesh follows the hypotheses even if the player has hardly moved
    return state
  end
  state.off = false
  local layers = Mesh.Layers(cands)
  local moved = prevX and sqrt((x - prevX) ^ 2 + (y - prevY) ^ 2) or huge
  if prevMap ~= map or #state.hyp == 0 or moved > Floor.JUMP then
    setHyp(map, cands, #layers == 1 and "single" or "reset")
    if prevX == nil and #layers > 1 then Floor.Recall(map, x, y) end -- the first sample after a /reload or login: where the last session left the player
    record()
    return state
  end
  if moved < 0.4 and not state.wasOff then return state end
  state.wasOff = false
  -- Follow the hypotheses to the new position. The candidates include the nearest polygon of every other layer within SNAP yards, so a player
  -- standing in the margin of their own layer (next to a wall, where only another layer has a polygon under the exact point) is not moved
  -- to that other layer.
  local ext = Mesh.Candidates(map, x, y, nil, Floor.SNAP, true)
  local keep, kept = {}, {}
  local radius = moved + 6
  for _, h in ipairs(state.hyp) do
    local seen = reach(map, h.gid, x, y, radius, 700)
    for _, c in ipairs(ext) do
      if seen[c.gid] and not kept[c.gid] then kept[c.gid] = true; keep[#keep + 1] = c end
    end
  end
  if #keep == 0 then
    setHyp(map, cands, "lost")
  else
    local was = state.how
    setHyp(map, keep, state.known and "follow" or (was == "reset" or was == "lost") and "follow" or was)
    if state.how == "single" then state.how = "follow" end
  end
  -- Player anchors near here narrow it further.
  if not state.known then
    for _, n in ipairs(GN.Anchors.Near(map, x, y)) do
      local sel = {}
      for _, c in ipairs(cands) do if abs(c.z - n.a.z) <= 2.5 then sel[#sel + 1] = c end end
      if #sel > 0 and #sel < #cands then setHyp(map, sel, "anchor") break end
    end
  end
  record()
  return state
end

-- Size of the same-height patch around a polygon (polygons joined without a step of more than 2.5 yd), counted up to limit. A roof or a
-- ledge is a small patch; a street or a field is a large one.
local function patchSize(map, gid, limit)
  local t0, p0 = Mesh.Of(map, gid)
  if not t0 then return 0 end
  local _, _, z0 = Mesh.Centre(t0, p0)
  local seen, queue, head = { [gid] = true }, { gid }, 1
  while head <= #queue and #queue < limit do
    local g = queue[head]; head = head + 1
    local t, p = Mesh.Of(map, g)
    local _, _, zg = Mesh.Centre(t, p)
    for k = t.ls[p], t.ls[p + 1] - 1 do
      local w = t.nb[k]
      if not seen[w] then
        local tw, pw = Mesh.Of(map, w)
        if tw then
          local _, _, zw = Mesh.Centre(tw, pw)
          if abs(zw - zg) <= 2.5 and abs(zw - z0) <= 8 then seen[w] = true; queue[#queue + 1] = w end
        end
      end
    end
    if head % 64 == 0 then GN.Slice() end
  end
  return #queue
end

-- When the floor is ambiguous, nothing says which stacked layer the player is on. The ground under a city or a bridge (a flat sheet the
-- player cannot normally reach) and the roofs above are both worse guesses than the highest layer that is a real surface: the highest
-- layer whose patch has at least MINPATCH polygons. Returns the polygon ids of that layer, or nil to leave all hypotheses open.
Floor.MINPATCH = 120
function Floor.Prefer()
  if state.known or #state.hyp < 2 then return nil end
  -- ground in a closed pocket (the flat terrain under a city floor, an unreachable roof) is never chosen while an open layer exists
  local open = Mesh.OpenOnly(state.map, state.hyp)
  local layers = Mesh.Layers(open)
  if #layers < 1 then return nil end
  if #layers == 1 then
    local one = {}
    for _, c in ipairs(layers[1].cands) do one[#one + 1] = c.gid end
    if #open == #state.hyp then return nil end
    return one, layers[1].z
  end
  local bestI, bestN = nil, -1
  for i = #layers, 1, -1 do
    local n = 0
    for _, c in ipairs(layers[i].cands) do
      local s = patchSize(state.map, c.gid, Floor.MINPATCH)
      if s > n then n = s end
    end
    if n >= Floor.MINPATCH then bestI = i break end
    if n > bestN then bestI, bestN = i, n end
  end
  local list = {}
  for _, c in ipairs(layers[bestI].cands) do list[#list + 1] = c.gid end
  return list, layers[bestI].z
end

-- An anchor: the player is at (x, y) at height z (within tol).
function Floor.Anchor(map, x, y, z, tol, source)
  local cands = Mesh.Candidates(map, x, y, nil, Floor.SNAP)
  local sel = {}
  for _, c in ipairs(cands) do if abs(c.z - z) <= tol then sel[#sel + 1] = c end end
  local rec = { map = map, x = x, y = y, z = z, tol = tol, source = source, candidates = #cands, kept = #sel }
  if #sel > 0 then
    state.map, state.x, state.y = map, x, y
    setHyp(map, sel, source)
    rec.layers = state.layers
    record()
  end
  GN.Log("anchor", rec)
  return rec
end

-- Forces the n-th layer (lowest first) under the player's last position.
function Floor.Force(n)
  if not state.x then return false, "no position yet" end
  local cands = Mesh.Candidates(state.map, state.x, state.y, nil, Floor.SNAP)
  local layers = Mesh.Layers(cands)
  if not layers[n] then return false, "there are " .. #layers .. " layers here" end
  setHyp(state.map, layers[n].cands, "manual")
  record()
  return true
end

-- Layers under the player right now, lowest first: { { z, gids = {...}, current = bool } }.
function Floor.Layers()
  if not state.x then return {} end
  local cands = Mesh.Candidates(state.map, state.x, state.y, nil, Floor.SNAP)
  local layers = Mesh.Layers(cands)
  local inHyp = {}
  for _, h in ipairs(state.hyp) do inHyp[h.gid] = true end
  local out = {}
  for i, layer in ipairs(layers) do
    local item = { z = layer.z, gids = {}, current = false }
    for _, c in ipairs(layer.cands) do item.gids[#item.gids + 1] = c.gid; if inHyp[c.gid] then item.current = true end end
    out[i] = item
  end
  return out
end

-- Polygon ids a search may start from (all hypotheses), and whether the floor is known.
function Floor.Polys()
  local list = {}
  for _, h in ipairs(state.hyp) do list[#list + 1] = h.gid end
  return list, state.known
end

-- Floor.LAND_YD: how near a transport node a set-down must be for its height to count; LAND_TOL: how far a layer may lie from that height.
Floor.LAND_YD, Floor.LAND_TOL = 40, 4
local wasCarried = false
-- When a ride ends (a flight path, a boat, a zeppelin, the tram) the trail is lost and a city with stacked floors leaves several layers under the player. The
-- ride ends at a transport node whose height is known, so a floor that is still unknown is narrowed to the layer at that height. Returns true when it did.
function Floor.Land(map, x, y)
  local carried = GN.Nav and GN.Nav.IsCarried and GN.Nav.IsCarried() and true or false
  local landed = wasCarried and not carried
  wasCarried = carried
  if not landed or state.known or not (GN.Transport and GN.Transport.NodeAt) then return false end
  local node = GN.Transport.NodeAt(map, x, y, Floor.LAND_YD)
  if not node then return false end
  local rec = Floor.Anchor(map, x, y, node.z, Floor.LAND_TOL, "landing")
  return rec.kept > 0 and state.how == "landing"
end

-- Samples the player every 0.25 s (when anything wants the floor).
local acc = 0
Floor.want = false -- set by the overlay, a tracked route and /gn rec
function Floor.Tick(dt)
  acc = acc + dt
  if acc < 0.25 or not Floor.want or GN.Busy() then return end
  acc = 0
  if GN.Restricted() then return end
  local map, x, y = GN.PlayerWorld()
  if not map or not GN.Mesh.Has(map) then return end
  GN.Run(function() Floor.Update(map, x, y); Floor.Land(map, x, y); Floor.Remember() end)
end
if CreateFrame then
  local f = CreateFrame("Frame")
  f:SetScript("OnUpdate", GN.Timed("floor tracker", function(_, dt) Floor.Tick(dt) end))
end
