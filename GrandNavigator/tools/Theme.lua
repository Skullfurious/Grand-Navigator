-- Colour themes of the search box: the same list as Grand Radar and Grand Notifier, with the palettes of the author's compass addon (Grand Compass HUD).
--   Theme.Names()      the list entries, in order (the compass's own saved themes are "hud:<name>")
--   Theme.Name()       the entry in use; Theme.Set(name) picks one (opts.findTheme)
--   Theme.Label(name)  the name shown for an entry
--   Theme.Palette()    { bg, accent, text, font or nil, alpha or nil }
-- "Match Grand Compass" (the default) reads the compass's saved colours and font and never writes to them; without the compass it follows your faction.
local GN = GrandNavigator

local Theme = {}
GN.SearchTheme = Theme
Theme.MATCH = "Match compass"

local ARIAL, MORPHEUS = "Fonts\\ARIALN.TTF", "Fonts\\MORPHEUS.ttf"
local function hex(h) return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 } end
local function P(bg, accent, text, font, alpha) return { bg = bg, accent = accent, text = text, font = font, alpha = alpha } end

local FACTION = {
  Alliance = P({ 0.05, 0.09, 0.18 }, { 0.96, 0.78, 0.30 }, { 0.92, 0.94, 0.98 }),
  Horde = P({ 0.16, 0.05, 0.05 }, { 0.95, 0.72, 0.25 }, { 0.96, 0.91, 0.88 }),
  Neutral = P({ 0.08, 0.08, 0.10 }, { 1.00, 0.82, 0.00 }, { 0.95, 0.95, 0.95 }),
}

local PALETTES = {
  ["Dark"] = P({ 0.05, 0.05, 0.05 }, { 0.92, 0.92, 0.92 }, { 0.80, 0.80, 0.80 }),
  ["High Contrast"] = P({ 0, 0, 0 }, { 1.00, 0.90, 0.00 }, { 1, 1, 1 }, nil, 1),
  ["Assassins"] = P({ 0.95, 0.94, 0.89 }, { 0.10, 0.20, 0.45 }, { 0.12, 0.12, 0.16 }),
  ["Alliance"] = P({ 0.04, 0.10, 0.25 }, { 1.00, 0.82, 0.20 }, { 0.90, 0.93, 1.00 }),
  ["Horde"] = P({ 0.25, 0.04, 0.04 }, { 0.96, 0.32, 0.24 }, { 0.95, 0.85, 0.80 }),
  ["UNSC"] = P({ 0.08, 0.10, 0.07 }, { 1.00, 0.72, 0.15 }, { 0.78, 0.85, 0.70 }, ARIAL),
  ["Nordic"] = P({ 0.12, 0.15, 0.18 }, { 0.55, 0.70, 0.78 }, { 0.82, 0.87, 0.90 }, ARIAL),
  ["Azeroth"] = P({ 0.28, 0.20, 0.10 }, { 1.00, 0.82, 0.00 }, { 0.95, 0.88, 0.70 }, MORPHEUS),
  ["Pink"] = P({ 0.35, 0.10, 0.25 }, { 1.00, 0.50, 0.75 }, { 1.00, 0.90, 0.95 }),
  ["Tactical"] = P({ 0.04, 0.12, 0.05 }, { 0.30, 1.00, 0.30 }, { 0.70, 1.00, 0.70 }, ARIAL),
  ["Frost"] = P({ 0.05, 0.12, 0.20 }, { 0.45, 0.80, 1.00 }, { 0.85, 0.95, 1.00 }),
  ["Ember"] = P({ 0.18, 0.06, 0.02 }, { 1.00, 0.55, 0.15 }, { 1.00, 0.90, 0.80 }),
  ["Catppuccin"] = P({ 0.118, 0.118, 0.180 }, { 0.796, 0.651, 0.969 }, { 0.804, 0.839, 0.957 }),
  ["Tokyo Night"] = P({ 0.102, 0.106, 0.149 }, { 0.478, 0.635, 0.969 }, { 0.753, 0.792, 0.961 }),
  ["Rose Pine"] = P(hex("191724"), hex("f6c177"), hex("e0def4")),
  ["Gruvbox"] = P(hex("282828"), hex("fe8019"), hex("ebdbb2")),
  ["Dracula"] = P(hex("282a36"), hex("bd93f9"), hex("f8f8f2")),
  ["Kanagawa"] = P(hex("1f1f28"), hex("e6c384"), hex("dcd7ba"), ARIAL),
  ["Everforest"] = P(hex("2d353b"), hex("a7c080"), hex("d3c6aa")),
  ["Synthwave"] = P(hex("140a2a"), hex("ff2e97"), hex("c8f4ff")),
}
PALETTES["Tactical Minimal"], PALETTES["Frost Minimal"], PALETTES["Ember Minimal"] = PALETTES.Tactical, PALETTES.Frost, PALETTES.Ember

local ORDER = { Theme.MATCH, "Default", "Dark", "High Contrast", "Assassins", "Alliance", "Horde", "UNSC", "Nordic", "Azeroth", "Pink",
  "Tactical", "Tactical Minimal", "Frost", "Frost Minimal", "Ember", "Ember Minimal",
  "Catppuccin", "Tokyo Night", "Rose Pine", "Gruvbox", "Dracula", "Kanagawa", "Everforest", "Synthwave" }

local function compass()
  local db = GN.Global("GrandCompassHUDDB")
  if type(db) == "table" then return db end
end

local function colour(c)
  if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number" and type(c[3]) == "number" then return c end
end

-- A palette read from a compass settings table (its live settings or one of its saved themes), or nil.
local function fromCompass(src)
  if type(src) ~= "table" then return nil end
  local bg = colour(src.bgMode == "solid" and src.bgSolid or src.bgCenter)
  local accent, text = colour(src.cardinalColor), colour(src.textColor)
  if not (bg and accent and text) then return nil end
  return P(bg, accent, text, type(src.fontPath) == "string" and src.fontPath ~= "" and src.fontPath or nil)
end

function Theme.Names()
  local out, saved = {}, {}
  for i, name in ipairs(ORDER) do out[i] = name end
  local db = compass()
  for name in pairs(db and type(db.themes) == "table" and db.themes or {}) do
    if type(name) == "string" then saved[#saved + 1] = "hud:" .. name end
  end
  table.sort(saved)
  for _, name in ipairs(saved) do out[#out + 1] = name end
  return out
end

function Theme.Label(name)
  if name == Theme.MATCH then return "Match Grand Compass" end
  local saved = name:match("^hud:(.*)$")
  return saved and (saved .. " (saved)") or name
end

function Theme.Name()
  local db = GrandNavigatorDB
  local name = type(db) == "table" and type(db.opts) == "table" and db.opts.findTheme
  return type(name) == "string" and name or Theme.MATCH
end

function Theme.Set(name)
  GN.DB().opts.findTheme = name ~= Theme.MATCH and name or nil
  if GN.Spotlight then GN.Spotlight.Skin() end
end

local function faction()
  local fg = GN.Global("UnitFactionGroup")
  local ok, name
  if fg then ok, name = pcall(fg, "player") end
  return (ok and FACTION[name]) or FACTION.Neutral
end

function Theme.Palette()
  local name, db = Theme.Name(), compass()
  local p
  if name == Theme.MATCH then p = fromCompass(db)
  elseif PALETTES[name] then p = PALETTES[name]
  else
    local saved = name:match("^hud:(.*)$")
    if saved and db and type(db.themes) == "table" then p = fromCompass(db.themes[saved]) end
  end
  return p or faction()
end
