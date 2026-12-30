-- Text handling only, no WoW calls, so tests/test_addon.py can run it.
local _, ns = ...
local T = {}
if ns then ns.Text = T end

local WEEK = 7 * 24 * 3600
local STATUS = { ok = true, look = true, unknown = true }
-- head, chest, legs, feet, wrist, hands, back, main hand; a shield in the off hand is added by readGear
T.ENCHANT_SLOTS = { [1] = true, [5] = true, [7] = true, [8] = true, [9] = true, [10] = true, [15] = true, [16] = true }

-- no ";" "|" or line breaks in a field ("|" would also colour or link text on screen).
-- Not %s: in some locales it eats byte A0, which is half of an accented letter.
function T.Clean(s)
  s = tostring(s or ""):gsub("[;| \t\r\n]+", " ")
  return (s:gsub("^ ", ""):gsub(" $", ""))
end

-- "First Last" and "First-Last" become "First Last"; a lone first name stays
function T.Name(s)
  s = T.Clean(s)
  local first, surname = s:match("^([^ %-]+)%-([^ %-]+)$")
  if first then return first .. " " .. surname end
  return s
end

local function cut(s, max)  -- by character, never inside one
  local out, n = {}, 0
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    n = n + 1
    if n > max then break end
    out[n] = ch
  end
  return table.concat(out)
end

function T.Roles(tank, healer, damage)
  return (tank and "T" or "") .. (healer and "H" or "") .. (damage and "D" or "")
end

function T.Level(ilvl)  -- whole number, or nil when unknown
  ilvl = tonumber(ilvl)
  if ilvl and ilvl > 0 then return math.floor(ilvl + 0.5) end
end

local function tbl(t, key) return type(t) == "table" and type(t[key]) == "table" and t[key] or {} end
local function anyTicked(t)
  for _, on in pairs(t) do if on == true then return true end end
end

-- Does a single player pass the filters LFG Forever saved at its last search? Nothing ticked is no filter, a level of 0
-- is no limit, and what cannot be read (nil) keeps the player. p: {roles, class, level, style}; roles nil = not readable
function T.Wanted(filters, p)
  local roles, classes = tbl(filters, "playerRoles"), tbl(filters, "playerClasses")
  local levels, styles = tbl(filters, "playerLevels"), tbl(filters, "playstyles")
  if p.roles and (roles.tank == true or roles.healer == true or roles.dps == true) and not (
      (roles.tank == true and p.roles:find("T")) or (roles.healer == true and p.roles:find("H"))
      or (roles.dps == true and p.roles:find("D"))) then
    return false
  end
  if p.class and anyTicked(classes) and classes[p.class] ~= true then return false end
  local min, max = tonumber(levels.min) or 0, tonumber(levels.max) or 0
  if p.level and ((min > 0 and p.level < min) or (max > 0 and p.level > max)) then return false end
  if p.style and anyTicked(styles) and styles[p.style] ~= true then return false end
  return true
end

