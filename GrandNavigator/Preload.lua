-- Grand Navigator preload: the client reads a data addon in one call that no job can split over frames (30 to 60 ms for a block of tiles, over half a second
-- for a continent), so a route that first needs the data in the middle of play stutters. The loading screen that comes with every zone change and /reload is
-- the place for it: when the player has entered the world, the data of the continent they are on is loaded, along with the shortcut table and the radar atlas.
-- It costs memory (the compressed tiles of the continent stay in Lua, 40 to 55 MB) and a longer loading screen; setting `preload` turns it off, and the data
-- then loads when a route needs it, as before.

local GN = GrandNavigator
local Preload = {}
GN.Preload = Preload

local RETRIES, RETRY_SECONDS = 3, 2 -- the client sometimes has no map position for the player in the first moments; it is asked again a few times

-- Whether the data of the player's continent is loaded during loading screens (default on; saved as opts.preload = false when off). Returns true or false.
function Preload.On() return GN.DB().opts.preload ~= false end

-- Turns the preload on or off (anything but true is off). Returns the state now.
function Preload.SetOn(on)
  local o = GN.DB().opts
  if on == true then o.preload = nil else o.preload = false end
  return Preload.On()
end

-- Loads what routes and the radar need on a map (a continent's world map id): its tiles, the shortcut table and the atlas. Each is loaded once however
-- often this is called. Returns the names of the addons loaded by this call (none when everything was there, or the map has no data).
function Preload.Now(map)
  local names = {}
  if not GN.GoodNumber(map) then return names end
  local loads = GN.prof.loads
  local n0 = #loads
  if GN.Mesh.Has(map) then
    GN.Mesh.LoadMap(map)
    if GN.Gates then GN.Gates.Has(map) end
    -- the radar's atlas is about 30 to 35 MB of text a continent: it is loaded with the rest only while the radar is on (the radar loads it when it first draws)
    if GN.Atlas and GN.Radar and GN.Radar.On() then GN.Atlas.LoadMap(map) end
  end
  for i = n0 + 1, #loads do names[#names + 1] = loads[i].name end
  return names
end

-- Called when the player has entered the world: loads the continent they stand on. The position can be missing for a moment, so it is tried again a few times.
local function onEnter(tries)
  if not Preload.On() then return end
  local map = GN.PlayerWorld()
  if map then
    Preload.Now(map)
  elseif tries < RETRIES and GN.Global("C_Timer") and GN.Global("C_Timer").After then
    GN.Global("C_Timer").After(RETRY_SECONDS, GN.Timed("preload", function() onEnter(tries + 1) end))
  end
end

GN.On("PLAYER_ENTERING_WORLD", function() onEnter(0) end)
