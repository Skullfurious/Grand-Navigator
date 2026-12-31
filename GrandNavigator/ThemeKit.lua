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
--   scanlines*                            false: turn off horizontal scanlines (default true)
--   scanlineAlpha*                        scanline opacity, 0 to 1 (default 0.28)
--   scanlineSpacing*                      pixels between scanlines, 2 to 16 (default 4)
--   scanlineScroll*                       false: stop horizontal scanlines from scrolling (default true)
--   scanlineSpeed*                        downward scanline scroll speed in px/s, 0.5 to 20 (default 2)
--   scanlineColor*                        { r, g, b } scanline tint (nil: auto dark/light from bg)
--   cornerOrnaments*                      false: hide corner bracket ornaments (default true)
--   fontName*, fontPath*                  the font
--   compass*                              Grand Compass HUD settings that differ from what the colors give
--   radar*                                Grand Radar overrides (colors, plus optional scanlines = false)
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

-- Returns v when it is a readable finite number, otherwise nil.
local function SafeNum(v)
  local isSecret = Global("issecretvalue")
  if type(isSecret) == "function" then
    local ok, secret = pcall(isSecret, v)
    if ok and secret then return nil end
  end
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then return v end
  return nil
end

-- { r, g, b } from a saved color, or nil when it is not one.
local function Color(c)
  if type(c) == "table" and SafeNum(c[1]) and SafeNum(c[2]) and SafeNum(c[3]) then
    return { c[1], c[2], c[3] }
  end
end

local function Clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi end
  return v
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

-- Default visual parameters for shared scanlines and corner bracket ornaments.
Kit.SCANLINE_MIN_SPEED = 0.5
Kit.SCANLINE_MAX_SPEED = 20
Kit.SCANLINE_DEFAULTS = {
  enabled = true,
  alpha = 0.28,
  spacing = 4,
  scroll = true,
  speed = 2,
  color = { 0, 0, 0 },
  lightColor = { 0.3, 0.3, 0.3 },
}
Kit.CORNER_DEFAULTS = {
  enabled = true,
  alpha = 0.85,
  size = 10,
  thickness = 1.5,
  inset = 4,
}

-- Readable text: colors are pushed toward white or black until they stand out from the background enough.
local function Chan(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
function Kit.Luminance(c) return 0.2126 * Chan(c[1]) + 0.7152 * Chan(c[2]) + 0.0722 * Chan(c[3]) end

-- Default scanline tint for a background color: pure black on dark backgrounds, softer grey on light ones.
function Kit.ScanlineDefaultColor(bg)
  local base = Color(bg)
  local src = (base and Kit.Luminance(base) > 0.4) and Kit.SCANLINE_DEFAULTS.lightColor or Kit.SCANLINE_DEFAULTS.color
  return { src[1], src[2], src[3] }
end

-- What an addon needs to draw a theme: bg, accent, text, north, marker, icon, edge (nil: the accent), font
-- (nil: the game's), alpha (nil: the addon's own), outline (false: flat text), scanlines, scanlineAlpha,
-- scanlineSpacing, scanlineScroll, scanlineSpeed, scanlineColor, cornerOrnaments, radarScanlines and radar.
function Kit.Flat(t)
  local alpha = SafeNum(t.scanlineAlpha)
  local spacing = SafeNum(t.scanlineSpacing)
  local speed = SafeNum(t.scanlineSpeed)
  local radarOn = not (type(t.radar) == "table" and t.radar.scanlines == false)
  return {
    bg = t.bg, accent = t.accent, text = t.text, north = t.north, xp = t.xp, marker = t.marker, icon = t.icon, edge = t.edge,
    font = type(t.fontPath) == "string" and t.fontPath ~= "" and t.fontPath or nil, alpha = t.alpha, outline = not t.flat,
    scanlines = t.scanlines ~= false,
    scanlineAlpha = alpha and Clamp(alpha, 0, 1) or Kit.SCANLINE_DEFAULTS.alpha,
    scanlineSpacing = spacing and math.floor(Clamp(spacing, 2, 16) + 0.5) or Kit.SCANLINE_DEFAULTS.spacing,
    scanlineScroll = t.scanlineScroll ~= false,
    scanlineSpeed = speed and Clamp(speed, Kit.SCANLINE_MIN_SPEED, Kit.SCANLINE_MAX_SPEED) or Kit.SCANLINE_DEFAULTS.speed,
    scanlineColor = Color(t.scanlineColor) or Kit.ScanlineDefaultColor(t.bg),
    cornerOrnaments = t.cornerOrnaments ~= false,
    radarScanlines = radarOn,
    radar = t.radar,
  }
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

-- Shared scanlines and corner ornaments -----------------------------------------------------------------------
-- Procedural solid-color textures reused on each frame so every addon gets consistent scanlines and corner
-- brackets with zero media-file dependencies and zero allocations on theme switch, frame resize, or scroll tick.

local MAX_SCANLINES_DEFAULT = 240
local scanState = setmetatable({}, { __mode = "k" })
local cornerState = setmetatable({}, { __mode = "k" })

-- The one shared cross-addon link table (created lazily, zero new globals).
local function Link()
  local link = Global("GrandThemeLink")
  if type(link) ~= "table" then
    link = { clients = {} }
    _G.GrandThemeLink = link
  end
  return link
end

-- Shows or hides a texture safely even on minimal frame stubs lacking SetShown.
local function SetTexShown(tex, on)
  if type(tex.SetShown) == "function" then tex:SetShown(on and true or false)
  elseif on then if type(tex.Show) == "function" then tex:Show() end
  else if type(tex.Hide) == "function" then tex:Hide() end end
end

-- Size of one physical screen pixel in frame's local UI units (falls back to 1 / effectiveScale).
local function PixelUnit(frame)
  local fs = 1
  if type(frame) == "table" and type(frame.GetEffectiveScale) == "function" then
    local ok, s = pcall(frame.GetEffectiveScale, frame)
    if ok and type(s) == "number" and s > 0 and s == s and s < math.huge then fs = s end
  end
  local phys = Global("GetPhysicalScreenSize")
  local uiParent = Global("UIParent")
  if type(phys) == "function" and type(uiParent) == "table"
    and type(uiParent.GetHeight) == "function" and type(uiParent.GetEffectiveScale) == "function" then
    local okP, _, physH = pcall(phys)
    local okH, ph = pcall(uiParent.GetHeight, uiParent)
    local okU, us = pcall(uiParent.GetEffectiveScale, uiParent)
    if okP and okH and okU and type(physH) == "number" and physH > 0
      and type(ph) == "number" and ph > 0 and type(us) == "number" and us > 0 then
      local u = (ph / physH) * (us / fs)
      if u > 0 and u == u and u < math.huge then return u end
    end
  end
  return 1 / fs
end

-- Rounds UI-unit value v to the nearest physical screen pixel multiple (u = UI units per physical pixel).
local function SnapPx(v, u)
  if not u or u <= 0 then return v end
  return math.floor(v / u + 0.5) * u
end

-- Enables WoW pixel-grid snapping on a texture when the client provides those methods.
local function EnablePixelSnap(tex)
  if type(tex.SetSnapToPixelGrid) == "function" then pcall(tex.SetSnapToPixelGrid, tex, true) end
  if type(tex.SetTexelSnappingBias) == "function" then pcall(tex.SetTexelSnappingBias, tex, 0) end
end

-- Shared scanline drift registry inside GrandThemeLink (one unnamed OnUpdate frame across all Grand addons).
local function DriftStore()
  local link = Link()
  local d = link.scanDrift
  if type(d) ~= "table" then
    d = { list = {}, idx = {}, frame = nil, running = false, clock = 0 }
    link.scanDrift = d
  else
    if type(d.list) ~= "table" then d.list = {} end
    if type(d.idx) ~= "table" then d.idx = {} end
    if type(d.clock) ~= "number" then d.clock = 0 end
  end
  return d
end

-- Shifts pooled scanlines on frame by physical-pixel-snapped st.phase within [insetY, height - insetY] (zero allocations).
local function PositionScanlines(frame, st)
  local lines = st.lines
  local count = st.count
  local ix, iy = st.insetX, st.insetY
  local u = st.pxUnit or 1
  local baseY = st.baseY or iy
  local sp, maxOff = st.effSpacing, st.maxOffset
  local phasePx = math.floor((st.phase or 0) / u + 1e-6) * u
  st.lastSnappedPhase = phasePx
  local shown = 0
  for i = 1, count do
    local tex = lines[i]
    if tex then
      local off = SnapPx(baseY + (i - 1) * sp + phasePx, u)
      if off >= iy - 1e-6 and off <= maxOff + 1e-6 then
        local y = -off
        if type(tex.SetPoint) == "function" then
          tex:SetPoint("TOPLEFT", frame, "TOPLEFT", ix, y)
          tex:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -ix, y)
        end
        SetTexShown(tex, true)
        shown = shown + 1
      else
        SetTexShown(tex, false)
      end
    end
  end
  st.shown = shown
