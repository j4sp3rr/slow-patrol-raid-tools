-- Who in the raid lacks the addon (the officers' window "Addon check"), and whether a newer version is out (everybody's pop-up).
-- Nothing here goes to chat or to raiders, and neither window of the check opens by itself.
local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end  -- the practice raid puts its pretend world there
local U, V = ns.UI, ns.LootVote
if not (V and V.Shared) then return end  -- the loot part did not load, or is another version
local T = U.T
local C = {}
ns.Check = C
local DOT = " \194\183 "
local URL = "https://www.curseforge.com/wow/addons/slow-patrol-raid-tools"
local EVERY, JOINED, ANSWERS = 300, 10, 5
local ROW, ROWS, WIDE = 28, 12, 440
local TOP = 108  -- where the list begins: nothing above it moves

-- ---------------------------------------------------------------- versions

-- only a released number counts: three parts of up to three digits, no leading zero. "1.1.2 staging" and whatever else is none
local function number(v)
  local a, b, c = tostring(v):match("^(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)$")
  if not a then return end
  for _, p in ipairs({ a, b, c }) do
    if p ~= "0" and p:sub(1, 1) == "0" then return end
  end
  return tonumber(a) * 1e6 + tonumber(b) * 1e3 + tonumber(c)
end

local pretend  -- practice only: a version for a build whose own one is no number (Staging)
function C.Pretend(mine) pretend = mine end

local function own()
  local v = pretend or V.Version()
  return number(v) and v or nil
end

local function db()
  SlowPatrolDB.check = type(SlowPatrolDB.check) == "table" and SlowPatrolDB.check or {}
  local d = SlowPatrolDB.check
  d.skip = type(d.skip) == "table" and d.skip or {}
  return d
end
-- to read: nothing is made in the saved file before there is something to keep
local function kept() return type(SlowPatrolDB.check) == "table" and SlowPatrolDB.check or { skip = {} } end

-- ---------------------------------------------------------------- the check of the raid

local answers = {}  -- name -> what their addon said in this session
local told = {}  -- version -> the guild members who named it
local result, asking, win
local wasRaid = false  -- this session saw a raid: leaving it ends the skips
local locked, owed = false, false  -- a boss fight is on; a check waits for its end

-- One changed addon must not make anybody believe a false "newer": a number passes when an officer named it or a higher one,
-- or two different members did. -> is that so for these names
local function enough(names)
  local count = 0
  for name in pairs(names) do
    if V.Officer(name) then return true end
    count = count + 1
  end
  return count >= 2
end

-- the highest version that passes -> its words, its number
local function passed()
  local best, at
  for v in pairs(told) do
    local n = number(v)
    if not at or n > at then
      local names = {}
      for other, who in pairs(told) do
        if number(other) >= n then
          for name in pairs(who) do names[name] = true end
        end
      end
      if enough(names) then best, at = v, n end
    end
  end
  return best, at
end

-- there is something to ask: an officer, in a raid with somebody of the guild
local function due()
  if not V.InGuild() or not V.InRaid() or not V.Officer(V.Me()) then return false end
  local guild, me = V.Guild(), V.Me()
  for _, unit in ipairs(C.units()) do
    local name = C.name(unit)
    if name and name ~= me and guild and guild[name] then return true end
  end
  return false
end

