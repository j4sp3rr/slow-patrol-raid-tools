-- The raid night and its EP. First part: no WoW calls, so tests can run it. Second part: noting who is there,
-- the one officer who counts, the windows. Only officers' games do anything here.
-- What was seen (who was in the raid when, which bosses died) is kept; what is due follows from it. So a night that goes on after a /reload,
-- one that is filled in later and one another officer takes over all go the same way.
local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end
local L, U, V, Text = ns.Loot, ns.UI, ns.LootVote, ns.Text
local T = U.T
local N = {}  -- published at the end, like ns.LootVote

local GAP = 150          -- seconds between two looks that still count as having seen what lies between
local SAME = 90          -- two kills this close together are one kill, reported twice
-- after the planned end: when to ask, and how long to wait for an answer. "Not yet" and a boss kill each give that long again
local GRACE, WAIT = 300, 1800
local EARLY = 2 * 3600         -- a boss this long before the start still counts
local AGAIN = 900              -- after "Not yet" the question is back this much later
local TAKE = 60          -- so long the officer who counts may be gone before the next one takes over
local HEAR, NEWS, STALE = 10, 600, 1200  -- guild chat: wait for the other raid's entries; a kill older is no news; a raid quiet so long is over
local OLD = 3 * 3600                     -- guild chat: no overview of a raid that ended so long ago

-- every wording of guild chat
local CHAT = {
  alone = "%s down (%s): %d EP for the whole raid",         -- boss, time, EP
  first = "%s downed %s first (%s): %d EP for both raids",  -- raid, boss, time, EP
  second = "%s downed %s (%s)",                             -- raid, boss, time
  earned = "%s earned %d EP for everyone: first on %s",     -- raid, EP, bosses
  downed = "%s downed %s",                                  -- raid, how many bosses
  number = "Raid %d", led = "%s's raid",
}
N.CHAT = CHAT  -- /sp test shows these as text
local LOOK, CALM = 5, 30 -- seconds between two looks; how long to listen after a login before doing anything

-- ---------------------------------------------------------------- logic only

