-- Themes, shared by every Grand addon. This file is identical in all of them: the master copy is kept
-- outside the addons and copied in, so change the master, never one copy.
--
-- It holds the built-in themes, reads the themes made in Grand Creator Kit (or saved earlier in Grand
-- Compass HUD), and turns a theme into the colors each addon draws with. It works without Grand Creator
-- Kit and without Grand Compass HUD, and never writes to their saved settings.
--
-- A theme is one table. Colors are { r, g, b }; the ones marked * may be left out:
--   bg, accent, text, north, xp           the five base colors
--   marker*, icon*, edge*                 the accent unless given
--   alpha*                                opacity of the background, 0 to 1
--   flat*                                 true: no shadow or outline on text
--   fontName*, fontPath*                  the font
--   compass*                              Grand Compass HUD settings that differ from what the colors give
--   radar*                                Grand Radar colors that differ from what the colors give
--
-- A theme is chosen by id: a built-in name, or "hud:<name>" for a saved one. Kit.LIVE stands for whatever Grand
-- Compass HUD shows while that is no theme (Daylight, or a look changed by hand); it is never offered in a list.
local _, ns = ...
if type(ns) ~= "table" then ns = {} end
local host = ns.LocaleHost or ns
local L, LocKey = host.L, host.LocKey

local Kit = {}
host.ThemeKit = Kit

Kit.LIVE = "Match compass"    -- see above; the value is what older versions saved
Kit.DEFAULT = "Default"       -- the faction theme
local SAVED = "hud:"

-- A client global. Addons that swap globals in their tests provide host.Global.
local function Global(name)
  if type(host.Global) == "function" then return host.Global(name) end
  return _G[name]
end

local function Copy(v)
  if type(v) ~= "table" then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = Copy(x) end
  return t
end
Kit.Copy = Copy

local function Same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not Same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

-- { r, g, b } from a saved color, or nil when it is not one.
local function Color(c)
  if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number" and type(c[3]) == "number" then
    return { c[1], c[2], c[3] }
  end
end

-- Built-in themes ----------------------------------------------------------------------------------------

local function hex(h) return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 } end
local function fade(c, a) return { c[1], c[2], c[3], a } end

local function T(bg, accent, text, north, xp, more)
  local t = { bg = bg, accent = accent, text = text, north = north, xp = xp }
  for k, v in pairs(more or {}) do t[k] = v end
  return t
end

local WARM = { 1.00, 0.96, 0.85 }
local FACTION = {
  Alliance = T({ 0.05, 0.09, 0.18 }, { 0.96, 0.78, 0.30 }, { 0.92, 0.94, 0.98 }, WARM, { 0.25, 0.50, 0.95 },
    { compass = { bgCenter = { 0.05, 0.09, 0.18, 0.88 } } }),
  Horde = T({ 0.16, 0.05, 0.05 }, { 0.95, 0.72, 0.25 }, { 0.96, 0.91, 0.88 }, WARM, { 0.80, 0.15, 0.12 },
    { marker = { 0.90, 0.25, 0.18 }, compass = { bgCenter = { 0.16, 0.05, 0.05, 0.88 } } }),
  Neutral = T({ 0.08, 0.08, 0.10 }, { 1.00, 0.82, 0.00 }, { 0.95, 0.95, 0.95 }, WARM, { 0.58, 0.00, 0.55 },
    { compass = { bgCenter = { 0.08, 0.08, 0.10, 0.88 } } }),
}

local ARIAL, ARIALN = "Arial Narrow", "Fonts\\ARIALN.TTF"
local MORPHEUS, MORPHEUS_TTF = "Morpheus", "Fonts\\MORPHEUS.ttf"

-- The names in the order lists show them. They are saved, so they stay English and Kit.Label translates
-- them; the ones without LocKey are the names of published palettes, or the same in every language.
Kit.BUILTIN = { LocKey("Default"), LocKey("Dark"), LocKey("High Contrast"), LocKey("Assassins"), LocKey("Alliance"), LocKey("Horde"),
  "UNSC", LocKey("Nordic"), LocKey("Azeroth"), LocKey("Pink"), LocKey("Tactical"), LocKey("Tactical Minimal"), LocKey("Frost"),
  LocKey("Frost Minimal"), LocKey("Ember"), LocKey("Ember Minimal"),
  "Catppuccin", "Tokyo Night", "Rose Pine", "Gruvbox", "Dracula", "Kanagawa", "Everforest", "Synthwave" }

