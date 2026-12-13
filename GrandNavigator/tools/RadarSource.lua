-- Grand Navigator radar source: the one radar file that knows about navigation. It tells the radar (tools/Radar.lua) where the player is, which lines to draw (the walls of
-- buildings, the edge of the ground that cannot be walked and the contour lines, all from the atlas) and which routes to draw, from the overlay's route layers. Radar.lua draws what this gives it and reads nothing else of the navigation code, so the two can change apart; the contract
-- is at the top of Radar.lua.

local GN = GrandNavigator
local Atlas, Overlay = GN.Atlas, GN.Overlay
local floor = math.floor

local Source = {}
GN.RadarSource = Source

-- Whether the radar should draw nothing now: inside an instance (the client hides positions there), with the world map open (it would cover it), or on a flight
-- path.
function Source.Hidden()
  local restricted, why = GN.Restricted()
  if restricted and why == "instance" then return true end
  if GN.Env.onTaxi() then return true end
  return WorldMapFrame ~= nil and WorldMapFrame.IsShown ~= nil and WorldMapFrame:IsShown() and true or false
end

-- The player's place: map, x, y; nil when there is none. Nothing the radar draws depends on the height.
function Source.Player()
  local map, x, y = GN.PlayerWorld()
  if not map then return nil end
  return map, x, y
end

function Source.Facing() return GN.Facing() end