end

local LayoutScanlines -- forward declaration for scale-change re-snap inside DriftOnUpdate

-- Per-frame downward drift tick for all active visible scrolling scanline frames (zero allocations).
local function DriftOnUpdate(_, dt)
  local d = Link().scanDrift
  if not d then return end
  local list = d.list
  local n = #list
  if n == 0 then
    if d.frame and d.running then
      d.frame:SetScript("OnUpdate", nil)
      d.frame:Hide()
      d.running = false
    end
    return
  end
  local step = SafeNum(dt)
  if not step or step <= 0 then return end
  if step > 0.1 then step = 0.1 end
  d.clock = (d.clock or 0) + step
  for i = 1, n do
    local st = list[i]
    local f = st.frame
    if f and st.enabled and st.scroll and st.alpha > 0 and st.count > 0 then
      local vis = true
      if type(f.IsVisible) == "function" then
        local ok, v = pcall(f.IsVisible, f)
        if ok then vis = v and true or false end
      end
      if vis then
        st.pxCheckAcc = (st.pxCheckAcc or 0) + step
        if st.pxCheckAcc >= 2.0 then
          st.pxCheckAcc = 0
          local newU = PixelUnit(f)
          if math.abs(newU - (st.pxUnit or 1)) > 1e-4 then
            LayoutScanlines(f, st, st.lastH)
          end
        end
        local sp = st.effSpacing
        st.phase = (st.phase + step * st.speed) % sp
        local u = st.pxUnit or 1
        local snapped = math.floor(st.phase / u + 1e-6) * u
        if snapped ~= st.lastSnappedPhase then
          PositionScanlines(f, st)
        end
      end
    end
  end
end

-- Adds frame's scanline state to the shared drift driver and starts it if paused.
local function DriftRegister(frame, st)
  local d = DriftStore()
  if not d.idx[frame] then
    local n = #d.list + 1
    d.list[n] = st
    d.idx[frame] = n
  end
  local f = d.frame
  if not f then
    local cf = Global("CreateFrame")
    if type(cf) == "function" then
      local ok, created = pcall(cf, "Frame")
      if ok and type(created) == "table" then
        f = created
        d.frame = f
      end
    end
  end
  if f and not d.running then
    f:SetScript("OnUpdate", DriftOnUpdate)
    f:Show()
    d.running = true
  end
end

-- Removes frame from the shared drift driver and pauses the driver when zero active frames remain.
local function DriftUnregister(frame)
  local link = Link()
  local d = link.scanDrift
  if type(d) ~= "table" or type(d.idx) ~= "table" then return end
  local i = d.idx[frame]
  if i then
    local list = d.list
    local n = #list
    local last = list[n]
    list[i] = last
    list[n] = nil
    if last and last.frame ~= frame then d.idx[last.frame] = i end
    d.idx[frame] = nil
  end
  if #d.list == 0 and d.frame and d.running then
    d.frame:SetScript("OnUpdate", nil)
    d.frame:Hide()
    d.running = false
  end
end

-- Propagates theme scanlineScroll/scanlineSpeed updates to this addon's scanline frames without needing a full repaint.
local function SyncScanDrift(p)
  if type(p) ~= "table" then return end
  local scroll = p.scanlineScroll ~= false
  local speed = Clamp(SafeNum(p.scanlineSpeed) or Kit.SCANLINE_DEFAULTS.speed, Kit.SCANLINE_MIN_SPEED, Kit.SCANLINE_MAX_SPEED)
  for frame, st in pairs(scanState) do
    local wantScroll = st.fixedScroll ~= nil and st.fixedScroll or scroll
    local wantSpeed = st.fixedSpeed ~= nil and st.fixedSpeed or speed
    if st.scroll ~= wantScroll or st.speed ~= wantSpeed then
      st.scroll = wantScroll
      st.speed = wantSpeed
      if not wantScroll then
        st.phase = 0
        st.lastSnappedPhase = nil
        DriftUnregister(frame)
        if st.enabled and st.alpha > 0 and st.count > 0 then
          PositionScanlines(frame, st)
        end
      elseif st.enabled and st.alpha > 0 and st.count > 0 then
        DriftRegister(frame, st)
      end
    end
  end
end