local THEMES = {
  Dark = T({ 0.05, 0.05, 0.05 }, { 0.92, 0.92, 0.92 }, { 0.80, 0.80, 0.80 }, { 0.95, 0.42, 0.42 }, { 0.45, 0.45, 0.52 }, { compass = {
    bgMode = "solid", bgSolid = { 0.04, 0.04, 0.04, 0.90 }, fadeEdges = true, fadeAmount = 0.30, outlineWidth = 1 } }),
  -- Opaque black plate, pure white text, yellow accents: readable over any scene.
  ["High Contrast"] = T({ 0, 0, 0 }, { 1.00, 0.90, 0.00 }, { 1, 1, 1 }, { 1.00, 0.30, 0.25 }, { 0.20, 1.00, 0.40 }, { alpha = 1, compass = {
    bgMode = "solid", bgSolid = { 0, 0, 0, 1 }, bgCenter = { 0, 0, 0, 0.90 }, tickColor = { 1, 1, 1, 1 }, fadeEdges = true, fadeAmount = 0.20,
    fontSize = 16, height = 40, span = 150, markerStyle = "short", showDegrees = true, showNumbers = true, mk_size = 18 } }),
  -- A light plate with dark, flat text.
  Assassins = T({ 0.95, 0.94, 0.89 }, { 0.10, 0.20, 0.45 }, { 0.12, 0.12, 0.16 }, { 0.62, 0.03, 0.05 }, { 0.20, 0.45, 0.85 }, {
    flat = true, icon = { 0.769, 0.035, 0.122 }, compass = {
    bgMode = "solid", bgSolid = { 0.95, 0.94, 0.89, 0.67 }, fadeEdges = true, fadeAmount = 0.35, outlineWidth = 0, markerStyle = "notch" } }),
  Alliance = T({ 0.04, 0.10, 0.25 }, { 1.00, 0.82, 0.20 }, { 0.90, 0.93, 1.00 }, { 1, 1, 1 }, { 0.20, 0.45, 0.95 }, { compass = {
    span = 150, fadeAmount = 0.40, outlineWidth = 1, outlineColor = { 0.02, 0.05, 0.15, 1 } } }),
  Horde = T({ 0.25, 0.04, 0.04 }, { 0.96, 0.32, 0.24 }, { 0.95, 0.85, 0.80 }, { 1.00, 0.75, 0.20 }, { 0.92, 0.22, 0.16 }, { compass = {
    flipTicks = true, markerStyle = "notch", outlineWidth = 1, outlineColor = { 0.12, 0.02, 0.02, 1 } } }),
  UNSC = T({ 0.08, 0.10, 0.07 }, { 1.00, 0.72, 0.15 }, { 0.78, 0.85, 0.70 }, { 1.00, 0.40, 0.15 }, { 0.55, 0.78, 0.30 }, {
    fontName = ARIAL, fontPath = ARIALN, compass = {
    bgMode = "solid", bgSolid = { 0.07, 0.09, 0.06, 0.88 }, fadeAmount = 0.25, height = 34, span = 130, markerStyle = "notch",
    showDegrees = true, showNumbers = true, outlineWidth = 1 } }),
  Nordic = T({ 0.12, 0.15, 0.18 }, { 0.55, 0.70, 0.78 }, { 0.82, 0.87, 0.90 }, { 0.90, 0.52, 0.47 }, { 0.45, 0.62, 0.70 }, {
    fontName = ARIAL, fontPath = ARIALN, compass = { outlineWidth = 1, markerStyle = "notch", showIntercardinals = false, fadeAmount = 0.80 } }),
  Azeroth = T({ 0.28, 0.20, 0.10 }, { 1.00, 0.82, 0.00 }, { 0.95, 0.88, 0.70 }, { 1.00, 0.45, 0.30 }, { 0.90, 0.65, 0.15 }, {
    fontName = MORPHEUS, fontPath = MORPHEUS_TTF, compass = {
    height = 42, fontSize = 15, span = 140, outlineWidth = 1, outlineColor = { 0.12, 0.07, 0.02, 1 }, mk_size = 18 } }),
  Pink = T({ 0.35, 0.10, 0.25 }, { 1.00, 0.50, 0.75 }, { 1.00, 0.90, 0.95 }, { 1, 1, 1 }, { 1.00, 0.40, 0.70 }, { compass = {
    span = 240, fadeAmount = 1.00, markerStyle = "notch", outlineWidth = 1, outlineColor = { 0.20, 0.03, 0.12, 1 } } }),
  Tactical = T({ 0.04, 0.12, 0.05 }, { 0.30, 1.00, 0.30 }, { 0.70, 1.00, 0.70 }, { 1.00, 0.40, 0.35 }, { 0.30, 0.90, 0.30 }, {
    fontName = ARIAL, fontPath = ARIALN, compass = {
    bgMode = "solid", bgSolid = { 0.03, 0.10, 0.04, 0.80 }, fadeEdges = true, fadeAmount = 0.25, height = 32, span = 120,
    markerStyle = "notch", showDegrees = true, showNumbers = true, outlineWidth = 1 } }),
  Frost = T({ 0.05, 0.12, 0.20 }, { 0.45, 0.80, 1.00 }, { 0.85, 0.95, 1.00 }, { 1, 1, 1 }, { 0.30, 0.65, 1.00 }, { compass = {
    span = 360, fadeAmount = 0.90, outlineWidth = 1, outlineColor = { 0.01, 0.05, 0.12, 1 } } }),
  Ember = T({ 0.18, 0.06, 0.02 }, { 1.00, 0.55, 0.15 }, { 1.00, 0.90, 0.80 }, { 1.00, 0.38, 0.25 }, { 1.00, 0.45, 0.10 }, { compass = {
    height = 44, fontSize = 16, mk_size = 18, outlineWidth = 1, outlineColor = { 0.12, 0.02, 0.00, 1 } } }),
  -- Published editor and terminal palettes: only the colors are borrowed.
  Catppuccin = T({ 0.118, 0.118, 0.180 }, { 0.796, 0.651, 0.969 }, { 0.804, 0.839, 0.957 }, { 0.953, 0.545, 0.659 }, { 0.537, 0.706, 0.980 }, { compass = {
    bgMode = "solid", bgSolid = { 0.118, 0.118, 0.180, 0.92 }, fadeEdges = true, fadeAmount = 0.30, markerStyle = "notch",
    outlineWidth = 1, outlineColor = { 0.07, 0.07, 0.11, 1 } } }),
  ["Tokyo Night"] = T({ 0.102, 0.106, 0.149 }, { 0.478, 0.635, 0.969 }, { 0.753, 0.792, 0.961 }, { 0.969, 0.463, 0.557 }, { 0.733, 0.604, 0.969 }, { compass = {
    fadeAmount = 0.50, showDegrees = true, outlineWidth = 1, outlineColor = { 0.04, 0.04, 0.08, 1 } } }),
  ["Rose Pine"] = T(hex("191724"), hex("f6c177"), hex("e0def4"), hex("eb6f92"), hex("9ccfd8"), { compass = {
    fadeAmount = 0.70, markerStyle = "notch", outlineWidth = 1, outlineColor = { 0.06, 0.05, 0.10, 1 } } }),
  Gruvbox = T(hex("282828"), hex("fe8019"), hex("ebdbb2"), hex("fb4934"), hex("b8bb26"), { compass = {
    bgMode = "solid", bgSolid = fade(hex("282828"), 0.92), fadeEdges = true, fadeAmount = 0.25, height = 36, fontSize = 15,
    showDegrees = true, showNumbers = true, outlineWidth = 1, outlineColor = { 0.10, 0.10, 0.10, 1 } } }),
  Dracula = T(hex("282a36"), hex("bd93f9"), hex("f8f8f2"), hex("ff5555"), hex("50fa7b"), { compass = {
    bgMode = "solid", bgSolid = fade(hex("282a36"), 0.92), fadeAmount = 0.35, markerStyle = "notch", span = 160,
    outlineWidth = 1, outlineColor = { 0.10, 0.10, 0.14, 1 } } }),
  Kanagawa = T(hex("1f1f28"), hex("e6c384"), hex("dcd7ba"), hex("e46876"), hex("7e9cd8"), { fontName = ARIAL, fontPath = ARIALN, compass = {
    span = 200, fadeAmount = 0.60, showIntercardinals = false, outlineWidth = 1, outlineColor = { 0.05, 0.05, 0.08, 1 } } }),
  Everforest = T(hex("2d353b"), hex("a7c080"), hex("d3c6aa"), hex("e67e80"), hex("dbbc7f"), { compass = {
    bgMode = "solid", bgSolid = fade(hex("2d353b"), 0.88), fadeEdges = true, fadeAmount = 0.50, height = 34,
    showTicks = true, showDegrees = false, outlineWidth = 1, outlineColor = { 0.08, 0.10, 0.11, 1 } } }),
  Synthwave = T(hex("140a2a"), hex("ff2e97"), hex("c8f4ff"), hex("ffe14d"), hex("00e5ff"), { marker = hex("00e5ff"), compass = {
    height = 38, fontSize = 15, span = 200, flipTicks = true, showDegrees = true, markerStyle = "notch", mk_size = 17,
    outlineWidth = 1, outlineColor = { 0.05, 0.02, 0.12, 1 } } }),
}

