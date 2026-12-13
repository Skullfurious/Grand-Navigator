-- Grand Navigator radar source: the one radar file that knows about navigation. It tells the radar (tools/Radar.lua) where the player is, which ground can be
-- walked, where the walls are and which routes to draw, from the navigation mesh, the floor memory and the overlay's route layers. Radar.lua draws what this
-- gives it and reads nothing else of the navigation code, so the two can change apart; the contract is at the top of Radar.lua.

local GN = GrandNavigator
local Mesh, Overlay, Plan = GN.Mesh, GN.Overlay, GN.Plan
local floor, min, max, byte = math.floor, math.min, math.max, string.byte

local Source = {}
Source.MAX_YARDS = 500   -- the largest radius the source answers for; a larger one is refused
Source.LAYER_GAP = 10 -- yards of height between two stacked floors of the ground in one radar cell (see Surface)
GN.RadarSource = Source

-- Whether the radar should draw nothing now: inside an instance (the client hides positions there), with the world map open (it would cover it), or on a flight
-- path (the mesh is ground, and the height of a gryphon says nothing about the floor).
function Source.Hidden()
  local restricted, why = GN.Restricted()
  if restricted and why == "instance" then return true end
  if GN.Env.onTaxi() then return true end
  return WorldMapFrame ~= nil and WorldMapFrame.IsShown ~= nil and WorldMapFrame:IsShown() and true or false
end