-- Positions and paints pooled horizontal scanline textures on frame for height h (zero allocations on reuse).
LayoutScanlines = function(frame, st, h)
  st.lastH = h
  local lines = st.lines
  local u = PixelUnit(frame)
  st.pxUnit = u
  st.pxCheckAcc = 0
  local th = math.max(u, SnapPx(st.thickness, u))
  st.effThickness = th
  local baseY = math.ceil(st.insetY / u - 1e-6) * u
  st.baseY = baseY
  local maxOffset = h - st.insetY - th
  local avail = h - st.insetY * 2
  if not st.enabled or st.alpha <= 0 or avail < th or baseY > maxOffset + 1e-6 then
    for i = 1, #lines do SetTexShown(lines[i], false) end
    st.count = 0
    st.shown = 0
    st.phase = 0
    st.lastSnappedPhase = nil
    DriftUnregister(frame)
    return
  end
  local sp = math.max(th + u, SnapPx(st.spacing, u))
  local maxN = st.maxLines
  local count = math.floor(avail / sp)
  if count < 1 then count = 1 end
  if count > maxN then
    sp = math.ceil((avail / maxN) / u) * u
    count = math.min(maxN, math.max(1, math.floor(avail / sp)))
  end
  local r, g, b, a = st.r, st.g, st.b, st.alpha
  for i = 1, count do
    local tex = lines[i]
    if not tex then
      local ok, created = pcall(frame.CreateTexture, frame, nil, st.layer, nil, st.sublevel)
      if not (ok and type(created) == "table") then break end
      tex = created
      lines[i] = tex
    end
    EnablePixelSnap(tex)
    if type(tex.ClearAllPoints) == "function" then tex:ClearAllPoints() end
    if type(tex.SetHeight) == "function" then tex:SetHeight(th) end
    if type(tex.SetColorTexture) == "function" then tex:SetColorTexture(r, g, b, a) end
  end
  for i = count + 1, #lines do SetTexShown(lines[i], false) end
  st.count = math.min(count, #lines)
  st.effSpacing = sp
  st.maxOffset = maxOffset
  if st.scroll then
    if st.phase == nil then
      local d = Link().scanDrift
      st.phase = (((d and d.clock) or 0) * st.speed) % sp
    else
      st.phase = st.phase % sp
    end
  else
    st.phase = 0
  end
  st.lastSnappedPhase = nil
  PositionScanlines(frame, st)
  if type(st.onLayout) == "function" then pcall(st.onLayout, frame, st) end
  if st.scroll and st.count > 0 then
    DriftRegister(frame, st)
  else
    DriftUnregister(frame)
  end
end

-- Draws or updates horizontal scanlines on frame from a flat palette (see Kit.Palette / Kit.Flat).
-- opts (optional): enabled, alpha, alphaScale, spacing, scroll, speed, color, thickness, inset, insetX, insetY,
-- height, layer, sublevel, maxLines, autoResize (default true), onLayout. Reuses child textures across switches and resizes.
function Kit.ApplyScanlines(frame, palette, opts)
  if type(frame) ~= "table" or type(frame.CreateTexture) ~= "function" then return nil end
  local p = type(palette) == "table" and palette or nil
  local o = type(opts) == "table" and opts or nil

  local st = scanState[frame]
  if not st then
    st = { frame = frame, lines = {}, lastH = -1, count = 0, shown = 0, phase = nil, effSpacing = 4, maxOffset = 0, pxUnit = 1, hooked = false }
    scanState[frame] = st
  end

  local enabled
  if o and type(o.enabled) == "boolean" then
    enabled = o.enabled
  elseif p and type(p.scanlines) == "boolean" then
    enabled = p.scanlines
  else
    enabled = Kit.SCANLINE_DEFAULTS.enabled
  end

  local baseAlpha = (o and SafeNum(o.alpha)) or (p and SafeNum(p.scanlineAlpha)) or Kit.SCANLINE_DEFAULTS.alpha
  local scale = (o and SafeNum(o.alphaScale)) or 1
  local alpha = Clamp(baseAlpha * math.max(0, scale), 0, 1)

  local spacing = (o and SafeNum(o.spacing)) or (p and SafeNum(p.scanlineSpacing)) or Kit.SCANLINE_DEFAULTS.spacing
  spacing = Clamp(spacing, 2, 16)

  local scroll
  if o and type(o.scroll) == "boolean" then
    scroll = o.scroll
    st.fixedScroll = scroll
  else
    st.fixedScroll = nil
    if p and type(p.scanlineScroll) == "boolean" then
      scroll = p.scanlineScroll
    else
      scroll = Kit.SCANLINE_DEFAULTS.scroll
    end
  end

  local optSpeed = o and SafeNum(o.speed) or nil
  local speed
  if optSpeed then
    speed = Clamp(optSpeed, Kit.SCANLINE_MIN_SPEED, Kit.SCANLINE_MAX_SPEED)
    st.fixedSpeed = speed
  else
    st.fixedSpeed = nil
    speed = Clamp((p and SafeNum(p.scanlineSpeed)) or Kit.SCANLINE_DEFAULTS.speed, Kit.SCANLINE_MIN_SPEED, Kit.SCANLINE_MAX_SPEED)
  end

  local col = (o and Color(o.color)) or (p and Color(p.scanlineColor)) or Kit.ScanlineDefaultColor(p and p.bg)
  local inset = (o and SafeNum(o.inset)) or 1
  st.frame = frame
  st.enabled = enabled
  st.r, st.g, st.b, st.alpha = col[1], col[2], col[3], alpha
  st.spacing = spacing
  st.scroll = scroll
  st.speed = speed
  st.thickness = math.max(0.5, (o and SafeNum(o.thickness)) or 1)
  st.insetX = math.max(0, (o and SafeNum(o.insetX)) or inset)
  st.insetY = math.max(0, (o and SafeNum(o.insetY)) or inset)
  st.layer = (o and type(o.layer) == "string" and o.layer) or st.layer or "BACKGROUND"
  st.sublevel = (o and SafeNum(o.sublevel)) or st.sublevel or 1
  st.maxLines = math.max(1, math.floor((o and SafeNum(o.maxLines)) or MAX_SCANLINES_DEFAULT))
  if o and type(o.onLayout) == "function" then st.onLayout = o.onLayout end

  local h = o and SafeNum(o.height)
  if not h and type(frame.GetHeight) == "function" then
    local ok, fh = pcall(frame.GetHeight, frame)
    h = ok and SafeNum(fh) or 0
  end
  LayoutScanlines(frame, st, h or 0)

  if not st.hooked and (not o or o.autoResize ~= false) and type(frame.HookScript) == "function" then
    st.hooked = true
    pcall(frame.HookScript, frame, "OnSizeChanged", function(self)
      local s = scanState[self]
      if not s then return end
      local ok, fh = pcall(self.GetHeight, self)
      local nh = ok and SafeNum(fh) or 0
      if math.abs(nh - s.lastH) >= 1 then LayoutScanlines(self, s, nh) end
    end)
  end
  return st
end

local CORNER_POINTS = {
  { "TOPLEFT", 1, -1 },
  { "TOPRIGHT", -1, -1 },
  { "BOTTOMLEFT", 1, 1 },
  { "BOTTOMRIGHT", -1, 1 },
}

-- Draws or updates L-shaped corner bracket ornaments on frame from a flat palette (see Kit.Palette / Kit.Flat).
-- opts (optional): enabled, color, alpha (default 0.85), size (default 10), thickness (default 1.5),
-- inset (default 4), layer (default "OVERLAY"), sublevel (default 2). Reuses its 8 child textures cleanly.
function Kit.ApplyCornerOrnaments(frame, palette, opts)
  if type(frame) ~= "table" or type(frame.CreateTexture) ~= "function" then return nil end
  local p = type(palette) == "table" and palette or nil
  local o = type(opts) == "table" and opts or nil

  local st = cornerState[frame]
  if not st then
    st = { textures = {}, shown = false }
    cornerState[frame] = st
  end

  local enabled
  if o and type(o.enabled) == "boolean" then
    enabled = o.enabled
  elseif p and type(p.cornerOrnaments) == "boolean" then
    enabled = p.cornerOrnaments
  else
    enabled = Kit.CORNER_DEFAULTS.enabled
  end

  local col = (o and Color(o.color)) or (p and (Color(p.accent) or Color(p.edge))) or { 1.00, 0.82, 0.00 }
  local alpha = Clamp((o and SafeNum(o.alpha)) or Kit.CORNER_DEFAULTS.alpha, 0, 1)
  local size = math.max(2, (o and SafeNum(o.size)) or Kit.CORNER_DEFAULTS.size)
  local thickness = math.max(0.5, (o and SafeNum(o.thickness)) or Kit.CORNER_DEFAULTS.thickness)
  local inset = math.max(0, (o and SafeNum(o.inset)) or Kit.CORNER_DEFAULTS.inset)
  local layer = (o and type(o.layer) == "string" and o.layer) or "OVERLAY"
  local sublevel = (o and SafeNum(o.sublevel)) or 2

  local textures = st.textures
  local idx = 0
  for _, spec in ipairs(CORNER_POINTS) do
    local point, sx, sy = spec[1], spec[2] * inset, spec[3] * inset
    for arm = 1, 2 do
      idx = idx + 1
      local tex = textures[idx]
      if not tex then
        local ok, created = pcall(frame.CreateTexture, frame, nil, layer, nil, sublevel)
        if not (ok and type(created) == "table") then return st end
        tex = created
        textures[idx] = tex
      end
      if type(tex.ClearAllPoints) == "function" then tex:ClearAllPoints() end
      if type(tex.SetPoint) == "function" then tex:SetPoint(point, frame, point, sx, sy) end
      if type(tex.SetSize) == "function" then
        if arm == 1 then tex:SetSize(size, thickness) else tex:SetSize(thickness, size) end
      end
      if type(tex.SetColorTexture) == "function" then tex:SetColorTexture(col[1], col[2], col[3], alpha) end
      if type(tex.SetAlpha) == "function" then tex:SetAlpha(1) end
      SetTexShown(tex, enabled)
    end
  end
  st.shown = enabled
  return st
end

-- Sets the animation alpha multiplier (0..1) on a frame's corner ornaments without allocating.
function Kit.SetCornerOrnamentsAlpha(frame, mult)
  if type(frame) ~= "table" then return end
  local st = cornerState[frame]
  local a = SafeNum(mult)
  if not (st and st.shown and a) then return end
  a = Clamp(a, 0, 1)
  local textures = st.textures
  for i = 1, #textures do
    if type(textures[i].SetAlpha) == "function" then textures[i]:SetAlpha(a) end
  end
end

-- Returns the scanline or corner-ornament state table for a frame (nil until applied), or the shared drift driver frame.
function Kit.ScanlinesState(frame) return type(frame) == "table" and scanState[frame] or nil end
function Kit.CornerOrnamentsState(frame) return type(frame) == "table" and cornerState[frame] or nil end
function Kit.ScanlineDriftFrame() local d = Link().scanDrift return d and d.frame or nil end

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
  return {
    bg = bg, accent = accent, text = text, north = Color(db.northColor) or Kit.Faction().north, xp = Color(db.xpColor), marker = Color(db.markerColor),
    icon = Color(db.mk_color), edge = Color(db.edgeColor), font = type(db.fontPath) == "string" and db.fontPath ~= "" and db.fontPath or nil,
    outline = true,
    scanlines = db.scanlines ~= false,
    scanlineAlpha = Kit.SCANLINE_DEFAULTS.alpha,
    scanlineSpacing = Kit.SCANLINE_DEFAULTS.spacing,
    scanlineScroll = Kit.SCANLINE_DEFAULTS.scroll,
    scanlineSpeed = Kit.SCANLINE_DEFAULTS.speed,
    scanlineColor = Kit.ScanlineDefaultColor(bg),
    cornerOrnaments = Kit.CORNER_DEFAULTS.enabled,
    radarScanlines = true,
  }
end

-- The flat theme to draw with for an id: the one being previewed, else the picked one, else your faction's.
function Kit.Palette(id, store)
  local p
  if preview then
    p = Kit.Flat(preview)
  elseif id == Kit.LIVE then
    if store then store.themeCache = nil end
    p = Kit.CompassLook() or Kit.Flat(Kit.Faction())
  else
    p = Kit.Flat(Kit.Theme(id, store) or Kit.Faction())
  end
  if store ~= nil or preview ~= nil then SyncScanDrift(p) end
  return p
end

local client -- this addon, as it introduced itself in Kit.Connect
local HubPaint -- repaints the shared minimap hub button and tray when the theme changes

-- Matching -------------------------------------------------------------------------------------------------------
-- One switch shared by every running Grand addon, with no leader: while it is on, a theme picked in any of them is
-- picked in all. The addons meet in one global table, GrandThemeLink = { clients = { [id] = client }, state = ... }.
-- Each keeps a copy of the state { on, at, id } in its own saved settings (themeLink). At login the newest copy wins,
-- so an addon that was switched off, or is new, joins the others.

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
  if HubPaint then HubPaint() end
  if Link().busy or not Kit.Linked() then return end
  SetState(true, id)
  PickInAll(id, client)
  if HubPaint then HubPaint() end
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
  if HubPaint then HubPaint() end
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
  if HubPaint then HubPaint() end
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
  if HubPaint then HubPaint() end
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
    Link().preview = theme
    local p = theme and Kit.Flat(theme) or Kit.Palette(c.Get(), c.Store())
    SyncScanDrift(p)
    c.Refresh()
    if HubPaint then HubPaint() end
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

-- Grand Minimap Hub ----------------------------------------------------------------------------------------------
-- One shared minimap button and flyout settings tray for every installed Grand addon, kept inside GrandThemeLink
-- (no new globals). Visibility and rim angle sync across all registered addons via timestamped store.grandHub.

local DEFAULT_HUB_ANGLE = 175 -- left side of the minimap rim, clear of Blizzard buttons and 215-deg addon buttons
local HUB_LEAVE_DELAY = 0.25  -- seconds before a hovered tray closes after the cursor leaves
local HUB_ROW_H = 24
local HUB_MIN_W = 190
local HUB_MAX_W = 280
local hubLocaleHooked = false

-- Shared minimap hub table inside GrandThemeLink.
local function Hub()
  local link = Link()
  if type(link.hub) ~= "table" then
    link.hub = { addons = {}, rows = {}, leaveDelay = 0 }
  end
  return link.hub
end

-- The locale host currently driving hub labels and fonts.
local function HubHost()
  local hub = Hub()
  return hub.activeHost or host
end

-- Translates key through the active locale host.
local function HubL(key)
  local h = HubHost()
  if h and h.L then return h.L[key] end
  return L and L[key] or key
end

-- Applies a font through the active locale host's LocaleFont with a safe fallback.
local function HubSetFont(fs, path, size, flags)
  if not (fs and fs.SetFont) then return end
  local h = HubHost()
  local fallback = Global("STANDARD_TEXT_FONT") or "Fonts\\FRIZQT__.TTF"
  local usePath = path or fallback
  if h and type(h.LocaleFont) == "function" then
    local ok, mapped = pcall(h.LocaleFont, usePath)
    if ok and type(mapped) == "string" and mapped ~= "" then usePath = mapped end
  end
  local ok, set = pcall(fs.SetFont, fs, usePath, size, flags or "")
  if not (ok and set ~= false) then pcall(fs.SetFont, fs, fallback, size, flags or "") end
end

-- Display title of a registered hub entry.
local function HubTitle(e)
  if type(e.display) == "function" then
    local ok, s = pcall(e.display)
    if ok and type(s) == "string" and s ~= "" then return s end
  end
  return tostring(e.display or e.id)
end

-- Registered hub entries in consistent tray order.
local function HubSorted()
  local hub, list = Hub(), {}
  for _, e in pairs(hub.addons) do list[#list + 1] = e end
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    local ta, tb = HubTitle(a):lower(), HubTitle(b):lower()
    if ta ~= tb then return ta < tb end
    return tostring(a.id) < tostring(b.id)
  end)
  return list
end
Kit.HubAddons = HubSorted

-- Active flat theme palette used to paint the hub button and tray.
local function HubPalette()
  local link = Link()
  if type(link.preview) == "table" then return Kit.Flat(link.preview) end
  if preview then return Kit.Flat(preview) end
  local state = link.state
  if state and state.on and type(state.id) == "string" then
    if state.id == Kit.LIVE then return Kit.CompassLook() or Kit.Flat(Kit.Faction()) end
    local saved = SavedTheme(state.id)
    if saved then return Kit.Flat(saved) end
    local builtin = Kit.Builtin(state.id)
    if builtin then return Kit.Flat(builtin) end
  end
  local ids = {}
  for id in pairs(link.clients) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local c = link.clients[id]
    local ok, cur = pcall(c.Get)
    if ok and type(cur) == "string" then
      local okS, st = pcall(c.Store)
      return Kit.Palette(cur, okS and st or nil)
    end
  end
  return Kit.CompassLook() or Kit.Flat(Kit.Faction())
end

-- Saves hub visibility and rim angle into every registered addon's settings.
local function HubSaveState(show, angle)
  local hub = Hub()
  local old = hub.state
  local nowFn = Global("time")
  local now = nowFn and nowFn() or 0
  local deg = SafeNum(angle) or (old and SafeNum(old.angle)) or DEFAULT_HUB_ANGLE
  deg = math.floor(deg + 0.5) % 360
  hub.state = {
    show = show and true or false,
    angle = deg,
    at = math.max(now, old and old.at + 1 or 0),
  }
  for _, e in ipairs(HubSorted()) do
    if type(e.store) == "function" then
      local ok, store = pcall(e.store)
      if ok and type(store) == "table" then store.grandHub = Copy(hub.state) end
    end
  end
end

-- Notifies every registered addon so open settings panels refresh their checkbox.
local function HubNotifyRefresh()
  for _, e in ipairs(HubSorted()) do
    if type(e.refresh) == "function" then
      local ok, err = pcall(e.refresh)
      if not ok then
        local report = Global("geterrorhandler")
        if report then report()(err) end
      end
    end
  end
end

-- Places the minimap hub button on the minimap rim (round or square).
local function HubPlace(angle)
  local hub = Hub()
  local btn, minimap = hub.btn, Global("Minimap")
  if not (btn and minimap) then return end
  local deg = SafeNum(angle) or (hub.state and SafeNum(hub.state.angle)) or DEFAULT_HUB_ANGLE
  local r = math.rad(deg)
  local c, s = math.cos(r), math.sin(r)
  local okW, mw = pcall(minimap.GetWidth, minimap)
  local okH, mh = pcall(minimap.GetHeight, minimap)
  local w = (okW and SafeNum(mw) or 140) * 0.5 + 5
  local h = (okH and SafeNum(mh) or 140) * 0.5 + 5
  local shapeFn = Global("GetMinimapShape")
  local okS, shape = false, nil
  if type(shapeFn) == "function" then okS, shape = pcall(shapeFn) end
  local x, y
  if okS and shape == "SQUARE" then
    x = math.max(-w, math.min(w, c * w * 1.4142))
    y = math.max(-h, math.min(h, s * h * 1.4142))
  else
    x, y = c * w, s * h
  end
  btn:ClearAllPoints()
  btn:SetPoint("CENTER", minimap, "CENTER", x, y)
end

-- Anchors the flyout tray beside the minimap button without clipping off screen.
local function HubPositionTray()
  local hub = Hub()
  local btn, tray, ui = hub.btn, hub.tray, Global("UIParent")
  if not (btn and tray) then return end
  local okC, bx, by = pcall(btn.GetCenter, btn)
  bx, by = okC and SafeNum(bx), okC and SafeNum(by)
  local okW, uw = false, nil
  local okH, uh = false, nil
  if ui and ui.GetWidth then okW, uw = pcall(ui.GetWidth, ui) end
  if ui and ui.GetHeight then okH, uh = pcall(ui.GetHeight, ui) end
  uw = okW and SafeNum(uw) or 1600
  uh = okH and SafeNum(uh) or 900
  local rightHalf = not bx or bx >= uw * 0.5
  local bottomHalf = by and by < uh * 0.5
  local pTray = (bottomHalf and "BOTTOM" or "TOP") .. (rightHalf and "RIGHT" or "LEFT")
  local pBtn = (bottomHalf and "BOTTOM" or "TOP") .. (rightHalf and "LEFT" or "RIGHT")
  tray:ClearAllPoints()
  tray:SetPoint(pTray, btn, pBtn, rightHalf and -4 or 4, 0)
end

-- True while the pointer is over the hub button or flyout tray.
local function HubMouseOver()
  local hub = Hub()
  if hub.hoverBtn or hub.hoverTray then return true end
  if hub.btn and hub.btn.IsMouseOver then
    local ok, over = pcall(hub.btn.IsMouseOver, hub.btn)
    if ok and over then return true end
  end
  if hub.tray and hub.tray.IsMouseOver then
    local ok, over = pcall(hub.tray.IsMouseOver, hub.tray)
    if ok and over then return true end
  end
  return false
end

-- Closes and unpins the flyout tray, stopping its hover watcher.
local function HubCloseTray()
  local hub = Hub()
  hub.pinned = false
  hub.hoverTray = false
  hub.leaveDelay = 0
  local tray = hub.tray
  if not tray then return end
  tray:SetScript("OnUpdate", nil)
  if tray.UnregisterEvent then pcall(tray.UnregisterEvent, tray, "GLOBAL_MOUSE_DOWN") end
  tray:Hide()
end

-- Per-frame hover watcher while the tray is open unpinned (no allocations).
local function HubWatchUpdate(_, dt)
  local hub = Hub()
  if hub.pinned then
    hub.leaveDelay = 0
    return
  end
  if HubMouseOver() then
    hub.leaveDelay = 0
    return
  end
  hub.leaveDelay = (hub.leaveDelay or 0) + (SafeNum(dt) or 0)
  if hub.leaveDelay >= HUB_LEAVE_DELAY then HubCloseTray() end
end

-- Per-frame rim drag updater for the minimap button (no allocations).
local function HubDragUpdate()
  local hub = Hub()
  local getC, minimap = Global("GetCursorPosition"), Global("Minimap")
  if not (type(getC) == "function" and minimap and minimap.GetCenter) then return end
  local okC, cx, cy = pcall(getC)
  local okM, mx, my = pcall(minimap.GetCenter, minimap)
  local okS, scale = pcall(minimap.GetEffectiveScale, minimap)
  cx, cy = okC and SafeNum(cx), okC and SafeNum(cy)
  mx, my = okM and SafeNum(mx), okM and SafeNum(my)
  scale = okS and SafeNum(scale) or 1
  if not (cx and cy and mx and my and scale > 0) then return end
  local dx, dy = cx / scale - mx, cy / scale - my
  local atan2 = math.atan2 or function(y, x) return math.atan(y / x) + ((x < 0) and (y >= 0 and math.pi or -math.pi) or 0) end
  local deg = math.floor(math.deg(atan2(dy, dx)) + 0.5) % 360
  hub.dragAngle = deg
  HubPlace(deg)
end

-- Applies the active theme palette and locale fonts/text to the hub button and tray.
HubPaint = function()
  local hub = Hub()
  local btn, tray = hub.btn, hub.tray
  if not (btn or tray) then return end
  local p = HubPalette()
  local bg = p.bg or { 0.08, 0.08, 0.10 }
  local accent = p.accent or { 1.00, 0.82, 0.00 }
  local edge = p.edge or accent
  local textCol = Kit.Readable(p.text or { 0.95, 0.95, 0.95 }, bg, 4.5)
  local titleCol = Kit.Readable(accent, bg, 4.5)
  local mutedCol = Kit.Readable(mix(textCol, bg, 0.35), bg, 3.0)
  local ringCol = mix(accent, { 1, 1, 1 }, 0.35)
  local flags = p.outline == false and "" or "OUTLINE"
  hub.colors = { bg = bg, accent = accent, edge = edge, text = textCol, title = titleCol, muted = mutedCol }
  if btn then
    btn.disk:SetColorTexture(bg[1], bg[2], bg[3], 0.94)
    btn.ring:SetVertexColor(ringCol[1], ringCol[2], ringCol[3], 1)
    btn.emblem:SetTextColor(titleCol[1], titleCol[2], titleCol[3], 1)
    HubSetFont(btn.emblem, p.font, 14, flags)
  end
  if tray then
    tray.border:SetColorTexture(edge[1], edge[2], edge[3], 0.9)
    tray.bg:SetColorTexture(bg[1], bg[2], bg[3], math.max(0.92, p.alpha or 0.95))
    tray.header:SetText(HubL(LocKey("Grand Addons")))
    tray.header:SetTextColor(titleCol[1], titleCol[2], titleCol[3], 1)
    HubSetFont(tray.header, p.font, 12, flags)
    tray.rule:SetColorTexture(edge[1], edge[2], edge[3], 0.35)
    tray.hint:SetText(HubL(LocKey("Drag to move | Right-click to hide")))
    tray.hint:SetTextColor(mutedCol[1], mutedCol[2], mutedCol[3], 1)
    HubSetFont(tray.hint, p.font, 10, "")
    local width = HUB_MIN_W
    if tray.header.GetStringWidth then
      local okW, hw = pcall(tray.header.GetStringWidth, tray.header)
      hw = okW and SafeNum(hw)
      if hw and hw + 24 > width then width = hw + 24 end
    end
    local count = 0
    for _, row in ipairs(hub.rows) do
      if row._entry then
        count = count + 1
        row.text:SetText(HubTitle(row._entry))
        HubSetFont(row.text, p.font, 12, "")
        local over = row._over
        row.bar:SetColorTexture(accent[1], accent[2], accent[3], over and 1 or 0.4)
        row.hl:SetColorTexture(accent[1], accent[2], accent[3], 0.18)
        row.hl:SetShown(over and true or false)
        local c = over and titleCol or textCol
        row.text:SetTextColor(c[1], c[2], c[3], 1)
        if row.text.GetStringWidth then
          local okW, rw = pcall(row.text.GetStringWidth, row.text)
          rw = okW and SafeNum(rw)
          if rw and rw + 30 > width then width = rw + 30 end
        end
      end
    end
    width = math.min(HUB_MAX_W, math.ceil(width))
    tray.hint:SetWidth(width - 20)
    local hintH = 14
    if tray.hint.GetStringHeight then
      local okH, hh = pcall(tray.hint.GetStringHeight, tray.hint)
      hh = okH and SafeNum(hh)
      if hh and hh > hintH then hintH = math.ceil(hh) end
    end
    for _, row in ipairs(hub.rows) do
      if row._entry then row:SetWidth(width - 12) end
    end
    local topH = 30
    local bodyH = count * HUB_ROW_H
    tray.hint:ClearAllPoints()
    tray.hint:SetPoint("TOPLEFT", tray, "TOPLEFT", 10, -(topH + bodyH + 6))
    local trayH = topH + bodyH + hintH + 14
    tray:SetSize(width, trayH)
    Kit.ApplyScanlines(tray, p, { inset = 1, height = trayH, layer = "BACKGROUND", sublevel = 1 })
    Kit.ApplyCornerOrnaments(tray, p, { size = 8, thickness = 1.5, inset = 3, alpha = 0.80 })
  end
end

-- Creates or updates reusable tray row buttons for every registered Grand addon.
local function HubRebuild()
  local hub = Hub()
  local tray = hub.tray
  if not tray then return end
  local list = HubSorted()
  for i, entry in ipairs(list) do
    local row = hub.rows[i]
    if not row then
      row = CreateFrame("Button", nil, tray)
      row:SetHeight(HUB_ROW_H)
      row:RegisterForClicks("LeftButtonUp")
      local hl = row:CreateTexture(nil, "BACKGROUND")
      hl:SetAllPoints()
      hl:Hide()
      row.hl = hl
      local bar = row:CreateTexture(nil, "ARTWORK")
      bar:SetSize(3, 12)
      bar:SetPoint("LEFT", row, "LEFT", 5, 0)
      row.bar = bar
      local txt = row:CreateFontString(nil, "OVERLAY")
      txt:SetPoint("LEFT", row, "LEFT", 14, 0)
      txt:SetPoint("RIGHT", row, "RIGHT", -6, 0)
      txt:SetJustifyH("LEFT")
      txt:SetWordWrap(false)
      row.text = txt
      row:SetScript("OnEnter", function(self)
        local h = Hub()
        h.hoverTray = true
        h.leaveDelay = 0
        self._over = true
        self.hl:Show()
        local cols = h.colors
        if cols then
          self.bar:SetColorTexture(cols.accent[1], cols.accent[2], cols.accent[3], 1)
          self.text:SetTextColor(cols.title[1], cols.title[2], cols.title[3], 1)
        end
      end)
      row:SetScript("OnLeave", function(self)
        local h = Hub()
        h.hoverTray = false
        self._over = false
        self.hl:Hide()
        local cols = h.colors
        if cols then
          self.bar:SetColorTexture(cols.accent[1], cols.accent[2], cols.accent[3], 0.4)
          self.text:SetTextColor(cols.text[1], cols.text[2], cols.text[3], 1)
        end
      end)
      row:SetScript("OnClick", function(self)
        local e = self._entry
        HubCloseTray()
        if e and type(e.open) == "function" then
          local ok, err = pcall(e.open)
          if not ok then
            local report = Global("geterrorhandler")
            if report then report()(err) end
          end
        end
      end)
      hub.rows[i] = row
    end
    row._entry = entry
    row._over = false
    row.hl:Hide()
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", tray, "TOPLEFT", 6, -(30 + (i - 1) * HUB_ROW_H))
    row:Show()
  end
  for i = #list + 1, #hub.rows do
    hub.rows[i]._entry = nil
    hub.rows[i]:Hide()
  end
  HubPaint()
end

-- Shows the flyout tray beside the minimap button (pinned when clicked, hover-watched when entered).
local function HubOpenTray(pin)
  local hub = Hub()
  local tray = hub.tray
  if not tray then return end
  HubRebuild()
  HubPositionTray()
  if pin ~= nil then hub.pinned = pin and true or false end
  hub.leaveDelay = 0
  tray:Show()
  if hub.pinned then
    tray:SetScript("OnUpdate", nil)
    if tray.RegisterEvent then pcall(tray.RegisterEvent, tray, "GLOBAL_MOUSE_DOWN") end
  else
    if tray.UnregisterEvent then pcall(tray.UnregisterEvent, tray, "GLOBAL_MOUSE_DOWN") end
    tray:SetScript("OnUpdate", HubWatchUpdate)
  end
end

-- Builds the single shared minimap button and flyout tray on first login.
local function HubBuild()
  local hub = Hub()
  local minimap, ui = Global("Minimap"), Global("UIParent")
  if hub.btn or not (CreateFrame and minimap and ui) then return end

  local btn = CreateFrame("Button", nil, minimap)
  btn:SetSize(31, 31)
  btn:SetFrameStrata("MEDIUM")
  btn:SetFrameLevel(8)
  btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
  local disk = btn:CreateTexture(nil, "BACKGROUND")
  disk:SetSize(21, 21)
  disk:SetPoint("CENTER")
  if btn.CreateMaskTexture and disk.AddMaskTexture then
    local okM, mask = pcall(btn.CreateMaskTexture, btn)
    if okM and mask then
      pcall(mask.SetTexture, mask, "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
      pcall(mask.SetAllPoints, mask, disk)
      pcall(disk.AddMaskTexture, disk, mask)
    end
  end
  btn.disk = disk
  local ring = btn:CreateTexture(nil, "OVERLAY")
  ring:SetSize(53, 53)
  ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  ring:SetPoint("TOPLEFT")
  btn.ring = ring
  local emblem = btn:CreateFontString(nil, "ARTWORK")
  emblem:SetPoint("CENTER", 0, 0)
  emblem:SetText("G")
  btn.emblem = emblem
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")

  btn:SetScript("OnEnter", function()
    local h = Hub()
    h.hoverBtn = true
    h.leaveDelay = 0
    if h.dragging then return end
    if not (h.tray and h.tray:IsShown()) then
      HubOpenTray(false)
    else
      HubPaint()
    end
  end)
  btn:SetScript("OnLeave", function()
    local h = Hub()
    h.hoverBtn = false
  end)
  btn:SetScript("OnClick", function(_, mouse)
    local h = Hub()
    if mouse == "RightButton" then
      Kit.SetHubShown(false)
      local chat = Global("DEFAULT_CHAT_FRAME")
      if chat and chat.AddMessage then
        chat:AddMessage("|cffd9bf4d" .. HubL(LocKey("Grand Addons")) .. ":|r "
          .. string.format(HubL(LocKey('Grand minimap button hidden. Re-enable "%s" in any Grand addon\'s settings.')), HubL(LocKey("Grand Minimap Button"))))
      end
      return
    end
    local list = HubSorted()
    if #list == 1 and type(list[1].open) == "function" then
      HubCloseTray()
      local ok, err = pcall(list[1].open)
      if not ok then
        local report = Global("geterrorhandler")
        if report then report()(err) end
      end
      return
    end
    if h.pinned and h.tray and h.tray:IsShown() then
      HubCloseTray()
    else
      HubOpenTray(true)
    end
  end)
  btn:SetScript("OnDragStart", function(self)
    local h = Hub()
    h.dragging = true
    HubCloseTray()
    self:SetScript("OnUpdate", HubDragUpdate)
  end)
  btn:SetScript("OnDragStop", function(self)
    local h = Hub()
    self:SetScript("OnUpdate", nil)
    h.dragging = false
    if SafeNum(h.dragAngle) then
      Kit.SetHubAngle(h.dragAngle)
      h.dragAngle = nil
    end
  end)
  btn:SetScript("OnHide", function() HubCloseTray() end)
  hub.btn = btn

  local tray = CreateFrame("Frame", nil, ui)
  tray:SetFrameStrata("FULLSCREEN_DIALOG")
  tray:SetToplevel(true)
  tray:EnableMouse(true)
  tray:SetClampedToScreen(true)
  tray:Hide()
  local border = tray:CreateTexture(nil, "BACKGROUND", nil, -1)
  border:SetPoint("TOPLEFT", -1, 1)
  border:SetPoint("BOTTOMRIGHT", 1, -1)
  tray.border = border
  local bgTex = tray:CreateTexture(nil, "BACKGROUND")
  bgTex:SetAllPoints()
  tray.bg = bgTex
  local header = tray:CreateFontString(nil, "OVERLAY")
  header:SetPoint("TOPLEFT", 10, -8)
  header:SetJustifyH("LEFT")
  tray.header = header
  local rule = tray:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 8, -25)
  rule:SetPoint("TOPRIGHT", -8, -25)
  rule:SetHeight(1)
  tray.rule = rule
  local hint = tray:CreateFontString(nil, "OVERLAY")
  hint:SetPoint("TOPLEFT", 10, -34)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  tray.hint = hint
  tray:SetScript("OnEnter", function()
    local h = Hub()
    h.hoverTray = true
    h.leaveDelay = 0
  end)
  tray:SetScript("OnLeave", function()
    local h = Hub()
    h.hoverTray = false
  end)
  tray:SetScript("OnEvent", function(_, event)
    if event == "GLOBAL_MOUSE_DOWN" and Hub().pinned and not HubMouseOver() then
      HubCloseTray()
    end
  end)
  hub.tray = tray
end

-- Once at login: reconciles saved hub visibility and angle across all registered Grand addons and builds the hub.
local function HubReconcile()
  local hub = Hub()
  if hub.ready then return end
  hub.ready = true
  local newest
  local list = HubSorted()
  for _, e in ipairs(list) do
    if not hub.activeHost and e.host and type(e.host.CurrentLocale) == "function" then
      local okL, code = pcall(e.host.CurrentLocale)
      if okL and type(code) == "string" and code ~= "enUS" then hub.activeHost = e.host end
    end
    if type(e.store) == "function" then
      local ok, store = pcall(e.store)
      local s = ok and type(store) == "table" and store.grandHub
      if type(s) == "table" and SafeNum(s.at) and type(s.show) == "boolean" and SafeNum(s.angle) then
        if not newest or s.at > newest.at then newest = s end
      end
    end
  end
  if not hub.activeHost and list[1] then hub.activeHost = list[1].host end
  if newest then
    hub.state = Copy(newest)
  else
    hub.state = { show = true, angle = DEFAULT_HUB_ANGLE, at = 0 }
  end
  HubSaveState(hub.state.show, hub.state.angle)
  HubBuild()
  HubPlace()
  HubRebuild()
  if hub.btn then hub.btn:SetShown(hub.state.show) end
  HubNotifyRefresh()
end

-- Registers a Grand addon with the shared minimap hub button and hover/click settings tray.
-- id: short stable id ("compass", "navigator", "radar", "notifier", "creator").
-- spec: { title = string|fn, order = number?, open = fn, store = fn?, refresh = fn? }
function Kit.RegisterHub(id, spec)
  if type(id) == "table" and spec == nil then spec = id; id = spec.id end
  if type(id) ~= "string" or id == "" or type(spec) ~= "table" then return end
  local hub = Hub()
  local entry = {
    id = id,
    display = spec.title or id,
    order = SafeNum(spec.order) or 50,
    open = spec.open,
    store = spec.store or (client and client.Store) or nil,
    refresh = spec.refresh or (client and client.Refresh) or nil,
    host = host,
  }
  hub.addons[id] = entry
  if type(host.OnLocaleChange) == "function" and not hubLocaleHooked then
    hubLocaleHooked = true
    host.OnLocaleChange(function()
      Hub().activeHost = host
      HubRebuild()
      HubPaint()
    end)
  end
  if not hub.loginFrame and CreateFrame then
    local f = CreateFrame("Frame")
    hub.loginFrame = f
    f:RegisterEvent("PLAYER_LOGIN")
    f:SetScript("OnEvent", function() HubReconcile() end)
  end
  if hub.ready then
    if type(entry.store) == "function" and hub.state then
      local ok, store = pcall(entry.store)
      if ok and type(store) == "table" then store.grandHub = Copy(hub.state) end
    end
    HubRebuild()
  end
end

-- True when the shared Grand minimap hub button is enabled.
function Kit.HubShown()
  local state = Hub().state
  return state == nil or state.show ~= false
end

-- Shows or hides the shared Grand minimap hub button and syncs across all registered Grand addons.
function Kit.SetHubShown(on)
  if type(on) ~= "boolean" then return Kit.HubShown() end
  local hub = Hub()
  HubSaveState(on, hub.state and hub.state.angle or DEFAULT_HUB_ANGLE)
  if not on then HubCloseTray() end
  if hub.btn then hub.btn:SetShown(on) end
  HubNotifyRefresh()
  return on
end

-- Current rim angle (degrees, 0..359) of the shared Grand minimap hub button.
function Kit.HubAngle()
  local state = Hub().state
  return state and SafeNum(state.angle) or DEFAULT_HUB_ANGLE
end

-- Sets the minimap hub button's rim angle (degrees) and syncs across all registered Grand addons.
function Kit.SetHubAngle(angle)
  local deg = SafeNum(angle)
  if not deg then return Kit.HubAngle() end
  local hub = Hub()
  HubSaveState(Kit.HubShown(), deg)
  HubPlace(hub.state.angle)
  return hub.state.angle
end

-- Repaints the shared minimap hub (optional previewTheme overrides live preview when called by Creator Kit).
function Kit.RefreshHub(previewTheme)
  if previewTheme ~= nil then Link().preview = previewTheme or nil end
  HubPaint()
end

-- Returns the shared minimap button and flyout tray frames (nil before login or without Minimap).
function Kit.HubFrame()
  local hub = Hub()
  return hub.btn, hub.tray
end

-- Tooltip text for the shared "Grand Minimap Button" settings toggle, listing running Grand addons.
function Kit.HubHelp()
  local names = {}
  for _, e in ipairs(HubSorted()) do names[#names + 1] = HubTitle(e) end
  return L["Shows one shared minimap button to open settings for every Grand addon. Hover to pick an addon, drag to move, or right-click it to hide. This switch is shared across all Grand addons."]
    .. "\n\n" .. string.format(L["Running now: %s"], table.concat(names, ", "))
end

-- Shared /gdebug -------------------------------------------------------------------------------------------------
-- One shared /gdebug slash command across every installed Grand addon, kept inside GrandThemeLink (no new global
-- tables). Running /gdebug prints a concise 1-2 line status per installed addon; /gdebug <key> dispatches to that
-- addon's detail handler (or falls back to its status lines).

-- Shared debug registry table inside GrandThemeLink.
local function DebugStore()
  local link = Link()
  if type(link.debug) ~= "table" then
    link.debug = { addons = {}, aliases = {}, registered = false }
  end
  return link.debug
end

-- Returns s when it is a readable non-secret string, otherwise nil.
local function DebugSafeStr(v)
  local isSecret = Global("issecretvalue")
  if type(isSecret) == "function" then
    local ok, secret = pcall(isSecret, v)
    if ok and secret then return nil end
  end
  if type(v) == "string" then return v end
  return nil
end

-- Prints one diagnostic line to the default chat frame (or stdout outside the client).
local function DebugPrint(line)
  local chat = Global("DEFAULT_CHAT_FRAME")
  if type(chat) == "table" and type(chat.AddMessage) == "function" then
    pcall(chat.AddMessage, chat, line)
    return
  end
  local pr = Global("print")
  if type(pr) == "function" then pcall(pr, line) end
end

-- Display title of a registered /gdebug addon entry.
local function DebugTitle(entry)
  if type(entry.title) == "function" then
    local ok, s = pcall(entry.title)
    s = ok and DebugSafeStr(s) or nil
    if s and s ~= "" then return s end
  end
  return tostring(entry.title or entry.key)
end

-- Registered /gdebug entries in consistent display order.
local function DebugSorted()
  local reg, list = DebugStore(), {}
  for _, e in pairs(reg.addons) do list[#list + 1] = e end
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return tostring(a.key) < tostring(b.key)
  end)
  return list
end
Kit.DebugAddons = DebugSorted

-- Prints 1-2 concise status lines for one registered /gdebug addon entry.
local function DebugEmitStatus(entry)
  local title = DebugTitle(entry)
  if type(entry.status) ~= "function" then
    DebugPrint("|cffd9bf4d[" .. title .. "]|r loaded")
    return
  end
  local ok, res = pcall(entry.status)
  if not ok then
    DebugPrint("|cffff5555[" .. title .. "]|r status error: " .. tostring(res))
    return
  end
  local single = DebugSafeStr(res)
  if single then
    DebugPrint("|cffd9bf4d[" .. title .. "]|r " .. single)
    return
  end
  if type(res) == "table" then
    local printed = 0
    for i = 1, #res do
      local s = DebugSafeStr(res[i])
      if s and s ~= "" then
        printed = printed + 1
        if printed == 1 then
          DebugPrint("|cffd9bf4d[" .. title .. "]|r " .. s)
        elseif printed == 2 then
          DebugPrint("  " .. s)
          break
        end
      end
    end
    if printed > 0 then return end
  end
  DebugPrint("|cffd9bf4d[" .. title .. "]|r loaded")
end

-- Dispatches /gdebug [key [args]] across all registered Grand addons.
function Kit.RunDebug(msg)
  local reg = DebugStore()
  local text = DebugSafeStr(msg) or ""
  local key, rest = text:match("^%s*(%S*)%s*(.-)%s*$")
  key = (key or ""):lower()
  rest = rest or ""
  local list = DebugSorted()
  local keys = {}
  for _, e in ipairs(list) do keys[#keys + 1] = e.key end
  local keysStr = #keys > 0 and table.concat(keys, ", ") or "none"

  if key == "" then
    if #list == 0 then
      DebugPrint("|cffd9bf4dGrand Debug:|r no Grand addons registered.")
      return
    end
    DebugPrint(string.format("|cffd9bf4dGrand Debug:|r %d addon(s) loaded (/gdebug <key>: %s)", #list, keysStr))
    for _, e in ipairs(list) do DebugEmitStatus(e) end
    return
  end

  if key == "help" or key == "?" then
    DebugPrint("|cffd9bf4dGrand Debug:|r /gdebug (status of all installed Grand addons) | /gdebug <key> (details: " .. keysStr .. ")")
    return
  end

  local canonical = reg.addons[key] and key or reg.aliases[key]
  local entry = canonical and reg.addons[canonical] or nil
  if entry then
    if type(entry.detail) == "function" then
      local ok, err = pcall(entry.detail, rest)
      if not ok then
        DebugPrint("|cffff5555Grand Debug:|r " .. entry.key .. " error: " .. tostring(err))
      end
    else
      DebugEmitStatus(entry)
    end
    return
  end

  local shown = key:gsub("[%c|]", ""):sub(1, 32)
  DebugPrint("|cffd9bf4dGrand Debug:|r unknown target '" .. shown .. "'. Available: " .. keysStr .. " (or /gdebug for all)")
end

-- Registers the single shared /gdebug slash command once across all loaded Grand addons.
local function DebugEnsureSlash()
  local reg = DebugStore()
  if reg.registered then return end
  local list = Global("SlashCmdList")
  if type(list) ~= "table" then return end
  reg.registered = true
  _G.SLASH_GRANDDEBUG1 = "/gdebug"
  list["GRANDDEBUG"] = function(msg) Kit.RunDebug(msg) end
end

-- Registers a Grand addon with the shared /gdebug command.
-- key: short lowercase key ("compass", "nav", "spotlight", "radar", "notifier", "creator").
-- spec: { title = string|fn, order = number?, aliases = { string, ... }?, status = fn() -> string|{string,...}, detail = fn(args)? }
function Kit.RegisterDebug(key, spec)
  if type(key) == "table" and spec == nil then spec = key; key = spec.key end
  key = DebugSafeStr(key)
  if not key or key == "" or type(spec) ~= "table" then return end
  key = key:lower()
  local reg = DebugStore()
  reg.addons[key] = {
    key = key,
    title = spec.title or key,
    order = SafeNum(spec.order) or 50,
    status = type(spec.status) == "function" and spec.status or nil,
    detail = type(spec.detail) == "function" and spec.detail or nil,
  }
  if type(spec.aliases) == "table" then
    for _, a in ipairs(spec.aliases) do
      local alias = DebugSafeStr(a)
      if alias and alias ~= "" then reg.aliases[alias:lower()] = key end
    end
  end
  DebugEnsureSlash()
end

-- Shared Settings Toggle Registry --------------------------------------------------------------------------------
-- Lets any Grand addon publish quick boolean toggles into GrandThemeLink.settings (zero new globals) so tools
-- like Grand Spotlight can search and toggle them safely. Re-registering an id updates it in place (e.g. on live
-- language change).

-- Shared settings registry table inside GrandThemeLink.
local function SettingsStore()
  local link = Link()
  if type(link.settings) ~= "table" then
    link.settings = { entries = {} }
  elseif type(link.settings.entries) ~= "table" then
    link.settings.entries = {}
  end
  return link.settings
end

-- Registers or updates one boolean toggle entry in the shared settings registry.
-- entry: { id = "addon.key", addon = "AddonName", label = "...", get = fn()->bool, set = fn(bool),
--          combatSafe = true/false (default true), keywords = "optional extra search words" }
function Kit.RegisterSetting(entry)
  if type(entry) ~= "table" then return false end
  local id = DebugSafeStr(entry.id)
  if not id or id == "" then return false end
  if type(entry.get) ~= "function" or type(entry.set) ~= "function" then return false end
  local addon = DebugSafeStr(entry.addon)
  if not addon or addon == "" then addon = (client and client.id) or "" end
  local label = DebugSafeStr(entry.label)
  if not label or label == "" then label = id end
  local keywords = DebugSafeStr(entry.keywords) or ""
  local reg = SettingsStore()
  reg.entries[id] = {
    id = id,
    addon = addon,
    label = label,
    get = entry.get,
    set = entry.set,
    combatSafe = entry.combatSafe ~= false,
    keywords = keywords,
  }
  return true
end

-- Registers a list of boolean toggle entries for addonKey. Returns the number of entries registered.
function Kit.RegisterSettings(addonKey, list)
  if type(list) ~= "table" then return 0 end
  local addon = DebugSafeStr(addonKey) or ""
  local count = 0
  for i = 1, #list do
    local src = list[i]
    if type(src) == "table" then
      local copy = {
        id = src.id,
        addon = DebugSafeStr(src.addon) or addon,
        label = src.label,
        get = src.get,
        set = src.set,
        combatSafe = src.combatSafe,
        keywords = src.keywords,
      }
      if Kit.RegisterSetting(copy) then count = count + 1 end
    end
  end
  return count
end

-- Returns a stable, sorted list of all registered shared boolean settings (safe when none are registered).
function Kit.ListSettings()
  local reg = SettingsStore()
  local out = {}
  for _, e in pairs(reg.entries) do
    out[#out + 1] = {
      id = e.id,
      addon = e.addon,
      label = e.label,
      get = e.get,
      set = e.set,
      combatSafe = e.combatSafe,
      keywords = e.keywords,
    }
  end
  table.sort(out, function(a, b)
    local aa, ab = a.addon:lower(), b.addon:lower()
    if aa ~= ab then return aa < ab end
    return a.id:lower() < b.id:lower()
  end)
  return out
end

-- Shared Weather Bounding-Box & Shake Impulse Registry -----------------------------------------------------------
-- Lets Grand addons register UI frames whose top edge can catch falling snow or interact with ambient weather,
-- and dispatch shake/vibration impulses (e.g. while typing) to dislodge piled snow. Stored on GrandThemeLink.weather
-- (zero new globals). Kit.ListWeatherBoxes() returns a cached sorted array with zero allocations per frame.

-- Shared weather registry table inside GrandThemeLink.
local function WeatherStore()
  local link = Link()
  if type(link.weather) ~= "table" then
    link.weather = { boxes = {}, list = {}, onShake = {} }
  else
    if type(link.weather.boxes) ~= "table" then link.weather.boxes = {} end
    if type(link.weather.list) ~= "table" then link.weather.list = {} end
    if link.weather.onShake == nil then link.weather.onShake = {} end
  end
  return link.weather
end

-- Rebuilds the cached priority-sorted bounding-box array (called only on register/unregister, never per frame).
local function WeatherRebuild(w)
  local list = w.list
  for i = #list, 1, -1 do list[i] = nil end
  for _, box in pairs(w.boxes) do list[#list + 1] = box end
  table.sort(list, function(a, b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.id < b.id
  end)
end

-- Registers or updates a UI frame bounding box for ambient weather interactions.
-- opts (optional): { insetX = 2, topOffset = 0, priority = 0 }
function Kit.RegisterWeatherBox(id, frame, opts)
  id = DebugSafeStr(id)
  if not id or id == "" or type(frame) ~= "table" then return false end
  local o = type(opts) == "table" and opts or nil
  local w = WeatherStore()
  local box = w.boxes[id]
  if not box then
    box = { id = id }
    w.boxes[id] = box
  end
  box.frame = frame
  box.insetX = math.max(0, (o and SafeNum(o.insetX)) or 2)
  box.topOffset = (o and SafeNum(o.topOffset)) or 0
  box.priority = (o and SafeNum(o.priority)) or 0
  WeatherRebuild(w)
  return true
end

-- Removes a previously registered weather bounding box by id.
function Kit.UnregisterWeatherBox(id)
  id = DebugSafeStr(id)
  if not id or id == "" then return false end
  local w = WeatherStore()
  if not w.boxes[id] then return false end
  w.boxes[id] = nil
  WeatherRebuild(w)
  return true
end

-- Returns the cached sorted list of registered weather bounding boxes (zero allocations per call).
function Kit.ListWeatherBoxes()
  return WeatherStore().list
end

-- Dispatches a shake/vibration impulse (strength clamped to 0.1..2.0, default 1.0) to any listener on
-- GrandThemeLink.weather.onShake so ambient weather engines can dislodge piled snow off the frame's top edge.
function Kit.ShakeWeatherBox(id, strength)
  id = DebugSafeStr(id)
  if not id or id == "" then return false end
  local s = Clamp(SafeNum(strength) or 1.0, 0.1, 2.0)
  local w = WeatherStore()
  local handler = w.onShake
  local fired = false
  if type(handler) == "function" then
    fired = true
    local ok, err = pcall(handler, id, s)
    if not ok then
      local report = Global("geterrorhandler")
      if report then report()(err) end
    end
  elseif type(handler) == "table" then
    for _, fn in pairs(handler) do
      if type(fn) == "function" then
        fired = true
        local ok, err = pcall(fn, id, s)
        if not ok then
          local report = Global("geterrorhandler")
          if report then report()(err) end
        end
      end
    end
  end
  return fired
end
