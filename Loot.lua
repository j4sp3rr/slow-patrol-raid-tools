-- Loot and EPGP, logic only: no WoW calls, so tests/test_addon_loot.py can run it.
-- Tiers, prices, points and messages.
local _, ns = ...
local L = {}
if ns then ns.Loot = L end

local floor = math.floor

-- ---------------------------------------------------------------- tiers and prices

L.TIERS = {
  { key = "bis", label = "BiS", pct = 100, mode = "priority" },
  { key = "major", label = "Major", pct = 50, mode = "priority" },
  { key = "minor", label = "Minor", pct = 0, mode = "roll" },
  { key = "os", label = "Off spec", pct = 0, mode = "roll" },
}
L.SLOTS = { two_hand = 200, head = 100, chest = 100, legs = 100, one_hand = 100, shield = 100, off_hand = 100, trinket = 100,
  shoulders = 75, hands = 75, waist = 75, feet = 75, neck = 50, back = 50, wrist = 50, ring = 50, ranged = 50, ranged_hunter = 200 }
L.BASE, L.SECS = 200, 30

-- recipes and filters. A profession is the game's recipe subclass (item class 9)
L.PROFESSIONS = { "Leatherworking", "Tailoring", "Engineering", "Blacksmithing", "Cooking", "Alchemy", "First Aid", "Enchanting" }
L.RECIPE = { gp = 0, by = "roll" }
L.LEFT = { known = true, low = true, none = true, spec = true, class = true, set = true }  -- the outcomes that leave a player out

function L.RecipeTiers(recipe)
  return { { key = "need", label = "Need", pct = 100, mode = (recipe or L.RECIPE).by == "priority" and "priority" or "roll" } }
end

-- what nobody can wear: one answer besides Pass, the highest roll wins, no GP
function L.RollTiers() return { { key = "roll", label = "Roll", pct = 0, mode = "roll" } } end
function L.Sole(key) return key == "need" or key == "roll" end  -- the one answer of a recipe or of such an item: 1-100, main spec to a pug
-- the set tokens: three per place, one per group of classes. Never Roll or Pass, whether the website sends their price or not
L.TOKENS = {}
for _, first in ipairs({ 279024, 279028, 279031, 279034, 279037, 279040 }) do
  for id = first, first + 2 do L.TOKENS[id] = true end
end

-- "never" | "always" | nil: the officers' rule that wins for this item and class. it: {id, class, sub, loc}.
-- The item beats its type or profession, that beats the slot; then named classes beat everybody; then "never" wins
local DEPTH = { item = 1, type = 2, recipe = 2, slot = 3 }
function L.Rule(rules, it, class)
  local best, dir
  for _, r in ipairs(rules or {}) do
    local v, hit = r.value, false
    if r.what == "item" then hit = tonumber(v) == it.id
    elseif r.what == "type" then hit = it.class ~= nil and it.sub ~= nil and v == it.class .. "." .. it.sub
    elseif r.what == "slot" then hit = v == it.loc
    elseif r.what == "recipe" then hit = it.class == 9 and tonumber(v) == it.sub end
    if hit and (not r.who or class and r.who[class]) then
      local score = DEPTH[r.what] * 2 + (r.who and 0 or 1)
      if not best or score < best or score == best and r.dir == "never" then best, dir = score, r.dir end
    end
  end
  return dir
end

-- what the player's own addon could read about a recipe -> can | known | low | none | spec | unknown. Unknown never blocks.
-- f: known ("Already known"), need (skill), has (has the profession; nil: not known), have (own skill), red (the game marks the
-- skill line as not met; nil: not read), spec (the specialisation asked for, when the game marks it as not met)
function L.CheckRecipe(f)
  if f.known then return "known" end
  if not f.need or f.red == nil then return "unknown" end
  if f.has == false then return f.red and "none" or "unknown" end
  if not (f.has and f.have) then return "unknown" end
  if (f.have < f.need) ~= f.red then return "unknown" end  -- the number and the game's red line disagree
  if f.red then return "low" end
  return f.spec and "spec" or "can"
end

local SLOT_OF = {  -- the game's equip location -> the price table's slot
  INVTYPE_2HWEAPON = "two_hand", INVTYPE_HEAD = "head", INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_LEGS = "legs",
  INVTYPE_WEAPON = "one_hand", INVTYPE_WEAPONMAINHAND = "one_hand", INVTYPE_WEAPONOFFHAND = "one_hand", INVTYPE_SHIELD = "shield",
  INVTYPE_HOLDABLE = "off_hand", INVTYPE_TRINKET = "trinket", INVTYPE_SHOULDER = "shoulders", INVTYPE_HAND = "hands",
  INVTYPE_WAIST = "waist", INVTYPE_FEET = "feet", INVTYPE_NECK = "neck", INVTYPE_CLOAK = "back", INVTYPE_WRIST = "wrist",
  INVTYPE_FINGER = "ring", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged", INVTYPE_THROWN = "ranged", INVTYPE_RELIC = "ranged",
}
L.SLOT_WORDS = { two_hand = "Two-hand", head = "Head", chest = "Chest", legs = "Legs", one_hand = "One-hand", shield = "Shield",
  off_hand = "Off-hand", trinket = "Trinket", shoulders = "Shoulders", hands = "Hands", waist = "Waist", feet = "Feet", neck = "Neck",
  back = "Back", wrist = "Wrist", ring = "Ring", ranged = "Ranged" }

