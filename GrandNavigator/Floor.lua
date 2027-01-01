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
local L = GN.L
local Floor, Mesh = GN.Floor, GN.Mesh
local sqrt, abs, floor, huge = math.sqrt, math.abs, math.floor, math.huge

Floor.JUMP = 70   -- yards between two samples beyond which the trail is cut (hearth, teleport, summon, loading screen)
Floor.SNAP = 3    -- yards of mesh edge tolerated under the player
Floor.SHAFT = 5   -- yards from a lift's shaft within which the player may be riding it
Floor.TRAIL_STEP = 1.0 -- yards between recorded 2D trail breadcrumbs for backward floor replay
Floor.TRAIL_MAX = 200  -- maximum breadcrumb points kept in the rolling trail
Floor.TRAIL_LEAD = 4   -- extra matched trail steps the winning layer must beat every other layer by
Floor.TRAIL_MISSES = 3 -- consecutive missed trail steps before a candidate floor is dropped during replay

local trail = { map = nil, n = 0, x = {}, y = {} }
Floor.trail = trail

local function resetTrail(map)
  trail.map, trail.n = map, 0
end

local function recordTrail(map, x, y)
  if trail.map ~= map then resetTrail(map) end
  local n = trail.n
  if n > 0 then
    local dx, dy = x - trail.x[n], y - trail.y[n]
    local d2 = dx * dx + dy * dy
    if d2 < Floor.TRAIL_STEP * Floor.TRAIL_STEP then return end
    if d2 > Floor.JUMP * Floor.JUMP then resetTrail(map); n = 0 end
  end
  if n >= Floor.TRAIL_MAX * 2 then
    local keep = Floor.TRAIL_MAX
    local nx, ny = {}, {}
    for i = 1, keep do nx[i], ny[i] = trail.x[n - keep + i], trail.y[n - keep + i] end
    trail.x, trail.y, n = nx, ny, keep
  end
  n = n + 1
  trail.n, trail.x[n], trail.y[n] = n, x, y
end

-- Step-distance-bounded search from gid along mesh links using the closest point on each shared portal segment instead of polygon centers or
-- portal midpoints: walking 1.4 yd across a 15-yd-wide street/terrace triangle has ~1.4 yd portal distance (never falsely lost on long edges),
-- while wrapping around a full spiral staircase turn still has 20-35 yd of portal-chain distance and never bleeds onto stacked floors above or below.
local function stepReach(map, gid, startX, startY, stepBudget, allowDrops, limit)
  local t0, p0 = Mesh.Of(map, gid)
  if not t0 then return { [gid] = 0 } end
  local sx, sy, sz = startX, startY, startX and Mesh.Height(t0, p0, startX, startY)
  if not sx then sx, sy, sz = Mesh.Centre(t0, p0) end
  local dist = { [gid] = 0 }
  local qg, qx, qy, qz = { gid }, { sx }, { sy }, { sz }
  local head, tail, count = 1, 1, 0
  while head <= tail and count < limit do
    local g = qg[head]
    local gx, gy, gz = qx[head], qy[head], qz[head]
    head = head + 1
    count = count + 1
    local dg = dist[g]
    if dg <= stepBudget then
      local t, p = Mesh.Of(map, g)
      if t then
        for k = t.ls[p], t.ls[p + 1] - 1 do
          local w = t.nb[k]
          local x1, y1, x2, y2, z1, z2 = Mesh.Portal(t, k)
          local px, py, pz
          if x1 then
            local ex, ey = x2 - x1, y2 - y1
            local l2 = ex * ex + ey * ey
            local u = 0.5
            if l2 > 1e-6 then
              u = ((gx - x1) * ex + (gy - y1) * ey) / l2
              if u < 0 then u = 0 elseif u > 1 then u = 1 end
            end
            px, py = x1 + ex * u, y1 + ey * u
            pz = (z1 and z2) and (z1 + (z2 - z1) * u) or gz
          else
            local tw, pw = Mesh.Of(map, w)
            if tw then px, py, pz = Mesh.Centre(tw, pw) end
          end
          if px then
            local dx, dy, dz = px - gx, py - gy, pz - gz
            local nd = dg + sqrt(dx * dx + dy * dy + dz * dz)
            if nd <= stepBudget and (not dist[w] or nd < dist[w]) then
              dist[w] = nd
              tail = tail + 1
              qg[tail], qx[tail], qy[tail], qz[tail] = w, px, py, pz
            end
          end
        end
        if allowDrops then
          local dl = t.drops[p]
          if dl then
            for _, d in ipairs(dl) do
              local w = d.to
              local tw, pw = Mesh.Of(map, w)
              if tw and (not dist[w] or dg + 1 < dist[w]) then
                local wx, wy, wz = Mesh.Centre(tw, pw)
                dist[w] = dg + 1
                tail = tail + 1
                qg[tail], qx[tail], qy[tail], qz[tail] = w, wx, wy, wz
              end
            end
          end
        end
      end
    end
    if count % 64 == 0 then GN.Slice() end
  end
  return dist
