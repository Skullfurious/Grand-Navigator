-- Grand Navigator widgets: the controls of the options page, drawn the way Grand Compass HUD draws its settings: a gold heading with a thin rule
-- under it, a dark square for a check box, a thin slider whose value sits in a box that takes a typed number, buttons of the game's own look, and a tooltip on every
-- control that says what it does. A page (UI.Page) keeps the list of its controls, so one call reads every setting again.
--   UI.Label(parent, text, x, y, template)   a line of text
--   UI.Header(parent, text, x, y, width)     a heading with a rule under it
--   UI.Tip(widget, title, body, anchor)      the hover tooltip
--   UI.Word(id)                              the shown word for a saved choice ("dots" is "Dots")
--   UI.Fit(fontString, width)                shrinks a translated text that is wider than the room its English text has
--   page:Check(parent, text, x, y, get, set, title, body, hit)
--   page:Button(parent, text, x, y, width, fn, title, body)
--   page:Slider(parent, text, x, y, width, min, max, step, get, set, format, default, body, scale, compact)
--   page:Cycle(parent, x, y, width, names, get, set, text, title, body)   a button that steps to the next of `names` (the choice shows on it)
--   page:List(parent, x, y, width, list, get, set, text, title, body)     a button that opens a menu of { value, text } choices
-- Texts are given in English and translated here (GN.L), so a change of language re-letters an open page.
-- Positions are pixels from the top left of the parent (y is negative downward). Every handler runs inside GN.Guard. Each control keeps its handler in `onClick`
-- (a slider: `apply(v)`) so a test can use it without a mouse.

local GN = GrandNavigator
local L, LocKey = GN.L, GN.LocKey
local UI = {}
GN.UI = UI

UI.BORDER = { 0.6, 0.5, 0.3, 1 }       -- the edge of a check box, a value box and a window
UI.RULE = { 0.55, 0.42, 0.24, 0.8 }    -- the line under a heading
UI.GOLD = { 1, 0.82, 0, 1 }            -- a box being typed into or pointed at

-- The words for the saved names of choices: route styles, line looks and arrow sizes. Returns the word in the language in use, or the id itself when it has none.
local WORDS = {
  fastest = LocKey("Fastest"), balanced = LocKey("Balanced"), solid = LocKey("Solid"), dots = LocKey("Dots"), dashes = LocKey("Dashes"),
  small = LocKey("Small"), medium = LocKey("Medium"), large = LocKey("Large"), huge = LocKey("Huge"),
}
function UI.Word(id) return WORDS[id] and L[WORDS[id]] or tostring(id) end

-- Translated texts are often longer than the English ones the page was laid out for. A fitted text is drawn smaller, down to UI.SHRINK, when it is wider than
-- its room; English is never touched. The texts are measured again after a change of language.
UI.SHRINK = 0.7
local fits, shrunk = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" }) -- font string -> its room; those drawn smaller now
local function fitNow(fs, width)
  if not fs.SetTextScale then return end
  if shrunk[fs] then fs:SetTextScale(1); shrunk[fs] = nil end
  if GN.CurrentLocale() == "enUS" then return end
  local w = fs:GetStringWidth()
  if type(w) == "number" and w > width then fs:SetTextScale(math.max(UI.SHRINK, width / w)); shrunk[fs] = true end
end
function UI.Fit(fs, width)
  if type(fs) ~= "table" or not width then return end
  fits[fs] = width
  fitNow(fs, width)
end
GN.OnLocaleChange(function() for fs, width in pairs(fits) do fitNow(fs, width) end end)

-- A page of controls. page.Refresh() reads every control's setting again (an error in one is reported and the rest still refresh); page:Check, :Button, :Cycle, :List and
-- :Slider make a control of the page. Returns the page.
function UI.Page()
  local page = { refreshers = {}, controls = {} } -- controls: every control made, each with its `kind` (check, button, cycle, list, slider)
  function page.Refresh()
    for _, fn in ipairs(page.refreshers) do
      local ok, err = pcall(fn)
      if not ok then GN.Fail("options", err) end
    end
  end
  function page:Check(...) return UI.Check(self, ...) end
  function page:Button(...) return UI.Button(self, ...) end
  function page:Cycle(...) return UI.Cycle(self, ...) end
  function page:List(...) return UI.List(self, ...) end
  function page:Slider(...) return UI.Slider(self, ...) end
  return page
end

-- A hover tooltip: a white title and a wrapped grey explanation (body: an English text, or a function that returns the finished one). Does nothing for something that is not a widget or a tip with no title.
function UI.Tip(w, title, body, anchor)
  if type(w) ~= "table" or type(w.SetScript) ~= "function" or type(title) ~= "string" then return end
  w:SetScript("OnEnter", GN.Guard("options tip", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetText(L[title], 1, 1, 1)
    if body then GameTooltip:AddLine(type(body) == "function" and body() or L[body], 0.8, 0.8, 0.8, true) end
    GameTooltip:Show()
  end))
  w:SetScript("OnLeave", GN.Guard("options tip", function() if GameTooltip then GameTooltip:Hide() end end))
