-- Grand Navigator radar source: the one radar file that knows about navigation. It tells the radar (tools/Radar.lua) where the player is, which ground can be
-- walked, where the walls are and which routes to draw, from the navigation mesh, the floor memory and the overlay's route layers. Radar.lua draws what this
-- gives it and reads nothing else of the navigation code, so the two can change apart; the contract is at the top of Radar.lua.

local GN = GrandNavigator
local Mesh, Overlay = GN.Mesh, GN.Overlay
local floor, min, max = math.floor, math.min, math.max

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

-- The player's place: map, x, y and the height the floor memory has when it knows one.
function Source.Player()
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  local st = GN.Floor and GN.Floor.state
  return map, x, y, (st and st.known and not GN.Env.onTaxi()) and st.z or nil
end

function Source.Facing() return GN.Facing() end

-- The walkable ground connected to (x, y) within R yards (Mesh.Reach), laid out for Blocked: { set = global polygon ids, map, cells = { "ix:iy" -> list of
-- { t, p, minx, maxx, miny, maxy } } } with a list for each radar cell (Radar.CELL yards) a polygon touches, cliff polygons left out (they are not ground).
-- False when no polygon lies under the point (nothing known there). Yields through GN.Slice inside a job.
function Source.Surface(map, x, y, z, R)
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

-- The wall segments near (cx, cy): the outline of the walkable ground, in world yards. Yields through GN.Slice inside a job.
function Source.Walls(map, cx, cy, R, z, surface)
  if not (GN.GoodNumber(map) and GN.GoodXY(cx, cy) and GN.GoodNumber(R) and R > 0 and R <= Source.MAX_YARDS) then return {} end
  if z ~= nil and not GN.GoodNumber(z) then z = nil end
  if type(surface) ~= "table" then surface = nil end
  return Overlay.EdgesJob(map, cx, cy, R, false, z, surface and surface.set or false)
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
-- Yields through GN.Slice inside a job.
function Source.Blocked(map, cx, cy, size, res, z, surface)
  if type(surface) ~= "table" or not surface.cells or not GN.GoodNumber(map) or not GN.GoodXY(cx, cy) or not (GN.GoodNumber(size) and size > 0 and GN.GoodNumber(res) and res > 0) then return {}, {} end
  local n = floor(size / res + 0.5)
  if n < 1 or n > 256 then return {}, {} end
  local x0, y0 = cx - size / 2, cy - size / 2
  local C = GN.Radar.CELL
  local list = surface.cells[floor(cx / C) .. ":" .. floor(cy / C)] or {}
  local covered = {}
  for i = 1, n do covered[i] = {} end
  for count, rec in ipairs(list) do
    local t, p, minx, maxx, miny, maxy = rec[1], rec[2], rec[3], rec[4], rec[5], rec[6]
    local ps, pi, vx, vy = t.ps, t.pi, t.vx, t.vy
    local a, b = ps[p], ps[p + 1] - 1
    local mark = Mesh.Steep(t, p) and 2 or 1
    local i0, i1 = max(1, floor((minx - x0) / res + 0.5)), min(n, floor((maxx - x0) / res + 0.5) + 1)
    local j0, j1 = max(1, floor((miny - y0) / res + 0.5)), min(n, floor((maxy - y0) / res + 0.5) + 1)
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
            for k = a, b do
              local q = pi[k]
              local x2, y2 = vx[q], vy[q]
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
    if count % 16 == 0 then GN.Slice() end
  end
  -- what is not covered is blocked, where there is a mesh tile to say so
  local hasTile, blocked, steep = {}, {}, {}
  for i = 1, n do
    local row, srow, col = {}, {}, covered[i]
    local sx = x0 + (i - 0.5) * res
    for j = 1, n do
      if not col[j] then
        local r, c = Mesh.TileOf(sx, y0 + (j - 0.5) * res)
        local key = r * 1000 + c
        local has = hasTile[key]
        if has == nil then has = Mesh.HasTile(map, r, c); hasTile[key] = has end
        if has then row[j] = true end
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
