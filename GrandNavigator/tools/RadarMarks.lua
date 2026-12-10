-- Grand Navigator radar marks: icons and short names on the radar for what GN.Places gives (quest givers you can take, turn-ins, quest objectives, services).
-- The marks hang from a frame of their own that slides with the map like the route does, so they stay on the ground between two layouts; they are laid out again
-- every Marks.EVERY seconds, after Marks.YARDS of walking, or when the zoom, the map or what Places knows changes. Icons keep their size at any zoom. The pictures are
-- the client's own (gossip and minimap tracking icons); an objective is a small gold diamond drawn from a colour, so it needs no picture.
-- Marks near the edge of the view fade out, so a name is never cut by the edge.

local GN = GrandNavigator
local Radar = GN.Radar
local sqrt, min, max = math.sqrt, math.min, math.max

local Marks = {}
Radar.Marks = Marks

Marks.ICON = 16           -- pixels: the side of an icon
Marks.DOT = 7             -- pixels: the side of an objective diamond
Marks.MAX_LABELS = 16     -- names drawn at once: the nearest marks'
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

local mw                      -- the frame the marks hang from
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
  mw = CreateFrame("Frame", nil, fr)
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

-- Lays the marks out around (wx, wy) on `map` in pixels from the middle of the view.
local function paint(map, wx, wy, scale)
  local P = GN.Places
  icons.n, dots.n, labels.n, shown = 0, 0, 0, 0
  st.ox, st.oy, st.scale = wx, wy, scale
  local size = Radar.Size()
  local R = size / 2 * Marks.EDGE
  local list = P and P.Near(map, wx, wy, R / scale) or {}
  local names = P and P.On("names")
  local ICON = Marks.ICON
  for _, m in ipairs(list) do
    local px, py = Radar.Project(m.x - wx, m.y - wy, scale)
    if px then
      local d = sqrt(px * px + py * py)
      if d <= R then
        local a = min(1, (R - d) / (R * 0.15))
        shown = shown + 1
        if m.kind == "objective" then
          dots.n = dots.n + 1
          local t, r = dotAt(dots.n)
          local s = Marks.DOT
          t:SetSize(s, s); r:SetSize(s + 3, s + 3)
          t:ClearAllPoints(); t:SetPoint("CENTER", mw, "CENTER", px, py)
          r:ClearAllPoints(); r:SetPoint("CENTER", mw, "CENTER", px, py)
          t:SetAlpha(a); r:SetAlpha(a)
          t:Show(); r:Show()
        else
          icons.n = icons.n + 1
          local t = iconAt(icons.n)
          local path = Marks.ICONS[m.kind]
          if t.path ~= path then t.path = path; t:SetTexture(path) end
          t:SetSize(ICON, ICON)
          t:ClearAllPoints(); t:SetPoint("CENTER", mw, "CENTER", px, py)
          t:SetAlpha(a)
          t:Show()
          if names and labels.n < Marks.MAX_LABELS and type(m.name) == "string" then
            labels.n = labels.n + 1
            local fs = labelAt(labels.n)
            if fs.text ~= m.name then fs.text = m.name; fs:SetText(m.name) end
            local c = (m.kind == "give" or m.kind == "turnin") and Marks.QUEST_COLOR or Marks.SERVICE_COLOR
            fs:SetTextColor(c[1], c[2], c[3], 1)
            fs:ClearAllPoints(); fs:SetPoint("TOP", mw, "CENTER", px, py - ICON / 2 - 1)
            fs:SetAlpha(a)
            fs:Show()
          end
        end
      end
    end
  end
  trimTo(icons.tex, icons.n)
  trimTo(dots.tex, dots.n, dots.rim)
  trimTo(labels.fs, labels.n)
end

-- Called by the radar every frame with where the player is: lays the marks out when due, and keeps the frame on the ground.
function Marks.Update(map, wx, wy, step, u)
  if not ensure() then return end
  acc = acc + (step or 0)
  local scale = Radar.Scale()
  local P = GN.Places
  local ver = P and P.Version() or 0
  if not at or at.map ~= map or at.scale ~= scale or at.ver ~= ver or acc >= Marks.EVERY or (at.x - wx) ^ 2 + (at.y - wy) ^ 2 > Marks.YARDS ^ 2 then
    acc = 0
    at = { map = map, x = wx, y = wy, scale = scale, ver = ver }
    paint(map, wx, wy, scale)
  end
  memo = Radar.Host.slide(mw, st, memo, wx, wy, u)
  if not mw:IsShown() then mw:Show() end
end

-- Takes every mark down (the radar is hidden or going).
function Marks.Hide()
  at, memo = nil, nil
  icons.n, dots.n, labels.n, shown = 0, 0, 0, 0
  if not mw then return end
  trimTo(icons.tex, 0)
  trimTo(dots.tex, 0, dots.rim)
  trimTo(labels.fs, 0)
  mw:Hide()
end

-- How many marks are drawn, how many of them are names (the tests and /gn info read it).
function Marks.Drawn() return shown, labels.n end