-- The Minimal themes: the same colors on a thin compass bar with no ticks, degrees inside it and a notch.
for name, solid in pairs({ Tactical = { 0.02, 0.08, 0.03, 0.45 }, Frost = { 0.03, 0.08, 0.14, 0.45 }, Ember = { 0.12, 0.04, 0.01, 0.45 } }) do
  local t = Copy(THEMES[name])
  local c = t.compass
  c.bgMode, c.bgSolid, c.height, c.fontSize, c.span = "solid", solid, 30, 14, 180
  c.fadeEdges, c.fadeAmount, c.flipTicks, c.showTicks, c.showIntercardinals = true, 0.5, false, false, false
  c.showDegrees, c.showNumbers = c.showDegrees == true, c.showNumbers == true
  c.degreeInline, c.markerStyle = true, "notch"
  THEMES[name .. " Minimal"] = t
end

-- The Default theme: it follows the character's faction.
function Kit.Faction()
  local fn = Global("UnitFactionGroup")
  local ok, faction
  if fn then ok, faction = pcall(fn, "player") end
  return ok and FACTION[faction] or FACTION.Neutral
end

-- A built-in theme by name, or nil. The table is shared: copy it before changing it.
function Kit.Builtin(name)
  if name == Kit.DEFAULT then return Kit.Faction() end
  return THEMES[name]
