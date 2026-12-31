-- How the addon looks: colours, sizes, fonts, and the parts every window is made of. Calls nothing of the game while it loads.
local _, ns = ...
local U = {}
ns.UI = U

-- Texts are 12 or larger: 11 is too small in the game.
local T = {
  -- the look of the comp tool's own website: flat dark panels, hairlines, one mint accent
  window = "131519", edge = "2f343d", rule = "22262d", field = "0b0c0f", current = "1b2b27",
  head = "eef0f3", label = "8a909c", accent = "58d6ae", white = "eef0f3", text = "c9ced6", number = "6b717c", grey = "8a909c", why = "afb5bf", amber = "ffb454", green = "58d6ae", red = "ff6b6b",
  -- fill at the top, how much darker the bottom is, edge, text
  button = {
    normal = { "1f232a", 0, "343a44", "eef0f3" },
    hover = { "2a2f38", 0, "4a515e", "ffffff" },
    pressed = { "16191e", 0, "4a515e", "eef0f3" },
    on = { "1d3a32", 0, "58d6ae", "eef0f3" },
    off = { "171a1f", 0, "262a31", "8a909c" },
  },
  alarm = {  -- a button that has to be pressed: amber, unlike the lit ones
    normal = { "3a2c12", 0, "ffb454", "eef0f3" },
    hover = { "4d3b1a", 0, "ffc67a", "ffffff" },
    pressed = { "2a200d", 0, "ffb454", "eef0f3" },
    on = { "3a2c12", 0, "ffb454", "eef0f3" },
    off = { "171a1f", 0, "262a31", "8a909c" },
  },
  arrow = {
    normal = { "1f232a", 0, "343a44", "afb5bf" },
    hover = { "2a2f38", 0, "4a515e", "ffffff" },
    pressed = { "16191e", 0, "4a515e", "eef0f3" },
  },
  title = 16, body = 14, small = 12,
  high = 26, low = 20,        -- a button, a small button
  room = 10, tight = 7,       -- left and right of the words of a button, of a small button
  fieldEdge = "6b717c",       -- a line to type in, a list
  picked = "10201c",          -- the ground of the big box that has the cursor
  gap = 6, pad = 12, icon = 14,
  row = 24,                   -- a player, a boss
  wide = 970, tall = 500,     -- the main window; it gets wider when its words need it
  bosses = 270, bar = 360, own = 280, tanks = 470,
}
U.T = T

local DIR, SLICE = "Interface\\AddOns\\SlowPatrolRaidTools\\textures\\", 3
local BODY = "Fonts\\ARIALN.TTF"  -- the game's own chat font; titles are in its standard font
local MIN, MAX = 0.8, 1.6
local windows, thin, boxes = {}, {}, {}
local size = 1

local function rgb(hex)
  local n = tonumber(hex, 16)
  return math.floor(n / 65536) / 255, math.floor(n / 256) % 256 / 255, n % 256 / 255
end

-- the turtle of the website. Left of the main window's title it takes LOGO_ROOM
U.LOGO = "Interface\\AddOns\\SlowPatrolRaidTools\\textures\\logo.tga"
U.LOGO_ROOM = ns.textures and 26 or 0

U.RGB = rgb
function U.Ink(text, hex) text:SetTextColor(rgb(hex)) end

-- every handler goes through here, so that an error reaches the chat, and then whatever normally gets it
function U.On(frame, event, fn)
  frame:SetScript(event, function(...)
    local ok, err = pcall(fn, ...)
    if ok then return end
    print("SlowPatrol: error in " .. event .. ": " .. tostring(err))
    return (geterrorhandler and geterrorhandler() or error)(err)
  end)
end

-- A call into a part the rest does not need (loot, the raid night). Missing or broken, it returns nothing: said once, and nothing else stops.
local told = {}
local function answer(ok, ...)
  if ok then return ... end
  local err = tostring((...))
  if told[err] then return end
  told[err] = true
  print("SlowPatrol: error in the loot part, the rest goes on: " .. err)
  if geterrorhandler then pcall(geterrorhandler(), err) end
end

function U.Try(part, name, ...)
  local fn = type(part) == "table" and part[name]
  if type(fn) == "function" then return answer(pcall(fn, ...)) end
end

-- the game's own, for a game that will not play the addon's file: the alarm clock, else the raid warning, else the map ping
local CHIMES = { { "ALARM_CLOCK_WARNING_3", 12889 }, { "RAID_WARNING", 8959 }, { "MAP_PING", 3175 } }

--- Plays Sounds/<name>.ogg on the master channel, which is heard with the sound effects off. -> true when the game says it plays,
--- "other" when only one of the game's own sounds would
function U.Sound(name)
  if SlowPatrolDB.sound == false then return end
  local own = type(PlaySoundFile) == "function"
  if own then
    local ok, plays = pcall(PlaySoundFile, "Interface\\AddOns\\SlowPatrolRaidTools\\Sounds\\" .. name .. ".ogg", "Master")
    if ok and plays then return true end
  end
  if type(PlaySound) ~= "function" then return end
  for _, c in ipairs(CHIMES) do
    local ok, plays = pcall(PlaySound, type(SOUNDKIT) == "table" and SOUNDKIT[c[1]] or c[2], "Master")
    if ok and plays ~= false then return own and "other" or true end
  end
end

-- The face of the words: the one chosen with /sp font, else the one the rest of the player's UI is in, so that the addon
-- does not stand out. EllesmereUI says which it uses; any other UI that restyles the game sets STANDARD_TEXT_FONT.
local face, faceName
local function shared() return LibStub and LibStub("LibSharedMedia-3.0", true) end

local function ours()
  local e = rawget(_G, "EllesmereUI")
  if type(e) == "table" and type(e.GetFontPath) == "function" then
    local ok, path = pcall(e.GetFontPath)
    if ok and type(path) == "string" and path ~= "" then return path end
  end
  return STANDARD_TEXT_FONT
end

function U.Font(thing, height)
  for _, path in ipairs({ face or false, ours() or false, BODY, "Fonts\\FRIZQT__.TTF" }) do
    if path then
      local ok, good = pcall(thing.SetFont, thing, path, height, "")
      if ok and good ~= false and thing:GetFont() then return end
    end
  end
end