-- segs: {{t, till, who = "A|B", here = how many of them are at the raid}}. names nil: hidden in a fight, then the last look goes on
function N.Note(segs, now, names, here)
  local last = segs[#segs]
  local fresh = last and now - last.till <= GAP
  if fresh and (not names or last.who == names and last.here == here) then
    last.till = now
  elseif names then
    segs[#segs + 1] = { t = now, till = now, who = names, here = here }
  end
end

local function heads(who) return select(2, who:gsub("[^|]+", "")) end

-- half of the smaller of two looks are the same people; true when either is unknown
local function together(a, b)
  if not (a and b) then return true end
  local have, shared = {}, 0
  for name in a:gmatch("[^|]+") do have[name] = true end
  for name in b:gmatch("[^|]+") do shared = shared + (have[name] and 1 or 0) end
  return shared * 2 >= math.min(heads(a), heads(b))
end

-- a kill of this night: since its start, or shortly before it by this raid (most of who was there then are there at the start).
-- Never one of an earlier raid with other people, and none when nobody saw who was there
function N.Ours(night, segs, k)
  if k.t >= night.start then return true end
  if not segs or night.noEarly or k.t < night.start - EARLY then return false end
  local was, is = N.At(segs, k.t, GAP), N.At(segs, night.start, night.ep and night.ep.every * 60 or GAP)
  if not is then
    for _, s in ipairs(segs) do
      if not is and s.till >= night.start then is = s.who end
    end
  end
  return was ~= nil and together(was, is)
end

-- when the raid looked over, per reason: {last = t, left = t}. bosses: the website's; gone: this game is in no raid group any more.
-- A boss kill after that moment shows the raid goes on
function N.Over(night, segs, kills, bosses, gone)
  local out, dead, latest = {}, {}, 0
  for _, k in ipairs(kills) do
    if N.Ours(night, segs, k) then dead[k.name], latest = k.t, math.max(latest, k.t) end
  end
  local all, at = #bosses > 0, 0
  for _, b in ipairs(bosses) do all, at = all and dead[b] ~= nil, math.max(at, dead[b] or 0) end
  if all and at >= latest then out.last = at end
  -- the raid is the most people seen since the start: who leaves the group does not make it smaller
  local size, i = 0, #segs
  for _, s in ipairs(segs) do
    if s.till >= night.start then size = math.max(size, heads(s.who)) end
  end
  while i > 0 and segs[i].till >= night.start and (segs[i].here or heads(segs[i].who)) * 2 < size do i = i - 1 end
  local t
  if i < #segs then  -- from the last look that still had half, so a tick between two looks is not given to who stayed
    local first, was = segs[i + 1], segs[i]
    t = was and first.t - was.till <= GAP and was.till or first.t
    t = math.max(t, night.start)
    if latest > t then t = nil end
  end
  local last = segs[#segs]
  if gone and not t and last and last.till >= math.max(night.start, latest) then t = last.till end
  out.left = t
  return out
end

-- the raids of a night as the record has them: {{by = {officer = true}, people = {main = true}, bosses = {name = {t, by}}, last = t}}.
-- people: who got the officer's newest EP, so a group that split after the start is two. Officers who share half of them counted the same
-- raid (a take-over)
function N.Raids(entries, key, alts)
  local by, authors, undone = {}, {}, V.Undone(entries)
  for id, e in pairs(entries) do
    local author = L.Seq(id)
    if e.kind == "ep" and e.night == key and e.who and author and author ~= "site" and not undone[id]
        and (e.why == "on_time" or e.why == "tick" or e.why == "boss") then
      local g = by[author]
      if not g then
        g = { by = { [author] = true }, people = {}, bosses = {}, last = 0 }
        by[author], authors[#authors + 1] = g, author
      end
      if e.t > g.last then g.people, g.last = {}, e.t end
      if e.t == g.last then g.people[L.Person(alts, e.who)] = true end
      local b = e.why == "boss" and e.name and g.bosses[e.name]
      if e.why == "boss" and e.name and (not b or e.t < b.t) then g.bosses[e.name] = { t = e.t, by = author } end
    end
  end
  table.sort(authors)
  local out = {}
  for _, author in ipairs(authors) do
    local g, into = by[author], nil
    for _, o in ipairs(out) do
      local shared, a, b = 0, 0, 0
      for p in pairs(g.people) do a, shared = a + 1, shared + (o.people[p] and 1 or 0) end
      for _ in pairs(o.people) do b = b + 1 end
      if shared * 2 >= math.min(a, b) then into = o break end
    end
    if into then
      for k in pairs(g.by) do into.by[k] = true end
      for p in pairs(g.people) do into.people[p] = true end
      for name, x in pairs(g.bosses) do
        if not into.bosses[name] or x.t < into.bosses[name].t then into.bosses[name] = x end
      end
      into.last = math.max(into.last, g.last)
    else
      out[#out + 1] = g
    end
  end
  return out
end

-- of those, the officer's own and the other one (the largest), each nil when there is none
function N.Mine(raids, me)
  local mine, other, most = nil, nil, 0
  for _, g in ipairs(raids) do
    local n = 0
    for _ in pairs(g.people) do n = n + 1 end
    if g.by[me] then mine = g
    elseif n > most then other, most = g, n end
  end
  return mine, other
end

-- the number the website's groups give a raid: the one that holds most of these people; nil when none or two hold as many
function N.Number(data, people, alts)
  local best, most, twice = nil, 0, false
  for _, raid in ipairs(data and data.raids or {}) do
    local here = {}
    for _, p in ipairs(raid.players) do
      if people[L.Person(alts, p.name)] then here[p.name] = true end
    end
    for char, p in pairs(raid.alts) do
      if people[L.Person(alts, char)] then here[p] = true end
    end
    local n = 0
    for _ in pairs(here) do n = n + 1 end
    if n > most then best, most, twice = raid.no, n, false
    elseif n == most then twice = true end
  end
  return not twice and best or nil
end

-- who was there at t; nil when nobody looked. later: how many seconds after t the first look may be
function N.At(segs, t, later)
  local best, off
  for _, s in ipairs(segs) do
    local d = t < s.t and s.t - t or t > s.till and t - s.till or 0
    if d <= (t < s.t and later or GAP) and (not off or d < off) then best, off = s, d end
  end
  return best and best.who
end

-- a boss died. kills: {{t, id, name}}. The same one reported twice, or by hand as well, is one; two added by hand (no id) are two.
-- other(k): k was another raid's, so the same boss again is a new kill. -> true when it is new
function N.Kill(kills, now, id, name, other)
  for _, k in ipairs(kills) do
    if not (other and other(k)) and (id and k.id == id or name and k.name == name or math.abs(now - k.t) < SAME and (id or k.id or not name)) then
      return false
    end
  end
  kills[#kills + 1] = { t = now, id = id, name = name or "Boss " .. #kills + 1 }
  return true
end

-- the last moment a tick can be of: the planned end, and from the night this rule began never after 23:00, whatever an older addon moved
function N.TickEnd(night)
  return night.key and night.key >= L.LATE_FROM and math.min(night.stop, N.Stop(night.start)) or night.stop
end

-- night: {key, start, stop, ep = {start, every, tick, boss}, done = {slot = true}}
-- -> {{slot, why, t, ep, name}} that is due and not done, oldest first. Start and ticks up to the planned end; bosses for as long
-- as the night is open, and from shortly before it (N.Ours)
function N.Due(night, kills, now, segs)
  local out, last = {}, math.min(now, N.TickEnd(night))
  local function due(slot, why, t, ep, name)
    if not night.done[slot] then out[#out + 1] = { slot = slot, why = why, t = t, ep = ep, name = name } end
  end
  if night.start <= last then due("start", "on_time", night.start, night.ep.start) end
  for k = 1, math.floor((last - night.start) / (night.ep.every * 60)) do due("t" .. k, "tick", night.start + k * night.ep.every * 60, night.ep.tick) end
  for _, kill in ipairs(kills) do
    if kill.t <= now and N.Ours(night, segs, kill) then due("b" .. kill.name, "boss", kill.t, night.ep.boss, kill.name) end
  end
  table.sort(out, function(a, b)
    if a.t ~= b.t then return a.t < b.t end
    return a.slot < b.slot
  end)
  return out
end

-- the mains to give EP: guild members and the website's alts, each person once, pugs never
function N.Earners(who, guild, alts)
  local out, have = {}, {}
  for name in (who or ""):gmatch("[^|]+") do
    local main_ = L.Person(alts, name)
    if (guild[name] or alts[name]) and not have[main_] then
      have[main_] = true
      out[#out + 1] = main_
    end
  end
  table.sort(out)
  return out
end

-- what makes two EP entries the same: the night, the reason, the tick's time or the boss, the person
function N.Same(e, alts)
  return table.concat({ e.night or "", e.why or "", e.why == "tick" and e.t or e.why == "boss" and e.name or "", L.Person(alts, e.who) }, "|")
end

-- the EP of a night that stands: same -> {entries}
function N.Given(entries, key, alts)
  local out, undone = {}, nil
  for id, e in pairs(entries) do
    if e.kind == "ep" and e.night == key and e.who and not L.ANSWERS[e.why] then
      undone = undone or V.Undone(entries)
      if not undone[id] then
        local s = N.Same(e, alts)
        out[s] = out[s] or {}
        table.insert(out[s], e)
      end
    end
  end
  return out
end

local function before(a, b)
  if a.t ~= b.t then return a.t < b.t end
  return a.id < b.id
end

function N.Clock(t) return (date("%H:%M", t)) end

-- 23:00 of that evening, and three hours later for a start after it
function N.Stop(start)
  local stop = L.End(L.Day(start))  -- Amsterdam's clock, not this PC's
  return stop > start and stop or start + 3 * 3600
end

-- ---------------------------------------------------------------- the group as this game sees it

local main, db
local w, asks = nil, {}                     -- w: what was built into the Loot window's tab Night
local heard = {}         -- officers in this raid who have the addon: name -> inside ("1") or not ("0")
local born, fresh = 0, true
local gone, saidAt, helloAt
local inRaid, inside_ = false, nil
local clearing           -- the night whose "Did you clear everything?" waits for the end of a fight
local ran                -- guild chat: my raid's night closed
local painting = false

local function say(text) print("SlowPatrol: " .. text) end
local function count(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

local function inside()
  if type(IsInInstance) ~= "function" then return nil end
  local _, kind = IsInInstance()
  kind = main.plain(kind)
  if kind == nil then return nil end
  return kind == "raid"
end

-- {names = "A|B" or nil when some are hidden, total, inside = how many are where I am or nil, online = {name = bool}, leader, zone}
local function roster()
  if V.fake then return V.fake.roster() end
  local r, names, hidden, zones, mine = { online = {}, total = 0 }, {}, false, {}, nil
  for i, unit in ipairs(main.groupUnits()) do
    local name, secret = main.unitName(unit)
    local raw, rank, zone, on, _
    if type(GetRaidRosterInfo) == "function" then raw, rank, _, _, _, _, zone, on = GetRaidRosterInfo(i) end
    raw, zone = main.plain(raw), main.plain(zone)
    if not name and type(raw) == "string" and raw ~= "" and raw ~= UNKNOWNOBJECT then name = Text.Name(raw) end
    r.total = r.total + 1
    if name then
      names[#names + 1] = name
      r.online[name] = main.secret(on) or on and true or false  -- unknown is not offline
      if main.plain(rank) == 2 then r.leader = name end
      if main.isMe(unit) then mine = zone end
      zones[#zones + 1] = r.online[name] and zone or false
    elseif secret then
      hidden = true
    end
  end
  table.sort(names)
  r.zones = zones
  r.names = not hidden and #names > 0 and table.concat(names, "|") or nil
  if type(mine) == "string" and mine ~= "" then
    r.zone, r.inside = mine, 0
    for _, z in ipairs(zones) do
      if z == mine then r.inside = r.inside + 1 end
    end
  end
  return r
end

-- the officers whose addon could count, the raid leader first. within: only those inside the raid
local function candidates(r, within, without)
  local me, out = V.Me(), {}
  if me ~= without then out[1] = me end
  for name, where in pairs(heard) do
    if name ~= me and name ~= without and r.online[name] and V.Officer(name) and (not within or where == "1") then out[#out + 1] = name end
  end
  table.sort(out, function(a, b)
    if (a == r.leader) ~= (b == r.leader) then return a == r.leader end
    return a < b
  end)
  return out
end

local function place(list, name)
  for i, x in ipairs(list) do
    if x == name then return i end
  end
end

-- ---------------------------------------------------------------- telling the other officers (guild channel; the raid may hold pugs)

local function ticksDone(n)
  local most = 0
  for slot in pairs(n.done) do most = math.max(most, tonumber(slot:match("^t(%d+)$")) or 0) end
  return most
end

local function tell()
  local n = db.night
  if not n or n.by ~= V.Me() then return end
  local boss = 0
  for _, k in ipairs(db.log.kills) do
    if n.done["b" .. k.name] then boss = math.max(boss, k.t) end
  end
  saidAt = GetTime()
  V.Send(V.NIGHT, ("S %s %d %d %d %d %d %d %d %d %d %d"):format(n.key, n.start, n.stop, n.done.start and 1 or 0, ticksDone(n), math.max(boss, n.boss or 0),
    n.late or 0, n.ep.start, n.ep.every, n.ep.tick, n.ep.boss), "GUILD", nil, "S")
  -- of its own: 1.2.0 takes an S line of exactly those numbers and skips this one
  if n.notYet or n.noEarly then V.Send(V.NIGHT, ("M %s %d %d"):format(n.key, n.notYet or 0, n.noEarly and 1 or 0), "GUILD", nil, "M") end
end

local function hello()
  helloAt = GetTime()
  V.Send(V.NIGHT, "I " .. (inside_ and 1 or 0) .. " " .. (fresh and 1 or 0), "GUILD", nil, "I")
end

-- ---------------------------------------------------------------- the pop-ups

local ASK = 460

-- One question in the middle ("start") or at the top ("end"). It stays until answered: closed without an answer it
-- comes back after a minute, as long as it is asked. buttons: {{words, function, lit}}, the last one at the right
local waiting  -- "Raid night started" in a fight: shown when it is over
local function ask(where, kind, title, body, buttons, heading)
  if kind == "started" and InCombatLockdown() then waiting = { where, kind, title, body, buttons, heading } return end
  local w = asks[where]
  if w and w.asking == kind and (w:IsShown() or GetTime() - (w.hid or -60) < 60) then return end
  if not w then
    if where == "start" then
      w = V.Window("SlowPatrolNightStart", "nightStart", "DIALOG", nil, nil, "CENTER", true)
    elseif where == "end" then
      w = V.Window("SlowPatrolNightEnd", "nightEnd", "DIALOG", 0, -90, "TOP", true)
    else  -- the questions of LootPick.lua and "cleared", one window each
      w = V.Window("SlowPatrolAsk" .. where, "ask" .. where, "DIALOG", 0, where == "loot" and -200 or where == "cleared" and -480 or -330, "TOP", true)
    end
    w.title = U.Text(w, T.title, T.head, true, true)
    w.title:SetPoint("TOPLEFT", T.pad, -44)
    w.title:SetWidth(ASK - 2 * T.pad)
    w.body = U.Text(w, T.body, T.why, true)
    w.body:SetWidth(ASK - 2 * T.pad)
    w.acts = {}
    for i = 1, 2 do
      w.acts[i] = U.Button(w, "-", function(self)
        w.asking = nil
        w:Hide()
        self.pick()
      end)
    end
    U.On(w, "OnHide", function(self) self.hid = GetTime() end)
    asks[where] = w
  end
  w.asking = kind
  V.Title(w, heading or "Raid night")
  w.title:SetText(title)
  w.body:SetText(body)
  local y = 44 + math.ceil(w.title:GetStringHeight() or 0) + 6
  w.body:SetPoint("TOPLEFT", T.pad, -y)
  y = y + math.ceil(w.body:GetStringHeight() or 0) + 16
  local x = -T.pad
  for i = 2, 1, -1 do
    local b, o = w.acts[i], buttons[i]
    if o then
      b.first = nil
      b:SetText(o[1])
      b.pick = o[2]
      b:ClearAllPoints()
      b:SetPoint("TOPRIGHT", x, -y)
      U.Able(b, nil, o[3])
      b:Show()
      x = x - b.need - T.gap
    else
      b:Hide()
    end
  end
  w:SetSize(ASK, y + T.high + 12)
  w:Show()
end

local function quiet(where)  -- the question is over
  if where == "start" then waiting = nil end
  local w = asks[where]
  if w then
    w.asking = nil
    w:Hide()
  end
end

-- ---------------------------------------------------------------- the night

local function planned(now, early, late)
  for _, p in ipairs(V.Settings().nights) do
    if now >= p.start - early and now < p.stop + late then return p end
  end
end

-- the night the loot belongs to: an evening that runs past midnight is one night
N.Ask = ask
function N.Key() return db and db.night and db.night.key or nil end
function N.Running() return db and db.night and true or false end
function N.Start() return db and db.night and db.night.start or nil end

local groupText, groups
-- the website's groups, when they are pasted
local function siteGroups()
  local text = type(SlowPatrolDB.raid) == "table" and SlowPatrolDB.raid.text
  if text ~= groupText then
    groupText, groups = text, type(text) == "string" and ns.Raid and ns.Raid.Parse(text) or nil
  end
  return groups
end

local function siteBosses()
  local out, data = {}, siteGroups()
  for _, b in ipairs(data and data.raids[1].bosses or {}) do out[#out + 1] = b.name end
  return out
end

-- the moment from which nothing is given while the question is open, and the reasons that are
local function held(n)
  local over, t = N.Over(n, db.log.segs, db.log.kills, siteBosses(), not V.InRaid()), nil
  for kind in pairs(n.no or {}) do over[kind] = nil end  -- answered "Not yet"
  for _, x in pairs(over) do t = math.min(t or x, x) end
  return t, over
end

-- which of the kills have their EP in the record, given to somebody who was there (the other raid's same boss does not count):
-- own[kill] under its name or at its time, hand[kill] under "Boss N". An unnamed boss added by hand, given at or after a kill that has no EP
-- of its own, stands for that one kill, the latest of them
local function recorded(n)
  local alts, entries, awards = V.Settings().alts, V.Entries(), {}
  local undone = V.Undone(entries)
  for id, e in pairs(entries) do
    if e.kind == "ep" and e.why == "boss" and e.night == n.key and e.who and e.name then
      local key = e.name .. "|" .. e.t
      awards[key] = awards[key] or { name = e.name, t = e.t, people = {} }
      awards[key].people[L.Person(alts, e.who)] = true
      awards[key].stands = awards[key].stands or not undone[id]
    end
  end
  local there = {}
  local function gotIt(a, k)
    if not there[k] then
      there[k] = {}
      for name in (N.At(db.log.segs, k.t, GAP) or ""):gmatch("[^|]+") do there[k][L.Person(alts, name)] = true end
    end
    for who in pairs(a.people) do
      if there[k][who] then return true end
    end
  end
  local own, hand, spare = {}, {}, {}
  for _, a in pairs(awards) do
    local used
    for _, k in ipairs(db.log.kills) do
      if (a.name == k.name or math.abs(a.t - k.t) < SAME) and gotIt(a, k) then own[k], used = true, true end
    end
    if not used and a.stands and a.name:find("^Boss %d+$") then spare[#spare + 1] = a end
  end
  table.sort(spare, function(x, y) return x.t < y.t end)
  for _, a in ipairs(spare) do
    local best
    for _, k in ipairs(db.log.kills) do
      if not own[k] and not hand[k] and k.t <= a.t and N.Ours(n, db.log.segs, k) and gotIt(a, k) and (not best or k.t > best.t) then best = k end
    end
    if best then hand[best] = true end
  end
  return own, hand
end

local function award(n, now)
  local guild, alts, t = V.Guild(), V.Settings().alts, held(n)
  local due = N.Due(n, db.log.kills, t and math.min(now, t) or now, db.log.segs)
  if not guild or #due == 0 then return end
  for _, d in ipairs(due) do
    if d.why == "boss" then  -- looked up only when a boss is due: it reads the whole record
      local _, hand = recorded(n)
      for k in pairs(hand) do n.done["b" .. k.name] = true end
      due = N.Due(n, db.log.kills, t and math.min(now, t) or now, db.log.segs)
      break
    end
  end
  local given, new, news = N.Given(V.Entries(), n.key, alts), {}, {}
  local had = {}  -- boss|main: was in the record before, undone or not
  for _, e in pairs(V.Entries()) do
    if e.kind == "ep" and e.why == "boss" and e.night == n.key and e.name and e.who then had[e.name .. "|" .. L.Person(alts, e.who)] = true end
  end
  for _, d in ipairs(due) do
    local before_, made = 0, #new
    -- on time: the first look within the first quarter, when nobody looked at the start itself
    local earners = N.Earners(N.At(db.log.segs, d.t, d.why == "on_time" and n.ep.every * 60 or GAP), guild, alts)
    for _, who in ipairs(earners) do
      if d.why == "boss" and had[d.name .. "|" .. who] then before_ = before_ + 1 end
      local e = { kind = "ep", who = who, ep = d.ep, night = n.key, why = d.why, t = d.t, name = d.name }
      local s = N.Same(e, alts)
      if not given[s] and d.ep > 0 then
        given[s] = { e }
        new[#new + 1] = e
      end
    end
    n.done[d.slot] = true
    -- a kill most of these had already is one that was told: undone and given again, or taken over
    if d.why == "boss" and #new > made and before_ * 2 < #earners and V.Now() - math.max(d.t, n.start) <= NEWS then
      news[#news + 1] = { name = d.name, t = d.t, from = math.max(d.t, n.start), ep = d.ep, people = earners }
    end
  end
  if not V.fake and not V.testing then
    local last = db.log.segs[#db.log.segs]
    for _, x in ipairs(news) do
      x.night, x.due, x.lead = n.key, V.Now() + HEAR, db.log.lead or V.Me()
      x.big = (db.log.size or last and heads(last.who) or 0) >= 20
      table.insert(db.race.post, x)
    end
  end
  if #new > 0 then
    V.CreateAll(new)
    for _, e in ipairs(new) do n.made[#n.made + 1] = e.id end
  end
  tell()
end

-- won items still in this officer's bags when the night stops. Nothing waits for the answer
local function handOver()
  local left = V.hand and U.Try(V.hand, "ToTrade") or 0
  if left == 0 then return end
  local words = left == 1 and "1 item is not handed over yet" or left .. " items are not handed over yet"
  if InCombatLockdown() then return say(words .. ": /sp hand shows the list.") end
  ask("hand", "hand", words, "The list says for whom.", { { "Later", function() end }, { "Show list", function() U.Try(V.hand, "Show") end, true } }, "Loot")
end

-- ---------------------------------------------------------------- guild chat

local function mains(people)
  local out, alts = {}, V.Settings().alts
  for _, name in ipairs(people) do out[L.Person(alts, name)] = true end
  return out
end

local function raidName(no, other, lead) return no and no ~= other and CHAT.number:format(no) or CHAT.led:format(lead) end

-- the website's groups of that night; older ones would give a raid the wrong number
local function groupsOf(night)
  local data = siteGroups()
  return data and data.date == night and data or nil
end

-- a kill whose name the game hid is "Boss 3" by its place that evening: in the other raid that can be another boss
local function hidden(name) return name:find("^Boss %d+$") ~= nil end

local function sayClosed(x) V.Send(V.NIGHT, ("R %s %d %s"):format(x.night, x.closed, x.lead), "GUILD") end

local function bosses(c) return c == 1 and "1 boss" or c .. " bosses" end

local function killLine(x)
  local alts, me, data = V.Settings().alts, V.Me(), groupsOf(x.night)
  local mine, other = N.Mine(N.Raids(V.Entries(), x.night, alts), me)
  local people = mine and mine.people or mains(x.people)
  if x.big or not (other or data and #data.raids == 2) then
    return CHAT.alone:format(x.name, N.Clock(x.t), x.ep)
  end
  local name = raidName(N.Number(data, people, alts), other and N.Number(data, other.people, alts), x.lead)
  local o = other and other.bosses[x.name]
  if hidden(x.name) or o and (o.t < x.t or o.t == x.t and o.by < me) then return CHAT.second:format(name, x.name, N.Clock(x.t)) end
  return CHAT.first:format(name, x.name, N.Clock(x.t), x.ep)
end

-- my raid's night closed: the overview is posted by whichever of the two closes last
function ran(n)
  local last, now, lead = db.log.segs[#db.log.segs], V.Now(), db.log.lead or V.Me()
  -- a night closed long after the raid (at the next login or raid) is old news
  if db.race.done[n.key] or not last or now - last.till > OLD then return end
  db.race.sum = { night = n.key, closed = now, due = now + HEAR, ep = n.ep.boss, lead = lead,
    big = (db.log.size or heads(last.who)) >= 20 }
  sayClosed(db.race.sum)
end

-- "Raid 1 earned ...": the bosses a raid was first on, by the record
local function overview(x, mine, other, their)
  local alts, data = V.Settings().alts, groupsOf(x.night)
  local a, b = N.Number(data, mine.people, alts), N.Number(data, other.people, alts)
  local rows = { { raid = mine, against = other, no = a ~= b and a or nil, name = raidName(a, b, x.lead) },
    { raid = other, against = mine, no = a ~= b and b or nil, name = raidName(b, a, their) } }
  if (rows[2].no or 9) < (rows[1].no or 9) then rows[1], rows[2] = rows[2], rows[1] end
  for _, row in ipairs(rows) do
    local first, total = {}, 0
    for name, k in pairs(row.raid.bosses) do
      local o = row.against.bosses[name]
      total = total + 1
      if not hidden(name) and (not o or k.t < o.t or k.t == o.t and k.by < o.by) then first[#first + 1] = { name = name, t = k.t } end
    end
    table.sort(first, function(p, q)
      if p.t ~= q.t then return p.t < q.t end
      return p.name < q.name
    end)
    if #first > 0 then
      local names = {}
      for i, k in ipairs(first) do names[i] = k.name end
      local list = #names == 1 and names[1] or table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
      local line = CHAT.earned:format(row.name, #first * x.ep, list)
      if #line > 255 then line = CHAT.earned:format(row.name, #first * x.ep, bosses(#first)) end
      V.Say(line, "GUILD")
    elseif total > 0 then
      V.Say(CHAT.downed:format(row.name, bosses(total)), "GUILD")
    end
  end
end

local function speak()
  if V.fake or V.testing then return end
  local now, race = V.Now(), db.race
  if V.Locked() then  -- the other raid's entries are behind the lock too
    for _, x in ipairs(race.post) do x.due = now + HEAR end
    if race.sum then race.sum.due = now + HEAR end
    return
  end
  local i = 1
  while race.post[i] do
    local x = race.post[i]
    if now < x.due then
      i = i + 1
    else
      table.remove(race.post, i)
      if not db.quiet and now - (x.from or x.t) <= 3600 then V.Say(killLine(x), "GUILD") end
    end
  end
  local x = race.sum
  if x and x.again then  -- after a login "P" may have been missed: who posted answers this
    x.again, x.due = nil, now + HEAR
    sayClosed(x)
  end
  if not x or now < x.due or #race.post > 0 then return end
  local me = V.Me()
  local mine, other = N.Mine(N.Raids(V.Entries(), x.night, V.Settings().alts), me)
  if race.done[x.night] or x.big or db.quiet or not (mine and other) or now - x.closed > OLD then race.sum = nil return end
  local theirs, officer
  for by in pairs(other.by) do
    local r = race.over[x.night] and race.over[x.night][by]
    if r and (not theirs or r.at > theirs.at) then theirs, officer = r, by end
    officer = officer or by
  end
  if theirs then
    if theirs.at > x.closed or theirs.at == x.closed and officer > me then race.sum = nil return end  -- they close last
  elseif now - other.last <= STALE then
    return  -- they still run
  end
  race.sum, race.done[x.night] = nil, true
  overview(x, mine, other, theirs and theirs.lead or officer)
  V.Send(V.NIGHT, "P " .. x.night, "GUILD")
end

-- another officer's word on the overview: R = their raid's night closed, P = posted
local function heardOver(text, sender)
  local key, at, lead = text:match("^R (%S+) (%d+) (.+)$")
  local posted = text:match("^P (%S+)$")
  if not (key or posted) then return false end
  local from = V.Resolve(sender, V.Guild())
  if from and from ~= V.Me() and V.Officer(from) and V.Officer(V.Me()) then
    if posted then
      db.race.done[posted] = true
    elseif db.race.done[key] then
      V.Send(V.NIGHT, "P " .. key, "GUILD")
    else
      db.race.over[key] = db.race.over[key] or {}
      db.race.over[key][from] = { at = tonumber(at), lead = Text.Clean(lead) }
      local x = db.race.sum
      if x and x.night == key then x.due = math.max(x.due, V.Now() + HEAR) end
    end
  end
  return true
end

-- every boss of the pasted groups is dead: "cleared" needs no question
local function allDown(n)
  local dead = {}
  for _, k in ipairs(db.log.kills) do
    if N.Ours(n, db.log.segs, k) then dead[k.name] = true end
  end
  local bosses = siteBosses()
  local all = #bosses > 0
  for _, b in ipairs(bosses) do all = all and dead[b] end
  return all
end

-- only 10-player raids run side by side; an unknown size is asked too
local function alone() return V.fake or (db.log.size or 0) >= 20 end

-- ended: an officer said so (not: it closed by itself)
local function finish(n, ended)
  local t = held(n)
  award(n, V.Now())  -- a boss after the planned end counts; the hold is applied inside
  if t then n.stop = math.min(n.stop, t) end
  local ticks, bosses = ticksDone(n), 0
  for slot in pairs(n.done) do bosses = bosses + (slot:find("^b") and 1 or 0) end
  V.Send(V.NIGHT, "F " .. n.key, "GUILD")
  if not V.fake and not V.testing then ran(n) end
  db.night, db.over = nil, n.key
  quiet("start")
  quiet("end")
  say(("raid night closed at %s: %s, %s%s."):format(N.Clock(n.stop), count(ticks, "tick"), count(bosses, "boss kill"),
    ended and not alone() and allDown(n) and ". Every boss is down, so there is nothing to ask" or ""))
  N.Paint()
  handOver()
end

-- did this raid clear everything: then the website gives it the ticks the other raid still makes
local function answer(key, why)
  V.Create({ kind = "ep", ep = 0, who = L.Person(V.Settings().alts, V.Me()), night = key, why = why })
end

local function clearedAsk(key, pick)
  ask("cleared", key, "Did you clear everything?", "If so, your raid also gets the EP ticks the other raid still makes.",
    { { "No, bosses left", function() pick("stopped") end }, { "Yes, all down", function() pick("cleared") end } })
end

local function askCleared()
  local key = clearing
  if not key or InCombatLockdown() then return end
  clearing = nil
  clearedAsk(key, function(why) answer(key, why) end)
end

-- the officer ended the night (not: it closed by itself)
local function ended(n)
  if alone() then return end
  if allDown(n) then return answer(n.key, "cleared") end
  quiet("cleared")  -- an earlier one closed with its cross a moment ago does not keep this one away
  clearing = n.key
  askCleared()
end

function N.Close()  -- Stop
  local n = db.night
  if not n or n.by ~= V.Me() then return end
  if n.late then N.Late(true) end
  if db.night == n then
    n.stop = math.min(n.stop, V.Now())
    finish(n, true)
  end
  ended(n)
end

-- a start that was a mistake: everything it gave is taken back
function N.Undo()
  local n = db.night
  if not n then return end
  local entries, back = V.Entries(), {}
  local undone = V.Undone(entries)
  for _, id in ipairs(n.made) do
    if entries[id] and not undone[id] then back[#back + 1] = L.Undo(entries[id], "mistake") end
  end
  if #back > 0 then V.CreateAll(back) end
  for i = #db.race.post, 1, -1 do
    if db.race.post[i].night == n.key then table.remove(db.race.post, i) end
  end
  V.Send(V.NIGHT, "F " .. n.key, "GUILD")
  db.night, db.over = nil, n.key
  quiet("start")
  quiet("end")
  N.Paint()
end

-- the answer to "The raid began at 20:00"
function N.Late(from)
  local n = db.night
  if not (n and n.late) then return end
  if not from then
    if n.late >= n.stop then n.stop = N.Stop(n.late) end
    n.start, n.noEarly = n.late, true  -- the officer chose to count from here
  end
  n.late = nil
  quiet("start")
  award(n, V.Now())
  if from and not V.InRaid() and V.Now() >= n.stop then return finish(n) end
  tell()
  N.Paint()
end

local function askLate(n)
  local seen, ticks, kills = N.Due(n, db.log.kills, V.Now(), db.log.segs), 0, 0
  for _, d in ipairs(seen) do
    if N.At(db.log.segs, d.t, GAP) then
      ticks, kills = ticks + (d.why == "tick" and 1 or 0), kills + (d.why == "boss" and 1 or 0)
    end
  end
  ask("start", "late", "The raid began at " .. N.Clock(n.start), ("You started at %s. %s and %s %s noted."):format(N.Clock(n.late), count(ticks, "tick"),
    count(kills, "boss kill"), ticks + kills == 1 and "was" or "were"),
    { { "Count from " .. N.Clock(n.late), function() N.Late(false) end }, { "Award from " .. N.Clock(n.start), function() N.Late(true) end, true } })
end

-- after a login: first hear what was given meanwhile
local function calm()
  local s = GetTime() - born
  return s >= CALM and not (V.Behind() and s < 4 * CALM)
end

-- Notes of an earlier evening do not run on into this one: its night is closed first, then they go. false: not yet
local function renew(now, must)
  local last, n = db.log.segs[#db.log.segs], db.night
  if not last or now - last.till <= 6 * 3600 or n and now < n.stop then return true end
  if n and n.by == V.Me() then
    if not must and not calm() then return false end
    N.Late(true)
    if db.night == n then finish(n) end
  end
  db.night, db.log = nil, { segs = {}, kills = {} }
  return true
end

-- how many of the group are at the raid; outside myself, those still in the zone where I last saw it
local function present(r)
  if inside_ == false and db.log.zone then
    local c = 0
    for _, z in ipairs(r.zones or {}) do
      if z == db.log.zone then c = c + 1 end
    end
    return c
  end
  return inside_ and r.inside or r.total
end

local function look(now)
  local r = V.InRaid() and roster() or nil
  if r and renew(now) then
    if inside_ and r.zone then db.log.zone = r.zone end
    db.log.lead = r.leader or db.log.lead
    N.Note(db.log.segs, now, r.names, present(r))
    if inside_ and not db.log.from then db.log.from = now end
  end
  return r
end

local function dayKey(t) return date("%Y-%m-%d", t - 6 * 3600) end

-- A new raid is imported: the pasted groups' own date is later than the night of the last raid, so Overview and the tab Night show that
-- one. Without a date: the groups were made after the last raid ended. -> nil, or {id, date, title, old(t): t is of an earlier raid}.
-- In a raid group nothing of the last 6 hours is old: next week's groups may be imported on an evening that has a raid of its own, and
-- a raid past midnight is not cut in two. Outside one, a later date shows at once
function N.Fresh()
  if not db or db.night or V.testing and not V.fake or not (ns.Raid and ns.Raid.Day) then return end
  local day, made, title = U.Try(ns.Raid, "Day")
  if not title then return end
  local entries, key, ended = V.Entries(), nil, 0
  local undone = V.Undone(entries)  -- as Hub.lua's last raid: what was undone was no raid
  for id, e in pairs(entries) do
    if (e.kind == "ep" or e.kind == "gp") and e.night and not undone[id] and not L.ANSWERS[e.why] then
      if not key or e.night > key then key = e.night end
      ended = math.max(ended, e.t)
    end
  end
  local function tonight(t) return V.InRaid() and V.Now() - t < 6 * 3600 end
  local last = db.log.segs[#db.log.segs]  -- a raid without EP left only its notes; tonight's are no earlier raid
  if last and not tonight(last.till) then
    if not key or dayKey(last.till) > key then key = dayKey(last.till) end
    ended = math.max(ended, last.till)
  end
  if not key then return end
  if day and day:match("^%d%d%d%d%-%d%d%-%d%d$") then
    if day > key then return { id = day, date = day, title = title, old = function(t) return not tonight(t) and dayKey(t) < day end } end
  elseif made and made > ended then
    return { id = made, title = title, old = function(t) return not tonight(t) and t < made end }
  end
end

-- why Start cannot be pressed outside a raid group: there are no notes to go on with, or only those from before the new raid
function N.Blocked()
  if db.night or V.InRaid() then return end
  local last, fresh = db.log.segs[#db.log.segs], N.Fresh()
  if not last or fresh and fresh.old(last.till) then return "You are not in a raid group" end
end

function N.Begin(auto)
  if V.testing and not V.fake then V.test.Stop(false, "a raid night started", true) end  -- the real one goes first
  local now = V.Now()
  if db.night or not V.Officer(V.Me()) then return end
  if V.Lacks("night") then return say(V.Lacks("night")) end
  local r = look(now)
  if not r and N.Blocked() then return say("you are not in a raid group") end
  local plan, set = planned(now, 7200, 6 * 3600), V.Settings()
  local began = plan and plan.start or db.log.from or now
  local late = now >= began + set.ep.every * 60
  if not plan and not late then began = now end
  local n = { key = plan and plan.key or L.Day(began), start = began, stop = plan and plan.stop or N.Stop(began), ep = set.ep, by = V.Me(), done = {},
    made = {}, late = late and now or nil }
  db.night = n
  gone = nil
  quiet("start")
  U.Try(ns.WishSync, "Night", n.key)
  if late then
    askLate(n)
  else  -- by hand as well: it gives real EP, so a slip needs its Undo
    ask("start", "started", "Raid night started, " .. N.Clock(began), (r and r.zone or "") .. (r and r.inside and (" \194\183 %d of %d inside"):format(r.inside, r.total) or ""),
      { { "Undo", N.Undo }, { "OK", function() end, true } })
  end
  if not late then award(n, now) end
  tell()
  N.Paint()
end

-- no night runs: start it, or ask, when it is time
local function consider(r, now)
  if inside_ == false or GetTime() - born < CALM or V.Lacks("night") then return end
  if candidates(r, true)[1] ~= V.Me() then return end
  local plan = planned(now, 0, 0)
  if plan then
    if db.over == plan.key then return end
    if inside_ and r.inside then
      if r.inside * 2 >= r.total then N.Begin(true) end
      return
    end
  elseif planned(now, 12 * 3600, 12 * 3600) then
    return  -- the time is known and it is not now
  end
  local today = L.Day(now)
  if db.over == today or db.asked == today or V.testing and not V.fake then return end
  db.asked = today
  ask("start", "ask", "Start raid night?", r.zone or "You are in a raid", { { "Not now", function() end }, { "Start", function() N.Begin() end, true } })
end

local function notYet(kind)
  local n = db.night
  if not n or n.by ~= V.Me() then return end
  n.no = n.no or {}
  n.no[kind] = true
  award(n, V.Now())
end

-- this game counts
local function run(n, r, now)
  if n.late then
    if now >= n.stop + GRACE + WAIT then
      N.Late(true)
    elseif InCombatLockdown() then
      return  -- not in the middle of a fight
    else
      return askLate(n)
    end
    n = db.night
    if not n then return end
  end
  award(n, now)
  local seen = n.stop  -- the end, or the last boss since
  for _, k in ipairs(db.log.kills) do
    if N.Ours(n, db.log.segs, k) then seen = math.max(seen, k.t) end
  end
  local from = math.max(seen, n.notYet or 0)  -- or "Not yet": what showed last that the raid goes on
  local due = math.max(seen + GRACE, n.notYet and n.notYet + AGAIN or 0)
  if now >= math.max(n.stop + GRACE, from) + WAIT then return finish(n) end
  local t, over = held(n)
  local asked = asks["end"] and asks["end"].asking
  if (asked == "last" or asked == "left") and not over[asked] then quiet("end") end  -- the raid goes on
  if now >= n.stop + GRACE then
    if now < due then
      if asked and asked:find("^end") then quiet("end") end  -- the raid goes on
    elseif not InCombatLockdown() then
      ask("end", "end" .. from .. " " .. (t or ""), "Has the raid ended?", (t and t < n.stop and "EP counts up to " .. N.Clock(t) .. "."
        or "EP ticks stopped at " .. N.Clock(N.TickEnd(n)) .. ". Boss kills still count."), { { "Not yet", function()
          n.notYet = V.Now()
          tell()
        end }, { "Ended", function() finish(n, true) ended(n) end, true } })
    end
  elseif now < n.stop then
    local kind = over.last and "last" or over.left and now - over.left >= GRACE and "left"
    if kind and not InCombatLockdown() then  -- asked for as long as the hold lasts, so closing it does not lose it
      ask("end", kind, kind == "last" and "The last boss is down" or "Most of the raid has left", "Stop the raid night?",
        { { "Not yet", function() notYet(kind) end }, { "Stop", N.Close, true } })
    end
  end
  if not saidAt or GetTime() - saidAt >= 60 then tell() end
end

-- another officer counts: take over once they have been gone for a while
local function watch(n, r, now)
  if now >= n.stop + 4 * 3600 then db.night = nil return end
  if not r then gone = nil return end
  if r.online[n.by] then gone = nil return end
  gone = gone or now
  if now - gone < TAKE * (place(candidates(r, false, n.by), V.Me()) or 1) then return end
  gone = nil
  n.by = V.Me()
  local own, hand = recorded(n)  -- what the others had given already
  for _, k in ipairs(db.log.kills) do
    if own[k] or hand[k] then n.done["b" .. k.name] = true end
  end
  tell()
  N.Paint()
end

function N.Step()
  if not db or not V.InGuild() or not V.Guild() or not V.Officer(V.Me()) then return end
  if waiting and not InCombatLockdown() then
    local x = waiting
    waiting = nil
    if db.night then ask(unpack(x, 1, 6)) end
  end
  local now, raid = V.Now(), V.InRaid()
  if raid ~= inRaid then
    inRaid, helloAt = raid, nil
    if raid and not db.night and not V.fake then born, fresh = GetTime(), true end
  end
  if V.fake then inside_ = true elseif raid then inside_ = inside() else inside_ = false end
  if inside_ and not V.fake and type(GetInstanceInfo) == "function" then
    local size = main.plain((select(5, GetInstanceInfo())))
    if type(size) == "number" and size > 0 then db.log.size = size end
  end
  local r = look(now)
  if r and (not helloAt or GetTime() - helloAt >= 60) then hello() end
  if GetTime() - born >= CALM then fresh = false end
  local n = db.night
  if not n then
    if r then consider(r, now) end
  elseif n.by ~= V.Me() then
    watch(n, r, now)
  elseif calm() or V.fake then
    run(n, r, now)
  end
  askCleared()
  if calm() then speak() end  -- after a login: the other raid's entries first
  N.Paint()
end

-- ENCOUNTER_END, BOSS_KILL, PLAYER_REGEN_DISABLED
function N.Event(event, id, name, _, _, success)
  if not db or not IsInRaid() then return end
  if V.fake then
    if event ~= "PLAYER_REGEN_DISABLED" then return V.test.Real(function() N.Event(event, id, name, nil, nil, success) end) end
    V.test.Stop(false, "a fight started", true)  -- then the pull counts as always
  end
  if event == "PLAYER_REGEN_DISABLED" then  -- the first pull: asked once more
    if db.asked == L.Day(V.Now()) and db.pulled ~= db.asked and not db.night and not (asks.start and asks.start:IsShown()) then
      db.pulled, db.asked = db.asked, nil
      quiet("start")
      N.Step()
    end
    return
  end
  if event == "ENCOUNTER_END" and main.plain(success) ~= 1 and main.plain(success) ~= true then return end
  N.Down(main.plain(id), main.plain(name))
end

function N.Down(id, name)
  if name ~= nil then name = Text.Clean(name) end
  renew(V.Now(), true)
  local segs, now = db.log.segs, V.Now()
  local here = N.At(segs, now, GAP)
  if N.Kill(db.log.kills, now, id, name ~= "" and name or nil, function(k) return not together(N.At(segs, k.t, GAP), here) end) then N.Step() end
end

-- an EP entry of another officer came in. When both gave the same thing (one of them was cut off), the later one goes, by its own author
function N.Stored(e)
  if V.testing and e.why == "on_time" and IsInRaid() and V.Now() - e.t < 600 then V.test.Stop(false, "a raid night started", true) end
  if not db or e.kind ~= "ep" or not e.night or V.Now() - e.t > 2 * 86400 or not V.Officer(V.Me()) then return end
  local alts, me = V.Settings().alts, V.Me()
  for _, x in ipairs(N.Given(V.Entries(), e.night, alts)[N.Same(e, alts)] or {}) do
    if x.id ~= e.id and L.Seq(x.id) == me and L.Seq(e.id) ~= me and before(e, x) then V.Create(L.Undo(x, "mistake")) end
  end
end

-- the messages of the other officers in this raid: I = has the addon, S = how the night stands with the one who counts, F = closed or taken back
function N.Message(text, channel, sender)
  if not db or channel ~= "GUILD" or heardOver(text, sender) or not IsInRaid() then return end
  local from, me = V.Resolve(sender, V.Group()), V.Me()
  if not from or from == me or not V.Officer(from) or not V.Officer(me) then return end
  local where, new = text:match("^I ([01]) ([01])$")
  if where then
    local first = not heard[from]
    heard[from] = where
    if first or new == "1" then hello() tell() end
    return
  end
  heard[from] = heard[from] or "1"
  local n = db.night
  local over = text:match("^F (%S+)$")
  if over then
    if n and n.key == over and n.by == from then
      db.night, db.over = nil, over
      N.Paint()
    end
    return
  end
  local night, at, early = text:match("^M (%S+) (%d+) ([01])$")
  if night then
    if n and n.key == night and n.by == from then
      if tonumber(at) > 0 then n.notYet = tonumber(at) end
      n.noEarly = early == "1" or nil
    end
    return
  end
  local f = {}
  local key, rest = text:match("^S (%S+) ([%d ]+)$")
  for x in (rest or ""):gmatch("%d+") do f[#f + 1] = tonumber(x) end
  if not key or #f ~= 10 or f[8] < 1 then return end
  if n and n.by == me then  -- two count: who has just come back gives way, else the one further down the list
    local r = roster()
    local list = candidates(r, false)
    if GetTime() - born >= CALM and (place(list, me) or 9) < (place(list, from) or 9) then return tell() end
  end
  if V.testing then V.test.Stop(false, "a raid night started", true) end  -- a real night runs
  local new = not n or n.key ~= key or n.start ~= f[1]
  if new then n = { key = key, done = {}, made = {} } end
  n.start, n.stop, n.by, n.boss, n.late = f[1], f[2], from, f[5], f[6] > 0 and f[6] or nil
  n.ep = { start = f[7], every = f[8], tick = f[9], boss = f[10] }
  if f[3] == 1 then n.done.start = true end
  for k = 1, f[4] do n.done["t" .. k] = true end
  db.night = n
  quiet("start")
  quiet("end")
  if new then U.Try(ns.WishSync, "Night", n.key) end
  N.Paint()
end

-- ---------------------------------------------------------------- the tab Night of the Loot window

local WIDE = 520

local function left(s) return ("%d:%02d"):format(math.floor(s / 60), s % 60) end

local function shownTab() return V.master and V.master.Shown and V.master.Shown() == "night" end

-- what the title line says about it
function N.Words()
  local n = db and db.night
  return "Raid night \194\183 " .. (n and "started " .. N.Clock(n.start) or "not started")
end

local function everySecond()
  painting = shownTab() and true or false
  if not painting then return end
  C_Timer.After(1, everySecond)
  V.master.Draw()
end

-- the facts and buttons, when the Loot window draws itself on this tab
function N.PaintTab()
  if not (w and db and shownTab()) then return end
  local n, now, me = db.night, V.Now(), V.Me()
  local mine = n and n.by == me
  w.act:SetText(n and "Stop" or "Start")
  U.Able(w.act, V.Lacks("night") or n and not mine and n.by .. " is counting" or not n and N.Blocked() or nil, not n)
  U.Able(w.boss, V.Lacks("night") or not n and "Start the raid night first" or not mine and n.by .. " is counting" or nil)
  local tick = "-"
  if n then
    local k = math.max(1, math.floor((now - n.start) / (n.ep.every * 60)) + 1)
    local at = n.start + k * n.ep.every * 60
    tick = at <= N.TickEnd(n) and left(at - now) or now < n.stop and "none, the night ends" or "none, ticks have stopped"
  end
  local names, fresh = {}, N.Fresh()
  for _, k in ipairs(db.log.kills) do
    if (not n or N.Ours(n, db.log.segs, k)) and not (fresh and fresh.old(k.t)) then names[#names + 1] = k.name end
  end
  local segs, from, noted = db.log.segs, db.log.from, "nothing yet"
  if fresh then  -- with a new raid imported, only what was noted of it
    from = nil
    for _, s in ipairs(segs) do
      if not from and not fresh.old(s.till) then from = s.t end
    end
  end
  if from and not n and segs[1] and now - segs[#segs].till > 6 * 3600 then  -- an earlier day: say which
    noted = U.Day(from) .. ", " .. N.Clock(from) .. " to " .. N.Clock(segs[#segs].till)
  elseif from then
    noted = "since " .. N.Clock(from) .. (segs[1] and ", last look " .. N.Clock(segs[#segs].till) or "")
  end
  local rows = { tick, #names .. (#names > 0 and ": " .. table.concat(names, ", ") or ""), n and N.Clock(n.stop) or "-", n and (mine and "you" or n.by) or "-", noted }
  local y = w.top + 40 + math.ceil(w.note:GetStringHeight() or 0) + 6
  for i, r in ipairs(w.rows) do
    r[1]:SetPoint("TOPLEFT", T.pad, -y)
    r[2]:SetPoint("TOPLEFT", T.pad + 100, -y)
    r[2]:SetText(rows[i])
    y = y + math.max(math.ceil(r[2]:GetStringHeight() or 0), 16) + 6
  end
  w.chat:SetText("Guild chat: " .. (db.quiet and "off" or "on"))
  w.chat:SetPoint("TOPLEFT", T.pad, -y)
  y = y + T.high + 8
  local wishes, amber, names
  if ns.WishSync then wishes, amber, names = U.Try(ns.WishSync, "Words") end
  w.wish[1]:SetPoint("TOPLEFT", T.pad, -y)
  w.wish[2]:SetPoint("TOPLEFT", T.pad + 100, -y)
  w.wish[2]:SetText(wishes or "")
  U.Ink(w.wish[2], amber and T.amber or T.white)
  w.names = names
  w.over:SetSize(w.wish[2]:GetWidth(), math.max(math.ceil(w.wish[2]:GetStringHeight() or 0), 16))
  w.over:SetPoint("TOPLEFT", T.pad + 100, -y)
  for _, x in ipairs({ w.wish[1], w.over }) do
    if wishes then x:Show() else x:Hide() end
  end
  if not painting then
    painting = true
    C_Timer.After(1, everySecond)
  end
end

function N.Paint()
  if shownTab() and not (V.testing and not V.fake) then V.master.Draw() end
end

local function bossButton(self)
  local options, have = {}, {}
  local n = db.night
  for _, k in ipairs(db.log.kills) do
    if not n or N.Ours(n, db.log.segs, k) then have[k.name] = true end
  end
  for _, b in ipairs(siteBosses()) do
    if not have[b] then options[#options + 1] = { b, b } end
  end
  options[#options + 1] = { "Another boss", false }
  V.master.Choose(self, options, function(name) N.Down(nil, name or nil) end)
end

-- built into the Loot window's tab; top: how far down its own room starts
-- the Raid control window was made wider or narrower
function N.Wide(wide)
  if not (w and w.note) then return end
  w.note:SetWidth(wide - 2 * T.pad)
  for _, r in ipairs(w.rows) do r[2]:SetWidth(wide - 2 * T.pad - 100) end
  w.wish[2]:SetWidth(wide - 2 * T.pad - 100)
end

function N.Panel(host, top)
  w = { top = top }
  w.act = U.Button(host, "Start", function()
    if db.night then N.Close() else N.Begin() end
  end)
  w.boss = U.Button(host, "Add missed boss", bossButton)
  w.pick = U.Button(host, "Loot tonight", function() U.Try(V.pick, "Toggle") end)
  U.Row({ w.act, w.boss, w.pick }, "TOPLEFT", T.pad, -top)
  w.chat = U.Button(host, "Guild chat: off", function()  -- made with the longer words, so it never grows
    db.quiet = not db.quiet or nil
    N.Paint()
  end)
  w.note = U.Text(host, T.small, T.why, true)
  w.note:SetPoint("TOPLEFT", T.pad, -(top + 32))
  w.note:SetWidth(WIDE - 2 * T.pad)
  w.note:SetText("Kills count by themselves. This is for one the game did not report.")
  w.rows = {}
  for i, words in ipairs({ "Next tick", "Bosses", "Ends", "Counting", "Noted" }) do
    w.rows[i] = { U.Text(host, T.body, T.label), U.Text(host, T.body, T.white, true) }
    w.rows[i][1]:SetText(words)
    w.rows[i][2]:SetWidth(WIDE - 2 * T.pad - 100)
  end
  w.wish = { U.Text(host, T.body, T.label), U.Text(host, T.body, T.white, true) }
  w.wish[1]:SetText("Wish lists")
  w.wish[2]:SetWidth(WIDE - 2 * T.pad - 100)
  -- the names behind the number: on mouse-over, and a click keeps them up (never printed: the window may be seen by others)
  w.over = CreateFrame("Frame", nil, host)
  w.over:EnableMouse(true)
  local function names(self)
    if not w.names then return end
    U.Tip(self)
    GameTooltip:SetText("No list here")
    for _, name in ipairs(w.names) do GameTooltip:AddLine(name, 1, 1, 1) end
    GameTooltip:Show()
  end
  U.On(w.over, "OnEnter", names)
  U.On(w.over, "OnLeave", function() if not w.pinned then GameTooltip:Hide() end end)
  U.On(w.over, "OnMouseUp", function(self)
    w.pinned = not w.pinned or nil
    if w.pinned then names(self) else GameTooltip:Hide() end
  end)
  U.On(w.over, "OnHide", function()
    if w.pinned then w.pinned = nil GameTooltip:Hide() end
  end)
end

local function open(how)
  if not V.Officer(V.Me()) then return say("the raid night is for officers") end
  how("night")
end

function N.Toggle() open(V.master.Toggle) end

function N.Shown() return shownTab() and true or false end

-- the running night for the main window: {start, stop, by, mine, tick (time to the next EP tick), kills = {{name, t}}}; nil when none runs
function N.Facts()
  local n = db and db.night
  if not n then return nil end
  local now, kills = V.Now(), {}
  local k = math.max(1, math.floor((now - n.start) / (n.ep.every * 60)) + 1)
  local at = n.start + k * n.ep.every * 60
  for _, x in ipairs(db.log.kills) do
    if N.Ours(n, db.log.segs, x) then kills[#kills + 1] = { name = x.name, t = x.t } end
  end
  return { start = n.start, stop = n.stop, by = n.by, mine = n.by == V.Me(), tick = at <= N.TickEnd(n) and left(math.max(0, at - now)) or nil, kills = kills }
end

function N.Hide()  -- the questions; the tab is part of the Loot window, which stays
  quiet("start")
  quiet("end")
  quiet("cleared")
  quiet("hand")
end

-- for the tour (LootTest.lua): Add missed boss, or a question's buttons (words: that one)
function N.Part(where, words)
  if where == "wish" then
    if shownTab() then return { w.wish[2] }, V.master.Frame() end
    return
  end
  if where == "boss" then
    if shownTab() then return { w.boss }, V.master.Frame() end
    return
  end
  local q = asks[where]
  if not (q and q:IsShown()) then return end
  local out = {}
  for _, b in ipairs(q.acts) do
    if b:IsShown() and (not words or b:GetText() == words) then out[#out + 1] = b end
  end
  return out, q
end

-- /sp test: whether a question shows, and "Did you clear everything?" with nothing behind its buttons
function N.Asking(where) return asks[where] and asks[where]:IsShown() and true or false end
function N.PretendCleared(pick) clearedAsk("test", pick) end

-- the end question now, whatever the time (the test shows it)
function N.AskEnd()
  local n = db.night
  if n then
    n.stop = V.Now()
    award(n, n.stop)
    n.stop, n.notYet = n.stop - GRACE, nil
    for _, k in ipairs(db.log.kills) do k.t = math.min(k.t, n.stop) end  -- a boss just killed would keep the question back
    run(n, roster(), V.Now())
  end
end

-- ---------------------------------------------------------------- called by LootVote.lua

function N.Use(store)
  db = store
  db.log = type(db.log) == "table" and db.log or {}
  for _, k in ipairs({ "segs", "kills" }) do db.log[k] = type(db.log[k]) == "table" and db.log[k] or {} end
  db.race = type(db.race) == "table" and db.race or {}  -- guild chat: lines waiting, the overview, what was heard of the other raid
  for _, k in ipairs({ "post", "over", "done" }) do db.race[k] = type(db.race[k]) == "table" and db.race[k] or {} end
end

local function beat()
  C_Timer.After(LOOK, beat)
  if V.testing then U.Try(V.test, "Real", N.Step) end
  U.Try(N, "Step")
end

function N.Loaded(shared, store)
  main = shared
  N.Use(store)
  local n = db.night
  if type(n) ~= "table" or not (n.key and n.start and n.stop and n.ep and n.done and n.made and n.by) then db.night = nil end
  born = GetTime()
  if db.race.sum then db.race.sum.again = true end
  C_Timer.After(LOOK, beat)
end

V.night = N
ns.LootNight = N
return N