end

-- Surveyed spiral centres and upper deck heights in world yards. These are
-- goal hints only. The actual stairs, direction and railings come from mesh links.
local towers = {
  [0] = { { -10502, 1025, 96 }, { 2448, 1594, 73 }, { 64, 83, 93 } },
  [1] = { { 3102, 150, 64 } },
  [2991] = { { 2466, 358, 776 }, { 2258, 1025, 707 }, { 2577, 1948, 823 },
    { 4057, 1796, 1020 }, { 2268, 721, 727 } },
}

-- Return a deck hint only in the footprint of a verified spiral.
function Floor.Deck(map, x, y)
  local sites = towers[map]
  if sites then
    for _, site in ipairs(sites) do
      if (x-site[1])^2 + (y-site[2])^2 <= 10^2 then return site[3] end
    end
  end
end

-- Interior bounds exclude unrelated roofs, terrain and underground sheets.
-- Each row is centre x/y, radius, low/high z, minimum sustained change.
local interiors = {
  { -8812, 337, 24, 95, 113, 9 }, -- Stormwind
  { -8892, 612, 22, 94, 106, 5 }, { -8862, 672, 24, 96, 108, 5 },
  { -8862, 744, 28, 94, 103, 5 }, { -8850, 828, 20, 97, 108, 5 },
  { -4872, -1150, 24, 495, 530, 5 }, { -5016, -1006, 26, 495, 530, 5 }, -- Ironforge
  { -4734, -997, 24, 495, 530, 5 }, { -4725, -1117, 16, 495, 530, 5 },
  { -4716, -955, 18, 495, 530, 5 },
  { 1625, 382, 22, 65, 90, 5 }, -- stairs above the ruins
  { 1590, 240, 260, -100, -20, 5 }, -- Undercity below the ruins
}

-- Return the local evidence thresholds for a possible staircase.
local function stairBounds(map, x, y)
  local deck = Floor.Deck(map, x, y)
  if deck then return deck-39, deck+2, 5 end
  if map == 0 then
    for _, s in ipairs(interiors) do
      if (x-s[1])^2 + (y-s[2])^2 < s[3]^2 then return s[4], s[5], s[6] end
    end
  end
end