-- Merges wall pieces that lie on one line and touch or overlap: `list` is a list of segments { x1, y1, x2, y2 } in world yards. Of the pieces, longest first, each takes in the pieces after it
-- whose two ends lie within `tol` yards (default Source.MERGE_OFFSET) of its line and whose extent along the line comes within `gap` yards (default Source.MERGE_GAP) of its own, and grows to
-- cover them; the line itself never moves, so no end of an original piece is more than `tol` yards from the piece that replaces it. Pieces that do not merge are kept as they are. Entries
-- that are not four finite numbers, and pieces of no length, are dropped. Returns a new list. Yields through GN.Slice inside a job.
Source.MERGE_OFFSET, Source.MERGE_GAP = 0.25, 0.5
local GRID = 4   -- yards a side of the cells that find the pieces near one another
function Source.Merge(list, tol, gap)
  local out = {}
  if type(list) ~= "table" then return out end
  if not (GN.Finite(tol) and tol >= 0) then tol = Source.MERGE_OFFSET end
  if not (GN.Finite(gap) and gap >= 0) then gap = Source.MERGE_GAP end
  local segs, order = {}, {}
  for _, e in ipairs(list) do
    if type(e) == "table" and GN.Finite(e[1]) and GN.Finite(e[2]) and GN.Finite(e[3]) and GN.Finite(e[4]) then
      local dx, dy = e[3] - e[1], e[4] - e[2]
      local len = math.sqrt(dx * dx + dy * dy)
      if len > 1e-6 then
        local k = #segs + 1
        segs[k] = { e[1], e[2], e[3], e[4], len = len, ux = dx / len, uy = dy / len }
        order[k] = k
      end
    end
  end
  local n = #segs
  table.sort(order, function(a, b) if segs[a].len ~= segs[b].len then return segs[a].len > segs[b].len end return a < b end)
  local grid = {}
  local function key(ix, iy) return ix * 100003 + iy end
  for i = 1, n do
    local e = segs[i]
    for ix = floor((math.min(e[1], e[3]) - gap) / GRID), floor((math.max(e[1], e[3]) + gap) / GRID) do
      for iy = floor((math.min(e[2], e[4]) - gap) / GRID), floor((math.max(e[2], e[4]) + gap) / GRID) do
        local k = key(ix, iy)
        local bucket = grid[k]
        if not bucket then bucket = {}; grid[k] = bucket end
        bucket[#bucket + 1] = i
      end
    end
  end
  local dead, done = {}, {}
  for at, a in ipairs(order) do
    if not dead[a] then
      done[a] = true
      local e = segs[a]
      local ox, oy, ux, uy = e[1], e[2], e.ux, e.uy
      local t0, t1, merged, grew = 0, e.len, false, true
      while grew do
        grew = false
        local ax, ay, bx, by = ox + ux * t0, oy + uy * t0, ox + ux * t1, oy + uy * t1
        for ix = floor((math.min(ax, bx) - gap) / GRID), floor((math.max(ax, bx) + gap) / GRID) do
          for iy = floor((math.min(ay, by) - gap) / GRID), floor((math.max(ay, by) + gap) / GRID) do
            local bucket = grid[key(ix, iy)]
            for _, j in ipairs(bucket or {}) do
              if not dead[j] and not done[j] then
                local f = segs[j]
                local d1 = (f[1] - ox) * -uy + (f[2] - oy) * ux
                local d2 = (f[3] - ox) * -uy + (f[4] - oy) * ux
                if d1 <= tol and d1 >= -tol and d2 <= tol and d2 >= -tol then
                  local p1 = (f[1] - ox) * ux + (f[2] - oy) * uy
                  local p2 = (f[3] - ox) * ux + (f[4] - oy) * uy
                  local lo, hi = math.min(p1, p2), math.max(p1, p2)
                  if lo <= t1 + gap and hi >= t0 - gap then
                    dead[j], merged, grew = true, true, true
                    if lo < t0 then t0 = lo end
                    if hi > t1 then t1 = hi end
                  end
                end
              end
            end
          end
        end
      end
      if merged then out[#out + 1] = { ox + ux * t0, oy + uy * t0, ox + ux * t1, oy + uy * t1 } else out[#out + 1] = { e[1], e[2], e[3], e[4] } end
      if at % 64 == 0 then GN.Slice() end
    end
  end
  return out
end

-- The lines of the square of `size` yards round (cx, cy), which is a block of the atlas (the radar's cell): { walls, floors, edges, contours, index, streets, sindex, fill }, each but
-- `fill` a list of segments { x1, y1, x2, y2 } in world yards: `walls` the walls on the main walkable level, `floors` the walls
-- of the other floors, `edges` the edge of the ground that cannot be walked, `contours` the terrain's contour lines and `index` every fifth of them, `streets` the contour lines of
-- the street surface and `sindex` every fifth of them, `fill` the picture of the unwalkable ground: { file, left, right, top, bottom } (a texture and the part of it
-- that is this square), or nil when there is none. Empty lists where the atlas has no block. `detail` thins what is drawn faintly (never the walls on the main level or the edges of the ground, nor the index
-- lines): "full" gives everything; "balanced" leaves out the odd levels of the plain contour and street lines and the walls of other floors under FLOOR_MIN.balanced yards;
-- "light" leaves out all plain contour and street lines and the walls of other floors under FLOOR_MIN.light yards. Anything else is "full". With `merge` the walls and the walls of other floors
-- go through Source.Merge first (before the short ones are left out). `fillRes` (4, 2 or 1 pixels to the yard) chooses the resolution of the fill picture (see Atlas.FillImage). Yields through GN.Slice inside a job.
Source.FLOOR_MIN = { balanced = 2, light = 4 }
function Source.Lines(map, cx, cy, size, detail, merge, fillRes)
  local out = { walls = {}, floors = {}, edges = {}, contours = {}, index = {}, streets = {}, sindex = {} }
  if not (GN.GoodNumber(map) and GN.GoodXY(cx, cy) and size == Atlas.BLOCK) then return out end
  local b = Atlas.Block(map, floor(cx / size), floor(cy / size))
  if not b then return out end
  -- the walls of a packed list (four numbers each) as a list of segments, merged when asked, without those shorter than `shortest` yards (all are kept when that is nil)
  local function flat(src, n, shortest)
    local list = {}
    for i = 1, n do
      local k = i * 4
      list[i] = { src[k - 3], src[k - 2], src[k - 1], src[k] }
      if i % 512 == 0 then GN.Slice() end
    end
    if merge then list = Source.Merge(list) end
    if not shortest then return list end
    local kept, least = {}, shortest ^ 2
    for _, w in ipairs(list) do
      local dx, dy = w[3] - w[1], w[4] - w[2]
      if dx * dx + dy * dy >= least then kept[#kept + 1] = w end
    end
    return kept
  end
  out.walls = flat(b.w, b.nw)
  out.floors = flat(b.w2, b.nw2, Source.FLOOR_MIN[detail])
  if b.fill == 1 then
    local file, l, r, t, bt = Atlas.FillImage(map, floor(cx / size), floor(cy / size), fillRes)
    if file then out.fill = { file = file, l, r, t, bt } end
  end
  local function chains(lines, plain, marked)
    local n, m = #plain, marked and #marked or 0
    for _, line in ipairs(lines) do
      local list, at = plain, n
      local drawn = true
      if marked then
        if line.level % Atlas.INDEX_EVERY == 0 then list, at = marked, m
        elseif detail == "light" or (detail == "balanced" and line.level % 2 ~= 0) then drawn = false end
      end
      if drawn then
        for k = 1, line.n - 1 do at = at + 1; list[at] = { line[2 * k - 1], line[2 * k], line[2 * k + 1], line[2 * k + 2] } end
        if list == plain then n = at else m = at end
      end
    end
    GN.Slice()
  end
  chains(b.edges, out.edges)
  chains(b.contours, out.contours, out.index)
  chains(b.streets, out.streets, out.sindex)
  return out
end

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