end

-- Grand Compass HUD ----------------------------------------------------------------------------------------

-- The compass settings that belong to a theme, with the compass's own defaults. The colors are not here:
-- every theme gives them.
Kit.COMPASS = {
  bgMode = "gradient", bgOpacity = 1, height = 38, span = 180, fontSize = 14, fadeEdges = true, fadeAmount = 0.50,
  showDegrees = false, degreeInline = true, showIntercardinals = true, showTicks = true, flipTicks = false, showNumbers = false,
  edgeLines = true, markerStyle = "short", outlineWidth = 0, xpBar = true, xpWave = true, xpFillMode = "left", xpFillStyle = "fadeCenter", xpFillStrength = 0.30,
  mk_size = 16, mk_shadowAlpha = 0.6, mk_shadowDist = 1.5, fontName = "Default (Game Font)", fontPath = "",
}
Kit.COMPASS_COLORS = { "bgSolid", "bgCenter", "bgEdge", "textColor", "cardinalColor", "northColor", "tickColor", "markerColor",
  "degreeColor", "xpColor", "outlineColor", "mk_color", "edgeColor" }

-- The compass settings a theme gives. A setting it says nothing about is absent.
function Kit.ToCompass(t)
  local bg, ac, tx = t.bg, t.accent, t.text
  local out = {
    bgSolid = fade(bg, t.alpha or 0.55), bgCenter = fade(bg, t.alpha or 0.90), bgEdge = fade(bg, 0),
    textColor = fade(tx, 1), tickColor = fade(tx, 0.55), degreeColor = fade(tx, 1),
    cardinalColor = fade(ac, 1), markerColor = fade(t.marker or ac, 1), mk_color = fade(t.icon or ac, 1), edgeColor = fade(t.edge or ac, 0.9),
    northColor = fade(t.north, 1), xpColor = fade(t.xp, 1), outlineColor = { 0, 0, 0, 1 },
  }
  if t.fontPath then out.fontName, out.fontPath = t.fontName, t.fontPath end
  for k, v in pairs(t.compass or {}) do out[k] = Copy(v) end
  return out