-- Follow each possible stair backwards. A ramp must support several consecutive
-- observed positions and a consistent rise or fall. Flat terrain beneath a building
-- cannot win, and two equally plausible turns stay ambiguous.
local function stairTrail(map, layers, x, y, newest)
  local low, high, required = stairBounds(map, x, y)
  if not low then return end
  local below = high < 0
  local paths = {}
  for i, l in ipairs(layers) do
    paths[i] = { gid = l.cands[1].gid, z = l.z, gain = 0, loss = 0, steps = 0 }
  end
  local span, px, py, tested = 0, x, y, 0
  for k = newest-1, math.max(1, newest-42), -1 do
    local tx, ty = trail.x[k], trail.y[k]
    local step = sqrt((tx-px)^2 + (ty-py)^2)
    if step > (below and 6 or 5) or span + step > (below and 48 or 38) then break end
    span, tested = span + step, tested+1
    local candidates = Mesh.Candidates(map, tx, ty, nil, 0.75, true)
    local active = false
    for _, path in ipairs(paths) do
      if path.gid then
        local dist = stepReach(map, path.gid, px, py, step*1.8+2.5, false, 96)
        local best, cost
        for _, c in ipairs(candidates) do
          local d = dist[c.gid]
          if d and abs(c.z-path.z) <= step*1.1+0.8 then
            local score = d + 4*c.d
            if not cost or score < cost then best, cost = c, score end
          end
        end
        if best then
          local dz = path.z-best.z
          path.gain, path.loss = path.gain+math.max(0,dz), path.loss+math.max(0,-dz)
          path.gid, path.z, path.steps = best.gid, best.z, path.steps+1
          active = true
        else path.gid = nil end
      end
    end
    if not active then break end
    px, py = tx, ty
    GN.Slice()
  end
  -- A short flight can have fewer samples at mounted speed. Still require
  -- observed vertical motion, and never relax the evidence for spiral turns.
  local shortest = below and 4 or not Floor.Deck(map, x, y) and span >= 10 and 5 or 7
  local winner, score, runner, gain = nil, 0, 0, 0
  for i, p in ipairs(paths) do
    local rise = abs(p.gain-p.loss)
    local z = layers[i].z
    local interior = z >= low and z <= high
    if interior and p.steps >= shortest and rise >= 2 and math.min(p.gain,p.loss) < 1 then
      local points = p.steps + 0.1 * rise
      if points > score then winner, runner, score, gain = i, score, points, rise
      elseif points > runner then runner = points end
    end
  end
  if winner and gain >= required and score-runner >= 4 and paths[winner].steps >= tested-1 then return layers[winner].cands end
end

-- Backward 2D trail replay: when multiple stacked layers exist under (x, y) (for example on a circular staircase after a combat lock or reload),
-- walk backward along the recorded 2D breadcrumb trail from each candidate layer simultaneously using tight surface connectivity. Layers that hit
-- a wall or dead end drop out until only the true layer remains. Returns the winning layer's candidates, or nil if still ambiguous.
local function resolveFromTrail(map, layers, x, y)
  if #layers < 2 or trail.map ~= map or trail.n < Floor.TRAIL_LEAD + 1 then return nil end
  local newest
  for k = trail.n, 1, -1 do
    local dx, dy = trail.x[k] - x, trail.y[k] - y
    if dx * dx + dy * dy <= 4 then newest = k break end
  end
  if not newest or newest < Floor.TRAIL_LEAD + 1 then return nil end
  local stairs = stairTrail(map, layers, x, y, newest)
  if stairs then return stairs end
  local nL = #layers
  local cur, matched, misses, active = {}, {}, {}, nL
  for i = 1, nL do
    cur[i] = layers[i].cands[1].gid
    matched[i], misses[i] = 0, 0
  end
  local lastX, lastY = x, y
  local k = newest - 1
  local maxSteps = 120
  while k >= 1 and active >= 1 and maxSteps > 0 do
    maxSteps = maxSteps - 1
    if active == 1 then
      local bestOther, actPts = 0, 0
      for i = 1, nL do
        if cur[i] then actPts = matched[i] elseif matched[i] > bestOther then bestOther = matched[i] end
      end
      if actPts >= bestOther + Floor.TRAIL_LEAD then break end
    end
    local tx, ty = trail.x[k], trail.y[k]
    local step = sqrt((tx - lastX) ^ 2 + (ty - lastY) ^ 2)
    local ext = Mesh.Candidates(map, tx, ty, nil, Floor.SNAP, true)
    local budget = math.max(step * 1.6 + 3.0, 5.5)
    for i = 1, nL do
      if cur[i] then
        local dist = stepReach(map, cur[i], lastX, lastY, budget, false, 200)
        local bestG, bestD = nil, huge
        for _, c in ipairs(ext) do
          local d = dist[c.gid]
          if d and d < bestD then bestG, bestD = c.gid, d end
        end
        if bestG then
          cur[i], matched[i], misses[i] = bestG, matched[i] + 1, 0
        else
          misses[i] = misses[i] + 1
          if misses[i] >= Floor.TRAIL_MISSES then
            cur[i] = nil
            active = active - 1
          end
        end
      end
    end
    lastX, lastY = tx, ty
    k = k - 1
    GN.Slice()
  end
  local bestI, secondPts = 1, -1
  for i = 1, nL do
    if matched[i] > matched[bestI] then
      secondPts = matched[bestI]
      bestI = i
    elseif i ~= bestI and matched[i] > secondPts then
      secondPts = matched[i]
    end
  end
  if matched[bestI] >= secondPts + Floor.TRAIL_LEAD then
    -- Never let a wall-free lower sheet (>18 yd below an upper city/street floor, such as Stormwind underground terrain or canals)
    -- beat an upper floor purely by 2D trail replay, whether indoors or outdoors.
    local winZ = layers[bestI].z
    for i = 1, nL do
      if i ~= bestI and layers[i].z - winZ > 18 then return nil end
    end
    return layers[bestI].cands
  end
  return nil
