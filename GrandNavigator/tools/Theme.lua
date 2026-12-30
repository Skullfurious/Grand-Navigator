-- The theme of the search box. The themes themselves are in ThemeKit.lua, which every Grand addon shares; new ones are made in Grand Creator Kit.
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

function Theme.Set(name)
  GN.DB().opts.findTheme = name ~= Theme.LIVE and name or nil
  Theme.Palette() -- keeps a copy of a saved theme now, not when the box is first opened
  if GN.Spotlight then GN.Spotlight.Skin() end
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
    if GN.Spotlight then GN.Spotlight.Skin() end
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
