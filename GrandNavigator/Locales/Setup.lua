-- Grand Navigator localization setup: tells Locales\Locale.lua, which runs next, where to put its functions (the addon's own table, so every file reaches them as
-- GN.L, GN.LocText...) and where the language choice is saved (GrandNavigatorDB.opts.language; "auto", the default, is not saved).
local _, ns = ...

GrandNavigator = GrandNavigator or {}
local GN = GrandNavigator

ns.LocaleHost = GN
ns.LocaleStore = {
  get = function()
    local db = GrandNavigatorDB
    return type(db) == "table" and type(db.opts) == "table" and db.opts.language or nil
  end,
  set = function(code) GN.DB().opts.language = code ~= "auto" and code or nil end,
}