-- The height of the layer the floor memory would take while it is unsure which one the player stands on (Floor.Prefer: the highest layer that is a real surface,
-- which is the street of a city built over open ground, not the terrain below it); nil when it is sure or has nothing to go on. Worked out again only when the
-- place moves 24 yd or the memory's hypotheses change, since the radar asks every frame.
local guessed = {}
function Source.Guess()
  local st = GN.Floor and GN.Floor.state
  if not (st and st.map and not st.known and #st.hyp > 1 and GN.Floor.Prefer) then return nil end
  local x, y = st.x, st.y
  if not GN.GoodXY(x, y) then return nil end
  local key = st.map .. ":" .. math.floor(x / 24) .. ":" .. math.floor(y / 24) .. ":" .. #st.hyp .. ":" .. tostring(st.how)
  if guessed.key ~= key then
    local _, z = GN.Floor.Prefer()
    guessed.key, guessed.z = key, GN.GoodNumber(z) and z or nil
  end
  return guessed.z
end

-- The player's place: map, x, y and the height the floor memory has when it knows one, or the height it would pick when it does not (Source.Guess).
function Source.Player()
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  local st = GN.Floor and GN.Floor.state
  if GN.Env.onTaxi() then return map, x, y, nil end
  return map, x, y, (st and st.known) and st.z or Source.Guess()
end

function Source.Facing() return GN.Facing() end

-- The walkable ground connected to (x, y) within R yards (Mesh.Reach), laid out for Blocked: { set = global polygon ids, map, cells = { "ix:iy" -> list of
-- { t, p, minx, maxx, miny, maxy } } } with a list for each radar cell (Radar.CELL yards) a polygon touches, cliff polygons left out (they are not ground).
-- False when no polygon lies under the point (nothing known there). Yields through GN.Slice inside a job.
local function meshSurface(map, x, y, z, R)
  if not (GN.GoodNumber(map) and GN.GoodXY(x, y) and GN.GoodNumber(R) and R > 0 and R <= Source.MAX_YARDS) then return false end
  if z ~= nil and not GN.GoodNumber(z) then z = nil end
  local set = Mesh.Reach(map, x, y, z, R)
  if not set then return false end
  local C = GN.Radar.CELL
  local cells, n = {}, 0
  -- first the polygons with their outlines and heights, grouped by the radar cell their middle lies in
  local recs, homes = {}, {}
  for gid in pairs(set) do
    local t, p = Mesh.Of(map, gid)
    if t and not Mesh.Cliff(t, p) then
      local ps, pi, vx, vy = t.ps, t.pi, t.vx, t.vy
      local a, b = ps[p], ps[p + 1] - 1
      local minx, maxx, miny, maxy = 1e9, -1e9, 1e9, -1e9
      for k = a, b do
        local i = pi[k]
        local px, py = vx[i], vy[i]
        if px < minx then minx = px end
        if px > maxx then maxx = px end
        if py < miny then miny = py end
        if py > maxy then maxy = py end
      end
      local _, _, cz = Mesh.Centre(t, p)
      local rec = { t, p, minx, maxx, miny, maxy, gid = gid, z = cz }
      recs[#recs + 1] = rec
      local hk = floor((minx + maxx) / 2 / C) .. ":" .. floor((miny + maxy) / 2 / C)
      local h = homes[hk]
      if not h then h = {}; homes[hk] = h end
      h[#h + 1] = rec
    end
    n = n + 1
    if n % 64 == 0 then GN.Slice() end
  end
  -- stacked floors (a city of towers, ramps and halls over one another): inside one radar cell the heights of the polygons fall into layers with a gap of more
  -- than LAYER_GAP yards between them; the layer nearest the player's height stays and the others are left out of the set and the cells, so the radar shows the
  -- floor you are on. Ground that rises continuously (a hillside, a ramp) has no such gap and stays whole.
  local dropped = {}
  if z then
    for _, h in pairs(homes) do
      if #h > 1 then
        table.sort(h, function(l, r) return l.z < r.z end)
        local layers, from = {}, 1
        for i = 2, #h + 1 do
          if i > #h or h[i].z - h[i - 1].z > Source.LAYER_GAP then
            layers[#layers + 1] = { from, i - 1 }
            from = i
          end
        end
        if #layers > 1 then
          local best, bestD = nil, 1e9
          for li, l in ipairs(layers) do
            local d = max(0, h[l[1]].z - z, z - h[l[2]].z)
            if d < bestD then best, bestD = li, d end
          end
          for li, l in ipairs(layers) do
            if li ~= best then for i = l[1], l[2] do dropped[h[i].gid] = true end end
          end
        end
      end
      GN.Slice()
    end
  end
  for i = 1, #recs do
    local rec = recs[i]
    if dropped[rec.gid] then
      set[rec.gid] = nil
    else
      for ix = floor(rec[3] / C), floor(rec[4] / C) do
        for iy = floor(rec[5] / C), floor(rec[6] / C) do
          local key = ix .. ":" .. iy
          local list = cells[key]
          if not list then list = {}; cells[key] = list end
          list[#list + 1] = rec
        end
      end
    end
    if i % 256 == 0 then GN.Slice() end
  end
  return { set = set, map = map, cells = cells }
end

-- What the radar's cells are laid out from. Where the floor plan has the block under (x, y) it is { plan = true, ... }: the plan is read cell by cell and
-- nothing is searched for. Elsewhere it is the mesh's connected surface (meshSurface), false when no polygon lies under the point. A cell the plan lacks
-- inside a plan surface is laid out from the mesh, found when the first such cell asks (meshOf). Yields through GN.Slice inside a job.
function Source.Surface(map, x, y, z, R)
  if not (GN.GoodNumber(map) and GN.GoodXY(x, y) and GN.GoodNumber(R) and R > 0 and R <= Source.MAX_YARDS) then return false end
  if z ~= nil and not GN.GoodNumber(z) then z = nil end
  if Plan and Plan.ENABLED and GN.Radar.CELL == Plan.BLOCK and Plan.Has(map, x, y) then return { plan = true, map = map, x = x, y = y, z = z, R = R } end
  return meshSurface(map, x, y, z, R)
end

-- The mesh's surface behind a plan surface: asked for once, the first time a cell is not in the plan. False when the mesh has no polygon there.
local function meshOf(surface)
  if surface.mesh == nil then surface.mesh = meshSurface(surface.map, surface.x, surface.y, surface.z, surface.R) or false end
  return surface.mesh
end

-- The ground in the square of `size` yards around (cx, cy) sampled every `res` yards, as grid[i][j] for i, j = 1..n+1 (i going east, j going north; sample i, j lies
-- at x0 + (i - 0.5) * res with x0 = cx - size / 2, and likewise in y), n = size / res rounded: 1 where a polygon of the connected surface lies (ground that can be
-- walked), 2 where only a steep polygon lies, nothing where no polygon does. The last row and column belong to the next square: the outline of this square needs
-- them to know whether its outermost edge is one. Returns grid, n; false when the surface or the numbers are bad. The result of the last call is kept in the
-- surface, so the walls and the fill of one square are found from one pass over the polygons. Yields through GN.Slice inside a job.
local function meshCoverage(map, cx, cy, size, res, z, surface)
  if type(surface) ~= "table" or not surface.cells or not GN.GoodNumber(map) or not GN.GoodXY(cx, cy) or not (GN.GoodNumber(size) and size > 0 and GN.GoodNumber(res) and res > 0) then return false end
  local n = floor(size / res + 0.5)
  if n < 1 or n > 256 then return false end
  local key = map .. "|" .. cx .. "|" .. cy .. "|" .. size .. "|" .. res
  local kept = surface.kept
  if kept and kept.key == key then return kept.grid, n end
  local x0, y0 = cx - size / 2, cy - size / 2
  local C = GN.Radar.CELL
  local ix, iy = floor(cx / C), floor(cy / C)
  local covered, m = {}, n + 1
  for i = 1, m do covered[i] = {} end
  local seen, count = {}, 0
  for _, k in ipairs({ ix .. ":" .. iy, (ix + 1) .. ":" .. iy, ix .. ":" .. (iy + 1), (ix + 1) .. ":" .. (iy + 1) }) do
    for _, rec in ipairs(surface.cells[k] or {}) do
      if not seen[rec] then
        seen[rec] = true
        local t, p, minx, maxx, miny, maxy = rec[1], rec[2], rec[3], rec[4], rec[5], rec[6]
        local mark = Mesh.Steep(t, p) and 2 or 1
        local i0, i1 = max(1, floor((minx - x0) / res + 0.5)), min(m, floor((maxx - x0) / res + 0.5) + 1)
        local j0, j1 = max(1, floor((miny - y0) / res + 0.5)), min(m, floor((maxy - y0) / res + 0.5) + 1)
        if i0 <= i1 and j0 <= j1 then
          local ps, pi, vx, vy = t.ps, t.pi, t.vx, t.vy
          local a, b = ps[p], ps[p + 1] - 1
          for i = i0, i1 do
            local sx = x0 + (i - 0.5) * res
            if sx >= minx and sx <= maxx then
              local col = covered[i]
              for j = j0, j1 do
                local sy = y0 + (j - 0.5) * res
                if sy >= miny and sy <= maxy and col[j] ~= 1 and (mark == 1 or not col[j]) then
                  -- inside a convex polygon: every edge has the point on the same side
                  local inside, sign = true, 0
                  local jj = pi[b]
                  local x1, y1 = vx[jj], vy[jj]
                  for q = a, b do
                    local w = pi[q]
                    local x2, y2 = vx[w], vy[w]
                    local cr = (x2 - x1) * (sy - y1) - (y2 - y1) * (sx - x1)
                    if cr ~= 0 then
                      local sg = cr > 0 and 1 or -1
                      if sign == 0 then sign = sg elseif sg ~= sign then inside = false break end
                    end
                    x1, y1 = x2, y2
                  end
                  if inside then col[j] = mark end
                end
              end
            end
          end
        end
        count = count + 1
        if count % 16 == 0 then GN.Slice() end
      end
    end
  end
  surface.kept = { key = key, grid = covered }
  return covered, n
end

-- The same grid read from the floor plan's cells for a player at height z: the plan's floor (Plan.Resolve) of each sample, 1 walkable or 2 steep, nothing where
-- the plan has no floor to show or no block. A sample wider than a plan cell (res over 1 yd) takes every cell it covers and is open only when all of them are,
-- so a wall one yard thick is not stepped over by samples 1.5 yd apart. No search and no polygon is touched. Yields through GN.Slice inside a job.
local function planCoverage(map, cx, cy, size, res, z)
  local n = floor(size / res + 0.5)
  local x0, y0 = cx - size / 2, cy - size / 2
  local m = n + 1
  local covered = {}
  local cbx, cby, crs
  local half = res / 2 - 1e-6
  -- the class (0 to 2) of the whole-yard cell (fx, fy), nil where the plan has no block
  local function cell(fx, fy)
    local bx, by = floor(fx / 64), floor(fy / 64)
    if bx ~= cbx or by ~= cby then
      cbx, cby = bx, by
      local blk = Plan.Block(map, bx, by)
      crs = blk and Plan.Resolve(blk, z)
    end
    return crs and byte(crs, (fx - bx * 64) * 64 + (fy - by * 64) + 1)
  end
  for i = 1, m do
    local col = {}
    covered[i] = col
    local x = x0 + (i - 0.5) * res
    local xa, xb = floor(x - half), floor(x + half)
    for j = 1, m do
      local y = y0 + (j - 0.5) * res
      local ya, yb = floor(y - half), floor(y + half)
      local v = 1
      for fx = xa, xb do
        for fy = ya, yb do
          local c = cell(fx, fy)
          if c == 2 then
            if v == 1 then v = 2 end
          elseif c ~= 1 then
            v = nil
          end
          if not v then break end
        end
        if not v then break end
      end
      col[j] = v
    end
    if i % 16 == 0 then GN.Slice() end
  end
  return covered, n
end

-- The ground in the square of `size` yards around (cx, cy) as grid[i][j] (see meshCoverage for the layout): from the floor plan when the surface is a plan
-- surface and the plan has the radar cell, from the mesh otherwise. Returns grid, n; false when the surface or the numbers are bad. The result of the last call
-- is kept in the surface, so the walls and the fill of one square are found from one pass. Yields through GN.Slice inside a job.
function Source.Coverage(map, cx, cy, size, res, z, surface)
  if type(surface) == "table" and surface.plan then
    if not (GN.GoodNumber(map) and GN.GoodXY(cx, cy) and GN.GoodNumber(size) and size > 0 and GN.GoodNumber(res) and res > 0) then return false end
    local n = floor(size / res + 0.5)
    if n < 1 or n > 256 then return false end
    local C = GN.Radar.CELL
    if Plan.Block(map, floor(cx / C), floor(cy / C)) then
      local key = map .. "|" .. cx .. "|" .. cy .. "|" .. size .. "|" .. res .. "|" .. tostring(z)
      local kept = surface.kept
      if kept and kept.key == key then return kept.grid, n end
      local grid
      grid, n = planCoverage(map, cx, cy, size, res, z)
      surface.kept = { key = key, grid = grid }
      return grid, n
    end
    surface = meshOf(surface)
    if not surface then return false end
  end
  return meshCoverage(map, cx, cy, size, res, z, surface)
end

Source.WALL_TOLERANCE = 0.6  -- samples: a wall is straightened to within this much of the smoothed edge of the ground
Source.WALL_SMOOTH = 5       -- passes of the three-point average over a chain before it is straightened: the stairs of the sample grid become a curve
Source.ROAD_LEVEL = 16      -- the lowest road level (of 63) that the radar draws as road: the walked paths and the paint on the road
Source.WALL_SPECK = 12       -- samples: an island or a hole whose outline is no longer than this is left out (one sample, one sample by two)

-- Straightens a chain of grid points (xs[a..b], ys[a..b]) to within `tol`: keeps the points that stick out (Douglas and Peucker). Returns the kept indices in order.
local function straighten(xs, ys, a, b, tol)
  local keep, stack, top = { [a] = true, [b] = true }, { a, b }, 2
  while top > 0 do
    local hi, lo = stack[top], stack[top - 1]
    top = top - 2
    if hi - lo > 1 then
      local x1, y1, dx, dy = xs[lo], ys[lo], xs[hi] - xs[lo], ys[hi] - ys[lo]
      local len = math.sqrt(dx * dx + dy * dy)
      local far, at = -1, nil
      for k = lo + 1, hi - 1 do
        local px, py = xs[k] - x1, ys[k] - y1
        local d = len > 0 and math.abs(dx * py - dy * px) / len or math.sqrt(px * px + py * py)
        if d > far then far, at = d, k end
      end
      if far > tol then
        keep[at] = true
        stack[top + 1], stack[top + 2], stack[top + 3], stack[top + 4] = lo, at, at, hi
        top = top + 4
      end
    end
  end
  local out = {}
  for k = a, b do if keep[k] then out[#out + 1] = k end end
  return out
end

-- The corners of a chain of grid points that are real corners: where it turns after a run of 3 or more steps in one direction and goes on for 3 or more in the
-- next. The grid's stairs (runs of one or two steps) are not corners. Returns a set of point indices; `closed` chains repeat the first point last.
local PIN_RUN = 6
local function corners(xs, ys, count, closed)
  local steps = count - 1
  local pinned = {}
  if steps < 2 then return pinned end
  local dir, run = {}, {}
  for k = 1, steps do dir[k] = (xs[k + 1] - xs[k]) * 2 + (ys[k + 1] - ys[k]) end
  -- the length of the run of equal steps that each step belongs to (a loop is read round its start)
  local from = 1
  if closed then
    from = nil
    for k = 1, steps do if dir[k] ~= dir[k == 1 and steps or k - 1] then from = k break end end
    if not from then return pinned end
  end
  local k, seen = from, 0
  while seen < steps do
    local len, j = 1, k
    while seen + len < steps do
      local nj = j % steps + 1
      if not closed and nj < j then break end
      if dir[nj] ~= dir[k] then break end
      j, len = nj, len + 1
    end
    j = k
    for _ = 1, len do run[j] = len; j = j % steps + 1 end
    seen, k = seen + len, j
    if not closed and k == 1 then break end
  end
  for v = closed and 1 or 2, steps do
    local a, b = v == 1 and steps or v - 1, v
    if dir[a] ~= dir[b] and (run[a] or 0) >= PIN_RUN and (run[b] or 0) >= PIN_RUN then pinned[v] = true end
  end
  return pinned
end

-- Rounds the stairs of a chain of grid points in place: `passes` times, each point becomes a quarter of its neighbour before, half of itself and a quarter of its
-- neighbour after. The ends of a chain stay (the walls of neighbouring squares meet there), and so do the real corners (`corners`), so a building keeps its
-- corners while a diagonal wall becomes a straight line. A loop repeats its first point last.
local function smooth(xs, ys, count, closed, passes)
  local last = closed and count - 1 or count
  if last < 3 then return end
  local pinned = corners(xs, ys, count, closed)
  for _ = 1, passes do
    local px, py = xs[closed and last or 1], ys[closed and last or 1]
    local fx, fy = xs[1], ys[1]
    for k = closed and 1 or 2, closed and last or last - 1 do
      local x, y = xs[k], ys[k]
      if not pinned[k] then
        local nx, ny
        if k < last then nx, ny = xs[k + 1], ys[k + 1] else nx, ny = fx, fy end
        xs[k], ys[k] = (px + 2 * x + nx) / 4, (py + 2 * y + ny) / 4
      end
      px, py = x, y
    end
    if closed then xs[count], ys[count] = xs[1], ys[1] end
  end
end

-- The wall segments of a grid of samples (the shape Source.Coverage returns; n squares a side and one more row and column, `res` yards a sample, the lower corner
-- of the first sample at (x0, y0)): the outline of the samples that hold anything. The edges between a sample with ground and one without are joined into chains,
-- and each chain is straightened (WALL_TOLERANCE), so a wall is a few long lines whichever way it runs, and nothing is drawn inside open ground. The square owns the
-- edges that lie on its east and north sides and inside it, so neighbouring squares draw a wall that crosses their border once, from the same corner. Islands and
-- holes of no more than WALL_SPECK samples round are left out. Returns { {x1, y1, x2, y2}, ... } in world yards, {} for bad input. Yields through GN.Slice inside a job.
function Source.Outline(covered, n, res, x0, y0)
  if type(covered) ~= "table" or not (GN.GoodNumber(n) and n >= 1 and n <= 256 and GN.GoodNumber(res) and res > 0 and GN.GoodXY(x0, y0)) then return {} end
  n = floor(n)
  for i = 1, n + 1 do if type(covered[i]) ~= "table" then return {} end end
  local m = n + 1
  -- every edge between unlike samples, directed so that the ground lies on its left: nxt[v] (and nxt2[v] where two meet) is the vertex it leads to
  local nxt, nxt2, indeg = {}, {}, {}
  local function link(x1, y1, x2, y2)
    local a, b = x1 * m + y1, x2 * m + y2
    if nxt[a] == nil then nxt[a] = b else nxt2[a] = b end
    indeg[b] = (indeg[b] or 0) + 1
  end
  for X = 1, n do
    local left, right = covered[X], covered[X + 1]
    for j = 1, n do
      local l, r = left[j] ~= nil, right[j] ~= nil
      if l ~= r then
        if l then link(X, j - 1, X, j) else link(X, j, X, j - 1) end
      end
    end
    if X % 8 == 0 then GN.Slice() end
  end
  for Y = 1, n do
    for i = 1, n do
      local below, above = covered[i][Y] ~= nil, covered[i][Y + 1] ~= nil
      if below ~= above then
        if below then link(i, Y, i - 1, Y) else link(i - 1, Y, i, Y) end
      end
    end
    if Y % 8 == 0 then GN.Slice() end
  end
  local out, tol, speck = {}, Source.WALL_TOLERANCE, Source.WALL_SPECK
  -- a vertex's next edge, taken off the graph
  local function take(v)
    local w = nxt[v]
    if w == nil then return nil end
    nxt[v], nxt2[v] = nxt2[v], nil
    return w
  end
  local function emit(xs, ys, count, closed)
    if count < 2 then return end
    if closed and count - 1 <= speck then return end
    smooth(xs, ys, count, closed, Source.WALL_SMOOTH)
    local kept
    if closed then
      -- a loop has no ends: cut it at the point furthest from its start, straighten the two halves
      local far, at = -1, 2
      for k = 2, count - 1 do
        local d = (xs[k] - xs[1]) ^ 2 + (ys[k] - ys[1]) ^ 2
        if d > far then far, at = d, k end
      end
      local first, second = straighten(xs, ys, 1, at, tol), straighten(xs, ys, at, count, tol)
      kept = first
      for k = 2, #second do kept[#kept + 1] = second[k] end
    else
      kept = straighten(xs, ys, 1, count, tol)
    end
    for k = 2, #kept do
      local p, q = kept[k - 1], kept[k]
      out[#out + 1] = { x0 + xs[p] * res, y0 + ys[p] * res, x0 + xs[q] * res, y0 + ys[q] * res }
    end
  end
  local function chain(v, closed)
    local xs, ys, count = {}, {}, 0
    local start = v
    while true do
      count = count + 1
      xs[count], ys[count] = floor(v / m), v % m
      local w = take(v)
      if w == nil then break end
      v = w
      if closed and v == start then
        count = count + 1
        xs[count], ys[count] = floor(v / m), v % m
        break
      end
    end
    emit(xs, ys, count, closed)
  end
  -- open chains first (they begin where nothing leads in: on the border of the square), then the loops
  local starts = {}
  for v in pairs(nxt) do starts[#starts + 1] = v end
  table.sort(starts)
  local done = 0
  for _, v in ipairs(starts) do
    if nxt[v] ~= nil and not indeg[v] then chain(v, false) end
    done = done + 1
    if done % 32 == 0 then GN.Slice() end
  end
  for _, v in ipairs(starts) do
    while nxt[v] ~= nil do chain(v, true) end
    done = done + 1
    if done % 32 == 0 then GN.Slice() end
  end
  return out
end

-- The outline of the walkable ground (and the steep ground, which is ground too) in the square of `size` yards around (cx, cy): Source.Outline of the samples of
-- Source.Coverage, as wall segments in world yards. Yields through GN.Slice inside a job.
function Source.Walls(map, cx, cy, size, res, z, surface)
  local covered, n = Source.Coverage(map, cx, cy, size, res, z, surface)
  if not covered then return {} end
  return Source.Outline(covered, n, res, cx - size / 2, cy - size / 2)
end

-- Rectangles covering the true entries of a grid: blocked[i][j] for i, j = 1..n, i going east and j going north, each entry a sample `res` yards across with its
-- lower corner at (x0, y0). Runs of true along j are joined to the identical run of the next i, so a building is a few rectangles, not one a sample. Returns
-- { {x0, y0, x1, y1}, ... } in world yards; the corners of neighbouring rectangles are the same numbers.
function Source.Rects(blocked, n, res, x0, y0)
  if type(blocked) ~= "table" or not (GN.GoodNumber(n) and n >= 1 and n <= 256 and GN.GoodNumber(res) and res > 0 and GN.GoodXY(x0, y0)) then return {} end
  n = floor(n)
  local out, open = {}, {}
  for i = 1, n + 1 do
    local row, now = blocked[i], {}
    local j = 1
    while row and j <= n do
      if row[j] then
        local s = j
        while j < n and row[j + 1] do j = j + 1 end
        local key = s .. "-" .. j
        local r = open[key]
        if r then
          r[3] = x0 + i * res
        else
          r = { x0 + (i - 1) * res, y0 + (s - 1) * res, x0 + i * res, y0 + j * res }
          out[#out + 1] = r
        end
        now[key] = r
      end
      j = j + 1
    end
    open = now
  end
  return out
end

-- The ground in the square of `size` yards around (cx, cy) that cannot be walked, as rectangles (Source.Rects), and as a second list the ground that is too steep
-- to climb (a polygon the mesh marks steep, 50 degrees and more, that no walkable polygon covers: the search enters such ground only for a few yards): every sample, `res` yards apart, that lies under
-- no polygon of the connected surface, and inside a mesh tile that exists (the sea and the places without data are left empty). Cliff polygons count as unwalkable.
-- In a cell the floor plan has, every sample that shows no floor is blocked (the plan itself says where there is none).
-- Yields through GN.Slice inside a job.
function Source.Blocked(map, cx, cy, size, res, z, surface)
  local covered, n = Source.Coverage(map, cx, cy, size, res, z, surface)
  if not covered then return {}, {} end
  local x0, y0 = cx - size / 2, cy - size / 2
  -- what is not covered is blocked, where there is a mesh tile to say so, or the plan has the cell
  local planCell = type(surface) == "table" and surface.plan and Plan.Block(map, floor(cx / GN.Radar.CELL), floor(cy / GN.Radar.CELL)) ~= nil
  local hasTile, blocked, steep = {}, {}, {}
  for i = 1, n do
    local row, srow, col = {}, {}, covered[i]
    local sx = x0 + (i - 0.5) * res
    for j = 1, n do
      if not col[j] then
        if planCell then
          row[j] = true
        else
          local r, c = Mesh.TileOf(sx, y0 + (j - 0.5) * res)
          local key = r * 1000 + c
          local has = hasTile[key]
          if has == nil then has = Mesh.HasTile(map, r, c); hasTile[key] = has end
          if has then row[j] = true end
        end
      elseif col[j] == 2 then
        srow[j] = true
      end
    end
    blocked[i] = row
    steep[i] = srow
    if i % 8 == 0 then GN.Slice() end
  end
  return Source.Rects(blocked, n, res, x0, y0), Source.Rects(steep, n, res, x0, y0)
end

-- The painted road and the paths people walk (Roads.At: the road paint, and the ground that 3 or more players have walked) in the square of `size` yards around
-- (cx, cy), as rectangles (Source.Rects) over the samples of Source.Coverage that hold walkable ground: where the road is under a building or a cliff nothing is drawn.
-- A sample counts as road from Source.ROAD_LEVEL of the road's 63 levels up (the walked paths are rated 16, 28 and 40). {} for a map without road data. Yields through GN.Slice inside a job.
function Source.Roads(map, cx, cy, size, res, z, surface)
  local roads = GN.Roads
  if not (roads and roads.Has(map)) then return {} end
  local covered, n = Source.Coverage(map, cx, cy, size, res, z, surface)
  if not covered then return {} end
  local x0, y0 = cx - size / 2, cy - size / 2
  local grid, any = {}, false
  for i = 1, n do
    local row, col = {}, covered[i]
    local sx = x0 + (i - 0.5) * res
    for j = 1, n do
      if col[j] == 1 then
        local level = roads.At(map, sx, y0 + (j - 0.5) * res)
        if level and level >= Source.ROAD_LEVEL then row[j] = true; any = true end
      end
    end
    grid[i] = row
    if i % 8 == 0 then GN.Slice() end
  end
  if not any then return {} end
  return Source.Rects(grid, n, res, x0, y0)
end

-- The routes to draw: every route layer of the overlay for this map, as { points, color }.
function Source.Routes(map)
  local out = {}
  for _, layer in pairs(Overlay.layers) do
    if type(layer.points) == "table" and (layer.map == nil or layer.map == map) then
      out[#out + 1] = { points = layer.points, color = layer.color }
    end
  end
  return out
end

local ok, why = GN.Radar.SetSource(Source)
if not ok then GN.Fail("radar source", "the radar lacks " .. tostring(why)) end