-- /sp font: nil asks which it is; "auto" follows the UI again; a name is one of the fonts the installed addons share (LibSharedMedia).
-- Returns the name now in use, or nil plus the names there are. Words already drawn change at the next /reload.
function U.Face(name)
  if name == nil then return faceName or "auto" end
  if name == "auto" then face, faceName = nil, nil return "auto" end
  local media, names = shared(), {}
  if media then
    for _, n in ipairs(media:List("font")) do
      names[#names + 1] = n
      if n:lower() == name:lower() then face, faceName = media:Fetch("font", n), n return n end
    end
  end
  return nil, names
end

function U.Text(parent, height, hex, wrap, title)
  local t = parent:CreateFontString(nil, "OVERLAY")
  U.Font(t, height, title)
  U.Ink(t, hex)
  t:SetShadowColor(0, 0, 0, 1)
  t:SetShadowOffset(0, 0)
  t:SetJustifyH("LEFT")
  t:SetWordWrap(wrap or false)
  return t
end

-- how wide words are, whatever the text that shows them is cut to
local rulers = {}
-- "Sunday 27 December" of a moment; a night that runs past midnight is the evening's
function U.Day(t) return (date("%A %d %B", t - 6 * 3600):gsub(" 0", " ")) end

function U.Width(words, height, title)
  local key = height .. (title and "t" or "")
  if not rulers[key] then
    local f = CreateFrame("Frame", nil, UIParent)
    f:Hide()
    rulers[key] = U.Text(f, height, T.white, false, title)
  end
  rulers[key]:SetText(words or "")
  return math.ceil(rulers[key]:GetStringWidth() or 0)
end

function U.Solid(parent, hex, layer, sub)
  local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
  local r, g, b = rgb(hex)
  t:SetColorTexture(r, g, b, 1)
  return t
end

local function thinner(t)  -- one unit is less than a pixel on a small interface scale, and would come and go
  if not (PixelUtil and PixelUtil.SetHeight and PixelUtil.SetWidth) then return end
  if thin[t] == "SetHeight" then PixelUtil.SetHeight(t, 1, 1) else PixelUtil.SetWidth(t, 1, 1) end
end

-- a line of one pixel; the caller gives its two ends
function U.Line(parent, hex, upright, layer)
  local t = U.Solid(parent, hex, layer)
  thin[t] = upright and "SetWidth" or "SetHeight"
  t[thin[t]](t, 1)
  thinner(t)
  return t
end

local function texture(parent, file, layer, sub)
  local t = parent:CreateTexture(nil, layer, nil, sub or 0)
  t:SetTexture(DIR .. file .. ".tga")
  return t
end

-- a stretched texture of our own with corners that keep their size; nil without textures
local function sliced(parent, file, layer, sub)
  if not ns.textures then return nil end
  local t = texture(parent, file, layer, sub)
  if not t.SetTextureSliceMargins then
    t:Hide()
    return nil
  end
  t:SetTextureSliceMargins(SLICE, SLICE, SLICE, SLICE)
  t:SetAllPoints()
  return t
end

-- a filled box with an edge. Returns paint(fill, darker, edge); square: no round corners, never see-through
local function box(frame, square)
  local fill = not square and sliced(frame, "fill", "BACKGROUND")
  local shade = fill and sliced(frame, "shade", "BACKGROUND", 1)
  local edge = sliced(frame, square and "edge" or "line", "BORDER")
  local lines = {}
  if not fill then
    fill = U.Solid(frame, T.white, "BACKGROUND")
    fill:SetAllPoints()
  end
  for i, ends in ipairs(edge and {} or { { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
    lines[i] = U.Line(frame, T.white, i > 2, "BORDER")
    lines[i]:SetPoint(ends[1])
    lines[i]:SetPoint(ends[2])
  end
  frame.back = fill
  return function(fillHex, darker, edgeHex)
    local r, g, b = rgb(fillHex)
    fill:SetVertexColor(r, g, b, 1)
    if shade then shade:SetVertexColor(1, 1, 1, darker) end
    r, g, b = rgb(edgeHex)
    if edge then edge:SetVertexColor(r, g, b, 1) end
    for _, l in ipairs(lines) do l:SetVertexColor(r, g, b, 1) end
  end
end

-- ---------------------------------------------------------------- buttons

local function paint(b)
  local look = b.usable and (b.pressed and "pressed" or b.lit and "on" or b.over and "hover" or "normal") or "off"
  look = b.looks[look] or b.looks.normal
  b.paint(look[1], look[2], b.arrow and b.usable and (b.over or b.open) and T.accent or look[3])
  U.Ink(b.label, look[4])
  if b.arrow then  -- a list: the arrow turns while it is open
    local hex = not b.usable and T.grey or b.open and T.accent or T.text
    if ns.textures then
      b.arrow:SetTexture(DIR .. (b.open and "chevup" or "chevdown") .. ".tga")
      b.arrow:SetVertexColor(rgb(hex))
    else
      b.arrow:SetText(b.open and "^" or "v")
      U.Ink(b.arrow, hex)
    end
  end
  if b.picture then b.picture:SetVertexColor(rgb(look[4])) end
end

local buttons = {}
-- As wide as its words, and never narrower than its first ones: "Sent" does not move what stands next to "Whisper".
-- options: small; icon = a texture next to the words; glyph = a texture instead of words, plain = what shows without textures; looks
function U.Button(parent, words, onClick, options)
  local o = options or {}
  local b = CreateFrame("Button", nil, parent)
  local height, room = o.high or (o.small and T.low or T.high), o.small and T.tight or T.room
  b.looks, b.usable, b.glyph, b.paint = o.looks or T.button, true, o.glyph, box(b)
  b.label = U.Text(b, o.small and T.small or T.body, T.head)
  b.label:SetJustifyH("CENTER")
  b.label:SetPoint("CENTER", o.icon and ns.textures and (T.icon + 4) / 2 or 0, 0)
  b:SetFontString(b.label)
  if ns.textures and (o.icon or o.glyph) then
    b.picture = texture(b, o.icon or o.glyph, "ARTWORK")
    b.picture:SetSize(o.glyph and 10 or T.icon, o.glyph and 10 or T.icon)
    if o.glyph then b.picture:SetPoint("CENTER") else b.picture:SetPoint("RIGHT", b.label, "LEFT", -4, 0) end
  end
  local write = b.SetText
  function b:SetText(text)
    write(self, text)
    local width = 2 * room + math.ceil(self.label:GetStringWidth() or 0) + (o.icon and ns.textures and T.icon + 4 or 0)
    self.first = self.first or width
    self.need = o.glyph and height or math.max(width, self.first)
    self.tall = height
    self:SetSize(self.need, height)
  end
  b:SetText(o.glyph and (b.picture and "" or o.plain) or words)
  if onClick then U.On(b, "OnClick", onClick) end
  if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end  -- a grey button says why
  U.On(b, "OnEnter", function(self)
    self.over = true
    paint(self)
    local why = type(self.why) == "string" and self.why
    if not (why or self.tip) then return end
    U.Tip(self)
    GameTooltip:SetText(why or self.tip)
    if why and self.tip and GameTooltip.AddLine then GameTooltip:AddLine(self.tip) end
    GameTooltip:Show()
  end)
  U.On(b, "OnLeave", function(self)
    self.over, self.pressed = false, false
    paint(self)
    GameTooltip:Hide()
  end)
  U.On(b, "OnMouseDown", function(self) self.pressed = true paint(self) end)
  U.On(b, "OnMouseUp", function(self) self.pressed = false paint(self) end)
  paint(b)
  buttons[#buttons + 1] = b
  return b
end

-- the tooltip of one of our own things, on the screen: above it (under it in the upper part of the screen), towards the middle
function U.Tip(owner)
  local x, y = nil, nil
  if owner.GetCenter then x, y = owner:GetCenter() end
  if not (x and y and GameTooltip.ClearAllPoints and UIParent.GetWidth) then return GameTooltip:SetOwner(owner, "ANCHOR_TOP") end
  local scale = (owner.GetEffectiveScale and owner:GetEffectiveScale() or 1) / (UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1)
  local side = x * scale > UIParent:GetWidth() / 2 and "RIGHT" or "LEFT"
  local under = y * scale > UIParent:GetHeight() * 0.6
  GameTooltip:SetOwner(owner, "ANCHOR_NONE")
  GameTooltip:ClearAllPoints()
  GameTooltip:SetPoint((under and "TOP" or "BOTTOM") .. side, owner, (under and "BOTTOM" or "TOP") .. side, 0, under and -4 or 4)
end

-- every button there is: the tour's ring keeps clear of the ones beside it
function U.Buttons() return buttons end

U.Box = box

-- why: the reason a button cannot be used now (true: no words for it); lit: it stands out
function U.Able(b, why, lit)
  b.why, b.usable, b.lit = why, not why, lit and not why
  if why then b.pressed = false end
  b:SetEnabled(not why)
  paint(b)
end

-- A button that opens a list to choose from: its words at the left, cut before a thin line, the arrow in a part of its own.
local ARROW = 24
function U.Drop(b)
  b.divider = U.Line(b, T.button.normal[3], true, "ARTWORK")
  b.divider:SetPoint("TOPLEFT", b, "TOPRIGHT", -ARROW, -1)
  b.divider:SetPoint("BOTTOMLEFT", b, "BOTTOMRIGHT", -ARROW, 1)
  b.arrow = ns.textures and b:CreateTexture(nil, "ARTWORK") or U.Text(b, T.small, T.text)
  if ns.textures then b.arrow:SetSize(10, 10) end
  b.arrow:SetPoint("CENTER", b, "RIGHT", -ARROW / 2, 0)
  b.label:ClearAllPoints()
  b.label:SetPoint("LEFT", T.tight, 0)
  b.label:SetPoint("RIGHT", -ARROW - 4, 0)
  b.label:SetHeight(T.body + 3)
  b.label:SetJustifyH("LEFT")
  local write = b.SetText  -- room for the words and the arrow's part; never narrower than before
  function b:SetText(text)
    write(self, text)
    local width = U.Width(text, T.body) + T.tight + 4 + ARROW
    self.need = math.max(width, self.wide or 0)
    self.wide = self.need
    self:SetSize(self.need, self.tall)
  end
  b:SetText(b:GetText())
  U.On(CreateFrame("Frame", nil, b), "OnHide", function() U.Unchoose(b) end)  -- its list goes with its window
  paint(b)
  return b
end

function U.Close(parent, onClick)
  local b = U.Button(parent, nil, onClick, { small = true, glyph = "close", plain = "x" })
  b:SetPoint("TOPRIGHT", -8, -8)
  return b
end

-- Buttons next to each other from a corner. width: spread them over it; same: all as wide as the widest. Returns the room they need.
function U.Row(buttons, corner, x, y, width, same)
  local need, most, step = 0, 0, corner:find("RIGHT") and -1 or 1
  for _, b in ipairs(buttons) do most = math.max(most, b.need) end
  for _, b in ipairs(buttons) do need = need + (same and most or b.need) end
  need = need + T.gap * (#buttons - 1)
  local more = width and math.max(0, (width - need) / #buttons) or 0
  for _, b in ipairs(buttons) do
    local w = (same and most or b.need) + more
    b:SetWidth(w)
    b.given = w
    b:SetPoint(corner, x, y)
    x = x + step * (w + T.gap)
  end
  return need
end

-- Buttons on as many lines as they need, at the bottom of a frame, the first line on top. corner: "BOTTOMLEFT" or "BOTTOMRIGHT".
-- Returns the number of lines
function U.Stack(buttons, frame, width, corner)
  local lines, now, wide = {}, {}, 0
  for _, b in ipairs(buttons) do
    if #now > 0 and wide + T.gap + b.need > width then lines[#lines + 1], now, wide = now, {}, 0 end
    now[#now + 1], wide = b, wide + (#now > 0 and T.gap or 0) + b.need
  end
  if #now > 0 then lines[#lines + 1] = now end
  corner = corner or "BOTTOMLEFT"
  local right = corner == "BOTTOMRIGHT"
  for k, line in ipairs(lines) do
    local x, y = T.pad, 10 + (#lines - k) * (T.high + 4)
    for i = 1, #line do
      local b = line[right and #line + 1 - i or i]
      b:ClearAllPoints()
      b:SetSize(b.need, T.high)
      b:SetPoint(corner, frame, corner, right and -x or x, y)
      x = x + b.need + T.gap
    end
  end
  return #lines
end

-- Buttons from x and y (down from the top) on, back at left on a next line where they would pass right. Returns the y under them.
function U.Wrap(buttons, left, x, y, right)
  local tall = 0
  for _, b in ipairs(buttons) do
    tall = b.tall
    if x > left and x + b.need > right then x, y = left, y + tall + 4 end
    b:SetPoint("TOPLEFT", x, -y)
    x = x + b.need + T.gap
  end
  return y + tall
end

-- one line to type in; hide and show its holder
function U.Field(parent)
  local holder = CreateFrame("Frame", nil, parent)
  box(holder)(T.field, 0, T.fieldEdge)
  local e = CreateFrame("EditBox", nil, holder)
  e.holder = holder
  e:SetPoint("TOPLEFT", 8, 0)
  e:SetPoint("BOTTOMRIGHT", -8, 0)
  U.Font(e, T.body)
  e:SetTextColor(rgb(T.white))
  e:SetAutoFocus(false)
  return e
end

-- the frame round the big paste and copy box. With the cursor: another ground and the accent, twice as wide
function U.BoxFrame(parent)
  local f = CreateFrame("Frame", nil, parent)
  local ground, lines = U.Solid(f, T.field, "BACKGROUND"), {}
  ground:SetAllPoints()
  for i, ends in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
    lines[i] = U.Solid(f, T.fieldEdge, "BORDER")
    lines[i]:SetPoint(ends[1])
    lines[i]:SetPoint(ends[2])
  end
  boxes[#boxes + 1] = f
  function f:Picked(on)
    self.on = on
    ground:SetColorTexture(rgb(on and T.picked or T.field))
    for i, line in ipairs(lines) do
      local set, wide = i > 2 and "SetWidth" or "SetHeight", on and 2 or 1
      line:SetColorTexture(rgb(on and T.accent or T.fieldEdge))
      line[set](line, wide)
      if PixelUtil and PixelUtil[set] then PixelUtil[set](line, wide, wide) end  -- never under its pixels on a small scale
    end
  end
  f:Picked(false)
  return f
end

-- ---------------------------------------------------------------- windows

-- the place is kept in the units of the screen, so that it does not depend on the size
local function place(w)
  local pos, k = w.store[w.key], size
  w:ClearAllPoints()
  if type(pos) == "table" and type(pos.point) == "string" and type(pos.rel) == "string" and type(pos.x) == "number" and type(pos.y) == "number" then
    w:SetPoint(pos.point, UIParent, pos.rel, pos.x / k, pos.y / k)
  elseif w.by and type(_G[w.by]) == "table" and _G[w.by]:IsShown() then  -- belongs to a window of the game: under it
    w:SetPoint("TOPLEFT", _G[w.by], "BOTTOMLEFT", 0, -4)
  elseif w.x then
    w:SetPoint(w.at, UIParent, w.at, w.x / k, w.y / k)
  else
    w:SetPoint(w.at)
  end
end

U.Place = place
function U.Windows() return windows end

-- ---- no window on another one: each opens in its own place, or in the nearest free one beside or under it

local APART = 4

-- left, bottom, width, height in the units of the screen; nil: the game does not say (yet)
local function area(w)
  if not (w.GetLeft and UIParent.GetWidth) then return end
  local left, bottom, wide, high = w:GetLeft(), w:GetBottom(), w:GetWidth(), w:GetHeight()
  if not (left and bottom) or wide == 0 or high == 0 then return end
  local k = w:GetEffectiveScale() / UIParent:GetEffectiveScale()
  return { left * k, bottom * k, wide * k, high * k }, k
end

-- questions and lists (w.popup) open where they are meant to; a list (w.over) and the tour's ring are nothing to keep clear of
local function counts(w) return not (w.popup or w.over) end
local function inTheWay(w) return not (w.over or w.popup == "last") end

-- ---- layers
-- What opens comes to the front of its layer; votes are a layer above the rest. The addon never covers these windows of the game: one of ours that
-- lies over them goes behind until they close. It is not moved: nothing jumps in the middle of a trade.
local GAME, hooked = { "TradeFrame", "LootFrame", "StaticPopup1", "StaticPopup2", "StaticPopup3", "StaticPopup4" }, {}

local function gameAreas()
  local out = {}
  for _, name in ipairs(GAME) do
    local f = _G[name]
    local r = type(f) == "table" and f.IsShown and f:IsShown() and area(f)
    if r then out[#out + 1] = r end
  end
  return out
end

local function layer(w, areas)
  local at = w:IsShown() and area(w)
  local behind = false
  for _, r in ipairs(at and areas or {}) do
    behind = behind or at[1] < r[1] + r[3] - 0.5 and r[1] < at[1] + at[3] - 0.5 and at[2] < r[2] + r[4] - 0.5 and r[2] < at[2] + at[4] - 0.5
  end
  if behind == (w.behind or false) then return end
  w.behind = behind
  w:SetFrameStrata(behind and "LOW" or w.strata_)
end

local function layers()
  local areas = gameAreas()
  for _, w in ipairs(windows) do layer(w, areas) end
end

local function watchGame()
  for _, name in ipairs(GAME) do
    local f = _G[name]
    if not hooked[name] and type(f) == "table" and f.HookScript then
      hooked[name] = true
      f:HookScript("OnShow", function()
        layers()
        C_Timer.After(0, layers)  -- the game may give it its place only after showing it
      end)
      f:HookScript("OnHide", layers)
    end
  end
end

-- a place the player chose by dragging is his: only what belongs to a window of the game still makes room there
function U.Clear(w)
  if not counts(w) or w.store[w.key] and not w.by then return end
  local at, k = area(w)
  if not at then return end
  local others = {}
  for _, o in ipairs(windows) do
    local r = o ~= w and inTheWay(o) and o:IsShown() and (not o.IsVisible or o:IsVisible()) and area(o)
    if r then others[#others + 1] = r end
  end
  if w.by then
    for _, r in ipairs(gameAreas()) do others[#others + 1] = r end
  end
  local wide, high = at[3], at[4]
  local function free(x, y)
    if x < -0.5 or y < -0.5 or x + wide > UIParent:GetWidth() + 0.5 or y + high > UIParent:GetHeight() + 0.5 then return false end
    for _, r in ipairs(others) do
      if x < r[1] + r[3] - 0.5 and r[1] < x + wide - 0.5 and y < r[2] + r[4] - 0.5 and r[2] < y + high - 0.5 then return false end
    end
    return true
  end
  if free(at[1], at[2]) then return end
  local xs, ys = { at[1] }, { at[2] }
  for _, r in ipairs(others) do
    for _, x in ipairs({ r[1], r[1] + r[3] + APART, r[1] - wide - APART }) do xs[#xs + 1] = x end
    for _, y in ipairs({ r[2] + r[4] - high, r[2] - high - APART }) do ys[#ys + 1] = y end  -- level with its top, or under it
  end
  local best, bx, by
  for _, x in ipairs(xs) do
    for _, y in ipairs(ys) do
      local far = (x - at[1]) ^ 2 + (y - at[2]) ^ 2
      if (not best or far < best) and free(x, y) then best, bx, by = far, x, y end
    end
  end
  if not best then return end  -- no room for it at all: its own place, in front
  w.displaced = true
  w:ClearAllPoints()
  w:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", bx / k, by / k)
end

-- every window back to its own place: what was dragged is forgotten
function U.PutBack()
  for _, store in ipairs({ SlowPatrolDB, type(SlowPatrolDB.raid) == "table" and SlowPatrolDB.raid or nil }) do
    for key, pos in pairs(store) do
      if type(pos) == "table" and pos.point and pos.rel then store[key] = nil end
    end
  end
  for _, w in ipairs(windows) do
    if counts(w) then place(w) end
  end
  for _, w in ipairs(windows) do
    if counts(w) and w:IsShown() then U.Clear(w) end
  end
end

-- a mint edge for two seconds: here it is. secs: longer, and the window itself lights up too: what it says is new
function U.Flash(w, secs)
  if not w.flash then
    w.flash = {}
    for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
      local l = U.Solid(w, T.accent, "OVERLAY")
      l:SetPoint(side[1])
      l:SetPoint(side[2])
      if i < 3 then l:SetHeight(2) else l:SetWidth(2) end
      w.flash[i] = l
    end
  end
  if secs and not w.flash[5] then
    w.flash[5] = U.Solid(w, T.accent, "BACKGROUND", 2)
    w.flash[5]:SetAllPoints()
    w.flash[5]:SetAlpha(0.1)  -- more, and the grey words are too weak on it
  end
  w.flashed = (w.flashed or 0) + 1
  local now = w.flashed
  for i, l in ipairs(w.flash) do
    if i < 5 or secs then l:Show() end
  end
  C_Timer.After(secs or 2, function()
    if w.flashed ~= now then return end
    for _, l in ipairs(w.flash) do l:Hide() end
  end)
end

-- a window is moved off the others when it opens and when it grows; while it is being dragged or sized it is left alone
local function watched(w)
  local show, hide, size_ = w.Show, w.Hide, w.SetSize
  local wide, high  -- a repaint that sets the same size moves nothing
  function w:Show()
    show(self)
    if self.placed then return end
    self.placed = true
    if counts(self) then
      place(self)
      U.Clear(self)
    end
    if self.Raise then self:Raise() end  -- the game brings a window to the front only when it is clicked
    layer(self, gameAreas())
  end
  function w:Hide()
    self.placed = nil
    hide(self)
  end
  function w:SetSize(x, y)
    size_(self, x, y)
    if x == wide and y == high then return end
    wide, high = x, y
    if self.placed and not (self.sizing or self.moving) then
      if not self.still then U.Clear(self) end  -- still: it grows where it stands
      layer(self, gameAreas())
    end
  end
end

-- where a window stands now is its place from here on
function U.Keep(w)
  local point, _, rel, left, up = w:GetPoint()
  w.store[w.key] = { point = point, rel = rel, x = left * size, y = up * size }
end

local listen  -- the one hook that brings a clicked window to the front; set up with the first window

-- a window you can drag; its place is kept in store[key]
function U.Window(name, store, key, strata, at, x, y)
  if strata == "HIGH" then strata = "DIALOG" end  -- one layer for every ordinary window: a click can bring any of them over any other
  local w = CreateFrame("Frame", name, UIParent)
  w.raises = true
  w.store, w.key, w.at, w.x, w.y = store, key, at, x, y
  w.named = name
  windows[#windows + 1] = w
  w:SetScale(size)
  place(w)
  watched(w)
  w.strata_ = strata
  watchGame()
  w:SetFrameStrata(strata)
  w:SetToplevel(true)
  w:SetClampedToScreen(true)
  w:EnableMouse(true)
  w:SetMovable(true)
  w:RegisterForDrag("LeftButton")
  U.On(w, "OnDragStart", function(self)
    if self.dragged then self.dragged() end  -- from the start: what moves a window by itself must leave it alone now
    self.moving = true
    self:StartMoving()
  end)
  U.On(w, "OnDragStop", function(self)
    self:StopMovingOrSizing()
    self.moving = nil
    if self.still then  -- it grows at its lower end: its place is its top left corner, whatever anchor the game chose
      local left, top = self:GetLeft(), self:GetTop()
      if left and top then
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
      end
    end
    U.Keep(self)
    layer(self, gameAreas())
  end)
  box(w, true)(T.window, 0, T.edge)
  listen()
  return w
end

-- Escape, as other addons have it: an open list or question (w.popup) closes first, by itself; then one press closes every
-- look-up window at once, so that the next opens the game menu. The votes, the loot window, the groups warning and the tour's callout ("last")
-- never close with it. The game itself closes everything in UISpecialFrames at once, so only an empty frame is in there: it is up while a
-- window that Escape closes is
local open, catcher, told = {}, nil, {}

-- -> what gets the window back, the first time only
local function shut(w)
  if w.shut then w.shut() else w:Hide() end  -- shut: a window that is painted again would otherwise come back
  local again = w.again
  if type(again) == "function" then again = again(w) end
  if again and not told[again] then
    told[again] = true
    return again
  end
end

local function tellAgain(all)
  if all[1] then print("SlowPatrol: " .. table.concat(all, ", ") .. (#all == 1 and " opens it again." or " open them again.")) end
end

-- closes a window for the player; the first time it says how to get it back (w.again: a command, or a function that gives one or nil)
function U.Shut(w) tellAgain({ shut(w) }) end

local function escaped()
  for i = #open, 1, -1 do
    if open[i].popup then
      U.Shut(open[i])
      if #open > 0 then catcher:Show() end
      return
    end
  end
  local all = {}
  for _, w in ipairs({ unpack(open) }) do all[#all + 1] = shut(w) end
  tellAgain(all)
end

-- the window the mouse is on: what the game says is under it, or its window round it (w.raises: also the test list's own)
local STRATA = { LOW = 1, MEDIUM = 2, HIGH = 3, DIALOG = 4, FULLSCREEN = 5, FULLSCREEN_DIALOG = 6 }
local function under()
  local f
  if GetMouseFoci then f = (GetMouseFoci() or {})[1] elseif GetMouseFocus then f = GetMouseFocus() end
  if f then
    while type(f) == "table" and not (f.IsForbidden and f:IsForbidden()) do
      if f.raises then return f end
      f = f.GetParent and f:GetParent()
    end
    return
  end
  local best, high  -- a game that says neither: the highest of those under the mouse
  for _, w in ipairs(windows) do
    if w:IsShown() and w:IsMouseOver() then
      local at = (STRATA[w.behind and "LOW" or w.strata_] or 0) * 100000 + (w.GetFrameLevel and w:GetFrameLevel() or 0)
      if not high or at >= high then best, high = w, at end
    end
  end
  return best
end

local function clicked()  -- the window under the mouse comes to the front, and is the one Escape closes
  local w = under()
  if not w then return end
  if w.Raise and w.raises then w:Raise() end
  for i = #open, 1, -1 do
    if open[i] == w then return table.insert(open, table.remove(open, i)) end
  end
end

function listen()
  if U.mouse then return end
  U.mouse = CreateFrame("Frame", nil, UIParent)
  U.On(U.mouse, "OnEvent", clicked)
  pcall(U.mouse.RegisterEvent, U.mouse, "GLOBAL_MOUSE_DOWN")  -- without it SetToplevel still raises within the layer
end

function U.Escape(w, popup)
  w.popup = popup
  if popup == "last" then return end  -- the tour's callout: Escape leaves it
  if popup == true and w.strata_ == "DIALOG" then  -- a question or a list: over every ordinary window, and over the votes
    w.strata_ = "FULLSCREEN_DIALOG"
    w:SetFrameStrata(w.strata_)
  end
  if not catcher then
    catcher = CreateFrame("Frame", "SlowPatrolEscape", UIParent)
    catcher:Hide()
    tinsert(UISpecialFrames, "SlowPatrolEscape")
    U.On(catcher, "OnHide", function()
      if catcher:IsShown() or #open == 0 then return end  -- the whole screen was hidden, or the last window closed
      escaped()
    end)
  end
  local watch = CreateFrame("Frame", nil, w)  -- notices the window, whatever scripts the window has itself
  U.On(watch, "OnShow", function()
    for _, x in ipairs(open) do
      if x == w then return end
    end
    open[#open + 1] = w
    catcher:Show()
  end)
  U.On(watch, "OnHide", function()
    if w:IsShown() then return end  -- the whole screen was hidden: the window is still open
    for i = #open, 1, -1 do
      if open[i] == w then table.remove(open, i) end
    end
    if #open == 0 then catcher:Hide() end
  end)
end

-- ---------------------------------------------------------------- choosing

-- the list to choose from. options: {{words, value}}, up to fifteen in a column (fewer on a small screen). Picking closes it, and so do
-- a click anywhere else, Escape and pressing the button that opened it; no Cancel. The choice that is on now has a bar before it: current, or the words of that button
local chooser
-- what the window that runs the loot and the raid night is called; the main window's page stays "Loot"
U.RAIDWIN = "Raid control"

-- words cut to a width, with dots; the letters of a name are never split
function U.Fit(words, wide, height)
  words = words or ""
  if U.Width(words, height or T.body) <= wide then return words end
  local letters = {}
  for c in words:gmatch("[%z\1-\127\194-\244][\128-\191]*") do letters[#letters + 1] = c end
  while #letters > 1 do
    letters[#letters] = nil
    local cut = table.concat(letters) .. "..."
    if U.Width(cut, height or T.body) <= wide then return cut end
  end
  return words
end

-- anchor: only the list of that button
function U.Unchoose(anchor) if chooser and (not anchor or chooser.anchor == anchor) then chooser:Hide() end end

local function opened(anchor, on)
  if anchor and anchor.arrow then
    anchor.open = on
    paint(anchor)
  end
end

-- the room over and under a button on the screen; nil: the game does not say where it is
local function around(anchor)
  local top = anchor.GetTop and anchor:GetTop()
  if not (top and UIParent.GetHeight) then return nil end
  local a = anchor:GetEffectiveScale()
  return UIParent:GetHeight() * UIParent:GetEffectiveScale() - top * a, (anchor:GetBottom() or 0) * a
end

-- over the button; under it when it does not fit over and there is more room under; to the left when it would leave the screen at the right
local function beside(anchor, wide, high)
  local under, left = false, false
  local above, below = around(anchor)
  if above then
    local a, c = anchor:GetEffectiveScale(), chooser:GetEffectiveScale()
    under = above < (high + 2) * c and below > above
    left = (anchor:GetLeft() or 0) * a + wide * c > UIParent:GetWidth() * UIParent:GetEffectiveScale()
  end
  local x = left and "RIGHT" or "LEFT"
  chooser:ClearAllPoints()
  chooser:SetPoint((under and "TOP" or "BOTTOM") .. x, anchor, (under and "BOTTOM" or "TOP") .. x, 0, under and -2 or 2)
end

function U.Choose(anchor, options, onPick, current, heading)
  if chooser and chooser:IsShown() and chooser.anchor == anchor then return chooser:Hide() end
  current = current or anchor.GetText and anchor:GetText()
  if not chooser then
    chooser = U.Window("SlowPatrolChoose", SlowPatrolDB, "lootChoose", "FULLSCREEN_DIALOG", "TOPLEFT", 0, 0)
    chooser:Hide()
    U.Escape(chooser, true)
    chooser.over = true
    chooser.buttons = {}
    U.On(CreateFrame("Frame", nil, chooser), "OnHide", function() opened(chooser.anchor, false) end)
    U.On(chooser, "OnEvent", function(self)
      if self:IsShown() and not self:IsMouseOver() and not self.anchor:IsMouseOver() then self:Hide() end
    end)
    pcall(chooser.RegisterEvent, chooser, "GLOBAL_MOUSE_DOWN")
  end
  opened(chooser.anchor, false)
  chooser.anchor = anchor
  local wide, n = 120, #options
  if heading then wide = math.max(wide, U.Width(heading, T.small)) end
  local top = heading and 18 or 0
  if heading and not chooser.heading then
    chooser.heading = U.Text(chooser, T.small, T.label)
    chooser.heading:SetPoint("TOPLEFT", 8, -8)
  end
  if chooser.heading then chooser.heading:SetText(heading or "") end
  for _, o in ipairs(options) do wide = math.max(wide, U.Width(o[1], T.body) + 2 * T.room) end
  local most = 15
  local above, below = around(anchor)
  if above then  -- so many that the list fits on the roomier side of the button
    local fit = math.floor((math.max(above, below) / chooser:GetEffectiveScale() - 16) / (T.high + 2))
    most = math.max(1, math.min(most, fit))
  end
  local cols, rows = math.max(1, math.ceil(n / most)), math.min(n, most)
  for i, o in ipairs(options) do
    local b = chooser.buttons[i]
    if not b then
      b = U.Button(chooser, o[1], function(self)
        chooser:Hide()
        if self.pick then self.pick(self.value) end
      end)
      b.on = U.Solid(b, T.accent, "OVERLAY")
      b.on:SetPoint("TOPLEFT", 3, -4)
      b.on:SetSize(4, T.high - 8)
      chooser.buttons[i] = b
    end
    b:SetText(o[1])
    b.value, b.pick = o[2], onPick
    b:ClearAllPoints()
    b:SetSize(wide, T.high)
    b:SetPoint("TOPLEFT", 8 + math.floor((i - 1) / most) * (wide + 4), -8 - top - (i - 1) % most * (T.high + 2))
    if o[1] == current then b.on:Show() else b.on:Hide() end
    b:Show()
  end
  for i = #options + 1, #chooser.buttons do chooser.buttons[i]:Hide() end
  local w, h = 16 + cols * (wide + 4) - 4, 14 + top + rows * (T.high + 2)
  chooser:SetSize(w, h)
  beside(anchor, w, h)
  chooser:Show()
  opened(anchor, true)
end

local PAGE = 29  -- choices in one list; a longer one goes on behind "More..."
local function paged(anchor, options, pick, from, current)
  local shown = {}
  for i = from, math.min(#options, from + PAGE - 1) do shown[#shown + 1] = options[i] end
  if #options > PAGE then shown[#shown + 1] = { "More...", "more" } end
  U.Choose(anchor, shown, function(v)
    if v == "more" and #options > PAGE then return paged(anchor, options, pick, from + PAGE > #options and 1 or from + PAGE, current) end
    pick(v)
  end, current)
end

-- One option: its name, a list with every choice, and a line that says what the choice does or what the others are.
-- room: how wide the line may be. :Set(words of the choice, line), :Able(why) greys the list and says why in the line
local NAME, LIST = 190, 270
U.OPTION = NAME + 12 + LIST + 12  -- where the line starts
U.OPTION_BUTTON = NAME + 12  -- and the button
function U.Option(parent, name, x, y, room, choices, pick)
  local o = {}
  o.name = U.Text(parent, T.body, T.label, true)  -- a long name takes a second line
  o.name:SetPoint("TOPLEFT", x, -y - 5)
  o.name:SetWidth(NAME)
  o.name:SetText(name)
  o.button = U.Button(parent, "-", function(self)
    local out = {}
    for i, c in ipairs(choices()) do out[i] = { c[1], c[2] } end
    paged(self, out, pick, 1)
  end)
  U.Drop(o.button)
  o.button:SetPoint("TOPLEFT", x + NAME + 12, -y)
  o.line = U.Text(parent, T.small, T.why, true)
  o.line:SetPoint("TOPLEFT", x + U.OPTION, -y - 2)
  o.line:SetWidth(room)
  function o:Set(words, line)
    self.button:SetText(words)
    self.button:SetSize(LIST, T.high)
    self.words = line or ""
    self.line:SetText(self.words)
  end
  function o:Able(why)
    U.Able(self.button, why)
    self.line:SetText(type(why) == "string" and why .. (why:find("%.$") and "" or ".") or self.words)
  end
  return o
end

-- a scroll frame in the addon's own look: its bar is there only while there is more than fits; the wheel and dragging the bar move it
function U.Scroll(parent)
  local s = CreateFrame("ScrollFrame", nil, parent)
  local bar = CreateFrame("Slider", nil, s)
  bar:SetPoint("TOPLEFT", s, "TOPRIGHT", 2, 0)
  bar:SetPoint("BOTTOMLEFT", s, "BOTTOMRIGHT", 2, 0)
  bar:SetWidth(16)
  bar:SetOrientation("VERTICAL")
  local track, thumb = U.Solid(bar, T.rule, "BACKGROUND"), U.Solid(bar, T.fieldEdge)
  track:SetPoint("TOP")
  track:SetPoint("BOTTOM")
  track:SetWidth(2)
  thumb:SetSize(8, 32)
  bar:SetThumbTexture(thumb)
  bar:SetMinMaxValues(0, 0)
  bar:SetValue(0)
  bar:Hide()
  U.On(bar, "OnValueChanged", function(_, v) s:SetVerticalScroll(v) end)
  U.On(s, "OnScrollRangeChanged", function(_, _, range)
    range = range or 0
    bar:SetMinMaxValues(0, range)  -- which also brings a value past the end back
    if range > 2 then bar:Show() else bar:Hide() s:SetVerticalScroll(0) end
  end)
  s:EnableMouseWheel(true)
  U.On(s, "OnMouseWheel", function(_, delta) if bar:IsShown() then bar:SetValue(bar:GetValue() - delta * (s.step or 40)) end end)
  s.bar = bar
  return s
end

-- ---------------------------------------------------------------- windows the player can make larger

local GRIP = 30
local grips = {}  -- the windows that have one

local function screen()
  return (UIParent.GetWidth and UIParent:GetWidth() or 99999) / size, (UIParent.GetHeight and UIParent:GetHeight() or 99999) / size
end

U.Screen = screen  -- in the windows' own units

local function saved(w)
  local s, least = w.store[w.key .. "Size"], w.sizer.o.least
  if type(s) == "table" and type(s.w) == "number" and type(s.h) == "number" and s.w >= least[1] and s.h >= least[2] then return s end
end

-- the size to draw now: the chosen one or the first, never over the screen, never under the least; the words of an open page win
function U.SizeOf(w)
  local o, s = w.sizer.o, saved(w)
  local sw, sh = screen()
  local wide = math.max(o.least[1], math.min(s and s.w or o.first[1], sw))
  local high = math.max(o.least[2], math.min(s and s.h or o.first[2], sh))
  if o.need then wide = math.max(wide, o.need()) end
  return wide, high
end

local function fit(w)
  local left, top = w.placed and w:GetLeft(), w.placed and w:GetTop()
  if left and top and w:GetPoint() ~= "TOPLEFT" then  -- hung from its top left corner, so that only the other edges move
    w:ClearAllPoints()
    w:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
  end
  w.sizer.o.apply(U.SizeOf(w))
end

-- what letting go of the grip does; wide nil: the width was not dragged, the chosen one stays
function U.Resize(w, wide, high, tall)  -- tall: the height was dragged, not only kept
  local o, was = w.sizer.o, saved(w)
  local sw, sh = screen()
  local wide_ = wide
  wide = wide or was and was.w or o.first[1]
  w.store[w.key .. "Size"] = { w = math.floor(math.max(o.least[1], math.min(wide, sw)) + .5), h = math.floor(math.max(o.least[2], math.min(high, sh)) + .5) }
  if o.note then o.note(w.store[w.key .. "Size"], was, wide_ ~= nil, tall) end  -- what else the window keeps with its size
  fit(w)
end

function U.Sized()
  for _, w in ipairs(grips) do
    if w.store[w.key .. "Size"] ~= nil or w.sizer.o.sized and w.sizer.o.sized() then return true end
  end
  return false
end

function U.FirstSizes()
  for _, w in ipairs(grips) do
    w.store[w.key .. "Size"] = nil
    if w.sizer.o.clear then w.sizer.o.clear() end
    fit(w)
  end
end

-- ends a drag, also one that is cut short
function U.GripStop(w)
  local g = w.sizer
  if not (g and g.from) then return end
  local from = g.from
  g.from, w.sizing = nil, nil
  g:SetScript("OnUpdate", nil)
  local wide, high = w:GetWidth(), w:GetHeight()
  g.paint()
  -- a click without dragging: no size, no place. Away and back is one only for a window that has not changed with it
  if wide == from[1] and high == from[2] and not (g.o.changed and g.o.changed()) then return end
  U.Keep(w)  -- it hangs from its top left corner since the mouse went down
  U.Resize(w, wide ~= from[1] and wide or nil, high, high ~= from[2])
end

-- The window's size is worked out from how far the cursor went: the game's own sizing let a window that hung from
-- its middle run away from the mouse.
local function drag(w)
  local g = w.sizer
  local from, o = g.from, g.o
  if not from then return end
  if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then return U.GripStop(w) end
  local x, y = GetCursorPosition()
  if not from.moved and x == from.x and y == from.y then return end  -- a click: a size over the screen's is not cut to it
  from.moved = true
  local k = w:GetEffectiveScale()
  local wide = math.max(from.least, math.min(from[1] + (x - from.x) / k, from.wide))
  local high = math.max(o.least[2], math.min(from[2] + (from.y - y) / k, from.high))
  wide, high = math.floor(wide + .5), math.floor(high + .5)
  if wide == w:GetWidth() and high == w:GetHeight() then return end
  w:SetSize(wide, high)
  if o.follow then U.Try(U, "Follow", o, wide, high) end  -- parts whose sizes are worked out follow the mouse
end

-- o: first, least = {wide, high}; still: never moved off others when its size changes; apply(wide, high) sets the size and places the parts; need(): the least width now
function U.Grip(w, o)
  local g = CreateFrame("Frame", nil, w)
  w.sizer, g.o = g, o
  grips[#grips + 1] = w
  if o.still then w.still = true end  -- it grows where it stands and pushes no other
  g:SetSize(GRIP, GRIP)
  g:SetPoint("BOTTOMRIGHT")
  if g.SetFrameLevel and w.GetFrameLevel then g:SetFrameLevel(w:GetFrameLevel() + 10) end
  g:EnableMouse(true)
  local mark = CreateFrame("Frame", nil, g)  -- six squares of 4, gaps of 2, a triangle in the corner
  mark:SetSize(16, 16)
  mark:SetPoint("BOTTOMRIGHT", -5, 5)
  local squares = {}
  for row = 1, 3 do
    for col = 4 - row, 3 do
      local sq = U.Solid(mark, T.why, "OVERLAY")
      sq:SetSize(4, 4)
      sq:SetPoint("TOPLEFT", (col - 1) * 6, -(row - 1) * 6)
      squares[#squares + 1] = sq
    end
  end
  g.mark, g.squares = mark, squares
  function g.paint()
    local r, gr, bl = rgb((g.over or g.from) and T.accent or T.why)
    for _, sq in ipairs(squares) do sq:SetColorTexture(r, gr, bl, 1) end
  end
  g.paint()
  U.On(g, "OnEnter", function()
    g.over = true
    g.paint()
    U.Tip(g)
    GameTooltip:SetText("Drag: make this window larger or smaller")
    GameTooltip:Show()
  end)
  U.On(g, "OnLeave", function()
    g.over = false
    g.paint()
    GameTooltip:Hide()
  end)
  U.On(g, "OnMouseDown", function(_, button)
    if button and button ~= "LeftButton" then return end
    local left, top = w:GetLeft(), w:GetTop()
    if not (left and top and GetCursorPosition) then return end
    w:ClearAllPoints()
    w:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    local sw = screen()
    local least, room = o.least[1], math.max(o.least[1], sw - left)  -- to the edge of the screen: it cannot grow off it
    if o.need then least = math.max(least, o.need()) room = math.max(room, least) end
    local x, y = GetCursorPosition()
    g.from, w.sizing = { w:GetWidth(), w:GetHeight(), x = x, y = y, least = least, wide = room, high = math.max(o.least[2], top) }, true
    g.paint()
    U.On(g, "OnUpdate", function() drag(w) end)
  end)
  U.On(g, "OnMouseUp", function() U.GripStop(w) end)
  local watch = CreateFrame("Frame", nil, w)  -- leaves the window's own scripts alone
  U.On(watch, "OnShow", function() fit(w) end)  -- the screen or the Size may be another by now
  U.On(watch, "OnHide", function() U.GripStop(w) end)
  if not U.screenWatch then
    U.screenWatch = CreateFrame("Frame")
    for _, event in ipairs({ "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "PLAYER_REGEN_DISABLED" }) do pcall(U.screenWatch.RegisterEvent, U.screenWatch, event) end
    U.On(U.screenWatch, "OnEvent", function(_, event)
      for _, x in ipairs(grips) do
        if event == "PLAYER_REGEN_DISABLED" then U.GripStop(x) else fit(x) end  -- a fight ends a drag
      end
    end)
  end
  fit(w)
  return g
end

function U.Follow(o, wide, high) o.follow(wide, high) end

-- the size of all windows. Returns the size now, and nil plus the limits when the one asked for cannot be used
function U.Scale(new)
  if type(new) ~= "number" or not (new >= MIN and new <= MAX) then return nil, size, MIN, MAX end
  size = new
  for _, w in ipairs(windows) do
    w:SetScale(size)
    place(w)
    if w.sizer then fit(w) end
  end
  for _, w in ipairs(windows) do
    if w.displaced and w:IsShown() then U.Clear(w) end  -- only what the rule had moved: the others stay where they were opened
  end
  for t in pairs(thin) do thinner(t) end
  for _, f in ipairs(boxes) do f:Picked(f.on) end  -- its lines are not in that list: they get thicker with the cursor
  return size
end
