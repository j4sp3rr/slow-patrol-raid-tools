-- The main window's bar of windows, its list of pages and the pages Overview, Loot, Options and Tutorial.
-- Recruit and Bosses stay in SlowPatrol.lua and Raid.lua. First part: no WoW calls, everything handed in. Second part: the window.
-- Only what every raider may see: of a running vote nothing but the count, the time and your own answer, also for the loot master.
local _, ns = ...
local L, U = ns.Loot, ns.UI
local T = U.T
local H = {}  -- published as ns.Hub at the end, like ns.LootVote

local DOT = " \194\183 "
local BELOW = 48  -- where a part of Options begins: under the row of parts
local NOTLOADED = "This part did not load. /sp check says what your game lacks."
local GUILDONLY = "Loot and standings are for guild members"
local RECENT = 12 * 3600

-- ---------------------------------------------------------------- what is handed in, turned into lines

local PAGES = { { "tonight", "Overview" }, { "loot", "Loot" }, { "bosses", "Bosses", "lead" }, { "recruit", "Recruit", "lead" },
  { "learn", "Tutorial" }, { "options", "Options" }, { "import", "Import" } }  -- Import is for everybody: a raider brings their own wish list there
-- the parts of Options: a row on its page, no line of their own in the list of pages
local PARTS = { { "general", "General" }, { "votes", "Votes" }, { "job", "Your assignments" }, { "loottonight", "Loot tonight", "officer" } }
local PART = {}
for _, p in ipairs(PARTS) do PART[p[1]] = p[2] end
local BAR = { { "votes", "Votes" }, { "won", "Your loot" }, { "me", "Your assignments" }, { "standings", "Standings" },
  { "raidbar", "Boss bar", "lead" }, { "loot", U.RAIDWIN, "officer" },
  { "check", "Addon check", "officer" } }

