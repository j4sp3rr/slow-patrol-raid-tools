-- the evening's loot: picking up by itself, the collector, the disenchanter, the group-loot rescue and what goes to the website about it
-- Picking up, accepting and saying what dropped are on from the start and work for the loot master only.
-- An unknown answer of the game never takes an item.
local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end
local L, U, V = ns.Loot, ns.UI, ns.LootVote
local T = U.T
local P = {}
local main, db
local win
local corpseOpen, job, queue, tally = false, nil, {}, nil
local holder                 -- group loot: who of the officers takes the loot, as their addon said; never saved
local mine = {}              -- group loot: the rolls this addon made itself
local boss                   -- when the last boss died, until its corpse is named in raid chat
local inRaid = false
local snapshot, casting      -- the disenchanter's own bags, and a disenchant that is under way

local RARE, EPIC, LEGENDARY = 3, 4, 5
local PUGS = "Not a guild raid: off until you switch it on."
local WAIT, TRIES = 1.5, 6   -- for the game to answer a hand-out; looks for what is not there yet
local RECIPE, QUEST = 9, 12  -- item classes of the game
local DISENCHANT = 13262     -- the spell (general Classic knowledge, not proven in Forever)
local EPOCH = 1700000000     -- fact numbers stay under 10 digits (the website's limit) and do not start over after a lost saved file
-- enchanting materials (general Classic knowledge); what the game calls class 7, subclass 12 counts as well
local MATS = {}
for _, id in ipairs({ 10940, 11083, 11137, 11176, 16204, 10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203,
  10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 20725 }) do MATS[id] = true end

local function say(text) print("SlowPatrol: " .. text) end
local function count(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end
local function fn(a, b) return type(a) == "table" and type(a[b]) == "function" and a[b] or nil end

-- the first return value of a game function, nil when it is not there, fails or is hidden
local function ask(f, ...)
  if type(f) ~= "function" then return nil end
  local ok, a = pcall(f, ...)
  if ok then return main.plain(a) end
end

-- picking up, accepting and saying what dropped, where nothing was chosen by hand: on in a guild raid only; outside a raid the page shows
-- the guild raid's. An open corpse keeps what counted when it opened
local atCorpse
local function guildRaid()
  if atCorpse ~= nil then return atCorpse end
  return not V.InRaid() or V.GuildRaid()
end
local function counts(chosen)
  if chosen == nil then return guildRaid() end
  return chosen
end
function P.Accepts() return db ~= nil and counts(db.accept) end

local function inside()
  if type(IsInInstance) ~= "function" then return nil end
  local ok, _, kind = pcall(IsInInstance)
  kind = ok and main.plain(kind)
  if not kind then return nil end
  return kind == "raid"
end

local function later(s, f) C_Timer.After(s, function() U.Try({ f = f }, "f") end) end
local function shift() return type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and true or false end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function wordsOf(link) return link:match("%[(.-)%]") or link end

-- name -> {i, rank, off (known to be offline), ml}
local function raid()
  local out = {}
  if not V.InRaid() or type(GetRaidRosterInfo) ~= "function" then return out end
  for i, unit in ipairs(main.groupUnits()) do
    local name = main.unitName(unit)
    if name then
      local _, rank, _, _, _, _, _, on, _, _, ml = GetRaidRosterInfo(i)
      out[name] = { i = i, rank = main.plain(rank), off = main.plain(on) == false, ml = main.plain(ml) == true }
    end
  end
  return out
end

-- "master", the loot master's name | "other" | nil: it cannot be told
local function looting()
  local f = fn(C_PartyInfo, "GetLootMethod") or GetLootMethod
  if type(f) ~= "function" then return nil end
  local ok, m, party, index = pcall(f)
  if not ok then return nil end
  m, party, index = main.plain(m), main.plain(party), main.plain(index)
  local master = Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter or 2
  if m ~= "master" and m ~= master then
    if type(m) == "string" or type(m) == "number" then return "other" end
    return nil
  end
  for name, r in pairs(raid()) do
    if r.ml or r.i == index then return "master", name end
  end
  if party == 0 then return "master", V.Me() end
  return nil
end

local function iAmMaster()
  local m, who = looting()
  return m == "master" and who == V.Me()
end

local function leads()
  local r = raid()[V.Me()]
  return r and r.rank == 2 and true or false
end

local function threshold()
  local n = ask(GetLootThreshold)
  return type(n) == "number" and n or nil
end

-- ---------------------------------------------------------------- the night

-- an evening that runs past midnight stays one night, also without a raid night running
local function nightKey() return V.night and U.Try(V.night, "Key") or date("%Y-%m-%d", V.Now() - 6 * 3600) end

local function state()
  local s = db.pick
  if V.testing then return type(s) == "table" and s or { checked = {}, said = {} } end  -- the test has its own night: nothing real changes
  local key = nightKey()
  if type(s) ~= "table" or s.night ~= key then
    local was = type(s) == "table" and (s.on ~= nil or s.group or s.corpse or db.accept ~= nil)
    if type(s) == "table" and s.group then V.Send(V.HAND, "G off", "RAID") end
    s = { night = key, from = V.Now(), rare = "collector", unc = "collector", checked = {}, said = {} }
    db.pick, db.accept, holder = s, nil, nil  -- nil: the first choice
    if was and V.Officer(V.Me()) then say("a new raid night: Loot tonight is back to its first choices.") end
  end
  return s
end

function P.Names()
  if not db then return {} end
  local s, r = state(), raid()
  local function here(n) return n and r[n] and not r[n].off and n or nil end
  return { collector = s.collector, de = s.de, de2 = s.de2, takes = here(s.de) or here(s.de2) }
end

-- ---------------------------------------------------------------- what an item is

local function info(link)
  if not fn(C_Item, "GetItemInfo") then return {} end
  local ok, name, _, _, _, _, _, _, _, _, _, _, class, _, bind = pcall(C_Item.GetItemInfo, link)
  if not ok or not main.plain(name) then
    if fn(C_Item, "RequestLoadItemDataByID") then pcall(C_Item.RequestLoadItemDataByID, idOf(link)) end
    return {}
  end
  return { class = main.plain(class), bind = main.plain(bind) }
end

local function canSeeTradeTime()
  return fn(C_Container, "GetContainerNumSlots") and fn(C_Container, "GetContainerItemInfo") and type(BIND_TRADE_TIME_REMAINING) == "string"
end

-- a corpse slot -> {slot, link, id, name, quality, to = "me" or "collector", bop} | {name, why} (left, and worth a word) | "later" | nil
local function sort(slot, s)
  local link = ask(GetLootSlotLink, slot)
  local id = idOf(link)
  if not id then return nil end  -- coins
  local ok, _, _, _, _, quality, locked, quest = pcall(GetLootSlotInfo, slot)
  if not ok then return nil end
  quality, locked, quest = main.plain(quality), main.plain(locked), main.plain(quest)
  local it, name = info(link), wordsOf(link)
  local function left(why) return { name = name, why = why } end
  if quest == true or it.class == QUEST or it.bind == 4 then return left("quest item") end
  if locked then return left("locked") end
  if type(quality) ~= "number" then return left("not known yet") end
  if quality >= LEGENDARY then return left("legendary") end
  if not it.class or not it.bind then return "later", left("not known yet") end
  local out = { slot = slot, link = link, id = id, name = name, quality = quality, bop = it.bind == 1 }
  if it.bind == 1 then
    if quality ~= EPIC or it.class == RECIPE then return quality >= 2 and left("binds on pick-up") or nil end
    if inside() ~= true then return left("binds on pick-up, not known to be inside a raid") end
    if not canSeeTradeTime() then return left("its trade time cannot be checked in this game") end
    out.to = "me"
  elseif it.bind == 0 or it.bind == 2 or it.bind == 3 then
    local to = (quality == EPIC or it.class == RECIPE) and "me" or quality == RARE and s.rare or quality == 2 and s.unc or nil
    if not to or to == "leave" then return nil end
    out.to = to
  else
    return left("not known yet")
  end
  return out
end

-- ---------------------------------------------------------------- the bags and the trade time

-- "bag:slot" -> {bag, slot, n} of an item; all of them without an id: itemID -> count
local function bags(id)
  local out = {}
  if not fn(C_Container, "GetContainerNumSlots") or not fn(C_Container, "GetContainerItemInfo") then return out end
  for bag = 0, 4 do
    for slot = 1, ask(C_Container.GetContainerNumSlots, bag) or 0 do
      local x = ask(C_Container.GetContainerItemInfo, bag, slot)
      local item = x and (main.plain(x.itemID) or idOf(main.plain(x.hyperlink)))
      local n = x and main.plain(x.stackCount) or 1
      if item and not id then
        out[item] = (out[item] or 0) + n
      elseif item and item == id then
        out[bag .. ":" .. slot] = { bag = bag, slot = slot, n = n }
      end
    end
  end
  return out
end

local scan
local function lines(bag, slot)
  local out = {}
  local data = ask(fn(C_TooltipInfo, "GetBagItem"), bag, slot)
  if type(data) == "table" and type(data.lines) == "table" then
    for _, l in ipairs(data.lines) do out[#out + 1] = main.plain(l.leftText) end
  end
  if #out > 0 then return out end
  pcall(function()  -- the old way: a tooltip nobody sees
    scan = scan or CreateFrame("GameTooltip", "SlowPatrolScan", nil, "GameTooltipTemplate")
    scan:SetOwner(UIParent, "ANCHOR_NONE")
    scan:SetBagItem(bag, slot)
    for i = 1, scan:NumLines() do out[#out + 1] = main.plain(_G["SlowPatrolScanTextLeft" .. i]:GetText()) end
  end)
  return out
end

-- true: a line with time left to trade; false: the tooltip has none; nil: it cannot be read
local function tradeTime(bag, slot)
  local read = lines(bag, slot)
  if #read == 0 then return nil end
  local pattern = BIND_TRADE_TIME_REMAINING:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", ".+")
  for _, l in pairs(read) do
    if type(l) == "string" and l:find(pattern) then return true end
  end
  return false
end

-- ---------------------------------------------------------------- pop-ups and chat

local waiting = {}  -- pop-ups that wait for the end of a fight: kind -> {title, body, buttons}

local function popup(where, kind, title, body, buttons)
  if InCombatLockdown() then
    waiting[where] = { kind, title, body, buttons }
    return say(title .. " " .. body)
  end
  if V.night and V.night.Ask then
    U.Try(V.night, "Ask", where, kind, title, body, buttons, "Loot")
  else
    say(title .. " " .. body)
  end
end

local function once(key, text)
  local s = state()
  if s.said[key] then return end
  s.said[key] = true
  say(text)
end

-- ---------------------------------------------------------------- picking up, one item at a time

local step

local function finish()
  local t = tally
  tally = nil
  if not t then return end
  for who, n in pairs(t.away) do say(("%s is not near the corpse: %s went to you."):format(who, count(n, "item"))) end
  if t.full > 0 then say(("your bags are full: %s still on the corpse."):format(t.full == 1 and "1 item is" or t.full .. " items are")) end
  if t.taken == 0 and #t.left == 0 then return end
  say(("picked up %s.%s"):format(count(t.taken, "item"), #t.left > 0 and " Left on the corpse: " .. table.concat(t.left, ", ") .. "." or ""))
end

local function leave(it, why)
  if tally then tally.left[#tally.left + 1] = it.name .. " (" .. why .. ")" end
end

-- the item on its way into my bags: is there a trade time on it? Saved until answered, so a /reload does not count as proven
local function check(tries)
  local s = state()
  local p = s.pending
  if not p then return end
  local found
  for key, x in pairs(bags(p.id)) do
    if not p.before[key] or x.n > p.before[key] then found = x break end
  end
  local good
  if found then good = tradeTime(found.bag, found.slot) end
  if good ~= true and tries < TRIES then return later(0.5, function() check(tries + 1) end) end
  s.pending = nil
  if not found and not p.taken then return step() end  -- it never left the corpse: nothing is known
  if good then
    s.checked[p.id] = true
  else
    s.nobop = true
    popup("bind", "bound", good == false and p.name .. " is now bound to you: this game gave it no trade time."
      or "The trade time of " .. p.name .. " cannot be read.", "Bind-on-pick-up items stay on the corpse from now on.",
      { { "OK", function() end, true } })
  end
  step()
end

local function candidate(slot, name)
  if type(GetMasterLootCandidate) ~= "function" then return nil end
  for c = 1, 40 do
    local n = ask(GetMasterLootCandidate, slot, c)
    if n and V.Resolve(n, { [name] = true }) == name then return c end
  end
end

local function done(it)
  job = nil
  if tally then tally.taken = tally.taken + 1 end
  if it.award and it.who ~= V.Me() then  -- given from the corpse: the list must not hang that award on a later copy
    db.handUsed = db.handUsed or {}
    db.handUsed[it.award] = true
  end
  if it.named then
    if it.refused then say(("%s cannot take %s from the corpse (%s): it goes to your bags, trade it."):format(it.named, it.name, it.refused)) end
  elseif it.to == "collector" and it.who == V.Me() and it.collector ~= V.Me() then
    if it.refused == "away" then
      if tally then tally.away[it.collector] = (tally.away[it.collector] or 0) + 1 end
    elseif it.refused then
      say(("%s cannot take %s (%s): it went to you."):format(it.collector, it.name, it.refused))
    end
    later(1, function() U.Try(V.hand, "AddItem", it.link, "bank", it.collector) end)  -- once it is in the bags
  end
  if it.checking then
    state().pending.taken = true
    return check(1)
  end
  step()
end

local function failed(it, reason)
  job = nil
  if it.checking then  -- it may only be slow: the bags decide, and nothing else that binds is asked for meanwhile
    leave(it, reason or "no answer from the game")
    return check(1)
  end
  if it.who ~= V.Me() then  -- to me instead
    it.refused = reason or "the game refused"
    table.insert(queue, 1, it)
    return step()
  end
  if InCombatLockdown() then
    leave(it, "not possible in combat: open the corpse again after the fight")
  elseif ERR_INV_FULL and reason == ERR_INV_FULL then
    if tally then tally.full = tally.full + 1 end
  else
    leave(it, reason or "the game did not give it")
  end
  step()
end

local function give(it)
  local s = state()
  local who = it.named or V.Me()
  if it.to == "collector" then
    it.collector, who = s.collector, s.collector
    if not who then
      leave(it, "no collector set")
      return step()
    end
  end
  if it.refused then who = V.Me() end
  it.who = who
  local how, index
  local low = threshold()
  if low and it.quality < low then  -- not the loot master's to give: it goes to whoever loots
    if who ~= V.Me() then
      leave(it, "below the loot threshold")
      return step()
    end
    how = LootSlot
  else
    how, index = GiveMasterLoot, candidate(it.slot, who)
    if not index then
      if who ~= V.Me() then
        it.refused, it.who = it.named and "not offered by the game" or "away", V.Me()
        who, index = V.Me(), candidate(it.slot, V.Me())
      end
      if not index then
        leave(it, "the game does not offer it to you")
        return step()
      end
    end
  end
  -- whoever it was meant for: from here on it would bind to me
  if it.bop and who == V.Me() and (s.nobop or inside() ~= true or not canSeeTradeTime()) then
    leave(it, "binds on pick-up")
    return step()
  end
  if type(how) ~= "function" then
    leave(it, "this game cannot hand it out")
    return step()
  end
  if it.bop and who == V.Me() and not s.checked[it.id] then
    local before = {}
    for key, x in pairs(bags(it.id)) do before[key] = x.n end
    s.pending, it.checking = { id = it.id, name = it.name, before = before }, true
  end
  job = it
  if not pcall(how, it.slot, index) then return failed(it) end
  later(WAIT, function()
    if job ~= it then return end
    if corpseOpen and ask(GetLootSlotLink, it.slot) ~= it.link then return done(it) end  -- the event was missed
    failed(it, it.error)
  end)
end

function step()
  if job or not db then return end
  local it = queue[1]
  if not it or not corpseOpen then
    queue = {}
    return finish()
  end
  local s = state()
  if ask(GetLootSlotLink, it.slot) ~= it.link then
    table.remove(queue, 1)
    return step()
  end
  if it.bop and not it.named and not s.checked[it.id] then
    if s.pending then return end  -- the first one is not in the bags yet; check() goes on
  end
  table.remove(queue, 1)
  give(it)
end

local function pickUp(try)
  local s = state()
  if not corpseOpen or V.testing or V.Locked() or not counts(s.on) or job or shift() then return end
  if not V.Officer(V.Me()) then return end
  local method, who = looting()
  if not method or method ~= "master" or who ~= V.Me() then  -- only who switched it on by hand hears why
    if s.on and not method then once("method", "the loot method cannot be read: nothing is picked up by itself.") end
    if s.on and method then once("master", "you are not the loot master: nothing is picked up by itself.") end
    return
  end
  if not V.InRaid() then return end
  local safe, bop, left, later = {}, {}, {}, false
  for i = 1, ask(GetNumLootItems) or 0 do
    local it, unknown = sort(i, s)
    if it == "later" then
      later, it = true, unknown
    end
    if it then
      if it.why then left[#left + 1] = it.name .. " (" .. it.why .. ")" else table.insert(it.bop and bop or safe, it) end
    end
  end
  if later and try < TRIES then return C_Timer.After(0.5, function() U.Try(P, "Again", try + 1) end) end
  for _, it in ipairs(bop) do safe[#safe + 1] = it end  -- lowest risk first
  queue, tally = safe, { taken = 0, full = 0, left = left, away = {} }
  if s.pending then check(1) end
  step()
end
P.Again = pickUp

-- an award of an item that still lies on the open corpse goes straight to the winner (switched on in Loot tonight)
function P.Awarded(item, name, award)
  if not db or V.testing or not corpseOpen or job then return end
  if next(bags(item)) then return end  -- one of these is in my bags: the award may well be about that one
  local s = state()
  if not s.corpse or counts(s.on) or not iAmMaster() then return end  -- picking up by itself and this are alternatives
  for i = 1, ask(GetNumLootItems) or 0 do
    local link = ask(GetLootSlotLink, i)
    local ok, _, _, _, _, quality = pcall(GetLootSlotInfo, i)
    quality = ok and main.plain(quality)
    if idOf(link) == item and type(quality) == "number" then
      local bind = info(link).bind
      queue, tally = { { slot = i, link = link, id = item, name = wordsOf(link), quality = quality, bop = bind ~= 0 and bind ~= 2 and bind ~= 3,
        named = name, award = award, to = "me" } }, { taken = 0, full = 0, left = {}, away = {} }
      return step()
    end
  end
end

local function dropped()
  if not counts(db.sayDrop) or not boss or V.testing or V.Locked() or not V.Officer(V.Me()) then return end
  if not (V.InRaid() and iAmMaster()) then return end  -- one voice: the loot master's
  if GetTime() - boss > 600 then boss = nil return end
  local links = {}
  for i = 1, ask(GetNumLootItems) or 0 do
    local link = ask(GetLootSlotLink, i)
    local ok, _, _, _, _, quality = pcall(GetLootSlotInfo, i)
    quality = ok and main.plain(quality)
    if idOf(link) and type(quality) == "number" and quality >= EPIC then links[#links + 1] = link end
  end
  if #links == 0 then return end
  boss = nil
  for _, text in ipairs(L.Chunks("Dropped: ", links, ", ")) do V.Say(text) end
end

-- ---------------------------------------------------------------- group loot: everybody passes, one takes it

-- master loot is off or not an officer's: the raid leader is asked to set it, once a night and again after a boss
local function rescue()
  if V.testing or InCombatLockdown() or not V.InRaid() or not V.Officer(V.Me()) or not leads() then return end
  local s = state()
  if not (s.on or V.night and U.Try(V.night, "Running")) then return end
  local method, who = looting()
  if not method or method == "master" and V.Officer(who) then return end
  if s.said.ml and not s.again then return end
  s.said.ml, s.again = true, nil
  local set = fn(C_PartyInfo, "SetLootMethod") or SetLootMethod
  local buttons = { { "Leave it", function() end } }
  if type(set) == "function" then
    buttons[2] = { "Set master loot", function()
      local value = set == SetLootMethod and "master" or Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter or 2
      if not pcall(set, value, V.Me()) then say("the game did not let the addon set master loot: set it by hand.") end
    end, true }
  end
  popup("loot", "ml", "Master loot is off: the game rolls the loot itself.", "Loot picked up by itself needs master loot.", buttons)
end

local function setGroup(on)
  local s = state()
  if V.testing and not V.fake then return end
  if on and not (V.testing or leads() or iAmMaster()) then return say("only the raid leader or loot master can switch this on") end
  s.group = on or nil
  V.Send(V.HAND, on and "G " .. V.Me() or "G off", "RAID")
  if on and not s.said.group then
    s.said.group = true
    V.Say("Master loot is off: please pass on every blue and purple item. " .. V.Me() .. " takes them, and each one is rolled off by hand afterwards, so you can still win it.")
  end
end

local function roll(id, try)
  if V.testing or not V.InRaid() or type(RollOnLoot) ~= "function" or type(GetLootRollItemInfo) ~= "function" then return end
  local ok, _, _, _, quality, bop, need, greed = pcall(GetLootRollItemInfo, id)
  local link = ask(GetLootRollItemLink, id)
  if not ok or not link then return end
  quality, bop, need, greed = main.plain(quality), main.plain(bop), main.plain(need), main.plain(greed)
  if type(quality) ~= "number" or quality < RARE then return end
  local it = info(link)
  if not it.class then
    if try < 4 then C_Timer.After(0.5, function() U.Try(P, "Roll", id, try + 1) end) end
    return
  end
  if it.class == QUEST or it.bind == 4 then return end
  local s = state()
  if s.group then
    local kind = need == true and 1 or greed == true and 2 or nil
    if not kind then return end
    mine[id] = { raid = inside() == true, bop = bop }
    pcall(RollOnLoot, id, kind)
  elseif holder and inside() == true then  -- a guild raid: always; anywhere else the roll is the player's own
    local r, guild = raid()[holder], V.Guild()
    if not r or r.off or not (guild and guild[V.Me()]) then return end
    if pcall(RollOnLoot, id, 0) then say(("passed on %s: %s collects the loot for the vote."):format(link, holder)) end
  end
end
P.Roll = roll

-- ---------------------------------------------------------------- what the website hears about disenchanting

local function fact(f)
  if V.testing then return end
  db.facts = type(db.facts) == "table" and db.facts or {}
  local n = math.max((db.factSeq or 0) + 1, V.Now() - EPOCH)
  db.factSeq, f.id, f.t, f.kind = n, V.Me() .. ":" .. n, V.Now(), "de"
  db.facts[#db.facts + 1] = f
end

local function isMat(id)
  if MATS[id] then return true end
  if not fn(C_Item, "GetItemInfoInstant") then return false end
  local ok, _, _, _, _, _, class, sub = pcall(C_Item.GetItemInfoInstant, id)
  return ok and main.plain(class) == 7 and main.plain(sub) == 12
end

-- a completed trade handed this row to somebody
local function handed(row, partner)
  if not row or row.purpose ~= "de" or not partner then return end
  local f = { step = "handed", item = row.item, name = row.name or row.link and wordsOf(row.link) or V.ItemName(row.item), who = partner, by = V.Me() }
  fact(f)
  row.fact = f.id
end

-- the holder's Back on what they kept to disenchant: that record was wrong
function P.Unhand(row)
  local facts = db and db.facts or {}
  for i = #facts, 1, -1 do
    if facts[i].id == row.fact then table.remove(facts, i) end
  end
  row.fact = nil
end

-- any completed trade: materials coming back to an officer, and on the disenchanter's side what an officer gave them
local function traded(partner, received)
  if V.testing or not partner or type(received) ~= "table" then return end
  local mats, others = {}, {}
  for _, x in ipairs(received) do
    local id = type(x.item) == "number" and x.item or idOf(x.item)
    if id and isMat(id) then
      mats[#mats + 1] = id .. "x" .. (x.count or 1)
    elseif id then
      others[#others + 1] = { id = id, n = x.count or 1 }
    end
  end
  if V.Officer(V.Me()) and #mats > 0 then
    local s = state()
    local de = partner == s.de or partner == s.de2
    for _, f in ipairs(db.facts or {}) do de = de or f.step == "handed" and f.who == partner and V.Now() - f.t < 12 * 3600 end
    if de then fact({ step = "back", who = partner, by = V.Me(), mats = table.concat(mats, ",") }) end
  end
  if partner ~= V.Me() and V.Officer(partner) and #others > 0 then
    local got = {}
    for _, g in ipairs(db.got or {}) do
      if V.Now() - g.t < 12 * 3600 then got[#got + 1] = g end
    end
    for _, x in ipairs(others) do
      for _ = 1, x.n do got[#got + 1] = { item = x.id, from = partner, t = V.Now() } end
    end
    db.got = got
    later(1, function() snapshot = bags() end)
  end
end

-- the disenchanter's own bags after their own cast: an item an officer gave them is gone, materials came
local function report(last)
  local c = casting
  if not c then return end
  local now, gone, mats = bags(), nil, {}
  for i, g in ipairs(db.got or {}) do
    if (now[g.item] or 0) < (c.base[g.item] or 0) then gone = i break end
  end
  for id, n in pairs(now) do
    if n > (c.base[id] or 0) and isMat(id) then mats[#mats + 1] = id .. "x" .. (n - (c.base[id] or 0)) end
  end
  if not last and not (gone and #mats > 0) then return end
  casting, snapshot = nil, now
  if not gone then return end
  local g = table.remove(db.got, gone)
  table.sort(mats)
  V.Send(V.HAND, ("X %d %s"):format(g.item, #mats > 0 and table.concat(mats, ",") or "-"), "WHISPER", g.from)
end

-- the addon messages LootHand.lua does not know: G (group loot) on the raid channel, X (disenchanted) by whisper
function P.Message(text, channel, sender)
  if not db or type(text) ~= "string" then return end
  local from = V.Resolve(sender, V.Group())
  if not from or from == V.Me() then return end
  if channel == "RAID" then
    if text == "G ?" then
      if state().group then V.Send(V.HAND, "G " .. V.Me(), "RAID") end
    elseif V.Officer(from) then
      if text == "G off" and holder == from then
        holder = nil
      elseif text == "G " .. from then
        holder = from
      end
    end
    return
  end
  local item, mats = text:match("^X (%d+) (%S+)$")
  if channel ~= "WHISPER" or not item or not V.Officer(V.Me()) then return end
  item = tonumber(item)
  if mats ~= "-" then
    for part in (mats .. ","):gmatch("([^,]*),") do
      if not part:match("^%d+x%d+$") then return end
    end
  end
  local used = {}
  for _, f in ipairs(db.facts or {}) do
    if f.step == "done" and f.ref then used[f.ref] = true end
  end
  for _, f in ipairs(db.facts or {}) do
    if f.step == "handed" and f.who == from and f.item == item and not used[f.id] then
      return fact({ step = "done", item = item, name = f.name, who = from, by = V.Me(), mats = mats ~= "-" and mats or nil, ref = f.id })
    end
  end
end

-- ---------------------------------------------------------------- the window

local function people()
  local out = {}
  for name in pairs(raid()) do out[#out + 1] = { name, name } end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  table.insert(out, 1, { "Nobody", false })
  return out
end

local function announce()
  local s, me = state(), V.Me()
  if s.said.loot or not V.InRaid() or V.Locked() then return end
  s.said.loot = true
  local text = ("Loot tonight: %s picks up the loot and hands it out by trade after the vote. Winners: open a trade with %s."):format(me, me)
  if s.collector and s.rare == "collector" and s.unc == "collector" then text = text .. " Greens and blues go to " .. s.collector .. " for the guild bank." end
  V.Say(text)
end

local function warnings()
  local out, s = {}, state()
  if V.testing then return { "Tutorial: nothing is picked up." } end
  local method, who = looting()
  if V.InRaid() and not method then out[#out + 1] = "Loot method cannot be read: nothing is picked up by itself." end
  if method == "other" then out[#out + 1] = "Master loot is off: the game rolls the loot itself." end
  if s.on and method == "master" and who ~= V.Me() then out[#out + 1] = "You are not the loot master: nothing is picked up by itself." end
  local low = threshold()
  if low and low > 2 and s.unc ~= "leave" then
    out[#out + 1] = low == 3 and "Threshold is Rare: greens go to whoever loots." or "Threshold is Epic or higher: greens and blues go to whoever loots."
  end
  if s.nobop then out[#out + 1] = "Bind-on-pick-up items stay on the corpse tonight: one arrived without trade time." end
  return out
end

-- the settings of the night as lists, the same in the small window of /sp pick and on the Options page of the main window
P.RESET = "Everything here except What dropped goes back to its first choice at every new raid night."
local forms = {}

local function switch(off, on) return function() return { { off, false }, { on, true } } end end
local function targets() return { { "To the collector", "collector" }, { "To me", "me" }, { "Leave on the corpse", "leave" } } end
local function wordOf(choices, value)
  for _, c in ipairs(choices) do
    if c[2] == value then return c[1] end
  end
end
local function lowered(words) return (words:gsub("^%u", string.lower):gsub("^i ", "I ")) end
-- "Other choice: ..." or "Or: ..., or ..."
local function others(choices, value)
  local rest = {}
  for _, c in ipairs(choices) do
    if c[2] ~= value then rest[#rest + 1] = lowered(c[1]) end
  end
  return (#rest == 1 and "Other choice: " or "Or: ") .. table.concat(rest, ", or ") .. "."
end

local function lacks(name) return type(_G[name]) ~= "function" and "Not possible in this game version: " .. name .. " is missing" or nil end

local function announceDe(s, v)
  if v and s.said.de ~= v and not V.Locked() then
    s.said.de = v
    V.Say("Disenchanter tonight: " .. v .. ".")
  end
end

-- the guild's disenchanters from the website, in their order: the first in the raid and online is the Disenchanter, the next the
-- Second. A choice made by hand stays for the night. Officers' addons only; the loot master's tells the raid, once
local function fill()
  local list = V.Settings().de
  if #list == 0 or V.testing or not V.InRaid() or not V.Officer(V.Me()) then return end
  local s, here, there = state(), raid(), {}
  for _, listed in ipairs(list) do
    local name = V.Resolve(listed, here)
    if name and not here[name].off then there[#there + 1] = name end
  end
  local function first(taken)
    for _, name in ipairs(there) do
      if name ~= taken then return name end
    end
  end
  local de, de2 = s.de, s.de2
  if not s.byde then s.de = first(s.byde2 and s.de2) end
  if not s.byde2 then s.de2 = first(s.de) end
  if not s.byde and not s.said.de and iAmMaster() then announceDe(s, s.de) end
  if de ~= s.de or de2 ~= s.de2 then P.Changed() end
end

local function guildList()
  local list = V.Settings().de
  if #list == 0 then return nil end
  local shown = table.concat(list, ", ", 1, math.min(#list, 3))
  return "Guild list: " .. shown .. (#list > 3 and " and " .. #list - 3 .. " more" or "") .. "."
end

-- name, choices, the value now, the words behind the choices, what a choice does, why it is grey
local function options()
  local out = {}
  local function add(name, choices, get, set, note, why) out[#out + 1] = { name = name, choices = choices, get = get, set = set, note = note, why = why } end
  add("Picking up", switch("I pick up by hand", "The addon picks up for me"), function(s) return counts(s.on) end,
    function(s, v) s.on = v if v then announce() end end, "Needs master loot with you as loot master. Hold Shift at a corpse to take nothing.")
  add("On Award", switch("I hand out by trade", "Give from the open corpse"), function(s) return s.corpse and true or false end,
    function(s, v) s.corpse = v or nil end, nil, function(s) return counts(s.on) and "Not needed: loot is picked up by itself" or nil end)
  out[1].unchosen = function(s) return s.on == nil end
  add("Trades of won items", switch("I press Trade myself", "Accept by itself"), function() return counts(db.accept) end,
    function(_, v) db.accept = v end, "For won items only, while you are the loot master.", function() return lacks("AcceptTrade") end)
  out[#out].unchosen = function() return db.accept == nil end
  add("What dropped", switch("Say nothing", "Say it in raid chat"), function() return counts(db.sayDrop) end,
    function(_, v) db.sayDrop = v end, "From the loot master's addon, after each boss.")
  out[#out].unchosen = function() return db.sayDrop == nil end
  add("Group loot", switch("Off", "Everybody passes, I take the loot"), function(s) return s.group and true or false end,
    function(_, v) setGroup(v) end, "For the raid leader or loot master.",
    function(s) return not s.group and not (V.testing or leads() or iAmMaster()) and "Only the raid leader or loot master can switch this on" or lacks("RollOnLoot") end)
  for _, f in ipairs({ { "Rare items", "rare", " Epic and better always come to you." }, { "Uncommon items", "unc", "" } }) do
    add(f[1], targets, function(s) return s[f[2]] end, function(s, v) s[f[2]] = v end, f[3]:sub(2))
  end
  add("Collector (guild bank)", people, function(s) return s.collector or false end, function(s, v) s.collector = v or nil end, "Somebody in the raid, or nobody.")
  add("Disenchanter", people, function(s) return s.de or false end, function(s, v) s.de, s.byde = v or nil, true announceDe(s, v) end,
    "Somebody in the raid, or nobody. Named in raid chat once.")
  out[#out].listed = true
  add("Second disenchanter", people, function(s) return s.de2 or false end, function(s, v) s.de2, s.byde2 = v or nil, true end,
    "Used when the first is offline or not in the raid.")
  return out
end

local function lineOf(o, value)
  if o.choices == people then return o.note end
  local words = others(o.choices(), value)
  return o.note and words .. " " .. o.note or words
end

local function paintForm(form)
  if not db then return end
  local s = state()  -- in the tour: its own night, with its invented people
  for i, o in ipairs(form.options) do
    local row, value = form.rows[i], o.get(s)
    local words = o.choices == people and (value or "Nobody") or wordOf(o.choices(), value)
    row:Set(words, o.listed and guildList() or o.unchosen and o.unchosen(s) and not guildRaid() and PUGS or lineOf(o, value))
    row:Able(o.why and o.why(s) or nil)
  end
end

-- for the Loot window's two lists: the same people and the same saved values as here
P.People = people
function P.Set(key, who)
  for _, o in ipairs(options()) do
    if o.name == (key == "de" and "Disenchanter" or "Collector (guild bank)") then o.set(state(), who or nil) end
  end
  P.Changed()
end

function P.Changed()
  for _, form in ipairs(forms) do
    if form.host:IsShown() then form:paint() end
  end
  U.Try(V.hub, "Paint")
end

-- builds the lists into host from x, y; room: how wide the lines behind them may be. -> {paint, rows, y (under them)}
-- which record its lists work on: the real one, or the tour's
function P.Use(store) db = store end

function P.Form(host, x, y, room)
  local form = { host = host, options = options(), rows = {}, paint = paintForm }
  for i, o in ipairs(form.options) do
    local row = U.Option(host, o.name, x, y, room, o.choices, function(v)
      o.set(state(), v)
      P.Changed()
    end)
    local high = T.high  -- as high as the longest line it can have, so that nothing moves
    local lines = {}
    if o.choices == people then lines[1] = o.note else
      for _, c in ipairs(o.choices()) do lines[#lines + 1] = lineOf(o, c[2]) end
      if o.unchosen then lines[#lines + 1] = PUGS end
    end
    for _, words in ipairs(lines) do
      row.line:SetText(words)
      high = math.max(high, math.ceil(row.line:GetStringHeight() or 0) + 4)
    end
    form.rows[i] = row
    y = y + high + 5
  end
  form.y = y
  forms[#forms + 1] = form
  return form
end

local FOOT = "Quest items, legendary items and anything that would bind to you without trade time stay on the corpse."
local ROOM = 300

P.Warnings = warnings
function P.Master() return V.InRaid() and iAmMaster() end
P.FOOT = FOOT

local function paint()
  if not (win and win:IsShown()) then return end
  win.form:paint()
  local list = warnings()
  win.warn:SetText(#list > 0 and "! " .. table.concat(list, "\n! ") or "")
end

local function build()
  local w = V.Window("SlowPatrolPick", "lootPick", "DIALOG", 16, -40)
  w.again = "/sp pick"
  V.Title(w, "Loot tonight")
  local wide = 2 * T.pad + U.OPTION + ROOM
  local y = 40
  local function text(colour, words)
    local t = U.Text(w, T.small, colour, true)
    t:SetPoint("TOPLEFT", T.pad, -y)
    t:SetWidth(wide - 2 * T.pad)
    t:SetText(words)
    y = y + math.ceil(t:GetStringHeight() or 0) + 8
    return t
  end
  U.On(CreateFrame("Frame", nil, w), "OnHide", function() U.Unchoose() end)  -- an open list goes with its window
  text(T.why, P.RESET)
  w.form = P.Form(w, T.pad, y, ROOM)
  y = w.form.y + 2
  text(T.why, FOOT)
  w.warn = text(T.amber, "")
  w:SetSize(wide, y + 110)
  return w
end

local painting = false
local function everySecond()
  painting = win:IsShown() and true or false
  if not painting then return end
  later(1, everySecond)
  paint()
end

-- the facts for the main window: who collects (only while this addon would pass on its rolls for them), what this officer set
function P.Facts()
  if not db then return nil end
  local s, out = state(), {}
  local r, guild = holder and raid()[holder], V.Guild()
  if r and not r.off and not s.group and inside() == true and guild and guild[V.Me()] then out.holder = holder end
  out.on = (s.on or s.on == nil and P.Master() and guildRaid()) and true or false
  out.auto, out.group, out.de = counts(s.on), s.group and true or false, s.de
  return out
end

function P.Toggle()
  if not db then return end
  if win and win:IsShown() then return win:Hide() end
  if not V.Officer(V.Me()) then return say("running loot is for officers") end
  win = win or build()
  win:Show()
  paint()
  if not painting then everySecond() end
end

-- ---------------------------------------------------------------- what the game says

local function joined()
  local now = V.InRaid() and not V.fake or false
  if now == inRaid then return end
  inRaid = now
  if not now then holder = nil return end
  if not V.InGuild() then return end
  V.Send(V.HAND, "G ?", "RAID")
  if state().group then V.Send(V.HAND, "G " .. V.Me(), "RAID") end
end

function P.Event(event, a, b, c, _, e)
  if not db then return end
  if event == "LOOT_OPENED" then
    corpseOpen, atCorpse = true, nil
    atCorpse = guildRaid()
    dropped()
    pickUp(1)
  elseif event == "LOOT_CLOSED" then
    corpseOpen, atCorpse = false, nil
    local it = job
    job, queue = nil, {}
    if it and it.checking then check(1) end  -- the bags decide
    finish()
  elseif event == "LOOT_SLOT_CLEARED" then
    if job and main.plain(a) == job.slot then done(job) end
  elseif event == "UI_ERROR_MESSAGE" then
    if job then job.error = main.plain(b) end
  elseif event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then
    local what = tostring(main.plain(b))
    if main.plain(a) == "SlowPatrolRaidTools" and (what:find("LootRoll") or what:find("RollOnLoot")) then
      once("rolls", "this game does not let the addon roll or pass: do it by hand, whatever it just said.")
    elseif main.plain(a) == "SlowPatrolRaidTools" and what:find("SetLootMethod") then
      say("the game did not let the addon set master loot: set it by hand.")
    elseif job and main.plain(a) == "SlowPatrolRaidTools" then
      if job.checking then state().pending = nil end
      job, queue, tally = nil, {}, nil
      say("this game does not let the addon hand out loot: pick it up by hand.")
    end
  elseif event == "BAG_UPDATE_DELAYED" then
    if casting then report() elseif db.got and #db.got > 0 then snapshot = bags() end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    if main.plain(a) ~= "player" or main.plain(c) ~= DISENCHANT or not db.got or #db.got == 0 then return end
    if casting then report(true) end
    local this = { base = snapshot or bags() }
    casting = this
    later(20, function()
      if casting == this then report(true) end
    end)
  elseif event == "START_LOOT_ROLL" then
    roll(main.plain(a), 1)
  elseif event == "CONFIRM_LOOT_ROLL" then
    local id = main.plain(a)
    local r, s = mine[id], state()
    if r and r.raid and s.group and not (s.nobop and r.bop) and type(ConfirmLootRoll) == "function" then pcall(ConfirmLootRoll, id, main.plain(b)) end
  elseif event == "ENCOUNTER_END" then
    local won = main.plain(e)
    if won == 1 or won == true then
      boss, state().again = GetTime(), true
      rescue()
    end
  elseif event == "GROUP_ROSTER_UPDATE" then
    joined()
    fill()
  elseif event == "PARTY_LOOT_METHOD_CHANGED" then
    later(1, rescue)  -- the method can lag behind its event
    paint()
  elseif event == "PLAYER_REGEN_ENABLED" then
    for where, w in pairs(waiting) do
      waiting[where] = nil
      popup(where, unpack(w))
    end
    rescue()
  end
end

-- the night's line goes out with the loot master's first row of the list
local function firstRow()
  local s = state()
  if s.said.loot or V.testing or not V.Officer(V.Me()) or not iAmMaster() then return end
  if not (s.on or V.GuildRaid()) then return end
  for _, r in ipairs(V.hand and V.hand.Rows and V.hand.Rows() or {}) do
    if (r.t or 0) >= (s.from or 0) then return announce() end
  end
end

local function beat()
  C_Timer.After(5, beat)
  U.Try({ go = function()
    state()
    joined()
    fill()
    rescue()
    firstRow()
  end }, "go")
end

function P.Loaded(shared, store)
  main, db = shared, store
  if not db.pickv then  -- once: up to 1.17.0 every new night wrote accept = false, also for who never chose it
    db.pickv = 1
    if db.accept == false then db.accept = nil end
  end
  if V.hand then
    if V.hand.Handed then pcall(V.hand.Handed, handed) end
    if V.hand.Traded then pcall(V.hand.Traded, traded) end
  end
  local s = state()
  if s.pending then C_Timer.After(5, function() check(1) end) end  -- a /reload in the middle of a check
  C_Timer.After(3, beat)
end

V.pick = P
ns.LootPick = P
return P