end

-- A theme made from compass settings (its live ones, or a theme saved in it), or nil when they are not
-- readable. Kit.ToCompass gives the same settings back.
function Kit.FromCompass(src)
  if type(src) ~= "table" then return nil end
  local bg = Color(src.bgMode == "solid" and src.bgSolid or src.bgCenter) or Color(src.bgSolid)
  local accent, text = Color(src.cardinalColor), Color(src.textColor)
  if not (bg and accent and text) then return nil end
  local base = Kit.Faction()
  local t = { bg = bg, accent = accent, text = text, north = Color(src.northColor) or Copy(base.north), xp = Color(src.xpColor) or Copy(base.xp) }
  for field, key in pairs({ marker = "markerColor", icon = "mk_color", edge = "edgeColor" }) do
    local c = Color(src[key])
    if c and not Same(c, accent) then t[field] = c end
  end
  if type(src.fontPath) == "string" and src.fontPath ~= "" then t.fontName, t.fontPath = src.fontName, src.fontPath end
  local given, own = Kit.ToCompass(t), {}
  for k in pairs(Kit.COMPASS) do
    if src[k] ~= nil and not Same(src[k], given[k]) and k ~= "fontName" and k ~= "fontPath" then own[k] = Copy(src[k]) end
  end
  for _, k in ipairs(Kit.COMPASS_COLORS) do
    if type(src[k]) == "table" and not Same(src[k], given[k]) then own[k] = Copy(src[k]) end
  end
  if next(own) then t.compass = own end
  return t
end

-- Colors for drawing -----------------------------------------------------------------------------------------

-- What an addon needs to draw a theme: bg, accent, text, north, marker, icon, edge (nil: the accent), font
-- (nil: the game's), alpha (nil: the addon's own), outline (false: flat text) and radar.
function Kit.Flat(t)
  return { bg = t.bg, accent = t.accent, text = t.text, north = t.north, xp = t.xp, marker = t.marker, icon = t.icon, edge = t.edge,
    font = type(t.fontPath) == "string" and t.fontPath ~= "" and t.fontPath or nil, alpha = t.alpha, outline = not t.flat, radar = t.radar }
end

local function mix(a, b, f) return { a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f } end
local EARTH = { 0.76, 0.58, 0.36 } -- roads lean toward this in every theme, so they read as ground
Kit.RADAR = { "wall", "contour", "road", "route", "backdrop", "fill", "quest", "service", "arrow", "cone" }

-- The colors of Grand Radar for a flat theme, by role.
function Kit.RadarColors(p)
  local bg, accent, text = p.bg, p.accent, p.text
  local marker, icon = p.marker or accent, p.icon or accent
  -- the route takes the marker color, or the North color when the marker would look the same as the walls
  local same = math.abs(marker[1] - accent[1]) + math.abs(marker[2] - accent[2]) + math.abs(marker[3] - accent[3]) < 0.15
  local out
  if 0.299 * bg[1] + 0.587 * bg[2] + 0.114 * bg[3] > 0.5 then
    -- light themes: dark lines vanish over the game world, so light lines go on a dark backdrop
    out = { wall = bg, contour = mix(bg, accent, 0.3), road = mix(bg, EARTH, 0.7), route = icon, backdrop = accent, fill = mix(accent, bg, 0.2),
      quest = icon, service = bg, arrow = icon, cone = bg }
  else
    out = { wall = accent, contour = mix(text, bg, 0.35), road = mix(text, EARTH, 0.85), route = same and p.north or marker, backdrop = bg,
      fill = mix(bg, accent, 0.22), quest = icon, service = text, arrow = marker, cone = accent }
  end
  for _, k in ipairs(Kit.RADAR) do out[k] = p.radar and Color(p.radar[k]) or out[k] end
  return out
end

