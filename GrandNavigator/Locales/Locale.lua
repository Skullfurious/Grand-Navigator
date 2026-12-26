-- Localization runtime, shared by every Grand addon. This file is identical in all of them: the
-- master copy is kept outside the addons and copied in, so change the master, never one copy.
--
-- Keys are the English text itself, so English needs no translation file and any text a language
-- has not translated yet falls back to readable English.
--
-- Locales\Setup.lua runs first and sets, on the addon's private table:
--   ns.LocaleHost         the table the addon's own files use as their namespace (may be ns itself)
--   ns.LocaleStore.get()  returns the saved language choice ("auto", a locale code, or nil)
--   ns.LocaleStore.set(v) saves it
--
-- Showing translated text (host is the addon's namespace):
--   host.L["English text"]                 looked up when it runs, so always in the current language
--   host.LocKey("English text")            marks text kept in a table and looked up later as L[value]
--   host.LocText(fontString, key)          for text set once on a widget; re-applied on a change
--   host.LocFont(fontString, path, size, flags)  SetFont with a font that has the language's letters
--   host.OnLocaleChange(fn)                for anything else that has to be rebuilt or re-read
local _, ns = ...
if type(ns) ~= "table" then ns = {} end
local host = ns.LocaleHost or ns
local store = ns.LocaleStore or {}

local DEFAULT = "enUS"

-- Client locales that share another locale's translation.
local SAME_AS = { enGB = "enUS", esMX = "esES", ptPT = "ptBR" }

-- The client's own font files for alphabets the usual Latin fonts have no letters for, and the
-- Latin files they stand in for. A font the player added themselves is never replaced.
local FONTS = {
  ruRU = "Fonts\\FRIZQT___CYR.TTF",
  koKR = "Fonts\\2002.TTF",
  zhCN = "Fonts\\ARKai_T.TTF",
  zhTW = "Fonts\\bLEI00D.TTF",
}
local LATIN = { ["frizqt__.ttf"] = true, ["arialn.ttf"] = true, ["morpheus.ttf"] = true, ["skurri.ttf"] = true }

local locales = {}        -- code -> { name = display name, strings = { [english] = translated } }
local order = {}          -- codes in the order the language lists show them
local active = {}         -- the strings table in use; empty for English
local activeCode = DEFAULT

-- Registers one language: its locale code, its name written in that language, and its strings.
-- Registering a code twice replaces its strings and keeps its place in the list.
function host.RegisterLocale(code, name, strings)
  if type(code) ~= "string" or code == "" or type(strings) ~= "table" then return end
  if not locales[code] then order[#order + 1] = code end
  locales[code] = { name = (type(name) == "string" and name ~= "") and name or code, strings = strings }
end
ns.RegisterLocale = host.RegisterLocale   -- translation files always reach it through ns

host.RegisterLocale(DEFAULT, "English", {})   -- English is the keys, so its table stays empty

-- Looks up one text in the language in use. A key with no translation is returned unchanged.
host.L = setmetatable({}, { __index = function(_, key) return active[key] or key end })
ns.L = host.L

-- Marks a text as translatable without translating it. Returns it unchanged.
function host.LocKey(text) return text end

-- The language the client itself runs in, when there is a translation for it; English otherwise.
local function ClientLocale()
  local ok, code = pcall(GetLocale)
  if not ok or type(code) ~= "string" then return DEFAULT end
  if not locales[code] then code = SAME_AS[code] end
  return code and locales[code] and code or DEFAULT
end

-- The saved choice, or "auto" when there is none or it names a language this copy does not have.
local function Choice()
  local pick
  if store.get then
    local ok, got = pcall(store.get)
    if ok then pick = got end
  end
  if type(pick) ~= "string" or not locales[pick] then return "auto" end
  return pick
end

-- The locale code the current choice resolves to.
function host.CurrentLocale()
  local pick = Choice()
  return pick == "auto" and ClientLocale() or pick
end

-- The display name of a locale code ("frFR" -> "Français"), or the code itself if it is unknown.
function host.LocaleName(code)
  local l = locales[code]
  return l and l.name or code
end

-- The choices for a language list: { value = "auto" or a locale code, text = label }, in
-- registration order with Automatic first. "Automatic" names the language it resolves to.
function host.LanguageList()
  local list = { { value = "auto", text = string.format(host.L["Automatic (%s)"], host.LocaleName(ClientLocale())) } }
  for i = 1, #order do list[#list + 1] = { value = order[i], text = locales[order[i]].name } end
  return list
end

-- The label of the current choice, shown the way the language list shows it.
function host.LanguageLabel()
  local pick = Choice()
  if pick == "auto" then return string.format(host.L["Automatic (%s)"], host.LocaleName(ClientLocale())) end
  return locales[pick].name
end

-- A font file able to show the language in use: `path`, or the language's own font when `path` is
-- one of the client's Latin fonts and the language needs other letters.
function host.LocaleFont(path)
  local own = FONTS[activeCode]
  if own and (type(path) ~= "string" or LATIN[path:lower():match("[^\\/]+$") or ""]) then return own end
  return path
end

local WEAK = { __mode = "k" }     -- a widget nobody else holds can still be collected
local texts = setmetatable({}, WEAK)
local fonts = setmetatable({}, WEAK)

local function SetFontNow(obj, f)
  local ok, set = pcall(obj.SetFont, obj, host.LocaleFont(f.path), f.size, f.flags)
  if ok and set ~= false then return true end
  return pcall(obj.SetFont, obj, STANDARD_TEXT_FONT, f.size, f.flags)
end

-- Sets a widget's font now, swapped for the language's own when needed, and again after a change.
-- Calling it again on the same widget replaces what was asked for before. Returns the widget.
function host.LocFont(obj, path, size, flags)
  if type(obj) ~= "table" or type(obj.SetFont) ~= "function" then return obj end
  local f = { path = path or STANDARD_TEXT_FONT, size = size, flags = flags or "" }
  fonts[obj] = f
  SetFontNow(obj, f)
  return obj
end

-- Shows the translation of `key` on a widget now, and again after every language change. Not for
-- text built from numbers or names: use OnLocaleChange for that. Returns the widget.
function host.LocText(obj, key)
  if type(obj) ~= "table" or type(obj.SetText) ~= "function" then return obj end
  texts[obj] = (type(key) == "string" and key ~= "") and key or nil
  pcall(obj.SetText, obj, host.L[key])
  return obj
end

local callbacks = {}
-- Registers something to run after a language change, once fonts and registered texts are updated.
function host.OnLocaleChange(fn)
  if type(fn) == "function" then callbacks[#callbacks + 1] = fn end
end

local function Report(err)
  local handler = geterrorhandler and geterrorhandler()
  if handler then handler(err) end
end

-- Puts the chosen language in use. Call it once when the saved settings are ready and before any
-- window is built; SetLanguage calls it after that. One failure does not stop the rest.
function host.ApplyLocale()
  activeCode = host.CurrentLocale()
  active = locales[activeCode].strings
  for obj, f in pairs(fonts) do SetFontNow(obj, f) end
  for obj, key in pairs(texts) do
    local ok, err = pcall(obj.SetText, obj, host.L[key])
    if not ok then Report(err) end
  end
  for i = 1, #callbacks do
    local ok, err = pcall(callbacks[i])
    if not ok then Report(err) end
  end
end

-- Saves a language choice and puts it in use. `code` is "auto" or a registered locale code;
-- anything else is ignored.
function host.SetLanguage(code)
  if code ~= "auto" and not locales[code] then return end
  if not store.set then return end
  store.set(code)
  host.ApplyLocale()
end