local function forRole(list, role)
  local out = {}
  for _, x in ipairs(list) do
    if not x[3] or x[3] == "lead" and role.lead or x[3] == "officer" and role.officer then
      out[#out + 1] = { key = x[1], label = x[2] }
    end
  end
  return out
end
function H.Pages(role) return forRole(PAGES, role) end
function H.Parts(role) return forRole(PARTS, role) end
function H.Bar(role) return forRole(BAR, role) end

local function tierWord(tiers, key)
  if key == "pass" then return "Pass" end
  if key == "ms_roll" then return "main spec (pug)" end
  if key == "os_roll" then return "off spec (pug)" end
  if key == "roll" then return "Roll" end
  local t = key and L.Tier(tiers, key)
  return t and t.label or key == "need" and "Recipe" or key
end

local function join(...)
  local out = {}
  for i = 1, select("#", ...) do
    local x = select(i, ...)
    if x and x ~= "" then out[#out + 1] = x end
  end
  return table.concat(out, DOT)
end

-- who, tier and GP of an award or of a vote's winner
local function won(c, who, tier, gp) return join(c.who(who), tierWord(c.tiers, tier), gp and gp > 0 and gp .. " GP" or gp == 0 and "0 GP" or nil) end

-- what became of an item that nobody was awarded: c.went(vote) -> "de", "bank", "nobody", "again", "given", "off" or nil
local WENT = { de = "to the disenchanter", bank = "to the bank", nobody = "nobody wanted it", again = "put up again",
  given = "given without a vote", off = "taken off" }
local function gone(c, v)
  local how = c.went and c.went(v)
  return how and WENT[how], how
end

-- once per paint: what is taken back, and the awards of tonight oldest first. Only tonight's are sorted: the whole record is large
local function read(c)
  if c.awards then return end
  c.undone = L.Undone(c.entries)
  local of = {}
  for id, e in pairs(c.entries) do
    if e.night == c.key and (e.kind == "gp" or e.kind == "import") then of[id] = e end
  end
  local newest = L.Awards(of)
  c.awards = {}
  for i = #newest, 1, -1 do c.awards[#c.awards + 1] = newest[i] end
end

-- the votes of tonight, each with its award of the record where there is one; and the awards of tonight that have no vote here
-- c: entries, key (the night), votes, now
local function tonight(c)
  read(c)
  local undone, awards = c.undone, c.awards
  local used, votes = {}, {}
  for _, v in ipairs(c.votes) do
    if c.now - (v.at or v.till or c.now) < RECENT then
      local mine
      if v.winner then
        for _, e in ipairs(awards) do
          if not used[e.id] and e.item == v.item and e.who == v.winner.name then mine = e break end
        end
        if mine then used[mine.id] = true end
      end
      votes[#votes + 1] = { vote = v, entry = mine, changed = mine and undone[mine.id] and true or false }
    end
  end
  local rest = {}
  for _, e in ipairs(awards) do
    if not used[e.id] then rest[#rest + 1] = { entry = e, changed = undone[e.id] and true or false } end
  end
  return votes, rest
end

-- your EP of tonight: total, and on time / ticks / bosses; nil when the record has none for you
function H.EP(entries, key, me, alts, undone)
  local out
  undone = undone or L.Undone(entries)
  local person = L.Person(alts, me)
  for id, e in pairs(entries) do
    if e.kind == "ep" and e.night == key and e.who and L.Person(alts, e.who) == person and not undone[id] and not L.ANSWERS[e.why] then
      out = out or { total = 0, on_time = 0, tick = 0, boss = 0, ticks = 0, bosses = 0 }
      out.total = out.total + (e.ep or 0)
      if out[e.why] then out[e.why] = out[e.why] + (e.ep or 0) end
      if e.why == "tick" then out.ticks = out.ticks + 1 elseif e.why == "boss" then out.bosses = out.bosses + 1 end
    end
  end
  return out
end

function H.EPWords(ep)
  if not ep then return "Nothing recorded for you yet.", "" end
  local parts = {}
  if ep.on_time ~= 0 then parts[#parts + 1] = "on time " .. ep.on_time end
  if ep.ticks > 0 then parts[#parts + 1] = ep.ticks .. (ep.ticks == 1 and " tick " or " ticks ") .. ep.tick end
  if ep.bosses > 0 then parts[#parts + 1] = ep.bosses .. (ep.bosses == 1 and " boss " or " bosses ") .. ep.boss end
  return ep.total .. " for you", table.concat(parts, DOT)
end

-- the key of the night: an officer's running night, else that of the newest EP entry of the last 12 hours, else the date
function H.Night(entries, running, now, today)
  if running then return running end
  local newest
  for _, e in pairs(entries) do
    if (e.kind == "ep" or e.kind == "gp") and e.night and not L.ANSWERS[e.why] and now - e.t < RECENT and (not newest or e.t > newest.t) then newest = e end
  end
  return newest and newest.night or today
end

local function running(c, v)
  local count = v.count and v.of and v.count .. " of " .. v.of or nil
  return count, c.paused and "paused" or c.left(v) .. "s"
end

-- The evening so far, oldest first: {t, id, words, kind, ...}
-- c: entries, key, me, alts, tiers, votes, now, kills (officers: not yet given), start (officers), paused, left(vote), item(id, name), who(name),
-- proposed(vote) (loot master, after the close)
function H.Evening(c)
  read(c)
  local out, undone = {}, c.undone
  local function add(line) line.n = #out out[#out + 1] = line end
  local start, kills, person = nil, {}, L.Person(c.alts, c.me)
  for id, e in pairs(c.entries) do
    if e.kind == "ep" and e.night == c.key and not undone[id] then
      if e.why == "on_time" then
        if not start or e.t < start.t then start = { t = e.t, ep = e.ep } end
      elseif e.why == "boss" and e.name then
        local k = kills[e.name] or { t = e.t, ep = e.ep, name = e.name }
        kills[e.name] = k
        k.t = math.min(k.t, e.t)
        if e.who and L.Person(c.alts, e.who) == person then k.got = true end
      end
    end
  end
  if start or c.start then
    add({ t = start and start.t or c.start, id = "start", kind = "start", ep = start and start.ep,
      words = join("Raid night started", start and start.ep .. " EP for being on time") })
  end
  for _, k in ipairs(c.kills or {}) do
    kills[k.name] = kills[k.name] or { t = k.t, name = k.name }
  end
  for name, k in pairs(kills) do
    add({ t = k.t, id = "boss " .. name, kind = "boss", ep = k.ep, got = k.got, words = join(name .. " killed", k.ep and k.ep .. " EP") })
  end
  local votes, rest = tonight(c)
  local function award(e, changed)
    add({ t = e.t, id = "award " .. e.id, kind = "award", entry = e, changed = changed,
      words = join(c.item(e.item, e.name), changed and join(c.who(e.who), "changed") or won(c, e.who, e.tier, e.gp)) })
  end
  for _, x in ipairs(rest) do award(x.entry, x.changed) end
  for _, x in ipairs(votes) do
    local v = x.vote
    if x.entry then
      award(x.entry, x.changed)
      out[#out].vote = v
    else
      local words
      if v.winner then
        words = won(c, v.winner.name, v.winner.tier, v.winner.gp)
      elseif not v.closed then
        local count, secs = running(c, v)
        words = join("vote running", count, secs)
      else
        local name = c.proposed(v)
        words = gone(c, v) or join("vote closed", name and "winner " .. c.who(name))
      end
      add({ t = v.at or c.now, id = "vote " .. v.from .. " " .. v.id, kind = "vote", vote = v, words = join(c.item(v.item), words) })
    end
  end
  table.sort(out, function(a, b)
    if a.t ~= b.t then return a.t < b.t end
    return a.id < b.id
  end)
  return out
end

-- the Loot page's list, oldest first: {t, id, title, words, state, vote, entry}
-- c as H.Evening, and officer
function H.Votes(c)
  local votes, rest = tonight(c)
  local out = {}
  local function mine(v) return v.mine and tierWord(v.tiers or c.tiers, v.mine) end
  local function awarded(name, tier, gp, changed, answer)
    if changed then return join(c.officer and "awarded", c.who(name), "changed") end
    if c.officer then return join("awarded", won(c, name, tier, gp)) end
    if name == c.me then return join("you won it", tierWord(c.tiers, tier), gp and gp .. " GP") end
    return join(won(c, name, tier, gp), answer and "you: " .. answer)
  end
  for _, x in ipairs(votes) do
    local v, e = x.vote, x.entry
    local line = { t = v.at or c.now, id = "vote " .. v.from .. " " .. v.id, title = c.item(v.item), vote = v, entry = e }
    if v.winner then
      line.state = "awarded"
      line.words = awarded(v.winner.name, v.winner.tier, v.winner.gp, x.changed, mine(v))
    elseif not v.closed then
      line.state = "running"
      local count, secs = running(c, v)
      if c.officer then
        line.words = join(c.paused and "paused" or "running", count and count .. " answered", not c.paused and secs or nil)
      else
        line.words = join(c.paused and "paused" or "running", not c.paused and secs or nil, mine(v) and "you: " .. mine(v) or "you have not answered")
      end
    else
      local words, how = gone(c, v)
      line.state = how and how ~= "nobody" and "done" or "closed"  -- "nobody wanted it" still waits for a decision
      local name = not words and c.officer and c.proposed(v)
      line.words = join("closed", name and "winner " .. c.who(name), words or "not awarded yet", not c.officer and mine(v) and "you: " .. mine(v) or nil)
    end
    out[#out + 1] = line
  end
  for _, x in ipairs(rest) do
    local e = x.entry
    out[#out + 1] = { t = e.t, id = "award " .. e.id, title = c.item(e.item, e.name), entry = e, state = "awarded",
      words = awarded(e.who, e.tier, e.gp, x.changed) }
  end
  table.sort(out, function(a, b)
    if a.t ~= b.t then return a.t < b.t end
    return a.id < b.id
  end)
  return out
end

-- the reason line's parts from the grey buttons of a page: {{label, why}}
function H.Reasons(greys)
  local order, by = {}, {}
  for _, g in ipairs(greys) do
    if not by[g[2]] then
      order[#order + 1], by[g[2]] = g[2], {}
    end
    table.insert(by[g[2]], g[1] or "A button")  -- without words it is still said why it is grey
  end
  local out = {}
  for _, why in ipairs(order) do
    local list = by[why]
    local words = #list == 1 and list[1] or table.concat(list, ", ", 1, #list - 1) .. " and " .. list[#list]
    if why == "In a fight" then
      out[#out + 1] = "! In a fight: " .. words .. (#list == 1 and " works" or " work") .. " again when it ends."
    else
      out[#out + 1] = "! " .. words .. ": " .. why:gsub("%.$", "") .. "."
    end
  end
  return out
end

-- ---------------------------------------------------------------- the window

local V, M, N, Hand, Pick, Test, Raid = ns.LootVote, ns.LootMaster, ns.LootNight, ns.LootHand, ns.LootPick, ns.LootTest, ns.Raid
local WIDE, TALL, SIDE, HEAD, NOTES = 1010, 600, 160, 91, 42
local LEFT, HIGH = SIDE + 1, TALL - HEAD - NOTES  -- where a page starts, how high it is

local win, shell, chrome, sub, reason
local frames, painters = {}, {}
local nav, barButtons, role = {}, {}, {}
local tabs, tabLine, tabButtons = nil, nil, {}  -- the row of parts on the page of Options
local current, boxed, note, ticking
local content, barNeed = WIDE - LEFT, 0  -- how wide a page is now
local needed = content  -- what the pages asked for: never less again. Pages are built this wide; a wider window leaves room
local chosen, picked  -- the line chosen on Tonight and on Loot
local opened  -- the new raid for which the line "Last raid" was pressed

local function try(part, name, ...) return U.Try(part, name, ...) end
local function db()
  SlowPatrolDB.hub = type(SlowPatrolDB.hub) == "table" and SlowPatrolDB.hub or {}
  return SlowPatrolDB.hub
end

local function loot() return V and M end
local function me() return V and try(V, "Me") end

local function roles()
  -- inside the tour's pretend evening everybody would pass for what it needs: what was read before it counts
  if V and V.testing and Test and Test.role then return Test.role end
  local r = {}
  r.officer = V and try(V, "Officer", me()) and true or false
  local f = Raid and try(Raid, "Facts")
  local marked
  if V then marked = try(V, "Lead", me()) end  -- nil: the website sent no list
  r.listed = marked ~= nil
  -- without the loot part nobody can be told to be an officer: then these pages are everybody's, as before
  if r.listed then r.lead = marked
  else r.lead = r.officer or not V or db().lead == "always" or f and f.rank > 0 and f.inRaid and true or false end
  return r
end
H.Roles = roles

local function text(parent, height, hex, x, y, width, wrap)
  local t = U.Text(parent, height, hex, wrap)
  t:SetPoint("TOPLEFT", x, -y)
  t:SetWidth(width)
  if not wrap then t:SetHeight(height + 3) end  -- wrapping words are as high as they are
  return t
end

local function show(thing, on)
  if on then thing:Show() else thing:Hide() end
end

local function frame()
  local f = CreateFrame("Frame", nil, chrome)
  f:SetPoint("TOPLEFT", win, "TOPLEFT", LEFT, -HEAD)
  f:SetSize(content, HIGH)
  f:Hide()
  return f
end

local function scroller(parent, x, y, width, height)
  local s = U.Scroll(parent)
  s:SetPoint("TOPLEFT", x, -y)
  s:SetSize(width, height)
  local list = CreateFrame("Frame", nil, s)
  list:SetSize(width, 1)
  s:SetScrollChild(list)
  return s, list
end

-- a button that looks like a line of a list
local FLAT = { normal = { T.window, 0, T.window, T.text }, hover = { "2a2f38", 0, "2a2f38", "ffffff" }, pressed = { T.field, 0, T.field, T.head },
  on = { T.current, 0, T.current, T.head }, off = { T.window, 0, T.window, T.grey } }

local function flat(parent, words, onClick)
  return U.Button(parent, words, onClick, { looks = FLAT })
end

-- ---------------------------------------------------------------- what the parts know now

local function day() return date("%Y-%m-%d", V.Now() - 6 * 3600) end

local function context()
  if not loot() then return nil end
  local entries = try(V, "Entries")
  if not entries then return nil end
  local set, now = V.Settings(), V.Now()
  local night = N and try(N, "Facts")
  local who = me()
  return { entries = entries, me = who, alts = set.alts, tiers = set.tiers, votes = V.votes, now = now, officer = role.officer,
    night = night, key = H.Night(entries, N and try(N, "Key"), now, day()),
    kills = night and night.kills, start = night and night.start,
    paused = try(V, "Locked") and true or false,
    left = function(v) return try(V, "Left", v) or 0 end,
    item = function(id, name) return name or id and V.ItemName(id) or "?" end,
    who = function(name) return name and V.Color(name) or "?" end,
    proposed = function(v)
      if role.officer and v.from == who and v.closed then return (try(M, "Result", v.id)) end
    end,
    went = function(v)
      if v.winner or not v.closed then return nil end
      local how = role.officer and v.from == who and try(M, "Settled", v.id) or v.went
      if how then return how end
      if not v.rows then return (v.count or 0) == 0 and "nobody" or nil end  -- nobody answered: no result lines are sent
      for _, r in ipairs(v.rows) do
        if r.roll or r.tier ~= "pass" then return nil end
      end
      return "nobody"
    end }
end

-- ---------------------------------------------------------------- the bar of windows

-- state words, why grey, lit; pressed: what a click does
local function bar(key)
  local f = Raid and try(Raid, "Facts")
  if key == "votes" then
    if not loot() then return "not loaded", NOTLOADED end
    local n = 0
    for _, v in ipairs(V.votes or {}) do
      if not v.closed then n = n + 1 end
    end
    if n == 0 then return "none running", "No vote is running" end
    return n .. (try(V, "Locked") and " paused" or " running"), nil, true
  elseif key == "won" then
    if not Hand then return "not loaded", NOTLOADED end
    local held, changed = try(Hand, "Held")
    local n = 0
    for _, h in ipairs(held or {}) do n = n + #h.items end
    if n == 0 and (changed or 0) == 0 then return "nothing", "Nobody holds loot for you" end
    return n .. " waiting", nil, true
  elseif key == "me" then
    if not f then return "not loaded", NOTLOADED end
    return f.meHidden and "hidden" or "shown", nil, not f.meHidden
  elseif key == "check" then
    if not ns.Check then return "not loaded", NOTLOADED end
    local open = try(ns.Check, "Shown")
    return try(ns.Check, "State"), nil, open
  elseif key == "raidbar" then
    if not f then return "not loaded", NOTLOADED end
    return f.bar and "shown" or "hidden", nil, f.bar
  end
  local part, asked = V, "StandingsShown"
  if key == "loot" then part, asked = M, "Shown" end
  if not part then return "not loaded", NOTLOADED end
  local open = try(part, asked)
  return open and "open" or "closed", nil, open
end

local PRESS = {
  votes = function() try(V, "Reopen") end,
  won = function() try(Hand, "Won") end,
  me = function() try(Raid, "ToggleOwn") end,
  standings = function() try(V, "ToggleStandings") end,
  raidbar = function() try(Raid, "ToggleBar") end,
  loot = function() try(M, try(M, "Shown") and "Hide" or "Toggle") end,
  check = function() try(ns.Check, try(ns.Check, "Shown") and "Hide" or "Open") end,
}
-- ---- the list "Windows": every window with its state in words, on the Boss bar and behind the minimap button's right click (design C4)

local function windowNamed(name)
  for _, w in ipairs(U.Windows()) do
    if w.named == name and w:IsShown() then return w end
  end
end

-- per window: the name of its frame, its state word, and how it is opened when it is not. The three loot lines are one after the merge with "Loot"
local WINDOWS = {
  raidbar = { frame = "SlowPatrolRaidBar" },
  votes = {},
  won = { frame = "SlowPatrolWon" },
  me = { frame = "SlowPatrolMine", open = function()  -- with the bar open the assignment is in the bar: then the bar is pointed at
    local f = Raid and try(Raid, "Facts")
    if f and f.meHidden then try(Raid, "ToggleOwn") end
    local bar_ = try(Raid, "InTheBar") and windowNamed("SlowPatrolRaidBar")
    if bar_ then
      if bar_.Raise then bar_:Raise() end
      U.Flash(bar_)
    end
  end },
  standings = { frame = "SlowPatrolStandings" },
  loot = { frame = "SlowPatrolLoot" },
  notes = { label = "Notes", state = function() local f = Raid and try(Raid, "Facts") return f and f.notes or "not loaded" end },
  order = { label = "Tank order", frame = "SlowPatrolTanks", state = function() return try(Raid, "OrderShown") and "open" or "closed" end,
    open = function() try(Raid, "OpenOrder") end },
  check = { label = "Addon check", frame = "SlowPatrolCheck", state = function() return try(ns.Check, "State") or "not loaded" end,
    open = function() try(ns.Check, "Open") end },
  main = { label = "Main window", frame = "SlowPatrolFrame", state = function() return ns.Main.Shown() and "open" or "closed" end,
    open = function() ns.Main.Show() end },
}

local function pickWindow(key)
  if key == "back" then return U.PutBack() end
  local entry = WINDOWS[key]
  local w = entry.frame and windowNamed(entry.frame)
  if not w then
    if entry.open then entry.open() else PRESS[key]() end
    w = entry.frame and windowNamed(entry.frame)
  else
    if w.Raise then w:Raise() end
    U.Flash(w)
  end
  if current then H.Paint() end
end

-- anchor: the button the list opens from. The Boss bar is its first line
function H.Windows(anchor)
  local now = roles()
  local keys = {}
  for _, d in ipairs(H.Bar(now)) do
    if d.key == "raidbar" then table.insert(keys, 1, d) elseif d.key ~= "check" then keys[#keys + 1] = d end  -- after Tank order, below
  end
  if now.lead then keys[#keys + 1] = { key = "notes", label = WINDOWS.notes.label } end
  if now.lead or try(Raid, "Asked") then keys[#keys + 1] = { key = "order", label = WINDOWS.order.label } end
  if now.officer and ns.Check then keys[#keys + 1] = { key = "check", label = WINDOWS.check.label } end
  keys[#keys + 1] = { key = "main", label = WINDOWS.main.label }
  local options = {}
  for i, d in ipairs(keys) do
    local entry = WINDOWS[d.key]
    options[i] = { d.label .. DOT .. (entry.state and entry.state() or (bar(d.key))), d.key }
  end
  options[#options + 1] = { "Put every window back", "back" }
  U.Choose(anchor, options, function(key)
    if key == "notes" then return try(Raid, "ChooseNotes", anchor) end
    pickWindow(key)
  end, "")
end

-- the longest words under each name, so that a button never changes its width
local LONGEST = { votes = "none running", won = "20 waiting", me = "not loaded", standings = "not loaded",
  raidbar = "not loaded", loot = "not loaded",
  check = "40 without the addon" }

local function layBar()
  local x = T.pad + 58
  for _, b in pairs(barButtons) do b:Hide() end
  local last
  for _, d in ipairs(H.Bar(role)) do
    local b = barButtons[d.key]
    if not b then
      b = U.Button(chrome, d.label, function(self)
        PRESS[self.key]()
        H.Paint()
        U.Try(Test, "Look")
      end)
      b.key = d.key
      b.label:ClearAllPoints()
      b.label:SetPoint("CENTER", 0, 8)
      b.state = U.Text(b, T.small, T.why)
      b.state:SetPoint("CENTER", 0, -10)
      b.wide = math.max(72, U.Width(d.label, T.body), U.Width(LONGEST[d.key], T.small)) + 2 * T.tight
      barButtons[d.key] = b
    end
    if last and not last.lead and (d.key == "raidbar" or d.key == "loot") then x = x + T.gap end
    last = { lead = d.key == "raidbar" or d.key == "loot" }
    b:SetSize(b.wide, 40)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", win, "TOPLEFT", x, -42)
    x = x + b.wide + T.gap
    b:Show()
  end
  barNeed = x - T.gap + T.pad
end

local function paintBar()
  for _, d in ipairs(H.Bar(role)) do
    local b = barButtons[d.key]
    local words, why, lit = bar(d.key)
    if b then
      U.Able(b, why, lit)
      b.state:SetText(words)
      U.Ink(b.state, why and T.grey or T.why)
    end
  end
end

-- ---------------------------------------------------------------- Tonight

-- no night running or recent: the newest night of the record stays on Tonight
-- -> {key, from, till, bosses} or nil; false when the record holds no night at all
function H.Last(entries, votes, running_, now)
  if running_ then return end
  for _, v in ipairs(votes) do
    if now - (v.at or v.till or now) < RECENT then return end
  end
  local newest
  local undone = L.Undone(entries)  -- an evening with nothing but an undone award was no raid
  for id, e in pairs(entries) do
    if (e.kind == "ep" or e.kind == "gp") and e.night and not undone[id] and not L.ANSWERS[e.why] and (not newest or e.t > newest.t) then newest = e end
  end
  if not newest then return false end
  if now - newest.t < RECENT then return end
  local out, seen = { key = newest.night, from = newest.t, till = newest.t, bosses = 0 }, {}
  for id, e in pairs(entries) do
    if e.night == newest.night and (e.kind == "ep" or e.kind == "gp") and not undone[id] then
      out.from, out.till = math.min(out.from, e.t), math.max(out.till, e.t)
      if e.why == "boss" and e.name and not seen[e.name] then seen[e.name], out.bosses = true, out.bosses + 1 end
    end
  end
  return out
end

local dayWords = U.Day

-- the planned start of the imported raid, when known; and whether that raid is tonight's
local function plannedFor(fresh)
  local today, start = date("%Y-%m-%d", V.Now() - 6 * 3600), nil
  for _, p in ipairs(V.Settings().nights) do
    if date("%Y-%m-%d", p.start - 6 * 3600) == (fresh.date or today) then start = p.start end
  end
  return start, not fresh.date or fresh.date == today  -- without a date the line under it shows today
end

-- the imported raid, for the empty list: its title, its day and, when known, the start
local function tonightWords(fresh)
  local start, tonight_ = plannedFor(fresh)
  local day = fresh.date
  if start then
    day = dayWords(start)
  elseif day then  -- noon of "2026-12-27", in days since 1970 (the game's time() takes no table everywhere)
    local y, m, d = day:match("(%d+)-(%d+)-(%d+)")
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m <= 2 then y, m = y - 1, m + 12 end
    local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) + math.floor((153 * (m - 3) + 2) / 5) + d - 719469
    day = dayWords(days * 86400 + 43200)
  else
    day = dayWords(V.Now())
  end
  return (tonight_ and "Tonight: " or "Next raid: ") .. fresh.title .. "\n" .. day .. (start and ", starts " .. date("%H:%M", start) or "") .. "\nNothing has happened yet."
end

local ROWS, FACT = 26, 36
local LISTW, DT = 390, 100
local FACTS = { "Raid", "Raid night", "Boss", "Assignments", "EP tonight", "Your loot", "Loot", "Your points" }

local function factLines(c, f)
  local out = {}
  local function put(one, two) out[#out + 1] = { one or "", two or "" } end
  local none, later = "Shown as soon as the raid leader", "posts a boss."
  if not f then
    put(NOTLOADED) put("") put(NOTLOADED) put(NOTLOADED)
  else
    local lead = role.lead
    if lead and f.title then
      put(join(f.title, f.here and f.here .. " of " .. f.of .. " here"), f.missing and "missing " .. f.missing)
    elseif lead and not f.data then
      put(f.inRaid and f.count .. " in the raid" or "You are not in a raid group", "Paste the groups to see who is missing.")
    else
      put(f.inRaid and f.count .. " in the raid" or "You are not in a raid group")
    end
    local n = c and c.night
    if role.officer and (n or not V.testing) then  -- the tour's evening without a night: its start, as a raider reads it
      if n then
        put(join("Started " .. date("%H:%M", n.start), "ends " .. date("%H:%M", n.stop), n.mine and "you count" or n.by .. " counts"),
          n.tick and "Next tick in " .. n.tick or "No tick left, the night ends")
      else
        put(#V.Settings().nights > 0 and "Not started: starts by itself in the raid" or "Not started: you are asked in the raid")
      end
    elseif c then
      local start
      for _, e in pairs(c.entries) do
        if e.kind == "ep" and e.why == "on_time" and e.night == c.key and (not start or e.t < start) then start = e.t end
      end
      local plan
      for _, p in ipairs(V.Settings().nights) do
        if start and start >= p.start - 7200 and start < p.stop then plan = p end
      end
      put(start and join("Started " .. date("%H:%M", start), plan and "planned until " .. date("%H:%M", plan.stop))
        or "Shown when the first EP of the night comes in.")
    else
      put(NOTLOADED)
    end
    if lead then
      put(f.boss and join(f.nr .. " of " .. f.bosses, f.boss) or "Import the website's groups first", f.next and "Next: " .. f.next)
    else
      put(f.own and f.own.boss or none, not f.own and later or "")
    end
    if f.own then
      local lines = {}
      for i, l in ipairs(f.own.lines) do lines[i] = l.label .. (l.text ~= "" and ": " .. l.text or "") end
      put(join(f.own.group and "Group " .. f.own.group, lines[1] or "nothing special on this boss"), table.concat(lines, DOT, 2))
    else
      put(none, later)
    end
  end
  if not c or not V.InGuild() then
    local words = c and GUILDONLY or NOTLOADED
    put(words) put(words) put(words) put(words)
    return out
  end
  read(c)
  put(H.EPWords(H.EP(c.entries, c.key, c.me, c.alts, c.undone)))
  local last, count = nil, 0
  for _, e in ipairs(c.awards) do  -- oldest first
    if e.who == c.me and not c.undone[e.id] then
      last, count = e, count + 1
    end
  end
  local held = Hand and try(Hand, "Held") or {}
  local holders = {}
  for i, h in ipairs(held) do holders[i] = c.who(h.holder) .. " has it for you" end
  put(last and join(c.item(last.item, last.name), tierWord(c.tiers, last.tier), last.gp and last.gp .. " GP", count > 1 and count .. " items tonight")
    or "Nothing won yet tonight.", table.concat(holders, DOT))
  local p = Pick and try(Pick, "Facts")
  if not p then
    put(NOTLOADED)
  elseif role.officer then
    local hand, counts = Hand and try(Hand, "Counts"), ""
    if hand and hand > 0 then counts = try(Hand, "CountWords", try(Hand, "Counts")) end
    put(join((p.on or p.group) and "You pick up" or p.holder and c.who(p.holder) .. " collects the loot"
      or p.auto and "Picks up as loot master" or "Picking up by hand",
      p.de and "disenchanter " .. c.who(p.de) or "no disenchanter"), hand == 0 and "Nothing to hand out" or counts)
  elseif p.holder then
    put(c.who(p.holder) .. " collects the loot for the vote", "Your addon passes on the rolls for you")
  else
    put("No officer collects the loot for you now.")
  end
  local night = c.last
  if night then
    if not (f and f.inRaid) then out[1] = { "You are not in a raid now", "" } end
    out[2] = { join(dayWords(night.from), date("%H:%M", night.from) .. " to " .. date("%H:%M", night.till)), "" }
    out[3] = { night.bosses .. " killed", "" }
    out[4] = { "|cff" .. T.grey .. "None: they come with the next raid|r", "" }
    if not last then out[6] = { "Nothing won that night", table.concat(holders, DOT) } end
    local n = 0
    for _, e in ipairs(c.awards) do
      if not c.undone[e.id] then n = n + 1 end
    end
    out[7] = { n .. (n == 1 and " item" or " items") .. " handed out", "" }
  end
  local words = try(V, "Status")
  if L.Newest(c.entries) then
    local ep, gp, pr = L.Of(V.Standings(), c.me, V.Settings().base, c.alts)
    put(("EP %d%sGP %d%sPR %.2f"):format(ep, DOT, gp, DOT, pr), words)
  else
    put((role.lead or role.officer) and "Unknown until the website's text is pasted" or "Unknown until an officer with the addon is online")
  end
  return out
end

local function buildTonight()
  local f = frame()
  local h = HIGH - 8
  f.scroll, f.list = scroller(f, T.pad, 8, LISTW - 22, h)
  f.empty = text(f, T.body, T.why, T.pad, 12, LISTW - 22)
  f.empty:SetWordWrap(true)
  f.empty:SetHeight(0)
  f.last = text(f, T.body, T.head, T.pad, 8, LISTW - 22)
  f.stays = text(f, T.small, T.why, T.pad, 26, LISTW - 22)
  f.lines = {}
  f.back = flat(f, "Last raid", function(self)
    opened = self.goes
    H.Paint()
  end)
  f.back:SetPoint("BOTTOMLEFT", T.pad, 4)
  f.back:Hide()
  local edge = U.Line(f, T.edge, true)
  edge:SetPoint("TOPLEFT", T.pad + LISTW, -8)
  edge:SetPoint("BOTTOMLEFT", T.pad + LISTW, 4)
  local x = T.pad + LISTW + 14
  f.facts = {}
  for i, name in ipairs(FACTS) do
    local y = 8 + (i - 1) * FACT
    local room = content - x - DT - T.pad
    f.facts[i] = { text(f, T.body, T.label, x, y, DT - 6), text(f, T.body, T.white, x + DT, y, room), text(f, T.small, T.why, x + DT, y + 17, room) }
    f.facts[i][1]:SetText(name)
    if i == #FACTS then  -- "No points recorded yet. ..." is long
      f.facts[i][3]:SetHeight(0)
      f.facts[i][3]:SetWordWrap(true)
    end
  end
  local y = 8 + #FACTS * FACT
  local room = content - x - T.pad
  -- the officers' ninth line: who lacks the addon (Check.lua)
  f.addon = { text(f, T.body, T.label, x, y, DT - 6), text(f, T.body, T.white, x + DT, y, room - DT),
    text(f, T.small, T.why, x + DT, y + 17, room - DT) }
  f.addon[1]:SetText("Addon")
  local rule = U.Line(f, T.rule)
  f.what = { text(f, T.small, T.label, x, 0, room), text(f, T.body, T.white, x, 0, room), text(f, T.body, T.white, x, 0, room),
    text(f, T.small, T.why, x, 0, room) }
  f.to = U.Button(f, "Show in Loot", function()
    picked = f.to.goes
    H.Go("loot")
  end)
  -- what is chosen in the list: under the lines, one lower for an officer
  function f.place(more)
    local top = y + (more and FACT or 0) + 24
    rule:ClearAllPoints()
    rule:SetPoint("TOPLEFT", x, -top)
    rule:SetPoint("TOPRIGHT", -T.pad, -top)
    for i, t in ipairs(f.what) do
      t:ClearAllPoints()
      t:SetPoint("TOPLEFT", x, -(top + ({ 6, 22, 40, 58 })[i]))
    end
    f.to:ClearAllPoints()
    f.to:SetPoint("TOPLEFT", x, -(top + 76))
  end
  f.place(false)
  return f
end

local function chosenWords(c, line)
  if line.kind == "boss" then
    return { line.words, line.ep and line.ep .. " EP for everybody in the raid" or "Its EP is not given yet.", line.got and "You got it." or "" }
  elseif line.kind == "start" then
    return { line.words, "", "" }
  end
  local v, e = line.vote, line.entry
  if v and not v.closed and not v.winner then
    local count, secs = running(c, v)
    return { c.item(v.item), join(count and count .. " answered", secs),
      v.mine and "Your answer: " .. tierWord(v.tiers or c.tiers, v.mine) or "You have not answered yet" }
  end
  if line.changed then return { c.item(e.item, e.name), join(c.who(e.who), "changed"), "" } end
  local why = ""
  if role.officer and v and v.from == c.me then
    local name, reason_ = try(M, "Result", v.id)
    if reason_ and (not v.winner or v.winner.name == name) then why = reason_ end
  end
  local winner = e and won(c, e.who, e.tier, e.gp) or v.winner and won(c, v.winner.name, v.winner.tier, v.winner.gp)
  local went = not winner and v and gone(c, v)
  if went then return { c.item(v.item), (went:gsub("^%l", string.upper)), "" } end
  local proposed = not winner and c.proposed(v)
  return { e and c.item(e.item, e.name) or c.item(v.item),
    winner and "Winner " .. winner or proposed and "Winner " .. c.who(proposed) .. DOT .. "not awarded yet" or "Not awarded yet", why }
end

local function paintTonight(f)
  local c = context()
  local guild = c and V.InGuild()
  local night
  local fresh = guild and N and try(N, "Fresh")
  local last  -- with a new raid imported, the last one is a line at the foot of the list that opens it
  if guild and fresh then  -- the newest raid before today's, also a few hours after it
    local earlier = {}
    for id, e in pairs(c.entries) do
      if fresh.old(e.t) then earlier[id] = e end
    end
    local votes = {}
    for _, v in ipairs(c.votes) do
      if v.at and fresh.old(v.at) then votes[#votes + 1] = v end
    end
    last = H.Last(earlier, votes, N and try(N, "Key"), c.now + 7 * 86400)
  elseif guild then
    last = H.Last(c.entries, c.votes, N and try(N, "Key"), c.now)
  end
  if fresh and last and opened ~= fresh.id then
    night = nil
  else
    night = last
  end
  if fresh and not night then  -- tonight: nothing of an earlier raid
    local votes = {}
    for _, v in ipairs(c.votes) do
      if v.at and not fresh.old(v.at) then votes[#votes + 1] = v end
    end
    -- in a raid group what tonight has of its own stays; outside one, today's date may still be the last raid's
    c.key, c.votes, c.kills, c.start = V.InRaid() and day() or fresh.id, votes, nil, nil
  end
  if fresh and last then
    f.back:SetText(night and (select(2, plannedFor(fresh)) and "Back to tonight" or "Back to the next raid") or "Last raid: " .. dayWords(last.from) .. ", " .. last.bosses .. (last.bosses == 1 and " boss" or " bosses"))
    f.back.goes = not night and fresh.id or nil
    f.back:SetSize(LISTW - 22, T.high)
  end
  show(f.back, fresh and last)
  if night then c.key, c.last, c.awards, c.kills, c.start = night.key, night, nil, nil, nil end
  local lines = guild and H.Evening(c) or {}
  f.last:SetText(night and "Last raid: " .. dayWords(night.from) or "")
  f.stays:SetText(night and "Stays here until the next raid night starts." or "")
  local top = night and 48 or 8
  f.scroll:ClearAllPoints()
  f.scroll:SetPoint("TOPLEFT", T.pad, -top)
  f.scroll:SetHeight(HIGH - top - (fresh and last and T.high + 8 or 0))
  f.facts[5][1]:SetText(night and "EP that night" or FACTS[5])
  local found
  for i, line in ipairs(lines) do
    local b = f.lines[i]
    if not b then
      b = flat(f.list, "", function(self) chosen = self.line H.Paint() end)
      b.time = text(b, T.body, T.label, 6, 5, 44)
      b.what = text(b, T.body, T.text, 56, 5, LISTW - 22 - 60)
      f.lines[i] = b
    end
    b:SetSize(LISTW - 22, ROWS)
    b:SetPoint("TOPLEFT", 0, -(i - 1) * ROWS)
    b.line = line.id
    b.time:SetText(date("%H:%M", line.t))
    b.what:SetText(line.words)
    U.Able(b, nil, line.id == chosen)
    b:Show()
    if line.id == chosen then found = line end
  end
  for i = #lines + 1, #f.lines do f.lines[i]:Hide() end
  f.list:SetHeight(math.max(1, #lines) * ROWS)
  f.empty:ClearAllPoints()
  f.empty:SetPoint("TOPLEFT", T.pad, -(night and top + 4 or 12))
  f.empty:SetText(not c and NOTLOADED or not guild and GUILDONLY or #lines > 0 and "" or fresh and not night and tonightWords(fresh)
    or night == false and "No raid yet\nThis list fills when a raid night starts." or "Nothing has happened yet tonight.")
  for i, words in ipairs(factLines(c, Raid and try(Raid, "Facts"))) do
    f.facts[i][2]:SetText(words[1])
    f.facts[i][3]:SetText(words[2])
  end
  local words_, more
  if ns.Check then words_, more = try(ns.Check, "Summary") end
  for i, t in ipairs(f.addon) do
    show(t, words_ ~= nil)
    if i > 1 and words_ then t:SetText(i == 2 and words_ or more) end
  end
  f.place(words_ ~= nil)
  local picked_ = found
  found = found or lines[#lines]  -- nothing chosen: the newest line, so that no part is empty
  local shown = found and chosenWords(c, found) or { "Bosses, votes and awards of the night show here.", "", "" }
  f.what[1]:SetText(found and date("%H:%M", found.t) .. DOT .. (picked_ and "chosen in the list" or "the newest line" .. DOT .. "click a line in the list for another") or "")
  for i = 1, 3 do f.what[i + 1]:SetText(shown[i]) end
  f.to.goes = found and (found.vote and "vote " .. found.vote.from .. " " .. found.vote.id or found.kind == "award" and found.id) or nil
  show(f.to, f.to.goes)
  show(f.scroll, #lines > 0)
end

-- ---------------------------------------------------------------- Loot

local VOTES, ITEM, RES = 290, 44, 22
local COLS = { { "Name", 0, 205 }, { "Answer", 211, 130 }, { "PR", 347, 42 }, { "Roll", 395, 36 }, { "", 437, 60 } }
local LOW = 128  -- what is yours, your wish list and the officer's buttons
local ANS = HIGH - LOW  -- follows the window's height; the list and the result; under them what is yours and the officer's buttons

local function buildLoot()
  local f = frame()
  f.scroll, f.list = scroller(f, T.pad, 8, VOTES - 22, ANS - 8)
  f.empty = text(f, T.body, T.why, T.pad, 12, VOTES - 22, true)
  f.lines = {}
  local edge = U.Line(f, T.edge, true)
  edge:SetPoint("TOPLEFT", T.pad + VOTES, -8)
  edge:SetPoint("BOTTOMLEFT", T.pad + VOTES, HIGH - ANS)
  local x = T.pad + VOTES + 14
  local room = content - x - T.pad
  f.title = U.Text(f, T.title, T.head, false, true)
  f.title:SetPoint("TOPLEFT", x, -8)
  f.title:SetSize(room, 19)
  f.info = text(f, T.body, T.label, x, 30, room)
  f.heads = {}
  for i, col in ipairs(COLS) do
    f.heads[i] = text(f, T.small, T.label, x + col[2], 52, col[3])
    f.heads[i]:SetText(col[1])
  end
  f.resScroll, f.res = scroller(f, x, 68, room - 22, ANS - 68 - 40)
  f.rows = {}
  local low = CreateFrame("Frame", nil, f)
  low:SetSize(content, LOW)
  f.low = low
  f.winner = text(low, T.body, T.white, x, -36, room)
  f.why = text(low, T.small, T.why, x, -18, room)
  local rule = U.Line(low, T.rule)
  rule:SetPoint("TOPLEFT", T.pad, -2)
  rule:SetPoint("TOPRIGHT", -T.pad, -2)
  f.yours = { text(low, T.body, T.label, T.pad, 8, 90), text(low, T.body, T.white, T.pad + 100, 8, content - 2 * T.pad - 100) }
  f.yours[1]:SetText("Your loot")
  f.collect = { text(low, T.body, T.label, T.pad, 28, 90), text(low, T.body, T.white, T.pad + 100, 28, content - 2 * T.pad - 100) }
  f.collect[1]:SetText("Tonight")
  if ns.Wish then
    local button = U.Button(low, "Paste my list", function() H.Open("import") end)
    button:SetPoint("TOPRIGHT", low, "TOPRIGHT", -T.pad, -50)
    local mine = U.Button(low, "Show my list", function() try(V, "ShowMine") end)
    mine:SetPoint("TOPRIGHT", button, "TOPLEFT", -T.gap, 0)
    f.wish = { text(low, T.body, T.label, T.pad, 56, 90), text(low, T.body, T.white, T.pad + 100, 56, content - 3 * T.pad - 100 - button.need), button, mine }
    f.wish[1]:SetText("Wish list")
  end
  function f.stretch()
    f.scroll:SetHeight(ANS - 8)
    f.resScroll:SetHeight(ANS - 68 - 40)
    local wide = content - x - T.pad - 22  -- the results, their scroll bar and the winner's line follow the width
    f.resScroll:SetWidth(wide)
    f.res:SetWidth(wide)
    for _, r in ipairs(f.rows) do r.back:SetWidth(wide) end
    low:SetPoint("TOPLEFT", 0, -ANS)
    low:SetWidth(content)
  end
  f.stretch()
  return f
end

local function officerRow(f)
  if f.acts then return end
  f.count = text(f.low, T.body, T.why, T.pad, 89, 250)
  f.acts = {}
  local x = -T.pad
  for i, b in ipairs({ { "Copy for the website", function() try(V, "Copy") end }, { "Open Loot", function() try(M, "Goto", "now") end } }) do
    local button = U.Button(f.low, b[1], b[2])
    button:SetPoint("TOPRIGHT", f.low, "TOPRIGHT", x, -84)
    x = x - button.need - T.gap
    f.acts[i] = button
  end
end

local function resultRow(f, i)
  if f.rows[i] then return f.rows[i] end
  local r = { back = U.Solid(f.res, T.current, "BACKGROUND"), cells = {} }
  r.back:SetPoint("TOPLEFT", 0, -(i - 1) * RES)
  r.back:SetSize(content - T.pad * 2 - VOTES - 36, RES)
  for k, col in ipairs(COLS) do r.cells[k] = text(f.res, T.body, T.white, col[2], (i - 1) * RES + 3, col[3]) end
  f.rows[i] = r
  return r
end

local function paintLoot(f)
  local c = context()
  local guild = c and V.InGuild()
  local lines = guild and H.Votes(c) or {}
  local found
  for _, line in ipairs(lines) do
    if line.id == picked then found = line end
  end
  if not found then
    found = lines[#lines]
    picked = found and found.id
  end
  for i, line in ipairs(lines) do
    local b = f.lines[i]
    if not b then
      b = flat(f.list, "", function(self) picked = self.line H.Paint() end)
      b.name = text(b, T.body, T.white, 8, 5, VOTES - 38)
      b.more = text(b, T.small, T.why, 8, 25, VOTES - 38)
      f.lines[i] = b
    end
    b:SetSize(VOTES - 22, ITEM)
    b:SetPoint("TOPLEFT", 0, -(i - 1) * ITEM)
    b.line = line.id
    b.name:SetText(line.title)
    b.more:SetText(line.words)
    U.Able(b, nil, line.id == picked)
    b:Show()
  end
  for i = #lines + 1, #f.lines do f.lines[i]:Hide() end
  f.list:SetHeight(math.max(1, #lines) * ITEM)
  f.empty:SetText(not c and NOTLOADED or not guild and GUILDONLY or #lines == 0 and "No votes tonight yet." or "")
  show(f.scroll, #lines > 0)

  local title, info, winner, why, rows = "", "", "", "", {}
  local v, e = found and found.vote, found and found.entry
  if v then
    local slot = L.SlotOf(V.EquipLoc(v.item))
    local answer = v.mine and tierWord(v.tiers or c.tiers, v.mine)
    local state = found.state == "running" and (c.paused and "vote paused" or "vote running")
      or (found.state == "closed" or found.state == "done") and "vote closed" or "awarded"
    title = found.title
    info = join(slot and L.SLOT_WORDS[slot], v.price and v.price .. " GP", not role.officer and answer and "your answer " .. answer, state)
    if found.state == "running" then
      local count, secs = running(c, v)
      winner = join(count and count .. " answered", secs)
      why = answer and "Your answer: " .. answer or "You have not answered yet"
    else
      rows = v.rows and try(V, "Rows", v) or {}
      local proposed, reason_
      if role.officer and v.from == c.me then proposed, reason_ = try(M, "Result", v.id) end
      local name = v.winner and v.winner.name or found.state == "closed" and proposed or nil
      for _, r in ipairs(rows) do r.winner = r.name == name end
      if found.state == "awarded" and e and c.undone[e.id] then
        winner = join("Award", "changed")
      elseif v.winner then
        winner = "Winner " .. won(c, v.winner.name, v.winner.tier, v.winner.gp)
        if reason_ and proposed == v.winner.name then why = reason_ end
      elseif gone(c, v) then
        winner = (gone(c, v):gsub("^%l", string.upper))
      elseif proposed then
        winner = "Winner " .. c.who(proposed) .. DOT .. "not awarded yet"
        why = join(reason_, "award it in " .. U.RAIDWIN)
      else
        winner = "Not awarded yet"
      end
    end
  elseif e then
    title, info, winner, why = found.title, "awarded", "Winner " .. won(c, e.who, e.tier, e.gp), "The answers and rolls of this vote are not kept here."
    if c.undone[e.id] then winner = join(c.who(e.who), "changed") end
  end
  f.title:SetText(title)
  f.info:SetText(info)
  f.winner:SetText(winner)
  f.why:SetText(why)
  for i, h in ipairs(f.heads) do show(h, #rows > 0) end
  for i, row in ipairs(rows) do
    local r = resultRow(f, i)
    local cells = { c.who(row.name) .. (row.name == c.me and " (you)" or ""), row.word, row.pr and ("%.2f"):format(row.pr) or "",
      row.roll and tostring(row.roll) or "", row.winner and "winner" or "" }
    for k, cell in ipairs(r.cells) do
      cell:SetText(cells[k])
      cell:Show()
    end
    show(r.back, row.winner)
  end
  for i = #rows + 1, #f.rows do
    f.rows[i].back:Hide()
    for _, cell in ipairs(f.rows[i].cells) do cell:Hide() end
  end
  f.res:SetHeight(math.max(1, #rows) * RES)

  local mine, collect = "", ""
  if guild then
    local held = Hand and try(Hand, "Held") or {}
    local parts = {}
    for _, h in ipairs(held) do
      for _, item in ipairs(h.items) do parts[#parts + 1] = join(V.ItemName(item.item), c.who(h.holder) .. " has it for you") end
    end
    mine = #parts > 0 and table.concat(parts, "   ") or "Nobody holds loot for you."
    local p = Pick and try(Pick, "Facts")
    if p and p.holder then collect = c.who(p.holder) .. " collects the loot for the vote. Your addon passes on the rolls for you." end
  end
  f.yours[2]:SetText(mine)
  f.collect[2]:SetText(collect)
  show(f.collect[1], collect ~= "")
  if f.wish then
    local list = V and try(V, "MyWish")
    f.wish[2]:SetText(list and ns.Wish.About(list, V.Now()) or "No list yet. Make one on Your page of the website.")
    f.wish[2]:SetWidth(content - 3 * T.pad - 100 - f.wish[3].need - (list and f.wish[4].need + T.gap or 0))
    show(f.wish[4], list ~= nil)
    U.Able(f.wish[3], V and V.testing and "Not in the tour" or nil)
  end
  if role.officer and c then
    officerRow(f)
    local hand = Hand and try(Hand, "Counts")
    f.count:SetText(hand and hand > 0 and try(Hand, "CountWords", try(Hand, "Counts")) or "Nothing to hand out")
    U.Able(f.acts[2], nil, true)
    U.Able(f.acts[1], V.testing and "Not in the tour" or nil)
    for _, x in ipairs(f.acts) do x:Show() end
    f.count:Show()
  elseif f.acts then
    for _, x in ipairs(f.acts) do x:Hide() end
    f.count:Hide()
  end
end

-- ---------------------------------------------------------------- Options

local function words(list, value)
  for _, c in ipairs(list) do
    if c[2] == value then return c[1] end
  end
end

-- one page of options. list: {name, choices(), value(), set(value), line(value), why()}
local function buildOptions(list)
  local f = frame()
  f.rows, f.list = {}, list
  local y = BELOW
  for i, o in ipairs(list) do
    f.rows[i] = U.Option(f, o.name, T.pad, y, content - 2 * T.pad - U.OPTION, o.choices, function(v)
      o.set(v)
      H.Paint()
    end)
    f.rows[i].named = o.name
    local e = o.field and o.field(f)
    if e then  -- a number to type instead of a list
      f.rows[i].button:Hide()
      e.holder:SetPoint("TOPLEFT", T.pad + U.OPTION_BUTTON, -y)
      e.holder:SetSize(56, T.high)
      text(f, T.body, T.label, T.pad + U.OPTION_BUTTON + 64, y + 5, 80):SetText("seconds")
      f.rows[i].field = e
    end
    y = y + 44
  end
  return f
end

-- Options, General: every window that can be made larger goes back
local function firstSizes(f, y)
  local name = text(f, T.body, T.label, T.pad, y + 5, 190)
  name:SetText("Window sizes")
  f.sizes = U.Button(f, "First sizes", function()
    U.FirstSizes()
    H.Paint()
  end)
  f.sizes:SetPoint("TOPLEFT", T.pad + U.OPTION_BUTTON, -y)
  f.sizesLine = text(f, T.small, T.why, T.pad + U.OPTION, y + 2, content - 2 * T.pad - U.OPTION, true)
end

local function paintOptions(f)
  if f.sizes then
    local any = U.Sized()
    U.Able(f.sizes, not any and "No window has another size" or nil)
    f.sizesLine:SetText(any and "Every window back to its first size. Their places stay." or "No window has another size")
  end
  for i, o in ipairs(f.list) do
    local value = o.value()
    f.rows[i]:Set(words(o.choices(), value) or o.named_ and o.named_(value) or tostring(value), o.line(value))
    f.rows[i]:Able(o.why and o.why() or nil)
    if f.rows[i].field then f.rows[i].field:Paint() end
  end
end

local function pageName(key)
  if PART[key] then return "Options" .. DOT .. PART[key] end
  for _, p in ipairs(PAGES) do
    if p[1] == key then return p[2] end
  end
  return ""
end

local function general()
  local function opens()
    local out = { { "Overview", "tonight" }, { "Where you left off", "last" } }
    for _, p in ipairs(H.Pages(role)) do
      if p.key ~= "tonight" then out[#out + 1] = { p.label, p.key } end
    end
    return out
  end
  local function sizes()
    local out = { { "1.0" .. DOT .. "normal", 1 } }
    for i = 8, 16 do
      if i ~= 10 then out[#out + 1] = { ("%.1f"):format(i / 10), i / 10 } end
    end
    return out
  end
  local function fonts()
    local out = { { "The font of your UI", "auto" } }
    local _, names = U.Face("\0")  -- no font is called that: the answer is the list
    for _, n in ipairs(names or {}) do out[#out + 1] = { n, n } end
    return out
  end
  local list = {
    { name = "This window opens on", choices = opens, value = function() return db().open or "tonight" end, named_ = pageName,  -- a saved part of Options
      set = function(v) db().open = v ~= "tonight" and v or nil end,
      line = function() return "Or: the page that was open when you last closed it, or a page by name." end },
    { name = "Size", choices = sizes, value = function() return math.floor((SlowPatrolDB.scale or 1) * 10 + 0.5) / 10 end,
      set = function(v) shell.size(tostring(v)) end, line = function() return "All windows of the addon, 0.8 to 1.6." end },
    { name = "Font", choices = fonts, value = function() return U.Face() end, set = function(v) shell.face(v) end,
      line = function() return "Or: a font your addons share. Words already drawn change at the next /reload." end },
  }
  if not (role.officer or role.listed) then
    list[#list + 1] = { name = "Raid lead pages", choices = function() return { { "When I lead or assist a raid", "lead" }, { "Always", "always" } } end,
      value = function() return db().lead == "always" and "always" or "lead" end, set = function(v) db().lead = v == "always" and v or nil end,
      line = function() return "Bosses and Recruit. Changes show the next time the window opens." end }
  end
  if Raid and Raid.Height and role.lead then
    list[#list + 1] = { name = "Boss bar height", choices = function()
      return { { "305" .. DOT .. "least", 305 }, { "356", 356 }, { "419", 419 }, { "486", 486 }, { "566", 566 }, { "646", 646 } }
    end, value = function() return try(Raid, "Height") end, set = function(v) try(Raid, "Height", v) end,
      line = function() return "Or drag the small squares of the Boss bar. The notes scroll in what is left." end }
  end
  local f = buildOptions(list)
  firstSizes(f, BELOW + 44 * #list)
  return f
end

local function has(name) return type(_G[name]) == "function" end

-- what the website's text last brought in, as far as the addon keeps when
local function brought()
  local out = {}
  local function add(words_, at)
    if at and at > 0 then out[#out + 1] = words_ .. " " .. (date("%d %b %H:%M", at):gsub("^0", "")) end
  end
  add("Raid groups and bosses: pasted", Raid and try(Raid, "BroughtAt"))
  add("Loot prices and points: copied on the website", V and try(V, "SiteAt"))
  local at = 0
  for _, t in ipairs({ SlowPatrolDB.results or {}, SlowPatrolDB.texts or {} }) do
    for _, r in pairs(t) do at = math.max(at, r.at or 0) end
  end
  add("Gear checks and open places: pasted", at)
  if ns.Paste.Raider() then out = {} end  -- their page is about their own list alone
  local mine = V and try(V, "MyWish")
  add("Your wish list: copied on the website", mine and mine.at)
  return #out > 0 and table.concat(out, "\n") or "Nothing brought in yet."
end

-- the page Import itself is the paste box of SlowPatrol.lua
function H.Brought() return brought() end

local function voteOptions()
  local function both(on, off) return function() return { { on, true }, { off, false } } end end
  local list = {
    { name = "A new vote", choices = both("Play a sound", "No sound"), value = function() return SlowPatrolDB.sound ~= false end,
      set = function(v) try(V, "Option", "sound", v and "on" or "off") end,
      line = function(v) return "Other choice: " .. (v and "no sound." or "play a sound.") end,
      why = function() return not V and NOTLOADED or not has("PlaySound") and "Not possible in this game version: PlaySound is missing" or nil end },
    { name = "Items only other classes can use", choices = function() return { { "I answer myself", false }, { "Pass for me", true } } end,
      value = function() return SlowPatrolDB.autopass ~= false end, set = function(v) try(V, "Option", "autopass", v and "on" or "off") end,
      line = function(v) return "Other choice: " .. (v and "I answer myself." or "pass for me, only where the game lists other classes.") end,
      why = function()
        return not V and NOTLOADED or not (type(C_TooltipInfo) == "table" and C_TooltipInfo.GetHyperlink)
          and "Not possible in this game version: C_TooltipInfo.GetHyperlink is missing" or nil
      end },
  }
  if role.officer then
    local field
    table.insert(list, 1, { name = "Time to vote", choices = function() return { { "30 seconds", false } } end,
      field = function(f)
        field = V and try(V, "SecsField", f, function() H.Paint() end)
        return field
      end,
      value = function() return false end, set = function() end,
      line = function()
        if field and field.bad then return field.bad end
        return ("Per item: Put up all of two runs twice as long. %d to %d. Empty: the website's %d."):format(V and V.LEAST or 10, V and V.MOST or 300,
          V and try(V, "SiteSecs") or 30)
      end,
      why = function() return not V and NOTLOADED or nil end })
  end
  return buildOptions(list)
end

local function jobOptions()
  return buildOptions({
    { name = "Small window with your assignments", choices = function() return { { "Show it when a boss is posted", false }, { "Keep it hidden", true } } end,
      value = function() local f = Raid and try(Raid, "Facts") return f and f.meKept or false end,
      set = function(v)
        local f = Raid and try(Raid, "Facts")
        if f and f.meKept ~= v then try(Raid, "ToggleOwn", v) end
      end,
      line = function(v) return "Other choice: " .. (v and "show it when a boss is posted." or "keep it hidden.") end,
      why = function() return not Raid and NOTLOADED or nil end },
  })
end

local function buildLootTonight()
  local f = frame()
  if not Pick then
    text(f, T.body, T.why, T.pad, BELOW, content - 2 * T.pad):SetText(NOTLOADED)
    return f
  end
  text(f, T.small, T.why, T.pad, BELOW, content - 2 * T.pad):SetText(Pick.RESET)
  f.form = try(Pick, "Form", f, T.pad, BELOW + 20, content - 2 * T.pad - U.OPTION)
  if f.form then text(f, T.small, T.why, T.pad, f.form.y + 2, content - 2 * T.pad, true):SetText(Pick.FOOT) end
  return f
end

-- ---------------------------------------------------------------- Learn

local COURSES = { basics = "Everybody", lead = "Raid lead", loot = "Loot master" }

local function learnWhy()
  if not Test then return NOTLOADED end
  return try(Test, "Why")
end

local function buildLearn()
  local f = frame()
  local room = content - 2 * T.pad
  text(f, T.body, T.head, T.pad, 10, 200):SetText("Tutorial")
  f.all = U.Button(f, "Start the tour", function() try(Test, "Start", "all") end)
  f.all:SetPoint("TOPRIGHT", -T.pad, -8)
  f.news = U.Button(f, "What's new", function() try(Test, "Start", "new") end)
  f.news:SetPoint("RIGHT", f.all, "LEFT", -T.gap, 0)
  text(f, T.small, T.why, T.pad, 40, room, true):SetText(
    "A tour of the buttons with invented people. Nothing is sent and nothing is kept. Start the tour begins at the first chapter you have not done.")
  f.heads, f.rows = {}, {}
  if Test then
    f.offer = U.Option(f, "Offer the tour at login", T.pad, 0, room - U.OPTION, function()
      return { { "Not again", false }, { "Once more, at the next login", true } }
    end, function(v)
      try(Test, "Offer", v)
      H.Paint()
    end)
  end
  return f
end

local function paintLearn(f)
  local chapters = Test and try(Test, "Chapters") or {}
  local y, course, heads = 76, nil, 0
  for i, c in ipairs(chapters) do
    if c.course ~= course then
      course, heads = c.course, heads + 1
      local head = f.heads[heads] or text(f, T.small, T.label, T.pad, 0, 200)
      f.heads[heads] = head
      head:SetPoint("TOPLEFT", T.pad, -(y + 4))
      head:SetText(COURSES[course])
      head:Show()
      y = y + 20
    end
    local r = f.rows[i]
    if not r then
      r = { name = text(f, T.body, T.white, T.pad, 0, 220), steps = text(f, T.body, T.label, T.pad + 230, 0, 80),
        done = text(f, T.body, T.why, T.pad + 320, 0, 90), button = U.Button(f, "Start", function(self) try(Test, "Start", self.chapter) end) }
      f.rows[i] = r
    end
    for k, x in ipairs({ "name", "steps", "done" }) do
      r[x]:SetPoint("TOPLEFT", ({ T.pad, T.pad + 230, T.pad + 320 })[k], -(y + 5))
      r[x]:Show()
    end
    r.name:SetText(c.name .. (c.new and DOT .. "new" or ""))
    r.steps:SetText(c.steps .. " steps")
    r.done:SetText(c.done and "\226\156\147 done" or "not yet")
    U.Ink(r.done, c.done and T.green or T.why)
    r.button.chapter = c.key
    r.button:SetText(c.done and "Again" or "Start")
    r.button:SetSize(72, T.high)
    r.button:ClearAllPoints()
    r.button:SetPoint("TOPLEFT", T.pad + 420, -y)
    U.Able(r.button, learnWhy())
    r.button:Show()
    y = y + T.high + 2
  end
  for i = #chapters + 1, #f.rows do
    for _, x in pairs(f.rows[i]) do x:Hide() end
  end
  for i = heads + 1, #f.heads do f.heads[i]:Hide() end
  U.Able(f.all, learnWhy(), true)
  local new = false
  for _, c in ipairs(chapters) do new = new or c.new end
  show(f.news, new and true or false)
  U.Able(f.news, learnWhy())
  if f.offer then
    local again = try(Test, "Due") ~= nil
    f.offer.name:SetPoint("TOPLEFT", T.pad, -(y + 15))
    f.offer.button:SetPoint("TOPLEFT", T.pad + U.OPTION_BUTTON, -(y + 10))
    f.offer.line:SetPoint("TOPLEFT", T.pad + U.OPTION, -(y + 12))
    f.offer:Set(again and "Once more, at the next login" or "Not again",
      "Other choice: " .. (again and "not again." or "once more, at the next login."))
  end
end

-- ---------------------------------------------------------------- pages

local BUILD = { tonight = buildTonight, loot = buildLoot, general = general, votes = voteOptions, job = jobOptions,
  loottonight = buildLootTonight, learn = buildLearn }
painters = { tonight = paintTonight, loot = paintLoot, general = paintOptions, votes = paintOptions, job = paintOptions,
  learn = paintLearn,
  loottonight = function(f) if f.form then f.form:paint() end end }

-- the grey controls of the open page, for the line under it
local function greys()
  local out = {}
  local function add(b, name)
    if b and b:IsShown() and type(b.why) == "string" then out[#out + 1] = { name or b:GetText(), b.why } end
  end
  local f = frames[current]
  if current == "recruit" or current == "bosses" or boxed then
    for _, b in ipairs(shell.buttons()) do add(b) end
  elseif current == "loot" and f then
    for _, b in ipairs(f.acts or {}) do add(b) end
    if f.wish then add(f.wish[3]) end
  elseif current == "learn" and f then
    add(f.all)
    add(f.news)
  elseif current == "loottonight" then  -- every grey list there says why in its own line
  elseif f and f.rows and current ~= "loot" then
    for _, row in ipairs(f.rows) do add(row.button, row.named) end
  end
  return out
end

local function paintReason()
  local parts, calm = {}, nil
  if note and note ~= "" then parts[#parts + 1] = note end
  if not boxed then
    if current == "loottonight" and Pick then
      for _, w in ipairs(try(Pick, "Warnings") or {}) do parts[#parts + 1] = "! " .. w end
    end
    if current == "recruit" then
      calm = not (V and V.testing) and "Fit: how much your raid needs this spec, 0 to 100. Gear: 100% is the best set before raiding. BiS: best items worn." or nil
    end
    if current == "loot" and role.officer then calm = "Alt-click an item in your bags, the loot window or chat to put it up." end
    if current == "loot" and Hand and V and V.InGuild() then
      for _, h in ipairs(try(Hand, "Held") or {}) do
        if h.why then parts[#parts + 1] = "! Your loot: " .. h.why .. "." end
      end
    end
    for _, line in ipairs(H.Reasons(greys())) do parts[#parts + 1] = line end
  end
  if (current == "bosses" or current == "loot") and V and try(V, "Locked") then parts[#parts + 1] = "! " .. V.LOCK end
  if current == "tonight" and not boxed and #parts == 0 and ns.Check then calm = calm or try(ns.Check, "Line") end
  calm = calm or V and V.testing and "Tutorial: invented people, nothing is sent or kept." or nil
  local words_ = #parts > 0 and table.concat(parts, #parts > 2 and "  " or "\n") or calm or ""
  reason:SetText(words_)
  U.Ink(reason, words_:find("!") and T.amber or T.label)
end

local function paintTitle()
  sub:SetText(boxed or (V and V.testing and "Tutorial" .. DOT or "") .. pageName(current))
end

local function paintNav()
  for key, b in pairs(nav) do
    if b:IsShown() then U.Able(b, nil, key == current or key == "options" and PART[current] ~= nil) end
  end
  -- the row of parts, on the page of Options alone
  show(tabs, not boxed and PART[current] ~= nil)
  for key, b in pairs(tabButtons) do
    if b.listed then U.Able(b, nil, key == current) end
    if key == current then
      tabLine:ClearAllPoints()
      tabLine:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2)
      tabLine:SetSize(b.need, 2)
    end
  end
end

function H.Paint()
  if not (win and win:IsShown() and current) then return end
  if V and V.testing and not V.fake then return end  -- as LootVote.lua: the real record is being written
  paintBar()
  paintNav()
  paintTitle()
  if not boxed then
    local f = frames[current]
    if f then
      f:SetSize(content, HIGH)  -- its lines and what stands at the right hang from its right edge
      if f.stretch then f.stretch() end
    end
    if f and painters[current] then painters[current](f) end
    shell.combat()
  end
  paintReason()
end

local function tick()
  if not (win and win:IsShown()) then
    ticking = false
    return
  end
  C_Timer.After(1, function() U.Try(H, "Tick") end)
  H.Paint()
end
H.Tick = tick

-- the window at this size: where the pages are and how much room they have
local function lay(wide, high)
  content, HIGH = wide - LEFT, high - HEAD - NOTES
  ANS = HIGH - LOW
  shell.body:ClearAllPoints()
  shell.body:SetPoint("TOPLEFT", win, "TOPLEFT", LEFT, -HEAD)
  shell.body:SetSize(content, HIGH)
end

-- width: what a page needs. Returns how wide the page is now, which the player may have made more, and what is needed
function H.Size(width)
  needed = math.max(needed, width or 0, barNeed - LEFT)
  if win.sizing then return content, needed end  -- the mouse has it
  local wide, high = LEFT + needed, TALL
  if win.sizer then wide, high = U.SizeOf(win) end
  win:SetSize(wide, high)
  lay(wide, high)
  return content, needed
end

local function redraw()
  if not (win:IsShown() and current) then return end
  H.Paint()
  shell.redraw()
end

local function grip()
  U.Grip(win, { first = { WIDE, TALL }, least = { WIDE, TALL }, need = function() return LEFT + math.max(needed, barNeed - LEFT) end,
    apply = function() H.Size() redraw() end,
    follow = function(wide, high) lay(wide, high) redraw() end })
end

local function hideAll()
  for _, f in pairs(frames) do f:Hide() end
end

function H.Box(words_)
  boxed = words_
  hideAll()
  paintTitle()
  paintReason()
end

function H.Note(words_)
  note = words_
  if current then paintReason() end
end

-- force: also to a page that is not in this player's list (a command that asks for it)
local function listed(key)
  local b = PART[key] and tabButtons[key] or nav[key]
  if PART[key] then return b and b.listed or false end
  return b and b:IsShown() and true or false
end

function H.Go(key, force)
  if key == "options" then key = PART[db().part] and listed(db().part) and db().part or "general" end
  if not (listed(key) or force and key) then  -- where you are, if that is still yours; else the first that is
    key = current and listed(current) and current or PART[current or key] and "general" or "tonight"
  end
  if role.listed and not role.lead and (key == "bosses" or key == "recruit") then key = "tonight" end  -- not by a command either
  local part = key == "recruit" or key == "bosses" or key == "import"  -- SlowPatrol.lua draws these
  if not (BUILD[key] or part) then key = "tonight" end  -- a page that is gone
  current, boxed, note = key, nil, nil
  if not (V and V.testing) then
    db().last = key
    if PART[key] then db().part = key end
  end
  U.Unchoose()
  hideAll()
  if part then
    shell.page(key)
  else
    shell.page(nil)
    if not frames[key] then
      local wide = content
      content = needed
      frames[key] = BUILD[key]()
      content = wide
    end
    frames[key]:Show()
  end
  H.Paint()
  U.Try(Test, "Look")
end

-- the page list, the bar and the options for who this player is now
local function lay()
  role = roles()
  layBar()
  H.Size(shell.least())
  local y = 8
  for _, b in pairs(nav) do b:Hide() end
  for _, p in ipairs(H.Pages(role)) do
    local b = nav[p.key]
    if not b then
      b = flat(chrome, p.label, function(self) H.Go(self.key) end)
      b.key = p.key
      b.label:ClearAllPoints()
      b.label:SetPoint("LEFT", 10, 0)
      nav[p.key] = b
    end
    b:SetSize(SIDE - 4, 28)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", win, "TOPLEFT", 2, -HEAD - y)
    y = y + 29
    b:Show()
  end
  local x = T.pad
  for _, b in pairs(tabButtons) do
    b.listed = false
    b:Hide()
  end
  for _, p in ipairs(H.Parts(role)) do
    local b = tabButtons[p.key]
    if not b then
      b = U.Button(tabs, p.label, function(self) H.Go(self.key) end)
      b.key = p.key
      tabButtons[p.key] = b
    end
    b.listed = true
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", win, "TOPLEFT", LEFT + x, -HEAD - 8)
    x = x + b.need + T.gap
    b:Show()
  end
  -- a page whose options depend on who you are is made again
  local who = tostring(role.officer) .. tostring(role.lead) .. tostring(role.listed)
  if frames.general and frames.general.who ~= who then
    frames.general:Hide()
    frames.general = nil
  end
  if not frames.general then
    frames.general = general()
    frames.general.who = who
  end
end

-- at every opening: who this player is now, and so which pages and buttons there are
function H.Open(page)
  lay()
  local want = page
  if not want then
    local o = db().open
    want = o == "last" and db().last or o or "tonight"
    if not (listed(want) or want == "options") then want = "tonight" end
    if want == "options" and db().part == "import" and listed("import") then want = "import" end  -- it was a part of Options until 1.1.2
  end
  current = nil
  H.Go(want, page ~= nil)
  if not ticking then
    ticking = true
    C_Timer.After(1, function() U.Try(H, "Tick") end)
  end
end

-- who this player is may change while the window is open (the guild gets named, a new list of raid leaders): the pages follow,
-- also while a box is open, which stays
function H.Again()
  if not (win and win:IsShown() and current) or V and V.testing then return end
  local now = roles()
  if now.lead == role.lead and now.listed == role.listed and now.officer == role.officer then return end
  lay()
  if not boxed then
    H.Go(current)
  elseif frames.general then
    frames.general:Hide()  -- made anew and shown: a box covers it
  end
end

-- for the tour (LootTest.lua): what its ring goes round, the window, and whether those are words
function H.Page() return current end

function H.Part(what)
  if not (win and win:IsShown() and current) then return end
  local function shownOf(list, keys)
    local out = {}
    for _, x in ipairs(keys) do
      local b = list[x.key]
      if b and b:IsShown() then out[#out + 1] = b end
    end
    return out, win
  end
  if what == "bar" then return shownOf(barButtons, H.Bar(role)) end
  if what == "pages" then return shownOf(nav, H.Pages(role)) end
  if what == "parts" then return shownOf(tabButtons, H.Parts(role)) end
  if what == "paste" then return { nav.import }, win end
  if what == "grip" then return { win.sizer }, win end
  local kind, key = what:match("^(%a+):(%a+)$")
  if kind == "bar" then return shownOf(barButtons, { { key = key } }) end
  if kind == "nav" then return shownOf(PART[key] and tabButtons or nav, { { key = key } }) end
  local out = {}
  if what == "facts" and current == "tonight" then
    for _, fact in ipairs(frames.tonight.facts) do
      for _, t in ipairs(fact) do
        if t:IsShown() and (t:GetText() or "") ~= "" then out[#out + 1] = t end
      end
    end
  elseif what == "votes" and current == "votes" then
    for _, row in ipairs(frames.votes.rows) do
      out[#out + 1] = row.name
      out[#out + 1] = row.field and row.field.holder or row.button
    end
  elseif what == "picking" and current == "loottonight" and frames.loottonight.form then
    local row = frames.loottonight.form.rows[1]
    out = { row.name, row.button }
  end
  return out, win, true
end

-- the frame of the window: called once, when SlowPatrol.lua makes it. true: the window has pages
function H.Build(window, parts)
  win, shell = window, parts
  chrome = CreateFrame("Frame", nil, win)
  chrome:SetAllPoints()
  chrome:Hide()
  U.On(chrome, "OnHide", function() U.Unchoose() end)  -- an open list goes with its window
  sub = U.Text(chrome, T.body, T.label)
  sub:SetPoint("TOPLEFT", win, "TOPLEFT", T.pad + U.LOGO_ROOM + U.Width("SlowPatrol", T.title, true) + 12, -13)
  sub:SetSize(300, 17)
  tabs = CreateFrame("Frame", nil, chrome)
  tabs:SetAllPoints()
  tabs:Hide()
  tabLine = U.Solid(tabs, T.accent, "OVERLAY")
  local label = U.Text(chrome, T.small, T.label)
  label:SetPoint("TOPLEFT", win, "TOPLEFT", T.pad, -56)
  label:SetText("Windows")
  local function line(x1, y1, point, x2, y2, upright)
    local t = U.Line(chrome, T.edge, upright)
    t:SetPoint("TOPLEFT", win, "TOPLEFT", x1, y1)
    t:SetPoint(upright and "BOTTOMLEFT" or "TOPRIGHT", win, point, x2, y2)
  end
  line(0, -HEAD + 3, "TOPRIGHT", 0, -HEAD + 3)
  line(SIDE, -HEAD + 3, "BOTTOMLEFT", SIDE, 0, true)
  local rule = U.Line(chrome, T.rule)
  rule:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", LEFT + T.pad, NOTES - 1)
  rule:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -T.pad, NOTES - 1)
  reason = U.Text(chrome, T.small, T.label, true)
  reason:SetPoint("TOPLEFT", win, "BOTTOMLEFT", LEFT + T.pad, NOTES - 6)
  reason:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -30, 4)  -- the corner is the grip's
  if reason.SetMaxLines then reason:SetMaxLines(2) end
  if V then V.hub = H end
  chrome:Show()
  grip()
  return true
end

ns.Hub = H
return H
