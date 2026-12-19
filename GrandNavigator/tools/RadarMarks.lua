-- Grand Navigator radar marks: icons and short names on the radar for what GN.Places gives (quest givers you can take, turn-ins, quest objectives, services).
-- The marks hang from a frame of their own that slides with the map like the route does, so they stay on the ground between two layouts; they are laid out again
-- every Marks.EVERY seconds, after Marks.YARDS of walking, or when the zoom, the map or what Places knows changes. Icons keep their size at any zoom. The pictures are
-- the client's own (gossip and minimap tracking icons); an objective is a small gold diamond drawn from a colour, so it needs no picture.
-- Marks near the edge of the view fade out, so a name is never cut by the edge, and only ground the radar has drawn carries marks. The marks have a frame of
-- their own, apart from the terrain's, so their opacities (`icons`, `labels`) are theirs. A name that would lie over one already placed is left out (quest
-- givers are placed first), and the names are drawn with an outline so they read over any ground.

local GN = GrandNavigator
local Radar = GN.Radar
local sqrt, min, max = math.sqrt, math.min, math.max

local Marks = {}
Radar.Marks = Marks

Marks.ICON = 16           -- pixels: the side of an icon
Marks.DOT = 7             -- pixels: the side of an objective diamond
Marks.MAX_LABELS = 16     -- names drawn at once
Marks.LABEL_SIZE = 11     -- the size of a name
Marks.CHAR = 5.6          -- pixels a letter of a name takes, to keep two names apart
Marks.EVERY, Marks.YARDS = 0.5, 3
Marks.EDGE = 0.92         -- marks lie within this share of the way from the middle to the edge of the view
Marks.ICONS = {
  give = "Interface\\GossipFrame\\AvailableQuestIcon", turnin = "Interface\\GossipFrame\\ActiveQuestIcon",
  repair = "Interface\\Minimap\\Tracking\\Repair", inn = "Interface\\GossipFrame\\BinderGossipIcon", flight = "Interface\\GossipFrame\\TaxiGossipIcon",
  bank = "Interface\\GossipFrame\\BankerGossipIcon", auction = "Interface\\Minimap\\Tracking\\Auctioneer", stable = "Interface\\Minimap\\Tracking\\StableMaster",
  battle = "Interface\\GossipFrame\\BattleMasterGossipIcon", vendor = "Interface\\GossipFrame\\VendorGossipIcon",
  trainer = "Interface\\GossipFrame\\TrainerGossipIcon", spirit = "Interface\\GossipFrame\\GossipGossipIcon",
}
Marks.QUEST_COLOR, Marks.SERVICE_COLOR, Marks.OBJECTIVE_COLOR = { 1, 0.82, 0 }, { 0.8, 0.9, 1 }, { 1, 0.82, 0.1 }

