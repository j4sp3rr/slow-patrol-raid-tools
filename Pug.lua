-- "Add as pug?": somebody in the raid who is not in tonight's groups and not in the guild. The leading
-- officer picks spec and role; it goes to the website as a P; line. First part: no WoW calls.
local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end
local L, U, V, R = ns.Loot, ns.UI, ns.LootVote, ns.Raid
if not (L and U and V and R) then return end  -- a part that did not load: the rest goes on
local T = U.T
local P = {}

local KEEP, EPOCH = 14 * 86400, 1700000000  -- EPOCH: as the flags, so numbers do not start over after a lost saved file
local LOOK = 3                             -- seconds between two looks
local WIDE = 360

-- class token -> the website's class name, and {spec as the website writes it, its role there}
P.SPECS = {
  DRUID = { "Druid", { "Restoration", "healer" }, { "Guardian", "tank" }, { "Feral", "melee" }, { "Balance", "ranged" } },
  HUNTER = { "Hunter", { "BeastMastery", "ranged" }, { "Marksmanship", "ranged" }, { "Survival", "ranged" } },
  MAGE = { "Mage", { "Arcane", "ranged" }, { "Fire", "ranged" }, { "Frost", "ranged" } },
  PALADIN = { "Paladin", { "Holy", "healer" }, { "Protection", "tank" }, { "Retribution", "melee" } },
  PRIEST = { "Priest", { "Holy", "healer" }, { "Discipline", "healer" }, { "Shadow", "ranged" } },
  ROGUE = { "Rogue", { "Assassination", "melee" }, { "Combat", "melee" }, { "Subtlety", "melee" } },
  SHAMAN = { "Shaman", { "Restoration", "healer" }, { "Elemental", "ranged" }, { "Enhancement", "melee" } },
  WARLOCK = { "Warlock", { "Affliction", "ranged" }, { "Demonology", "ranged" }, { "Destruction", "ranged" } },
  WARRIOR = { "Warrior", { "Protection", "tank" }, { "Arms", "melee" }, { "Fury", "melee" } },
}

local function label(spec) return (spec:gsub("(%l)(%u)", "%1 %2")) end
P.Label = label

