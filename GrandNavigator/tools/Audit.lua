-- Grand Navigator audit: checks a route (or a hand-made path, or a recorded walk) against the mesh.
-- A sample passes when a polygon contains its (x, y) at about its height. Routes this engine makes are corridor-bound, so any miss
-- on one of them is an engine fault; a hand-made path or a straight line (another addon's route) shows where it leaves the mesh.

local GN = GrandNavigator
local Audit, Mesh = GN.Audit, GN.Mesh
local sqrt, abs, floor, max = math.sqrt, math.abs, math.floor, math.max

Audit.EDGE = 0.15 -- yards a sample may lie outside a polygon's edge (a fall's ledge and landing points sit exactly on edges)
local ZTOL = 2.0 -- yards a sample may sit above or below the polygon under it

-- The surface under (x, y) nearest the height the walker was at a step ago; returns its height, or nil when none is within reach.
-- Straight lines over rolling ground do not follow a linear height, so the check follows the ground: each sample must stand on a
-- polygon whose height is within what a step of that length can climb (2 yd per yd, the 61.6 degree limit, plus a margin).
function Audit.Surface(map, x, y, zPrev, step)
  local reach = 2.0 * step + 0.6
  local best, bestGap = nil, math.huge
  local function scan(px, py)
    for _, c in ipairs(Mesh.Candidates(map, px, py, zPrev, 0)) do
      local gap = abs(c.z - zPrev)
      if gap < bestGap then best, bestGap = c.z, gap end
    end
  end
  scan(x, y)
  if not (best and bestGap <= reach) then
    -- a point on a polygon's edge (a fall's ledge or landing) can lie a hair outside it, with another layer's polygon right above
    -- or below taking its place: look EDGE yards around before calling it a miss
    local e = Audit.EDGE
    scan(x + e, y); scan(x - e, y); scan(x, y + e); scan(x, y - e)
  end
  if best and bestGap <= reach then return best, bestGap end
  return nil, bestGap
end

-- points: { {x, y, z, kind}, ... }. Samples every step yards (default 1), skipping falls (drop -> land).
-- Returns { samples, off, offPct, longestOff, maxGap, first = { {x, y, z}, ... up to 8 }, segments = { {i, off, n}, ... },
-- cornerGap = the largest difference between a corner's stated height and the surface the line reaches there }.
function Audit.Path(map, points, step)
  GN.Mark("audit")
  step = step or 1
  local n, off, run, longest, maxStep, cornerGap = 0, 0, 0, 0, 0, 0
  local first, segs = {}, {}
  local zNow = points[1] and points[1].z or 0
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if a.kind == "drop" and b.kind == "land" then
      zNow = b.z
    else
      local dx, dy = b.x - a.x, b.y - a.y
      local len = sqrt(dx * dx + dy * dy)
      local count = max(1, floor(len / step))
      local sOff, sN = 0, 0
      for k = 0, count do
        local t = k / count
        local x, y = a.x + dx * t, a.y + dy * t
        local z, gap = Audit.Surface(map, x, y, zNow, len / count)
        n, sN = n + 1, sN + 1
        if z then
          if gap > maxStep then maxStep = gap end
          zNow, run = z, 0
        else
          off, sOff, run = off + 1, sOff + 1, run + step
          if run > longest then longest = run end
          if #first < 8 then first[#first + 1] = { x = floor(x * 10) / 10, y = floor(y * 10) / 10, z = floor(zNow * 10) / 10 } end
        end
        if GN.Slice then GN.Slice() end
      end
      local cg = abs(zNow - b.z)
      if cg > cornerGap then cornerGap = cg end
      segs[#segs + 1] = { i = i, off = sOff, n = sN }
    end
  end
  return { samples = n, off = off, offPct = n > 0 and off * 100 / n or 0, longestOff = longest, maxGap = maxStep, cornerGap = cornerGap, first = first, segments = segs }
end

-- The shape of a route as a walker feels it: bends over 30 degrees, heading change per 100 yd, the share of the line steeper than 20 and 35 degrees,
-- the share on painted road, the climb in yards. Drops are falls, not walks, and are left out. Used by the Bad route report and the tests.
function Audit.Shape(map, points)
  local len, bends, turn, s20, s35, climb, roadN, samples = 0, 0, 0, 0, 0, 0, 0, 0
  local pdx, pdy
  local Roads = GN.Roads
  local roads = Roads and Roads.Has(map)
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if not (a.kind == "drop" and b.kind == "land") then
      local dx, dy, dz = b.x - a.x, b.y - a.y, (b.z or 0) - (a.z or 0)
      local d = sqrt(dx * dx + dy * dy)
      if d > 0.5 then
        len = len + d
        local grade = math.deg(math.atan2(abs(dz), d))
        if grade > 20 then s20 = s20 + d end
        if grade > 35 then s35 = s35 + d end
        if dz > 0 then climb = climb + dz end
        if d > 3 then
          if pdx then
            local ang = abs(math.deg(math.atan2(pdx * dy - pdy * dx, pdx * dx + pdy * dy)))
            turn = turn + ang
            if ang > 30 then bends = bends + 1 end
          end
          pdx, pdy = dx, dy
        end
        if roads then
          for k = 0, floor(d / 3) do
            local u = k * 3 / d
            samples = samples + 1
            if (Roads.At(map, a.x + dx * u, a.y + dy * u) or 0) >= 20 then roadN = roadN + 1 end
          end
        end
      end
    end
  end
  return { length = len, bends = bends, bendPer100 = len > 0 and turn / (len / 100) or 0, steep20 = len > 0 and s20 / len or 0, steep35 = len > 0 and s35 / len or 0,
    road = samples > 0 and roadN / samples or nil, climb = climb }
end
function Audit.ShapeText(s)
  return format("%d bends over 30 deg, heading change %.0f deg per 100 yd, %.0f%% over a 20 deg grade, %.0f%% over 35 deg, road %s, climb %.0f yd",
    s.bends, s.bendPer100, s.steep20 * 100, s.steep35 * 100, s.road and format("%.0f%%", s.road * 100) or "no road data", s.climb)
end

function Audit.Summary(a)
  return format("%d samples, %d off the mesh (%.1f%%), longest run %d yd, corner height gap %.1f yd", a.samples, a.off, a.offPct, a.longestOff, a.cornerGap)
end