function L.SlotOf(equipLoc) return SLOT_OF[equipLoc or ""] end

-- the full price; nil when unknown (a tier token the website gave no price for). A price per item wins over the slot's.
function L.Price(set, itemId, equipLoc, class)
  local own = set and set.items and set.items[itemId]
  if own then return own end
  local slot = L.SlotOf(equipLoc)
  if not slot then return nil end
  if slot == "ranged" and class == "HUNTER" and equipLoc ~= "INVTYPE_RELIC" then slot = "ranged_hunter" end
  return set and set.slots and set.slots[slot] or L.SLOTS[slot]
end

function L.Cost(price, pct) return floor((price * pct + 50) / 100) end  -- whole GP, half up, as the website does

function L.Tier(tiers, key)
  for i, t in ipairs(tiers) do
    if t.key == key then return t, i end
  end
end

-- ---------------------------------------------------------------- entries (protocol section 1)

local KINDS = { ep = true, gp = true, decay = true, fix = true, undo = true, import = true }
local WHY = { on_time = true, tick = true, boss = true, standby = true, award = true, officer = true, token = true, mistake = true,
  disenchant = true, import = true, cleared = true, stopped = true }
-- the counting officer's answer to "Did you clear everything?": an entry of 0 EP for the website, never shown as points
L.ANSWERS = { cleared = true, stopped = true }
local NUMBERS = { t = true, ep = true, gp = true, item = true, pct = true, base = true }
local WORDS = { id = true, kind = true, who = true, night = true, name = true, tier = true, why = true, ref = true, sig = true }
-- the reasons a player may see and an officer may pick in the game; free text is added on the website only
L.REASONS = { { "officer", "officer decision" }, { "token", "tier token" }, { "mistake", "mistake fixed" } }
-- for picking someone else; "cannot use it" travels as an officer's decision, a code older addons know
L.PICK_REASONS = { L.REASONS[1], L.REASONS[2], L.REASONS[3], { "officer", "cannot use it" } }

local function escape(s) return (tostring(s):gsub("[%%\t\r\n;|=]", function(c) return ("%%%02X"):format(c:byte()) end)) end
local function unescape(s) return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end