local function judge()
  local guild, me, skip = V.Guild(), V.Me(), kept().skip or {}
  local r = { at = date("%H:%M", V.Now()), members = 0, have = 0, missing = {}, older = {}, skipped = {}, pugs = 0, offline = 0, hidden = 0 }
  local newest, here = number(own()), {}
  local best, at = passed()
  r.newest = own()
  if at and (not newest or at > newest) then newest, r.newest = at, best end
  for _, unit in ipairs(C.units()) do
    local name, secret = C.name(unit)
    if secret then
      r.hidden = r.hidden + 1
    elseif name and name ~= me and guild and not guild[name] then
      r.pugs = r.pugs + 1
    elseif name and name ~= me and C.offline(unit) then
      r.offline = r.offline + 1
    elseif name then
      local v = name == me and V.Version() or answers[name]
      here[#here + 1] = { name = name, v = v }
    end
  end
  for _, p in ipairs(here) do
    r.members = r.members + 1
    if p.v then r.have = r.have + 1 end
    local old = p.v and number(p.v) and newest and number(p.v) < newest
    if (not p.v or old) and skip[p.name] then
      r.skipped[#r.skipped + 1] = { name = p.name, says = p.v or "no answer" }
    elseif not p.v then
      r.missing[#r.missing + 1] = { name = p.name, says = "no answer" }
    elseif old then
      r.older[#r.older + 1] = { name = p.name, says = p.v }
    end
  end
  for _, list in ipairs({ r.missing, r.older, r.skipped }) do
    table.sort(list, function(a, b) return a.name < b.name end)
  end
  return r
end

local function changed()
  if win and win:IsShown() then C.Paint() end
  U.Try(V.hub, "Paint")
end

local function finish()
  if not asking then return end
  local cut = asking.locked or V.Locked()
  asking = nil
  if cut then
    owed = true
    C.Locked()
  elseif V.InRaid() then
    result = judge()
  end
  changed()
end
local function answered() U.Try({ go = finish }, "go") end

-- now: by the button or the command; else by itself, and only when there is somebody to ask
function C.Ask()
  if asking or V.testing then return end
  if V.Locked() then  -- once, a few seconds after the fight
    owed = V.InRaid() and V.Officer(V.Me()) and true or false
    C.Locked()
    return changed()  -- the open window: it now comes after the fight
  end
  if not due() then return end
  asking, wasRaid = {}, true
  V.Send(V.HAND, "Q v", "RAID", nil, "whoQ")
  C_Timer.After(ANSWERS, answered)
  changed()
end

-- "A <version>" from somebody in the group, asked by this addon or another's
function C.Answer(from, v)
  answers[from] = v
  C.Heard(from, v)
  if result and not asking then
    for i, p in ipairs(result.missing) do  -- answered meanwhile: off the list at once
      if p.name == from then
        table.remove(result.missing, i)
        result.have = result.have + 1
        return changed()
      end
    end
  end
end

function C.Skip(name, on)
  db().skip[name] = on or nil
  if result then
    local at = result.at
    result = judge()
    result.at = at
  end
  changed()
end

-- ---------------------------------------------------------------- the window

local function why()
  if not V.InRaid() then return "you are not in a raid group" end
  if V.Locked() then return V.LOCK end
  if asking then return "Still asking" end
  if V.Lacks("put") then return V.Lacks("put") end
  if not V.testing and not due() then return "nobody else of the guild is here" end
end

local function make()
  win = V.Window("SlowPatrolCheck", "checkWindow", "DIALOG", 420, -160)
  V.Title(win, "Addon check")
  local function text(height, hex, y, wide, wrap)
    local t = U.Text(win, height, hex, wrap)
    t:SetPoint("TOPLEFT", T.pad, -y)
    t:SetWidth(wide)
    return t
  end
  win.when = text(T.body, T.white, 40, WIDE - 140)
  win.note = text(T.small, T.why, 58, WIDE - 140, true)
  win.now = U.Button(win, "Check now", function()
    if V.Tour("Ask who has the addon would ask every raider's addon for its version") then return end
    C.Ask()
  end)
  win.now:SetPoint("TOPRIGHT", -T.pad, -40)
  win.has = text(T.body, T.head, TOP - 18, WIDE - 2 * T.pad)
  win.not_ = text(T.small, T.why, TOP, WIDE - 2 * T.pad)
  win.scroll = U.Scroll(win)
  win.scroll:SetPoint("TOPLEFT", T.pad, -(TOP + 20))
  win.list = CreateFrame("Frame", nil, win.scroll)
  win.list:SetSize(WIDE - 2 * T.pad - 22, 1)
  win.scroll:SetScrollChild(win.list)
  win.rows = {}
end

local function row(i)
  local r = win.rows[i]
  if r then return r end
  r = { name = U.Text(win.list, T.body, T.white), says = U.Text(win.list, T.body, T.why) }
  r.name:SetSize(150, 17)
  r.says:SetSize(96, 17)
  r.button = U.Button(win.list, "Skip this raid", function(self) C.Skip(self.who, self.skips) end)
  r.button:SetSize(120, 24)
  win.rows[i] = r
  return r
end

function C.Paint()
  if not (win and win:IsShown()) then return end
  local r = not V.testing and result or nil  -- the tour shows no real name
  win.when:SetText(asking and "Checking, " .. ANSWERS .. " seconds" or r and "Checked " .. r.at or "Not checked")
  win.note:SetText(not V.InRaid() and "You are not in a raid group." or V.Locked() and (owed and "A boss fight is going on: checks again after the fight."
      or "A boss fight is going on. Next check: at a join, or within 5 minutes.")
    or asking and r and "The lists below are from " .. r.at .. "." or "Again when somebody joins and every 5 minutes, not in a boss fight.")
  local no = why()
  U.Able(win.now, no)
  local head, skipped, n, y = "", {}, 0, 0
  if r then
    head = r.have == r.members and ("All %d guild members here have the addon"):format(r.members)
      or ("%d of %d guild members here have the addon"):format(r.have, r.members)
    if r.pugs > 0 then skipped[#skipped + 1] = r.pugs .. (r.pugs == 1 and " pug" or " pugs") end
    if r.offline > 0 then skipped[#skipped + 1] = r.offline .. " offline" end
    if r.hidden > 0 then skipped[#skipped + 1] = r.hidden .. (r.hidden == 1 and " name" or " names") .. " the game hides" end
  end
  win.has:SetText(head)
  win.not_:SetText(#skipped > 0 and "Not counted: " .. table.concat(skipped, DOT) or "")
  local function add(title, list, button, on)
    if #list == 0 then return end
    n = n + 1
    local r_ = row(n)
    r_.name:SetText(title)
    U.Ink(r_.name, T.label)
    r_.name:SetWidth(WIDE - 2 * T.pad - 22)
    r_.name:SetPoint("TOPLEFT", 0, -(y + 7))
    r_.name:Show()
    r_.says:Hide()
    r_.button:Hide()
    y = y + ROW
    for _, p in ipairs(list) do
      n = n + 1
      local line = row(n)
      line.name:SetText(p.name)
      U.Ink(line.name, T.white)
      line.name:SetWidth(150)
      line.name:SetPoint("TOPLEFT", 0, -(y + 6))
      line.says:SetText(p.says)
      line.says:SetPoint("TOPLEFT", 156, -(y + 6))
      line.button.who, line.button.skips = p.name, on
      line.button:SetText(button)
      line.button:ClearAllPoints()
      line.button:SetPoint("TOPLEFT", 256, -(y + 2))
      line.name:Show()
      line.says:Show()
      line.button:Show()
      y = y + ROW
    end
  end
  if r then
    add(("No answer from the addon (%d)"):format(#r.missing), r.missing, "Skip this raid", true)
    add(("Older version (%d)%s"):format(#r.older, r.newest and DOT .. "newest seen " .. r.newest or ""), r.older, "Skip this raid", true)
    add(("Skipped for this raid (%d)"):format(#r.skipped), r.skipped, "Check again", nil)
  end
  for i = n + 1, #win.rows do
    for _, part in pairs(win.rows[i]) do part:Hide() end
  end
  if r and n == 0 then
    n = 1
    local r_ = row(1)
    r_.name:SetText("Nobody missing.")
    U.Ink(r_.name, T.why)
    r_.name:SetWidth(WIDE - 2 * T.pad - 22)
    r_.name:SetPoint("TOPLEFT", 0, -7)
    r_.name:Show()
    y = ROW
  end
  local high = math.min(y, ROWS * ROW)
  win.list:SetHeight(math.max(1, y))
  win.scroll:SetSize(WIDE - 2 * T.pad - 22, math.max(1, high))
  win:SetSize(WIDE, TOP + 20 + high + T.pad)
end

function C.Open()
  if not V.Officer(V.Me()) then return print("SlowPatrol: only officers ask who has the addon") end
  if not win then make() end
  win:Show()
  if win.Raise then win:Raise() end
  C.Ask()
  C.Paint()
end

function C.Shown() return win and win:IsShown() and true or false end
function C.Hide()
  if win then win:Hide() end
end

-- the Overview line: two lines of words, or nil for who is no officer
function C.Summary()
  if not V.Officer(V.Me()) then return end
  if not V.InRaid() then return "You are not in a raid now", "" end
  local r = not V.testing and result or nil
  if not r then return "Not checked yet", "" end
  local words = {}
  if #r.missing > 0 then words[#words + 1] = #r.missing .. " without the addon" end
  if #r.older > 0 then words[#words + 1] = #r.older .. " older" end
  return #words > 0 and table.concat(words, DOT) or "Everybody here has the addon", ("of %d here"):format(r.members) .. DOT .. "checked " .. r.at
end

function C.State()
  return result and #result.missing > 0 and #result.missing .. " without the addon" or C.Shown() and "open" or "closed"
end

-- ---------------------------------------------------------------- a newer version

local pop

local function newer()
  local d, mine = kept(), number(own())
  if mine and d.newer and number(d.newer) and number(d.newer) > mine then return d.newer end
end
C.Newer = newer

function C.Line()
  local v = newer()
  if v then return ("Version %s is out, you have %s. /sp update says where to get it."):format(v, own()) end
end

local function fighting() return type(InCombatLockdown) == "function" and InCombatLockdown() or V.Locked() end

local function popup()
  local v = newer()
  if not v then return end
  if not pop then
    pop = V.Window("SlowPatrolUpdate", "updateWindow", "DIALOG", 0, 80, "CENTER", true)
    local wide = math.max(WIDE, U.Width(URL, T.body) + 2 * T.pad + 48)  -- the whole address, with room for another font
    V.Title(pop, "Update")
    local function text(height, hex, y)
      local t = U.Text(pop, height, hex, true)
      t:SetPoint("TOPLEFT", T.pad, -y)
      t:SetWidth(wide - 2 * T.pad)
      return t
    end
    pop.says = text(T.body, T.head, 40)
    text(T.small, T.why, 62):SetText("Get it with the CurseForge app, or from the address below. The game cannot open a web page: copy the address into your browser.")
    pop.field = U.Field(pop)
    pop.field.holder:SetPoint("TOPLEFT", T.pad, -100)
    pop.field.holder:SetSize(wide - 2 * T.pad, T.high)
    -- it never takes the keyboard by itself: the player may be walking. A click selects the address
    local function select(self)  -- selected, and shown from its start
      self:HighlightText()
      self:SetCursorPosition(0)
    end
    U.On(pop.field, "OnEditFocusGained", select)
    U.On(pop.field, "OnMouseUp", select)
    U.On(pop.field, "OnTextChanged", function(self)  -- typing cannot spoil the address
      if self:GetText() ~= URL then
        self:SetText(URL)
        select(self)
      end
    end)
    U.On(pop.field, "OnEscapePressed", function() U.Shut(pop) end)
    text(T.small, T.why, 130):SetText("Click the address, then press Ctrl+C.")
    text(T.small, T.why, 148):SetText("Shown at most once a day until you have the new version. The Overview page says it the rest of the time.")
    local close = U.Button(pop, "Close", function() U.Shut(pop) end)
    close:SetPoint("TOPRIGHT", -T.pad, -184)
    pop:SetSize(wide, 184 + T.high + T.pad)
  end
  pop.says:SetText(("Version %s is out. You have %s."):format(v, own()))
  pop:Show()
  pop.field:SetText(URL)
  pop.field:SetCursorPosition(0)
  db().day = date("%Y-%m-%d", V.Now())
end

local waiting
local function offer()
  waiting = false
  if not newer() or V.testing or kept().day == date("%Y-%m-%d", V.Now()) then return end
  if fighting() then
    waiting = true
    return C_Timer.After(10, offer)
  end
  popup()
end

function C.Update()
  if newer() then return popup() end
  print("SlowPatrol: no newer version has been seen. You have " .. V.Version() .. ".")
end

-- somebody of the guild has this version
function C.Heard(from, v)
  if not number(v) or from == V.Me() then return end
  local guild = V.Guild()
  if not (guild and guild[from]) then return end
  told[v] = told[v] or {}
  told[v][from] = true
  local mine = number(own())
  local best, at = passed()
  if not (mine and at) or at <= mine then return end
  if newer() and number(newer()) >= at then return end
  db().newer, db().day = best, nil
  changed()
  if not waiting then
    waiting = true
    C_Timer.After(1, offer)
  end
end

-- "V? <version>": somebody logged in and asks, and so has the addon. "V! <version>": an answer, by somebody newer
local pending, asked, others = false, 0, {}  -- my answer waits; the last question; who named my version or a higher one, and when
-- whoever asks has been online for at least SINCE seconds (hello waits that long), so has heard what was said in them
local SINCE = 10
function C.Version(kind, v, from)
  local n = number(v)
  if not n then return end
  if kind == "!" then
    local mine, guild = number(own()), V.Guild()
    if mine and n >= mine and guild and guild[from] then others[from] = GetTime() end
    return C.Heard(from, v)
  end
  C.Answer(from, v)
  local mine = number(own())
  if not mine or mine <= n then return end
  asked = GetTime()
  if pending then return end
  pending = true
  C_Timer.After(math.random() * 10, function()  -- quiet only when the asker has heard enough to believe it
    pending = false
    local heard = {}
    for name, at in pairs(others) do
      if at >= asked - SINCE then heard[name] = true end
    end
    if enough(heard) then return end
    V.Send(V.VOTE, "V! " .. own(), "GUILD", nil, "version")
  end)
end

-- ---------------------------------------------------------------- the game

function C.units() return V.Shared() and V.Shared().groupUnits() or {} end
function C.name(unit) return V.Shared().unitName(unit) end
function C.offline(unit) return V.Shared().plain(UnitIsConnected(unit)) == false end
local function free()
  if V.Locked() then return C_Timer.After(3, free) end
  locked = false
  if owed then
    owed = false
    C.Ask()
  end
  changed()
end

local function letGo()
  if pop then pop.field:ClearFocus() end
end

function C.Locked()
  if asking then asking.locked = true end
  if locked then return end
  locked = true
  letGo()
  C_Timer.After(3, free)
  changed()
end

local known, soon = {}, false
local function joined()
  soon = false
  U.Try(C, "Ask")
end

local function roster()
  local raid = IsInRaid() and true or false
  if wasRaid and not raid then
    kept().skip, result, known, answers, pretend = {}, nil, {}, {}, nil
    for v in pairs(told) do told[v] = nil end
  end  -- the raid is over
  wasRaid = raid
  if not raid then return changed() end
  local new = false
  for _, unit in ipairs(C.units()) do
    local name = C.name(unit)
    if name and not known[name] then known[name], new = true, true end
  end
  if new and not soon then
    soon = true
    C_Timer.After(JOINED, joined)
  end
end

local function every()
  C_Timer.After(EVERY, every)
  U.Try(C, "Ask")
end

local function hello()
  local mine = own()
  if mine and V.InGuild() and not V.testing then V.Send(V.VOTE, "V? " .. mine, "GUILD", nil, "version") end
  offer()
end

local started
function C.Event(event)
  if not SlowPatrolDB then return end
  if event == "GROUP_ROSTER_UPDATE" then return roster() end
  if event == "PLAYER_REGEN_DISABLED" then return letGo() end
  if event ~= "PLAYER_ENTERING_WORLD" or started then return end
  started, wasRaid = true, IsInRaid() and true or false
  C_Timer.After(EVERY, every)
  C_Timer.After(math.random(SINCE, 30), hello)  -- not the whole guild at once
  C_Timer.After(30, function()
    if not IsInRaid() then kept().skip = {} end
  end)
end