-- Readable text: colors are pushed toward white or black until they stand out from the background enough.
local function Chan(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
function Kit.Luminance(c) return 0.2126 * Chan(c[1]) + 0.7152 * Chan(c[2]) + 0.0722 * Chan(c[3]) end
local function Contrast(a, b)
  local x, y = Kit.Luminance(a), Kit.Luminance(b)
  if x < y then x, y = y, x end
  return (x + 0.05) / (y + 0.05)
end
function Kit.Readable(c, bg, want)
  local r = { c[1], c[2], c[3], c[4] or 1 }
  if Contrast(r, bg) >= want then return r end
  local target = Kit.Luminance(bg) > 0.4 and 0 or 1
  for i = 1, 10 do
    local m = fade(mix(c, { target, target, target }, i / 10), c[4] or 1)
    if Contrast(m, bg) >= want then return m end
  end
  return { target, target, target, c[4] or 1 }
end

-- The colors of the compass's XP window for its settings (see Kit.ToCompass).
function Kit.TipColors(s)
  local bg = fade(s.bgMode == "solid" and s.bgSolid or s.bgCenter, 1)
  local Readable = Kit.Readable
  return {
    bg = bg, edge = fade(s.edgeColor, 1),
    accent = Readable(s.markerColor or s.cardinalColor, bg, 3),
    title = Readable(s.cardinalColor, bg, 4.5),
    text = Readable(s.textColor, bg, 4.5),
    -- "Remaining" is a positive green pulled toward the title color; "Rested" follows the XP color.
    good = Readable(fade(mix({ 0.45, 0.95, 0.50 }, s.cardinalColor, 0.40), 1), bg, 4.5),
    rest = Readable(fade(mix(s.xpColor, { 1, 1, 1 }, 0.25), 1), bg, 4.5),
  }
end

-- Saved themes and choosing ------------------------------------------------------------------------------------

local function Creator()
  local c = Global("GrandCreatorKit")
  if type(c) == "table" and type(c.Themes) == "function" then return c end
end

local function CompassDB()
  local db = Global("GrandCompassHUDDB") or Global("CHUDDB") -- CHUDDB: its name before the rename
  if type(db) == "table" then return db end
end
function Kit.CompassLoaded() return CompassDB() ~= nil end

-- Grand Creator Kit's themes by name; without it, the ones saved earlier in Grand Compass HUD.
local function Library()
  local creator = Creator()
  if creator then return creator.Themes(), true end
  local db = CompassDB()
  return db and type(db.themes) == "table" and db.themes or {}, false
end

-- The names of the saved themes, sorted.
function Kit.SavedNames()
  local out = {}
  for name in pairs((Library())) do
    if type(name) == "string" then out[#out + 1] = name end
  end
  table.sort(out, function(a, b)
    if a:lower() ~= b:lower() then return a:lower() < b:lower() end
    return a < b
  end)
  return out
end

-- A saved theme by name, or nil.
function Kit.Saved(name)
  local themes, own = Library()
  if own and themes[name] then return themes[name] end
  local db = CompassDB()
  return db and type(db.themes) == "table" and Kit.FromCompass(db.themes[name]) or nil
end

function Kit.SavedId(name) return SAVED .. name end
function Kit.SavedName(id) return type(id) == "string" and id:match("^" .. SAVED .. "(.*)$") or nil end

-- Every id that can be picked: the built-in themes, then the saved ones.
function Kit.Ids()
  local out = {}
  for _, name in ipairs(Kit.BUILTIN) do out[#out + 1] = name end
  for _, name in ipairs(Kit.SavedNames()) do out[#out + 1] = SAVED .. name end
  return out
end

-- The text shown for an id: built-in names are translated, saved names are shown as typed.
function Kit.Label(id)
  if id == Kit.LIVE then return L["Current Compass Look"] end
  local saved = Kit.SavedName(id)
  if saved then return string.format(L["%s (saved)"], saved) end
  return Kit.Builtin(id) and L[id] or tostring(id)
end

local preview -- the theme being edited in Grand Creator Kit, shown in place of the picked one

function Kit.Previewing() return preview end

-- The theme for an id, or nil. store is a table in the addon's saved settings: a saved theme is copied
-- into it, so the addon keeps its look when Grand Creator Kit is switched off later.
function Kit.Theme(id, store)
  local name = Kit.SavedName(id)
  if not name then
    if store then store.themeCache = nil end
    return Kit.Builtin(id)
  end
  local theme = Kit.Saved(name)
  if not store then return theme end
  if theme then
    if not (store.themeCache and store.themeCache.id == id and Same(store.themeCache.theme, theme)) then
      store.themeCache = { id = id, theme = Copy(theme) }
    end
    return theme
  end
  local kept = store.themeCache
  return type(kept) == "table" and kept.id == id and type(kept.theme) == "table" and kept.theme or nil
end

-- What the compass shows now as a flat theme, or nil without it.
function Kit.CompassLook()
  local db = CompassDB()
  if not db then return nil end
  local bg = Color(db.bgMode == "solid" and db.bgSolid or db.bgCenter) or Color(db.bgSolid)
  local accent, text = Color(db.cardinalColor), Color(db.textColor)
  if not (bg and accent and text) then return nil end
  return { bg = bg, accent = accent, text = text, north = Color(db.northColor) or Kit.Faction().north, xp = Color(db.xpColor), marker = Color(db.markerColor),
    icon = Color(db.mk_color), edge = Color(db.edgeColor), font = type(db.fontPath) == "string" and db.fontPath ~= "" and db.fontPath or nil,
    outline = true }
end

-- The flat theme to draw with for an id: the one being previewed, else the picked one, else your faction's.
function Kit.Palette(id, store)
  if preview then return Kit.Flat(preview) end
  if id == Kit.LIVE then
    if store then store.themeCache = nil end
    return Kit.CompassLook() or Kit.Flat(Kit.Faction())
  end
  return Kit.Flat(Kit.Theme(id, store) or Kit.Faction())
end

local client -- this addon, as it introduced itself in Kit.Connect

-- Matching -------------------------------------------------------------------------------------------------------
-- One switch shared by every running Grand addon, with no leader: while it is on, a theme picked in any of them is
-- picked in all. The addons meet in one global table, GrandThemeLink = { clients = { [id] = client }, state = ... }.
-- Each keeps a copy of the state { on, at, id } in its own saved settings (themeLink). At login the newest copy wins,
-- so an addon that was switched off, or is new, joins the others.

local function Link()
  local link = Global("GrandThemeLink")
  if type(link) ~= "table" then
    link = { clients = {} }
    _G.GrandThemeLink = link
  end
  return link
end

-- Runs fn(client) for every running addon in a fixed order. One failing is reported and does not stop the rest.
local function Each(fn)
  local link, ids = Link(), {}
  for id in pairs(link.clients) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local ok, err = pcall(fn, link.clients[id])
    if not ok then
      local report = Global("geterrorhandler")
      if report then report()(err) end
    end
  end
end

-- Changes the shared state and saves it with every addon.
local function SetState(on, id)
  local link = Link()
  local old = link.state
  local now = Global("time")
  now = now and now() or 0
  link.state = { on = on, id = id, at = math.max(now, old and old.at + 1 or 0) }
  Each(function(c)
    local store = c.Store()
    if store then store.themeLink = Copy(link.state) end
  end)
end

-- A saved theme by id, from the saved themes or from any addon that keeps a copy of it; nil for a built-in one.
local function SavedTheme(id)
  local name = Kit.SavedName(id)
  local theme = name and Kit.Saved(name)
  if name and not theme then
    Each(function(c)
      local store = c.Store()
      local kept = store and store.themeCache
      if type(kept) == "table" and kept.id == id then theme = theme or kept.theme end
    end)
  end
  return theme and Copy(theme) or nil
end

-- Picks a theme in every running addon but one. A saved theme goes along, for addons that cannot read it themselves.
local function PickInAll(id, but)
  local link = Link()
  local theme = SavedTheme(id)
  link.busy = true -- the addons tell each other what is picked; this one is already known
  Each(function(c)
    if c == but then return end
    local store = c.Store()
    if theme and store then store.themeCache = { id = id, theme = Copy(theme) } end
    c.Set(id)
  end)
  link.busy = false
end

-- True while all Grand addons use the same theme.
function Kit.Linked()
  local state = Link().state
  return state ~= nil and state.on == true
end

-- An addon calls this after its player picked a theme in it.
function Kit.Picked(id)
  if Link().busy or not Kit.Linked() then return end
  SetState(true, id)
  PickInAll(id, client)
end

-- Turns matching on or off for every addon. On, they all take id, or without one this addon's theme.
function Kit.SetLinked(on, id)
  if on and not id then
    id = client and client.Get()
    if not id and client and client.id == "GrandCompassHUD" then id = Kit.LIVE end
    if not id then Each(function(c) id = id or c.Get() end) end
    id = id or Kit.DEFAULT
  end
  SetState(on and true or false, id or Link().state and Link().state.id)
  if on then PickInAll(id) end
  Each(function(c) c.Refresh() end)
end

-- Puts the shared theme back on this addon, after a reset of its settings.
function Kit.Rejoin()
  local link = Link()
  if not (client and Kit.Linked()) or link.busy then return end
  local store = client.Store()
  if store then store.themeLink = Copy(link.state) end
  link.busy = true
  client.Set(link.state.id)
  link.busy = false
end

-- The explanation for the switch, with the addons it reaches.
function Kit.LinkHelp()
  local names = {}
  Each(function(c) names[#names + 1] = c.title end)
  return L["Picking a theme in any Grand addon picks it in all of them. This switch is shared: turning it on or off here does it everywhere."]
    .. "\n\n" .. string.format(L["Running now: %s"], table.concat(names, ", "))
end

-- Once at login, when every addon is there: finds the newest saved state. Without one (the first login with this
-- version) matching starts switched on when the addons already look the same, and off when they do not, so nobody's
-- theme changes.
local function Reconcile()
  local link = Link()
  if link.ready then return end
  link.ready = true
  local newest
  Each(function(c)
    local store = c.Store()
    local s = store and store.themeLink
    if type(s) == "table" and type(s.at) == "number" and type(s.id) == "string" and (not newest or s.at > newest.at) then newest = s end
  end)
  local compass = link.clients.GrandCompassHUD
  local live = compass and (compass.Get() or Kit.LIVE) or Kit.DEFAULT -- what "match the compass" comes down to now
  if newest then
    link.state = Copy(newest)
    if link.state.id == Kit.LIVE then link.state.id = live end
  else
    local same, id = true, nil
    Each(function(c)
      local mine = c == compass and live or c.Get()
      if mine == Kit.LIVE then mine = live end
      if id and mine ~= id or not mine then same = false end
      id = id or mine
    end)
    link.state = { on = same and id ~= nil, id = id or Kit.DEFAULT, at = 0 }
  end
  SetState(link.state.on, link.state.id)
  local id = link.state.id
  link.busy = true
  Each(function(c)
    local mine = c.Get()
    if not mine then return end -- a look of its own is left alone
    if Kit.Linked() then
      if mine ~= id then
        local theme, store = SavedTheme(id), c.Store()
        if theme and store then store.themeCache = { id = id, theme = Copy(theme) } end
        c.Set(id)
      end
    elseif mine == Kit.LIVE and live ~= Kit.LIVE then
      c.Set(live)
    end
  end)
  link.busy = false
  Each(function(c) c.Refresh() end)
end

-- Grand Creator Kit ----------------------------------------------------------------------------------------------

local attached
local function Attach()
  local creator = Creator()
  if attached or not (creator and client) then return end
  attached = true
  creator.Register(client)
end

-- Tells Grand Creator Kit about this addon, when it is installed. c:
--   id, title       the addon's folder name and its name
--   Get()           the id of the theme in use, or nil when it matches none
--   Set(id)         picks a theme. The addon's own picker goes the same way and ends with Kit.Picked(id)
--   Store()         the table in its saved settings where this file may keep themeCache and themeLink, or nil
--   Refresh()       draws again: the preview, the list of themes or the matching switch has changed
function Kit.Connect(c)
  client, Kit.client = c, c
  -- Shows a theme that is being edited; nil puts the picked one back.
  function c.Preview(theme)
    preview = theme
    c.Refresh()
  end
  Link().clients[c.id] = c
  Attach()
  if not CreateFrame then return end
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("PLAYER_LOGIN")
  frame:SetScript("OnEvent", function()
    Attach()
    Reconcile()
  end)
end

-- The explanation shown on a button that opens the theme maker.
function Kit.CreateHelp()
  return Creator() and L["Opens Grand Creator Kit, where you make, edit and share themes for all Grand addons."]
    or L["Themes are made in a separate addon, Grand Creator Kit. Install it to make, edit and share your own."]
end

-- Opens the theme maker on the theme with this id. Without it, says in chat where themes are made.
function Kit.OpenCreator(id)
  local creator = Creator()
  if creator then creator.Open(id) return true end
  local chat = Global("DEFAULT_CHAT_FRAME")
  if chat then chat:AddMessage("|cffd9bf4dGrand Creator Kit:|r " .. Kit.CreateHelp()) end
  return false
end