end

-- Allow the follower to enforce floor checks only in known stacked areas.
function Floor.Stacked(map, x, y)
  return stairBounds(map, x, y) ~= nil
end

-- Match the current floor to a walk endpoint. A shaft or a jump cannot
-- confirm arrival. Unknown stacked floors require fresh movement evidence.
function Floor.AtHeight(map, x, y, z)
  local st = Floor.state
  if st.map == map and (st.airborne or st.how == "lift") then return false end
  if not z then return true end
  if st.map ~= map or not st.x or (st.x-x)^2 + (st.y-y)^2 > 6^2 or st.off then return false end
  if st.known then return abs(st.z-z) <= 3.5 end
  return false
end

-- The floors at the stops of a lift whose shaft the player stands in (the board points Search uses for the ride), or nil when there is none.
local function liftShaft(map, x, y)
  -- Opposite doors can be nearly nine yards apart. Check both board points,
  -- since measuring from stop one alone loses the upper door in Undercity.
  local near = GN.Search.LiftsNear and GN.Search.LiftsNear(map, x, y, Floor.SHAFT+10)
  if not near then return end
  for _, l in ipairs(near) do
    local list, inside = {}, false
    for _, b in pairs(l.boards) do
      if b then
        list[#list+1] = b
        if (b.x-x)^2+(b.y-y)^2 <= Floor.SHAFT^2 then inside = true end
      end
    end
    if inside and #list >= 2 then return list end
  end
end

-- After crossing a shaft, the doorway on the exit side supplies a height.
-- Require a distinct nearer door and reachable mesh at its height.
local function liftExit(boards, x, y, cands)
  local best, first, second = nil, huge, huge
  for _, b in ipairs(boards) do
    local d = sqrt((b.x-x)^2 + (b.y-y)^2)
    if d < first then best, first, second = b, d, first
    elseif d < second then second = d end
  end
  if first > 11 or second-first < 4 then return end
  local sel = {}
  for _, c in ipairs(cands) do
    if abs(c.z-best.z) <= 3 then sel[#sel+1] = c end
  end
  if #sel > 0 then return sel end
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

-- Mesh.Layers expects increasing height even for unordered lift stops and reachability results.
local function byHeight(a, b) return a.z < b.z end

-- Store floor candidates in layer order.
local function setHyp(map, cands, how)
  if #cands > 1 then table.sort(cands, byHeight) end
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
  -- A jump can cross railings or a shaft. Airborne XY samples are not footsteps.
  local ok, air = pcall(GN.Env.falling)
  if ok and not GN.Env.secret(air) and air and prevMap == map and prevX and #state.hyp > 0 then
    state.airborne = true
    return state
  end
  local landed = state.airborne and prevMap == map
  state.airborne = nil
  if landed then resetTrail(map); state.wasOff = true end
  local cands = Mesh.Candidates(map, x, y, nil, Floor.SNAP)
  state.map, state.x, state.y, state.t = map, x, y, GetTime and GetTime() or 0
  local shaft = liftShaft(map, x, y)
  local oldShaft = state.shaft
  state.shaft = shaft
  if shaft and prevMap == map and state.known and state.z and prevX and (x-prevX)^2+(y-prevY)^2 < 100 then
    -- Walking over a shaft on a third, unrelated floor is not a lift ride.
    local boarding = false
    for _, b in ipairs(shaft) do if abs(b.z-state.z) <= 6 then boarding = true end end
    if not boarding then shaft, state.shaft = nil, nil end
  end
  if shaft then
    resetTrail(map)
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
  if oldShaft and prevMap == map and state.how == "lift" then
    local exit = liftExit(oldShaft, x, y, cands)
    if exit then
      state.wasOff = false
      recordTrail(map, x, y)
      setHyp(map, exit, "lift exit")
      record()
      return state
    end
  end
  local layers = Mesh.Layers(cands)
  local moved = prevX and sqrt((x - prevX) ^ 2 + (y - prevY) ^ 2) or huge
  if prevMap ~= map or #state.hyp == 0 or moved > Floor.JUMP then
    resetTrail(map)
    recordTrail(map, x, y)
    local initCands, initLayers = cands, layers
    -- Next to a city wall/curb, cands may contain only the underground terrain sheet while the real street sits within SNAP above it.
    if #layers == 1 then
      local ext = Mesh.Candidates(map, x, y, nil, Floor.SNAP, true)
      for _, c in ipairs(ext) do
        if c.z > layers[1].z + 8 then initCands, initLayers = ext, Mesh.Layers(ext) break end
      end
    end
    setHyp(map, initCands, #initLayers == 1 and "single" or "reset")
    if prevX == nil and #initLayers > 1 then Floor.Recall(map, x, y) end -- the first sample after a /reload or login: where the last session left the player
    record()
    return state
  end
  if moved < 0.4 and not state.wasOff then return state end
  local wasOff = state.wasOff
  state.wasOff = false
  recordTrail(map, x, y)
  -- Follow the hypotheses to the new position along the mesh surface using a portal-chain path-length budget so walking on a circular staircase
  -- or wide ramp stays locked on the continuous floor without bleeding onto stacked turns. When only one layer exists directly under (x, y) and
  -- it is reachable from our current hypothesis, prefer cands over ext so a 2-3 yd nearby cliff/ledge never creates fake ambiguity.
  local budget = wasOff and math.max(moved * 1.8 + 8, 12) or math.max(moved * 1.8 + 4.0, 6.5)
  local prevKnown, prevZ = state.known, state.z
  local keep, kept = {}, {}
  local function followWith(candList, allowDrops, lim)
    for _, h in ipairs(state.hyp) do
      local dist = stepReach(map, h.gid, prevX, prevY, budget, allowDrops, lim)
      local bestByLayer = {}
      for _, c in ipairs(candList) do
        local d = dist[c.gid]
        if d then
          local zKey = floor(c.z / 3 + 0.5)
          local prev = bestByLayer[zKey]
          if not prev or d < prev.d then bestByLayer[zKey] = { c = c, d = d } end
        end
      end
      for _, entry in pairs(bestByLayer) do
        local c = entry.c
        if not kept[c.gid] then kept[c.gid] = true; keep[#keep + 1] = c end
      end
    end
  end
  -- When the floor is already known, try exact candidates under (x, y) first so a nearby cliff/ledge never creates fake ambiguity,
  -- widening to SNAP-extended neighbors only if nothing under (x, y) connected. When ambiguous across multiple layers, always follow
  -- against SNAP-extended candidates so hugging a wall/curb on an upper city street never drops that layer in favour of an underground sheet.
  local ext
  local function getExt()
    if not ext then ext = Mesh.Candidates(map, x, y, nil, Floor.SNAP, true) end
    return ext
  end
  if prevKnown then
    -- A short hop usually lands on the same floor. Consider directed drops only
    -- after trying ordinary connected ground at the landing.
    if landed then followWith(cands, false, 320) end
    if #keep == 0 then followWith(cands, landed or wasOff, 320) end
    if #keep == 0 then followWith(getExt(), landed or wasOff, 320) end
  else
    followWith(getExt(), landed or wasOff, 320)
  end
  if #keep == 0 and not (landed or wasOff) then
    -- Fallback: player stepped off a ledge or took a drop between samples
    budget = math.max(moved * 1.8 + 10, 14)
    followWith(getExt(), true, 450)
  end
  -- If the floor was known and the player is not falling, reject impossible vertical teleports (such as dropping 36 yd onto
  -- underground terrain beneath Stormwind across a 1-yd doorway seam). Keep only layers within vertical step reach of prevZ;
  -- if a doorway seam broke connectivity on our layer, preserve the matching-height candidate in SNAP-extended candidates directly.
  if prevKnown and prevZ and not landed then
    local zLim = math.max(6.0, moved * 2.0)
    if #keep > 0 then
      local near = {}
      for _, c in ipairs(keep) do
        if abs(c.z - prevZ) <= zLim then near[#near + 1] = c end
      end
      keep = near
    end
    if #keep == 0 then
      local stay = {}
      for _, c in ipairs(getExt()) do
        if abs(c.z - prevZ) <= 4.5 then stay[#stay + 1] = c end
      end
      if #stay > 0 then keep = stay end
    end
  end
  if #keep == 0 then
    local lostCands = cands
    if #layers == 1 then
      local e = getExt()
      for _, c in ipairs(e) do
        if c.z > layers[1].z + 8 then lostCands = e break end
      end
    end
    setHyp(map, lostCands, "lost")
  else
    local was = state.how
    setHyp(map, keep, state.known and "follow" or (was == "reset" or was == "lost") and "follow" or was)
    if state.how == "single" then state.how = "follow" end
  end
  -- If still ambiguous across stacked floors, replay the recent 2D breadcrumb trail backward to eliminate dead-end layers (spiral stairs, bridges).
  if not state.known and #state.hyp >= 2 then
    local openLayers = Mesh.Layers(state.hyp)
    local won = resolveFromTrail(map, openLayers, x, y)
    if won then setHyp(map, won, "trail") end
  end
  -- Passive 3D range bracketing against visible stationary NPCs narrows remaining stacked floors without requiring interaction.
  if not state.known and GN.Anchors and GN.Anchors.Band then
    local limits = GN.Anchors.Band(map, x, y)
    if limits then
      local sel = {}
      for _, h in ipairs(state.hyp) do
        if GN.Anchors.BandAllows(limits, h.z) then sel[#sel + 1] = h end
      end
      if #sel > 0 and #sel < #state.hyp then setHyp(map, sel, "band") end
    end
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
  local low, high = stairBounds(state.map, state.x, state.y)
  if low and (map ~= 0 or state.x < 0) then
    local inside = {}
    for _, c in ipairs(open) do if c.z >= low and c.z <= high then inside[#inside+1] = c end end
    if #inside > 0 then open = inside end
  end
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
  if not state.x then return false, L["no position yet"] end
  local cands = Mesh.Candidates(state.map, state.x, state.y, nil, Floor.SNAP)
  local layers = Mesh.Layers(cands)
  if not layers[n] then return false, format(L["there are %d layers here"], #layers) end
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