-- the LFG Forever filters for players that are set but not applied here, in words
function T.NotFollowed(filters)
  local out = {}
  local far = type(filters) == "table" and filters.dungeonDistance
  if far == "near" or far == "within3" or far == "continent" then out[#out + 1] = "dungeon distance" end
  if tbl(filters, "playerFilters").noBossesDefeated == true then out[#out + 1] = "no bosses defeated" end
  if #out > 0 then return "LFG Forever filter not applied: " .. table.concat(out, ", ") end
end

local function bareName(s) return (tostring(s or ""):lower():gsub("^the ", ""):gsub("[^%w]", "")) end

T.ZONES = { "The Barrow Deeps", "Hyjal Summit", "Onyxia's Lair" }  -- Recruit's zone list, as the website titles its texts

-- "The Barrow Deeps, Raid 1" -> "The Barrow Deeps", spelled as in ZONES when it is one of them; nil without a title
function T.ZoneOf(title)
  local name = title and (title:match("^(.-), Raid") or title)
  if not name or bareName(name) == "" then return nil end
  for _, zone in ipairs(T.ZONES) do
    if bareName(zone) == bareName(name) then return zone end
  end
  return name
end

-- The game's activities for the raid the website names ("The Barrow Deeps, Raid 1"): the same name whatever the case, a leading "the" and the
-- punctuation. list: {id, category, fullName, shortName}. -> the ids, their category (that of the first match), its name in the game; nil
function T.RaidIds(title, list)
  local want = title and bareName(title:match("^(.-), Raid") or title)
  if not want or want == "" then return nil end
  local ids, category, name = {}, nil, nil
  for _, a in ipairs(list) do
    if (bareName(a.fullName) == want or bareName(a.shortName) == want) and (not category or a.category == category) then
      category, name = a.category, name or a.fullName or a.shortName
      ids[#ids + 1] = a.id
    end
  end
  if category then return ids, category, name end
end

-- rows: {name, class, ilvl, roles, where}; a row without a name is left out
function T.Export(rows)
  local out = { "SP1" }
  for _, r in ipairs(rows) do
    local name = T.Name(r.name)
    if name ~= "" then
      out[#out + 1] = table.concat({ name, T.Clean(r.class), tostring(T.Level(r.ilvl) or ""), r.roles or "", r.where }, ";")
    end
  end
  return table.concat(out, "\n")
end

-- non-blank lines of a paste, without a BOM
local function lines(s)
  local out = {}
  for l in tostring(s or ""):gsub("^\239\187\191", ""):gmatch("[^\r\n]+") do
    if T.Clean(l) ~= "" then out[#out + 1] = l end
  end
  return out
end

local function fields(l)
  local out = {}
  for f in (l .. ";"):gmatch("([^;]*);") do out[#out + 1] = f end
  return out
end

T.Lines, T.Fields = lines, fields

-- one paste may hold both: the results part and the scores part, each from its own header line on; nil when absent
function T.Split(s)
  local part, at = {}
  for _, l in ipairs(lines(s)) do
    at = T.Clean(l:match("^[^;]*")):match("^SP[RW]1$") or at
    if not at then return end
    part[at] = (part[at] and part[at] .. "\n" or "") .. l
  end
  return part.SPR1, part.SPW1
end

-- the first words of the lines of the website's parts, to tell a line that stands in the wrong part
local RAIDKIND, LOOTKIND = {}, {}
for k in ("R P N A B V Y W J M G"):gmatch("%a") do RAIDKIND[k] = true end
for k in ("base timer pug ranks tier price item alt crafter rankgroup recipe rule de lead ep night wish E"):gmatch("%a+") do LOOTKIND[k] = true end

-- false for a text that was not copied whole: something stands before its first part, or a part has lost its first line, so that its lines
-- stand in the part before. A line nobody knows is no sign of it (a newer website), nor is a text with nothing of the website in it.
-- A cut in the middle or at the end of a part looks whole here
function T.Whole(s)
  local part, before, ours = nil, false, false
  for _, l in ipairs(lines(s)) do
    local head = l:match("^%s*(SP%u%d)")
    if head then
      part, ours = head, true
    else
      local f = fields(l)
      local k, two = T.Clean(f[1]), T.Clean(f[2])
      local score = k == "open" or #f == 5 and (k == "T" or k == "H" or k == "M" or k == "R") and two:match("^%u+$") and tonumber(f[4])
        or k == "N" and (two == "1" or two == "2") and #f >= 4
      local raid, loot = not score and #f > 1 and RAIDKIND[k], #f > 1 and LOOTKIND[k]
      local result = (#f == 3 or #f == 6 or #f == 7) and STATUS[two]
      -- a gear check, whatever the name typed by hand: "night", "price" or "R" is a player there
      if result and (part == "SPR1" or not part) then score, raid, loot = false, false, false end
      result = result and not raid and not loot
      -- a score line the reader cannot take is counted by it, not a sign of a cut: the scores' own first words
      if part == "SPW1" and (k == "N" and two:match("^%d+$") or (k == "T" or k == "H" or k == "M" or k == "R") and two:match("^%u+$")) then raid = false end
      if score or raid or loot or result then
        ours = true
        if part == "SPC1" and (loot or score or result) or part == "SPL1" and (raid or score or result)
          or part == "SPR1" and (loot or raid or score) or part == "SPW1" and (loot or raid or result) then
          return false
        end
      end
      if not part then before = true end
    end
  end
  return not (before and ours)
end
T.NOTWHOLE = "this text is not whole, its first part is damaged. Copy it again on the website"

-- which kind of paste: "SPR1", "SPW1" or nil
function T.Kind(s)
  local first = lines(s)[1]
  local head = first and T.Clean(fields(first)[1])
  if head == "SPR1" or head == "SPW1" then return head end
end

-- "1=252561,2=18723" -> {252561, 18723}; nil when empty, and nil plus true when any part is broken
local function itemIds(s)
  s = T.Clean(s)
  if s == "" then return nil end
  local ids = {}
  for part in (s .. ","):gmatch("([^,]*),") do
    local id = part:match("^ ?%d+=(%d+) ?$")
    if not id then return nil, true end
    ids[#ids + 1] = tonumber(id)
  end
  return ids
end

-- returns {name = {status, text, gear, bis, items, spec}}, count read, count of lines not read,
-- count of broken item lists; nil for a wrong header
function T.Parse(s)
  if T.Kind(s) ~= "SPR1" then return nil end
  local all = lines(s)
  local results, read, bad, badItems = {}, 0, 0, 0
  for i = 2, #all do
    local f = fields(all[i])
    local name, status = T.Name(f[1]), T.Clean(f[2])
    if (#f == 3 or #f == 6 or #f == 7) and name ~= "" and STATUS[status] then
      if not results[name] then read = read + 1 end
      local items, broken = itemIds(f[6])
      if broken then badItems = badItems + 1 end
      results[name] = { status = status, text = cut(T.Clean(f[3]), 80), items = items,
        gear = tonumber(T.Clean(f[4]):match("^%d+$")), bis = T.Clean(f[5]):match("^%d+/%d+$"),
        spec = T.Clean(f[7]):match("^%a+$") }
    else
      bad = bad + 1
    end
  end
  return results, read, bad, badItems
end

-- mean item level of the ids by the game's own levelOf(id); nil unless every one is known
function T.ItemLevel(ids, levelOf)
  if not ids or #ids == 0 then return nil end
  local sum, unknown = 0, false
  for _, id in ipairs(ids) do  -- ask for every id, so that all of them start loading at once
    local level = levelOf(id)
    if level then sum = sum + level else unknown = true end
  end
  if not unknown then return T.Level(sum / #ids) end
end

local ROLES = { T = true, H = true, M = true, R = true }

-- one "open" line or score line, from field `at` on, into list = {rows, open}; false when it is wrong
local function scoreLine(list, f, at)
  if T.Clean(f[at]) == "open" then
    local open, good = { T = 0, H = 0, M = 0, R = 0 }, true
    for k = at + 1, #f do
      local role, n = T.Clean(f[k]):match("^([THMR])=(%d+)$")
      if role then open[role] = tonumber(n) else good = false end
    end
    return good, open
  end
  local role, class, spec = T.Clean(f[at]), T.Clean(f[at + 1]), T.Clean(f[at + 2])
  local score = tonumber(T.Clean(f[at + 3]):match("^%d+$"))
  if #f ~= at + 4 or not ROLES[role] or class == "" or spec == "" or not score or score > 100 then return false end
  list.rows[#list.rows + 1] = { role = role, class = class, spec = spec, score = score, why = cut(T.Clean(f[at + 4]), 60) }
  return true
end

-- {title, rows = {{role, class, spec, score, why}}, open = {T=n ...} or nil, raids = {[1] = {rows, open}, [2] = ...}}, lines
-- not read. The "N;<raid>;" lines are one raid's own list; raids is nil unless both raids have their open line
function T.ParseWeights(s)
  if T.Kind(s) ~= "SPW1" then return nil end
  local all = lines(s)
  local out, bad = { title = T.Clean(fields(all[1])[2]), rows = {} }, 0
  local raids = { { rows = {} }, { rows = {} } }
  for i = 2, #all do
    local f = fields(all[i])
    local list, at = out, 1
    if T.Clean(f[1]) == "N" then
      list, at = raids[({ ["1"] = 1, ["2"] = 2 })[T.Clean(f[2])] or 0], 3
    end
    if not list then
      bad = bad + 1
    else
      local good, open = scoreLine(list, f, at)
      -- the combined open line keeps its readable parts, as ever; a raid's is taken whole or not at all
      if open and (good or list == out) then list.open = open end
      if not good then
        local parts = 0
        if open and list == out then
          for k = 2, #f do
            if not T.Clean(f[k]):match("^[THMR]=%d+$") then parts = parts + 1 end
          end
        end
        bad = bad + math.max(parts, 1)
      end
    end
  end
  if raids[1].open and raids[2].open then out.raids = raids end
  return out, bad
end

local function key(spec) return (tostring(spec):lower():gsub(" ", "")) end

-- the groups' line "SPN1": who fills which place, and every class and spec scored for it. Rows parted by "|" (an edit box may
-- double it: empty parts are nothing). -> {title, lists = {[n] = {rows}}, who = {name = {role, list}}, open = {{raid, role, list, count}}}, rows dropped
local SIDES = { T = true, H = true, M = true, R = true, MR = true }
function T.ParseNeeds(line)
  local out, bad = { lists = {}, who = {}, open = {} }, 0
  for part in tostring(line):gmatch("[^|]+") do
    local f = fields(part)
    local kind, good = T.Clean(f[1]), true
    if kind == "SPN1" then
      out.title = T.Clean(f[2])
    elseif kind == "S" then
      local n = tonumber(f[2])
      local list = n and (out.lists[n] or { rows = {} })
      good = list and T.Clean(f[3]) ~= "open" and scoreLine(list, f, 3)
      if good then out.lists[n] = list end
    elseif kind == "Q" then
      local name, role = T.Name(f[2]), T.Clean(f[3])
      good = name ~= "" and SIDES[role]
      if good then out.who[name] = { role = role, list = tonumber(f[4]) } end
    elseif kind == "O" then
      local raid, role, list, count = tonumber(f[2]), T.Clean(f[3]), tonumber(f[4]), tonumber(f[5])
      good = raid and SIDES[role] and list and count
      if good then out.open[#out.open + 1] = { raid = raid, role = role, list = list, count = count } end
    end  -- a row of a newer website says nothing here
    if not good then bad = bad + 1 end
  end
  return out, bad
end

-- classes with one role only: a joined player of one needs no question
local ONLY = { HUNTER = "R", MAGE = "R", WARLOCK = "R", ROGUE = "M" }
local KINDS = { "T", "H", "M", "R" }
local function holds(role, r) return role == r or role == "MR" and (r == "M" or r == "R") end

-- needs: T.ParseNeeds; raid: the groups' raid; here: who of it is in your group (Raid.lua R.Here); roles: {name = {role, spec}} of
-- tonight's "Add as pug?" answers; any: a damage place of one side takes both; me: your name.
-- -> {title, rows, open (nil when nothing is open), needs = {missing = names, unfilled, want = {role = places}, sides, complete, replaced, noRole, alone}}
function T.Needs(needs, raid, here, roles, any, me)
  local n = { missing = {}, unfilled = 0, want = { T = 0, H = 0, M = 0, R = 0, MR = 0 }, noRole = 0, closed = 0, alone = true }
  for _, h in ipairs(here.here) do
    if h.char ~= me then n.alone = false end
  end
  local places, all = {}, {}  -- the places left open; every list of this raid
  local function place(role, list, name)
    local damage = role == "M" or role == "R" or role == "MR"
    places[#places + 1] = { role = any and damage and "MR" or role, side = role == "M" or role == "R", list = needs.lists[list], name = name }
  end
  for _, p in ipairs(here.missing) do
    local q = needs.who[p.name]
    place(q and q.role or (p.role == "T" or p.role == "H") and p.role or "MR", q and q.list, p.name)
  end
  for _, p in ipairs(raid.players) do
    local q = needs.who[p.name]
    if q and needs.lists[q.list] then all[#all + 1] = needs.lists[q.list] end
  end
  for _, o in ipairs(needs.open) do
    if o.raid == raid.no then
      for _ = 1, o.count do place(o.role, o.list) end
      if needs.lists[o.list] then all[#all + 1] = needs.lists[o.list] end
    end
  end
  -- whoever is in the group without a place in the raid closes the one of their role that they fit best
  for _, group in ipairs({ here.extra, here.bench }) do
    for _, p in ipairs(group) do
      local known = roles and roles[p.name]
      local q = needs.who[p.name] or needs.who[raid.alts[p.name] or ""]
      local role = known and known.role or q and q.role ~= "MR" and q.role or ONLY[p.class] or q and q.role
      if not role then
        n.noRole = n.noRole + 1
      else
        local spec, at, top = known and known.spec or p.spec, nil, -2
        for i, pl in ipairs(places) do
          if role == "MR" and (pl.role == "M" or pl.role == "R" or pl.role == "MR") or role ~= "MR" and holds(pl.role, role) then
            local score = -1
            for _, w in ipairs(pl.list and pl.list.rows or {}) do
              if w.class == p.class and holds(role, w.role) and (not spec or key(spec) == key(w.spec)) then score = math.max(score, w.score) end
            end
            if score > top then at, top = i, score end
          end
        end
        if at then
          table.remove(places, at)
          n.closed = n.closed + 1
        end
      end
    end
  end

  local out, seen = { title = needs.title or "", rows = {}, needs = n }, {}
  local function add(list, want)
    for _, w in ipairs(list and list.rows or {}) do
      if want(w.role) then
        local k = w.role .. w.class .. w.spec
        local i = seen[k]
        if not i then
          seen[k], out.rows[#out.rows + 1] = #out.rows + 1, w
        elseif w.score > out.rows[i].score then
          out.rows[i] = w
        end
      end
    end
  end
  if #places == 0 then  -- everybody, best first: no open places, so nobody is without one
    n.complete, n.replaced = true, #here.missing > 0
    for _, list in ipairs(all) do add(list, function() return true end) end
    return out
  end
  out.open = { T = 0, H = 0, M = 0, R = 0 }
  for _, pl in ipairs(places) do
    n.want[pl.role] = n.want[pl.role] + 1
    n.sides = n.sides or pl.side
    if pl.name then n.missing[#n.missing + 1] = pl.name else n.unfilled = n.unfilled + 1 end
    for _, r in ipairs(KINDS) do
      if holds(pl.role, r) then out.open[r] = out.open[r] + 1 end
    end
    add(pl.list, function(r) return holds(pl.role, r) end)
  end
  -- the rows of filled roles too: who only fits those is "without an open place"
  for _, list in ipairs(all) do add(list, function(r) return out.open[r] == 0 end) end
  return out
end

local function listed(words)
  if #words < 2 then return words[1] or "" end
  return table.concat(words, ", ", 1, #words - 1) .. " and " .. words[#words]
end
local CALLED = { T = { "tank", "tanks" }, H = { "healer", "healers" }, M = { "melee", "melee" }, R = { "ranged", "ranged" },
  MR = { "damage dealer (melee or ranged)", "damage dealers (melee or ranged)" } }

-- line 1 of Recruit for T.Needs' answer. two: the groups hold two raids; fits(words): short enough for the line
function T.NeedsWords(n, raid, two, fits)
  if n.complete then
    return "Raid " .. raid .. " is complete: " .. (n.replaced and "every place is filled" or "nobody is missing") .. ". The list looks ahead."
  end
  if n.alone and n.closed == 0 then return "Nobody of Raid " .. raid .. " is with you yet: every place counts as open." end
  local want = {}
  for _, r in ipairs({ "T", "H", "M", "R", "MR" }) do
    local k = n.want[r]
    if k > 0 then want[#want + 1] = k .. " " .. CALLED[r][k == 1 and 1 or 2] end
  end
  local names, m, u = n.missing, #n.missing, n.unfilled
  local head = (two and "Raid " .. raid .. ": " or "") .. "Looking for " .. listed(want)
  local function words(who)
    local tail = {}
    if m > 0 then tail[1] = who end
    if u > 0 then tail[#tail + 1] = u .. (u == 1 and " place in the groups is open" or " places in the groups are open") end
    return head .. ": " .. table.concat(tail, ", ") .. "."
  end
  local line = words(listed(names) .. (m == 1 and " is missing" or " are missing"))
  if not fits(line) and m > 2 then line = words(names[1] .. ", " .. names[2] .. " and " .. (m - 2) .. " more are missing") end
  if not fits(line) and m > 0 then line = words(m .. (m == 1 and " player is missing" or " players are missing")) end
  if not fits(line) then line = head .. "." end  -- what is looked for matters most
  return line
end

-- "BeastMastery" -> "Beast Mastery"
function T.SpecWords(spec) return spec and (spec:gsub("(%l)(%u)", "%1 %2")) end

-- score for a class, a spec (nil when unknown: then the best of the class) and offered roles "THD"
-- (D is melee or ranged). A row with an open place beats a higher one without.
-- Returns score, why, open; nil when nothing on the list fits.
function T.Fit(weights, class, spec, roles)
  if not (weights and class and roles) then return nil end
  local best, bestOpen
  for _, w in ipairs(weights.rows) do
    local offered = (w.role == "M" or w.role == "R") and "D" or w.role
    if w.class == class and roles:find(offered, 1, true) and (not spec or spec == "" or key(spec) == key(w.spec)) then
      local open = not weights.open or (weights.open[w.role] or 0) > 0
      if not best or (open and not bestOpen) or (open == bestOpen and w.score > best.score) then
        best, bestOpen = w, open
      end
    end
  end
  if best then return best.score, best.why, bestOpen end
end

-- fit x gear percent, gear capped at 110 and counted as 80 when unknown
local function worth(p)
  if not p.fit then return -1 end
  return p.fit * math.min(p.gear or 80, 110) / 100
end

-- sets fit, why, open on each {name, class, spec, roles, gear} and sorts: open places first, then worth.
-- Nobody is left out; without weights the order stays.
function T.Rank(players, weights)
  for i, p in ipairs(players) do
    p.fit, p.why, p.open = T.Fit(weights, p.class, p.spec, p.roles)
    p.order = i
  end
  if weights then
    table.sort(players, function(a, b)
      local x, y = a.open and 1 or 0, b.open and 1 or 0
      if x ~= y then return x > y end
      x, y = worth(a), worth(b)
      if x ~= y then return x > y end
      return a.order < b.order
    end)
  end
  return players
end

-- true when a ranked player surely fits no open place; false while anything about them is unknown
function T.NoPlace(p, weights)
  if not (weights and weights.open and p.class) or p.open or (p.roles or "") == "" then return false end
  for _, w in ipairs(weights.rows) do
    if w.class == p.class and (not p.spec or p.spec == "" or key(w.spec) == key(p.spec)) then return true end
  end
  return false
end

-- the tooltip line; nil when neither is known
function T.Tip(gear, bis, fit)
  local out = {}
  if gear then out[#out + 1] = "gear " .. gear .. "%" end
  if bis then out[#out + 1] = "BiS " .. bis end
  if fit then out[#out + 1] = "fit " .. fit end
  if #out > 0 then return "Slow Patrol: " .. table.concat(out, ", ") end
end

function T.Prune(results, now)
  for name, r in pairs(results) do
    if type(r) ~= "table" or type(r.at) ~= "number" or now - r.at > WEEK then results[name] = nil end
  end
end

-- true / false from an item link; nil (unknown) without one
function T.MissingEnchant(link)
  local id, enchant = tostring(link or ""):match("item:(%d+):?(%d*)")
  if not id then return nil end
  return enchant == "" or tonumber(enchant) == 0
end

function T.Gear(missing, empty)
  local out = {}
  if missing > 0 then out[#out + 1] = missing .. (missing == 1 and " enchant missing" or " enchants missing") end
  if empty > 0 then out[#out + 1] = empty .. (empty == 1 and " empty slot" or " empty slots") end
  if #out == 0 then return "ok", "nothing missing" end
  return "look", table.concat(out, ", ")
end

-- what a row says: the website's text wins, inspect fills in when it gave none
function T.Shown(web, seen)
  if web and web.text ~= "" then return web.status, web.text end
  if seen and seen.text then return web and web.status == "look" and "look" or seen.status, seen.text end
  if web then return web.status, web.status end
  return nil, ""
end

-- What a pasted text would bring in, told before the press: nothing is saved, sent or stopped by looking. Here and not in a file
-- of its own: who updates with the game open gets no new file from /reload
do
local P = {}
if ns then ns.Paste = P end

local function count(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

local NOLEAD = "Groups and scores not kept: the website does not mark you Raid leader"
local ONLYWISH = "Cannot import: only your own wish list is taken here. Copy for the addon on Your page of the website."

-- neither officer nor raid leader: their Import takes their own wish list and nothing else. Who leads is what the pages go by
-- (the website's list, else raid assist or "Always"); a list of raid leaders in the text itself counts first
function P.Raider(lead)
  local V, U = ns.LootVote, ns.UI
  local r = U.Try(ns.Hub, "Roles")
  if not r then
    local me = U.Try(V, "Me")
    r = { officer = U.Try(V, "Officer", me), lead = U.Try(V, "Lead", me) ~= false }
  end
  if lead == nil then lead = r.lead end
  return not (lead or r.officer)
end

-- -> may it be imported, and the line under the box. The line begins with what it is, so it never hangs on its colour
function P.Judge(text)
  local V, Raid, Text = ns.LootVote, ns.Raid, T
  if (text or ""):match("^%s*$") then return false, "Nothing to import yet: paste a text from the website." end
  if ns.practice then  -- a practice scenario takes the codes it made itself, into the pretend record
    local ok, words = ns.UI.Try(ns, "PracticeImport", text)
    if words then return ok, words end
    return false, "Cannot import: practice is on. Stop practice first."
  end
  if V and V.testing and V.fake then return false, "Cannot import: the tutorial is on. Close it first." end
  local restart = "Cannot import: restart the game to finish the update."  -- /reload brings no new file
  if not ns.Code and text:match("^%s*!SP%d+!") or not ns.Wish and text:match("^%s*SPB1;") then return false, restart end
  local inner, broken
  if ns.Code then inner, broken = ns.Code.Open(text) end
  if inner == false then return false, "Cannot import: " .. broken end
  local coded = inner ~= nil
  text = inner or text
  if not ns.Wish and text:match("^%s*SPB1;") then return false, restart end
  local name, list = ns.UI.Try(V, "JudgeWish", text, coded)
  if name == false then return false, "Cannot import: " .. list end
  if name then
    local words = "Comes in: your wish list, " .. count(ns.Wish.Count(list), "item") .. "."
    local mine = ns.UI.Try(V, "MyWish")
    if not (mine and list.at < mine.at) then return true, words end
    return true, "Warning: This code is older than yours. " .. words, "this code is older than yours"
  end
  if not Text.Whole(text) then return false, "Cannot import: " .. Text.NOTWHOLE .. "." end
  local loot, rest = nil, text
  if V then loot, rest = ns.UI.Try(V, "Preview", text, coded) end
  rest = rest or text
  local me = ns.UI.Try(V, "Me")
  local named  -- what the list of raid leaders would say after this text; nil: no list
  if loot and not loot.noguild then named = loot.lead end
  local lead = named
  if lead == nil then lead = ns.UI.Try(V, "Lead", me) end
  if P.Raider(named) then return false, ONLYWISH end  -- so a new raid leader's first paste counts
  local groups, skipped
  if Raid then groups, skipped = ns.UI.Try(Raid, "Parse", rest) end
  local players = 0  -- counted here: an older Raid.lua has no R.Count
  for _, raid in ipairs(groups and groups.raids or {}) do players = players + #raid.players end
  if players == 0 then groups = nil end
  local cut = not groups and ("\n" .. rest):find("\n%s*SPC1;") ~= nil  -- the groups' first line, and no player under it
  local results, weights
  if not groups then results, weights = Text.Split(rest) end
  local comes, warns, unsaid = {}, {}, {}  -- unsaid: warnings the message after the press would not carry
  local function lost(words) warns[#warns + 1], unsaid[#unsaid + 1] = words, words end
  if cut then lost("the groups are cut off: copy them again on the website") end
  if lead == false and (groups or results or weights) then
    warns[#warns + 1] = NOLEAD
  elseif groups then
    comes[#comes + 1] = "raid groups for " .. count(players, "player")
    if skipped > 0 then warns[#warns + 1] = count(skipped, "line") .. " cannot be read" end
    local mine = ns.UI.Try(Raid, "Made")  -- an older Raid.lua has none
    if mine and (groups.made or 0) < mine then lost("these groups are older than yours") end
  else
    local bad = 0
    if results then
      local _, read, notRead = Text.Parse(results)
      if read then comes[#comes + 1], bad = count(read, "gear check"), bad + notRead end
    end
    if weights then
      local w, notRead = Text.ParseWeights(weights)
      if w then comes[#comes + 1], bad = count(#w.rows, "score"), bad + notRead end
    end
    if bad > 0 then warns[#warns + 1] = count(bad, "line") .. " cannot be read" end
  end
  if loot then
    if loot.noguild then
      warns[#warns + 1] = "loot not read: this character is not in a guild"
    elseif loot.empty then
      lost("the loot part is cut off or damaged: copy it again on the website")
    else
      comes[#comes + 1] = "loot prices and points"
      if loot.older then warns[#warns + 1] = "your prices and tiers are newer, those stay" end
      if loot.bad > 0 then warns[#warns + 1] = count(loot.bad, "loot line") .. " cannot be read" end
    end
  end
  local why = table.concat(warns, "; ")
  if #comes == 0 then
    if why == "" then why = "not a text of the website. Copy it there with Copy for the addon" end
    return false, "Cannot import: " .. why .. "."
  end
  local words = "Comes in: " .. table.concat(comes, ", ") .. "."
  if why ~= "" then return true, "Warning: " .. why:sub(1, 1):upper() .. why:sub(2) .. ". " .. words, table.concat(unsaid, "; ") end
  return true, words
end
end

return T
