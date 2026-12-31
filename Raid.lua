-- Raid night: the website's groups (one SPC1 text), who is here, the groups, the boss lines.
-- First part: no WoW calls, so tests/test_addon_raid.py can run it. Second part: the bar and the "Raid night" view.
-- Everything happens on a click; nothing is moved, invited or posted by itself. The one automatic message is the addon's own hidden answer
-- "I have the addon" to the leader who sent the assignments.
local _, ns = ...
-- this file's own view of the game, so that a practice raid can stand in for it. Empty: the game itself
-- ColorMixin has to stand in it itself: the game looks there, without the fallback, before it answers with a colour
ns.RaidEnv = setmetatable({ ColorMixin = ColorMixin }, { __index = _G, __newindex = _G })
if setfenv then setfenv(1, ns.RaidEnv) end
local Text = ns.Text
local R = {}
ns.Raid = R

local PLACES, GROUPS, MAX_STEPS = 5, 8, 40
local BUFFS = "Buffs"

local function commas(s)
  local out = {}
  for part in (s .. ","):gmatch("([^,]*),") do
    if Text.Name(part) ~= "" then out[#out + 1] = Text.Name(part) end
  end
  return out
end

local function groupOf(s)
  local g = tonumber(Text.Clean(s):match("^%d$"))
  if g and g >= 1 and g <= GROUPS then return g end
end

-- {type, title, made, date, raids = {{no, leaders, players = {{name, class, role, group}}, bench = {{name, class}},
-- alts = {character = name in the groups}, bosses = {{name, why, kind, variants = {{main, warn, rows, groups}}}}, buffs = {line}}}},
-- lines not read; nil for another text. A row is {label, text, what} or {line}. The first variant is the website's order.
function R.Parse(s)
  -- a pug typed on the website in small letters: the game knows players by the exact name (without this they were missing and
  -- the player in the raid was not in the groups)
  if type(s) == "string" and s:find("\n[PNA];%l") then
    for name in s:gmatch("\n[PNA];(%l[^;\r\n]*)") do
      local proper = name:gsub("^%l", string.upper):gsub(" %l", string.upper)
      s = s:gsub(name:gsub("%p", "%%%0"), (proper:gsub("%%", "%%%%")))
    end
  end
  local all = Text.Lines(s)
  local first = Text.Fields(all[1] or "")
  if Text.Clean(first[1]) ~= "SPC1" then return nil end
  local data = { type = Text.Clean(first[2]), title = Text.Clean(first[3]), made = tonumber(first[4]), date = Text.Clean(first[5]), raids = {} }
  local skipped, raid, boss, variant = 0, nil, nil, nil
  local read = {
    R = function(f)
      if not tonumber(f[2]) then return end
      raid, boss, variant = { no = tonumber(f[2]), leaders = commas(f[3] or ""), players = {}, bench = {}, alts = {}, bosses = {}, buffs = {} }, nil, nil
      data.raids[#data.raids + 1] = raid
      return true
    end,
    P = function(f)
      local name = Text.Name(f[2])
      if not raid or name == "" then return end
      raid.players[#raid.players + 1] = { name = name, class = Text.Clean(f[3]), role = Text.Clean(f[4]), group = groupOf(f[5]) }
      return true
    end,
    N = function(f)
      local name = Text.Name(f[2])
      if not raid or name == "" then return end
      raid.bench[#raid.bench + 1] = { name = name, class = Text.Clean(f[3]) }
      return true
    end,
    A = function(f)
      local name, alt = Text.Name(f[2]), Text.Name(f[3])
      if not raid or name == "" or alt == "" then return end
      raid.alts[alt] = name
      return true
    end,
    B = function(f)
      local name = Text.Clean(f[2])
      if not raid or name == "" then return end
      boss, variant = { name = name, variants = {}, night = data.date ~= "" and data.date or nil }, nil
      if name ~= BUFFS then raid.bosses[#raid.bosses + 1] = boss end
      return true
    end,
    V = function(f)
      if not boss then return end
      variant = { main = Text.Name(f[2]), warn = {}, rows = {}, groups = {} }
      boss.variants[#boss.variants + 1] = variant
      return true
    end,
    Y = function(f)
      if not boss then return end
      -- "Y;1;need": one tank, and a card (V) for every tank of the raid who can be it
      if Text.Clean(f[3]) == "need" then boss.one = Text.Clean(f[2]) == "1" else boss.why, boss.kind = Text.Clean(f[2]), Text.Clean(f[3]) end
      return true
    end,
    W = function(f) if variant then variant.warn[#variant.warn + 1] = Text.Clean(f[2]) return true end end,
    J = function(f)
      if not variant or not f[3] then return end
      local what = Text.Clean(f[4])
      variant.rows[#variant.rows + 1] = { label = Text.Clean(f[2]), text = Text.Clean(f[3]), what = what ~= "" and what or nil }
      return true
    end,
    M = function(f)
      local text = Text.Clean(f[2])
      if text == "" then return end
      if variant then variant.rows[#variant.rows + 1] = { line = text } return true end
      if boss and boss.name == BUFFS then raid.buffs[#raid.buffs + 1] = text return true end
    end,
    G = function(f)
      local name, group = Text.Name(f[2]), groupOf(f[3])
      if not variant or name == "" or not group then return end
      variant.groups[name] = group
      return true
    end,
  }
  for i = 2, #all do
    local f = Text.Fields(all[i])
    local kind = read[Text.Clean(f[1])]
    if Text.Clean(f[1]) == "SPN1" then
      data.needs = all[i]  -- Recruit's line, read there (Text.ParseNeeds)
    elseif not (kind and kind(f)) then
      skipped = skipped + 1
    end
  end
  if #data.raids == 0 then return nil end
  return data, skipped
end

-- the raid this character, or the player's other character, plays in; nil when in none (the bench is none)
function R.Pick(data, me)
  if #data.raids == 1 then return data.raids[1] end
  if not me then return nil end
  for _, exact in ipairs({ true, false }) do
    for _, raid in ipairs(data.raids) do
      for _, p in ipairs(raid.players) do
        if p.name == me or not exact and raid.alts[me] == p.name then return raid end
      end
    end
  end
end

-- members: {{name, class, group, online}} of the real group -> who of the website's raid is here (a known alt counts as the player:
-- name = as in the groups, char = the character), who is not, and who is there besides them
function R.Here(raid, members)
  local out, by, bench, used = { here = {}, offline = {}, missing = {}, extra = {}, bench = {} }, {}, {}, {}
  local wanted = {}
  for _, p in ipairs(raid.players) do wanted[p.name] = true end
  for _, p in ipairs(raid.bench) do bench[p.name] = true end
  for _, exact in ipairs({ true, false }) do  -- the character of the groups first, then alts
    for _, m in ipairs(members) do
      local name = exact and m.name or raid.alts[m.name]
      if not used[m] and name and wanted[name] and not by[name] then
        by[name], used[m] = m, true
      end
    end
  end
  for _, p in ipairs(raid.players) do
    local m = by[p.name]
    if m then
      local h = { name = p.name, char = m.name, class = m.class or p.class, group = m.group, want = p.group, index = m.index, online = m.online ~= false }
      out.here[#out.here + 1] = h
      if not h.online then out.offline[#out.offline + 1] = h end
    else
      out.missing[#out.missing + 1] = p
    end
  end
  for _, m in ipairs(members) do
    if not used[m] then
      local name = bench[m.name] and m.name or raid.alts[m.name]
      local list = name and bench[name] and out.bench or out.extra
      list[#list + 1] = { name = m.name, char = m.name, class = m.class, group = m.group, index = m.index }
    end
  end
  return out
end

-- {name = group} for a boss: the raid's groups with the boss's own on top
function R.Want(raid, variant)
  local want = {}
  for _, p in ipairs(raid.players) do want[p.name] = variant and variant.groups[p.name] or p.group end
  return want
end

-- roster: {{name, group}}, want: {name = group} -> the next move {name, from, to, with = name to swap with}, or nil when done.
-- Whoever stands right is never moved, so every step brings somebody home and it ends.
function R.Plan(roster, want)
  local count, claimed, wrong = {}, {}, {}
  for g = 1, GROUPS do count[g], claimed[g] = 0, 0 end
  for _, g in pairs(want) do claimed[g] = claimed[g] + 1 end  -- places of missing players too
  for _, p in ipairs(roster) do
    count[p.group] = count[p.group] + 1
    if not want[p.name] then claimed[p.group] = claimed[p.group] + 1 end
    if want[p.name] and want[p.name] ~= p.group then wrong[#wrong + 1] = p end
  end
  local function swap(p, q) return { name = p.name, from = p.group, to = q.group, with = q.name } end
  for _, p in ipairs(wrong) do
    for _, q in ipairs(wrong) do
      if want[p.name] == q.group and want[q.name] == p.group then return swap(p, q) end
    end
  end
  for _, p in ipairs(wrong) do
    if count[want[p.name]] < PLACES then return { name = p.name, from = p.group, to = want[p.name] } end
  end
  for _, p in ipairs(wrong) do
    for _, q in ipairs(wrong) do
      if q.group == want[p.name] then return swap(p, q) end
    end
  end
  for _, p in ipairs(wrong) do  -- only players who are not in the groups are in the way
    for _, q in ipairs(roster) do
      if q.group == want[p.name] and not want[q.name] then
        for g = 1, GROUPS do
          if g ~= q.group and count[g] < PLACES and claimed[g] < PLACES then return { name = q.name, from = q.group, to = g } end
        end
        return swap(p, q)
      end
    end
  end
end

-- the whole way: {{name, from, to, with}} per player who ends in another group, in the order they move
function R.PlanAll(roster, want)
  local now, start, with, order = {}, {}, {}, {}
  for i, p in ipairs(roster) do
    now[i] = { name = p.name, group = p.group }
    start[p.name] = p.group
  end
  local function put(name, group)
    for _, p in ipairs(now) do
      if p.name == name then p.group = group end
    end
  end
  local seen = {}
  local function note(name)
    if not seen[name] then seen[name], order[#order + 1] = true, name end
  end
  for _ = 1, MAX_STEPS do
    local m = R.Plan(now, want)
    if not m then break end
    put(m.name, m.to)
    note(m.name)
    with[m.name] = nil
    if m.with then
      put(m.with, m.from)
      note(m.with)
      with[m.with] = m.name
    end
  end
  local out, final = {}, {}
  for _, p in ipairs(now) do final[p.name] = p.group end
  for _, name in ipairs(order) do
    if final[name] ~= start[name] then
      out[#out + 1] = { name = name, from = start[name], to = final[name], with = with[name] }
    end
  end
  return out
end

-- the leader's own order on top of the website's: bosses that are gone drop out, a new one comes after the boss it follows on the website
function R.Order(bosses, saved)
  local there, out, at = {}, {}, {}
  for _, b in ipairs(bosses) do there[b.name] = true end
  for _, name in ipairs(type(saved) == "table" and saved or {}) do
    if there[name] and not at[name] then out[#out + 1], at[name] = name, true end
  end
  for i, b in ipairs(bosses) do
    if not at[b.name] then
      local place = 1
      for k, name in ipairs(out) do
        if i > 1 and name == bosses[i - 1].name then place = k + 1 end
      end
      table.insert(out, place, b.name)
      at[b.name] = true
    end
  end
  return out
end

-- chars: {name in the groups = the character that is there}: a saved order goes by character
local function charOf(chars, name) return chars and chars[name] or name end

-- the tanks of a boss as one key, whoever of them is main
function R.Key(boss, chars)
  local names = {}
  for i, v in ipairs(boss.variants) do names[i] = charOf(chars, v.main) end
  table.sort(names)
  return table.concat(names, "|")
end

-- a saved order as {main, at, by = "agreed" or "leader", cost}; up to addon 1.9.0 it was the main tank's name alone. main nil: put back to the website's
function R.Entry(x)
  if type(x) == "string" then return { main = x, by = "leader" } end
  return type(x) == "table" and x or nil
end

-- a saved order counts for the night it was made for, as on the website: an older one stays saved and decides nothing. entry.night: the date of the
-- groups it was made with; without it (saved or sent by 1.2.1 and older) the day it was made, or the day before up to 6 in the morning
function R.ForNight(entry, night)
  if not night then return true end  -- a text without a date
  if entry.night then return entry.night == night end
  local at = entry.at
  return at ~= nil and (date("%Y-%m-%d", at) == night or date("%Y-%m-%d", at - 6 * 3600) == night)
end

-- does entry a replace b where the groups are of `night`? One made for that night is not replaced by another night's (a raid leader who still has last
-- week's text), else the newer one
function R.Beats(a, b, night)
  if not b then return true end
  if night then
    local mine, theirs = R.ForNight(a, night), R.ForNight(b, night)
    if mine ~= theirs then return mine end
  end
  return (a.at or 0) > (b.at or 0)
end

function R.Saved(boss, saved, chars)
  local forBoss = type(saved) == "table" and saved[boss.name]
  local entry = type(forBoss) == "table" and R.Entry(forBoss[R.Key(boss, chars)])
  return entry and R.ForNight(entry, boss.night) and entry or nil
end

-- the variant to use and whether it is the saved order: only for the same tanks on the same boss; saved = {boss = {key = R.Entry}}
function R.Variant(boss, saved, chars)
  local entry = R.Saved(boss, saved, chars)
  for i, v in ipairs(boss.variants) do
    if i > 1 and entry and charOf(chars, v.main) == entry.main then return v, true end
  end
  return boss.variants[1], false
end

-- ---- an order of the tanks of a boss is a list: place 1 is the main

function R.Same(a, b) return table.concat(a, "|") == table.concat(b, "|") end

-- is `list` every one of `of`, once
function R.Full(list, of)
  if type(list) ~= "table" or #list ~= #of then return false end
  local left = {}
  for _, x in ipairs(of) do left[x] = true end
  for _, x in ipairs(list) do
    if not left[x] then return false end
    left[x] = nil
  end
  return true
end

-- main in front, the others as they stood: what a card of the website has behind its main
function R.Front(list, main)
  local out, found = { main }, false
  for _, x in ipairs(list) do
    if x == main then found = true else out[#out + 1] = x end
  end
  return found and out or list
end

-- `all` without who is not in `of`, then who of `of` it does not name
function R.Only(all, of)
  local out, there, taken = {}, {}, {}
  for _, x in ipairs(of) do there[x] = true end
  for _, list in ipairs({ all, of }) do
    for _, x in ipairs(list) do
      if there[x] and not taken[x] then out[#out + 1], taken[x] = x, true end
    end
  end
  return out
end

-- the website's order of a boss's tanks, as characters
function R.Site(boss, chars)
  local out = {}
  for i, v in ipairs(boss.variants) do out[i] = charOf(chars, v.main) end
  return out
end

-- the order in force: the saved places when they are of these tanks with its main in front, else the saved main before the website's order
function R.Places(boss, entry, chars)
  local site = R.Site(boss, chars)
  if not (entry and entry.main) then return site end
  if R.Full(entry.order, site) and entry.order[1] == entry.main then return entry.order end
  return R.Front(site, entry.main)
end

local function posted(row)
  return row.line or row.label .. (row.what and " (" .. row.what .. ")" or "") .. ": " .. row.text
end

function R.Lines(variant)
  local out = {}
  for i, row in ipairs(variant.rows) do out[i] = posted(row) end
  return out
end

-- ---------------------------------------------------------------- everybody's own assignment, over the addon channel

local VERSION, MAX_BYTES, MAX_PARTS = "1", 255, 40

-- names, longest first: a name inside a longer one comes later
local function byLength(players)
  local out = {}
  for i, p in ipairs(players) do out[i] = p.name end
  table.sort(out, function(a, b) return #a > #b end)
  return out
end

-- what may stand before the player's name in a job: "2 Name", "backup Name", "main Name"
local BEFORE = { "^(.-)(.+)$", "^(%d+) (.+)$", "^(backup) (.+)$", "^(main) (.+)$", "^(next in line) (.+)$", "^(off%-tank %d+) (.+)$", "^(off%-tank) (.+)$" }

-- first names only, for chat; a first name two of them share stays whole
function R.FirstNames(raid)
  local first, count = {}, {}
  for _, p in ipairs(raid.players) do
    local f = p.name:match("^%S+")
    first[p.name], count[f] = f, (count[f] or 0) + 1
  end
  local names = byLength(raid.players)
  return function(text)
    for _, name in ipairs(names) do
      if count[first[name]] == 1 and first[name] ~= name then text = text:gsub((name:gsub("%p", "%%%0")), (first[name]:gsub("%%", "%%%%"))) end
    end
    return text
  end
end

-- what "Post" puts in chat about a boss: that it is there, then who does what. The plan is the leader's to call
function R.BossChat(name, variant, raid)
  local out, short = { name .. ": info posted" }, R.FirstNames(raid)
  for _, row in ipairs(variant.rows) do
    if row.label then
      local text = short(row.text):gsub(", no backup$", "")
      if text:find("^1 ") then text = (", " .. text):gsub(", %d+ ", ", "):sub(3) end  -- the order says it
      if row.label == "Tanks" then text = (", " .. text):gsub(", main ", ", "):gsub(", off%-tank %d+ ", ", "):gsub(", off%-tank ", ", "):sub(3) end
      local what = row.what and short(row.what):gsub("^on (e)", "%1")
      out[#out + 1] = row.label .. (what and " (" .. what .. ")" or "") .. ": " .. text
    end
  end
  return out
end

-- the chat line of each player without the addon, who has no window to read it in. text: R.Share's;
-- lacks: {character}; here: {character = true}
function R.LackLines(text, lacks, here, raid)
  local out, short = {}, R.FirstNames(raid)
  for _, char in ipairs(lacks) do
    local mine_, parts = R.Mine(text, char, here), {}
    for i, l in ipairs(mine_ and mine_.lines or {}) do parts[i] = l.label == "Tank" and (l.text == "main" and "main tank" or l.text ~= "" and l.text) or l.label .. (l.text ~= "" and " " .. l.text or "") end
    if #parts > 0 then
      local line = short((mine_.as or char) .. ": " .. table.concat(parts, "; "))
      while #line > MAX_BYTES and #parts > 1 do
        table.remove(parts)
        line = short((mine_.as or char) .. ": " .. table.concat(parts, "; ")) .. "; more: ask"
      end
      out[#out + 1] = line
    end
  end
  return out
end

-- the website's buff lines ("Giver what: names|everyone", "Giver: Aura", "Giver totems: a, b") -> {giver = {{what, text}}}, the givers in their
-- order, the lines of nobody here
function R.Givers(lines, players)
  local names, by, order, loose = byLength(players), {}, {}, {}
  for _, line in ipairs(lines) do
    local giver
    for _, n in ipairs(names) do
      if line:sub(1, #n) == n and line:sub(#n + 1, #n + 1):find("[ :]") then giver = n break end
    end
    local what, text = (giver and line:sub(#giver + 1) or ""):match("^ ?(.-): (.+)$")
    if what then
      if not by[giver] then by[giver], order[#order + 1] = {}, giver end
      table.insert(by[giver], { what = what, text = text })
    elseif line:sub(1, 3) ~= ">> " then
      loose[#loose + 1] = line
    end
  end
  return by, order, loose
end

-- "Gives instead of Old" or "Gives", as a boss's "Buffs here" says it
function R.Change(words)
  local gives, old = words:match("^(.-) instead of (.+)$")
  return gives or words, old
end

-- what a player's changes of this boss take the place of
function R.Olds(o)
  local out = {}
  for _, words in ipairs(o and o.changes and o.changes[o.me] or {}) do
    local _, old = R.Change(words)
    if old then out[old] = true end
  end
  return out
end

-- the buffs of one boss for one player: what you cast and what you get, lines for R.BuffWords. o: me, names (all of the raid), groups {name = group of this boss}, here {name = true}
-- or nil, changes {name = {words}}, back {what the last boss replaced = true}
function R.Buffs(lines, o)
  local players = {}
  for i, n in ipairs(o.names) do players[i] = { name = n } end
  local by, order = R.Givers(lines, players)
  local short, out, back = R.FirstNames({ players = players }), {}, o.back or {}
  local function there(n) return not o.here or o.here[n] end
  local cast, got_ = {}, {}
  local function add(label, words) if words ~= "" then cast[#cast + 1] = { label = label, text = words } end end
  local swap = {}  -- [giver] = {[old] = gives}
  for name, list in pairs(o.changes or {}) do
    swap[name] = {}
    for _, words in ipairs(list) do
      local gives, old = R.Change(words)
      if old then swap[name][old] = gives end
    end
  end

  -- what you give
  local blessings, lists, total, at, auras, curses, also, totems, used = {}, 0, 0, {}, {}, {}, {}, {}, {}
  for _, x in ipairs(by[o.me] or {}) do
    local mine = swap[o.me] or {}
    if x.what == "totems" then
      for item in (x.text .. ", "):gmatch("(.-), ") do
        local old = item .. " Totem"
        if mine[old] then used[old], totems[#totems + 1] = true, (mine[old]:gsub(" Totem$", "")) .. " (here)"
        else totems[#totems + 1] = (back[old] and "back to " or "") .. item end
      end
    elseif x.what == "" then
      local list = x.text:find("Aura$") and auras or x.text:find("^Curse") and curses or also
      if mine[x.text] then used[x.text], list[#list + 1] = true, mine[x.text] .. " (here)"
      else list[#list + 1] = (back[x.text] and "back to " or "") .. x.text end
    else
      local b = at[x.what]
      if not b then
        b = { what = x.what, names = {}, n = 0 }
        at[x.what], blessings[#blessings + 1] = b, b
        if x.text ~= "everyone" then lists = lists + 1 end
      end
      if x.text == "everyone" then b.all = true end
      for name in (not b.all and x.text .. ", " or ""):gmatch("(.-), ") do
        b.n, total = b.n + 1, total + 1
        if there(name) then b.names[#b.names + 1] = name end
      end
    end
  end
  local most
  for _, b in ipairs(blessings) do
    if not b.all and (not most or b.n > most.n) then most = b end
  end
  local rest  -- the kind everybody else gets, said last
  for _, b in ipairs(blessings) do
    if b.all then add(b.what, "everyone")
    elseif #b.names > 0 then
      if b == most and lists > 1 and total == #o.names then rest = b.what
      else add(b.what, short(table.concat(b.names, ", "))) end
    end
  end
  if rest then add(rest, "everyone else") end
  add("Aura", (table.concat(auras, ", "):gsub(" Aura", "")))
  add("Totems", table.concat(totems, ", "))
  add("Curse", (table.concat(curses, ", "):gsub("Curse of ", "")))
  for _, words in ipairs(o.changes and o.changes[o.me] or {}) do  -- what takes the place of nothing you have: a prayer, a hunter's aspect
    local gives, old = R.Change(words)
    if not (old and used[old]) then also[#also + 1] = gives .. " (here)" end
  end
  add("Also", table.concat(also, ", "))

  -- what you get
  local yours, around, seen = {}, {}, {}
  local function from(what, giver) return { text = what .. " from " .. (giver == o.me and "yourself" or short(giver)) } end
  for _, giver in ipairs(order) do
    if there(giver) then
      for _, x in ipairs(by[giver]) do
        if x.what == "" and x.text:find("Aura$") then
          local g, aura = o.groups[o.me], swap[giver] and swap[giver][x.text] or x.text
          -- a resistance aura reaches the whole raid, the others the giver's own group (as the website counts them)
          if aura:find("Resistance Aura$") or g and o.groups[giver] == g then around[#around + 1] = from(aura, giver) end
        elseif x.what ~= "" and x.what ~= "totems" and not seen[giver .. x.what] then
          if x.text == "everyone" or (", " .. x.text .. ", "):find(", " .. o.me .. ", ", 1, true) then
            seen[giver .. x.what], yours[#yours + 1] = true, from(x.what, giver)
          end
        end
      end
    end
  end
  for _, l in ipairs(around) do yours[#yours + 1] = l end
  if #cast > 0 then
    out[1] = { head = "YOU CAST" }
    for _, l in ipairs(cast) do out[#out + 1] = l end
  end
  if #yours > 0 then
    if #cast > 0 then out[#out + 1] = { text = "" } end
    out[#out + 1] = { head = "YOU GET" }
    for _, l in ipairs(yours) do out[#out + 1] = l end
  end
  return out
end

-- the buffs in chat: one line per giver; of a giver's blessings that cover everybody the longest is "the rest"
function R.BuffChat(raid)
  local out, short = { "Buffs posted" }, R.FirstNames(raid)
  local by, order, loose = R.Givers(raid.buffs, raid.players)
  for _, giver in ipairs(order) do
    local lists, total, most = 0, 0, nil
    for _, x in ipairs(by[giver]) do
      if x.what ~= "" and x.what ~= "totems" and x.text ~= "everyone" then
        x.n = select(2, x.text:gsub(", ", "")) + 1
        lists, total = lists + 1, total + x.n
        if not most or x.n > most.n then most = x end
      end
    end
    local parts, last = {}, {}
    for _, x in ipairs(by[giver]) do
      if x.what == "" or x.what == "totems" then last[#last + 1] = x.text
      elseif x.text == "everyone" then parts[#parts + 1] = x.what .. " all"
      elseif x == most and lists > 1 and total == #raid.players then table.insert(last, 1, x.what .. " on the rest")
      else parts[#parts + 1] = x.what .. " on " .. x.text end
    end
    for _, x in ipairs(last) do parts[#parts + 1] = x end
    local head, now = short(giver) .. ": ", nil
    for _, part in ipairs(parts) do
      part = short(part)
      if now and #now + 2 + #part > MAX_BYTES then out[#out + 1], now = now, nil end
      now = now and now .. "; " .. part or head .. part
    end
    out[#out + 1] = now
  end
  for _, line in ipairs(loose) do out[#out + 1] = short(line) end
  for i = #out, 3, -1 do  -- as many givers on a line as fit
    if #out[i - 1] + 3 + #out[i] <= MAX_BYTES then out[i - 1] = out[i - 1] .. " / " .. table.remove(out, i) end
  end
  return out
end

-- the items of a job text that somebody has: {{name, before, after, text}}; "no backup" and the like drop out
local function items(text, names)
  local out = {}
  for item in (text .. ", "):gmatch("(.-), ") do
    for _, pattern in ipairs(BEFORE) do
      local before, rest = item:match(pattern)
      local found
      for _, name in ipairs(rest and names or {}) do
        if (rest .. " "):sub(1, #name + 1) == name .. " " then found = name break end
      end
      if found then
        out[#out + 1] = { name = found, before = before, after = Text.Clean(rest:sub(#found + 1)), text = item }
        break
      end
    end
  end
  return out
end

-- the card with its Tanks line in this order (names as in the groups). The parsed card is left alone; a line that is not of these tanks too
function R.Ordered(variant, names)
  local words, texts = {}, {}
  for i, n in ipairs(names) do words[i] = (i == 1 and "main " or #names == 2 and "off-tank " or "off-tank " .. i - 1 .. " ") .. n end
  for _, row in ipairs(variant.rows) do
    if row.label == "Tanks" then texts[#texts + 1] = row.text end
  end
  local now, new = table.concat(texts, ", "), table.concat(words, ", ")
  local held = {}
  for i, x in ipairs(items(now, names)) do held[i] = x.name end
  local _, commas = now:gsub(", ", "")
  if now == new or commas + 1 ~= #names or not R.Full(held, names) then return variant end
  local rows, done = {}, false
  for _, row in ipairs(variant.rows) do
    if row.label ~= "Tanks" then
      rows[#rows + 1] = row
    elseif not done then
      rows[#rows + 1], done = { label = row.label, text = new, what = row.what }, true
    end
  end
  return { main = variant.main, warn = variant.warn, groups = variant.groups, rows = rows }
end

-- what goes to the raid for one boss: a small SPC1 of names, groups and jobs, built from those alone.
-- chars: {character = true} of the alts to name, nil for all
function R.Share(raid, name, variant, want, chars)
  local out, names = { "SPC1", "R;1" }, byLength(raid.players)
  for _, p in ipairs(raid.players) do out[#out + 1] = "P;" .. p.name .. ";;;" .. (want[p.name] or "") end
  for alt, player in pairs(raid.alts) do
    if not chars or chars[alt] then out[#out + 1] = "A;" .. player .. ";" .. alt end
  end
  out[#out + 1] = "B;" .. name
  out[#out + 1] = "V"
  for _, row in ipairs(variant and variant.rows or {}) do
    local held = {}
    for i, x in ipairs(row.label and items(row.text, names) or {}) do held[i] = x.text end
    if #held > 0 then out[#out + 1] = "J;" .. row.label .. ";" .. table.concat(held, ", ") .. (row.what and ";" .. row.what or "") end
  end
  return table.concat(out, "\t")  -- Text.Clean leaves no tab in a field
end

-- the text as addon messages "1;[<kind>;]<session>;[<number>;]<part>;<parts>;<text>", never cut inside a character
function R.Chunks(text, session, nr, kind)
  local head = VERSION .. ";" .. (kind and kind .. ";" or "") .. session .. ";" .. (nr and nr .. ";" or "")
  local room, parts, out = MAX_BYTES - #head - ((kind == "cd" or kind == "cn") and 8 or 6), {}, {}  -- 6: "40;40;", 8: "400;400;"
  while text ~= "" do
    local cut = math.min(room, #text)
    while cut < #text and text:byte(cut + 1) >= 128 and text:byte(cut + 1) < 192 do cut = cut - 1 end
    parts[#parts + 1], text = text:sub(1, cut), text:sub(cut + 1)
  end
  for i, part in ipairs(parts) do out[i] = head .. i .. ";" .. #parts .. ";" .. part end
  return out
end

-- one message of a sender; box keeps the parts of that sender. -> the whole text and the session once every part is there
function R.Collect(box, message, most)
  local version, session, nr, i, n, part = message:match("^(%d+);(%d+);(%d+);(%d+);(%d+);(.+)$")
  i, n = tonumber(i), tonumber(n)
  if version ~= VERSION or i < 1 or i > n or n > (most or MAX_PARTS) then return end
  local id = session .. ";" .. nr .. ";" .. n
  if box.id ~= id then box.id, box.parts, box.count = id, {}, 0 end
  if box.parts[i] then return end
  box.parts[i], box.count = part, box.count + 1
  if box.count == n then
    return table.concat(box.parts), session
  end
end

-- the website's text for another officer: "<made>;<pasted>" and its lines, a tab between them; a line that was there before is "=<its number>"
function R.Pack(text, stamp)
  local out, seen, n = { stamp.made .. ";" .. stamp.pasted }, {}, 0
  for l in (text:gsub("[\r\t]", "") .. "\n"):gmatch("(.-)\n") do
    n = n + 1
    out[n + 1] = seen[l] and "=" .. seen[l] or l
    seen[l] = seen[l] or n
  end
  return table.concat(out, "\t")
end

function R.Unpack(whole)
  local made, pasted, rest = whole:match("^(%d+);(%d+)\t(.*)$")
  if not made then return nil end
  local out = {}
  for l in (rest .. "\t"):gmatch("(.-)\t") do out[#out + 1] = out[tonumber(l:match("^=(%d+)$")) or 0] or l end
  return table.concat(out, "\n"), { made = tonumber(made), pasted = tonumber(pasted) }
end

-- which of two texts counts: the groups changed last on the website; of the same groups the one pasted last
function R.Newer(a, b) return a.made > b.made or a.made == b.made and a.pasted > b.pasted end

-- the lines of one job for one player: {{label, text}}. called(name): how that player shows in the raid
local function linesOf(job, name, called)
  local out, numbered, first = {}, {}, {}
  for _, x in ipairs(job.items) do
    x.nr = tonumber(x.before)
    if x.nr then numbered[#numbered + 1] = x end
    if x.before ~= "backup" then first[#first + 1] = x end
  end
  local what = job.what or ""
  local inTurn = job.label:find("order$") or what:find("in turn", 1, true) or what:find("^each ")
  local atOnce = what:find("one per ", 1, true) or what:find("one each", 1, true)  -- each their own: nobody waits
  for _, x in ipairs(job.items) do
    if x.name == name then
      local label, text = job.label, {}
      if label == "Tanks" then
        label, text[1] = "Tank", x.before ~= "" and x.before or nil
      elseif label == "Healers" then
        local on = {}
        for target in (x.after:gsub("^on ", "") .. " + "):gmatch("(.-) %+ ") do on[#on + 1] = called(target) end
        label, text[1] = "Heal", table.concat(on, " + ")
      elseif label == "Buffs here" then
        label, text[1] = "Buff", x.after
      else
        if x.nr and #numbered > 1 then
          local at
          for k, y in ipairs(numbered) do if y == x then at = k end end
          local place = x.nr .. " of " .. numbered[#numbered].nr
          if #numbered == 2 and inTurn then
            place = place .. ", swap with " .. called(numbered[3 - at].name)
          elseif at > 1 and not atOnce then
            place = place .. ", after " .. called(numbered[at - 1].name)
          end
          text[1] = place
        elseif x.before == "backup" then
          text[1] = "backup" .. (#first == 1 and " for " .. called(first[1].name) or "")
        end
        if x.after ~= "" then text[#text + 1] = x.after:gsub("^%((.*)%)$", "%1") end
        if what ~= "" then text[#text + 1] = #text > 0 and "(" .. what .. ")" or what end
      end
      out[#out + 1] = { label = label, text = table.concat(text, " ") }
    end
  end
  return out
end

-- a received text -> {boss, group, as = name in the groups when that is another character, lines = {{label, text}}} of this character only;
-- false when it is not in the groups, nil when the text is not right. here: {character = true} of the raid as this client sees it
function R.Mine(text, me, here)
  local data, skipped = R.Parse((text:gsub("\t", "\n")))
  local raid = data and #data.raids == 1 and data.raids[1]
  local boss = raid and raid.bosses[1]
  if skipped ~= 0 or not boss or #raid.bosses ~= 1 or #boss.variants ~= 1 then return nil end
  local char, mine = {}, nil
  for alt, name in pairs(raid.alts) do
    if here[alt] and not here[name] then char[name] = alt end
  end
  for _, name in ipairs({ me, raid.alts[me] }) do
    for _, p in ipairs(raid.players) do
      if not mine and p.name == name then mine = p end
    end
  end
  if not mine then return false end
  local function called(name) return char[name] and name .. " (on " .. char[name] .. ")" or name end
  local jobs, by, names, lines = {}, {}, byLength(raid.players), {}
  for _, row in ipairs(boss.variants[1].rows) do
    if not row.label then return nil end
    local key = row.label .. ";" .. (row.what or "")  -- a long job comes in several rows
    if not by[key] then
      by[key] = { label = row.label, what = row.what, items = {} }
      jobs[#jobs + 1] = by[key]
    end
    for _, x in ipairs(items(row.text, names)) do table.insert(by[key].items, x) end
  end
  for _, job in ipairs(jobs) do
    for _, l in ipairs(linesOf(job, mine.name, called)) do lines[#lines + 1] = l end
  end
  local roster, groups, changes, alts = {}, {}, {}, {}
  for _, p in ipairs(raid.players) do roster[#roster + 1], groups[p.name] = p.name, p.group end
  for _, job in ipairs(jobs) do
    for _, x in ipairs(job.label == "Buffs here" and job.items or {}) do
      changes[x.name] = changes[x.name] or {}
      table.insert(changes[x.name], x.after)
    end
  end
  for alt, name in pairs(raid.alts) do alts[alt] = name end
  return { boss = boss.name, group = mine.group, as = mine.name ~= me and mine.name or nil, lines = lines,
    me = mine.name, roster = roster, groups = groups, changes = changes, alts = alts }
end

-- ---------------------------------------------------------------- the tank order: the question, the answers, what follows
-- Only names, bosses, jobs and the words below ever go out: never a warning or a reason as the website wrote it.

local ALL = 1000  -- everybody a job needs, but no backup
local LACKS = { b = "has no backup", n = "has nobody", s = "has nobody for part of it" }

-- {label = how much of that job is covered} and the labels in order, from the website's warnings of one order
local function covered(variant)
  local out, labels = {}, {}
  for _, w in ipairs(variant.warn) do
    local label, what = w:match("^(.-): (.*)$")
    if label then
      local have = what == "no backup" and ALL or tonumber(what:match("(%d+) of ")) or 0
      if not out[label] then labels[#labels + 1] = label end
      out[label] = math.min(out[label] or have, have)
    end
  end
  return out, labels
end

-- what this order covers less well than the website's: a letter of LACKS and the job, e.g. "bInterrupts"
function R.Costs(first, variant)
  local before, now, labels, out = covered(first), nil, nil, {}
  now, labels = covered(variant)
  for _, label in ipairs(labels) do
    local have = now[label]
    if have < (before[label] or ALL + 1) then
      out[#out + 1] = (have == ALL and "b" or have == 0 and "n" or "s") .. label:gsub(",", " ")
    end
  end
  return out
end

function R.Lack(cost) return cost:sub(2) .. " " .. LACKS[cost:sub(1, 1)] end

-- what a tank may know about why this order is suggested: a job, their own preference, or that the raid leaders set it
local function noteOf(boss, variant, entry, chars, number)
  if variant == boss.variants[1] and boss.kind == "job" then
    local there = {}
    for _, v in ipairs(boss.variants) do there[v.main] = true end
    local holder, other, job = boss.why:match("^(.-) has a job here that (.-) cannot do %((.+)%)$")
    if holder and there[holder] and there[other] then return ";j;" .. job .. ";" .. number(holder) .. ";" .. number(other) end
  end
  if entry and entry.main == charOf(chars, variant.main) then return entry.by == "agreed" and ";p;" .. (entry.at or "") or ";l" end
  return variant == boss.variants[1] and boss.kind == "leaders" and ";l" or ""
end

-- the question for a raid, or nil when every boss has one tank. order: boss names; saved: db.tanks of the raid type; chars: {name in the groups = character}
function R.Ask(data, raid, order, saved, chars)
  local by, tanks, nr, lines, ones, one = {}, {}, {}, {}, {}, {}
  local function number(name)
    name = charOf(chars, name)
    if not nr[name] then
      tanks[#tanks + 1] = "N;" .. name
      nr[name] = #tanks
    end
    return nr[name]
  end
  for _, b in ipairs(raid.bosses) do by[b.name] = b end
  for _, name in ipairs(order) do
    local boss = by[name]
    if #boss.variants > 1 and not boss.one then
      local v, all = R.Variant(boss, saved, chars), {}
      for i, x in ipairs(boss.variants) do all[i] = number(x.main) end
      lines[#lines + 1] = "B;" .. name .. ";" .. table.concat(all, ",") .. ";" .. number(v.main) .. noteOf(boss, v, R.Saved(boss, saved, chars), chars, number)
      for i, x in ipairs(boss.variants) do
        for _, cost in ipairs(R.Costs(boss.variants[1], x)) do lines[#lines + 1] = "C;" .. all[i] .. ";" .. cost:sub(1, 1) .. ";" .. cost:sub(2) end
      end
    elseif boss.variants[1] and boss.variants[1].main ~= "" then
      local tank = charOf(chars, R.Variant(boss, saved, chars).main)
      if not one[tank] then ones[#ones + 1] = tank end
      one[tank] = (one[tank] or 0) + 1
    end
  end
  if #lines == 0 then return nil end
  local out = { "T;" .. data.type .. ";" .. data.title .. (#data.raids > 1 and ", Raid " .. raid.no or "") }
  for _, list in ipairs({ tanks, lines }) do
    for _, line in ipairs(list) do out[#out + 1] = line end
  end
  for _, tank in ipairs(ones) do out[#out + 1] = "O;" .. one[tank] .. ";" .. tank end
  return table.concat(out, "\t")
end

local function rowsOf(text)
  local out = {}
  for line in (text .. "\t"):gmatch("([^\t]*)\t") do
    local f = Text.Fields(line)
    for i = 1, #f do f[i] = Text.Clean(f[i]) end
    out[#out + 1] = f
  end
  return out
end

local function within(list, x)
  for _, y in ipairs(list) do if y == x then return true end end
  return false
end

-- the question as every addon keeps it: {type, title, tanks = {character}, bosses = {{name, order = {tank number, the website's main first}, main, note, costs}},
-- ones = {{n, tank}}} plus what comes in: answers (the mains), orders (all places), said (their addon said hello), decided (by a raid leader),
-- places (the leader's order now), kept (a tank's other order the leader has seen), closed; nil for another text
function R.ReadAsk(text)
  local rows = rowsOf(text)
  local head, boss = rows[1], nil
  if head[1] ~= "T" or (head[2] ~= "barrow" and head[2] ~= "hyjal") or not head[3] then return nil end
  local ask = { type = head[2], title = head[3], tanks = {}, bosses = {}, ones = {}, answers = {}, orders = {}, said = {}, decided = {}, places = {},
    kept = {}, applied = {} }
  for i = 2, #rows do
    local f = rows[i]
    if f[1] == "N" and Text.Name(f[2]) ~= "" and #ask.bosses == 0 then
      ask.tanks[#ask.tanks + 1] = Text.Name(f[2])
    elseif f[1] == "B" and (f[2] or "") ~= "" then
      boss = { name = f[2], order = {}, main = tonumber(f[4]), costs = {} }
      for n in (f[3] or ""):gmatch("%d+") do
        n = tonumber(n)
        if not ask.tanks[n] or within(boss.order, n) then return nil end
        boss.order[#boss.order + 1], boss.costs[n] = n, {}
      end
      if #boss.order < 2 or not within(boss.order, boss.main) then return nil end
      local kind = f[5]
      if kind == "j" then
        local holder, other = tonumber(f[7]), tonumber(f[8])
        if (f[6] or "") == "" or not ask.tanks[holder or 0] or not ask.tanks[other or 0] then return nil end
        boss.note = { kind = "j", job = f[6], holder = holder, other = other }
      elseif kind == "p" or kind == "l" then
        boss.note = { kind = kind, at = kind == "p" and tonumber(f[6]) or nil }
      end
      ask.bosses[#ask.bosses + 1] = boss
    elseif f[1] == "C" and boss and boss.costs[tonumber(f[2]) or 0] and LACKS[f[3] or ""] and (f[4] or "") ~= "" then
      table.insert(boss.costs[tonumber(f[2])], f[3] .. f[4])
    elseif f[1] == "O" and tonumber(f[2]) and Text.Name(f[3] or "") ~= "" then
      ask.ones[#ask.ones + 1] = { n = tonumber(f[2]), tank = Text.Name(f[3]) }
    else
      return nil
    end
  end
  return #ask.bosses > 0 and ask or nil
end

-- an answer: {boss number = who should be main}, empty when all is fine
function R.AnswerText(answer)
  local out = {}
  for i, main in pairs(answer) do out[#out + 1] = i .. "=" .. main end
  table.sort(out)
  return #out > 0 and table.concat(out, ",") or "ok"
end

-- nil when it is not right, or about a boss this tank does not tank
function R.ReadAnswer(ask, nr, text)
  local out = {}
  if text == "ok" then return out end
  for part in (text .. ","):gmatch("([^,]*),") do
    local i, main = part:match("^(%d+)=(%d+)$")
    i, main = tonumber(i), tonumber(main)
    local boss = ask.bosses[i or 0]
    if not boss or not within(boss.order, nr) or not within(boss.order, main) then return nil end
    out[i] = main
  end
  return out
end

-- the order the question stands at for boss i: the leader's, with a main a raid leader chose in front
function R.Standing(ask, i)
  local boss, d = ask.bosses[i], ask.decided[i]
  local places = ask.places[i] or R.Front(boss.order, boss.main)
  if d == 0 and places[1] ~= boss.order[1] then return boss.order end
  if d and d ~= 0 and places[1] ~= d then return R.Front(places, d) end
  return places
end

-- the order this tank wants for boss i, nil while they have not answered. Fine is the standing one; a main alone (an older addon) keeps the rest
function R.Wish(ask, nr, i, standing)
  local answer = ask.answers[nr]
  if not answer then return nil end
  local order = ask.orders[nr] and ask.orders[nr][i]
  return order or answer[i] and R.Front(standing, answer[i]) or standing
end

function R.Keep(ask, nr, i)
  ask.kept[nr] = ask.kept[nr] or {}
  ask.kept[nr][i] = true
end

-- orders: {boss number = order} of an addon that sends them. Another order than before is asked anew
function R.Give(ask, nr, answer, orders)
  for i in ipairs(ask.bosses) do
    local standing = R.Standing(ask, i)
    local before = R.Wish(ask, nr, i, standing)
    local now = orders and orders[i] or answer[i] and R.Front(standing, answer[i]) or standing
    if ask.kept[nr] and before and not R.Same(before, now) then ask.kept[nr][i] = nil end
  end
  ask.answers[nr], ask.orders[nr] = answer, orders
end

-- what stands now: {waiting = {tank number}, bosses = {{places, main, how, site, asks = {{nr, places}}}}}. how: "agreed" (every tank of the boss
-- wants the same), "leader", or nil (somebody has not answered, or asks holds another order). site: back to the website's
function R.Settle(ask)
  local out = { waiting = {}, bosses = {} }
  for nr in ipairs(ask.tanks) do
    if not ask.answers[nr] then out.waiting[#out.waiting + 1] = nr end
  end
  for i, boss in ipairs(ask.bosses) do
    local d, standing = ask.decided[i], R.Standing(ask, i)
    local r = { places = standing, asks = {} }
    local all, one, agree, held = true, nil, true, false
    for _, nr in ipairs(boss.order) do
      local wish = R.Wish(ask, nr, i, standing)
      if not wish then
        all = false
        wish = ask.closed and standing or nil
      end
      if wish then
        if one and not R.Same(wish, one) then agree = false end
        one = one or wish
        if not R.Same(wish, standing) then
          if ask.kept[nr] and ask.kept[nr][i] then held = true else r.asks[#r.asks + 1] = { nr = nr, places = wish } end
        end
      end
    end
    all = all or ask.closed
    if all and one and agree and not held and (not d or #r.asks > 0) then
      r.how, r.places, r.asks = "agreed", one, {}
    elseif #r.asks == 0 and (d or all) then
      r.how, r.site = "leader", d == 0
    end
    r.main, r.held = r.places[1], held
    out.bosses[i] = r
  end
  return out
end

-- "<boss>=<n.n.n>,..." or "ok": the whole order, beside the answer an older addon reads
function R.OrderText(orders)
  local out = {}
  for i, places in pairs(orders) do out[#out + 1] = i .. "=" .. table.concat(places, ".") end
  table.sort(out)
  return #out > 0 and table.concat(out, ",") or "ok"
end

local function numbers(text)
  local out = {}
  for n in (text or ""):gmatch("%d+") do out[#out + 1] = tonumber(n) end
  return out
end

-- nil when it is not right, or about a boss this tank does not tank
function R.ReadOrderText(ask, nr, text)
  local out = {}
  if text == "ok" then return out end
  for part in (text .. ","):gmatch("([^,]*),") do
    local i, list = part:match("^(%d+)=([%d%.]+)$")
    i = tonumber(i)
    local boss = ask.bosses[i or 0]
    if not boss or not within(boss.order, nr) or not R.Full(numbers(list), boss.order) then return nil end
    out[i] = numbers(list)
  end
  return out
end

-- beside the state: "P;<boss>;<n.n.n>" the order now, "K;<boss>;<tank>" a tank's other order the leader has seen, "C" the question is closed
function R.Placed(ask)
  local out = {}
  for i in ipairs(ask.bosses) do out[#out + 1] = "P;" .. i .. ";" .. table.concat(R.Standing(ask, i), ".") end
  for nr in ipairs(ask.tanks) do
    for i in ipairs(ask.bosses) do
      if ask.kept[nr] and ask.kept[nr][i] then out[#out + 1] = "K;" .. i .. ";" .. nr end
    end
  end
  if ask.closed then out[#out + 1] = "C" end
  return table.concat(out, "\t")
end

-- -> {places, kept, closed}, or nil
function R.ReadPlaced(ask, text)
  local out = { places = {}, kept = {} }
  for _, f in ipairs(rowsOf(text)) do
    local i = tonumber(f[2])
    local boss = ask.bosses[i or 0]
    if f[1] == "P" and boss and R.Full(numbers(f[3]), boss.order) then
      out.places[i] = numbers(f[3])
    elseif f[1] == "K" and boss and ask.tanks[tonumber(f[3]) or 0] then
      R.Keep(out, tonumber(f[3]), i)
    elseif f[1] == "C" then
      out.closed = true
    else
      return nil
    end
  end
  return out
end

-- where the question stands, for the other raid leaders and the tanks: "S;<tank>;<answer, w = waiting, n = no addon>" and "D;<boss>;<main, 0 = the website's>[;x]"
function R.State(ask)
  local out = {}
  for nr in ipairs(ask.tanks) do
    out[#out + 1] = "S;" .. nr .. ";" .. (ask.answers[nr] and R.AnswerText(ask.answers[nr]) or ask.said[nr] == false and "n" or "w")
  end
  for i in ipairs(ask.bosses) do
    -- ;x: an older addon then reads the tanks' answers over the decision, as this one does
    if ask.decided[i] then out[#out + 1] = "D;" .. i .. ";" .. ask.decided[i] .. (#R.Settle(ask).bosses[i].asks > 0 and ";x" or "") end
  end
  return table.concat(out, "\t")
end

-- takes such a text over; false when it is not right
function R.TakeState(ask, text)
  local answers, said, decided = {}, {}, {}
  for _, f in ipairs(rowsOf(text)) do
    local n = tonumber(f[2])
    if f[1] == "S" and ask.tanks[n or 0] then
      if f[3] == "w" or f[3] == "n" then
        said[n] = f[3] == "w"
      else
        answers[n] = R.ReadAnswer(ask, n, f[3] or "")
        if not answers[n] then return false end
      end
    elseif f[1] == "D" and ask.bosses[n or 0] and (f[3] == "0" or within(ask.bosses[n].order, tonumber(f[3]))) then
      decided[n] = tonumber(f[3])
    else
      return false
    end
  end
  for nr, answer in pairs(answers) do ask.answers[nr] = answer end
  for nr, yes in pairs(said) do ask.said[nr] = yes end
  ask.decided = decided
  return true
end

-- the saved orders of tanks who are all in `there` ({character = true}), for another raid leader's addon. kind: "Q" asks for theirs back, "A" is that answer.
-- than: {boss = {key = their entry}}: only what replaces it (R.Beats, for the groups of `night`). nil when an answer would be empty
function R.Orders(saved, raidType, there, kind, than, night)
  local out = { kind .. ";" .. raidType }
  for boss, orders in pairs(saved) do
    for key in pairs(type(orders) == "table" and orders or {}) do
      local entry, all = R.Entry(orders[key]), true
      for name in key:gmatch("[^|]+") do all = all and there[name] end
      local theirs = than and than[boss] and than[boss][key]
      if entry and all and R.Beats(entry, theirs, night) then
        -- the order is an eighth field and its night a ninth: an older addon reads seven or eight
        out[#out + 1] = table.concat({ "O", boss, (key:gsub("|", ",")), entry.main or "", entry.at or 0, entry.by == "agreed" and "a" or "l", entry.cost or "?" }, ";")
          .. ((entry.order or entry.night) and ";" .. table.concat(entry.order or {}, ",") or "") .. (entry.night and ";" .. entry.night or "")
      end
    end
  end
  return (kind == "Q" or #out > 1) and table.concat(out, "\t") or nil
end

-- -> kind, raid type, {{boss, key, entry}}; nil when it is not right. latest: a time beyond it is a wrong clock
function R.ReadOrders(text, latest)
  local rows, out = rowsOf(text), {}
  local kind, raidType = rows[1][1], rows[1][2]
  if (kind ~= "Q" and kind ~= "A") or (raidType ~= "barrow" and raidType ~= "hyjal") then return nil end
  for i = 2, #rows do
    local f = rows[i]
    local names, at = commas(f[3] or ""), tonumber(f[5])
    if f[1] ~= "O" or (f[2] or "") == "" or #names < 2 or not at or at > latest or (f[4] ~= "" and not within(names, f[4])) then return nil end
    table.sort(names)
    local order = commas(f[8] or "")
    out[#out + 1] = { boss = f[2], key = table.concat(names, "|"), entry = { main = f[4] ~= "" and f[4] or nil, at = at > 0 and at or nil,
      by = f[6] == "a" and "agreed" or "leader", cost = f[7] ~= "?" and f[7] or nil,
      order = R.Full(order, names) and order[1] == f[4] and order or nil, night = (f[9] or ""):match("^%d%d%d%d%-%d%d%-%d%d$") } }
  end
  return kind, raidType, out
end

-- the text for the website and how many orders are in it. names: {character = true} of tonight; day(time) -> YYYY-MM-DD
-- The date is the night the order was made for, which the website compares with its own; an entry without one: the day it was made
function R.Export(saved, raidType, names, day)
  local out = {}
  for boss, orders in pairs(saved) do
    for key in pairs(type(orders) == "table" and orders or {}) do
      local entry, all, others, tanks = R.Entry(orders[key]), true, {}, {}
      for name in key:gmatch("[^|]+") do
        all = all and names[name]
        tanks[#tanks + 1] = name
      end
      local order = entry and R.Full(entry.order, tanks) and entry.order[1] == entry.main and entry.order or tanks  -- in order, else by alphabet
      for _, name in ipairs(order) do
        if entry and name ~= entry.main then others[#others + 1] = name end
      end
      if entry and entry.main and all and #others > 0 then
        out[#out + 1] = table.concat({ boss, entry.main, table.concat(others, ","), entry.night or entry.at and day(entry.at) or "", entry.by }, ";")
      end
    end
  end
  table.sort(out)
  return "SPT1;" .. raidType .. "\n" .. table.concat(out, "\n"), #out
end

-- ---------------------------------------------------------------- the game

local DOT, GAP, WAIT = " \194\183 ", 0.3, 2
local U = ns.UI
local T = U.T
local AMBER, GREY, GREEN, WHITE, WHY = T.amber, T.grey, T.green, T.white, T.why
local UNREADABLE = "not readable right now"
local SOME = "Some names are " .. UNREADABLE
local main              -- what SlowPatrol.lua shares: secret, plain, unitName, isMe, groupUnits, view, paint, open, say, copy
local db                -- SlowPatrolDB.raid
local data              -- the parsed text
local bar, pane, foot, right, scroll, title, sub
local rows, names, acts, choose, looks = {}, {}, {}, {}, {}
local fighting, posting, moving = false, false, nil
local setup = false     -- the list of "Set up groups" shows
local buffsShown = false
local hub, host = nil, nil  -- set when the view is the Bosses page of the main window (R.BuildPane)
local look, lookAt      -- the other raid, only to look at
local barText, barTextAt
local ORDERS_WAIT = 3     -- the other raid leaders' saved tank orders come in before the tanks are asked
local tk = { pending = {} }  -- the tank order: ask (R.ReadAsk), me (my number in it), what the window shows
local PREFIX, SEND_GAP, RETRY, TRIES = "SlowPatrol", 0.5, 1.5, 8  -- addon messages: at most two a second
R.PREFIX = PREFIX  -- the practice raid's partners speak it
local session, shareNr = 0, 0
local queue, sending = {}, false
local boxes, answered = {}, {}  -- by sender: parts that came in, the session we said hello to
local users = {}        -- who answered that they have the addon
local tale, inside      -- the tour's invented raid (R.Pretend); true while the page or the bar works on it
local toldNoSend = false
local own, ownFrame     -- your own assignment (R.Mine) and its frame
local Ord = { asks = {}, W = 740, H = 580, LEAST = 650, ROW = 30, CLOSE_AFTER = 600 }  -- the tank order's parts and helpers (Lua allows 200 locals a file). A question closes after CLOSE_AFTER s or at the first boss pull

local function has(t, key) return type(t) == "table" and type(t[key]) == "function" end
local function color(hex, s) return "|cff" .. hex .. s .. "|r" end
local function inFight() return not inside and (fighting or type(InCombatLockdown) == "function" and InCombatLockdown() and true or false) end

local function classed(name, class)
  local c = class and class ~= "" and C_ClassColor.GetClassColor(class)
  if not c then return name end
  return color(("%02x%02x%02x"):format(c.r * 255 + 0.5, c.g * 255 + 0.5, c.b * 255 + 0.5), name)
end

-- "Main (on Alt)"
local function shown(p) return classed(p.name, p.class) .. (p.char and p.char ~= p.name and " (on " .. p.char .. ")" or "") end

local function joined(list)
  local out = {}
  for i, p in ipairs(list) do out[i] = shown(p) end
  return #out > 0 and table.concat(out, ", ") or "nobody"
end

local function me() return (main.unitName("player")) end
local function now() return type(GetServerTime) == "function" and GetServerTime() or time() end

-- the Bosses page and the Boss bar run on the invented raid while there is one; all else (the game's events, messages, timers) stays on the real one
local function inTale(fn, ...)
  local t = tale
  if not t or inside then return fn(...) end
  local keep = { data, db, look, lookAt, setup, buffsShown, barText, tk, users, moving, posting }
  data, db, look, lookAt, setup, buffsShown = t.data, t.db, t.look, t.lookAt, t.setup, t.buffsShown
  barText, tk, users, moving, posting, inside = nil, t.tk or { pending = {} }, {}, nil, false, true
  local out = { pcall(fn, ...) }
  t.look, t.lookAt, t.setup, t.buffsShown, t.tk = look, lookAt, setup, buffsShown, tk
  data, db, look, lookAt, setup, buffsShown, barText, tk, users, moving, posting = unpack(keep, 1, 11)
  inside = false
  if not out[1] then error(out[2], 0) end
  return unpack(out, 2, table.maxn(out))
end

local function told(fn) return function(...) return inTale(fn, ...) end end

-- your raid: by your character, else the one you chose for this text
local function mine()
  if not data then return nil end
  local raid = R.Pick(data, me())
  if raid then return raid end
  for _, r in ipairs(data.raids) do
    if r.no == db.choice then return r end
  end
end

local function orderOf(raid) return R.Order(raid.bosses, db.order[data.type]) end

local function bossOf(raid, name)
  local order = orderOf(raid)
  for i, n in ipairs(order) do
    if n == name or not name and i == 1 then
      for _, b in ipairs(raid.bosses) do
        if b.name == n then return b, i, #order end
      end
    end
  end
  if name then return bossOf(raid) end
end

local function current(raid) return bossOf(raid, db.at[data.type]) end

-- the real group: members, how many cannot be read, my rank (2 leader, 1 assistant), whether the groups are known
local function read()
  if inside then return tale.members, 0, 2, true end
  local members, hidden, rank, known = {}, 0, 0, true  -- a member's own rank only in a raid
  local raid, units = IsInRaid(), main.groupUnits()
  if #units == 0 then units = { "player" } end
  for i, unit in ipairs(units) do
    local name = main.unitName(unit)
    local _, class = UnitClass(unit)
    local group, online, theirs
    if raid and GetRaidRosterInfo then
      local _, r, g, _, _, _, _, on = GetRaidRosterInfo(i)
      group, online, theirs = main.plain(g), on, main.plain(r) or 0
      if main.isMe(unit) then rank = theirs end
    else
      online = UnitIsConnected(unit)
      if main.isMe(unit) and UnitIsGroupLeader and main.plain(UnitIsGroupLeader(unit)) then rank = 2 end
    end
    online = main.secret(online) or online and true or false  -- unknown is not offline
    if name then
      members[#members + 1] = { name = name, class = main.plain(class), group = group, online = online, index = i, rank = theirs }
    else
      hidden = hidden + 1
    end
    if not group then known = false end
  end
  return members, hidden, rank, known
end

local function rosterOf(here)
  local out = {}
  for _, list in ipairs({ here.here, here.extra, here.bench }) do
    for _, p in ipairs(list) do out[#out + 1] = p end
  end
  return out
end

-- the website marks who leads raids, and this player is not one of them: no raid-lead part shows. No list: false, as before
function Ord.notLead()
  local V = ns.LootVote
  if not (V and V.Lead) then return false end
  local ok, yes = pcall(V.Lead, main.unitName("player"))
  return ok and yes == false
end

-- there is a list of raid leaders, and whether it names this player
function Ord.listed()
  local V = ns.LootVote
  if not (V and V.Lead) then return false end
  local ok, yes = pcall(V.Lead, main.unitName("player"))
  return ok and yes ~= nil
end

function Ord.lists(name)
  local ok, yes = pcall(ns.LootVote.Lead, name)
  return ok and yes == true
end

-- the pasted groups count for a raid leader only; who is no lead now keeps them saved, unused. A change shows at the next look
function Ord.relead()
  local out = Ord.notLead()
  if tale or inside or out == Ord.out then return end
  Ord.out, look, setup, moving = out, nil, nil, false
  data = not out and type(db.text) == "string" and R.Parse(db.text) or nil
end

-- for Pug.lua: the pasted groups, the real group and my rank in it (2 = I lead)
function R.Group()
  if db then Ord.relead() end
  if not data then return end
  local members, _, rank = read()
  return data, members, rank
end

-- everything one repaint needs about a raid and its boss
local function look_at(raid, boss)
  local members, hidden, rank, known = read()
  local s = { raid = raid, boss = boss, hidden = hidden, rank = rank, known = known and (inside or IsInRaid()), here = R.Here(raid, members), moves = {}, chars = {} }
  for _, h in ipairs(s.here.here) do
    if h.char ~= h.name then s.chars[h.name] = h.char end
  end
  if boss then
    s.variant, s.saved = R.Variant(boss, db.tanks[data.type], s.chars)
    s.entry = R.Saved(boss, db.tanks[data.type], s.chars)
    local names, group = {}, {}
    for name, char in pairs(s.chars) do group[char] = name end
    for i, name in ipairs(R.Places(boss, s.entry, s.chars)) do names[i] = group[name] or name end
    s.variant = R.Ordered(s.variant, names)
  end
  s.want = R.Want(raid, s.variant)
  if s.known and hidden == 0 then s.moves = R.PlanAll(rosterOf(s.here), s.want) end
  return s
end

local function tell(text)
  if tale and not inside then print("SlowPatrol: " .. text) else main.say(text) end  -- a real name stays off the tour's page
  barText, barTextAt = text, GetTime()
  R.Paint()
  C_Timer.After(6, function()
    if barTextAt and GetTime() - barTextAt >= 5.9 then
      barText, barTextAt = nil, nil
      R.Paint()
    end
  end)
end

-- true while the tour runs: the click does nothing, and the tour says what it would have done
local function tour(would)
  local v = ns.LootVote
  local said = v and v.testing and (not v.Tour or v.Tour(would))
  return inside or said  -- nothing is ever done with the invented raid
end

-- why a button cannot work now, or nil. s: look_at() of your own raid
local function reason(kind, s, one)  -- one: only about the boss the bar is on
  if not data then return "Import the website's groups first" end
  if not s then return "Choose your raid first, " .. (hub and "on the Bosses page" or "in the Raid night view") end
  if inside then return kind == "invite" and #s.here.missing == 0 and "Nobody is missing" or nil end  -- as for a raid leader
  if inFight() then return "In a fight" end
  if kind == "boss" then
    if not IsInRaid() then return "You are not in a raid group" end
    if posting then return "Still posting" end
    if not s.variant then return "No boss in the website's text" end
  elseif kind == "ask" then
    if not IsInRaid() then return "You are not in a raid group" end
    if s.rank == 0 then return "Needs raid leader or assistant" end
    if data.type == "onyxia" then return "Not for Onyxia" end
    if tk.asking then return "Still asking" end
    if s.hidden > 0 then return SOME end
    if not has(C_ChatInfo, "SendAddonMessage") then return "Not available in this game version" end
    if has(C_ChatInfo, "InChatMessagingLockdown") and C_ChatInfo.InChatMessagingLockdown() then return "Chat is locked in a boss fight" end
    if one then return not (s.boss and #s.boss.variants > 1 and not s.boss.one) and "This boss has one tank" or nil end
    for _, b in ipairs(s.raid.bosses) do
      if #b.variants > 1 and not b.one then return nil end
    end
    return "Every boss has one tank"
  elseif kind == "groups" then
    if not IsInRaid() then return "You are not in a raid group" end
    if s.rank == 0 then return "Needs raid leader or assistant" end
    if s.hidden > 0 then return SOME end
    if type(GetRaidRosterInfo) ~= "function" then return "Reading the raid's groups is not available in this game version" end
    if not s.known then return "The raid's groups are " .. UNREADABLE end
    if moving then return "Still moving" end
  elseif kind == "invite" then
    if s.hidden > 0 then return SOME end
    if #s.here.missing == 0 then return "Nobody is missing" end
    if IsInGroup() and s.rank == 0 then return "Needs raid leader or assistant" end
  end
end

local function yours()
  local raid = mine()
  return raid and look_at(raid, (current(raid)))
end

local function locked() return has(C_ChatInfo, "InChatMessagingLockdown") and C_ChatInfo.InChatMessagingLockdown() end

local function post(lines, rank, done)
  if not has(C_ChatInfo, "SendChatMessage") then return tell("Posting is not available in this game version") end
  if locked() then return tell("Not posted: chat is locked in a boss fight") end
  posting = true
  local function send(i)
    if not posting then return end
    if locked() or not IsInRaid() then
      posting = false
      return tell(("Stopped: %d of %d lines posted"):format(i - 1, #lines))
    end
    C_ChatInfo.SendChatMessage(lines[i], i == 1 and rank > 0 and "RAID_WARNING" or "RAID")  -- one warning, the rest is there to read
    if i == #lines then
      posting = false
      if done then done() end
      return tell(#lines == 1 and "1 line posted" or #lines .. " lines posted")
    end
    C_Timer.After(GAP, function() send(i + 1) end)
  end
  send(1)
end

-- true when the game took it
function Ord.send(text, to)
  local result = main.plain(C_ChatInfo.SendAddonMessage(PREFIX, text, to and "WHISPER" or "RAID", to))
  return result == nil or result == true or result == 0  -- a yes or no in older clients, a number since
end

-- one addon message at a time; one that the game refuses is tried again, slower. The long text for another officer waits for all else,
-- Recruit's line (slow = "last") for every officer's long text
local function pump()
  local at = 1
  while queue[at] and queue[at].slow do at = at + 1 end
  if not queue[at] then
    at = 1
    while queue[at] and queue[at].slow == "last" do at = at + 1 end
  end
  if not queue[at] then at = 1 end
  local item = queue[at]
  if not item then sending = false return end
  sending = true
  local why = not IsInRaid() and "you are not in a raid group" or locked() and "chat is locked in a boss fight" or nil
  local ok = false
  if not why then
    ok = Ord.send(item.text, item.to)
    item.tries = (item.tries or 0) + 1
    if not ok and item.tries >= TRIES then why = "the game did not take them" end
  end
  if ok then
    table.remove(queue, at)
    item.done()
  elseif why then
    local lost, told = queue, {}
    queue = {}
    for _, x in ipairs(lost) do  -- each kind of message hears once that it did not go out
      if not told[x.kind] then
        told[x.kind] = true
        x.done(why)
      end
    end
  end
  C_Timer.After((ok or why) and SEND_GAP or RETRY, pump)
end

-- the messages of one kind; what is left of older ones of that kind is of no use. done(nil) after the last, done(why) when they are given up.
-- to: whispered to this player instead of sent to the raid
local function enqueue(kind, texts, done, to, slow)
  for i = #queue, 1, -1 do
    if queue[i].kind == kind then table.remove(queue, i) end
  end
  for i, text in ipairs(texts) do
    queue[#queue + 1] = { kind = kind, text = text, to = to, slow = slow, done = function(why) if why or i == #texts then done(why) end end }
  end
  if not sending then pump() end
end

-- a line on the bar for the leader once nothing else is said there
local function note(nr, words)
  C_Timer.After(2, function()
    if nr ~= shareNr then return end
    if barText or posting or moving then return note(nr, words) end
    tell(words())
  end)
end

local function countUsers()
  local n = 0
  for _, m in ipairs((read())) do
    if users[m.name] then n = n + 1 end
  end
  return ("Sent to %d addon user%s"):format(n, n == 1 and "" or "s")
end

-- {character = true} of the alts to name in what goes out; nil (all of them) when not every name can be read
local function presentAlts(s)
  local chars = s.hidden == 0 and {} or nil
  for _, h in ipairs(chars and s.here.here or {}) do
    if h.char ~= h.name then chars[h.char] = true end
  end
  return chars
end

-- everybody's own assignment for this boss, to the addons in the raid; they listen to the leader and assistants only
-- told_(text): it went out to the raid's addons; told_(nil): it did not. Set up groups sends anew, which still answers the boss posted just before
local function share(s, told_)
  R.due = told_ or R.due
  local function after(text)
    local f = R.due
    R.due = nil
    if f then f(text) end
  end
  if inside or s.rank == 0 or ns.LootVote and ns.LootVote.testing and ns.LootVote.fake then return after() end
  shareNr = shareNr + 1
  local nr = shareNr
  local lost  -- the buffs did not go either: a locked chat drops all that waits, and the one line says it for both
  local function failed(why) note(nr, function() return (lost and "Own assignments and buffs not sent: " or "Own assignments not sent: ") .. why end) end
  local own = true  -- the assignments are out or on their way
  if not has(C_ChatInfo, "SendAddonMessage") then
    if not toldNoSend then failed("not available in this game version") end
    toldNoSend = true
    return after()
  end
  local text = R.Share(s.raid, s.boss and s.boss.name or data.title, s.variant, s.want, presentAlts(s))
  enqueue("own", R.Chunks(text, session, nr), function(why)
    if why then
      own = false
      failed(why)
      return after()
    end
    after(text)
    note(nr, countUsers)
  end)
  R.SendBuffs(s.raid, function(why)
    if not why then return end
    lost = true
    if own then note(nr, function() return "Buffs not sent: " .. why end) end
  end)
end

-- ---- the buffs for everybody's own window: the website's usual lines, in a message of their own behind all else (what a boss changes travels with
-- the jobs). An addon before 1.2.1 drops it

R.BUFFS_KEPT = 3 * 3600  -- as long as an own assignment is kept

function R.Hash(names)
  local sorted, h = { unpack(names) }, 0
  table.sort(sorted)
  local words = table.concat(sorted, ";")
  for i = 1, #words do h = (h * 31 + words:byte(i)) % 1000003 end
  return h
end

-- the buff lines of these groups as addon messages
function R.BuffMessages(raid, sess, nr)
  local names, lines = {}, {}
  for i, p in ipairs(raid.players) do names[i] = p.name end
  lines[1] = R.Hash(names)
  for _, line in ipairs(raid.buffs) do
    if line:sub(1, 3) ~= ">> " then lines[#lines + 1] = line end
  end
  return R.Chunks(R.Pack(table.concat(lines, "\n"), db.stamp or { made = data.made or 0, pasted = 0 }), sess, nr, "bf")
end

-- kind "bf", enqueued slow so jobs and groups never wait for it. With every Post and Groups, also unchanged: who joined, reloaded or logged in since
-- has it with their assignment
function R.SendBuffs(raid, done)
  if not has(C_ChatInfo, "SendAddonMessage") then return end
  Ord.bfNr = (Ord.bfNr or 0) + 1
  enqueue("bf", R.BuffMessages(raid, session, Ord.bfNr), done, nil, true)
end

function Ord.fresh(c) return type(c) == "table" and type(c.at) == "number" and now() - c.at < R.BUFFS_KEPT end

-- "bf": the leader's buff lines; the newest groups count when two officers post
function Ord.buffMessage(text, from)
  local id = "bf;" .. from
  boxes[id] = boxes[id] or {}
  local whole = R.Collect(boxes[id], (text:gsub("^(%d+);bf;", "%1;")))
  if not whole then return end
  local packed, stamp = R.Unpack(whole)
  if not packed or Ord.fresh(db.buffs) and R.Newer(db.buffs, stamp) then return end
  local lines = {}
  for line in (packed .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  local hash = tonumber(table.remove(lines, 1))
  db.buffs = { hash = hash, lines = lines, made = stamp.made, pasted = stamp.pasted, at = now() }
  return true
end

-- the buffs for an own assignment (got: R.Mine's), from these lines
function Ord.buffsOf(got, lines, back, all)  -- all: as if everybody were here
  local members, hidden = read()
  local here
  if hidden == 0 and not all then
    here = {}
    for _, m in ipairs(members) do here[m.name] = true end
    for alt, name in pairs(got.alts or {}) do
      if here[alt] then here[name] = true end
    end
  end
  return R.Buffs(lines, { me = got.me, names = got.roster, groups = got.groups, here = here, changes = got.changes, back = back })
end

-- what the last boss replaced and this one does not: said until the next boss
function Ord.backFrom(last, got)
  if type(last) ~= "table" or not last.roster or R.Hash(last.roster) ~= R.Hash(got.roster) then return {} end
  local was, now_, out = last.boss ~= got.boss and R.Olds(last) or last.back or {}, R.Olds(got), {}
  for old in pairs(was) do
    if not now_[old] then out[old] = true end
  end
  return out
end

-- the buffs go along with the first boss of a night, and again when they changed. -> the lines, and what to call once they are out
local BUFFS_AGAIN = 8 * 3600
local function buffLines(raid, again)
  if #raid.buffs == 0 then return {} end
  local out = R.BuffChat(raid)
  table.remove(out, 1)
  if not out[1] then return {} end
  local words, sent = table.concat(out, "\n"), db.buffsSent
  if not again and type(sent) == "table" and sent.words == words and type(sent.at) == "number" and time() - sent.at < BUFFS_AGAIN then return {} end
  if #out[1] + 7 <= MAX_BYTES then out[1] = "Buffs: " .. out[1] else table.insert(out, 1, "Buffs:") end
  return out, function() db.buffsSent = { words = words, at = time() } end
end

-- "Post again" on the Buffs page: the lines that went with the first boss, under the rules of Post
function R.PostBuffs()
  local s = yours()
  local no = reason("boss", s)
  if no then return tell(no) end
  if tour("Post again would put the buffs in raid chat") then return end
  local lines, sent = buffLines(s.raid, true)
  if #lines > 0 then post(lines, 0, sent) end
end

-- the one button: a warning that it is there, then in raid chat who does what for players without the addon, and the buffs
local function postAll()
  local s = yours()
  local no = reason("boss", s)
  if no then return tell(no) end
  if tour("Post would put the assignments and the buffs in raid chat") then return end
  local all, boss = R.BossChat(s.boss.name, s.variant, s.raid), s.boss.name
  local buffs, sent = buffLines(s.raid)
  local function with(lines)
    local out = { unpack(lines) }
    for _, l in ipairs(buffs) do out[#out + 1] = l end
    return out
  end
  if locked() then return post(all, s.rank) end
  R.posted = (R.posted or 0) + 1
  local nr = R.posted
  local function later(lines)  -- behind the warning, unless another boss was posted since
    if nr ~= R.posted or #lines == 0 then return end
    if posting then return C_Timer.After(1, function() later(lines) end) end
    post(lines, 0, sent)
  end
  if s.rank == 0 then return post(with(all), 0, sent) end
  post({ boss .. ": check your assignment (addon or raid chat)" }, s.rank)
  posting = true  -- a double click is one post
  C_Timer.After(1, function()
    posting = false
    R.Paint()
  end)
  share(s, function(text)
    table.remove(all, 1)
    if not text then return later(with(all)) end
    C_Timer.After(3, function()  -- the addons that got it say so
      local lacks, here = {}, {}
      for _, m in ipairs((read())) do
        here[m.name] = true
        if not users[m.name] and m.name ~= me() and m.online ~= false then lacks[#lacks + 1] = m.name end
      end
      local lines = R.LackLines(text, lacks, here, s.raid)
      later(with(#lines < #all and lines or all))
    end)
  end)
end

-- a party has no place for more than five: the first click makes it a raid
local function needsRaid(s) return not inside and IsInGroup() and not IsInRaid() and #s.raid.players > PLACES end

local function invite()
  local s = yours()
  local no = reason("invite", s)
  if no then return tell(no) end
  if tour(needsRaid(s) and "Invite missing would make your group a raid" or "Invite missing would invite the missing players") then return end
  if needsRaid(s) then
    if not has(C_PartyInfo, "ConvertToRaid") then return tell("Making a raid is not available in this game version: do it by hand") end
    C_PartyInfo.ConvertToRaid()
    return tell("Made it a raid: press Invite again")
  end
  if not has(C_PartyInfo, "InviteUnit") then return tell("Inviting is not available in this game version: invite by hand") end
  local n = IsInRaid() and #s.here.missing or math.min(#s.here.missing, PLACES - 1)  -- alone: a party first
  for i = 1, n do C_PartyInfo.InviteUnit(s.here.missing[i].name) end
  tell(n .. " invited" .. (n < #s.here.missing and ", " .. #s.here.missing - n .. " more once it is a raid" or ""))
end

local function stop(text)
  moving = nil
  tell(text)
end

-- one move, then wait until the raid shows it
local function step()
  local run = moving
  if not run then return end
  if inFight() then return stop("Stopped: a fight started") end
  if not IsInRaid() then return stop("Stopped: you are not in a raid group") end
  local members, hidden, rank, known = read()
  if hidden > 0 or not known then return stop("Stopped: the raid is " .. UNREADABLE) end
  if rank == 0 then return stop("Stopped: needs raid leader or assistant") end
  local roster, at = rosterOf(R.Here(run.raid, members)), {}
  for _, p in ipairs(roster) do at[p.name] = p end
  local last = run.last
  if last then
    local p, q = at[last.name], last.with and at[last.with]
    local landed = (not p or p.group == last.to) and (not q or q.group == last.from)
    if not landed then
      if GetTime() - run.at >= WAIT - 0.05 then stop("Stopped: the move of " .. last.name .. " to group " .. last.to .. " did not land") end
      return
    end
  end
  local move = R.Plan(roster, run.want)
  if not move then
    setup = false
    return stop("Everybody is in the right group")
  end
  if run.steps >= MAX_STEPS then return stop("Stopped after " .. MAX_STEPS .. " moves") end
  run.steps, run.last, run.at = run.steps + 1, move, GetTime()
  C_Timer.After(WAIT, function() if moving == run and run.last == move then step() end end)
  if move.with then
    SwapRaidSubgroup(at[move.name].index, at[move.with].index)
  else
    SetRaidSubgroup(at[move.name].index, move.to)
  end
end

local function canMove() return type(SetRaidSubgroup) == "function" and type(SwapRaidSubgroup) == "function" end

local function move()
  local s = yours()
  local no = reason("groups", s)
  if no then return tell(no) end
  if tour("Move would move players between the groups") then return end
  if not canMove() then return tell("Moving players is not available in this game version: do these moves by hand") end
  moving = { raid = s.raid, want = s.want, steps = 0 }
  R.Paint()
  step()
end

-- the window's button: the list, to look first
local function showSetup()
  local s = yours()
  local no = reason("groups", s)
  if no then return tell(no) end
  if inside then tour("Set up groups would show who has to move") end
  look, setup, buffsShown = nil, true, false
  share(s)
  main.open()
end

-- the bar's button: everybody moves straight away
local function setUpNow()
  if not reason("groups", yours()) and tour("Set up groups would move players between the groups") then return end
  if not canMove() then showSetup() return move() end  -- the list of what to do by hand
  local s = yours()
  if not reason("groups", s) then share(s) end
  move()
end

local function go(name)
  db.at[data.type], setup, buffsShown = name, false, false
  R.Paint()
end

local function turn(by)
  local raid = mine()
  if not raid or #raid.bosses == 0 then return end
  local order, _, i = orderOf(raid), current(raid)
  if order[i + by] then go(order[i + by]) end
end

local function shift(name, by)
  local raid = look or mine() or data.raids[1]
  local order = orderOf(raid)
  for i, n in ipairs(order) do
    if n == name and order[i + by] then
      order[i], order[i + by] = order[i + by], n
      db.order[data.type] = order
      return R.Paint()
    end
  end
end

-- ---------------------------------------------------------------- frames

local button, able = U.Button, U.Able

local function text(parent, wrap, hex) return U.Text(parent, T.body, hex or T.white, wrap) end

-- a text and its height
local function high(t) return math.max(t:GetStringHeight() or 0, T.body) end

local function floating(name, key, point, x, y) return U.Window(name, SlowPatrolDB.raid, key, "HIGH", point, x, y) end

local OWN_IN_BAR = true  -- an officer's own assignment is in the bar while that shows, not also in a window of its own

-- one line of R.Buffs as shown: a heading, "Label: words", or plain words ("" keeps the two parts apart)
function R.BuffWords(l)
  if l.head then return color(T.label, l.head) end
  if l.label then return color(T.label, l.label .. ":") .. " " .. l.text end
  return l.text
end

-- your own assignment: the boss, your group, your jobs
local trial  -- the tour's own assignment (LootTest.lua): while it is there the real one and its setting are left alone

-- the notes for the role you play, {{label, text}}: only for who has the website's text (officers)
local NEAR = { ROGUE = "melee", WARRIOR = "melee", PALADIN = "melee", MAGE = "ranged", WARLOCK = "ranged", PRIEST = "ranged", HUNTER = "ranged" }
-- which of the website's notes per role are yours: {tanks|healers|melee|ranged = 1}; which of the two a druid's or shaman's damage is, the text
-- does not say: both
local function rolesOf(raid)
  local name, p = me(), nil
  if not raid or not name then return end
  for _, x in ipairs(raid.players) do
    if x.name == name or not p and x.name == raid.alts[name] then p = x end
  end
  if not p then return end
  local near = NEAR[p.class]
  return p.role == "T" and { tanks = 1 } or p.role == "H" and { healers = 1 } or near and { [near] = 1 } or { melee = 1, ranged = 1 }
end

local function ownNotes(bossName)
  local raid, out = mine(), {}
  if not raid or db.notesOff then return out end
  local for_ = rolesOf(raid)
  if not for_ then return out end
  for _, boss in ipairs(raid.bosses) do
    for _, w in ipairs(boss.name == bossName and boss.variants[1] and boss.variants[1].warn or {}) do
      local who, words = w:match("^For (%l+): (.+)$")
      if who and for_[who] then out[#out + 1] = { label = "For " .. who, text = words } end
    end
  end
  return out
end

local function paintOwn()
  local own, hidden = own, db.meHidden or db.meOff
  if trial then own, hidden = trial.own, trial.hidden end
  if not own or hidden or OWN_IN_BAR and not trial and R.InBar then
    if ownFrame then ownFrame:Hide() end
    return
  end
  if not ownFrame then
    ownFrame = floating("SlowPatrolMine", "mePos", "RIGHT", -60, 60)
    ownFrame.title = U.Text(ownFrame, T.title, T.head, false, true)
    ownFrame.title:SetPoint("TOPLEFT", T.pad, -11)
    ownFrame.group = text(ownFrame)
    ownFrame.group:SetPoint("TOPLEFT", T.pad, -34)
    ownFrame.jobs = text(ownFrame, true)
    ownFrame.jobs:SetPoint("TOPLEFT", T.pad, -56)
    ownFrame.jobs:SetSpacing(3)
    ownFrame.fold = U.Button(ownFrame, "", function()
      db.buffsFolded = not db.buffsFolded or nil
      R.Paint()
      paintOwn()
    end)
    ownFrame.buffs = text(ownFrame, true)
    ownFrame.buffs:SetSpacing(3)
    U.Close(ownFrame, R.CloseOwn)
  end
  local buffs = {}
  if not trial and own.roster and Ord.fresh(db.buffs) and db.buffs.hash == R.Hash(own.roster) then buffs = Ord.buffsOf(own, db.buffs.lines, own.back) end
  local said = #buffs > 0 and not db.buffsFolded  -- then what this boss changes is said there
  local lines = {}
  for _, l in ipairs(own.lines) do
    if not (said and l.label == "Buff") then lines[#lines + 1] = color(T.label, l.label) .. (l.text ~= "" and "  " .. l.text or "") end
  end
  if #own.lines == 0 then lines[1] = color(GREY, "nothing special on this boss") end
  for _, l in ipairs(trial and {} or ownNotes(own.boss)) do lines[#lines + 1] = color(T.label, l.label) .. "  " .. l.text end
  ownFrame.title:SetText(own.boss)
  ownFrame.group:SetText((own.group and "Group " .. own.group or "") .. (own.as and color(GREY, "  as " .. own.as) or ""))
  ownFrame.jobs:SetText(table.concat(lines, "\n"))
  local wide = math.max(T.own, U.Width(own.boss, T.title, true) + 2 * T.pad + T.low + 8, U.Width(ownFrame.group:GetText(), T.body) + 2 * T.pad)
  ownFrame.jobs:SetWidth(wide - 2 * T.pad)
  local down = 56 + (#lines > 0 and high(ownFrame.jobs) or 0)
  if #buffs > 0 then
    ownFrame.fold:SetText(db.buffsFolded and "Show buffs" or "Hide buffs")
    ownFrame.fold:SetWidth(ownFrame.fold.need)
    ownFrame.fold:ClearAllPoints()
    ownFrame.fold:SetPoint("TOPLEFT", T.pad, -(down + 8))
    ownFrame.fold:Show()
    down = down + 8 + T.high
  else
    ownFrame.fold:Hide()
  end
  if said then
    local words = {}
    for i, l in ipairs(buffs) do words[i] = R.BuffWords(l) end
    ownFrame.buffs:SetText(table.concat(words, "\n"))
    ownFrame.buffs:SetWidth(wide - 2 * T.pad)
    ownFrame.buffs:ClearAllPoints()
    ownFrame.buffs:SetPoint("TOPLEFT", T.pad, -(down + 4))
    ownFrame.buffs:Show()
    down = down + 4 + high(ownFrame.buffs)
  else
    ownFrame.buffs:Hide()
  end
  -- while the same boss is shown it grows downwards: its top stays where it is
  if ownFrame:IsShown() and ownFrame.of == own.boss and ownFrame.GetLeft then
    local left, top = ownFrame:GetLeft(), ownFrame:GetTop()
    if left and top then
      ownFrame:ClearAllPoints()
      ownFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
  end
  ownFrame.of = own.boss
  ownFrame:SetSize(wide, down + T.pad)
  ownFrame:Show()
end

-- mine: the tour's own assignment; raid: {text = an SPC1 text of invented groups, here = who of them stands in the invented group}
function R.Pretend(mine, raid)
  trial = { own = mine, hidden = true }
  local members = {}
  for i, p in ipairs(raid and raid.here or {}) do
    members[i] = { name = p.name, class = p.class, group = p.group, online = true, index = i, rank = p.name == me() and 2 or 0 }
  end
  tale = raid and { data = R.Parse(raid.text), members = members, db = { order = {}, at = {}, tanks = {}, all = {} }, setup = false, buffsShown = false }
  paintOwn()
end

function R.PretendShown()
  if trial then trial.hidden = false end
  paintOwn()
end

function R.Unpretend()
  if not trial then return end
  trial, tale = nil, nil
  if R.Untale then R.Untale() end
  paintOwn()
end

-- meOff: kept hidden until you choose otherwise; meHidden: its cross (all an older version saved, so read as that), until your assignments
-- change or the next ready check
function R.ToggleOwn(keep)
  if trial then
    trial.hidden = not trial.hidden
    return paintOwn()
  end
  if keep == nil then keep = not (db.meHidden or db.meOff) end
  db.meOff, db.meHidden = keep or nil, nil
  print("SlowPatrol: your own assignment is " .. (db.meOff and "hidden, /sp me shows it again" or own and "shown" or "shown as soon as the raid leader posts a boss"))
  paintOwn()
end

function R.CloseOwn()
  if trial then return R.ToggleOwn() end
  db.meHidden = true
  print("SlowPatrol: your own assignment is closed, it comes back when it changes or at a ready check")
  paintOwn()
end

-- ---------------------------------------------------------------- the tank order in the game



-- "20 Dec"
function Ord.dayMonth(at) return (date("%d %b", at):gsub("^0", "")) end

-- a first name, or the whole name when two of them share it
local function short(name, names)
  local first = name:match("^%S+")
  for _, other in ipairs(names) do
    if other ~= name and other:match("^%S+") == first then return name end
  end
  return first
end

function Ord.lacks(costs)
  local out = {}
  for i, cost in ipairs(costs) do out[i] = R.Lack(cost) end
  return table.concat(out, ", ")
end

function Ord.copyOf(list)
  local out = {}
  for i, x in ipairs(list) do out[i] = x end
  return out
end

function Ord.swapped(list, i, j)
  local out = Ord.copyOf(list)
  out[i], out[j] = out[j], out[i]
  return out
end

-- the date of the groups loaded here, nil without one
function Ord.night(raidType) return data and data.type == raidType and data.date ~= "" and data.date or nil end

-- order, site: characters. main nil: the website's order again. The empty entry stays, so that another raid leader's older one does not bring it back
-- night: the date of the groups the choice was made with. outcome: of a question, whose night may not be this player's
local function save(raidType, boss, order, site, by, costs, night, outcome)
  local all = db.tanks[raidType] or {}
  db.tanks[raidType] = all
  all[boss] = type(all[boss]) == "table" and all[boss] or {}
  local other, main, names = not R.Same(order, site), order[1], Ord.copyOf(order)
  table.sort(names)
  if not other and by == "leader" then main = nil end
  local key = table.concat(names, "|")
  local before = R.Entry(all[boss][key])  -- always newer than what it replaces: another raid leader's addon takes the newest
  local here = Ord.night(raidType)
  if outcome and before and here and night and night ~= here and R.ForNight(before, here) then return end
  all[boss][key] = { main = main, at = math.max(now(), before and before.at and before.at + 1 or 0), by = by, cost = main and table.concat(costs, ",") or nil,
    order = main and other and Ord.copyOf(order) or nil, night = night }
end

local function myRank() return (select(3, read())) end

function Ord.namesOf(ask, places)
  local out = {}
  for i, nr in ipairs(places) do out[i] = ask.tanks[nr] end
  return out
end

-- what the tanks agreed on or a raid leader chose is saved, once each time it changes
function Ord.keepOutcome()
  local ask = tk.ask
  if not ask or myRank() == 0 then return end
  for i, r in ipairs(R.Settle(ask).bosses) do
    local mark = r.how and r.how .. table.concat(r.places, ".")
    if mark and ask.applied[i] ~= mark then
      local boss = ask.bosses[i]
      ask.applied[i] = mark
      if r.how == "agreed" then ask.places[i], ask.decided[i] = r.places, nil end
      save(ask.type, boss.name, Ord.namesOf(ask, r.places), Ord.namesOf(ask, boss.order), r.how, boss.costs[r.places[1]], ask.night, true)
    end
  end
end

-- the order now goes in a message of its own before the state an older addon reads
function Ord.sendState()
  local ask = tk.ask
  if not ask or myRank() == 0 then return end
  local texts = R.Chunks(R.Placed(ask), ask.session, ask.nr, "tg")
  for _, t in ipairs(R.Chunks(R.State(ask), ask.session, ask.nr, "to")) do texts[#texts + 1] = t end
  enqueue("to", texts, function(why) tk.unsent = why and true or nil end)  -- again after the fight
end

-- a fight, for the tanks' requests: nothing lights up or prints until it is over
function Ord.busy() return inFight() or type(IsEncounterInProgress) == "function" and IsEncounterInProgress() and true or false end

-- a tank's new request: the bar lights up once and chat names who
function Ord.signal()
  local ask = tk.ask
  if not ask or not data or ask.type ~= data.type or trial or inside or Ord.busy() or myRank() == 0 or Ord.notLead() then return end
  local new = {}
  for i, r in ipairs(R.Settle(ask).bosses) do
    for _, a in ipairs(r.asks) do
      local key = i .. ":" .. a.nr .. ":" .. table.concat(a.places, ".")
      ask.heard = ask.heard or {}
      if a.nr ~= tk.me and not ask.heard[key] then ask.heard[key], new[a.nr] = true, true end
    end
  end
  for nr, name in ipairs(ask.tanks) do
    if new[nr] then print("SlowPatrol: " .. short(name, ask.tanks) .. " wants another tank order: press Review on the bar.") end
  end
  if next(new) and bar and bar:IsShown() then U.Flash(bar, 3) end
end

local function changed(tell_others)
  Ord.keepOutcome()
  Ord.signal()
  if tell_others then Ord.sendState() end
  R.Paint()
end

-- a raid leader's choice for boss i of the question: what the tanks asked before is answered by it
function Ord.decide(i, places)
  local ask = tk.ask
  ask.places[i], ask.applied[i] = places, nil
  ask.decided[i] = R.Same(places, ask.bosses[i].order) and 0 or places[1]
  for nr in pairs(ask.answers) do R.Keep(ask, nr, i) end
end

-- ---- the window: the raid leader's, or a tank's while they answer

local orderWin, orderPretend

function Ord.openOrder(mode)
  if orderWin and not orderWin:IsShown() then orderWin.wide, orderWin.tall = nil, nil end  -- opened anew: as small as it can be
  tk.open, tk.mode, tk.later = true, mode, nil
  orderPretend = inside and true or false
  R.PaintOrder()
  if orderWin and orderWin.Raise then orderWin:Raise() end  -- it pops up over the main window
end

function Ord.popOrder(mode)
  if inFight() then tk.later = mode return end  -- nothing pops up in a fight
  Ord.openOrder(mode)
end

-- what a click in the window does runs on the raid the window shows: the tour's invented one, or yours
local function live(fn) return function(...) if orderPretend then return inTale(fn, ...) end return fn(...) end end

local function newAsk(ask, theirs, nr, mine_, from)
  ask.session, ask.nr, ask.mine, ask.at = theirs, nr, mine_, now()
  tk.ask, tk.me, tk.open, tk.mode, tk.pending, tk.all, tk.note, tk.sending, tk.from, tk.stash = ask, nil, false, nil, {}, nil, nil, nil, from, nil
  for i, name in ipairs(ask.tanks) do
    if name == me() then tk.me = i end
  end
  if tk.me then
    if mine_ then ask.answers[tk.me] = {} end  -- who asks decides: their own order is their answer
    Ord.popOrder(mine_ and "lead" or "tank")
  end
end

-- a question closes: who has not answered is fine with the order as it stands, and can still send another
local function close(ask)
  if tk.ask ~= ask or ask.closed or not ask.mine or myRank() == 0 then return end
  ask.closed = true
  for nr in ipairs(ask.tanks) do ask.answers[nr] = ask.answers[nr] or {} end
  changed(true)
end

-- the first boss pull closes the question, trash does not; a later one ends the other orders that came in since
function Ord.pulled()
  local ask = tk.ask
  if not (ask and ask.mine) then return end
  if not ask.closed then return close(ask) end
  local any
  for i, r in ipairs(R.Settle(ask).bosses) do
    for _, a in ipairs(r.asks) do
      R.Keep(ask, a.nr, i)
      any = true
    end
  end
  if any then changed(true) end
end

function Ord.sendAsk(one)
  local s = yours()
  local no = reason("ask", s, one)
  if no then return tell("Tanks not asked: " .. no) end
  tk.nr = (tk.nr or 0) + 1
  local text = R.Ask(data, s.raid, one and { s.boss.name } or orderOf(s.raid), db.tanks[data.type], s.chars)
  local ask = R.ReadAsk(text)
  ask.night = Ord.night(data.type)
  local number, by = {}, {}
  for i, name in ipairs(ask.tanks) do number[name] = i end
  for _, b in ipairs(s.raid.bosses) do by[b.name] = b end
  for i, b in ipairs(ask.bosses) do  -- the whole saved order: the question itself holds only the main
    local places = {}
    for _, name in ipairs(R.Places(by[b.name], R.Saved(by[b.name], db.tanks[data.type], s.chars), s.chars)) do places[#places + 1] = number[name] end
    ask.places[i] = places
  end
  -- the night goes in a message of its own, first: an addon up to 1.2.1 drops it, and the question it reads is as before. Past the queue, so
  -- that the question leaves at once: behind it in the queue, a boss pulled straight after the press kept the question from the tanks. One the
  -- game refuses goes in the queue after all, in front of the question, and is tried again with it
  local out = R.Chunks(text, session, tk.nr, "t")
  if ask.night then
    local night = VERSION .. ";tn;" .. session .. ";" .. tk.nr .. ";" .. ask.night
    if not (IsInRaid() and not locked() and Ord.send(night)) then table.insert(out, 1, night) end
  end
  enqueue("t", out, function(why)
    if not why then return end
    if tk.ask == ask then tk.ask = nil end
    R.Paint()
    tell("Tanks not asked: " .. why)
  end)
  newAsk(ask, session, tk.nr, true)
  for i, name in ipairs(ask.tanks) do ask.said[i] = users[name] or i == tk.me or false end
  C_Timer.After(Ord.CLOSE_AFTER, function() close(ask) end)
  Ord.sendState()
  R.Paint()
end

-- saved orders on their way to the other raid leaders: with the website's list by whisper, else on the raid channel
function Ord.sendOrders(kind, texts, done)
  if not Ord.listed() then return enqueue(kind, texts, done) end
  local leads = {}
  for _, m in ipairs((read())) do
    if m.name ~= me() and m.online and Ord.lists(m.name) then leads[#leads + 1] = m.name end
  end
  for i, lead in ipairs(leads) do  -- the saved orders are the raid leaders' own: nothing on the raid channel
    enqueue(kind .. lead, texts, i == #leads and done or function() end, lead)
  end
end

-- a one-tank boss is not in the question: with one out, its saved order goes to the other raid leaders at once
function Ord.sendOne(boss)
  if not (tk.ask and tk.ask.type == data.type and myRank() > 0) then return end
  local there = {}
  for key in pairs(db.tanks[data.type][boss]) do
    for name in key:gmatch("[^|]+") do there[name] = true end
  end
  local texts = R.Chunks(R.Orders({ [boss] = db.tanks[data.type][boss] }, data.type, there, "A"), session, nil, "tp")
  tk.unsentOne = tk.unsentOne or {}
  Ord.sendOrders("tp " .. boss, texts, function(why) tk.unsentOne[boss] = why and true or nil end)  -- again after the fight
end

-- with another raid leader in the raid the saved orders are exchanged first, so that the question holds the newest
-- one: about the boss the bar is on, to the tanks of that boss
-- groups of an earlier night are still loaded: asked first. Tonight as for a saved order (R.ForNight); closed, nothing is asked
function Ord.oldGroups(go)
  local y, m, d = data.date:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not (y and ns.LootNight and ns.LootNight.Ask) or R.ForNight({ at = now() }, data.date) then return false end
  local when = Ord.dayMonth(time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }))
  Ord.asksOld = (Ord.asksOld or 0) + 1  -- a number of its own: closed with the cross, the next press asks at once
  ns.LootNight.Ask("oldGroups", "old" .. Ord.asksOld, "These groups are of " .. when .. ", not tonight.", "Import tonight's groups first?",
    { { "Ask anyway", function() U.Try({ go = go }, "go") end }, { "Open import", function() U.Try(ns.Main, "Show", "import") end, true } }, "Ask tanks")
  return true
end

local function askTanks(one, anyway)
  local s = yours()
  local no = reason("ask", s, one)
  if no then return tell(no) end
  if tour("Ask tanks would ask the tanks for the order") then return end
  if not anyway and Ord.oldGroups(function() askTanks(one, true) end) then return end
  local listed = Ord.listed()
  local there, others = {}, false
  for _, m in ipairs((read())) do
    there[m.name] = true
    if listed then
      if m.name ~= me() and m.online and Ord.lists(m.name) then others = true end
    elseif (m.rank or 0) > 0 and m.name ~= me() then others = true end
  end
  if not others then return Ord.sendAsk(one) end
  tk.asking = true
  tell("Asking the tanks")
  local texts = R.Chunks(R.Orders(db.tanks[data.type] or {}, data.type, there, "Q"), session, nil, "tp")
  local function sent(why)
    C_Timer.After(why and 0 or ORDERS_WAIT, function()
      if not tk.asking then return end
      tk.asking = nil
      Ord.sendAsk(one)
    end)
  end
  Ord.sendOrders("tp", texts, sent)
end

R.AskAll = told(function() askTanks() end)

-- the question's boss that is this one of the website's, and its number
function Ord.asked(boss, names)
  local ask = tk.ask
  if not ask or ask.type ~= data.type or myRank() == 0 then return end
  if ask.night and Ord.night(data.type) and ask.night ~= data.date then return end  -- a question of other groups: your own click is for these
  for i, b in ipairs(ask.bosses) do
    if b.name == boss and #b.order == #names then
      local there = Ord.namesOf(ask, b.order)
      if R.Full(there, names) then return i, b end
    end
  end
end

-- a raid leader's own order for a boss (characters). quiet: more follow and the caller tells the raid
function Ord.setPlaces(s, boss, order, quiet)
  local costs = {}
  for _, v in ipairs(boss.variants) do
    if charOf(s.chars, v.main) == order[1] then costs = R.Costs(boss.variants[1], v) end
  end
  local i, b
  if not (look or ns.LootVote and ns.LootVote.testing) then i, b = Ord.asked(boss.name, order) end
  if i then
    local places = {}
    for _, name in ipairs(order) do
      for _, nr in ipairs(b.order) do
        if tk.ask.tanks[nr] == name then places[#places + 1] = nr end
      end
    end
    Ord.decide(i, places)
    if not quiet then changed(true) end
  else
    save(data.type, boss.name, order, R.Site(boss, s.chars), "leader", costs, Ord.night(data.type))
    if boss.one and not (look or ns.LootVote and ns.LootVote.testing) then Ord.sendOne(boss.name) end
    if not quiet then R.Paint() end
  end
end

-- a click on place i of a boss gives it to who stands at j. On a one-tank boss that one is the tank, the others stay as the website has them
function Ord.put(s, boss, places, i, j)
  Ord.setPlaces(s, boss, boss.one and R.Front(R.Site(boss, s.chars), places[j]) or Ord.swapped(places, i, j))
end

-- the order of all tanks for the whole evening (nil: the website's on every boss). A boss with fewer tanks keeps it without the others
function Ord.setAll(order)
  local s = yours()
  if not s then return end
  db.all[data.type] = order
  db.allNight = db.allNight or {}
  db.allNight[data.type] = data.date
  for _, b in ipairs(s.raid.bosses) do
    if #b.variants > 1 and not b.one then
      local at = R.Places(b, R.Saved(b, db.tanks[data.type], s.chars), s.chars)
      local want = order and R.Only(order, R.Site(b, s.chars)) or R.Site(b, s.chars)
      if not R.Same(at, want) then Ord.setPlaces(s, b, want, true) end
    end
  end
  if tk.ask and tk.ask.type == data.type and myRank() > 0 then changed(true) else R.Paint() end
end

-- the order of all tanks, on the night it was set for
function Ord.allOrder()
  return (data.date == "" or (db.allNight or {})[data.type] == data.date) and db.all[data.type] or nil
end

-- one word about a boss's order
function Ord.orderWord(s, boss, places)
  local ask = tk.ask
  local i = Ord.asked(boss.name, places)
  if i then
    local a = R.Settle(ask).bosses[i].asks[1]
    if a then return color(AMBER, short(ask.tanks[a.nr], ask.tanks) .. " asks") end
  end
  local entry = R.Saved(boss, db.tanks[data.type], s.chars)
  if entry and entry.by == "agreed" and entry.main then return color(GREEN, "agreed"), entry.at end
  local all, site = not boss.one and Ord.allOrder(), R.Site(boss, s.chars)
  if all and R.Same(places, R.Only(all, places)) then return color(GREY, "like all bosses") end
  return (all or not R.Same(places, site)) and color(WHITE, "own order") or ""
end

function Ord.placesOf(s, boss) return R.Places(boss, R.Saved(boss, db.tanks[data.type], s.chars), s.chars) end

-- the tanks who wanted something else than what the leader let stand
function Ord.overruled(ask)
  local out = {}
  for i, r in ipairs(R.Settle(ask).bosses) do
    for nr in pairs(r.held and ask.kept or {}) do
      if ask.kept[nr][i] then out[nr] = true end
    end
  end
  return out
end

-- the line under the tanks: where the order stands, and how many requests wait
function Ord.barState(s, boss, places)
  local ask = tk.ask
  if not (ask and ask.type == data.type and myRank() > 0) then ask = nil end
  local n, who, k = 0, nil, 0
  if ask then
    local seen = {}
    for _, r in ipairs(R.Settle(ask).bosses) do
      for _, a in ipairs(r.asks) do
        n = n + 1
        if not seen[a.nr] then seen[a.nr], k, who = true, k + 1, short(ask.tanks[a.nr], ask.tanks) end
      end
    end
  end
  if n > 0 then
    local words = color(AMBER, k == 1 and who .. " wants another order" or k .. " tanks want another order")
    return words .. (Ord.busy() and color(GREY, DOT .. "review it after the fight") or ""), n
  end
  if #boss.variants < 2 then return "This boss has one tank", 0 end
  if ask and not ask.closed and not boss.one then
    local all, yes, waiting, out_ = 0, 0, 0, Ord.overruled(ask)
    for nr in ipairs(ask.tanks) do
      if nr ~= tk.me then
        all = all + 1
        if not ask.answers[nr] then waiting = waiting + 1 elseif not out_[nr] then yes = yes + 1 end
      end
    end
    if waiting == 0 and yes == all then return color(GREEN, all == 1 and "The tank agrees" or "All " .. all .. " tanks agree"), 0 end
    if waiting > 0 then return "Asked " .. all .. (all == 1 and " tank" or " tanks") .. (yes > 0 and DOT .. color(GREEN, yes .. (yes == 1 and " agrees" or " agree")) or "")
      .. DOT .. waiting .. " no answer yet", 0 end
  end
  local word = Ord.orderWord(s, boss, places)
  return "Order: " .. (word:find("agreed") and color(GREEN, "agreed") or R.Same(places, R.Site(boss, s.chars)) and "the website's" or "your own"), 0
end

-- words cut to what fits in width
local function fit(words, width, size)
  if U.Width(words, size) <= width then return words end
  repeat words = words:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") until words == "" or U.Width(words .. "..", size) <= width
  return words .. ".."
end

-- one control for the bar, the page and the window: a button per place. A click gives the place to another tank; with two tanks it swaps them

function Ord.pick(b)
  local o, k = b.o, b.place
  if #o.who == 2 then return o.swap(1, 2) end
  local list = {}
  for j, w in ipairs(o.who) do
    local now = not o.one and DOT .. "now " .. j or j == 1 and DOT .. "tanks it now" or ""
    list[j] = { classed(w.name, w.class) .. now, j }
  end
  local ask = o.one and "Who tanks " .. o.on .. "?" or "Who takes place " .. k .. " on " .. o.on .. "? The two tanks trade places."
  U.Choose(b, list, function(j) if j ~= k then o.swap(k, j) end end, list[k][1], ask)
end

-- pool: the buttons made before. o = {who = {{name, class}}, lit = {true}, why, swap(i, j), on = boss, x, y, width}
function Ord.places(pool, parent, o)
  local count = o.one and 1 or #o.who  -- a one-tank boss: who tanks it, the others are in the list behind the click
  for k = 1, count do
    local w, b = o.who[k], pool[k]
    if not b then
      b = button(parent, "", function(self) Ord.pick(self) end)
      pool[k] = b
    end
    local lit = o.lit and o.lit[k]
    local name = fit(w.name, o.width - 14 - (o.one and 0 or U.Width(k .. " ", T.body)), T.body)
    b:SetText((o.one and "" or color(T.label, k) .. " ") .. (lit and w.class == "SHAMAN" and name or classed(name, w.class)))
    b:SetSize(o.width, T.high)
    b:ClearAllPoints()
    local at, line = k - 1, 0
    if o.per then at, line = (k - 1) % o.per, math.floor((k - 1) / o.per) end
    b:SetPoint("TOPLEFT", o.x + at * (o.width + (o.gap or 4)), o.y - line * (T.high + T.gap))
    b.place, b.o = k, o
    able(b, o.why, lit)
    b:Show()
  end
  for k = count + 1, #pool do pool[k]:Hide() end
end

-- {{name, class}} of the characters, by first name among all of `names`
function Ord.who(list, names, class)
  local out = {}
  for i, name in ipairs(list) do out[i] = { name = short(name, names), class = class[name] } end
  return out
end

function Ord.classes(s)
  local out = {}
  for _, p in ipairs(s.raid.players) do out[p.name] = p.class end
  for alt, name in pairs(s.raid.alts) do out[alt] = out[name] end
  for _, m in ipairs((read())) do out[m.name] = m.class or out[m.name] end
  return out
end

-- every tank of the raid as characters: the one the website makes main most often first; a saved order of all bosses on top.
-- shared: only the tanks of bosses with two or more, which is who an order of all bosses is about
function Ord.tanks(s, shared)
  local list, mains, seen = {}, {}, {}
  for _, name in ipairs(orderOf(s.raid)) do
    local b = bossOf(s.raid, name)
    for i, n in ipairs(not (shared and b.one) and R.Site(b, s.chars) or {}) do
      if not seen[n] then list[#list + 1], seen[n] = n, #list + 1 end
      mains[n] = (mains[n] or 0) + (i == 1 and 1 or 0)
    end
  end
  table.sort(list, function(a, b) return mains[a] > mains[b] or mains[a] == mains[b] and seen[a] < seen[b] end)
  local all = Ord.allOrder()
  return all and R.Only(all, list) or list
end

-- what the window shows a raid leader
function Ord.lead()
  local raid = mine()
  if not raid then return end
  local s = look_at(raid)
  local ask = tk.ask and tk.ask.type == data.type and myRank() > 0 and tk.ask or nil
  local set = ask and R.Settle(ask)
  local class, tanks = Ord.classes(s), Ord.tanks(s)
  local view = { sub = data.title .. (#data.raids > 1 and ", Raid " .. raid.no or "") .. DOT .. "you decide; the tanks see it at once", rows = {} }
  local all = Ord.tanks(s, true)
  if #all > 1 then
    view.all = { who = Ord.who(all, tanks, class), on = "all bosses", swap = function(i, j) Ord.setAll(Ord.swapped(all, i, j)) end }
  end
  for _, name in ipairs(orderOf(raid)) do
    local b = bossOf(raid, name)
    if #b.variants > 1 then
      local places = Ord.placesOf(s, b)
      local word = Ord.orderWord(s, b, places)
      view.rows[#view.rows + 1] = { name = name, state = word, on = word:find("own order") or word:find(" asks"),
        places = { who = Ord.who(places, tanks, class), on = name, one = b.one, swap = function(i, j) Ord.put(s, b, places, i, j) end } }
    end
  end
  local questions = {}
  for i, r in ipairs(set and set.bosses or {}) do
    for _, a in ipairs(r.asks) do questions[#questions + 1] = { i = i, a = a, places = r.places } end
  end
  local q = questions[1]
  local function called(nr) return classed(short(ask.tanks[nr], ask.tanks), class[ask.tanks[nr]]) end
  if q then
    local function order(places)
      local out = {}
      for k, nr in ipairs(places) do out[k] = k .. " " .. called(nr) end
      return table.concat(out, DOT)
    end
    view.request = { title = color(AMBER, "Change requested") .. DOT .. ask.bosses[q.i].name .. DOT .. "1 of " .. #questions,
      wants = called(q.a.nr) .. " wants: " .. order(q.a.places), now = "Now: " .. order(q.places),
      take = "Take " .. short(ask.tanks[q.a.nr], ask.tanks) .. "'s order" }
    view.take = function()
      Ord.decide(q.i, q.a.places)
      changed(true)
    end
    view.keep = function()
      ask.places[q.i] = q.places
      ask.decided[q.i] = R.Same(q.places, ask.bosses[q.i].order) and 0 or q.places[1]
      R.Keep(ask, q.a.nr, q.i)
      changed(true)
    end
  end
  if ask then
    local asks = {}
    for _, x in ipairs(questions) do asks[x.a.nr] = true end
    view.answers, view.at = {}, ask.at
    local out_ = Ord.overruled(ask)
    for nr in ipairs(ask.tanks) do
      view.answers[nr] = called(nr) .. DOT .. (asks[nr] and color(AMBER, "wants another order") or out_[nr] and color(GREY, "wants another order") or ask.answers[nr] and color(GREEN, "agrees")
        or color(GREY, ask.said[nr] == false and "no addon: set the order here" or "no answer yet"))
    end
  end
  if #view.rows == 0 then view.summary = "Every boss has one tank." end
  view.foot = ask and not ask.closed and "Open questions close at the first boss pull." or ""
  return view
end

-- the order this tank wants for boss i: chosen here, else the answer on its way or given, else as it stands
function Ord.want(i, standing)
  if tk.pending[i] then return tk.pending[i] end
  local sent = tk.sending
  if sent then return sent.orders[i] or sent.answer[i] and R.Front(standing, sent.answer[i]) or standing end
  return R.Wish(tk.ask, tk.me, i, standing) or standing
end

-- what the window shows a tank who was asked
function Ord.tank()
  local ask, who = tk.ask, tk.me
  if not (ask and who) then return end
  local set, class = R.Settle(ask), {}
  for _, m in ipairs((read())) do class[m.name] = m.class end
  local function whos(places) return Ord.who(Ord.namesOf(ask, places), ask.tanks, class) end
  local function called(nr) return nr == who and "you" or short(ask.tanks[nr], ask.tanks) end
  local function lit(places, was)
    local out = {}
    for k, nr in ipairs(places) do out[k] = nr ~= was[k] end
    return out
  end
  local view = { sub = ask.title .. DOT .. (tk.from and "asked by " .. tk.from .. DOT or "") .. "you are " .. classed(short(ask.tanks[who], ask.tanks), class[ask.tanks[who]]),
    rows = {} }
  local start, mains = {}, {}
  for nr in ipairs(ask.tanks) do start[nr], mains[nr] = nr, 0 end
  for _, b in ipairs(ask.bosses) do mains[b.order[1]] = mains[b.order[1]] + 1 end
  table.sort(start, function(a, b) return mains[a] > mains[b] or mains[a] == mains[b] and a < b end)
  local all = tk.all or start
  local changes, costly = {}, {}
  view.all = { who = whos(all), lit = lit(all, start), on = "all bosses", swap = function(i, j)
    tk.all = Ord.swapped(all, i, j)
    for b, boss in ipairs(ask.bosses) do
      if within(boss.order, who) then tk.pending[b] = R.Only(tk.all, set.bosses[b].places) end
    end
    R.PaintOrder()
  end }
  for i, boss in ipairs(ask.bosses) do
    if within(boss.order, who) then
      local standing = set.bosses[i].places
      local want = Ord.want(i, standing)
      local differs = not R.Same(want, standing)
      local note, state, under = boss.note, "", nil
      if tk.pending[i] and differs then
        state = color(GREEN, "changed")
        changes[#changes + 1] = boss.name
        local costs = want[1] ~= standing[1] and boss.costs[want[1]]
        if costs and #costs > 0 then costly[#costly + 1] = { boss = boss.name, costs = costs } end
      elseif differs then
        state = color(GREY, "asked")
      elseif set.bosses[i].how == "leader" or note and note.kind == "l" and standing[1] == boss.main then
        state = color(GREY, "set by the raid leaders")
      elseif note and note.kind == "p" and standing[1] == boss.main then
        state = color(GREY, "their preference" .. (note.at and ", " .. Ord.dayMonth(note.at) or ""))
      end
      if note and note.kind == "j" and want[1] == boss.main then
        under = color(WHY, (note.holder == who and "You have" or called(note.holder) .. " has") .. " an assignment here that " .. called(note.other) .. " cannot do (" .. note.job .. ")")
      end
      view.rows[#view.rows + 1] = { name = boss.name, state = state, under = under, on = differs,
        places = { who = whos(want), lit = lit(want, standing), on = boss.name, swap = function(a, b)
          tk.pending[i], tk.note = Ord.swapped(want, a, b), nil
          R.PaintOrder()
        end } }
    end
  end
  local summary = {}
  if tk.note then summary[1] = color(tk.note == "Sending" and GREY or AMBER, tk.note) end
  if #changes > 0 then
    summary[#summary + 1] = #changes .. (#changes == 1 and " boss" or " bosses") .. " changed. Your order goes to the raid leader and the other tanks."
    local words = {}
    for k, x in ipairs(costly) do words[k] = Ord.lacks(x.costs) .. (#changes > 1 and " on " .. x.boss or "") end
    if #words > 0 then summary[#summary + 1] = color(AMBER, "With this order: " .. table.concat(words, ", ") .. ".") end
  end
  view.summary = table.concat(summary, " ")
  local ones = {}
  for k, one in ipairs(ask.ones) do
    local nr, other
    for i, name in ipairs(ask.tanks) do if name == one.tank then nr = i else other = i end end
    ones[k] = one.n .. (one.n == 1 and " boss" or " bosses") .. " with one tank: " .. (nr and called(nr) or one.tank:match("^%S+")) .. (nr == who and " tank" or " tanks")
      .. (nr and ask.type == "barrow" and #ask.tanks == 2 and ", " .. called(other) .. (other == who and " play damage" or " plays damage") or "")
  end
  view.foot = table.concat(ones, "\n")
  return view
end

-- the answer goes to the raid leaders: the main as an older addon reads it, and the whole order beside it
local function submit(fine)
  if tour("your answer would go to the raid leaders") then
    if inside then
      tk.answered, tk.open = true, false
      R.PaintOrder()
    end
    return
  end
  if tk.sending then return end  -- one answer at a time: the one on its way is not overtaken
  local ask, who, set, answer, orders = tk.ask, tk.me, R.Settle(tk.ask), {}, {}
  for i, boss in ipairs(ask.bosses) do
    if within(boss.order, who) then
      local standing = set.bosses[i].places
      local want = fine and standing or Ord.want(i, standing)
      if want[1] ~= boss.main then answer[i] = want[1] end
      if answer[i] or not R.Same(want, standing) then orders[i] = want end
    end
  end
  local sent, chosen = { answer = answer, orders = orders }, fine and {} or tk.pending
  tk.sending, tk.note, tk.pending, tk.all = sent, "Sending", {}, nil
  local head = ";" .. ask.session .. ";" .. ask.nr .. ";"
  enqueue("ta", { VERSION .. ";tf" .. head .. R.OrderText(orders), VERSION .. ";ta" .. head .. R.AnswerText(answer) }, function(why)
    if tk.sending ~= sent or tk.ask ~= ask then return end
    tk.sending = nil
    if why then
      tk.note, tk.pending = "Not sent: " .. why, chosen
      return R.Paint()
    end
    R.Give(ask, who, answer, orders)
    tk.note, tk.open = nil, false
    changed(false)
  end)
  R.PaintOrder()
end

function Ord.closeOrder()
  tk.open, tk.pending, tk.all = false, {}, nil
  R.PaintOrder()
end

-- /sp tanks: the question again, to send another order
function R.ToggleAsk()
  if tk.open then return Ord.closeOrder() end
  if not (tk.ask and tk.me) then return print("SlowPatrol: nobody asked you for the tank order") end
  Ord.openOrder(tk.ask.mine and "lead" or "tank")
end

-- "All" on the bar, "Tank order" on the page and in the list of windows
function R.OpenOrder()
  Ord.relead()
  if tk.ask and tk.me and not tk.ask.mine and (myRank() == 0 or Ord.notLead()) then return Ord.openOrder("tank") end
  if mine() then return Ord.openOrder("lead") end
  if tk.ask and tk.me then return Ord.openOrder("tank") end
  print("SlowPatrol: import the website's groups first")
end

function R.OrderShown() return tk.open and orderWin and orderWin:IsShown() and true or false end
function R.Asked() return tk.ask and tk.me and true or false end  -- you are a tank with a question you can answer
function R.InTheBar() return R.InBar and true or false end  -- your own assignment shows in the Boss bar

function Ord.orderFrame()
  local f = U.Window("SlowPatrolTanks", SlowPatrolDB.raid, "tankPos", "DIALOG", "TOP", 0, -60)
  f.title = U.Text(f, T.title, T.head, false, true)
  f.title:SetPoint("TOPLEFT", T.pad, -11)
  f.title:SetText("Tank order")
  f.sub = U.Text(f, T.body, T.grey)
  f.sub:SetPoint("TOPLEFT", T.pad + U.Width("Tank order", T.title, true) + 12, -13)
  f.shut = live(Ord.closeOrder)
  f.close = U.Close(f, f.shut)
  f:Hide()  -- so that the Show that follows is seen
  U.Escape(f)
  f.rules = {}
  for i = 1, 5 do f.rules[i] = U.Line(f, T.rule) end
  f.answers = {}
  f.asked = U.Text(f, T.small, T.grey)
  f.ground = U.Solid(f, T.current, "BACKGROUND")  -- under a request, with its amber edge
  f.edge = U.Solid(f, T.amber)
  f.req = { text(f), text(f), text(f) }
  f.take = button(f, "Take it", live(function() orderWin.view.take() end))
  f.keep = button(f, "Keep yours", live(function() orderWin.view.keep() end))
  able(f.take, nil, true)
  f.allName = text(f)
  f.allName:SetText("All bosses")
  f.all = {}
  f.help = U.Text(f, T.small, T.grey, true)
  f.help:SetText("Click a place and choose who takes it: the two tanks trade places.")
  f.scroll = U.Scroll(f)
  f.list = CreateFrame("Frame", nil, f.scroll)
  f.list:SetSize(20, 20)
  f.scroll:SetScrollChild(f.list)
  f.rows = {}
  f.strip = text(f, true)
  f.askAll = button(f, "Ask all bosses", live(function() R.AskAll() end))
  f.site = button(f, "Website's order, all bosses", live(function() Ord.setAll(nil) end))
  f.copy = button(f, "Copy for the website", live(function() Ord.copy() end))
  f.fine = button(f, "Fine as it is", live(function() submit(true) end))
  f.back = button(f, "Back to how it was", live(function() tk.pending, tk.all, tk.note = {}, nil, nil R.PaintOrder() end))
  f.send = button(f, "Send my order", live(function() submit() end))
  f.foot = U.Text(f, T.small, T.grey, true)
  return f
end

function Ord.askedAgo()
  local f = orderWin
  if not (f and f:IsShown() and f.view.at) then return end
  f.asked:SetText("asked " .. math.max(0, math.floor(now() - f.view.at)) .. "s ago")
  if f.ticks then return end
  f.ticks = true
  C_Timer.After(1, function()
    f.ticks = nil
    Ord.askedAgo()
  end)
end

function Ord.paint(view)
  local f = orderWin
  f.view = view
  f.sub:SetText(view.sub)
  local lead = tk.mode == "lead"
  local most, name = view.all and #view.all.who or 0, U.Width("All bosses", T.body)
  local state = U.Width("like all bosses", T.small)
  for _, w in ipairs(view.all and view.all.who or {}) do state = math.max(state, U.Width(w.name .. " asks", T.small)) end
  for _, r in ipairs(view.rows) do
    most, name = math.max(most, r.places.one and 1 or #r.places.who), math.max(name, U.Width(r.name, T.body))
    state = math.max(state, U.Width(r.state, T.small))
  end
  local col = T.pad + math.min(name, 220) + 16
  local width = math.min(104, math.floor((Ord.W - col - state - 24) / math.max(most, 2)) - 4)
  local shown = lead and { f.askAll, f.site, f.copy } or { f.fine, f.back, f.send }
  local row = 2 * T.pad + T.gap
  for _, b in ipairs(shown) do row = row + b.need + T.gap end
  -- it only grows while it is open: nothing moves under the mouse
  f.wide = math.max(f.wide or 0, col + most * (width + 4) + state + 24, row, view.answers and Ord.LEAST or 0,
    T.pad + U.Width("Tank order", T.title, true) + 12 + U.Width(view.sub, T.body) + T.low + 20)
  local W = f.wide
  local function put(pool, parent, o, x, y)
    o.x, o.y, o.width = x, y, width
    local swap = o.swap
    o.swap = live(swap)
    Ord.places(pool, parent, o)
  end
  local function at(x, y_, x_) x:ClearAllPoints() x:SetPoint("TOPLEFT", x_ or T.pad, -y_) end
  local rules = 0
  local function rule(y_)
    rules = rules + 1
    local l = f.rules[rules]
    l:ClearAllPoints()
    l:SetPoint("TOPLEFT", T.pad, -y_)
    l:SetPoint("TOPRIGHT", -T.pad, -y_)
    l:Show()
  end
  local y = 38
  local answers = view.answers or {}
  for i, words in ipairs(answers) do
    f.answers[i] = f.answers[i] or text(f)
    at(f.answers[i], y + 4 + math.floor((i - 1) / 2) * 20, (i - 1) % 2 == 0 and T.pad or W / 2)
    f.answers[i]:SetText(words)
    f.answers[i]:Show()
  end
  for i = #answers + 1, #f.answers do f.answers[i]:Hide() end
  if view.answers then
    y = y + math.ceil((#answers + 1) / 2) * 20 + 8  -- the last line has room for when it was asked
    f.asked:ClearAllPoints()
    f.asked:SetPoint("TOPRIGHT", f, "TOPRIGHT", -T.pad, -(y - 22))
    f.asked:Show()
    rule(y)
  else
    f.asked:Hide()
  end
  local q = view.request
  for _, x in ipairs({ f.take, f.keep }) do if q then x:Show() else x:Hide() end end
  if view.answers then  -- always as high, so that nothing moves when a request comes in
    if q then
      f.take:SetText(q.take)
      f.take:SetWidth(f.take.need)
      f.keep:ClearAllPoints()
      f.keep:SetPoint("TOPRIGHT", -T.pad, -(y + 25))
      f.take:ClearAllPoints()
      f.take:SetPoint("TOPRIGHT", -T.pad - f.keep.need - T.gap, -(y + 25))
    end
    local lines = q and { q.title, q.wants, q.now } or { "", color(GREY, "No change requested."), "" }
    local room = W - 2 * T.pad - (q and f.take.need + f.keep.need + 2 * T.gap or 0)
    for k, line_ in ipairs(f.req) do
      at(line_, y + 10 + (k - 1) * 20)
      line_:SetWidth(room)
      line_:SetText(lines[k])
      line_:Show()
    end
    for _, x in ipairs({ f.ground, f.edge }) do
      at(x, y + 1, 1)
      if q then x:Show() else x:Hide() end
    end
    f.ground:SetSize(W - 2, 72)
    f.edge:SetSize(3, 72)
    y = y + 74
    rule(y)
  else
    for _, x in ipairs({ f.req[1], f.req[2], f.req[3], f.ground, f.edge }) do x:Hide() end
  end
  if most > 1 then
    f.allName:Show()
    at(f.allName, y + 12)
    put(f.all, f, view.all, col, -(y + 8))
    at(f.help, y + 40)
    f.help:SetWidth(W - 2 * T.pad)
    f.help:Show()
    y = y + 40 + high(f.help) + 8
    rule(y)
  else
    f.allName:Hide()
    f.help:Hide()
    for _, b in ipairs(f.all) do b:Hide() end
  end
  local top = 0
  for i, row_ in ipairs(view.rows) do
    local r = f.rows[i]
    if not r then
      r = { name = text(f.list), state = U.Text(f.list, T.small, T.grey), under = U.Text(f.list, T.small, T.why, true), places = {},
        on = U.Solid(f.list, T.current, "BACKGROUND"), rule = U.Line(f.list, T.rule), edge = U.Solid(f.list, T.amber) }
      f.rows[i] = r
    end
    r.name:SetPoint("TOPLEFT", T.pad, -top - 8)
    r.name:SetText(fit(row_.name, col - T.pad - 8, T.body))
    put(r.places, f.list, row_.places, col, -top - 2)
    r.state:SetPoint("TOPRIGHT", f.list, "TOPRIGHT", -8, -top - 9)
    r.state:SetText(row_.state)
    local high_ = Ord.ROW
    if row_.under then
      r.under:SetPoint("TOPLEFT", col, -top - Ord.ROW)
      r.under:SetWidth(W - 24 - col - 8)
      r.under:SetText(row_.under)
      r.under:Show()
      high_ = high_ + high(r.under) + 4
    else
      r.under:Hide()
    end
    r.on:ClearAllPoints()
    r.on:SetPoint("TOPLEFT", 4, -top)
    r.on:SetSize(W - 32, high_)
    r.edge:ClearAllPoints()
    r.edge:SetPoint("TOPLEFT", 1, -top)
    r.edge:SetSize(3, high_)
    r.rule:SetPoint("TOPLEFT", T.pad, -top - high_)
    r.rule:SetPoint("TOPRIGHT", -8, -top - high_)
    for _, x in ipairs({ r.name, r.state, r.rule }) do x:Show() end
    if row_.on then r.on:Show() else r.on:Hide() end
    if row_.state:find(" asks") then r.edge:Show() else r.edge:Hide() end
    top = top + high_
  end
  for i = #view.rows + 1, #f.rows do
    local r = f.rows[i]
    for _, x in ipairs({ r.name, r.state, r.under, r.rule, r.on, r.edge }) do x:Hide() end
    for _, b in ipairs(r.places) do b:Hide() end
  end
  local tall = math.min(top, Ord.H - 220)  -- a longer list scrolls
  at(f.scroll, y, 0)
  f.scroll:SetSize(W - 24, math.max(1, tall))
  f.list:SetSize(W - 24, math.max(1, top))
  y = y + tall
  if (view.summary or "") ~= "" then
    at(f.strip, y + 8)
    f.strip:SetWidth(W - 2 * T.pad)
    f.strip:SetText(view.summary)
    f.strip:Show()
    y = y + 8 + high(f.strip)
  else
    f.strip:Hide()
  end
  for i = rules + 1, #f.rules do f.rules[i]:Hide() end
  y = y + 8
  for _, b in ipairs({ f.askAll, f.site, f.copy }) do if lead then b:Show() else b:Hide() end end
  for _, b in ipairs({ f.fine, f.back, f.send }) do if lead then b:Hide() else b:Show() end end
  if lead then
    U.Row({ f.askAll, f.site }, "TOPLEFT", T.pad, -y)
    U.Row({ f.copy }, "TOPRIGHT", -T.pad, -y)
    local s = yours()
    able(f.askAll, reason("ask", s))
    able(f.copy, Ord.noOrders())
  else
    at(f.fine, y)
    U.Row({ f.send, f.back }, "TOPRIGHT", -T.pad, -y)
    local nothing = not (next(tk.pending) or tk.all) and "Nothing changed" or nil
    able(f.back, nothing)
    able(f.send, not next(tk.pending) and "Nothing changed" or nil, true)
    able(f.fine, nil, not next(tk.pending))
  end
  y = y + T.high + 8
  if view.foot ~= "" then
    at(f.foot, y)
    f.foot:SetWidth(W - 2 * T.pad)
    f.foot:SetText(view.foot)
    f.foot:Show()
    y = y + high(f.foot) + 8
  else
    f.foot:SetText("")
    f.foot:Hide()
  end
  f.tall = math.max(f.tall or 0, y)
  f:SetSize(W, f.tall)
  f:Show()
  Ord.askedAgo()
end

-- the tour ends: its window goes with it
function R.Untale()
  if orderPretend and orderWin then orderWin:Hide() end
  orderPretend = false
end

function R.PaintOrder()
  if orderPretend and not inside then
    if tale then return inTale(R.PaintOrder) end
    orderPretend, tk.open = false, false
  end
  local view
  if tk.open then
    if tk.mode == "tank" then view = Ord.tank() elseif not Ord.notLead() then view = Ord.lead() end
  end
  if not view then
    if orderWin then orderWin:Hide() end
    return
  end
  orderWin = orderWin or Ord.orderFrame()
  Ord.paint(view)
end

-- ---- the Boss bar, one panel with a set height: title, buttons, a line, the tanks, your own assignment, the notes

-- where the bar's parts start in three columns; least: two lines of notes (paintBar raises it to all your own lines and four of them). LEASTW: two columns. Three become two under DOWN, two three from DOWN + BACK
local BAR = { W = 380, LINE = 104, TANKS = 136, OWN = 214, NOTES = 285, EDGE = 9, LEAST = 328, LEASTW = 260, DOWN = 356, BACK = 24 }

-- the same in cols columns, with `lines` lines of tank buttons: two columns have a line more for the boss's name and one for the buttons
function Ord.layout(cols, lines)
  local two = cols == 2 and 54 or 0
  local more = cols == 2 and 32 * (lines - 1) or 0
  return { cols = cols, TOP = cols == 2 and 62 or 40, LINE = BAR.LINE + two, TANKS = BAR.TANKS + two, OWN = BAR.OWN + two + more,
    NOTES = BAR.NOTES + two + more, LEAST = BAR.LEAST + two + more }
end

-- the height you chose by dragging the corner or in Options; else the design's for your screen. Never under what the bar shows now
function R.Height(new)
  local store = SlowPatrolDB.raid
  if new then
    store.barHeight = math.floor(new + 0.5)
    if type(store.posSize) == "table" then store.posSize.h = math.max(BAR.LEAST, store.barHeight) end
    R.Paint()
  end
  local least = Ord.least or BAR.LEAST
  local _, screen = U.Screen()
  return math.max(least, math.min(store.barHeight or Ord.firstHigh(), math.max(least, screen)))
end

function Ord.firstHigh() return (UIParent.GetHeight and UIParent:GetHeight() or 1440) >= 1300 and 419 or BAR.LEAST end

-- the plan of the fight and what to call out per role, your own first. The website's warnings stay off the bar: it is on stream
function Ord.barNotes(s)
  local v = s and s.variant
  if not v or db.notesOff then return {} end
  local yours_, first, plan, rest = rolesOf(s.raid) or {}, {}, {}, {}
  for _, x in ipairs(v.rows) do
    if not x.label and x.line:sub(1, 3) ~= ">> " then plan[#plan + 1] = x.line end
  end
  for _, w in ipairs(v.warn) do
    local who, words = w:match("^For (%l+): (.+)$")
    if who then
      local list = yours_[who] and first or rest
      list[#list + 1] = color(T.label, "For " .. who) .. "  " .. words
    end
  end
  for _, list in ipairs({ plan, rest }) do
    for _, line in ipairs(list) do first[#first + 1] = line end
  end
  if #first == 0 then first[1] = color(GREY, "No notes for this boss in the pasted text") end
  return first
end

-- your assignment on the boss the bar is on, from your own copy of the groups: group and up to three lines; what does not fit comes back too
-- all: what it could say with everybody here, `last` the assignment of the boss before; its third result goes there for the next one
function Ord.barMine(s, wide, all, last)
  local name = me()
  if not (s and s.boss and name) then return end
  local here = {}
  for _, m in ipairs(all and {} or (read())) do here[m.name] = true end
  local got = R.Mine(R.Share(s.raid, s.boss.name, s.variant, s.want, not all and presentAlts(s) or nil), name, here)
  if got == nil then return end
  if not got then return { color(GREY, "You are not in the groups") }, {} end
  local lines = { color(T.label, "You") .. "  " .. (got.group and "Group " .. got.group or "") .. (got.as and color(GREY, "  as " .. got.as) or "") }
  local buffs = db.buffsFolded and {} or Ord.buffsOf(got, s.raid.buffs, Ord.backFrom(all and last or not all and own, got), all)
  for _, l in ipairs(got.lines) do
    if not (#buffs > 0 and l.label == "Buff") then lines[#lines + 1] = color(T.label, l.label) .. (l.text ~= "" and "  " .. l.text or "") end
  end
  if #got.lines == 0 then lines[2] = color(GREY, "nothing special on this boss") end
  for _, l in ipairs(buffs) do lines[#lines + 1] = R.BuffWords(l) end
  local shown_, over = {}, {}
  for i, l in ipairs(lines) do
    local long = U.Width(l, T.body) > wide
    if i <= 4 then shown_[i] = long and fit((l:gsub("|cff%x%x%x%x%x%x", ""):gsub("|r", "")), wide, T.body) or l end
    if (i > 4 or long) and not (l == "" and #over == 0) then over[#over + 1] = l end
  end
  return shown_, over, got
end

-- the notes in a window of their own, as long as the bar is open; its cross puts them back on the bar
local notesFrame
function Ord.paintNotes(boss, words)
  if not boss then
    if notesFrame then notesFrame:Hide() end
    return
  end
  if not notesFrame then
    notesFrame = U.Window("SlowPatrolNotes", SlowPatrolDB.raid, "notesPos", "HIGH", "TOP", 0, -320)
    notesFrame.title = U.Text(notesFrame, T.title, T.head, false, true)
    notesFrame.title:SetPoint("TOPLEFT", T.pad, -11)
    notesFrame.says = text(notesFrame, true, T.text)
    notesFrame.says:SetPoint("TOPLEFT", T.pad, -38)
    notesFrame.says:SetSpacing(3)
    notesFrame.cross = U.Close(notesFrame, function()
      db.notesOut = nil
      R.Paint()
    end)
  end
  notesFrame.title:SetText(boss)
  notesFrame.says:SetText(words)
  local wide = math.max(T.tanks, U.Width(boss, T.title, true) + 2 * T.pad + T.low + 8)
  notesFrame.says:SetWidth(wide - 2 * T.pad)
  notesFrame:SetSize(wide, 38 + high(notesFrame.says) + T.pad)
  notesFrame:Show()
end

local NOTES_AT = { { "In the bar", "bar" }, { "Own window", "own" }, { "Off", "off" } }

function Ord.chooseNotes(self)
  U.Choose(self, NOTES_AT, told(function(where)
    db.notesOff, db.notesOut = where == "off" or nil, where == "own" or nil
    paintOwn()
    R.Paint()
  end), NOTES_AT[db.notesOff and 3 or db.notesOut and 2 or 1][1], "Notes")
end

R.ChooseNotes = Ord.chooseNotes  -- the Windows list's line

-- the shared grip in the lower right corner. The bar keeps its number of columns with its size, and barHeight stays the height
function Ord.grip(f)
  U.Grip(f, { first = { BAR.W, Ord.firstHigh() }, least = { BAR.LEASTW, BAR.LEAST },
    need = function() return f.need2 or BAR.LEASTW end,
    apply = function() if f.built then R.Paint() end end,
    follow = function(wide, high)  -- the size under the cursor, which the bar may not be able to take
      if not f.want then f.was = f.cols end
      f.want = { wide, high }
      R.Paint()
    end,
    changed = function() return f.want ~= nil and f.cols ~= f.was end,
    note = function(size, was, wide, tall)  -- only what was dragged is kept: a width never touched still follows the words
      local store = SlowPatrolDB.raid
      size.cols = f.cols
      size.free = not (wide or was and not was.free) or nil
      if tall then store.barHeight = f.want and math.max(BAR.LEAST, math.floor(f.want[2] + .5)) or size.h end
      if store.barHeight then size.h = math.max(BAR.LEAST, store.barHeight) end
    end,
    sized = function() return SlowPatrolDB.raid.barHeight ~= nil end,
    clear = function() SlowPatrolDB.raid.barHeight = nil end })
end

local function buildBar()
  bar = floating("SlowPatrolRaidBar", "pos", "TOPLEFT", 10, UIParent.GetHeight and UIParent:GetHeight() >= 1300 and -574 or -548)
  bar.prev = button(bar, "<", told(function() turn(-1) end), { small = true })
  bar.prev:SetPoint("TOPLEFT", 10, -8)
  bar.title = U.Text(bar, T.title, T.head, false, true)
  bar.title:SetPoint("TOPLEFT", 10 + bar.prev.need + 8, -11)
  bar.next = button(bar, ">", told(function() turn(1) end), { small = true })
  U.Close(bar, R.ToggleBar)
  bar.next:SetPoint("TOPRIGHT", -8 - T.low - 8, -8)
  bar.row, bar.six, bar.wide, bar.cols = {}, {}, BAR.W, 3
  bar.count = U.Text(bar, T.title, T.head, false, true)  -- "9 of 13" on its own when the boss's name has a line
  for i, b in ipairs({ { "boss", "Post", postAll }, { "groups", "Set up groups", setUpNow },
      { "invite", "Invite missing", invite }, { "ask", "Ask tanks", function() askTanks(true) end }, { "ready", "Ready check", Ord.readyCheck }, { "stop", "Cancel pull" .. DOT .. "60", Ord.pullButton } }) do
    bar[b[1]] = button(bar, b[2], told(b[3]), { icon = i < 5 and b[1] or nil })
    local line = i <= 3 and 1 or 2
    bar.row[line] = bar.row[line] or {}
    table.insert(bar.row[line], bar[b[1]])
    bar.six[i] = bar[b[1]]
    bar[b[1]].long, bar[b[1]].tip = b[2], b[2]
  end
  for key, word in pairs({ boss = "Post", groups = "Groups", invite = "Invite", ask = "Ask tanks", ready = "Ready check", stop = "Cancel" }) do bar[key].word = word end
  bar.stop.tip = "Cancel pull"
  bar.line = U.Text(bar, T.small, T.text, true)
  if bar.line.SetMaxLines then bar.line:SetMaxLines(2) end
  bar.windows = U.Drop(button(bar, "Windows", function(self) U.Try(ns.Hub, "Windows", self) end))
  bar.rules = { U.Line(bar, T.rule), U.Line(bar, T.rule), U.Line(bar, T.rule) }
  bar.tanks = U.Text(bar, T.body, T.label)
  bar.tanks:SetText("Tanks")
  bar.places = {}
  bar.all = button(bar, "Review" .. DOT .. "99", told(function() R.OpenOrder() end))  -- as wide as it ever gets
  bar.all:SetText("All")
  bar.state = U.Text(bar, T.small, T.why, true)
  if bar.state.SetMaxLines then bar.state:SetMaxLines(2) end
  bar.mine = {}
  for i = 1, 4 do
    bar.mine[i] = text(bar)
  end
  bar.scroll = U.Scroll(bar)
  bar.list = CreateFrame("Frame", nil, bar.scroll)
  bar.list:SetSize(1, 20)
  bar.scroll:SetScrollChild(bar.list)
  bar.says = text(bar.list, true, T.text)
  bar.says:SetPoint("TOPLEFT")
  bar.says:SetSpacing(3)
  Ord.grip(bar)
  bar.built = true
end

function Ord.few(word, hex, list, counts)
  if #list == 0 then return "" end
  return "  " .. color(hex, word) .. " " .. ((counts or #list > 3) and tostring(#list) or joined(list))
end

function Ord.barLine(s, counts)
  if barText then return barText end
  local check = Ord.checking() and Ord.readyLine()
  if check then return check end
  if not data then return "Import the website's groups" .. (counts and "" or " in the window") .. ": Groups, Copy for the addon" end
  if not s then return "Which raid is yours? Choose it " .. (hub and "on the Bosses page" or "in the Raid night view") end
  if s.hidden > 0 then return SOME end
  local text = ("%d of %d here"):format(#s.here.here - #s.here.offline, #s.raid.players)
  if inFight() then return text .. "  " .. color(GREY, "in a fight: buttons work again when it ends") end
  if #s.here.missing + #s.here.offline > 0 then return text .. Ord.few("missing", AMBER, s.here.missing, counts) .. Ord.few("offline", GREY, s.here.offline, counts) end
  if not s.known then return text end
  if #s.moves == 0 then return text .. "  everybody in the right group" end
  if s.variant and next(s.variant.groups) then return text .. "  " .. color(AMBER, ("this boss has its own groups: %d move%s"):format(#s.moves, #s.moves == 1 and "" or "s")) end
  return text .. "  " .. color(AMBER, #s.moves .. " in the wrong group")
end

local function groupsLabel(s) return "Set up groups" .. (s and #s.moves > 0 and DOT .. #s.moves or "") end

-- Groups not set up: a warning of its own just above the middle of the screen, for the raid leader, for who started
-- the ready check or the pull timer, and for an assistant with the Boss bar open. It is about the boss the bar is on. Not now: quiet until the next check or timer
Ord.READY, Ord.LONGEST = 40, 60  -- how long it stays after a ready check; a longer countdown is a break
function Ord.alarm(kind, from, secs)
  if inside or trial or inFight() then return end
  local s = data and yours()
  if not s or not moving and (reason("groups", s) or #s.moves == 0) or not (s.rank == 2 or from or db.shown) then return end
  Ord.alert = { kind = kind, ends = GetTime() + secs }
  Ord.paintAlert()
  local shown = Ord.alert
  if shown then
    C_Timer.After(1.2, function()  -- after the countdown's own sound, which would drown it
      if Ord.alert ~= shown or shown.began or shown.done or SlowPatrolDB.sound == false then return end
      pcall(PlaySound, type(SOUNDKIT) == "table" and SOUNDKIT.RAID_WARNING or 8959, "Master")
    end)
  end
  return true
end

-- whoever or whatever addon started it. A boss mod's /pull 0 takes its own bar and the game's countdown away; the game's own cancel only
-- follows when that countdown is not heard to stop (a second cancel showed twice)
function Ord.stopPull()
  local bossMod = type(SlashCmdList) == "table" and (SlashCmdList.BIGWIGSPULL or SlashCmdList.DEADLYBOSSMODSPULL)
  local ends = Ord.pullEnds
  Ord.pullEnds, Ord.stopped = nil, GetTime()
  Ord.paintStop()
  local function stop()
    if has(C_PartyInfo, "DoCountdown") and pcall(C_PartyInfo.DoCountdown, 0) then return end
    Ord.pullEnds = ends
    Ord.paintStop()
    tell("Stop the pull timer by hand")
  end
  local unheard = {}
  Ord.unheard = unheard  -- before the call: the countdown may stop inside it
  if not (bossMod and pcall(bossMod, "0")) then return stop() end
  C_Timer.After(0.5, function()
    if Ord.unheard == unheard and ends and ends > GetTime() then stop() end  -- not for a pull that has gone off
  end)
end

-- the bar's button: starts a pull timer, and while one runs, whoever started it, it is amber and cancels it
Ord.PULL = 10  -- seconds; DBM's own /pull is 10 too
function Ord.pullButton()
  if tour("Pull would start a pull timer of " .. Ord.PULL .. " seconds") then return end
  if Ord.pullEnds and Ord.pullEnds > GetTime() then
    if GetTime() - Ord.pullFrom >= 1 then Ord.stopPull() end  -- a double click does not take its own timer back
    return
  end
  if Ord.stopped and GetTime() - Ord.stopped < 1 then return end  -- nor does a double click on Cancel start a new one
  local ok, sent = pcall(C_PartyInfo.DoCountdown, Ord.PULL)
  if not ok or sent == false then tell("The game did not start the pull timer") end
end

function Ord.paintStop()
  if not bar then return end
  local left = not inside and Ord.pullEnds and Ord.pullEnds - GetTime() or 0
  if left <= 0 or inFight() then left = 0 end
  local _, _, rank = read()
  bar.stop.looks = left > 0 and T.alarm or T.button
  local count = left > 0 and math.ceil(left - 0.05) or nil
  bar.stop.long = count and "Cancel pull" .. DOT .. count or "Pull " .. Ord.PULL .. "s"
  bar.stop.word, bar.stop.number, bar.stop.tip = count and "Cancel" or "Pull " .. Ord.PULL .. "s", count, count and "Cancel pull" or "Pull " .. Ord.PULL .. "s"
  Ord.say(bar.stop)  -- as wide as its column: nothing moves under the mouse
  able(bar.stop, not inside and (not IsInGroup() and "You are not in a group" or IsInRaid() and rank == 0 and "Needs raid leader or assistant"
    or inFight() and "In a fight" or not has(C_PartyInfo, "DoCountdown") and "Not available in this game version") or nil, left > 0)
  if left <= 0 or bar.stop.ticks then return end
  bar.stop.ticks = true
  C_Timer.After(0.5, function()
    bar.stop.ticks = nil
    Ord.paintStop()
  end)
end

function Ord.setAlert()
  local a = Ord.alert
  if not a or moving then return end
  if a.kind == "pull" then
    a.kind, a.ends = "ready", GetTime() + Ord.READY
    Ord.stopPull()
  end
  a.began = true
  setUpNow()
end

function Ord.buildAlert()
  local w = CreateFrame("Frame", "SlowPatrolGroupsAlert", UIParent)
  Ord.alertWin = w
  w:SetFrameStrata("FULLSCREEN_DIALOG")
  w:SetPoint("CENTER", 0, 170)
  w:EnableMouse(true)
  U.Box(w)(T.window, 0, T.amber)
  w.title = U.Text(w, 28, T.amber, false, true)
  w.title:SetPoint("TOP", 0, -18)
  w.line = U.Text(w, 16, T.white)
  w.line:SetPoint("TOP", 0, -56)
  w.go = button(w, "Cancel pull and set up groups", Ord.setAlert, { looks = T.alarm, high = 36 })
  w.no = button(w, "Not now", function() Ord.alert = nil Ord.paintAlert() end, { high = 36 })
  U.On(w, "OnHide", function() if not w:IsShown() then Ord.alert = nil end end)
end

function Ord.paintAlert()
  local a, w = Ord.alert, Ord.alertWin
  local s = a and yours()
  local left = a and a.ends - GetTime() or 0
  if a and not a.done and not moving and s and #s.moves == 0 and a.began then a.done, a.ends, left = true, GetTime() + 3, 3 end
  if not a or not s or inFight() or not IsInRaid() or left <= 0 and not moving or #s.moves == 0 and not a.began then
    Ord.alert = nil
    if w then w:Hide() end
    return
  end
  if not w then
    Ord.buildAlert()
    w = Ord.alertWin
  end
  local n, boss = #s.moves, s.boss and s.boss.name or data.title
  w.title:SetText(a.done and "Groups are set" or moving and "Setting up groups" or "Groups are not set up")
  U.Ink(w.title, a.done and T.green or T.amber)
  w.line:SetText(a.done and boss .. ": everybody is in the right group" or moving and n .. " to go"
    or a.began and barText or ("%s: %d player%s in the wrong group"):format(boss, n, n == 1 and "" or "s") .. (a.kind == "pull" and (", pull in %ds"):format(math.ceil(left - 0.05)) or ""))
  w.go:SetText(a.kind == "pull" and "Cancel pull and set up groups" or "Set up groups")
  w.no:SetText(a.kind == "pull" and "Pull anyway" or "Not now")
  local busy = moving or a.done
  local row = { w.go, w.no }
  for _, b in ipairs(row) do
    if busy then b:Hide() else b:Show() end
  end
  local wide = math.max(w.wide or 0, 460, U.Width(w.line:GetText(), 16) + 48, w.go.need + w.no.need + 60)
  w.wide = wide
  w:SetSize(wide, 146)
  U.Row(row, "BOTTOMLEFT", 24, 18, wide - 48)
  w:Show()
  if not w.ticks then
    w.ticks = true
    C_Timer.After(0.5, function()
      w.ticks = nil
      if Ord.alert then Ord.paintAlert() end
    end)
  end
end

function Ord.barTanks(s, boss)
  local words, open_ = "", 0
  if boss then
    local places, class = Ord.placesOf(s, boss), Ord.classes(s)
    words, open_ = Ord.barState(s, boss, places)
    local n = boss.one and 2 or math.max(#places, 2)  -- one tank: one button, as wide as one of two
    local per = bar.cols == 2 and 2 or nil
    Ord.places(bar.places, bar, { who = Ord.who(places, Ord.tanks(s), class), on = boss.name, x = 10, y = -bar.lay.TANKS - 39, gap = T.gap,
      per = per, width = per and Ord.column() or (bar.wide - 20 - T.gap * (n - 1)) / n,
      why = #boss.variants < 2 and "This boss has one tank" or nil,
      one = boss.one, swap = told(function(i, j) Ord.put(s, boss, places, i, j) end) })
  else
    for _, b in ipairs(bar.places) do b:Hide() end
  end
  local side = Ord.column()  -- Windows and All: one column wide, at the right
  bar.state:SetWidth(bar.wide - 20 - side - T.gap - (bar.cols == 3 and U.Width("Tanks", T.body) + 8 or 0))
  bar.state:SetText((words:gsub("^Order:", "order:")))
  bar.all.looks = open_ > 0 and T.alarm or T.button
  bar.all:SetText(open_ > 0 and "Review" .. DOT .. open_ or "All")
  bar.all:SetWidth(side)
  bar.windows:SetWidth(side)
  able(bar.all, Ord.busy() and (open_ > 0 and "In a fight: review after it" or "In a fight") or not s and "Import the website's groups first" or nil, open_ > 0)
end

-- the game's own ready check; the addon's reactions to one stay as they are and follow this button too
function Ord.readyCheck()
  if tour("Ready check would ask everybody if they are ready") then return end
  if not (type(DoReadyCheck) == "function" and pcall(DoReadyCheck)) then tell("The game did not start the ready check") end
end

function Ord.checking() return Ord.check and Ord.check > GetTime() end

function Ord.readyLine()
  if type(GetReadyCheckStatus) ~= "function" then return end
  local ready, all, waiting = 0, 0, {}
  for _, m in ipairs((read())) do
    all = all + 1
    local ok, status = pcall(GetReadyCheckStatus, "raid" .. m.index)
    if ok and main.plain(status) == "ready" then ready = ready + 1 else waiting[#waiting + 1] = m.name:match("^%S+") end
  end
  return "Ready check" .. DOT .. ready .. " of " .. all .. " ready"
    .. (#waiting > 0 and DOT .. "waiting for " .. (#waiting > 3 and #waiting or table.concat(waiting, ", ")) or "")
end

-- READY_CHECK_CONFIRM and _FINISHED
function R.ReadyState(finished)
  if finished then Ord.check = nil end
  R.Paint()
end

-- the words of a bar button with its number, the words cut when the column is too narrow; the number stays
function Ord.say(b)
  local number = b.number and DOT .. b.number or ""
  local room = (b.given or BAR.W) - 10 - (b.picture and T.icon + 4 or 0)
  b:SetText(U.Width(b.word .. number, T.body) <= room and b.word .. number or U.Fit(b.word, room - U.Width(number, T.body)) .. number)
  if b.given then b:SetWidth(b.given) end
end

-- the width of one column: a third of the bar, or a half
function Ord.column() return (bar.wide - 20 - (bar.cols - 1) * T.gap) / bar.cols end

-- what a button needs for its short words with a two-digit number, 5 beside them
local function short(b)
  local need = U.Width(b.word, T.body)
  -- the words that carry a number, whatever the button says now
  local counted = b == bar.groups and "Groups" or b == bar.invite and "Invite" or b == bar.stop and "Cancel"
  if counted then need = math.max(need, U.Width(counted .. DOT .. "88", T.body)) end
  return need + 10 + (b.picture and T.icon + 4 or 0)
end

-- how wide the bar is and in how many columns. titles, names: the top line and the boss's name, of every boss of the evening.
-- First: 380, wider when the short words or the longest title need it, and then it stays that wide, so that no button moves away
-- under the mouse. Long words that would want more than two lines of them are cut
function Ord.width(titles, names)
  local old, most = BAR.W, 0
  for _, line in ipairs(bar.row) do
    local need = T.gap * (#line - 1)
    for _, b in ipairs(line) do
      need = need + math.max(b.first, U.Width(b.long, T.body) + 2 * T.room + (b.picture and T.icon + 4 or 0))
      most = math.max(most, short(b))
    end
    old = math.max(old, need + 20)
  end
  local ends = bar.prev.need + bar.next.need + T.low + 40
  local title, name = 0, 0
  for _, words in ipairs(titles) do title = math.max(title, U.Width(words, T.title, true)) end
  for _, words in ipairs(names) do name = math.max(name, U.Width(words, T.title, true)) end
  local three = math.min(old, 3 * most + 2 * T.gap + 20)
  local need3 = math.max(three, title + ends)
  bar.need2 = math.max(BAR.LEASTW, 2 * most + T.gap + 20, name + 20)
  bar.first = math.max(bar.first or BAR.W, three, title + ends)

  local saved = SlowPatrolDB.raid.posSize
  saved = type(saved) == "table" and type(saved.w) == "number" and saved or nil
  local want = bar.sizing and bar.want
  local wide, cols
  if want then  -- dragged: the columns change at the two marks, and in between stay what they are
    wide, cols = want[1], bar.cols
    local down = math.max(BAR.DOWN, need3)
    if cols == 3 and wide < down then cols = 2 elseif cols == 2 and wide >= down + BAR.BACK then cols = 3 end
  else
    wide, cols = saved and not saved.free and saved.w or bar.first, saved and saved.cols or 3
    if cols == 3 and wide < need3 then cols = 2 end
    bar.want = nil
  end
  local least = cols == 3 and need3 or bar.need2
  bar.wide, bar.cols = math.max(least, math.min(wide, (U.Screen()))), cols
  bar.sizer.o.first[1], bar.sizer.o.first[2] = bar.first, Ord.firstHigh()
end

-- every part at its place for bar.lay and bar.cols
function Ord.place()
  local at, two = bar.lay, bar.cols == 2
  local function move(part, point, ...)
    part:ClearAllPoints()
    part:SetPoint(point, ...)
  end
  move(bar.count, "TOPLEFT", 10 + bar.prev.need + 8, -11)
  if two then move(bar.title, "TOPLEFT", 10, -34) else move(bar.title, "TOPLEFT", 10 + bar.prev.need + 8, -11) end
  if two then bar.count:Show() else bar.count:Hide() end
  local wide = Ord.column()
  -- two columns read row by row: Post and Ask tanks, Groups and Invite, Ready check and Pull
  for i, nr in ipairs(two and { 1, 4, 2, 3, 5, 6 } or { 1, 2, 3, 4, 5, 6 }) do
    local b = bar.six[nr]
    move(b, "TOPLEFT", 10 + (i - 1) % bar.cols * (wide + T.gap), -at.TOP - math.floor((i - 1) / bar.cols) * (T.high + T.gap))
    b.given = wide
    Ord.say(b)
  end
  move(bar.line, "LEFT", bar, "TOPLEFT", 10, -at.LINE - T.high / 2)
  move(bar.windows, "TOPRIGHT", -10, -at.LINE)
  for i, y in ipairs({ at.TANKS, at.OWN - 7, at.NOTES - 4 }) do
    move(bar.rules[i], "TOPLEFT", 1, -y)
    bar.rules[i]:SetPoint("TOPRIGHT", -1, -y)
  end
  move(bar.tanks, "LEFT", bar, "TOPLEFT", 10, -at.TANKS - 7 - T.high / 2)
  if two then
    bar.tanks:Hide()
    move(bar.state, "LEFT", bar, "TOPLEFT", 10, -at.TANKS - 7 - T.high / 2)
  else
    bar.tanks:Show()
    move(bar.state, "LEFT", bar.tanks, "RIGHT", 8, 0)
  end
  move(bar.all, "TOPRIGHT", -10, -at.TANKS - 7)
  for i, line in ipairs(bar.mine) do move(line, "TOPLEFT", 10, -at.OWN - (i - 1) * 16) end
  move(bar.scroll, "TOPLEFT", 10, -at.NOTES)
end

local function paintBar()
  if not (bar and bar:IsShown()) then
    R.InBar = false
    paintOwn()
    return Ord.paintNotes()
  end
  local s = yours()
  local boss, i, n
  if s then boss, i, n = current(s.raid) end
  local function counted(at) return color(GREY, at .. " of " .. n) end
  local function heading(at, name) return counted(at) .. "  " .. name end
  able(bar.prev, not (boss and i > 1) and "This is the first boss" or nil)
  able(bar.next, not (boss and i < n) and "This is the last boss" or nil)
  able(bar.boss, reason("boss", s))
  bar.groups.long, bar.groups.number = groupsLabel(s), s and #s.moves > 0 and #s.moves or nil
  bar.groups.looks = s and #s.moves > 0 and T.alarm or T.button
  able(bar.groups, reason("groups", s), s and #s.moves > 0)
  local missing = s and #s.here.missing or 0
  local raid = s and missing > 0 and needsRaid(s)
  bar.invite.long = raid and "Make it a raid" or "Invite missing" .. (missing > 0 and DOT .. missing or "")
  bar.invite.word, bar.invite.tip = raid and "Make raid" or "Invite", raid and "Make it a raid" or "Invite missing"
  bar.invite.number = not raid and missing > 0 and missing or nil
  able(bar.invite, reason("invite", s), missing > 0)
  able(bar.ask, reason("ask", s, true))
  Ord.paintStop()
  able(bar.windows, not (ns.Hub and ns.Hub.Windows) and "Not loaded" or nil)
  local _, _, rank = read()
  able(bar.ready, not (inside or IsInGroup()) and "You are not in a group" or not inside and IsInRaid() and rank == 0 and "Only the raid leader or an assistant"
    or inFight() and "In a fight" or Ord.checking() and "A ready check is running"
    or not inside and type(DoReadyCheck) ~= "function" and "Not available in this game version" or nil)
  local titles, names, tanks = {}, {}, 2  -- of every boss of the evening, from the start
  for at, name in ipairs(boss and orderOf(s.raid) or {}) do
    titles[at], names[at] = heading(at, name), name
    local b = bossOf(s.raid, name)
    tanks = math.max(tanks, b.one and 1 or #Ord.placesOf(s, b))
  end
  local idle = "SlowPatrol"  -- written once: the Staging build counts it
  if not boss then titles, names = { idle }, { idle } end
  Ord.width(titles, names)
  bar.lay = Ord.layout(bar.cols, math.ceil(tanks / 2))
  bar.count:SetText(boss and counted(i) or "")
  bar.title:SetText(not boss and idle or bar.cols == 2 and boss.name or heading(i, boss.name))
  Ord.place()
  local room = bar.wide - 20 - Ord.column() - T.gap
  bar.line:SetWidth(room)
  bar.line:SetText(Ord.barLine(s))
  if (bar.line:GetStringHeight() or 0) > 30 then bar.line:SetText(Ord.barLine(s, true)) end
  Ord.barTanks(s, boss)
  local lines, over = Ord.barMine(s, bar.wide - 20)
  for k, t in ipairs(bar.mine) do
    t:SetWidth(bar.wide - 20)
    t:SetText(lines and lines[k] or "")
  end
  R.InBar = lines ~= nil
  local says, notes = Ord.barNotes(s), {}
  local out = #says > 0 and db.notesOut
  Ord.paintNotes(out and s.boss.name, out and table.concat(says, "\n"))
  for _, l in ipairs(over or {}) do notes[#notes + 1] = l end
  for _, l in ipairs(out and {} or says) do notes[#notes + 1] = l end
  local wide = bar.wide - 20 - 18  -- the scroll bar
  local words = table.concat(notes, "\n")
  local boss_ = boss and boss.name
  local fresh = words ~= bar.says:GetText() or boss_ ~= bar.of or bar.top  -- read from its first line again
  bar.of, bar.top = boss_, nil
  bar.says:SetWidth(wide)
  bar.says:SetSpacing(3)
  bar.says:SetText("A")
  local one = bar.says:GetStringHeight() or T.body
  bar.says:SetText("A\nA")
  local step = math.max(1, (bar.says:GetStringHeight() or 2 * one + 3) - one)  -- a line and the space under it
  -- never lower than all your own lines and four lines of notes (none of those when the notes are elsewhere). Worked out once, for the boss
  -- of the raid with the most lines of yours, so that the bar keeps its height from boss to boss: again only for new groups or when you
  -- change its width or what it shows. Never taller than the screen
  local key = s and table.concat({ tostring(s.raid), bar.wide, bar.cols, tostring(db.buffsFolded), me() or "" }, " ")
  if key and key ~= bar.ownKey then
    local worst, last, known = 0, nil, false
    for _, name in ipairs(orderOf(s.raid)) do
      local shown_, over_, got = Ord.barMine(look_at(s.raid, (bossOf(s.raid, name))), bar.wide - 20, true, last)
      last, known = got, known or shown_ ~= nil
      if over_ and #over_ > 0 then
        bar.says:SetText(table.concat(over_, "\n"))
        worst = math.max(worst, (bar.says:GetStringHeight() or 0) + step - one)
      end
    end
    bar.ownKey, bar.ownNeed = known and key or nil, worst
  end
  local need = (s and bar.ownNeed or 0) + ((db.notesOff or db.notesOut) and 0 or 4 * step)
  local _, room = U.Screen()
  bar.lay.LEAST = math.max(bar.lay.LEAST, math.min(math.ceil(bar.lay.NOTES + BAR.EDGE + need - (step - one)), math.floor(room)))
  Ord.least = bar.lay.LEAST
  bar.says:SetText(words)
  local tall = R.Height()
  if bar.sizing and bar.want then  -- the dragged height, never under the least; going back gives it again
    local _, screen = U.Screen()
    tall = math.max(bar.lay.LEAST, math.min(bar.want[2], math.max(bar.lay.LEAST, screen)))
  end
  local fits = math.max(1, math.floor((tall - bar.lay.NOTES - BAR.EDGE + step - one) / step))
  bar.scroll:SetSize(wide, fits * step - (step - one))  -- whole lines only
  bar.scroll.step = 2 * step
  bar.list:SetSize(wide, math.max(1, bar.says:GetStringHeight() or 0))
  if fresh then bar.scroll.bar:SetValue(0) end
  if #notes > 0 then bar.says:Show() else bar.says:Hide() end
  -- the scroll bar ends above the grip
  bar.scroll.bar:ClearAllPoints()
  bar.scroll.bar:SetPoint("TOPLEFT", bar.scroll, "TOPRIGHT", 2, 0)
  bar.scroll.bar:SetHeight(math.max(1, tall - 30 - bar.lay.NOTES))
  bar:SetSize(bar.wide, tall)
  paintOwn()
end

paintBar = told(paintBar)

function R.ToggleBar()
  if not (bar and bar:IsShown()) and Ord.notLead() then return print("SlowPatrol: the Boss bar is for raid leaders") end
  if not bar then
    buildBar()
    bar:Hide()
  end
  if bar:IsShown() then bar:Hide() else bar.top = true bar:Show() end
  db.shown = bar:IsShown() and true or false
  R.Paint()
end

local NAMES, ARROW = 30, 24  -- where the names of the bosses start; an arrow
local TOP = 4  -- above the first row on the right: a button in it is higher than its text
local divider, side

local function bossRow(i)
  if names[i] then return names[i] end
  local b = CreateFrame("Button", nil, pane)
  b.on, b.mark = U.Solid(b, T.current, "BACKGROUND"), U.Solid(b, T.accent)
  b.on:SetAllPoints()
  b.mark:SetPoint("TOPLEFT")
  b.mark:SetPoint("BOTTOMLEFT")
  b.mark:SetWidth(2)
  b.rule = U.Line(b, T.edge)
  b.rule:SetPoint("TOPLEFT", 0, 5)
  b.rule:SetPoint("TOPRIGHT", 0, 5)
  b.no, b.label = text(b), text(b)
  b.no:SetPoint("LEFT", 7, 0)
  b.label:SetPoint("LEFT", NAMES, 0)
  U.On(b, "OnClick", told(function(self)
    if not self.boss then
      buffsShown, setup = true, false
      return R.Paint()
    end
    if look then
      lookAt, buffsShown = self.boss, false
      return R.Paint()
    end
    go(self.boss)
  end))
  for k, arrow in ipairs({ { "up", -1 }, { "down", 1 } }) do
    local a = button(b, nil, told(function() shift(b.boss, arrow[2]) end), { small = true, glyph = arrow[1], plain = k == 1 and "^" or "v", looks = T.arrow })
    a:SetSize(ARROW, ARROW)
    a:SetPoint("RIGHT", k == 1 and -6 - ARROW - 4 or -6, 0)
    b[arrow[1]] = a
  end
  names[i] = b
  return b
end

-- the characters of your raid tonight, as in the groups and as they are here: also when you copy after the raid
local function tonight()
  local out, raid = {}, mine()
  for _, p in ipairs(raid and raid.players or {}) do out[p.name] = true end
  for alt, name in pairs(raid and raid.alts or {}) do
    if out[name] then out[alt] = true end
  end
  return out
end

function Ord.noOrders()
  if not data or not mine() then return "Import the website's groups first" end
  if data.type == "onyxia" then return "Not for Onyxia" end
  local _, n = R.Export(db.tanks[data.type] or {}, data.type, tonight(), function() return "" end)
  return n == 0 and "No tank order is saved for tonight's tanks" or nil
end

function Ord.copy()
  if inside then return tour("Copy for the website would give your saved tank orders") end
  local text, n = R.Export(db.tanks[data.type] or {}, data.type, tonight(), function(at) return date("%Y-%m-%d", at) end)
  main.copy(text, n .. " tank orders selected: press Ctrl+C, then on the website: Bosses, Paste from the addon")
end

-- the page's order, top to bottom: the boss, its tanks and assignments, the buttons, the strat. Only the strat scrolls; the part above does too
-- when a boss has more than fits
local STRAT_LEAST, paneHigh, down, room = 90, nil, 0, 0  -- down: how high the rows are; room: how wide
local page = { places = {} }  -- the Tanks row and the strat

local function layPage()
  local strat = page.says and page.says:GetText() or ""
  local shown_ = {}
  for _, k in ipairs({ "boss", "groups", "again", "invite", "ask", "copy", "clear", "back", "move", "bar", "pugs" }) do
    if acts[k] and acts[k]:IsShown() then shown_[#shown_ + 1] = acts[k] end
  end
  local lines, x = 1, 0
  for _, b in ipairs(shown_) do
    if x > 0 and x + b.need > room then lines, x = lines + 1, 0 end
    x = x + b.need + T.gap
  end
  local head, buttons = 28 - TOP, lines * (T.high + 4) + 8
  local most = (paneHigh or 400) - head - buttons - (strat ~= "" and STRAT_LEAST or 0)
  local high_ = math.max(T.row, math.min(down, most))
  scroll:SetHeight(high_)
  U.Wrap(shown_, 0, 0, head + high_ + 4, room)
  page.strat:ClearAllPoints()
  page.strat:SetPoint("TOPLEFT", 0, -(head + high_ + buttons))
  page.strat:SetPoint("BOTTOMRIGHT", -24, 0)
  page.says:SetWidth(room)
  page.list:SetSize(room, math.max(1, page.says:GetStringHeight() or 0))
  if strat ~= "" then page.strat:Show() else page.strat:Hide() end
end

function R.PagePlaces() return page.places end  -- the Bosses page's Tanks row

-- hub: set when the pane is the Bosses page of the main window: its buttons stand at the bottom of the whole page, with the bar's Invite
-- missing and Ask tanks and Clear groups among them ({clear = function})
function R.BuildPane(win, hubbed)
  hub, host = hubbed, win
  pane = CreateFrame("Frame", nil, win)
  divider = U.Line(pane, T.edge, true)
  side = CreateFrame("Frame", nil, pane)
  side:SetPoint("BOTTOMRIGHT")
  title = U.Text(side, T.title, T.head, false, true)
  title:SetPoint("TOPLEFT", 0, -1)
  sub = U.Text(side, T.body, T.grey)
  sub:SetPoint("LEFT", title, "RIGHT", 10, 0)
  scroll = U.Scroll(side)
  scroll:SetPoint("TOPLEFT", 0, TOP - 28)
  scroll:SetPoint("TOPRIGHT", -24, TOP - 28)
  right = CreateFrame("Frame", nil, scroll)
  right:SetSize(1, 20)
  scroll:SetScrollChild(right)
  page.strat = U.Scroll(side)
  page.list = CreateFrame("Frame", nil, page.strat)
  page.list:SetSize(1, 20)
  page.strat:SetScrollChild(page.list)
  page.says = text(page.list, true, T.text)
  page.says:SetPoint("TOPLEFT")
  page.says:SetSpacing(3)
  page.order = button(right, "Tank order", told(function() R.OpenOrder() end), { small = true, high = hub and T.high or nil })
  page.site = button(right, "Website's order", told(function() page.back() end), { small = true, high = hub and T.high or nil })
  page.state = U.Text(right, T.small, T.why)
  for _, b in ipairs({ { "boss", "Post", postAll }, { "groups", "Set up groups", showSetup },
      { "bar", "Show the bar", function() if not (bar and bar:IsShown()) then R.ToggleBar() end end } }) do
    if not (hub and b[1] == "bar") then acts[b[1]] = button(side, b[2], b[1] == "bar" and b[3] or told(b[3])) end  -- the bar of windows has the Boss bar
  end
  if hub then
    acts.invite = button(side, "Invite missing", told(invite))
    acts.ask = button(side, "Ask all bosses", R.AskAll)
    acts.clear = button(side, "Clear groups", hub.clear)
  end
  acts.again = button(side, "Post again", told(function() R.PostBuffs() end))
  acts.copy = button(side, "Copy for the website", told(Ord.copy))
  acts.pugs = button(side, "Add pugs", function() U.Try(ns.Pug, "Again") end)
  acts.back = button(side, "Back", told(function() setup = false R.Paint() end))
  acts.move = button(side, "Move", told(move))
  for i = 1, 2 do  -- in the corner: which raid shows; in the middle: which raid is yours
    looks[i] = button(win, "", told(function(self)
      local raid = data.raids[self.raid]
      look, lookAt, setup = raid ~= mine() and raid or nil, nil, false
      R.Paint()
    end), { small = true, high = hub and T.high or nil })
    choose[i] = button(right, "", told(function(self)
      db.choice, look = data.raids[self.raid].no, nil
      R.Paint()
    end))
  end
  foot = text(win, true, T.text)
  if hub then  -- what each button is called on the line that says why one is grey
    for k, b in pairs(acts) do b.act = k end
  end
end

-- the line under the view, as high as it needs to be
function R.FootHeight(wide)
  foot:SetWidth(wide - 2 * T.pad)
  return math.max(high(foot), T.low + 4)
end

-- top and under: how far the view stays from the top and the bottom of the window
function R.PlacePane(top, under)
  pane:SetPoint("TOPLEFT", T.pad, -top)
  pane:SetPoint("BOTTOMRIGHT", -T.pad, under)
  foot:SetPoint("BOTTOMLEFT", T.pad, 10 + T.high + 10)
  local tall = host.GetHeight and host:GetHeight() or 0
  paneHigh = (tall > 0 and tall or T.tall) - top - under
  layPage()
end

-- what the main window shows of the raid night: your raid and its boss, your own job, and which of the windows are open
function R.Facts()
  if not db then return nil end
  Ord.relead()
  local members, hidden, rank = read()
  local out = { inRaid = (inside or IsInRaid()) and true or false, rank = rank, count = #members + hidden, data = data ~= nil, own = own,
    notes = db.notesOff and "off" or db.notesOut and "in a window of their own" or "on the bar",
    meHidden = (db.meHidden or db.meOff) and true or false, meKept = db.meOff and true or false,
    bar = bar and bar:IsShown() and true or false }
  if trial then out.own, out.meHidden, out.meKept = trial.own, trial.hidden, trial.hidden end
  local s = yours()
  if not s then return out end
  out.title = data.title .. (#data.raids > 1 and ", Raid " .. s.raid.no or "")
  if s.hidden == 0 then
    out.here, out.of = #s.here.here - #s.here.offline, #s.raid.players
    if #s.here.missing > 0 then out.missing = joined(s.here.missing) end
  end
  local boss, i, n = current(s.raid)
  if boss then out.boss, out.nr, out.bosses, out.next = boss.name, i, n, orderOf(s.raid)[i + 1] end
  return out
end

R.Facts = told(R.Facts)

-- the page's buttons that show
function R.Buttons()
  local out = {}
  for _, k in ipairs({ "boss", "groups", "invite", "ask", "copy", "clear", "back", "move" }) do
    if acts[k] and acts[k]:IsShown() then out[#out + 1] = acts[k] end
  end
  return out
end

function R.ShowPane(on)
  if on then pane:Show() foot:Show() else pane:Hide() foot:Hide() end
  for _, b in ipairs(looks) do
    if on and b.raid then b:Show() else b:Hide() end
  end
end

-- the right side: rows of a label and a wrapped text, from the top down
local used
local function row(name, words, width, small, rule)
  used = used + 1
  local r = rows[used]
  if not r then
    r = { text(right, true, T.label), text(right, true), rule = U.Line(right, T.rule) }
    r[2]:SetSpacing(2)
    rows[used] = r
  end
  local a, b, x = r[1], r[2], width > 0 and width + 12 or 0
  if not words and used > 1 then down = down + 6 end  -- a heading
  a:SetPoint("TOPLEFT", 0, -down)
  a:SetWidth(name ~= "" and (words and width or room) or 1)
  a:SetText(name)
  b:SetPoint("TOPLEFT", x, -down)
  b:SetWidth(room - x)
  b:SetText(words or "")
  a:Show()
  b:Show()
  r.top, r.x = down, x
  down = down + math.max(high(a), high(b)) + (small and 5 or 9)
  if rule then
    r.rule:SetPoint("TOPLEFT", 0, 2 - down)
    r.rule:SetPoint("TOPRIGHT", 0, 2 - down)
    r.rule:Show()
    down = down + 3
  else
    r.rule:Hide()
  end
  return r
end

-- the first column for these texts: wide enough, but no wider than a third
local function column(least, list)
  for _, words in ipairs(list) do least = math.max(least, U.Width(words, T.body)) end
  return math.min(least, math.floor(room / 3))
end

-- every name of the raid in its class colour
local function coloured(text, raid)
  local list, class = {}, {}
  for _, p in ipairs(raid.players) do list[#list + 1], class[p.name] = p.name, p.class end
  table.sort(list, function(a, b) return #a > #b end)  -- a name inside a longer one comes later
  for i, name in ipairs(list) do
    text = text:gsub((name:gsub("%p", "%%%0")), "\1" .. i .. "\2")
  end
  return (text:gsub("\1(%d+)\2", function(i)
    local name = list[tonumber(i)]
    return classed(name, class[name])
  end))
end

-- the places of this boss, with Tank order and Website's order behind them, or under them when the line is full
local function paintTanks(s, col)
  local boss = s.boss
  local r = row("Tanks", "", col)
  local places, x, y = Ord.placesOf(s, boss), col + 12, r.top - 3
  local n = boss.one and 1 or #places
  local width = math.min(104, math.floor((room - x) / math.max(n, 2)) - 4)
  Ord.places(page.places, right, { who = Ord.who(places, Ord.tanks(s), Ord.classes(s)), on = boss.name, x = x, y = -y, width = width,
    one = boss.one, swap = told(function(i, j) Ord.put(s, boss, places, i, j) end) })
  local at = x + n * (width + 4) + 8
  if at + page.order.need + T.gap + page.site.need > room then at, y = x, y + T.high + 4 end
  page.order:ClearAllPoints()
  page.order:SetPoint("TOPLEFT", at, -y)
  page.site:ClearAllPoints()
  page.site:SetPoint("TOPLEFT", at + page.order.need + T.gap, -y)
  page.order:Show()
  page.site:Show()
  local site = R.Site(boss, s.chars)
  able(page.site, R.Same(places, site) and "Already the website's order" or nil)
  page.back = function() Ord.setPlaces(s, boss, site) end
  down = y + T.high + 6
  local word, since = Ord.orderWord(s, boss, places)
  if word ~= "" then
    page.state:ClearAllPoints()
    page.state:SetPoint("TOPLEFT", x, -down)
    page.state:SetText(word .. (since and color(GREY, ", " .. Ord.dayMonth(since)) or ""))
    page.state:Show()
    down = down + high(page.state) + 4
  end
  down = down + 3
end

local function paintBoss(s)
  local boss, v, told = s.boss, s.variant, {}
  title:SetText(boss.name)
  sub:SetText("\"Post\" sends who does what, in short")
  local seen, labels, strat = {}, { "Tanks" }, {}
  for _, x in ipairs(v.rows) do labels[#labels + 1] = x.label end
  for _, w in ipairs(v.warn) do
    if not w:find("^For %l+: ") then labels[#labels + 1] = w:match("^(.-): ") end
  end
  local col = column(78, labels)
  local function warnings(label)
    for i, w in ipairs(v.warn) do
      if not told[i] and w:sub(1, #label + 2) == label .. ": " then
        told[i] = true
        row("", color(AMBER, w:sub(#label + 3)), col)
      end
    end
  end
  local several = #boss.variants > 1
  if several then
    paintTanks(s, col)
    warnings("Tanks")
  end
  for _, x in ipairs(v.rows) do
    if x.label then
      if not (several and x.label == "Tanks") then
        row(seen[x.label] and "" or x.label, (x.what and color(GREY, x.what) .. "  " or "") .. coloured(x.text, s.raid), col)
        seen[x.label] = true
        warnings(x.label)
      end
    elseif x.line:sub(1, 3) ~= ">> " then  -- the first line names the boss
      strat[#strat + 1] = x.line
    end
  end
  for i, w in ipairs(v.warn) do
    local who, words = w:match("^(For %l+): (.+)$")
    if who then
      strat[#strat + 1] = color(T.label, who) .. "  " .. words
    elseif not told[i] then
      row(w:match("^(.-): ") or "", color(AMBER, w:match("^.-: (.*)$") or w), col)
    end
  end
  local with = {}
  for _, p in ipairs(not look and rosterOf(s.here) or {}) do
    if users[p.char] then with[#with + 1] = p end
  end
  if #with > 0 then strat[#strat + 1] = color(GREY, "Has the addon: ") .. joined(with) end
  if #strat > 0 then table.insert(strat, 1, color(T.label, "Strat")) end
  page.says:SetText(table.concat(strat, "\n"))
end

local function paintBuffs(raid)
  title:SetText(BUFFS)
  sub:SetText("\"Post\" sends this with the first boss of the night, \"Post again\" now")
  for _, x in ipairs(raid.buffs) do
    if x:sub(1, 3) ~= ">> " then row("", coloured(x, raid), 0, true) end
  end
end

local function otherRaid(name)
  for _, r in ipairs(data.raids) do
    for _, p in ipairs(r.players) do
      if p.name == name or r.alts[name] == p.name then return "  Raid " .. r.no .. " on the website" end
    end
  end
  return ""
end

local function paintSetup(s)
  title:SetText("Set up groups for " .. (s.boss and s.boss.name or data.title))
  sub:SetText(("%d of %d here"):format(#s.here.here - #s.here.offline, #s.raid.players))
  able(acts.move, reason("groups", s) or #s.moves == 0 and "Nobody has to move" or nil, true)
  if s.hidden > 0 or not s.known then  -- no list rather than a wrong one
    acts.move:SetText("Move")
    return row("", color(AMBER, reason("groups", s) or SOME), 0)
  end
  local by, to, everybody = {}, {}, {}
  for _, p in ipairs(rosterOf(s.here)) do by[p.name] = p end
  for _, list in ipairs({ rosterOf(s.here), s.here.missing }) do
    for _, p in ipairs(list) do everybody[#everybody + 1] = shown(p) end
  end
  local col = column(170, everybody)
  for _, m in ipairs(s.moves) do to[m.name] = m.to end
  row(#s.moves == 0 and "No moves: everybody is in the right group" or #s.moves == 1 and "1 move" or #s.moves .. " moves", nil, col, true)
  for _, m in ipairs(s.moves) do
    row(shown(by[m.name]), ("group %d to group %d"):format(m.from, m.to) .. (m.with and color(GREY, "  swaps with " .. m.with) or ""), col, true, true)
  end
  local function there(head, list)
    if #list == 0 then return end
    row(head, nil, col, true)
    for _, p in ipairs(list) do
      row(shown(p), "group " .. p.group .. color(GREY, (to[p.name] and "  goes to group " .. to[p.name] .. ": somebody needs the place" or "  stays where they are") .. otherRaid(p.name)), col, true, true)
    end
  end
  there("Not in the website's groups: is this right?", s.here.extra)
  there("On the bench, in the raid", s.here.bench)
  if #s.here.missing + #s.here.offline > 0 then
    row("Not here", nil, col, true)
    for _, p in ipairs(s.here.missing) do row(shown(p), color(AMBER, "missing"), col, true, true) end
    for _, p in ipairs(s.here.offline) do
      row(shown(p), color(GREY, "offline" .. (s.want[p.name] and ", group " .. s.want[p.name] .. " is kept free for them" or "")), col, true, true)
    end
  end
  acts.move:SetText(#s.moves == 1 and "Move 1 player" or "Move " .. #s.moves .. " players")
end

-- the bosses; left: how wide their column is
local function paintNames(raid, boss, left)
  local order = raid and orderOf(raid) or {}
  local n = #order + (raid and 1 or 0)  -- the buffs come last
  for i = 1, n do
    local b, name = bossRow(i), order[i]
    local here = not name and buffsShown or name and not buffsShown and boss and boss.name == name
    b.boss = name
    b:SetPoint("TOPLEFT", 0, -(i - 1) * T.row - (name and 0 or 9))
    b:SetSize(left, T.row)
    b.no:SetText(name and i or "")
    b.label:SetText(name or BUFFS)
    U.Ink(b.no, here and T.accent or T.number)
    U.Ink(b.label, here and T.white or name and T.text or T.grey)
    for _, x in ipairs({ b.up, b.down }) do if name then x:Show() else x:Hide() end end
    for _, x in ipairs({ b.on, b.mark }) do if here then x:Show() else x:Hide() end end
    if name then b.rule:Hide() else b.rule:Show() end
    b:Show()
  end
  for i = n + 1, #names do names[i]:Hide() end
end

-- Paints the view in a window that is wide. Returns the line at the top of the window, how wide the window has to be, and the room
-- the buttons in the top right corner take
function R.PaintPane(wide)
  local raid = mine()
  used, down = 0, TOP
  title:SetText("")
  sub:SetText("")
  foot:SetText("")
  local several, corner = data and #data.raids > 1, {}
  for i = 1, 2 do
    choose[i]:Hide()
    if several and raid and data.raids[i] then
      looks[i].raid = i
      looks[i]:SetText("Raid " .. data.raids[i].no)
      able(looks[i], nil, data.raids[i] == (look or raid))
      looks[i]:Show()
      table.insert(corner, 1, looks[i])
    else
      looks[i].raid = nil
      looks[i]:Hide()
    end
  end
  local at = look or raid
  local boss = at and (look and bossOf(look, lookAt or db.at[data.type]) or not look and current(raid)) or nil
  local s = at and look_at(at, boss)
  if not s then setup = false end
  local left = T.bosses
  for _, b in ipairs(at and at.bosses or {}) do left = math.max(left, NAMES + U.Width(b.name, T.body) + 2 * ARROW + 20) end
  divider:SetPoint("TOPLEFT", left, 0)
  divider:SetPoint("BOTTOMLEFT", left, 0)
  side:SetPoint("TOPLEFT", left + 14, 0)
  room = wide - 2 * T.pad - left - 14 - 24
  right:SetWidth(room)
  local text = ""
  page.says:SetText("")
  for _, b in ipairs(page.places) do b:Hide() end
  for _, x in ipairs({ page.order, page.site, page.state }) do x:Hide() end
  if not data then
    row("", "Nothing pasted yet. On the website: Groups, Copy for the addon. Then Import in the menu and Ctrl+V here.", 0)
  elseif not at then
    title:SetText("Which raid is yours?")
    sub:SetText(me() and "your character is in neither" or "your name is " .. UNREADABLE)
    local asked = {}
    for i = 1, math.min(2, #data.raids) do
      choose[i].raid = i
      choose[i]:SetText("Raid " .. data.raids[i].no .. (#data.raids[i].leaders > 0 and " (" .. table.concat(data.raids[i].leaders, ", ") .. ")" or ""))
      choose[i]:Show()
      asked[i] = choose[i]
    end
    U.Wrap(asked, 0, 0, TOP, room)
  else
    text = data.title .. (several and ", Raid " .. at.no or "") .. "  " .. color(GREY, (data.made and "groups of " .. date("%d %b %H:%M", data.made) .. DOT or "")
      .. #at.players .. " players" .. DOT .. #at.bosses .. " bosses" .. (look and DOT .. "not your raid" or ""))
    if setup then paintSetup(s) elseif buffsShown then paintBuffs(at) elseif s.variant then paintBoss(s) end
    if not look then
      local h = s.here
      local function part(word, list) return color(T.label, word) .. " " .. joined(list) end
      foot:SetText(s.hidden > 0 and SOME or table.concat({ part("Missing", h.missing), part("Offline", h.offline),
        part("Not in the groups", h.extra), part("On the bench, in the raid", h.bench) }, "    "))
    end
  end
  for i = used + 1, #rows do
    rows[i][1]:Hide()
    rows[i][2]:Hide()
    rows[i].rule:Hide()
  end
  right:SetHeight(math.max(T.row, down))
  paintNames(at, boss, left)
  able(acts.copy, Ord.noOrders())
  for _, k in ipairs({ "boss", "groups", "bar", "copy", "invite", "ask", "clear" }) do
    if acts[k] then
      if setup then acts[k]:Hide() else acts[k]:Show() end
    end
  end
  for _, k in ipairs({ "move", "back" }) do
    if setup then acts[k]:Show() else acts[k]:Hide() end
  end
  if buffsShown and not setup and #at.buffs > 0 then acts.again:Show() else acts.again:Hide() end
  able(acts.again, look and "This is not your raid" or reason("boss", s))
  acts.groups:SetText(groupsLabel(not look and s or nil))
  for _, k in ipairs({ "boss", "groups" }) do able(acts[k], look and "This is not your raid" or reason(k, s)) end
  -- only for the officer who leads, and only while there is a stranger to add
  local pugs = not setup and not look and next(U.Try(ns.Pug, "Open") or {}) ~= nil
  if pugs then acts.pugs:Show() else acts.pugs:Hide() end
  local function withPugs(list)
    if pugs then list[#list + 1] = acts.pugs end
    return list
  end
  if hub then
    local missing = s and #s.here.missing or 0
    acts.invite:SetText(s and missing > 0 and needsRaid(s) and "Make it a raid" or "Invite missing" .. (missing > 0 and DOT .. missing or ""))
    able(acts.invite, look and "This is not your raid" or reason("invite", s), missing > 0)
    able(acts.ask, look and "This is not your raid" or reason("ask", s))
  end
  layPage()
  local taken = U.Row(corner, "TOPRIGHT", -8 - T.low - 12, -8)
  return text, 0, #corner > 0 and taken + 12 or 0
end

R.PaintPane = told(R.PaintPane)

function R.Paint()
  if db then Ord.relead() end
  if bar and bar:IsShown() and Ord.notLead() then bar:Hide() end
  paintBar()
  if Ord.alert and not inside then Ord.paintAlert() end
  if main.view() == "raid" then main.paint() end
  R.PaintOrder()
end

-- ---------------------------------------------------------------- called by SlowPatrol.lua

-- ---- the pasted groups reach the other officers in the raid by themselves. Whispers between officers only: the text holds
-- warnings and notes that are not for raiders. cv = which text I have, cq = send me yours, cd = a part of it
local ANNOUNCE, FIRST, LOST, COMP_PARTS = 300, 10, 60, 400  -- seconds: say it again, after joining, a text whose next part stays away; parts
local want, compNr, inRaid_ = nil, 0, false  -- want: {made, pasted, at} of the text that is on its way
local waiting  -- for the game to name the guild

local function unnamed()
  local ok, yes = pcall(function() return ns.LootVote.Unnamed() end)
  return ok and yes == true
end

-- who the groups text goes between: raid leaders by the website's list, without one the officers
local function mayShare(name)
  local V = ns.LootVote
  if not (V and V.Officer and name) or V.fake or V.testing or unnamed() then return false end
  local ok, yes = pcall(function()  -- the loot part may be broken: then no sync, and the groups go on
    local lead = V.Lead(name)
    if lead == nil then return V.Officer(name) end
    return lead
  end)
  return ok and yes or false
end

local function stamp() return db.stamp or { made = data and data.made or 0, pasted = 0 } end

local function announce(to)
  if inside or not IsInRaid() or not has(C_ChatInfo, "SendAddonMessage") then return end
  if unnamed() then  -- once the guild is named: else the groups of a login would wait for the next round
    if not waiting then
      waiting = true
      C_Timer.After(FIRST, function() waiting = false announce() end)
    end
    return
  end
  if not mayShare(me()) then return end
  local s = db.text and stamp() or { made = 0, pasted = 0 }  -- cleared: nothing to give
  enqueue("cv" .. (to or ""), { VERSION .. ";cv;" .. s.made .. ";" .. s.pasted }, function() end, to)
end

-- Recruit's line (SPN1) is longer than the rest of the groups: it goes apart, after them, and packed. An older addon does not know "cn"
function Ord.split(text)  -- -> the text without the line, and the line or nil
  local line
  local rest = ("\n" .. text):gsub("\n(SPN1;[^\n]*)", function(l) line = l return "" end)
  return rest:sub(2), line
end

function Ord.sendLine(line, mark, to, name)
  local ok, packed = pcall(function() return C_EncodingUtil.EncodeBase64(C_EncodingUtil.CompressString(line)) end)
  compNr = compNr + 1
  local whole = mark.made .. ";" .. mark.pasted .. "\t" .. (ok and type(packed) == "string" and "z" .. packed or "r" .. line)
  enqueue("cn" .. name, R.Chunks(whole, session, compNr, "cn"), function() end, to, "last")
end

-- a line that came apart joins its groups, whichever of the two is in first
function Ord.addLine()
  local late, mark = Ord.late, stamp()
  if not (late and db.text and data and not data.needs and late.made == mark.made and late.pasted == mark.pasted) then return end
  db.text, Ord.late = db.text .. "\n" .. late.line, nil
  data.needs = (R.Parse(db.text) or {}).needs
  U.Try(ns.Main, "Refresh")
end

-- The line is asked for when it did not come: once a round, of one officer. Ord.asks: {["<officer> <made>;<pasted>"] = times asked},
-- NEVER after their clear no, and after a line of theirs that cannot be unpacked or is not one
local NEVER, ASKS = 99, 3
local PACKED_MOST, LINE_MOST = 32768, 131072  -- characters: several times the largest line of the website's test raids, packed and whole

function Ord.ask(mark, sender, name)
  local key = name .. " " .. mark
  if (Ord.asks[key] or 0) >= ASKS or GetTime() - (Ord.lineAt or -ANNOUNCE) < ANNOUNCE - LOST then return end
  Ord.asks[key], Ord.lineAt = (Ord.asks[key] or 0) + 1, GetTime()
  enqueue("cq", { VERSION .. ";cq;" .. mark .. ";n" }, function() end, sender)
end

function Ord.takeLine(whole, name)
  local made, pasted, form, body = whole:match("^(%d+);(%d+)\t([zrn])(.*)$")
  if not made then return end
  local mark = made .. ";" .. pasted
  if form == "z" and #body <= PACKED_MOST then
    local ok, got = pcall(function() return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(body)) end)
    if ok and type(got) == "string" then body, form = got, "r" end
  end
  -- one line, not too long, the website's: a line break would put other lines into the kept text
  if form ~= "r" or #body > LINE_MOST or body:find("[\r\n]") or not body:find("^SPN1;") then
    Ord.asks[name .. " " .. mark] = NEVER
    return
  end
  Ord.asks[name .. " " .. mark] = nil
  Ord.late = { made = tonumber(made), pasted = tonumber(pasted), line = body }
  Ord.addLine()
end

-- a text that came in; not in the middle of a fight or of moving people
local function take(text, theirs, from)
  if not R.Newer(theirs, stamp()) or not mayShare(me()) then return end
  if inside or moving or posting or setup or inFight() then return C_Timer.After(5, function() take(text, theirs, from) end) end
  if R.Read(text, theirs) then
    Ord.addLine()
    R.Paint()
    tell("Groups from " .. from .. " are in")
    if not tale then print("SlowPatrol: groups from " .. from .. " are in" .. (data.title and ": " .. data.title or "") .. ".") end
  end
end

local function compMessage(kind, text, from, sender, channel)
  Ord.relead()
  if not mayShare(me()) or not mayShare(from.name) then return end
  if kind == "cn" then
    if channel ~= "WHISPER" then return end
    local id = from.name .. ";cn"
    boxes[id], Ord.lineAt = boxes[id] or {}, GetTime()
    local whole = R.Collect(boxes[id], VERSION .. ";" .. text, COMP_PARTS)
    if whole then
      boxes[id] = nil
      Ord.takeLine(whole, from.name)
    end
    return
  end
  local askedMade, askedPasted = text:match("^(%d+);(%d+);n$")  -- only the line: groups are there, it is not
  if kind == "cq" and askedMade then
    local mark = stamp()
    local _, line = Ord.split(db.text or "")
    if channel == "WHISPER" and tonumber(askedMade) == mark.made and tonumber(askedPasted) == mark.pasted then
      if line then
        Ord.sendLine(line, mark, sender, from.name)
      else  -- a clear no: not asked again
        compNr = compNr + 1
        enqueue("cn" .. from.name, R.Chunks(mark.made .. ";" .. mark.pasted .. "\tn", session, compNr, "cn"), function() end, sender, "last")
      end
    end
    return
  end
  if kind == "cd" then
    if channel ~= "WHISPER" or not want then return end
    want.at = GetTime()
    local id = from.name .. ";cd"
    boxes[id] = boxes[id] or {}
    local whole = R.Collect(boxes[id], VERSION .. ";" .. text, COMP_PARTS)
    if not whole then return end
    boxes[id], want = nil, nil
    local got, theirs = R.Unpack(whole)
    if got and R.Parse(got) then
      Ord.lineAt = GetTime()  -- its line, if it has one, is on the way
      take(got, theirs, from.name)
    end
    return
  end
  local made, pasted = text:match("^(%d+);(%d+)$")
  if not made then return end
  local theirs, own_ = { made = tonumber(made), pasted = tonumber(pasted) }, stamp()
  if kind == "cv" then
    if R.Newer(theirs, own_) then
      if want and GetTime() - want.at < LOST and not R.Newer(theirs, want) then return end
      want = { made = theirs.made, pasted = theirs.pasted, at = GetTime() }
      enqueue("cq", { VERSION .. ";cq;" .. text }, function(why) if why then want = nil end end, sender)
    elseif channel == "RAID" and R.Newer(own_, theirs) then
      announce(sender)
    elseif data and not data.needs and theirs.made == own_.made and theirs.pasted == own_.pasted then
      Ord.ask(text, sender, from.name)  -- the line got lost (a boss pull, a reload)
    end
  elseif channel == "WHISPER" and db.text and theirs.made == own_.made and theirs.pasted == own_.pasted then
    compNr = compNr + 1
    local rest, line = Ord.split(db.text)
    enqueue("cd" .. from.name, R.Chunks(R.Pack(rest, own_), session, compNr, "cd"), function() end, sender, true)
    if line then Ord.sendLine(line, own_, sender, from.name) end  -- waits behind every officer's groups
  end
end

function R.Count(parsed)  -- the players of a website text
  local n = 0
  for _, raid in ipairs(parsed.raids) do n = n + #raid.players end
  return n
end

-- a pasted text; nil when it is not the website's groups, else what to say. from: its stamp when another officer sent it
function R.Read(text, from)
  if Text.Whole and not Text.Whole(text) then return nil end
  local new, skipped = R.Parse(text)
  if not new or R.Count(new) == 0 then return nil end  -- no player: cut right after its raid line, it replaces nothing
  local n = R.Count(new)
  data, db.text, db.choice, look, setup, buffsShown, moving = new, text, nil, nil, false, false, nil
  db.stamp = from or { made = new.made or 0, pasted = now() }
  if db.buffs and R.Newer(db.stamp, db.buffs) then db.buffs = nil end  -- received for other groups
  if not from then announce() end
  paintBar()
  return n .. " players read" .. (skipped > 0 and ", " .. skipped .. " lines not read" or "")
end

R.Title = told(function() Ord.relead() return data and data.title end)
-- the pasted groups' own raid date, when the website made them, their title; nothing for who has none
R.Day = told(function()
  Ord.relead()
  if data then return data.date, data.made, data.title end
end)
-- when the website made the groups that are here; nil: there are none
function R.Made() return db and db.text and (db.stamp and db.stamp.made or data and data.made) or nil end
function R.BroughtAt() return db and db.text and db.stamp and db.stamp.pasted end  -- Options, Import

-- for the tour (LootTest.lua): "bar" the Boss bar while it shows, "own" true while your own job's window shows
-- ---- the tour's tank steps, on the invented raid

-- a question you were asked as a tank, between you and two invented tanks
function R.PretendAsk()
  inTale(function()
    local name, tanks = me(), { "Old Marrow", me(), "Kettlebell" }
    local text = { "SPC1;barrow;The Barrow Deeps", "R;1;" .. name }
    for _, t in ipairs(tanks) do text[#text + 1] = "P;" .. t .. ";;T;1" end
    text[#text + 1] = "B;Pretend boss"
    for i, main_ in ipairs(tanks) do
      local others = {}
      for j, t in ipairs(tanks) do
        if j ~= i then others[#others + 1] = "off-tank " .. #others + 1 .. " " .. t end
      end
      text[#text + 1] = "V;" .. main_ .. "\nM;>> Pretend boss\nJ;Tanks;main " .. main_ .. ", " .. table.concat(others, ", ")
    end
    local d = R.Parse(table.concat(text, "\n"))
    local pretend = R.ReadAsk(R.Ask(d, d.raids[1], { "Pretend boss" }, {}))
    pretend.night = d.date ~= "" and d.date or nil
    newAsk(pretend, "tour", 1, nil, "Old Marrow")
  end)
end

function R.PretendAnswered() return tale and tale.tk and tale.tk.answered and true or false end

function R.PretendOrder() inTale(Ord.openOrder, "lead") end

function R.PretendClose()
  if tale then tale.tk = nil end
  R.Untale()
end

-- a place of the pretend boss was given to another tank
function R.PretendPlaced() return tale and next(tale.db.tanks.barrow or {}) ~= nil or false end

function R.PretendSwap()
  local b = page.places[2]
  if b and b:IsShown() then b.o.swap(1, 2) end
end

function R.Part(what)
  if what == "own" then return ownFrame and ownFrame:IsShown() and true or R.InBar or false end
  if what == "order" or what == "allbosses" or what == "ordershown" then
    local shown = orderWin and orderWin:IsShown()
    if what == "ordershown" then return shown and true or false end
    if not shown then return end
    if what == "order" then return orderWin.rows[1] and { unpack(orderWin.rows[1].places) }, orderWin end
    return { orderWin.all[1], orderWin.all[2] }, orderWin
  end
  if what == "tanksrow" then
    local b = page.places
    if not (b[1] and b[1]:IsShown()) then return end
    return { b[1], b[2], page.order }
  end
  if not (bar and bar:IsShown()) then return end
  if what == "ready" then return { bar.ready }, bar end
  if what == "review" then return { bar.state, bar.all }, bar end
  return { bar }, bar, true
end

-- forgets the pasted groups; your boss order and tank swaps stay
function R.Clear()
  data, db.text, db.choice, look, setup, buffsShown, moving = nil, nil, nil, nil, false, false, nil
  db.buffs = nil
  R.Paint()
end

-- practice: work on another record, the saved one stays as it is. Returns the record in use
function R.Swap(other)
  if not other then return db end
  db, look, lookAt, setup, buffsShown, moving, fighting = other, nil, nil, false, false, nil, false
  data = type(db.text) == "string" and R.Parse(db.text) or nil
  own, posting, queue = nil, false, {}  -- what still waited to be sent belongs to the other raid
  R.posted, R.due = (R.posted or 0) + 1, nil
  if type(db.mine) == "table" and type(db.mine.own) == "table" then own = db.mine.own end
  tk = { nr = tk.nr, pending = {} }
  Ord.out = nil
  Ord.relead()
  Ord.alert, Ord.pullEnds, Ord.unheard = nil, nil, nil
  Ord.paintAlert()
  R.Paint()
end

function R.Loaded(shared)
  main, R.Main = shared, shared
  SlowPatrolDB.raid = type(SlowPatrolDB.raid) == "table" and SlowPatrolDB.raid or {}
  db = SlowPatrolDB.raid
  for _, k in ipairs({ "order", "at", "tanks", "all" }) do db[k] = type(db[k]) == "table" and db[k] or {} end
  data = type(db.text) == "string" and R.Parse(db.text) or nil
  Ord.out = false
  Ord.relead()
  session = time() % 1000000
  local kept = db.mine
  if type(kept) == "table" and type(kept.own) == "table" and type(kept.at) == "number" and now() - kept.at < 3 * 3600 then own = kept.own else db.mine = nil end
  if not Ord.fresh(db.buffs) then db.buffs = nil end
  if has(C_ChatInfo, "RegisterAddonMessagePrefix") then C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) end
  local function again()
    announce()
    C_Timer.After(ANNOUNCE, again)
  end
  C_Timer.After(FIRST, again)
  if db.shown then
    db.shown = nil
    if not Ord.notLead() then R.ToggleBar() end  -- left open by who is no lead now: it does not come back, and says nothing
  end
end

function R.Event(event)
  if not db then return end
  Ord.relead()
  if event == "PLAYER_REGEN_DISABLED" then
    fighting = true
  elseif event == "ENCOUNTER_START" then
    Ord.pulled()
  elseif event == "PLAYER_REGEN_ENABLED" then
    fighting = false
  end
  if event == "GROUP_ROSTER_UPDATE" then
    if IsInRaid() and not inRaid_ then C_Timer.After(FIRST, function() announce() end) end
    inRaid_ = IsInRaid() and true or false
  end
  if event == "PLAYER_ENTERING_WORLD" and own then
    if not IsInRaid() then own = nil end
    paintOwn()
  end
  if event == "GROUP_ROSTER_UPDATE" and not IsInRaid() then
    want, db.mine, db.buffs = nil, nil, nil
    own, boxes, answered, users = nil, {}, {}, {}
    tk = { nr = tk.nr, pending = {} }
    paintOwn()
    R.PaintOrder()
  end
  if event == "GROUP_ROSTER_UPDATE" and IsInRaid() and own then paintOwn() end  -- who left is not named
  if event == "PLAYER_REGEN_ENABLED" or event == "ENCOUNTER_END" then Ord.signal() end
  if event == "PLAYER_REGEN_ENABLED" and tk.ask then
    if tk.later then Ord.openOrder(tk.later) end
    if tk.unsent then Ord.sendState() end
    for boss in pairs(tk.unsentOne or {}) do Ord.sendOne(boss) end
  end
  if moving then step() end
  R.Paint()
end

-- the raid member who sent a message: "First Last", "First-Last", either with a realm behind it
local function memberOf(sender)
  local members = read()
  for _, name in ipairs({ Text.Name(sender), Text.Name((sender:gsub("%-[^%-]*$", ""))) }) do
    for _, m in ipairs(members) do
      if m.name == name then return m end
    end
  end
end

-- tells a raid leader's addon, once per session of it, that this player has the addon
local function hello(to, theirs)
  if answered[to] == theirs or not has(C_ChatInfo, "SendAddonMessage") then return end
  answered[to] = theirs
  enqueue("hi" .. theirs, { VERSION .. ";hi;" .. theirs }, function(why)
    if why then answered[to] = nil end  -- not sent: the next message asks again
  end)
end

-- the messages about the tank order: t = the question, ta = an answer, to = where it stands, tp = saved orders; tf = an answer's whole order and
-- tg = the orders now, which an addon up to 1.0.5 drops; tn = the night of the question that follows, which one up to 1.2.1 drops
local function tankMessage(kind, text, from, name, channel, sender)
  if kind == "tn" then
    local theirs, nr, night = text:match("^(%d+);(%d+);(%d%d%d%d%-%d%d%-%d%d)$")
    if night and (from.rank or 0) > 0 and channel == "RAID" then tk.night = { from.name .. ";" .. theirs .. ";" .. nr, night } end
    return
  end
  if kind == "ta" or kind == "tf" then
    local theirs, nr, words = text:match("^(%d+);(%d+);(.+)$")
    local ask = tk.ask
    if not ask or tonumber(theirs) ~= ask.session or tonumber(nr) ~= ask.nr then return end
    for i, tank in ipairs(ask.tanks) do
      if tank == from.name then
        ask.stash = ask.stash or {}
        if kind == "tf" then  -- it counts with the answer that follows it
          ask.stash[i] = R.ReadOrderText(ask, i, words)
          return
        end
        local answer = R.ReadAnswer(ask, i, words)
        if answer then
          ask.said[i] = true
          R.Give(ask, i, answer, ask.stash[i])
          ask.stash[i] = nil
          return changed(ask.mine)
        end
      end
    end
    return
  end
  local listed = kind == "tp" and Ord.listed()
  if listed then  -- with the website's list: by whisper, between raid leaders, whatever their rank in the group
    if channel ~= "WHISPER" or not (Ord.lists(from.name) and Ord.lists(name)) then return end
  elseif channel ~= "RAID" or (from.rank or 0) == 0 then return end
  local id = from.name .. ";" .. kind
  if kind == "tp" then text = text:gsub("^(%d+);", "%1;0;") end  -- it has no number
  if text:match("^%d+;%d+;1;") then boxes[id] = nil end  -- they come in order: a first part starts anew
  boxes[id] = boxes[id] or {}
  local whole, theirs = R.Collect(boxes[id], VERSION .. ";" .. text)
  if not whole then return end
  theirs = tonumber(theirs)
  local nr = tonumber(text:match("^%d+;(%d+)"))
  if kind == "t" then
    local ask = R.ReadAsk(whole)
    if not ask or not within(ask.tanks, name) and myRank() == 0 then return end
    ask.night = tk.night and tk.night[1] == from.name .. ";" .. theirs .. ";" .. nr and tk.night[2] or nil
    newAsk(ask, theirs, nr, nil, from.name)
    if tk.me then hello(from.name, tostring(theirs)) end
    R.Paint()
  elseif kind == "to" or kind == "tg" then
    local ask = tk.ask
    if not ask or ask.session ~= theirs or ask.nr ~= nr then return end
    if kind == "tg" then  -- it counts with the state that follows it
      tk.placed = R.ReadPlaced(ask, whole)
      return
    end
    local placed = tk.placed
    tk.placed = nil
    if placed then ask.places, ask.kept, ask.closed, ask.applied = placed.places, placed.kept, placed.closed, {} end
    if R.TakeState(ask, whole) then changed(false) end
  elseif listed or myRank() > 0 then
    local asks, raidType, list = R.ReadOrders(whole, now() + 86400)
    if not asks then return end
    local all, than, there = db.tanks[raidType] or {}, {}, {}
    db.tanks[raidType] = all
    for _, o in ipairs(list) do
      all[o.boss], than[o.boss] = type(all[o.boss]) == "table" and all[o.boss] or {}, than[o.boss] or {}
      than[o.boss][o.key] = o.entry
      if R.Beats(o.entry, R.Entry(all[o.boss][o.key]), Ord.night(raidType)) then all[o.boss][o.key] = o.entry end
    end
    for _, m in ipairs((read())) do there[m.name] = true end
    local back_ = asks == "Q" and R.Orders(all, raidType, there, "A", than, Ord.night(raidType))
    if back_ then
      enqueue("tp back" .. (listed and sender or ""), R.Chunks(back_, session, nil, "tp"), function() end, listed and sender or nil)
    end
    R.Paint()
  end
end

-- your assignment stands out for a moment: at something new, and at a ready check, unless the groups warning shows then. A window you closed
-- comes back; one you keep hidden stays hidden
function R.ReadyCheck(who, secs)
  secs = main.plain(secs)
  secs = type(secs) == "number" and secs or 35
  Ord.check = GetTime() + secs
  C_Timer.After(secs + 0.1, function() R.Paint() end)  -- a check whose end is not heard
  R.Paint()
  if db and db.meHidden then
    db.meHidden = nil
    paintOwn()
  end
  who = main.plain(who)
  local name = me()
  Ord.alarm("ready", type(who) == "string" and who ~= "" and name and name:find(who, 1, true) == 1, Ord.READY)
  if not Ord.alert then R.LightUp() end
end

-- the game's countdown, whoever or whatever addon started it
function R.Countdown(from, secs)
  from, secs = main.plain(from), main.plain(secs)
  if type(secs) ~= "number" or secs <= 0 or secs > Ord.LONGEST then return end
  Ord.pullFrom, Ord.pullEnds, Ord.unheard = GetTime(), GetTime() + secs, nil
  Ord.paintStop()
  Ord.alarm("pull", from ~= nil and from == main.plain(UnitGUID("player")), secs)
end

function R.CountdownOff()
  local a = Ord.alert
  Ord.pullEnds, Ord.unheard = nil, nil
  Ord.paintStop()
  if a and a.kind == "pull" then
    a.kind, a.ends = "ready", GetTime() + Ord.READY
    Ord.paintAlert()
  end
end

function R.LightUp()
  local w = IsInRaid() and (ownFrame and ownFrame:IsShown() and ownFrame or R.InBar and bar and bar:IsShown() and bar)
  if not w then return end
  if w.Raise then w:Raise() end
  U.Flash(w, 6)
end

-- what your window says, to tell a real change from the same posted again
function Ord.said(o)
  local out = { o.boss, o.group or "", o.as or "" }
  for _, l in ipairs(o.lines) do out[#out + 1] = l.label .. " " .. l.text end
  return table.concat(out, "\n")
end

-- CHAT_MSG_ADDON. Whatever is not ours, not right or not from the leader or an assistant is dropped without a word
function R.Message(prefix, text, channel, sender)
  prefix, text, channel, sender = main.plain(prefix), main.plain(text), main.plain(channel), main.plain(sender)
  if prefix ~= PREFIX or channel ~= "RAID" and channel ~= "WHISPER" or type(text) ~= "string" or type(sender) ~= "string" or not db or not IsInRaid() then return end
  local from, name = memberOf(sender), me()
  if not from or not name then return end
  local comp, words = text:match("^" .. VERSION .. ";(c[vqdn]);(.+)$")
  if comp then
    if from.name ~= name then compMessage(comp, words, from, sender, channel) end
    return
  end
  local kind, rest = text:match("^" .. VERSION .. ";(t[aopfgn]?);(.+)$")
  if channel ~= "RAID" and kind ~= "tp" then return end
  local hi = text:match("^" .. VERSION .. ";hi;(%d+)$")
  if hi then
    if tonumber(hi) ~= session or from.name == name then return end
    users[from.name] = true
    for i, tank in ipairs(tk.ask and tk.ask.mine and tk.ask.tanks or {}) do
      if tank == from.name and not tk.ask.said[i] then
        tk.ask.said[i] = true
        changed(true)
      end
    end
    return
  end
  if kind then
    if from.name ~= name then tankMessage(kind, rest, from, name, channel, sender) end  -- not your own words back
    return
  end
  if (from.rank or 0) == 0 then return end
  if text:match("^%d+;bf;") then
    if Ord.buffMessage(text, from.name) then paintOwn() end
    return
  end
  boxes[from.name] = boxes[from.name] or {}
  local whole, theirs = R.Collect(boxes[from.name], text)
  local here = {}
  for _, m in ipairs(whole and read() or {}) do here[m.name] = true end
  local got = whole and R.Mine(whole, name, here)
  if got == nil then return end
  local changed = got and not (own and Ord.said(own) == Ord.said(got))
  if changed then db.meHidden = nil end
  if got then
    got.back = Ord.backFrom(own, got)
    if db.buffs and db.buffs.hash == R.Hash(got.roster) then db.buffs.at = now() end  -- kept as long as the assignment
  end
  own = got or nil
  db.mine = own and { own = own, at = now() } or nil  -- for a /reload in the middle of the night
  paintOwn()
  if own and from.name ~= name then R.LightUp() end
  if changed and from.name ~= name and SlowPatrolDB.sound ~= false and U.Sound then U.Sound("assignments") end
  if from.name ~= name then hello(from.name, theirs) end
end