-- key=value joined by sep, keys sorted, absent fields left out: with "\n" the canonical form for signing
function L.Encode(e, sep)
  local keys, out = {}, {}
  for k in pairs(e) do
    if NUMBERS[k] or WORDS[k] or k == "pug" then keys[#keys + 1] = k end
  end
  table.sort(keys)
  for i, k in ipairs(keys) do out[i] = k .. "=" .. escape(e[k]) end
  return table.concat(out, sep)
end

-- nil for anything that is not an entry; fields that are not of the protocol (a note, say) are never kept
function L.Decode(s, sep)
  local e = {}
  for part in (s .. sep):gmatch("(.-)%" .. sep) do
    local k, v = part:match("^([%a_]+)=(.*)$")
    if k then
      v = unescape(v)
      if NUMBERS[k] then
        v = tonumber(v)
        if not v or v ~= floor(v) then return nil end
        e[k] = v
      elseif k == "pug" then
        e.pug = (v == "true" or v == "1") or nil
      elseif WORDS[k] then
        e[k] = v
      end
    end
  end
  if not (e.id and e.id ~= "" and e.t and KINDS[e.kind]) then return nil end
  if e.why and not WHY[e.why] then e.why = nil end
  if e.kind == "decay" and not e.pct then return nil end
  return e
end

function L.Seq(id)
  local author, n = tostring(id):match("^(.+):(%d+)$")
  if author then return author, tonumber(n) end
end

function L.NextSeq(entries, author)
  local most = 0
  for id in pairs(entries) do
    local a, n = L.Seq(id)
    if a == author and n > most then most = n end
  end
  return most + 1
end

-- author -> how far this copy goes without a gap
function L.Frontier(entries)
  local have, out = {}, {}
  for id in pairs(entries) do
    local a, n = L.Seq(id)
    if a then
      have[a] = have[a] or {}
      have[a][n] = true
    end
  end
  for a, ns_ in pairs(have) do
    local n = 0
    while ns_[n + 1] do n = n + 1 end
    if n > 0 then out[a] = n end
  end
  return out
end

-- what theirs has that mine has not: {{author, from, to}}, by author
function L.Missing(mine, theirs)
  local out = {}
  for a, n in pairs(theirs) do
    if n > (mine[a] or 0) then out[#out + 1] = { a, (mine[a] or 0) + 1, n } end
  end
  table.sort(out, function(x, y) return x[1] < y[1] end)
  return out
end

-- ---------------------------------------------------------------- standings (protocol section 2)

function L.Person(alts, name) return alts and alts[name] or name end

-- as the website: by time, then author, then the author's own number (site:9 before site:10)
local function sorted(entries)
  local out = {}
  for _, e in pairs(entries) do out[#out + 1] = e end
  table.sort(out, function(a, b)
    if a.t ~= b.t then return a.t < b.t end
    local x, m = L.Seq(a.id)
    local y, n = L.Seq(b.id)
    x, y = x or a.id, y or b.id
    if x ~= y then return x < y end
    return (m or 0) < (n or 0)
  end)
  return out
end
L.Sorted = sorted

-- what a decay takes: whole points, half up, as the website's loot.lose
local function lose(value, pct) return floor((value * pct + 50) / 100) end

-- main -> {ep, gp}. EP never below 0; GP never below the base. A pug has no points,
-- and a line with neither EP nor GP (loot rolled outside the addon) is in the log only.
function L.Standings(entries, base, alts)
  base = base or L.BASE
  local out, late = {}, L.Late(entries, alts)
  for _, e in ipairs(sorted(entries)) do
    if late[e.id] and not late[e.id].back then
      -- not counted
    elseif e.kind == "decay" then
      local floorGP = e.base or base
      for _, s in pairs(out) do
        s.ep = math.max(0, s.ep - lose(s.ep, e.pct))
        s.gp = math.max(floorGP, s.gp - lose(s.gp, e.pct))
      end
    elseif e.who and not e.pug and (e.ep or e.gp) and not L.ANSWERS[e.why] then
      local who = L.Person(alts, e.who)
      local s = out[who] or { ep = 0, gp = base }
      out[who] = s
      s.ep = math.max(0, s.ep + (e.ep or 0))
      s.gp = math.max(base, s.gp + (e.gp or 0))
    end
  end
  return out
end

-- ep, gp, pr of a character; someone without entries has 0 EP and the base GP
function L.Of(standings, name, base, alts)
  local s = standings[L.Person(alts, name)]
  local ep, gp = s and s.ep or 0, s and s.gp or base or L.BASE
  return ep, gp, ep / gp
end

function L.Ranking(standings)
  local out = {}
  for name, s in pairs(standings) do out[#out + 1] = { name = name, ep = s.ep, gp = s.gp, pr = s.ep / s.gp } end
  table.sort(out, function(a, b)
    if a.pr ~= b.pr then return a.pr > b.pr end
    return a.name < b.name
  end)
  return out
end

function L.Newest(entries)
  local t
  for _, e in pairs(entries) do
    if not t or e.t > t then t = e.t end
  end
  return t
end

-- id of an entry -> the entry that undid it
function L.Undone(entries)
  local out = L.Late(entries)
  for _, e in pairs(entries) do
    if e.kind == "undo" and e.ref then out[e.ref] = e end
  end
  return out
end

L.LATE_FROM = "2026-12-30"  -- from this raid night on, no EP tick after 23:00 counts

-- Amsterdam's clock, worked out from UTC: every PC judges a night the same, whatever its own time zone
local function days(y, m, d)  -- since 1 January 1970
  if m <= 2 then y, m = y - 1, m + 12 end
  return 365 * y + floor(y / 4) - floor(y / 100) + floor(y / 400) + floor((153 * (m - 3) + 2) / 5) + d - 719469
end

-- how far Amsterdam is ahead of UTC at t, a moment of the year y: summer time from the last Sunday of March to that of October, 01:00 UTC
local function ahead(t, y)
  local function lastSunday(m)
    local d = days(y, m, 31)
    return (d - (d + 4) % 7) * 86400 + 3600
  end
  return t >= lastSunday(3) and t < lastSunday(10) and 7200 or 3600
end

-- 23:00 in Amsterdam on the date of that night, the planned end the website sends; nil when it is no date
function L.End(night)
  local y, m, d = tostring(night):match("^(%d+)-(%d+)-(%d+)$")
  if not y then return nil end
  local noon = days(tonumber(y), tonumber(m), tonumber(d)) * 86400 + 43200
  return noon + 11 * 3600 - ahead(noon, tonumber(y))
end

-- the date in Amsterdam at t
function L.Day(t)
  local y = 1970 + floor(t / 31556952)
  if t < days(y, 1, 1) * 86400 then y = y - 1 elseif t >= days(y + 1, 1, 1) * 86400 then y = y + 1 end
  local n, m = floor((t + ahead(t, y)) / 86400), 12
  if n >= days(y + 1, 1, 1) then y, m = y + 1, 1 end
  while n < days(y, m, 1) do m = m - 1 end
  return ("%04d-%02d-%02d"):format(y, m, n - days(y, m, 1) + 1)
end

-- {id = {late = true, back = true or nil}}: ticks that do not count. An older addon still makes them and they travel as they came; the
-- website takes each back with a correction of the same player and time. back: that correction is here, so for the points both count and
-- it is never taken off twice; the night's own views leave the tick out either way. A night whose first EP came after 23:00 keeps its
-- ticks. A reversed tick is no late one: it and its reversal cancel
function L.Late(entries, alts)
  local ticks, first, back, reversed, ends = {}, {}, {}, {}, {}
  for id, e in pairs(entries) do
    local night = e.kind == "ep" and e.night
    if night and night >= L.LATE_FROM and e.who and L.Seq(id) ~= "site" then
      first[night] = math.min(first[night] or e.t, e.t)
      if ends[night] == nil then ends[night] = L.End(night) or false end
      if e.why == "tick" and ends[night] and e.t > ends[night] then ticks[#ticks + 1] = e end  -- only the late ones are sorted
    elseif e.kind == "fix" and e.ep and e.who and L.Seq(id) == "site" then  -- the website's "correction"
      local key = L.Person(alts, e.who) .. "|" .. e.t .. "|" .. e.ep
      back[key] = (back[key] or 0) + 1
    elseif e.kind == "undo" and e.ref then
      reversed[e.ref] = true
    end
  end
  table.sort(ticks, function(a, b) return a.id < b.id end)
  local out = {}
  for _, e in ipairs(ticks) do
    if not reversed[e.id] and first[e.night] <= ends[e.night] then
      local key = L.Person(alts, e.who) .. "|" .. e.t .. "|" .. -(e.ep or 0)
      local paired = (back[key] or 0) > 0 or nil  -- one correction for one tick
      if paired then back[key] = back[key] - 1 end
      out[e.id] = { late = true, back = paired }
    end
  end
  return out
end

-- the awards (charges, pug wins, imported loot), newest first
function L.Awards(entries)
  local out = {}
  for _, e in ipairs(sorted(entries)) do
    if (e.kind == "gp" or e.kind == "import") and (e.item or e.name) then table.insert(out, 1, e) end
  end
  return out
end

-- takes an award back: the GP comes back in full. why: officer, token, mistake or disenchant
function L.Undo(e, why)
  return { kind = "undo", who = e.who, ep = e.ep and -e.ep, gp = e.gp and -e.gp, ref = e.id, item = e.item, name = e.name,
    tier = e.tier, why = why, pug = e.pug, night = e.night }
end

-- ---------------------------------------------------------------- one vote on one item

function L.NewVote(o)
  o.answers, o.open, o.want = {}, true, {}  -- want: name -> the how manyeth tie roll is asked for
  return o
end

local function row(v, name)
  local r = v.answers[name]
  if not r then
    r = { name = name }
    v.answers[name] = r
  end
  return r
end

local function known(v, tier) return tier == "pass" or L.Tier(v.tiers, tier) ~= nil end

-- the raider's own answer, changeable until the vote closes
function L.Answer(v, name, tier)
  if not v.open or v.awarded or not known(v, tier) then return false end
  row(v, name).tier = tier
  return true
end

-- an officer moves an answer, at any time; a roll already made is kept
function L.SetTier(v, name, tier)
  if v.awarded or not known(v, tier) then return false end
  local r = row(v, name)
  if r.pug then return false end
  r.tier = tier
  return true
end

-- a pug's roll is their answer
function L.Answered(v)
  local n = 0
  for _, r in pairs(v.answers) do
    if r.tier then n = n + 1 end
  end
  return n
end

-- a roll from the game's roll line. Only 1-100 (main spec, ties) and 1-99 (off spec) count, the first of a player only;
-- a pug who rolls both counts as main spec; a raider who answered a priority tier rolls 1-100.
function L.Roll(v, name, result, lo, hi, pug)
  if v.awarded or lo ~= 1 or (hi ~= 100 and hi ~= 99) or result < lo or result > hi then return false end
  local r = v.answers[name]
  local tier = r and r.tier and L.Tier(v.tiers, r.tier)
  if r and r.roll then
    -- a 1-99 roll that no longer fits (a pug now rolls main spec, or a raider was moved to a priority tier) is replaced
    if not (r.range == 99 and hi == 100 and (r.pug or tier and (tier.mode == "priority" or L.Sole(tier.key)))) then
      -- a tie: the first roll stands, the new one only orders those who were equal
      if hi ~= r.range or not v.want[name] or #(r.again or {}) >= v.want[name] then return false end
      r.again = r.again or {}
      table.insert(r.again, result)
      return true
    end
    r.again = nil
  end
  if tier and (tier.mode == "priority" or L.Sole(tier.key)) and hi ~= 100 then return false end
  r = row(v, name)
  r.roll, r.range = result, hi
  if pug then r.pug, r.tier = true, hi == 100 and "ms" or "os" end
  return true
end

-- the first guess for someone who rolled without answering
function L.Guess(range) return range == 99 and "rolled 1-99: off spec?" or "rolled 1-100: main spec?" end

function L.Word(message, tiers)
  local w = tostring(message or ""):lower():match("^%s*(.-)%s*$")
  if w == "pass" then return "pass" end
  for _, t in ipairs(tiers) do
    if w == t.key or w == t.label:lower() then return t.key end
  end
end

-- pugs first, then by tier and priority, then "tier not chosen", then the passes. pr(name) -> priority
function L.Rows(v, pr)
  local out = {}
  for name, r in pairs(v.answers) do
    local _, at = L.Tier(v.tiers, r.tier)
    out[#out + 1] = { name = name, tier = r.tier, roll = r.roll, range = r.range, pug = r.pug, again = r.again,
      pr = not r.pug and pr(name) or nil, at = r.pug and 0 or r.tier == "pass" and 1000 or r.tier and at or 900 }
  end
  table.sort(out, function(a, b)
    if a.at ~= b.at then return a.at < b.at end
    if (a.pr or 0) ~= (b.pr or 0) then return (a.pr or 0) > (b.pr or 0) end
    if (a.roll or 0) ~= (b.roll or 0) then return (a.roll or 0) > (b.roll or 0) end  -- a tie shows the higher roll first
    return a.name < b.name
  end)
  return out
end

local function best(rows)
  local most, who = nil, {}
  for _, r in ipairs(rows) do
    if r.roll then
      if not most or r.roll > most then most, who = r.roll, { r } elseif r.roll == most then who[#who + 1] = r end
    end
  end
  return most, who
end

-- the highest roll; among equals, their tie rolls in turn. -> winner, roll, runner-up's roll, nil, how many reroll rounds;
-- or nil, nil, nil, those who have to roll again and for the how manyeth time
local function top(rows)
  local most, left = best(rows)
  if not most then return nil end
  local second
  for _, r in ipairs(rows) do
    if r.roll and r.roll < most and (not second or r.roll > second) then second = r.roll end
  end
  local level = 0
  while #left > 1 do
    level = level + 1
    local missing = {}
    for _, r in ipairs(left) do
      if not (r.again and r.again[level]) then missing[#missing + 1] = r end
    end
    if #missing > 0 then return nil, nil, nil, missing, level end
    most, second = nil, nil
    local keep = {}
    for _, r in ipairs(left) do
      local x = r.again[level]
      if not most or x > most then second, most, keep = most, x, { r }
      elseif x == most then keep[#keep + 1] = r
      elseif not second or x > second then second = x end
    end
    left = keep
  end
  return left[1], most, second, nil, level
end

-- Who wins. rows: L.Rows. Returns
--   winner   a row, or nil
--   why      the line under the winner
--   blocked  a name whose tier is not chosen: nothing can be awarded
--   need     {{name, range, again}}: rolls still to come before there is a winner; again = which tie roll
--   roll     on a pug night, the first chat line: who the rolls gave the item to
--   crafter  the line of a winner who won as guild crafter
--   reroll   {winner's, next best} of the last reroll, when one decided it: the first rolls were equal
-- A recipe vote has v.profession (its name), and the rows of the guild crafters have craft = {group, count}
function L.Decide(v, rows)
  local out = { need = {} }
  local guild, pugMain, pugOff = {}, {}, {}
  for _, r in ipairs(rows) do
    if r.pug then
      table.insert(r.range == 100 and pugMain or pugOff, r)
    elseif not r.tier then
      out.blocked = out.blocked or r.name
    elseif r.tier ~= "pass" then
      r.mode = L.Tier(v.tiers, r.tier).mode
      r.main = r.mode == "priority" or L.Sole(r.tier)  -- the answer to a recipe counts as main spec against a pug
      guild[#guild + 1] = r
    end
  end
  local function need(r, range, again)
    if again then v.want[r.name] = again end
    out.need[#out.need + 1] = { name = r.name, range = range, again = again }
  end
  local function rerolled(level, most, second)
    if level > 0 then out.reroll = { most, second } end
    return level > 0
  end
  local function tied(list, level)
    for _, r in ipairs(list) do need(r, r.range, level) end
    return out
  end

  local pugs = #pugMain > 0 and pugMain or pugOff
  if #pugs > 0 then
    local main = #pugMain > 0
    local pugRoll, pugBest = best(pugs)
    local against = {}
    for _, r in ipairs(guild) do
      if r.main or not main and r.mode == "roll" then against[#against + 1] = r end
    end
    local mainWanted = false
    for _, r in ipairs(against) do mainWanted = mainWanted or r.main end
    if not main and mainWanted then  -- main spec beats off spec, whatever the pug rolled
      out.roll = ("Guild main spec beats %s %d off spec: stays in the guild."):format(pugBest[1].name, pugRoll)
    else
      for _, r in ipairs(against) do
        if not r.roll or main and r.range ~= 100 then need(r, main and 100 or 99) end
      end
      if #out.need > 0 then return out end
      local guildRoll = best(against)
      if not guildRoll or pugRoll > guildRoll then
        local won, most, second, missing, level = top(pugs)
        if not won then return tied(missing, level) end
        rerolled(level, most, second)
        out.winner = won
        out.why = (main and "Highest main-spec roll" or "Highest off-spec roll") .. " \194\183 no GP"
        out.roll = guildRoll and ("%s %d beats guild %d: %s wins."):format(out.winner.name, pugRoll, guildRoll, out.winner.name)
          or ("%s %d: %s wins."):format(out.winner.name, pugRoll, out.winner.name)
        return out
      end
      out.roll = ("Guild %d %s %s %d: stays in the guild."):format(guildRoll, guildRoll > pugRoll and "beats" or "ties", pugBest[1].name, pugRoll)
    end
  end

  if #guild == 0 then
    out.why = "Nobody wants it"
    return out
  end
  -- guild crafters first: by rank group, then fewest recipes from us, then the roll
  local crafters = {}
  for _, r in ipairs(guild) do
    if v.profession and r.tier == "need" and r.craft then crafters[#crafters + 1] = r end
  end
  if #crafters > 0 then
    local function least(list, value)
      local most, keep = nil, {}
      for _, r in ipairs(list) do
        local x = value(r)
        if not most or x < most then most, keep = x, { r } elseif x == most then keep[#keep + 1] = r end
      end
      return keep, #keep < #list
    end
    local step = ""
    local left, narrowed = least(crafters, function(r) return r.craft.group == "s" and 3 or r.craft.group == "t" and 2 or 1 end)
    if narrowed then step = ", by guild rank" end
    left, narrowed = least(left, function(r) return r.craft.count end)
    if narrowed then step = (", fewest so far (%d)"):format(left[1].craft.count) end
    if #left > 1 then
      for _, r in ipairs(left) do
        if not r.roll then need(r, 100) end
      end
      if #out.need > 0 then return out end
      local won, most, second, missing, level = top(left)
      if not won then return tied(missing, level) end
      left, step = { won }, (rerolled(level, most, second) and ", reroll %d beats %d" or ", roll %d beats %d"):format(most, second)
    end
    out.winner, out.crafter = left[1], "Guild crafter for " .. v.profession .. step
    out.why = out.roll and "Stays in the guild \194\183 " .. out.crafter or out.crafter
    return out
  end

  local highest = guild[1].at
  local mode, group = guild[1].mode, {}
  for _, r in ipairs(guild) do
    if r.at == highest and (mode == "roll" or r.pr == guild[1].pr) then group[#group + 1] = r end
  end
  local why = mode == "roll" and "Highest roll" or "Highest priority"
  if mode == "roll" or #group > 1 then
    for _, r in ipairs(group) do
      if not r.roll then need(r, 100) end
    end
    if #out.need > 0 then return out end
    local won, most, second, missing, level = top(group)
    if not won then return tied(missing, level) end
    out.winner = won
    if #group > 1 then
      local again = rerolled(level, most, second)
      why = mode == "roll" and (again and "Reroll %d beats %d" or "Roll %d beats %d"):format(most, second)
        or (again and "Tie at %.2f: reroll %d beats %d" or "Tie at %.2f: roll %d beats %d"):format(won.pr, most, second)
    end
  else
    out.winner = group[1]
  end
  out.why = out.roll and "Stays in the guild \194\183 " .. (#group > 1 and why or "by tier, then priority") or why
  return out
end

-- the raid chat lines
L.PUG_START = "Loot tonight: pugs roll against the guild. /roll for main spec, /roll 99 for off spec. "
  .. "If the guild's best roll wins, the item stays in the guild and goes by our points."

function L.AwardLine(name, tier, gp)
  return ("%s: %s, %s, %d GP."):format(tier.mode == "roll" and "By roll" or "By points", name, tier.label, gp)
end

-- the game's roll line. format: the game's own RANDOM_ROLL_RESULT when it has one. -> name, result, low, high
function L.ParseRoll(message, format)
  local pattern = "^(.+) rolls (%d+) %((%d+)%-(%d+)%)$"
  if type(format) == "string" and format:find("%s", 1, true) then
    pattern = "^" .. format:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$"
  end
  local name, result, lo, hi = tostring(message or ""):match(pattern)
  if name then return name, tonumber(result), tonumber(lo), tonumber(hi) end
end

-- ---------------------------------------------------------------- messages (protocol sections 4 and 5)

local MAX = 255

-- items joined by sep into messages of at most 255 bytes, each starting with head
function L.Chunks(head, items, sep)
  local out, now = {}, nil
  for _, item in ipairs(items) do
    if now and #now + #sep + #item <= MAX then
      now = now .. sep .. item
    else
      if now then out[#out + 1] = now end
      now = head .. item
    end
  end
  if now then out[#out + 1] = now end
  return out
end

-- "E <entry>", or E1 ... E1 E2 for a long one (E2 is the last); never cut inside a letter
function L.EntryMessages(e)
  local text = L.Encode(e, "\t")
  if #text + 2 <= MAX then return { "E " .. text } end
  local parts, i = {}, 1
  while i <= #text do
    local j = math.min(#text, i + MAX - 4)
    while j < #text and text:byte(j + 1) >= 128 and text:byte(j + 1) < 192 do j = j - 1 end
    parts[#parts + 1] = text:sub(i, j)
    i = j + 1
  end
  for k, p in ipairs(parts) do parts[k] = (k == #parts and "E2 " or "E1 ") .. p end
  return parts
end

-- box: what came in so far, per sender. -> the entry once whole
function L.Collect(box, sender, message)
  local part, text = message:match("^E([12]?) (.+)$")
  if not part then return nil end
  if part == "1" then
    box[sender] = (box[sender] or "") .. text
    if #box[sender] > 4000 then box[sender] = nil end
    return nil
  end
  if part == "2" then
    text, box[sender] = (box[sender] or "") .. text, nil
  end
  return L.Decode(text, "\t")
end

function L.Have(frontier)
  local out = {}
  for a, n in pairs(frontier) do out[#out + 1] = a .. "=" .. n end
  table.sort(out)
  if #out == 0 then return { "H " } end
  return L.Chunks("H ", out, ",")
end

function L.ReadHave(message)
  local list = message:match("^H (.*)$")
  if not list then return nil end
  local out = {}
  for a, n in list:gmatch("([^,=]+)=(%d+)") do out[a] = tonumber(n) end
  return out
end

function L.OpenMessage(v)
  local tiers = {}
  for i, t in ipairs(v.tiers) do tiers[i] = t.key .. ":" .. t.label .. ":" .. t.pct .. ":" .. t.mode end
  return ("O %s %d %d %d %s"):format(v.id, v.item, v.secs, v.price, table.concat(tiers, ";"))
end

function L.ReadOpen(message)
  local id, item, secs, price, list = message:match("^O (%S+) (%d+) (%d+) (%d+) (.+)$")
  if not id then return nil end
  local tiers = {}
  for part in (list .. ";"):gmatch("([^;]*);") do
    local key, label, pct, mode = part:match("^([%w_]+):([^:|]+):(%d+):(%a+)$")
    if not key or #tiers >= 8 then return nil end
    tiers[#tiers + 1] = { key = key, label = label, pct = tonumber(pct), mode = mode == "roll" and "roll" or "priority" }
  end
  return { id = id, item = tonumber(item), secs = math.min(tonumber(secs), 600), price = tonumber(price), tiers = tiers }
end

-- everyone's answers once the vote is closed
function L.ResultMessages(id, rows)
  local out = {}
  for i, r in ipairs(rows) do
    out[i] = table.concat({ r.name, r.tier or "?", r.pr and ("%.2f"):format(r.pr) or "-", r.roll or "-" }, ":")
  end
  if #out == 0 then return {} end
  return L.Chunks("R " .. id .. " ", out, ";")
end

function L.ReadResult(message)
  local id, list = message:match("^R (%S+) (.+)$")
  if not id then return nil end
  local out = {}
  for name, tier, pr, roll in list:gmatch("([^:;]+):([^:;]+):([^:;]+):([^:;]+)") do
    out[#out + 1] = { name = name, tier = tier ~= "?" and tier or nil, pr = tonumber(pr), roll = tonumber(roll) }
  end
  return id, out
end

-- ---------------------------------------------------------------- the send queue

-- the vote before the record, oldest first within each, at most `most` in any one second. Below the protocol's 8 a second: Raid.lua's own queue sends up to 2.
function L.Queue(most)
  local q = { items = {}, times = {}, most = most or 6 }
  -- key: a newer message of the same key replaces the waiting one (counts, results); low: the record, which can wait
  function q:push(item, key, low)
    if key then
      for _, x in ipairs(self.items) do
        if x.key == key then x.item = item return end
      end
    end
    local at = #self.items + 1
    while not low and self.items[at - 1] and self.items[at - 1].low do at = at - 1 end
    table.insert(self.items, at, { item = item, key = key, low = low })
  end
  function q:drop(match)
    for i = #self.items, 1, -1 do
      if match(self.items[i].item) then table.remove(self.items, i) end
    end
  end
  -- the next one that may go now, or nil
  function q:peek(now)
    while self.times[1] and now - self.times[1] >= 1 do table.remove(self.times, 1) end
    if #self.times >= self.most then return nil end
    return self.items[1] and self.items[1].item
  end
  function q:sent(now)
    table.remove(self.items, 1)
    self.times[#self.times + 1] = now
  end
  return q
end

-- ---------------------------------------------------------------- the website's text (protocol section 6, step 2)

local function lines(s)
  local out = {}
  for l in tostring(s or ""):gsub("^\239\187\191", ""):gmatch("[^\r\n]+") do out[#out + 1] = l end
  return out
end

local function fields(l)
  local out = {}
  for f in (l .. ";"):gmatch("([^;]*);") do out[#out + 1] = f end
  return out
end

-- the loot part of a paste (from "SPL1" to the next SPC1/SPR1/SPW1 header) and the rest; nil and the text when it has none
function L.Cut(text)
  local loot, rest, inside = {}, {}, false
  for _, l in ipairs(lines(text)) do
    local head = l:match("^%s*(SP%u%d)")
    if head then inside = head == "SPL1" end
    table.insert(inside and loot or rest, l)
  end
  if #loot == 0 then return nil, text end
  return table.concat(loot, "\n"), table.concat(rest, "\n")
end

-- a Roll or Pass mark as it travels: "1" on, "0" off, "-" cleared
function L.MarkWord(on) return on == true and "1" or on == false and "0" or "-" end
function L.MarkOn(word)
  if word == "1" then return true end
  if word == "0" then return false end
end

-- -> settings, entries, lines not read. Lines: base;200  timer;30  pug;1  ranks;0,1  tier;key;label;pct;mode
-- price;slot;gp  item;id;gp  alt;alt name;main name  E;id=..;t=..;kind=..
function L.ReadPaste(text)
  local set = { base = L.BASE, secs = L.SECS, pug = false, tiers = {}, slots = {}, items = {}, alts = {}, ranks = { [0] = true, [1] = true },
    rules = {}, de = {}, crafters = {}, rankgroup = {}, marks = {} }
  local entries, bad = {}, 0
  local all = lines(text)
  for i = 2, #all do
    local l = all[i]
    local f, ok = fields(l), false
    local kind, n = f[1], tonumber(f[3])
    if kind == "E" then
      local e = L.Decode(l:sub(3), ";")
      if e then entries[#entries + 1], ok = e, true end
    elseif (kind == "base" or kind == "timer") and tonumber(f[2]) and tonumber(f[2]) > 0 then
      set[kind == "base" and "base" or "secs"], ok = floor(tonumber(f[2])), true
    elseif kind == "pug" then
      set.pug, ok = f[2] == "1", f[2] == "1" or f[2] == "0"
    elseif kind == "ranks" and f[2] and f[2]:match("^%d[%d,]*$") then
      set.ranks, ok = {}, true
      for r in f[2]:gmatch("%d+") do set.ranks[tonumber(r)] = true end
    elseif kind == "tier" and #f == 5 and f[2]:match("^[%w_]+$") and f[3] ~= "" and not f[3]:find("[:|]") and tonumber(f[4]) then
      set.tiers[#set.tiers + 1], ok = { key = f[2], label = f[3], pct = floor(tonumber(f[4])), mode = f[5] == "roll" and "roll" or "priority" }, true
    elseif kind == "price" and L.SLOTS[f[2]] and n then
      set.slots[f[2]], ok = floor(n), true
    elseif kind == "item" and tonumber(f[2]) and n then
      set.items[tonumber(f[2])], ok = floor(n), true
    elseif kind == "alt" and #f == 3 and f[2] ~= "" and f[3] ~= "" then
      set.alts[f[2]], ok = f[3], true
    elseif kind == "crafter" and #f == 3 and tonumber(f[2]) then
      local prof = floor(tonumber(f[2]))
      set.crafters[prof] = set.crafters[prof] or {}
      for name in f[3]:gmatch("[^,]+") do table.insert(set.crafters[prof], name) ok = true end
    elseif kind == "rankgroup" and #f == 2 then
      for rank, group in f[2]:gmatch("(%d+)=([orts])") do set.rankgroup[tonumber(rank)], ok = group, true end
    elseif kind == "recipe" and #f == 3 and tonumber(f[2]) and (f[3] == "roll" or f[3] == "priority") then
      set.recipe, ok = { gp = floor(tonumber(f[2])), by = f[3] }, true
    elseif kind == "rule" and #f == 5 and (f[2] == "never" or f[2] == "always") and DEPTH[f[4]] and f[5] ~= "" then
      local who
      if f[3] ~= "*" then
        who = {}
        for class in f[3]:gmatch("%u+") do who[class] = true end
      end
      set.rules[#set.rules + 1], ok = { dir = f[2], who = who, what = f[4], value = f[5] }, true
    elseif kind == "de" and #f == 2 then
      for name in f[2]:gmatch("[^,]+") do set.de[#set.de + 1], ok = name, true end
    elseif kind == "mark" and #f == 2 then  -- item:on:time:name, several behind a comma
      for item, word, at, by in f[2]:gmatch("(%d+):([01-]):(%d+):([^,]+)") do
        set.marks[#set.marks + 1], ok = { item = tonumber(item), on = L.MarkOn(word), at = tonumber(at), by = by }, true
      end
    elseif kind == "lead" and (#f == 3 or #f == 4) then
      -- time;guild;names, or the site's guild;names, whose time is the first line's. "-": nobody is marked
      local at, guild, names = tonumber(all[1]:match("^%s*SPL1;%d+;(%d+)")) or 0, f[2], f[3]
      if #f == 4 then at, guild, names = tonumber(f[2]), f[3], f[4] end
      if at and guild ~= "" then
        set.leads, set.leadAt, set.leadGuild, ok = set.leads or {}, at, guild, true
        for name in names:gmatch("[^,]+") do
          if name ~= "-" then set.leads[name] = true end
        end
      end
    end
    if not ok then bad = bad + 1 end
  end
  if #set.tiers == 0 or #set.tiers > 8 then set.tiers = nil end
  return set, entries, bad
end

-- the text for the website: every entry that did not come from the website, oldest first
local FACT = { "id", "t", "kind", "step", "item", "name", "who", "by", "mats", "ref" }

local FLAG = { "id", "t", "item", "name", "type", "tname", "slot", "class", "rule", "saw", "why", "night", "ver" }
local PUG = { "id", "t", "who", "class", "spec", "role", "type", "no", "date" }

-- facts: what happened at the disenchanter, "T;" lines behind the entries. flags: "filter wrong", "F;" lines. ranks: rank number ->
-- name, "G;" lines. None of them is counted
function L.Export(entries, fromSite, now, facts, flags, ranks, pugs, marks)
  local out = { "SPL1;" .. now }
  for _, e in ipairs(sorted(entries)) do
    if not fromSite[e.id] then out[#out + 1] = "E;" .. L.Encode(e, ";") end
  end
  local n = #out - 1
  for _, f in ipairs(facts or {}) do
    local parts = { "T" }
    for _, k in ipairs(FACT) do
      if f[k] ~= nil then parts[#parts + 1] = k .. "=" .. escape(f[k]) end
    end
    out[#out + 1] = table.concat(parts, ";")
  end
  for _, f in ipairs(flags or {}) do
    local parts = { "F" }
    for _, k in ipairs(FLAG) do parts[#parts + 1] = k .. "=" .. escape(f[k] or "") end
    out[#out + 1] = table.concat(parts, ";")
  end
  local numbers = {}
  for rank in pairs(ranks or {}) do numbers[#numbers + 1] = rank end
  table.sort(numbers)
  for _, rank in ipairs(numbers) do out[#out + 1] = "G;n=" .. rank .. ";name=" .. escape(ranks[rank]) end
  for _, p in ipairs(pugs or {}) do  -- pugs added in the game
    local parts = { "P" }
    for _, k in ipairs(PUG) do
      if p[k] ~= nil then parts[#parts + 1] = k .. "=" .. escape(p[k]) end
    end
    out[#out + 1] = table.concat(parts, ";")
  end
  for _, m in ipairs(marks or {}) do  -- all of them every time: the website keeps the newest
    out[#out + 1] = "M;item=" .. m.item .. ";on=" .. L.MarkWord(m.on) .. ";t=" .. m.at .. ";by=" .. escape(m.by)
  end
  return table.concat(out, "\n"), n
end

return L
