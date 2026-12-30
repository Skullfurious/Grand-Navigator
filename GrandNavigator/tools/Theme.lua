-- Theme selection and shared Grand Minimap Hub registration. The themes themselves are in ThemeKit.lua, which every Grand addon shares; new ones are made in Grand Creator Kit.
--   Theme.Names()      the list entries, in order (saved themes are "hud:<name>")
--   Theme.Name()       the entry in use; Theme.Set(name) picks one (opts.findTheme)
--   Theme.Label(name)  the name shown for an entry
--   Theme.Palette()    { bg, accent, text, font or nil, alpha or nil }
-- While all Grand addons match, a theme picked here is picked in the others too, and the other way round.
local GN = GrandNavigator
local Kit = GN.ThemeKit

local Theme = {}
GN.SearchTheme = Theme
Theme.LIVE = Kit.LIVE
Theme.Names, Theme.Label = Kit.Ids, Kit.Label

function Theme.Name()
  local db = GrandNavigatorDB
  local name = type(db) == "table" and type(db.opts) == "table" and db.opts.findTheme
  return type(name) == "string" and name or Theme.LIVE
end

-- Refreshes Grand Navigator's themed HUD panels (status strip, action bar, progress line).
local function paintFrames()
  if GN.Nav and GN.Nav.ApplyTheme then GN.Nav.ApplyTheme() end
  if GN.Bar and GN.Bar.ApplyTheme then GN.Bar.ApplyTheme() end
end

function Theme.Set(name)
  GN.DB().opts.findTheme = name ~= Theme.LIVE and name or nil
  Theme.Palette() -- keeps a copy of a saved theme now
  paintFrames()
  Kit.Picked(name)
end

function Theme.Palette() return Kit.Palette(Theme.Name(), GN.DB().opts) end

Kit.Connect({
  id = "GrandNavigator", title = "Grand Navigator",
  Get = Theme.Name,
  Set = function(id)
    Theme.Set(id)
    if GN.Options.Page() then GN.Options.Page().Refresh() end
  end,
  Store = function() return GN.DB().opts end,
  Refresh = function()
    Theme.Palette()
    paintFrames()
    if GN.Options.Page() then GN.Options.Page().Refresh() end
  end,
})

Kit.RegisterHub("navigator", {
  title = "Grand Navigator",
  order = 20,
  open = function() if GN.Options then GN.Options.Open() end end,
  store = function() return GN.DB().opts end,
  refresh = function() if GN.Options and GN.Options.Page() then GN.Options.Page().Refresh() end end,
})

-- Concise 2-line status summary for the shared /gdebug command.
local function DebugStatus()
  local map = GN.PlayerWorld and GN.PlayerWorld() or nil
  local hasMesh = map and GN.Mesh and GN.Mesh.Has and GN.Mesh.Has(map) or false
  local tiles = (GN.Mesh and GN.Mesh.Loaded) and (GN.Mesh.Loaded(map or 0)) or 0
  local mem = (GN.AddonMemory and GN.AddonMemory()) or (collectgarbage("count") / 1024)
  local d = GN.Nav and GN.Nav.dest
  local destStr = d and string.format("map %s %d,%d (%s)%s", tostring(d.map), d.x, d.y, tostring(d.src),
    d.failed and (" FAIL:" .. tostring(d.reason)) or "") or "none"
  local scoreStr = GN.Nav and GN.Nav.score and (GN.Nav.score .. "/100") or "-"
  local f = GN.Transport and GN.Transport.Following and GN.Transport.Following()
  local tripStr = f and string.format("leg %s/%s", tostring(f.i), tostring(f.legs and #f.legs)) or "none"
  return {
    string.format("v%s | map=%s mesh=%s tiles=%d mem=%.0fMB | errors=%d",
      tostring(GN.version), tostring(map), tostring(hasMesh), tiles, mem, GN.errorCount or 0),
    string.format("dest=%s | score=%s | trip=%s | debug=%s",
      destStr, scoreStr, tripStr, GN.Debug and GN.Debug.on and "recording" or "off"),
  }
end

Kit.RegisterDebug("nav", {
  title = "Grand Navigator",
  order = 20,
  aliases = { "navigator", "gn" },
  status = DebugStatus,
  detail = function(rest)
    if GN.Commands and GN.Commands.debug then GN.Commands.debug(rest)
    elseif GN.Debug and GN.Debug.Toggle then GN.Debug.Toggle() end
  end,
})