end

-- A line of text with its top left at (x, y); `width` is the room it has, when something stands beside it. Returns the font string.
function UI.Label(parent, text, x, y, template, width)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", x, y)
  GN.LocText(fs, text)
  fs:SetJustifyH("LEFT")
  UI.Fit(fs, width)
  return fs
end

-- A heading with a thin rule under it, `width` pixels across.
function UI.Header(parent, text, x, y, width)
  UI.Label(parent, text, x, y, "GameFontNormalLarge", width)
  local line = parent:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT", x, y - 22)
  line:SetSize(width, 1)
  line:SetColorTexture(unpack(UI.RULE))
end

-- A check box with its text. get() says whether it is ticked; set(true or false) writes the setting. `hit` is how far past the box the label still counts as
-- the box (150 pixels by default). Dim(true) greys it out and blocks it. Returns the check button.
function UI.Check(page, parent, text, x, y, get, set, title, body, hit)
  local b = CreateFrame("CheckButton", nil, parent)
  b:SetSize(18, 18)
  b:SetPoint("TOPLEFT", x + 2, y - 2)
  local border = b:CreateTexture(nil, "BACKGROUND", nil, -1)
  border:SetPoint("TOPLEFT", -1, 1)
  border:SetPoint("BOTTOMRIGHT", 1, -1)
  border:SetColorTexture(unpack(UI.BORDER))
  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.08, 0.08, 0.08, 1)
  b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  b:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("LEFT", b, "RIGHT", 6, 0)
  GN.LocText(fs, text)
  UI.Fit(fs, (hit or 150) - 6)
  b.label = fs
  b:SetHitRectInsets(0, -(hit or 150), 0, 0) -- pointing at or clicking the label counts too
  b.get = get
  b.onClick = function(self)
    set(self:GetChecked() and true or false)
    page.Refresh()
  end
  b:SetScript("OnClick", GN.Guard("options", b.onClick))
  page.refreshers[#page.refreshers + 1] = function() b:SetChecked(get() and true or false) end
  b.Dim = function(off)
    b:SetEnabled(not off)
    local v = off and 0.45 or 1
    fs:SetTextColor(v, v, v)
  end
  b.kind = "check"
  page.controls[#page.controls + 1] = b
  UI.Tip(b, title or text, body)
  return b
end

-- A button of the game's own look, `width` pixels across, that calls fn() when clicked. Returns the button.
function UI.Button(page, parent, text, x, y, width, fn, title, body)
  local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  btn:SetSize(width, 24)
  btn:SetPoint("TOPLEFT", x, y)
  GN.LocText(btn, text)
  UI.Fit(btn:GetFontString(), width - 12)
  btn.onClick = function(self) fn(self); page.Refresh() end
  btn:SetScript("OnClick", GN.Guard("options", btn.onClick))
  btn.kind, btn.text = "button", text
  page.controls[#page.controls + 1] = btn
  UI.Tip(btn, title or text, body)
  return btn
end

-- A button that steps through `names` (a list of the values the setting can have) and shows `text(value)` on its face. get() gives the value now, set(value) writes
-- the next one. Returns the button.
function UI.Cycle(page, parent, x, y, width, names, get, set, text, title, body)
  local btn = UI.Button(page, parent, "", x, y, width, function()
    local at = 1
    for i, name in ipairs(names) do if name == get() then at = i end end
    set(names[at % #names + 1])
  end, title, body and function() return L[body] .. " " .. L["Click to switch to the next choice."] end or nil)
  page.refreshers[#page.refreshers + 1] = function() btn:SetText(text(get())); UI.Fit(btn:GetFontString(), width - 12) end
  btn.kind = "cycle"
  btn.get = get
  return btn
end

-- A button that opens a menu of choices and shows `text()` on its face. list() returns { { value, text }, ... } with the texts ready to show, get() the value in
-- use, set(value) takes one. On a client without the menu API a click takes the next choice. Returns the button.
function UI.List(page, parent, x, y, width, list, get, set, text, title, body)
  local btn
  btn = UI.Button(page, parent, "", x, y, width, function()
    local items = list()
    local mu = GN.Global("MenuUtil")
    if mu and mu.CreateContextMenu then
      local ok = pcall(mu.CreateContextMenu, btn, function(_, root)
        for _, e in ipairs(items) do
          root:CreateRadio(e.text, function() return get() == e.value end, function() set(e.value); page.Refresh() end)
        end
      end)
      if ok then return end
    end
    local at = 1
    for i, e in ipairs(items) do if e.value == get() then at = i end end
    set(items[at % #items + 1].value)
  end, title, body)
  page.refreshers[#page.refreshers + 1] = function() btn:SetText(text()); UI.Fit(btn:GetFontString(), width - 12) end
  btn.kind = "list"
  btn.get = get
  return btn
end

-- A slider: its title above it, the value in a box at its right. Clicking the box lets you type a number (Enter takes it, Escape leaves it). `format(v)` is how the
-- value is shown, `scale` is 100 for a setting shown as a percent (a typed 55 is 0.55), `default` is told in the box's tooltip. set(v) is called as the slider moves.
-- `compact` sets the title in small type with the slider close under it. Returns the slider (its `apply(v)` takes a value the way a drag does).
function UI.Slider(page, parent, text, x, y, width, minv, maxv, step, get, set, format, default, body, scale, compact)
  scale = scale or 1
  local title = text and UI.Label(parent, text, x, y, compact and "GameFontNormalSmall" or "GameFontNormal", width + 62)
  local s = CreateFrame("Slider", nil, parent)
  s:SetOrientation("HORIZONTAL")
  s:SetSize(width, 14)
  s:SetPoint("TOPLEFT", x, text and (y - (compact and 14 or 20)) or y)
  local track = s:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("LEFT")
  track:SetPoint("RIGHT")
  track:SetHeight(4)
  track:SetColorTexture(0.25, 0.25, 0.25, 1)
  s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  s:GetThumbTexture():SetSize(14, 22)
  s:SetMinMaxValues(minv, maxv)
  s:SetValueStep(step)
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
  s:EnableMouse(true)

  local box = CreateFrame("Button", nil, parent)
  box:SetSize(54, 20)
  box:SetPoint("LEFT", s, "RIGHT", 8, 0)
  local border = box:CreateTexture(nil, "BACKGROUND", nil, -1)
  border:SetPoint("TOPLEFT", -1, 1)
  border:SetPoint("BOTTOMRIGHT", 1, -1)
  local fill = box:CreateTexture(nil, "BACKGROUND")
  fill:SetAllPoints()
  fill:SetColorTexture(0.08, 0.08, 0.08, 1)
  local function setBorder(c) border:SetColorTexture(c[1], c[2], c[3], c[4]) end
  setBorder(UI.BORDER)
  local val = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  val:SetPoint("CENTER")
  local edit = CreateFrame("EditBox", nil, box)
  edit:SetAllPoints(box)
  edit:SetAutoFocus(false)
  edit:SetFontObject("GameFontHighlightSmall")
  edit:SetJustifyH("CENTER")
  edit:SetMaxLetters(8)
  edit:Hide()
  local ef = edit:CreateTexture(nil, "BACKGROUND")
  ef:SetAllPoints()
  ef:SetColorTexture(0.12, 0.12, 0.12, 1)

  local refreshing = false
  local function show() val:SetText(format(get())) end
  s.apply = function(v) if not refreshing then set(v) end val:SetText(format(v)) end
  s:SetScript("OnValueChanged", GN.Guard("options", function(_, v) s.apply(v) end))
  -- a typed value: clamped to the range and snapped to the step, then taken like a drag
  box.typeIn = function(typed)
    local n = tonumber(typed)
    if not (n and GN.Finite(n)) then return false end
    n = math.max(minv, math.min(maxv, math.floor(n / scale / step + 0.5) * step))
    s:SetValue(n)
    s.apply(n)
    return n
  end
  box:SetScript("OnClick", GN.Guard("options", function()
    val:Hide()
    edit:SetText(tostring(math.floor(get() * scale * 100 + 0.5) / 100))
    edit:Show()
    edit:SetFocus()
    edit:HighlightText()
    setBorder(UI.GOLD)
  end))
  box:SetScript("OnEnter", GN.Guard("options tip", function(self)
    setBorder(UI.GOLD)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(L["Click To Type A Value"], 1, 1, 1)
    if default ~= nil then GameTooltip:AddLine(string.format(L["Default: %s"], format(default)), 0.7, 0.7, 0.7) end
    GameTooltip:Show()
  end))
  box:SetScript("OnLeave", GN.Guard("options tip", function()
    if not edit:IsShown() then setBorder(UI.BORDER) end
    if GameTooltip then GameTooltip:Hide() end
  end))
  edit:SetScript("OnEnterPressed", GN.Guard("options", function(self)
    box.typeIn((self:GetText() or ""):match("[%d%.]+"))
    self:ClearFocus()
  end))
  edit:SetScript("OnEscapePressed", GN.Guard("options", function(self) self:ClearFocus() end))
  edit:SetScript("OnEditFocusLost", GN.Guard("options", function(self)
    self:Hide()
    val:Show()
    show()
    setBorder(UI.BORDER)
  end))

  page.refreshers[#page.refreshers + 1] = function()
    refreshing = true
    s:SetValue(get())
    refreshing = false
    show()
  end
  s.box = box
  s.title = title
  s.kind = "slider"
  s.get = get
  page.controls[#page.controls + 1] = s
  UI.Tip(s, text or LocKey("Value"), body)
  return s
end