local mr, mw                  -- the clipping frame over the radar and the frame the marks hang from (it slides)
local st = { ox = 0, oy = 0, scale = 1 }   -- where they were laid out around (a world frame's state)
local memo                    -- where the frame was put last
local icons = { n = 0, tex = {} }          -- picture icons
local dots = { n = 0, tex = {}, rim = {} } -- objective diamonds and their dark outlines
local labels = { n = 0, fs = {} }
local at, acc = nil, 0        -- what the marks were laid out for; seconds since
local shown = 0               -- marks drawn at the last layout

-- The frame of the marks, made the first time it is needed; false when the radar has none yet.
local function ensure()
  if mw then return true end
  local host = Radar.Host
  local fr = host and host.frame()
  if not fr then return false end
  mr = CreateFrame("Frame", nil, UIParent)
  mr:SetAllPoints(fr)
  mr:SetFrameStrata("LOW")
  mr:SetFrameLevel(fr:GetFrameLevel() + 30)
  if mr.SetClipsChildren then mr:SetClipsChildren(true) end
  mw = CreateFrame("Frame", nil, mr)
  mw:SetSize(1, 1)
  mw:SetPoint("CENTER", fr, "CENTER", 0, 0)
  return true
end

local function iconAt(i)
  local t = icons.tex[i]
  if not t then t = mw:CreateTexture(nil, "OVERLAY", nil, 2); icons.tex[i] = t end
  return t
end
local function dotAt(i)
  local t, r = dots.tex[i], dots.rim[i]
  if not t then
    r = mw:CreateTexture(nil, "OVERLAY", nil, 1)
    r:SetColorTexture(0, 0, 0, 0.9)
    r:SetRotation(math.pi / 4)
    t = mw:CreateTexture(nil, "OVERLAY", nil, 2)
    t:SetColorTexture(Marks.OBJECTIVE_COLOR[1], Marks.OBJECTIVE_COLOR[2], Marks.OBJECTIVE_COLOR[3], 1)
    t:SetRotation(math.pi / 4)
    dots.tex[i], dots.rim[i] = t, r
  end
  return t, r
end
local function labelAt(i)
  local fs = labels.fs[i]
  if not fs then
    fs = mw:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    local font = GameFontNormalSmall and GameFontNormalSmall.GetFont and GameFontNormalSmall:GetFont()
    if font then fs:SetFont(font, Marks.LABEL_SIZE, "OUTLINE") end
    fs:SetShadowOffset(1, -1)
    labels.fs[i] = fs
  end
  return fs
end
-- Hides what a pool holds beyond its first n.
local function trimTo(list, n, extra)
  for i = n + 1, #list do
    list[i]:Hide()
    if extra and extra[i] then extra[i]:Hide() end
  end
end

-- The boxes of the names placed so far in a layout: centre x, the y of the top, half width (reused between layouts).
local boxes = { n = 0, x = {}, y = {}, w = {} }
-- Whether a name's box (centre x, top y, half width w) lies over one already placed.
local function crowded(x, y, w)
  for k = 1, boxes.n do
    if math.abs(boxes.x[k] - x) < boxes.w[k] + w and math.abs(boxes.y[k] - y) < Marks.LABEL_SIZE + 2 then return true end
  end
  return false
end

-- Lays the marks out around (wx, wy) on `map` in pixels from the middle of the view.
local function paint(map, wx, wy, scale)
  local P = GN.Places
  icons.n, dots.n, labels.n, shown, boxes.n = 0, 0, 0, 0, 0
  st.ox, st.oy, st.scale = wx, wy, scale
  local size = Radar.Size()
  local R = size / 2 * Marks.EDGE
  local list = P and P.Near(map, wx, wy, R / scale) or {}
  local names = P and P.On("names") and Radar.LabelAlpha() > 0
  local iconA, labelA = Radar.IconAlpha(), Radar.LabelAlpha()
  local ICON = Marks.ICON
  local ready = Radar.Host.ready
  local px, py, a = {}, {}, {}
  for pass = 1, 2 do -- names of quest marks are placed first, then the rest, each nearest first
    for idx, m in ipairs(list) do
      local quest = m.kind == "give" or m.kind == "turnin"
      if pass == 1 or not quest or m.kind == "objective" then
        local x, y = px[idx], py[idx]
        if pass == 1 then
          x, y = Radar.Project(m.x - wx, m.y - wy, scale)
          px[idx], py[idx] = x, y
          if x and ready(m.x, m.y) then
            local d = sqrt(x * x + y * y)
            if d <= R then
              a[idx] = min(1, (R - d) / (R * 0.15))
              if iconA > 0 then
                shown = shown + 1
                if m.kind == "objective" then
                  dots.n = dots.n + 1
                  local t, r = dotAt(dots.n)
                  local sz = Marks.DOT
                  t:SetSize(sz, sz); r:SetSize(sz + 3, sz + 3)
                  t:ClearAllPoints(); t:SetPoint("CENTER", mw, "CENTER", x, y)
                  r:ClearAllPoints(); r:SetPoint("CENTER", mw, "CENTER", x, y)
                  t:SetAlpha(a[idx] * iconA); r:SetAlpha(a[idx] * iconA)
                  t:Show(); r:Show()
                else
                  icons.n = icons.n + 1
                  local t = iconAt(icons.n)
                  local path = Marks.ICONS[m.kind]
                  if t.path ~= path then t.path = path; t:SetTexture(path) end
                  t:SetSize(ICON, ICON)
                  t:ClearAllPoints(); t:SetPoint("CENTER", mw, "CENTER", x, y)
                  t:SetAlpha(a[idx] * iconA)
                  t:Show()
                end
              end
            end
          end
        end
        -- a name, for a mark with an icon: quest marks in the first pass, services in the second
        if names and a[idx] and m.kind ~= "objective" and (quest == (pass == 1)) and labels.n < Marks.MAX_LABELS and type(m.name) == "string" then
          local w = #m.name * Marks.CHAR / 2
          local top = py[idx] - ICON / 2 - 1
          if not crowded(px[idx], top, w) then
            boxes.n = boxes.n + 1
            boxes.x[boxes.n], boxes.y[boxes.n], boxes.w[boxes.n] = px[idx], top, w
            labels.n = labels.n + 1
            local fs = labelAt(labels.n)
            if fs.text ~= m.name then fs.text = m.name; fs:SetText(m.name) end
            local c = quest and Marks.QUEST_COLOR or Marks.SERVICE_COLOR
            fs:SetTextColor(c[1], c[2], c[3], 1)
            fs:ClearAllPoints(); fs:SetPoint("TOP", mw, "CENTER", px[idx], top)
            fs:SetAlpha(a[idx] * labelA)
            fs:Show()
          end
        end
      end
    end
  end
  trimTo(icons.tex, icons.n)
  trimTo(dots.tex, dots.n, dots.rim)
  trimTo(labels.fs, labels.n)
  -- Active destination beacon on the radar (clamped to radar ring when beyond view radius so the active quest / tracked node stays visible).
  local d = GN.Nav and GN.Nav.dest
  if d and d.map == map and GN.GoodXY(d.x, d.y) and iconA > 0 and (not GN.Beacon or GN.Beacon.On()) then
    local ax, ay = Radar.Project(d.x - wx, d.y - wy, scale)
    if ax then
      local dist = sqrt(ax * ax + ay * ay)
      local clamped = false
      if dist > R then
        ax, ay, clamped = ax * (R / dist), ay * (R / dist), true
      end
      if not Marks.activeRim then
        local ar = mw:CreateTexture(nil, "OVERLAY", nil, 5)
        ar:SetColorTexture(1, 0.85, 0.15, 0.95)
        ar:SetRotation(math.pi / 4)
        local ad = mw:CreateTexture(nil, "OVERLAY", nil, 6)
        ad:SetColorTexture(0.15, 0.92, 1, 1)
        ad:SetRotation(math.pi / 4)
        Marks.activeRim, Marks.activeDot = ar, ad
      end
      local sz = clamped and 10 or 12
      Marks.activeRim:SetSize(sz + 4, sz + 4)
      Marks.activeDot:SetSize(sz, sz)
      Marks.activeRim:ClearAllPoints(); Marks.activeRim:SetPoint("CENTER", mw, "CENTER", ax, ay)
      Marks.activeDot:ClearAllPoints(); Marks.activeDot:SetPoint("CENTER", mw, "CENTER", ax, ay)
      Marks.activeRim:SetAlpha(iconA); Marks.activeDot:SetAlpha(iconA)
      Marks.activeRim:Show(); Marks.activeDot:Show()
    end
  elseif Marks.activeRim then
    Marks.activeRim:Hide(); Marks.activeDot:Hide()
  end
end

-- Called by the radar every frame with where the player is: lays the marks out when due, and keeps the frame on the ground.
function Marks.Update(map, wx, wy, step, u)
  if not ensure() then return end
  acc = acc + (step or 0)
  local scale = Radar.Scale()
  local P = GN.Places
  local ver = P and P.Version() or 0
  if not at or at.map ~= map or at.scale ~= scale or at.ver ~= ver or at.ia ~= Radar.IconAlpha() or at.la ~= Radar.LabelAlpha() or acc >= Marks.EVERY or (at.x - wx) ^ 2 + (at.y - wy) ^ 2 > Marks.YARDS ^ 2 then
    acc = 0
    at = { map = map, x = wx, y = wy, scale = scale, ver = ver, ia = Radar.IconAlpha(), la = Radar.LabelAlpha() }
    paint(map, wx, wy, scale)
  end
  memo = Radar.Host.slide(mw, st, memo, wx, wy, u)
  if not mr:IsShown() then mr:Show() end
end

-- Takes every mark down (the radar is hidden or going).
function Marks.Hide()
  at, memo = nil, nil
  icons.n, dots.n, labels.n, shown = 0, 0, 0, 0
  if not mr then return end
  trimTo(icons.tex, 0)
  trimTo(dots.tex, 0, dots.rim)
  trimTo(labels.fs, 0)
  if Marks.activeRim then Marks.activeRim:Hide(); Marks.activeDot:Hide() end
  mr:Hide()
end

-- How many marks are drawn, how many of them are names (the tests and /gn info read it).
function Marks.Drawn() return shown, labels.n end