-- who of the group is a stranger: besides the groups and the bench of every raid (R.Here's extra), no known alt and not in the guild.
-- {{name, class}}, by name
function P.Strangers(data, members, guild, alts)
  local times, alt = {}, {}
  for _, raid in ipairs(data.raids) do
    for _, p in ipairs(R.Here(raid, members).extra) do times[p.name] = (times[p.name] or 0) + 1 end
    for char in pairs(raid.alts) do alt[char] = true end
  end
  local out = {}
  for _, m in ipairs(members) do
    if times[m.name] == #data.raids and not (alt[m.name] or alts[m.name] or guild[m.name]) then out[#out + 1] = { name = m.name, class = m.class } end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

-- the raid this group is: the one that holds most of it, else the officer's own, else the first
function P.RaidOf(data, members, me)
  local best, most = R.Pick(data, me) or data.raids[1], 0
  for _, raid in ipairs(data.raids) do
    local n = #R.Here(raid, members).here
    if n > most or n == most and n > 0 and raid == R.Pick(data, me) then best, most = raid, n end
  end
  return best
end

-- ---------------------------------------------------------------- the game

local db, win, plain
local shown  -- the stranger the pop-up asks about
local trial  -- /sp test: hears what a click would have done; nothing is written

function P.Use(store) db = store end

local function fighting()
  return type(IsEncounterInProgress) == "function" and plain(IsEncounterInProgress()) and true or InCombatLockdown() and true or false
end

-- the night of the pasted groups is tonight; a raid night that runs past midnight stays one
local function tonight() return V.night and U.Try(V.night, "Key") or date("%Y-%m-%d", V.Now() - 6 * 3600) end

local function added(name, night)
  for _, e in ipairs(db.pugs or {}) do
    if e.who == name and e.date == night then return true end
  end
end

-- the strangers this officer, who leads the raid, may still add; empty for everybody else. -> list, data, members
function P.Open()
  if not db or V.testing or not IsInRaid() or not V.InGuild() then return {} end
  local guild, me = V.Guild(), V.Me()
  if not (guild and me and V.Officer(me)) then return {} end  -- the guild list not in yet: unknown, so wait
  local data, members, rank = U.Try(R, "Group")
  if not data or rank ~= 2 or data.date ~= tonight() then return {} end
  local out = {}
  for _, s in ipairs(P.Strangers(data, members, guild, V.Settings().alts)) do
    if not added(s.name, data.date) then out[#out + 1] = s end
  end
  return out, data, members
end

local function asked()
  local night = tonight()
  if type(db.pugAsked) ~= "table" or db.pugAsked.night ~= night then db.pugAsked = { night = night, names = {} } end
  return db.pugAsked.names
end

local function close()
  shown = nil
  if win then win:Hide() end
end

-- tonight's answers, for Recruit: {name = {role = "T", "H", "M" or "R", spec}}
local LETTER = { tank = "T", healer = "H", melee = "M", ranged = "R" }
function P.Roles(night)
  local out = {}
  for _, e in ipairs(db and db.pugs or {}) do
    if e.date == night then out[e.who] = { role = LETTER[e.role], spec = e.spec } end
  end
  return out
end

function P.Add(name, class, spec, role)
  local _, data, members = P.Open()
  if not data or added(name, data.date) then return end
  local n = math.max((db.pugSeq or 0) + 1, V.Now() - EPOCH)
  db.pugSeq, db.pugs = n, db.pugs or {}
  table.insert(db.pugs, { id = V.Me() .. ":" .. n, t = V.Now(), who = name, class = class, spec = spec, role = role, type = data.type,
    no = P.RaidOf(data, members, V.Me()).no, date = data.date })
  U.Try(R, "Paint")  -- the button "Add pugs" goes with the last stranger
  U.Try(ns.Main, "Refresh")  -- and Recruit's open places change with the answer
  print("SlowPatrol: " .. name .. " added as pug. It goes to the website at your next /reload with the helper, or with Copy for the website.")
end

local function show(s)
  if not win then
    -- top right: the other pop-ups stand in the middle, the vote windows at the left
    win = V.Window("SlowPatrolAskpug", "askpug", "DIALOG", -10, -10, "TOPRIGHT", true)
    win.title = U.Text(win, T.title, T.head, true, true)
    win.title:SetPoint("TOPLEFT", T.pad, -44)
    win.title:SetWidth(WIDE - 2 * T.pad)
    win.body = U.Text(win, T.body, T.why, true)
    win.body:SetWidth(WIDE - 2 * T.pad)
    win.acts = {}
    for i = 1, 5 do
      win.acts[i] = U.Button(win, "-", function(self)
        local who = shown
        if not who then return end
        if trial then
          local told = trial
          P.Unpretend()
          return told(self.pick)
        end
        if self.pick then P.Add(who.name, who.class, self.pick[1], self.pick[2]) else asked()[who.name] = true end
        close()
        P.Step()
      end)
    end
    -- closed with X or Escape: the same as "Not now"
    U.On(win, "OnHide", function(self)
      if shown and not self:IsShown() then
        if trial then
          local told = trial
          trial = nil
          told()
        else
          asked()[shown.name] = true
        end
        shown = nil
      end
    end)
  end
  shown = s
  local class = P.SPECS[s.class]
  V.Title(win, "Raid night")
  win.title:SetText(s.name .. " joined. Add as pug?")
  win.body:SetText(class[1] .. ", not in tonight's groups. Pick the spec.")
  local used = {}
  for i, b in ipairs(win.acts) do
    local spec = class[i + 1]
    if spec or i == #class then
      b.pick = spec
      b:SetText(spec and label(spec[1]) .. " (" .. spec[2] .. ")" or "Not now")
      b:Show()
      used[#used + 1] = b
    else
      b:Hide()
    end
  end
  local y = 44 + math.ceil(win.title:GetStringHeight() or 0) + 6
  win.body:SetPoint("TOPLEFT", T.pad, -y)
  y = y + math.ceil(win.body:GetStringHeight() or 0) + 16
  local lines = U.Stack(used, win, WIDE - 2 * T.pad, "BOTTOMRIGHT")
  win:SetSize(WIDE, y + lines * (T.high + 4) + 10)
  win:Show()
end

function P.Pretend(name, class, told)
  trial = told
  show({ name = name, class = class })
end

-- for the tour (LootTest.lua): the specs in the question
function P.Part()
  if not (win and win:IsShown()) then return end
  local out = {}
  for _, b in ipairs(win.acts) do
    if b:IsShown() then out[#out + 1] = b end
  end
  return out, win
end

function P.Unpretend()
  if not trial then return end
  trial = nil
  close()
end

function P.Step()
  if not db or trial then return end
  -- never in a fight; what was open is asked again after it
  if fighting() then return close() end
  local list = P.Open()
  local names = next(list) and asked()
  local first
  for _, s in ipairs(list) do
    if shown and s.name == shown.name then return end  -- still the open question
    if not first and P.SPECS[s.class] and not names[s.name] then first = s end  -- a class not known yet: wait for it
  end
  close()
  if first then show(first) end
end

-- the button "Add pugs": asks again for everybody who was not added
function P.Again()
  local names = asked()
  for _, s in ipairs(P.Open()) do names[s.name] = nil end
  P.Step()
end

local function beat()
  C_Timer.After(LOOK, beat)
  U.Try(P, "Step")
end

function P.Loaded(shared, store)
  plain, db = shared.plain, store
  for i = #(db.pugs or {}), 1, -1 do
    if V.Now() - db.pugs[i].t > KEEP then table.remove(db.pugs, i) end
  end
  C_Timer.After(LOOK, beat)
end

V.pug = P
ns.Pug = P
return P
