-- Loot, the officer's part: putting items up, collecting answers and rolls, awarding, and changing what was awarded.
-- Only officers use it and nothing else needs it (it could load on demand). Officer only is who may act: everything it
-- shows is what any raider may see, because the screen may be streamed.
local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end
local L, U, V = ns.Loot, ns.UI, ns.LootVote
local T = U.T
local M = {}  -- published at the end, like ns.LootVote

local LAST = 3             -- seconds left once everybody has answered: time to correct a slip
local AWAY = 120           -- offline this long, a vote no longer waits for them
local EPIC, KEEP, AGAIN, RECENT = 4, 12 * 3600, 15, 1800  -- quality; seconds: a kept vote, the least time after a /reload, an award that may still lie on the corpse
local WAIT, GATHER = 30, 6  -- seconds: how long after asking a raider's copy of a vote is taken; how long the copies are collected
local EPOCH = 1700000000  -- flag numbers stay under 10 digits (the website's limit) and do not start over after a lost saved file
local VOTE = "SPVOTE"
local main, db
M.votes = {}
local ticking = false
local drops = {}         -- links in the loot window, epic or better, while it is open
local waiting = false    -- kept votes that are not yet announced again after a /reload
local asked              -- when this login asked the raid which votes of mine it holds
local back = {}          -- votes the raiders held and a crash lost, not yet announced
local win

local function say(text) print("SlowPatrol: " .. text) end
local function fighting() return type(InCombatLockdown) == "function" and InCombatLockdown() and true or false end
local function today() return V.night and U.Try(V.night, "Key") or date("%Y-%m-%d", V.Now() - 6 * 3600) end
local function has(t, key) return type(t) == "table" and type(t[key]) == "function" end

-- which record it works on: the real one, or that of a test
function M.Use(store)
  db = store
  db.moves = type(db.moves) == "table" and db.moves or {}  -- answers an officer moved: who, from, to, when
  db.votes = type(db.votes) == "table" and db.votes or {}
  db.finished = type(db.finished) == "table" and db.finished or {}  -- numbers of votes that are over: a raider's copy never brings one back
  M.votes = db.votes
  U.Try(M, "Reset")
end

local function find(id)
  for _, v in ipairs(M.votes) do
    if v.id == id then return v end
  end
end

local function priority(name)
  local s = V.Settings()
  return (select(3, L.Of(V.Standings(), name, s.base, s.alts)))
end

-- what a vote keeps about filters and requests; also for a vote kept by an older version
local function fill(v)
  for _, k in ipairs({ "check", "have", "out", "let", "why", "later", "laterRoll", "asks", "added", "src", "flagged" }) do v[k] = v[k] or {} end
  return v
end

-- recipes of a profession from our record, per person: awards that stand, not disenchanted, not a pug's
local function recipesOf(prof, alts)
  local entries = V.Entries()
  local undone, out = V.Undone(entries), {}
  for id, e in pairs(entries) do
    if (e.kind == "gp" or e.kind == "import") and e.who and e.item and not e.pug and e.why ~= "disenchant" and not undone[id]
      and V.Recipe(e.item) == prof then
      local who = L.Person(alts, e.who)
      out[who] = (out[who] or 0) + 1
    end
  end
  return out
end

-- marks the rows of the guild crafters: only the officer who pasted the website's text has the list
local function crafted(v, rows)
  local list = db.crafters and db.crafters[v.recipe]
  if not list then return end
  local here = {}
  for _, r in ipairs(rows) do
    if not r.pug then here[r.name] = r end
  end
  local alts, guild = V.Settings().alts, V.Guild()
  local counts = recipesOf(v.recipe, alts)
  for _, listed in ipairs(list) do
    local name = V.Resolve(listed, here)
    if name then
      local rank = guild and guild[name] and guild[name].rank
      here[name].craft = { group = db.rankgroup and db.rankgroup[rank] or "r", count = counts[L.Person(alts, name)] or 0 }
    end
  end
end

local function rowsOf(v)
  local rows = L.Rows(v, priority)
  if v.recipe then crafted(v, rows) end
  return rows, L.Decide(v, rows)
end

-- answers, without those the filter gave: being left out is not an answer
local function answered(v)
  local n = L.Answered(v)
  for _ in pairs(v.out or {}) do n = n - 1 end
  return n
end

local function leftOut(v)
  local out = {}
  for name in pairs(v.out or {}) do out[#out + 1] = name end
  table.sort(out)
  return out
end

local function answering()
  local n = 0
  for _ in pairs(V.Group()) do n = n + 1 end
  return n
end

-- while a vote is open: used by /sp test, which then does not start
function M.Open()
  for _, v in ipairs(M.votes) do
    if v.open then return true end
  end
  return false
end

local function pugHere()
  local guild = V.Guild()
  if not guild then return false end
  for name in pairs(V.Group()) do
    if not guild[name] then return true end
  end
  return false
end

-- the price for this player: a hunter's ranged weapon costs more
local function cost(v, name, tier)
  local price, class, loc = v.price, V.Class(name), V.EquipLoc(v.item)
  if not v.fixed and class == "HUNTER" and L.SlotOf(loc) == "ranged" then price = L.Price(V.Settings(), v.item, loc, class) end
  return L.Cost(price, tier.pct)
end

-- ---------------------------------------------------------------- the vote

-- after the close: ask for the rolls that are still needed, and tell everyone how it stands
function M.Progress(v)
  if v.open or v.awarded then return M.Paint() end
  local rows, d = rowsOf(fill(v))
  v.need = d.need
  local typed, me, tie = { [100] = {}, [99] = {} }, V.Me(), {}
  for _, n in ipairs(d.need) do
    local round = n.again or 0
    if v.asked[n.name] ~= round then
      v.asked[n.name] = round
      if n.again then tie[#tie + 1] = n.name end
      if n.name == me then
        V.Dice(n.range)
      elseif v.addon[n.name] then
        V.Send(VOTE, "T " .. v.id .. " " .. n.range, "WHISPER", v.addon[n.name])
      else
        table.insert(typed[n.range], n.name)
      end
    end
  end
  if #tie > 0 then V.Say(v.name .. ": tie, roll again: " .. table.concat(tie, ", ")) end
  for _, range in ipairs({ 100, 99 }) do
    if #typed[range] > 0 then
      V.Say(v.name .. ": " .. table.concat(typed[range], ", ") .. " - type " .. (range == 100 and "/roll" or "/roll 99"))
    end
  end
  for i, text in ipairs(L.ResultMessages(v.id, rows)) do V.Send(VOTE, text, "RAID", nil, "R" .. v.id .. "." .. i) end
  V.Results(v.id, me, rows, true)
  M.Paint()
end

function M.Close(v)
  if not v.open or waiting then return end
  v.open = false
  V.Send(VOTE, "C " .. v.id, "RAID")
  V.Closed(v.id, V.Me())
  M.Progress(v)
end

-- name -> since when this game has seen them offline. Not saved: after a /reload it counts from then
local gone = {}

-- looks who is offline, also between votes; with a name: that one has been away for so long already (the practice raid)
function M.Seen(name, ago)
  local now = GetTime()
  if name then
    gone[name] = now - ago
    return
  end
  local here = {}
  for _, unit in ipairs(main.groupUnits()) do
    local who = main.unitName(unit)
    if who then
      here[who] = true
      local on = main.plain(UnitIsConnected(unit))
      if on == true then gone[who] = nil elseif on == false then gone[who] = gone[who] or now end  -- unreadable: as it was
    end
  end
  for who in pairs(gone) do
    if not here[who] then gone[who] = nil end  -- kept while they are in the raid
  end
end

-- Everybody has answered, and every pug has rolled: the vote need not run on. Somebody the game does not name now is somebody to wait for,
-- somebody long offline is not (their row stays without an answer)
local function everybody(v)
  if not V.fake then M.Seen() end
  local n, away = 0, 0
  for name in pairs(V.Group()) do
    n = n + 1
    local r = v.answers[name]
    if not (r and (r.tier or r.roll)) then
      if not (gone[name] and GetTime() - gone[name] >= AWAY) then return false end
      away = away + 1
    end
  end
  if L.Answered(v) + away < answering() then return false end
  return V.fake and true or n >= #main.groupUnits()
end

local function early(v)
  if not v.open or not everybody(v) then return end
  v.ends = math.min(v.ends, GetTime() + LAST)
  v.warned = true  -- no countdown for a vote that ends early
end

-- one raid chat line near the end, for people without the addon; items put up together share it. v.warned is kept with the vote: never
-- twice, also after a /reload
function M.Countdown()
  if V.Locked() then return end
  local names, words, had = {}, {}, {}
  for _, v in ipairs(M.votes) do
    local left, waits = v.ends - GetTime(), false
    if v.open and not v.warned and v.secs > 5 and left <= 5.01 and left > 0 then
      v.warned = true
      for _, list in ipairs({ V.Without() }) do  -- the third list is part of the first
        for _, name in ipairs(list) do
          local r = v.answers[name]
          waits = waits or not (r and (r.tier or r.roll))
        end
      end
    end
    if waits and not everybody(v) then
      names[#names + 1] = v.name
      for _, t in ipairs(v.tiers) do
        if not had[t.key] then had[t.key], words[#words + 1] = true, t.key end
      end
    end
  end
  if #names == 0 then return end
  local list = table.concat(names, ", ")
  V.Say(("5s left: %s. Whisper %s or pass."):format(#list > 150 and #names .. " items" or list, table.concat(words, ", ")))  -- 255 is the most a line holds
end

-- one more answer or pug roll while the vote runs: everybody sees the count
local function counted(v)
  V.Send(VOTE, ("N %s %d %d"):format(v.id, answered(v), answering()), "RAID", nil, "N" .. v.id)
  V.Count(v.id, V.Me(), answered(v), answering())
  early(v)
end

local function clock()
  local open = false
  if waiting then ticking = false return end
  for _, v in ipairs(M.votes) do
    if v.open then
      open = true
      V.Hold(v)
      if not V.Locked() then
        early(v)  -- somebody's two minutes offline may have passed
        if GetTime() >= v.ends then M.Close(v) end
      end
    end
  end
  if open then U.Try(M, "Countdown") end
  M.PaintClock()
  ticking = open
  if open then C_Timer.After(1, clock) end
end

local function start()
  if not ticking then ticking = true C_Timer.After(1, clock) end
end

-- After a /reload or a disconnect: once the raid and the guild can be read again the open votes are announced again, with some time left for
-- the answers that were whispered into the void, and the closed ones ask again for the rolls nobody noted.
-- An award of mine that comes in from the others: this game crashed before it was saved. The kept vote on that item is then finished
function M.Stored(e)
  if e.kind ~= "gp" or L.Seq(e.id) ~= V.Me() then return end
  for _, v in ipairs(M.votes) do
    if v.kept and v.item == e.item and not v.awarded and e.t >= (v.opened or v.till - v.secs) then
      v.open, v.awarded = false, e
      return
    end
  end
end

-- the raid and the guild can be read, and what is sent goes out
local function ready() return not V.testing and not ns.practice and V.InRaid() and V.Officer(V.Me()) and not V.Locked() end

-- an open vote once more, under its own number
local function announce(v)
  local secs = math.max(AGAIN, math.ceil(v.till - V.Now()))
  v.ends, v.till = GetTime() + secs, V.Now() + secs
  V.Send(VOTE, L.OpenMessage({ id = v.id, item = v.item, secs = secs, price = v.price, tiers = v.tiers }), "RAID")
  V.Send(VOTE, "K " .. v.id .. " 1", "RAID")
  V.Opened({ id = v.id, item = v.item, secs = secs, price = v.price, tiers = v.tiers }, V.Me())
  V.Checks(v.id, V.Me())
end

-- the game takes 255 bytes: a longer vote would reach nobody, without a word
local function tooLong(v, what)
  local size = #L.OpenMessage(v)
  if size <= 255 then return false end
  say(("%s: %s, the vote is too long for the game (%d of 255 bytes). Shorten the tier names on the website."):format(v.name, what, size))
  return true
end

local function resume()
  if not waiting then return end
  if not ready() then return C_Timer.After(5, resume) end
  waiting = false
  for _, v in ipairs(M.votes) do
    if v.open then
      announce(v)
    elseif not v.awarded then
      v.asked = {}
      M.Progress(v)
    end
  end
  start()
  M.Paint()
end

-- A crash saves nothing: once per login the raiders' addons are asked which votes of mine they hold (M.Back takes the answers)
-- the same function every time, so that the practice raid knows the loop for one
local function ask() U.Try(M, "Ask") end
function M.Ask()
  if not ready() then return C_Timer.After(5, ask) end
  asked = GetTime()
  V.Send(VOTE, "L " .. KEEP, "RAID")
  U.Try(V, "Hello")  -- and the record, now: an award the crash lost should be here before its vote is
end

local MOST_BACK = 20  -- votes that come back at once
local ended = {}  -- votes the raiders say are over: id -> { item, who = the winner, opened }
local used = {}  -- awards that already stand for a vote, so that a late answer does not count one twice

-- an award in the record of `item` since `opened`, to `who` or to anybody, by any officer: one vote's each (`used`)
local function award(used, item, opened, who)
  local entries = V.Entries()
  local undone = V.Undone(entries)
  for id, e in pairs(entries) do
    if e.kind == "gp" and e.item == item and e.t >= opened and (not who or e.who == who) and not undone[id] and not used[id] then
      used[id] = true
      return e.who or "somebody"
    end
  end
end

-- the price and tiers the settings say for this item today
local function mine(item)
  local set, recipe = V.Settings(), V.Recipe(item)
  if V.RollOnly(item) then return 0, L.RollTiers() end
  local full = recipe and set.recipe.gp or not recipe and L.Price(set, item, V.EquipLoc(item)) or nil
  return full, recipe and L.RecipeTiers(set.recipe) or set.tiers
end

local function tiersOf(tiers)
  return (L.OpenMessage({ id = "-", item = 0, secs = 0, price = 0, tiers = tiers }):match("^O %- 0 0 0 (.+)$"))
end

-- the copy to use of one vote, the one that agrees with the settings if there is one, and what the loot master should know about it
local function choose(c)
  local full, tiers = mine(c.item)
  local want, best = tiersOf(tiers)
  for _, o in ipairs(c.copies) do
    if o.price == full and tiersOf(o.tiers) == want then best = o break end
  end
  best = best or c.copies[1]
  local notes, name = {}, V.ItemName(c.item)
  if best.bare then notes[1] = name .. ": the copy was too long to carry its tiers, yours are used." end
  for _, o in ipairs(c.copies) do
    if o.price ~= best.price then
      notes[#notes + 1] = ("%s: the raiders' copies differ (price %d and %d), %d is used."):format(name, o.price, best.price, best.price)
      break
    elseif tiersOf(o.tiers) ~= tiersOf(best.tiers) then
      notes[#notes + 1] = name .. ": the raiders' copies differ in their tiers."
      break
    end
  end
  if full and best.price ~= full then notes[#notes + 1] = ("%s: price %d in the copy, %d in your settings."):format(name, best.price, full) end
  if tiersOf(best.tiers) ~= want then notes[#notes + 1] = name .. ": the tiers in the copy differ from your settings." end
  return best, full, notes
end

local function build(c, open, full)
  local v = fill(L.NewVote({ id = open.id, item = open.item, name = V.ItemName(open.item), price = open.price,
    fixed = open.price ~= full and open.price or nil, tiers = open.tiers, secs = open.secs, ends = GetTime(), till = c.opened + open.secs,
    asked = {}, addon = {}, night = today() }))
  local recipe = V.Recipe(open.item)
  if recipe then
    local prof, need = V.Requirement(open.item)
    v.recipe, v.profession, v.need_skill = recipe, prof or L.PROFESSIONS[recipe], need
  end
  v.kept, v.opened, v.back = true, c.opened, true
  return v
end

local function bringBack() U.Try(M, "BringBack") end
function M.BringBack()
  if not ready() then return C_Timer.After(5, bringBack) end
  local list, over = back, ended
  back, ended = {}, {}  -- the awards are looked at only now: the others' records had time to come in
  table.sort(list, function(a, b) return a.opened < b.opened end)
  for _, v in ipairs(M.votes) do
    if v.awarded then used[v.awarded.id] = true end
  end
  for _, d in pairs(over) do
    if not d.who then
      say(V.ItemName(d.item) .. ": not run again, the raiders say it is over. Put it up again if there was a second.")
    elseif not award(used, d.item, d.opened, d.who) then
      say(("%s: not run again, the raiders say %s won it."):format(V.ItemName(d.item), d.who))
    end
  end
  local names, more = {}, 0
  for _, c in ipairs(list) do
    local got = not db.finished[c.id] and award(used, c.item, c.opened)
    if got then
      say(("%s: not run again, %s got one meanwhile. Put it up again if there was a second."):format(V.ItemName(c.item), got))
    elseif not db.finished[c.id] then
      if #names == MOST_BACK then
        more = more + 1
      else
        local open, full, notes = choose(c)
        local v = build(c, open, full)
        if not tooLong(v, "not run again") then
          for _, note in ipairs(notes) do say(note) end
          names[#names + 1] = v.name
          M.votes[#M.votes + 1] = v
          announce(v)
          M.Filter(v)
        end
      end
    end
  end
  if more > 0 then say(("%d more votes were held and are not run again: %d at once is the most."):format(more, MOST_BACK)) end
  if #names == 0 then return end
  local one, words = #names == 1, table.concat(names, ", ")
  say(("%d %s back after the crash: %s. %s again for a moment."):format(#names, one and "vote is" or "votes are", words,
    one and "It runs" or "They run"))
  local function whisper()  -- one line, and only when somebody here has no addon
    local lacks, pugs = V.Without()
    local pug = false
    for _, name in ipairs(pugs) do pug = pug or not V.HasAddon(name) end
    if #lacks == 0 and not pug then return end
    V.Say((#words > 150 and #names .. " items" or words) .. ": the vote runs again"
      .. (#lacks > 0 and ", whisper your answer once more." or ".") .. (pug and " Pugs without the addon: roll again." or ""))
  end
  if V.AskNew() then C_Timer.After(5, whisper) else whisper() end
  start()
  M.Paint()
end

local function inTime(age) return asked and GetTime() - asked <= WAIT and V.Officer(V.Me()) and age <= KEEP end
local function gather()  -- the answers come in one by one
  if not next(ended) and #back == 0 then C_Timer.After(GATHER, bringBack) end
end

-- "B": a raider's addon holds a running vote of mine, seen `age` seconds ago
function M.Back(open, age)
  if not inTime(age) or find(open.id) or db.finished[open.id] then return end
  if not open.tiers then open.tiers, open.bare = select(2, mine(open.item)), true end
  for _, c in ipairs(back) do
    if c.id == open.id then
      c.copies[#c.copies + 1] = open
      return
    end
  end
  gather()
  V.ItemName(open.item)  -- asking the name loads it
  back[#back + 1] = { id = open.id, item = open.item, opened = V.Now() - age, copies = { open } }
end

-- "D" for a vote that came back already: a winner takes it off; without one it stays, so that a made-up "D" takes nothing unseen
local function late(v, who)
  if not v.back or v.awarded or v.settled then return end
  if not who then
    if v.overSaid then return end  -- several raiders say the same: one line a vote
    v.overSaid = true
    return say(v.name .. ": the raiders say this vote was over. Take it off if it is.")
  end
  M.TakeOff({ vote = v })
  if v.settled then say(("%s: taken off, the raiders say %s won it. Put it up again if there was a second."):format(v.name, who))
  else say(("%s: the raiders say %s won it. Take it off."):format(v.name, who)) end
end

-- "D": a raider's addon holds a vote of mine that is over: a winner, gone to the disenchanter or the bank, or taken back
function M.Done(id, item, who, age)
  if not inTime(age) then return end
  local v = find(id)
  if v then return late(v, who) end
  if db.finished[id] or ended[id] then return end
  gather()
  db.finished[id] = V.Now()
  ended[id] = { item = item, who = who, opened = V.Now() - age - 2 }  -- `age` is rounded down, clocks differ by a moment
end

function M.Loaded(shared, store)
  main = shared
  local keep, gone = {}, {}
  for _, r in ipairs(type(store.hand) == "table" and store.hand or {}) do  -- before 1.1.0 such a vote was never marked
    if type(r) == "table" and r.vote and r.state == "handed" and r.purpose ~= "won" then gone[r.vote] = true end
  end
  store.finished = type(store.finished) == "table" and store.finished or {}
  for id, t in pairs(store.finished) do
    if V.Now() - t >= KEEP then store.finished[id] = nil end
  end
  for _, v in ipairs(type(store.votes) == "table" and store.votes or {}) do  -- an awarded one is in the record: it never comes back
    if type(v) == "table" and v.id then
      if v.awarded or v.settled or gone[v.id] then
        store.finished[v.id] = V.Now()
      elseif type(v.till) == "number" and V.Now() - v.till < KEEP then
        v.ends, v.kept = GetTime() + v.till - V.Now(), true
        keep[#keep + 1] = fill(v)
      end
    end
  end
  store.votes = keep
  M.Use(store)
  waiting = #keep > 0
  if waiting then C_Timer.After(5, resume) end
  C_Timer.After(5, ask)
  local function link(text) U.Try(M, "Link", text) end
  if type(hooksecurefunc) == "function" then  -- a shift-click on an item, whichever of these this client has
    for _, name in ipairs({ "HandleModifiedItemClick", "ChatEdit_InsertLink" }) do
      if type(_G[name]) == "function" then pcall(hooksecurefunc, name, link) end
    end
    if has(ChatFrameUtil, "InsertLink") then pcall(hooksecurefunc, ChatFrameUtil, "InsertLink", link) end
  end
end

local lying = {}  -- the items of the open loot window: handed out from there
local function fromBags(link)
  local item = link and tonumber(link:match("item:(%d+)"))
  if item and not lying[item] then U.Try(V.hand, "FromBags", link) end
end

-- raid chat, for who gets no vote window: how to answer. Nobody without one: nothing is said
function M.Tell(v, shown)
  if not v.open then return end
  local lacks, pugs = V.Without()
  local secs, words = math.ceil(v.ends - GetTime() - 0.01), {}
  if #lacks + #pugs == 0 then return end
  v.quiet = nil
  for i, t in ipairs(v.tiers) do words[i] = t.key end
  if v.recipe then
    V.Say(("Loot: %s - %sWhisper me need or pass within %ds; roll only if you can learn it now."):format(shown,
      v.need_skill and ("needs %s %d. "):format(v.profession, v.need_skill) or "", secs))
  elseif #lacks == 0 then
    V.Say(("Loot: %s - pugs: roll within %ds."):format(shown, secs))
  else
    V.Say(("Loot: %s - whisper me %s or pass within %ds."):format(shown, table.concat(words, ", "), secs))
  end
end

-- the vote time is per item of one Put up all: with n items put up together everybody has n times as long. What already runs does not count.
-- 600: what every addon takes at most
local function share(n) return math.min(600, V.Settings().secs * n) end

-- puts an item up; true when it is up. link: an item link; price: typed, for an item the addon knows no price for; secs: another time than usual
function M.Put(link, price, name, secs, held)
  local me = V.Me()
  if not V.Officer(me) then return say("only officers put loot up") end
  if not V.InRaid() then return say("you are not in a raid group") end
  if V.Lacks("put") then return say(V.Lacks("put")) end
  if V.Locked() then
    return say("chat is locked in a boss fight: put it up after the fight")
  end
  local item = tonumber(link:match("item:(%d+)"))
  if not item then return say("type /sp loot, a space, and shift-click the item (add a GP price if the addon knows none)") end
  name = link:match("%[(.-)%]") or name or V.ItemName(item)
  resume()
  local set = V.Settings()
  secs = secs or share(1)
  local recipe = V.Recipe(item)  -- a recipe: Need or Pass, at the price of the website's recipe line
  local roll = V.RollOnly(item)  -- Roll or Pass: the checkbox of Raid control decides, not a typed price
  if roll and price then
    say(name .. " is Roll or Pass: the price is not used. To vote by points, untick Roll or Pass in Raid control.")
    price = nil
  end
  local full = roll and 0 or price or recipe and set.recipe.gp or not recipe and L.Price(set, item, V.EquipLoc(item)) or nil
  if not full then return say("no price known for " .. name .. ": /sp loot <item> <GP>") end
  db.seq = (db.seq or 0) + 1
  local v = fill(L.NewVote({ id = (V.Now() % 1000000) .. "." .. db.seq, item = item, name = name, price = full, fixed = price,
    tiers = roll and L.RollTiers() or recipe and L.RecipeTiers(set.recipe) or set.tiers, secs = secs, ends = GetTime() + secs,
    till = V.Now() + secs, asked = {},
    addon = {}, night = today() }))
  v.opened = V.Now()  -- v.till moves with every announcement, this does not
  if tooLong(v, "not put up") then return end
  if recipe then
    local prof, need = V.Requirement(item)
    v.recipe, v.profession, v.need_skill = recipe, prof or L.PROFESSIONS[recipe], need
  end
  if (set.pug or pugHere()) and db.startSaid ~= v.night then
    db.startSaid = v.night
    V.Say(L.PUG_START)
  end
  V.Send(VOTE, L.OpenMessage(v), "RAID")
  V.Send(VOTE, "K " .. v.id .. " 1", "RAID")  -- this addon handles checks: theirs may leave their player out
  v.quiet = true
  local shown = link:find("|H") and link or name
  if secs > 15 and V.AskNew() then C_Timer.After(5, function() U.Try(M, "Tell", v, shown) end) else M.Tell(v, shown) end
  fromBags(link)
  M.votes[#M.votes + 1] = v
  M.Filter(v)
  if not fighting() then M.Show(true) end
  V.Opened({ id = v.id, item = item, secs = v.secs, price = full, tiers = v.tiers }, me)
  V.Checks(v.id, me)
  start()
  M.Paint()
  return true
end

-- "<link> [GP]", as typed
function M.PutText(text)
  local link, price = text:match("^%s*(.-)%s+(%d+)%s*$")
  return M.Put(link or text, tonumber(price))
end

-- ---------------------------------------------------------------- the loot window

local function idOf(link) return tonumber(link:match("item:(%d+)")) end

-- the quality of a slot of the loot window; nil when it cannot be read: then the item is listed
local function quality(i)
  local ok, _, _, _, _, q = pcall(GetLootSlotInfo, i)
  q = ok and main.plain(q)
  return type(q) == "number" and q or nil
end

-- LOOT_READY, LOOT_OPENED, LOOT_SLOT_CLEARED, LOOT_CLOSED
function M.Loot(event)
  if not db then return end
  drops, lying = {}, {}
  if event ~= "LOOT_CLOSED" and not V.Lacks("loot") then
    for i = 1, main.plain(GetNumLootItems()) or 0 do
      local ok, link = pcall(GetLootSlotLink, i)
      link = ok and main.plain(link)
      if type(link) == "string" and idOf(link) then lying[idOf(link)] = true end
      if type(link) == "string" and idOf(link) and (quality(i) or EPIC) >= EPIC then drops[#drops + 1] = link end
    end
  end
  M.Paint()
end

-- what became of the item in row i already: "up", "given" (awarded in the last half hour), or nil. Two of the same are two items
local function state(i)
  local item, before, up, given = idOf(drops[i]), 0, 0, 0
  for k = 1, i - 1 do
    if idOf(drops[k]) == item then before = before + 1 end
  end
  for _, v in ipairs(M.votes) do
    if v.item == item and not v.awarded and not v.settled then up = up + 1 end
  end
  local entries = V.Entries()
  local undone
  for id, e in pairs(entries) do
    if e.kind == "gp" and e.item == item and V.Now() - e.t < RECENT then
      undone = undone or V.Undone(entries)
      if not undone[id] then given = given + 1 end
    end
  end
  return before < up and "up" or before < up + given and "given" or nil
end

-- an alt-clicked item (bags, loot window, a link in chat), or a shift-clicked one while the item field has the cursor
function M.Link(link)
  link = main.plain(link)
  if type(link) ~= "string" or not idOf(link) then return end
  if type(IsAltKeyDown) == "function" and IsAltKeyDown() then
    if V.InRaid() and V.Officer(V.Me()) then M.Single(link) end
    return
  end
  if not (win and win:IsShown() and win.field:IsShown() and win.field:HasFocus()) then return end
  if type(IsShiftKeyDown) == "function" and not IsShiftKeyDown() then return end  -- ctrl-click is the dressing room
  win.field:SetText(link)
end

-- an answer, from the addon (sender: where to whisper back) or from a whisper
local function isPug(name)
  local guild = V.Guild()
  return guild and not guild[name] and true or false
end

function M.Answered(id, from, tier, sender, how)
  local v = find(id)
  if not v or v.settled or not V.Group()[from] or isPug(from) then return end  -- pugs only roll
  fill(v)
  if sender then v.addon[from] = sender end
  if v.out[from] then  -- kept until an officer lets it count
    if tier ~= "pass" and v.open and L.Tier(v.tiers, tier) then
      v.later[from], v.src[from] = tier, how or "addon"
      M.Paint()
    end
    return
  end
  if not L.Answer(v, from, tier) then return end
  v.src[from] = how or "addon"
  counted(v)
  M.Paint()
end

-- the planned start of tonight's raid (it counts until 05:00 like the site), else when this addon's night began
local function freeze()
  local now, at = V.Now(), nil
  for _, p in ipairs(V.Settings().nights) do
    if p.start <= now and now < p.stop + 6 * 3600 and (not at or p.start > at) then at = p.start end
  end
  return at or V.night and V.night.Start and V.night.Start()
end

-- "C": a raider's own choice for the item of a vote, from their own list. Kept with the vote only
function M.Choice(id, from, at, letter)
  local v, guild = find(id), V.Guild()
  if not (v and v.open and not v.settled and from and V.Group()[from] and guild and guild[from]) then return end
  local f = freeze()
  if at > V.Now() + 300 or f and at >= f then return end
  v.wish = v.wish or {}
  if v.wish[from] and v.wish[from].at > at then return end
  v.wish[from] = { at = at, letter = letter }
  M.Paint()
end

-- -> the list a line's cell goes by, and whether that is the raider's own newer choice
function M.CellList(v, name)
  local list, c = V.ListOf(name), v.wish and v.wish[name]
  if name == V.Me() then  -- your own list is read directly, and it freezes with the raid like everybody's
    local mine, f = V.MyWish(), freeze()
    if mine and (not list or mine.at > list.at) and not (f and mine.at >= f) then return mine, true end
  end
  if c and (not list or c.at > list.at) then
    return { at = c.at, items = { [v.item] = c.letter ~= "x" and c.letter or nil } }, true
  end
  return list
end

-- ---------------------------------------------------------------- left out by the filter, and asking to answer

local function moved(v)
  if v.open then
    counted(v)
    M.Paint()
  else
    M.Progress(v)
  end
end

local function leave(v, name, code)
  local r = v.answers[name]
  if not r then
    r = { name = name }
    v.answers[name] = r
  end
  if r.tier and r.tier ~= "pass" and not r.pug then v.later[name] = r.tier end
  r.tier, v.out[name] = "pass", code
end

-- back in: what they answered or rolled meanwhile counts from now
local function lift(v, name)
  if not v.out[name] then return false end
  v.why[name], v.out[name], v.let[name] = v.out[name], nil, V.Me()
  local r = v.answers[name]
  r.tier = v.later[name]
  local roll = v.laterRoll[name]
  if roll then L.Roll(v, name, roll[1], roll[2], roll[3], isPug(name)) end
  if not (r.tier or r.roll) then v.answers[name] = nil end  -- a row without a tier would block the award
  v.later[name], v.laterRoll[name] = nil, nil
  return true
end

-- for every member whose class the item's own line (or a rule) leaves out, addon or not, pug or not
function M.Filter(v)
  local rules, info = V.Settings().rules, V.Info(v.item)
  for name in pairs(V.Group()) do
    local class = V.Class(name)
    local rule = L.Rule(rules, info, class)
    local code = rule == "always" and "set" or rule ~= "never" and V.Excludes(v.item, class) and "class" or nil
    if code then leave(v, name, code) end
  end
end

-- a vote that was about to end early because the one now let in counted as answered gets its time back
local function reopened(v)
  if v.open and v.till then v.ends = math.max(v.ends, GetTime() + v.till - V.Now()) end
  moved(v)
end

-- "S": what a raider's own addon found
function M.Checked(id, from, code, have, sender)
  local v = find(id)
  if not v or v.awarded or not V.Group()[from] or isPug(from) then return end
  fill(v)
  if sender then v.addon[from] = sender end
  v.check[from], v.have[from] = code, have
  if code == "off" then  -- this player answers by hand (/sp autopass off)
    if v.out[from] == "class" and lift(v, from) then reopened(v) end
  elseif L.LEFT[code] and not v.let[from] and not v.letall then
    leave(v, from, code)
    moved(v)
  else
    M.Paint()
  end
end

local function unlock(v, rest)
  V.Send(VOTE, "U " .. v.id .. " " .. rest, "RAID")
  V.Unlock(v.id, V.Me(), rest)
end

-- "Q": asks to answer. The request stays with the vote until it is added, declined or the item is given
-- a raider's addon saw answers to a vote it never got: that vote once more, for them alone
function M.Missed(id, from, sender)
  local v = find(id)
  if not v or not v.open or not V.Group()[from] or isPug(from) then return end
  local secs = math.ceil(v.ends - GetTime())
  if secs < 1 then return end
  V.Send(VOTE, L.OpenMessage({ id = v.id, item = v.item, secs = secs, price = v.price, tiers = v.tiers }), "WHISPER", sender)
  V.Send(VOTE, "K " .. v.id .. " 1", "WHISPER", sender)
end

function M.Asked(id, from, sender)
  local v = find(id)
  if not v or v.awarded or v.settled or not V.Group()[from] or isPug(from) then return end
  fill(v)
  if sender then v.addon[from] = sender end
  if from == V.Me() and v.out[from] then return M.Allow(v, from) end  -- the loot master asks nobody
  if not v.out[from] and v.check[from] == "off" then return unlock(v, from) end  -- never left out: the buttons come at once
  local was = v.asks[from]
  if not was then v.asks[from] = "open"
  elseif was == "no" then unlock(v, from .. " no") end  -- the reply did not reach them
  M.Paint()
end

-- lets one left-out player answer; without a name everybody
function M.Allow(v, name)
  if v.awarded or not V.Officer(V.Me()) then return end
  fill(v)
  if name then
    if not lift(v, name) then return end
    unlock(v, name)
  else
    v.letall = true
    for _, n in ipairs(leftOut(v)) do lift(v, n) end
    unlock(v, "*")
  end
  reopened(v)
end

-- an officer puts a left-out player back with an answer; a pug only gets to roll
function M.Add(v, name, tier)
  if v.awarded or v.settled or not V.Officer(V.Me()) then return end
  fill(v)
  local was = lift(v, name)
  if v.asks[name] then v.asks[name] = "added" end
  if isPug(name) then
    unlock(v, name)
    return reopened(v)
  end
  if was then v.added[name] = V.Me() end
  unlock(v, name .. " " .. tier)
  local r = v.answers[name]
  if r and r.tier == tier then return moved(v) end
  M.SetTier(v, name, tier)
  if v.open then moved(v) end
end

function M.Decline(v, name)
  if v.awarded or not V.Officer(V.Me()) then return end
  fill(v).asks[name] = "no"
  unlock(v, name .. " no")
  M.Paint()
end

local RULE = { known = "recipe_known", none = "recipe_none", low = "recipe_low", spec = "recipe_spec", class = "class", set = "set" }

local function classWord(class)
  return class and (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or class:sub(1, 1) .. class:sub(2):lower())
end

-- why somebody was left out, in a few words
local function reason(v, name, code)
  local prof = v.profession or "the profession"
  if code == "known" then return "knows it already" end
  if code == "low" then return ("%s %s of %s"):format(prof, tostring(v.have[name] or "?"), tostring(v.need_skill or "?")) end
  if code == "none" then return "no " .. prof end
  if code == "spec" then return "no specialisation" end
  if code == "class" then return "not for " .. (classWord(V.Class(name)) or "this class") end
  return "set by the officers"
end

local function saw(v, name, code)
  if code == "low" then return ("%s %s, has %s"):format(v.profession or "?", tostring(v.need_skill or "?"), tostring(v.have[name] or "?")) end
  if code == "class" then return "Classes line" end
  return reason(v, name, code)
end

-- "filter wrong": kept for the website, with the class and not the name
function M.Flag(v, name, why)
  fill(v)
  local code, class = v.out[name] or v.why[name], V.Class(name)
  if not V.Officer(V.Me()) or not code then return end
  if not class then return say("not flagged: the game does not tell " .. name .. "'s class") end
  local info = V.Info(v.item)
  local n = math.max((db.flagSeq or 0) + 1, V.Now() - EPOCH)
  db.flagSeq, db.flags = n, db.flags or {}
  local slot = info.loc and not info.loc:find("NON_EQUIP") and info.loc or ""
  table.insert(db.flags, { id = V.Me() .. ":" .. n, t = V.Now(), item = v.item, name = v.name:sub(1, 200),
    type = info.class and info.sub and info.class .. "." .. info.sub or "", tname = info.tname or "", slot = slot, class = class,
    rule = RULE[code], saw = saw(v, name, code):sub(1, 200), why = why, night = v.night, ver = V.Version() })
  v.flagged[name] = true
  M.Paint()
end

-- a whisper "bis", "pass"...: true when it was an answer to an open vote (and so is not kept with the other whispers)
function M.Whisper(message, sender)
  if not db then return false end
  local from = V.Resolve(sender, V.Group())
  if not from or isPug(from) then return false end
  local first, last, word
  for _, v in ipairs(M.votes) do
    local w = v.open and L.Word(message, v.tiers)
    if w then
      word, last = w, v
      if not first and not (v.answers[from] and v.answers[from].tier) then first = v end
    end
  end
  if not last then return false end
  M.Answered((first or last).id, from, word, nil, "whisper")  -- the oldest item still waiting for this player, else the newest
  return true
end

local function wants(v, name)
  for _, n in ipairs(v.need or {}) do
    if n.name == name then return true end
  end
  return false
end

function M.Roll(name, result, lo, hi)
  name = V.Resolve(name, V.Group())
  if not name then return end
  local guild = V.Guild()
  local pug = guild and not guild[name] or false
  local function free(v)
    local r = v.answers[name]
    return not r or r.tier ~= "pass" and (not r.roll or r.range == 99 and hi == 100)
  end
  local function fresh(v) return v.open or math.abs(GetTime() - v.ends) <= 300 end
  local function first(fits)  -- the oldest one
    for _, v in ipairs(M.votes) do
      if not v.awarded and not v.settled and fits(v) then return v end  -- settled: gone to the disenchanter or the bank, given
    end
  end
  -- an old item nobody awarded (it went to the disenchanter) never takes a roll from the vote of now
  local target = first(function(v) return fresh(v) and wants(v, name) end) or first(function(v) return v.open and free(v) end)
  if not target and not M.Open() then
    target = first(function(v) return fresh(v) and free(v) end) or first(function(v) return wants(v, name) end) or first(free)
  end
  if target and L.Roll(target, name, result, lo, hi, pug) then
    if target.open then counted(target) M.Paint() else M.Progress(target) end
  elseif not target then  -- of somebody left out: kept until an officer lets them
    for _, v in ipairs(M.votes) do
      if not v.awarded and not v.settled and v.out and v.out[name] and not v.laterRoll[name] then
        v.laterRoll[name] = { result, lo, hi }
        return M.Paint()
      end
    end
  end
end

-- CHAT_MSG_SYSTEM
function M.System(message)
  message = main and main.plain(message)
  if not message then return end
  local name, result, lo, hi = L.ParseRoll(message, RANDOM_ROLL_RESULT)
  if name then M.Roll(name, result, lo, hi) end
end

function M.SetTier(v, name, tier)
  local old = v.answers[name] and v.answers[name].tier
  if old == tier or not L.SetTier(v, name, tier) then return end
  v.asked[name] = nil
  table.insert(db.moves, { t = V.Now(), by = V.Me(), item = v.item, who = name, from = old, to = tier })
  M.Progress(v)
end

-- ---------------------------------------------------------------- awarding

-- why: "award" for the proposed winner, else the reason an officer picked someone
function M.Award(v, name, tierKey, why)
  if v.open or v.awarded or not V.Officer(V.Me()) then return end
  local _, d = rowsOf(v)
  if d.blocked then return say("set a tier for " .. d.blocked .. " first") end
  local r, tier, gp = v.answers[name], nil, 0
  local e = { kind = "gp", who = name, item = v.item, name = v.name, why = why, night = v.night }
  if r and r.pug then
    e.pug, e.tier = true, r.range == 100 and "ms_roll" or "os_roll"
  else
    tier = L.Tier(v.tiers, tierKey)
    if not tier then return end
    gp = cost(v, name, tier)
    e.gp, e.tier = gp, tier.key
  end
  -- the reason of a win, taken before the charge changes the priorities; only of the addon's own proposal, never of an officer's choice
  local mine = why == "award" and d.winner and d.winner.name == name
  local reason, crafter = mine and d.why or nil, mine and d.crafter or nil
  e = V.Create(e)
  v.awarded = { name = name, tier = e.tier, gp = gp, id = e.id, why = reason }
  -- before "W": what the cards need beyond the first rolls. The numbers of the reroll that decided, or "-" when the
  -- first rolls were equal and an officer picked. A 1.2.0 client knows no "Y" and drops it
  local re = d.winner and d.winner.name == name and d.reroll
  local told = re and re[1] .. " " .. re[2]
  if not told and r and r.roll then
    for other, o in pairs(v.answers) do
      if other ~= name and o.roll == r.roll then told = "-" end
    end
  end
  if told then
    V.Send(VOTE, "Y " .. v.id .. " " .. told, "RAID")
    V.Reroll(v.id, V.Me(), told)
  end
  V.Send(VOTE, ("W %s %s %s %d"):format(v.id, name, e.tier, gp), "RAID")
  V.Won(v.id, V.Me(), name, e.tier, gp)
  local which = v.quiet and v.name .. ": " or ""  -- the item is named when chat did not yet, and as soon as more than one is waiting
  for _, other in ipairs(M.votes) do
    if other ~= v and not other.awarded and not other.settled then which = v.name .. ": " end
  end
  if why == "award" and d.roll then V.Say(which .. d.roll) end
  if crafter then
    V.Say(("%s%s: %s, %s, %d GP."):format(which, crafter, name, tier.label, gp))
  elseif tier then
    V.Say(which .. L.AwardLine(name, tier, gp))
  elseif why ~= "award" or not d.roll then
    V.Say(which .. name .. " wins.")
  end
  U.Try(V.pick, "Awarded", v.item, name, e.id)  -- still on the open corpse: straight to the winner, when switched on
  M.Paint()
end

-- to the proposed winner
function M.Win(v)
  local _, d = rowsOf(v)
  if d.winner then M.Award(v, d.winner.name, d.winner.tier, "award") end
end

local function fullPrice(e, who)
  local set = V.Settings()
  local full = e.item and L.Price(set, e.item, V.EquipLoc(e.item), V.Class(who))
  local old = e.tier and L.Tier(set.tiers, e.tier)
  if not full and old and old.pct > 0 and e.gp then full = math.floor(e.gp * 100 / old.pct + 0.5) end
  return full
end

-- a past award: "undo", "de" (handed back, disenchanted), "give" (to who, on their tier) or "tier" (another tier)
function M.Change(id, what, why, who, tierKey)
  local entries = V.Entries()
  local e = entries[id]
  if not (e and V.Officer(V.Me())) or V.Undone(entries)[id] then return end
  local new
  if what == "give" and isPug(who) then  -- a pug never pays
    new = { kind = "gp", who = who, pug = true, item = e.item, name = e.name, tier = "ms_roll", why = why, ref = e.id, night = e.night }
  elseif what == "give" or what == "tier" then
    who = who or e.who
    local set, tier, full = V.Settings(), nil, nil
    if tierKey == "need" then tier, full = L.RecipeTiers(set.recipe)[1], set.recipe.gp
    elseif tierKey == "roll" then tier, full = L.RollTiers()[1], 0
    else tier, full = L.Tier(set.tiers, tierKey), fullPrice(e, who) end
    if not tier or not full then return say("no price known for this item: undo it and put it up again") end
    new = { kind = "gp", who = who, gp = L.Cost(full, tier.pct), item = e.item, name = e.name, tier = tier.key, why = why, ref = e.id,
      night = e.night }
  end
  local set = V.Settings()
  local function gp(name) return (select(2, L.Of(V.Standings(), name, set.base, set.alts))) end
  local names, before = {}, {}
  for _, x in ipairs({ e, new }) do
    if x and not x.pug and before[x.who] == nil then
      names[#names + 1], before[x.who] = x.who, gp(x.who)
    end
  end
  V.Create(L.Undo(e, what == "de" and "disenchant" or why))
  if new then V.Create(new) end
  -- to the loot master alone: what became of the points
  local words = {}
  for _, name in ipairs(names) do
    local now = gp(name)
    if now ~= before[name] then
      words[#words + 1] = ("%s GP %d %s %d"):format(name, before[name], new and "to" or "back to", now)
    end
  end
  say((new and "Changed: " or "Undone: ") .. (#words > 0 and table.concat(words, ", ") or (e.name or "the award") .. ", no GP changed") .. ".")
  M.Paint()
end

-- ---------------------------------------------------------------- choosing from a list

M.Choose = U.Choose  -- the list itself is in UI.lua

local function tierOptions(tiers, pass)
  local out = {}
  for i, t in ipairs(tiers) do out[i] = { t.label, t.key } end
  if pass then out[#out + 1] = { "Pass", "pass" } end
  return out
end

local function chooseReason(anchor, onPick, reasons)
  local out = {}
  for i, r in ipairs(reasons or L.REASONS) do out[i] = { r[2], r[1] } end
  M.Choose(anchor, out, onPick)
end

local function names(v)
  local all, out = {}, {}
  for name in pairs(V.Group()) do all[name] = true end
  for name in pairs(v and v.answers or {}) do all[name] = true end
  for name in pairs(all) do out[#out + 1] = { name, name } end
  table.sort(out, function(a, b) return a[1] < b[1] end)
  return out
end

-- those without a line of their own: they passed, or never answered
local function others(v)
  local out = {}
  for _, o in ipairs(names(v)) do
    local r = v.answers[o[1]]
    if not r or r.tier == "pass" then out[#out + 1] = o end
  end
  return out
end

-- the Award button on a line: the proposed winner at once, anybody else with a reason
local function awardLine(v, name, tier, anchor)
  local _, d = rowsOf(v)
  if d.winner and d.winner.name == name then return M.Win(v) end
  chooseReason(anchor, function(why) M.Award(v, name, tier, why) end, L.PICK_REASONS)
end

local function pickElse(v, anchor)
  M.Choose(anchor, others(v), function(name)
    local r = v.answers[name]
    if r and r.pug then return chooseReason(anchor, function(why) M.Award(v, name, nil, why) end, L.PICK_REASONS) end
    local guild = V.Guild()
    if guild and not guild[name] then return say(name .. " is not in the guild and has not rolled") end
    M.Choose(anchor, tierOptions(v.tiers), function(tier)
      chooseReason(anchor, function(why) M.Award(v, name, tier, why) end, L.PICK_REASONS)
    end)
  end)
end

-- ---------------------------------------------------------------- giving without a vote

-- "Give to...": player, tier, reason; a pug only the reason, and pays nothing. The entry of an award; no vote, so no
-- "W" message. price: typed by the officer, when it differs from the known one. done: called once it is given
function M.GiveDirect(anchor, item, link, price, done)
  local function may()
    if not V.Officer(V.Me()) then say("only officers give loot") return false end
    if not V.InRaid() then say("you are not in a raid group") return false end
    if V.Locked() then say("chat is locked in a boss fight: give it after the fight") return false end
    return true
  end
  if not may() then return end
  item = tonumber(item) or idOf(link)
  local name = link and link:match("%[(.-)%]") or V.ItemName(item)
  local recipe = V.Recipe(item)
  local roll = V.RollOnly(item)
  local function full()
    return roll and 0 or price or recipe and V.Settings().recipe.gp or not recipe and L.Price(V.Settings(), item, V.EquipLoc(item)) or nil
  end
  local function tiers() return roll and L.RollTiers() or recipe and L.RecipeTiers(V.Settings().recipe) or V.Settings().tiers end
  local function give(who, tier, why)
    if not may() then return end  -- a fight may have started while the list was open
    local e, gp = { kind = "gp", who = who, item = item, name = name, why = why, night = today() }, nil
    if tier then
      gp = cost({ item = item, price = full(), fixed = price }, who, tier)
      e.gp, e.tier = gp, tier.key
    else
      e.pug, e.tier = true, "ms_roll"
    end
    fromBags(link)
    e = V.Create(e)
    V.Say(name .. " goes to " .. who .. (tier and (": %s, %d GP."):format(tier.label, gp) or "."))
    U.Try(V.pick, "Awarded", item, who, e.id)
    M.Paint()
    if done then done() end
  end
  M.Choose(anchor, names(), function(who)
    if isPug(who) then return chooseReason(anchor, function(why) give(who, nil, why) end) end
    if not full() then return say("no price known for " .. name .. ": alt-click it, type a price, then Give to...") end
    M.Choose(anchor, tierOptions(tiers()), function(key)
      chooseReason(anchor, function(why) give(who, L.Tier(tiers(), key), why) end)
    end)
  end)
end

local function word(tiers, key)
  local t = L.Tier(tiers, key)
  return t and t.label or key == "pass" and "Pass" or key == "ms" and "main spec" or key == "os" and "off spec"
    or key == "need" and "Recipe" or key == "roll" and "Roll" or key == "ms_roll" and "main spec roll" or key == "os_roll" and "off spec roll" or key or ""
end

-- key, heading, x, width; lx, lwide: where it stands when the column List (wish lists) is drawn too, which has no other place
M.COLUMNS = { { "name", "Name", 0, 110, lx = 0, lwide = 94 }, { "tier", "Answer", 114, 92, lx = 98, lwide = 92 }, { "list", "List", lx = 192, lwide = 80 },
  { "pr", "PR", 210, 40, lx = 272, lwide = 34 }, { "ep", "EP", 254, 40, lx = 306, lwide = 36 }, { "gp", "GP", 298, 40, lx = 342, lwide = 34 },
  { "roll", "Roll", 342, 36, lx = 376, lwide = 32 } }

-- the first open request of a vote, and how many wait
local function request(v)
  local open = {}
  for name, what in pairs(v and not v.awarded and v.asks or {}) do
    if what == "open" then open[#open + 1] = name end
  end
  table.sort(open)
  return open[1], #open
end

-- ---------------------------------------------------------------- the Loot window

local WIDE, TALL, TITLE = 520, 462, 36
local COL = {}
local LINE, LISTTOP, LISTH, ITEMTOP, ITEMH = 44, 102, 132, 234, 170
local LISTW, TABLEW, ROWH = 490, 474, 26
local HIGH = TALL  -- the height the player chose, at least TALL
local NOTE = WIDE - 12 - 21  -- the line at the bottom: up to the grip's arrow
local listed = false  -- the closed vote drawn now has the column List
-- extra width: longer item names, the table's columns evenly; what stands at the right stays there
local function columns(extra)
  local k = extra / 5  -- every column but the answer and the list
  local before = { name = 0, tier = 1, list = 1, pr = 1, ep = 2, gp = 3, roll = 4 }
  for _, c in ipairs(M.COLUMNS) do
    local x, wide = c[3], c[4]
    if listed or not x then x, wide = c.lx, c.lwide end
    COL[c[1]] = { x + before[c[1]] * k, wide + (c[1] ~= "tier" and c[1] ~= "list" and k or 0) }
  end
end
-- half of the extra height goes to the list of items, in whole lines and at most three more; the rest to the table of names
local function room(wide, high)
  WIDE, LISTW, TABLEW, NOTE = wide, wide - 30, wide - 46, wide - 33
  columns(wide - 520)
  local more = math.min(3, math.max(0, math.floor((high - TALL) / 2 / LINE))) * LINE
  HIGH, LISTH, ITEMTOP, ITEMH = high, 132 + more, 234 + more, 170 + high - TALL - more
end
local LEAST, MOST, MANY = V.LEAST, V.MOST, 6
local SHOW_WHY = false         -- question 4: true shows again why the proposed winner is proposed
local SHRINK = true            -- question 6: false and the window keeps its size in a boss fight
local AMBER = { normal = { "1f232a", 0, T.amber, T.amber }, hover = { "2a2f38", 0, T.amber, "ffffff" }, pressed = { "16191e", 0, T.amber, T.amber },
  on = { "1d3a32", 0, T.amber, T.amber }, off = { "171a1f", 0, "262a31", "8a909c" } }

local fit = U.Fit
M.Fit = fit

local tab, chosen = "now", nil
local seq, typed, loose, nextSeq, nLoose = {}, {}, {}, 0, 0
local typing, expanded, shownKeys = false, false, {}
local done, dirty = nil, true

local function reset()
  chosen, seq, typed, loose, typing, shownKeys, dirty = nil, {}, {}, {}, false, {}, true
end

local function rows() return V.hand and V.hand.Rows and V.hand.Rows() or {} end

-- an item that is finished with without an award: to the disenchanter or the bank, up again, or given without the vote
function M.Settle(id, why)
  local v = find(id)
  if v and not v.awarded then
    v.settled = why
    V.Send(VOTE, "X " .. v.id, "RAID")  -- so that no raider sends it back after a crash
  end
  M.Paint()
end

-- a wrong item goes off the list: its vote ends without a result, and it may be put up again
function M.TakeOff(x)
  local v = x.vote
  if v and v.awarded then return end
  if v and v.open then
    if V.Locked() then return end
    v.open = false
    V.Send(VOTE, "C " .. v.id, "RAID")
    V.Closed(v.id, V.Me())
    local lacks, pugs = V.Without()
    if not v.quiet and #lacks + #pugs > 0 then V.Say("Loot: " .. v.name .. " - vote taken back.") end
  end
  if v then
    v.settled = "off"
    V.Send(VOTE, "X " .. v.id, "RAID")
  end
  if x.row then V.hand.TakeOff(x.row.id) end
  M.Paint()
end

function M.Settled(id)
  local v = find(id)
  return v and v.settled
end

-- a closed vote without a single line that wants the item
local function unwanted(v)
  if v.open then return false end
  for _, a in pairs(v.answers) do
    if a.roll or a.tier and a.tier ~= "pass" then return false end
  end
  return true
end
M.Unwanted = unwanted

local function known(item)
  if V.RollOnly(item) then return 0 end
  local recipe = V.Recipe(item)
  if recipe then return V.Settings().recipe.gp end
  return L.Price(V.Settings(), item, V.EquipLoc(item))
end

local function slotWords(item)
  local slot = L.SlotOf(V.EquipLoc(item))
  return slot and L.SLOT_WORDS[slot] or V.Recipe(item) and "Recipe" or ""
end

local function join(...)
  local out = {}
  for i = 1, select("#", ...) do
    local x = select(i, ...)
    if x and x ~= "" then out[#out + 1] = tostring(x) end
  end
  return table.concat(out, " \194\183 ")
end

local function secondsOf(v) return math.max(0, math.ceil(v.ends - GetTime() - 0.01)) end

local function countWords(v) return ("%d of %d answered"):format(answered(v), answering()) end

-- the state of a vote in the words of its line
local function voteState(v)
  if v.open then
    return "vote", V.Locked() and join("vote paused", secondsOf(v) .. "s left") or join("vote open", secondsOf(v) .. "s"), countWords(v)
  end
  if unwanted(v) then return "unwanted", "nobody wanted it" end
  return "closed", "vote closed", "award it"
end

-- every line of Now, in the order the items arrived: rows of the bags, votes without a row, the open corpse, alt-clicked links
local function gather(notes)
  local out, held, listed = {}, {}, {}
  local function add(x)
    if not seq[x.key] then
      local was = x.vote and seq["v" .. x.vote.id]
      nextSeq = nextSeq + 1
      seq[x.key] = was or nextSeq
      if was and chosen == "v" .. x.vote.id then chosen = x.key end
    end
    x.seq = seq[x.key]
    out[#out + 1] = x
  end
  for _, r in ipairs(rows()) do
    if r.state ~= "handed" then
      local d = V.hand.Describe(r, notes)
      local v = r.vote and find(r.vote)
      if v and (v.awarded or v.settled) then v = nil end
      if r.vote then held[r.vote] = true end
      listed[r.item] = (listed[r.item] or 0) + 1
      d.key, d.row, d.item, d.link, d.name, d.vote = "r" .. r.id, r, r.item, r.link, r.name or V.ItemName(r.item), d.kind ~= "won" and v or nil
      d.time, d.urgent = V.hand.Time(r), U.Try(V.hand, "Urgent", r)
      if d.vote and (d.kind == "vote" or d.kind == "closed" or d.kind == "unwanted") then
        d.kind, d.top, d.bottom = voteState(fill(v))
      end
      add(d)
    elseif shownKeys["r" .. r.id] and win and win.scroll:IsMouseOver() then  -- finished, and the mouse is over the list: it stays until it leaves
      add({ key = "r" .. r.id, row = r, kind = "handed", item = r.item, link = r.link, name = r.name or V.ItemName(r.item),
        top = "handed over " .. date("%H:%M", r.handed), bottom = V.Color(r.who), acts = {} })
    end
  end
  for _, v in ipairs(M.votes) do
    if not v.awarded and not v.settled and not held[v.id] then
      local x = { key = "v" .. v.id, vote = fill(v), item = v.item, name = v.name, acts = {} }
      x.kind, x.top, x.bottom = voteState(v)
      add(x)
    end
  end
  local nth = {}
  for i, link in ipairs(drops) do
    local item, was = idOf(link), state(i)
    nth[item] = (nth[item] or 0) + 1
    if was ~= "up" then
      add({ key = "c" .. item .. "." .. nth[item], kind = "bags", item = item, link = link, name = link:match("%[(.-)%]") or V.ItemName(item),
        top = was == "given" and "on the corpse \194\183 given" or "on the corpse", corpse = true, given = was == "given", acts = {} })
    end
  end
  for i = #loose, 1, -1 do
    local x = loose[i]
    if (listed[x.item] or 0) > 0 then table.remove(loose, i)  -- it came into the bags meanwhile
    else add({ key = x.key, kind = "bags", item = x.item, link = x.link, name = x.link:match("%[(.-)%]") or V.ItemName(x.item), top = "not in your bags",
      loose = x, acts = {} }) end
  end
  table.sort(out, function(a, b) return a.seq < b.seq end)
  return out
end

local function byKey(list, key)
  for _, x in ipairs(list) do
    if x.key == key then return x end
  end
end

local function pick(list)
  if byKey(list, chosen) then return byKey(list, chosen) end
  -- the line somebody types for left the list and its item is on another one (looted into the bags): go with the item
  if chosen and win and chosen == win.of and (win.price:HasFocus() or win.secs:HasFocus()) then
    for _, x in ipairs(list) do
      if x.kind == "bags" and x.item == win.item then
        chosen, win.of = x.key, x.key
        return x
      end
    end
  end
  if win and win.scroll:IsMouseOver() and chosen then return nil end
  chosen = nil
  for _, x in ipairs(list) do
    if x.kind == "closed" then chosen = x.key return x end
  end
  chosen = list[1] and list[1].key
  return list[1]
end

-- what a line says it costs. Roll or Pass says so: "0 GP" is for a price of 0
local function priceWords(x)
  local v = x.vote
  if v and v.tiers[1].key == "roll" or not v and V.RollOnly(x.item) then return "Roll or Pass" end
  local price = v and v.price or known(x.item)
  return price and price .. " GP"
end

-- what the two fields hold for a line, or what they would
local function fields(x)
  local price = not V.RollOnly(x.item) and x.vote and x.vote.price > 0 and x.vote.price or known(x.item)
  return { price = price and tostring(price) or "", secs = tostring(share(1)) }
end

local function keep()  -- the typed words belong to their line
  if not (win and win.of) then return end
  local t = { price = win.price:GetText(), secs = win.secs:GetText() }
  typed[win.of] = { price = t.price ~= win.dflt.price and t.price or nil, secs = t.secs ~= win.dflt.secs and t.secs or nil }
end

local function warn(words)
  win.said = words
  M.Draw()
end

-- puts the item of a line up, with what was typed for it. Returns true when it is up
local function putUp(x, all)
  keep()
  local t, price, secs = typed[x.key] or {}, nil, nil
  if t.price and not V.RollOnly(x.item) then
    price = tonumber(t.price:match("^%s*(%d+)%s*$"))
    if not price then chosen = x.key return warn("! Type a price in GP") end
    if price == known(x.item) then price = nil end  -- unchanged: a hunter still pays the hunter's price
  end
  if t.secs then
    secs = tonumber(t.secs:match("^%s*(%d+)%s*$"))
    if not secs or secs < LEAST or secs > MOST then chosen = x.key return warn(("! %d to %d seconds"):format(LEAST, MOST)) end
  end
  if all then secs = secs or share(all) end
  if not price and not known(x.item) and not V.Recipe(x.item) then
    if not all then chosen = x.key return warn("! Type a price in GP") end
    return
  end
  local old = x.vote
  if not M.Put(x.link or "item:" .. x.item, price, x.name, secs, true) then return end
  local v = M.votes[#M.votes]
  if old then
    old.settled = "again"
    V.Send(VOTE, "X " .. old.id, "RAID")
  end
  if x.row then x.row.vote = v.id end
  if x.loose then
    for i, l in ipairs(loose) do
      if l == x.loose then table.remove(loose, i) break end
    end
  end
  seq[x.row and x.key or "v" .. v.id] = x.seq
  if chosen == x.key and not x.row then chosen = "v" .. v.id end
  typed[x.key] = nil
  U.Try(V.hand, "Changed")
  M.Draw()
  return true
end

-- lines that wait to be put up: in the bags or on the corpse
local function waitingLines(list)
  local out = {}
  for _, x in ipairs(list) do
    if x.kind == "bags" and not x.given and not x.loose then out[#out + 1] = x end
  end
  return out
end

local function putAll(list)
  local waiting, n = waitingLines(list or gather({})), 0
  for _, x in ipairs(waiting) do
    if known(x.item) or (typed[x.key] or {}).price then n = n + 1 end
  end
  for _, x in ipairs(waiting) do putUp(x, n) end
end
M.PutAll = putAll

local function give(x, anchor)
  keep()
  local t = typed[x.key] or {}
  if t.price and not t.price:match("^%s*%d+%s*$") and t.price:match("%S") then chosen = x.key return warn("! Type a price in GP") end
  local price = tonumber(t.price)
  if x.row then U.Try(V.hand, "Giving", x.row.id) end
  local v = x.vote
  M.GiveDirect(anchor, x.item, x.link, price ~= known(x.item) and price or nil, function()
    if v then M.Settle(v.id, "given") end
    if x.loose then
      for i, l in ipairs(loose) do
        if l == x.loose then table.remove(loose, i) break end
      end
    end
    M.Paint()  -- GiveDirect painted before the line was taken off
  end)
end

local function sendTo(x, purpose, who)
  if x.row and U.Try(V.hand, "Send", x.row.id, purpose, who) then M.Paint() end
end

local function winnerOf(v)
  local rows, d = rowsOf(v)
  return d.winner, d, rows
end

-- the one button of a line
local function mainAct(x)
  local a = x.acts and x.acts[x.kind == "handed" and 0 or 1]
  if x.kind == "bags" then
    local why = V.Locked() and V.LOCK or V.Lacks("put") or nil
    return { x.given and "Up again" or "Put up", why, not why, function() putUp(x) end }
  elseif x.kind == "closed" and x.vote then
    local w, d = winnerOf(x.vote)
    local why = V.Locked() and V.LOCK or d.blocked and "Set a tier for " .. d.blocked .. " first" or not w and "No winner yet" or nil
    return { "Award", why, not why, function() M.Win(x.vote) end }
  elseif x.kind == "unwanted" then
    if x.row then
      local de = x.de
      return { "To disenchanter", de and de[2] or nil, not (de and de[2]), function() sendTo(x, "de", de and de[4]) end }
    end
    return { "Take off", nil, false, function() M.Settle(x.vote.id, "off") end }
  end
  return a
end

-- ------------------------------------------------ building

local function button(parent, words, onClick, x, y, high)
  local b = U.Button(parent, words, onClick)
  if x then b:SetPoint("TOPLEFT", x, -y) end
  if high then b:SetHeight(high) end
  return b
end

local function text(parent, height, hex, x, y, wide)
  local t = U.Text(parent, height, hex)
  t:SetPoint("TOPLEFT", x, -y)
  t:SetSize(wide, height + 3)
  return t
end

local function show(thing, on)
  if on then thing:Show() else thing:Hide() end
end

local function showAll(list, on)
  for _, x in ipairs(list) do show(x, on) end
end

local function lineFrame(i)
  local l = win.lines[i]
  if l then return l end
  local y = (i - 1) * LINE
  l = { back = U.Solid(win.list, T.current, "BACKGROUND"), bar = U.Solid(win.list, T.accent), rule = U.Line(win.list, T.rule) }
  l.back:SetPoint("TOPLEFT", 0, -y)
  l.back:SetSize(LISTW, LINE - 1)
  l.bar:SetPoint("TOPLEFT", 0, -y)
  l.bar:SetSize(3, LINE - 1)
  l.rule:SetPoint("TOPLEFT", 0, -y - LINE + 1)
  l.rule:SetPoint("TOPRIGHT", win.list, "TOPLEFT", LISTW, -y - LINE + 1)
  l.under = -y - LINE + 1
  l.icon = win.list:CreateTexture(nil, "ARTWORK")
  l.icon:SetPoint("TOPLEFT", 6, -y - 6)
  l.icon:SetSize(32, 32)
  l.name = text(win.list, T.body, T.white, 46, y + 5, 100)
  l.sub = text(win.list, T.small, T.why, 46, y + 24, 100)
  l.top = text(win.list, T.body, T.text, 200, y + 5, 100)
  l.bottom = text(win.list, T.small, T.why, 200, y + 24, 100)
  l.top:SetJustifyH("RIGHT")
  l.bottom:SetJustifyH("RIGHT")
  l.hit = CreateFrame("Button", nil, win.list)
  l.hit:SetPoint("TOPLEFT", 0, -y)
  l.hit:SetSize(46, LINE - 2)
  local function choose(self)
    local link = l.line and l.line.link
    if link and type(IsAltKeyDown) == "function" and IsAltKeyDown() and not V.testing then return M.Single(link) end
    chosen, typing, win.said = self.key, false, nil
    M.Draw()
  end
  U.On(l.hit, "OnClick", choose)
  U.On(l.hit, "OnEnter", function(self)
    local x = l.line
    if not x then return end
    U.Tip(self)
    if V.fake then GameTooltip:SetText(x.name) else GameTooltip:SetHyperlink(x.link and x.link:find("|H") and x.link or "item:" .. x.item) end
    GameTooltip:Show()
  end)
  U.On(l.hit, "OnLeave", function() GameTooltip:Hide() end)
  l.pick = CreateFrame("Button", nil, win.list)  -- the whole line chooses, the icon alone hovers for the item
  l.pick:SetPoint("TOPLEFT", 46, -y)
  l.pick:SetSize(100, LINE - 2)
  U.On(l.pick, "OnClick", choose)
  l.button = U.Button(win.list, "-", function(self)
    if self.fn then self.fn(self) end
  end)
  win.lines[i] = l
  return l
end

local function paintList(list)
  shownKeys = {}
  for i, x in ipairs(list) do
    local l = lineFrame(i)
    local y = (i - 1) * LINE
    l.line, l.hit.key, l.pick.key = x, x.key, x.key
    shownKeys[x.key] = true
    l.icon:SetTexture(V.Icon(x.item))
    local act = mainAct(x)
    local right = LISTW - 4
    if act then
      local b = l.button
      if b.says ~= act[1] then
        b.says, b.first = act[1], nil
        b:SetText(act[1])
      end
      b.fn = act[4]
      b:ClearAllPoints()
      b:SetPoint("TOPRIGHT", win.list, "TOPLEFT", right, -y - 9)
      U.Able(b, act[2], act[3])
      b:Show()
      right = right - b.need - T.gap
    else
      l.button:Hide()
    end
    local room = right - 46 - 6
    local wide = math.min(math.max(U.Width(x.top, T.body), U.Width(x.bottom or "", T.small)), room - 110)
    l.name:SetWidth(room - wide - 6)
    l.name:SetText(fit(x.name, room - wide - 6))
    l.sub:SetWidth(room - wide - 6)
    l.sub:SetText(fit(join(slotWords(x.item), priceWords(x), x.time), room - wide - 6, T.small))
    U.Ink(l.sub, x.urgent and T.red or x.time and x.time:find("^!") and T.amber or T.why)
    l.pick:SetWidth(room - wide - 6)
    for _, part in ipairs({ { l.top, x.top, y + 5, T.body }, { l.bottom, x.bottom or "", y + 24, T.small } }) do
      local t = part[1]
      t:ClearAllPoints()
      t:SetPoint("TOPRIGHT", win.list, "TOPLEFT", right, -part[3])
      t:SetWidth(wide)
      t:SetText(fit(part[2], wide, part[4]))
      t:Show()
    end
    U.Ink(l.top, x.kind == "handed" and T.grey or x.top:find("^!") and T.amber or T.text)
    showAll({ l.icon, l.name, l.sub, l.hit, l.pick, l.rule }, true)
    show(l.back, x.key == chosen)
    show(l.bar, x.key == chosen)
  end
  for i = #list + 1, #win.lines do
    local l = win.lines[i]
    l.line = nil
    showAll({ l.back, l.bar, l.rule, l.icon, l.name, l.sub, l.top, l.bottom, l.hit, l.pick, l.button }, false)
  end
  win.list:SetHeight(math.max(1, #list) * LINE)
end

-- ------------------------------------------------ the chosen item

local lines = {}  -- the rows of a closed vote

local function line(i)
  if lines[i] then return lines[i] end
  local r = { back = U.Solid(win.rows, T.current, "BACKGROUND"), head = U.Text(win.rows, T.small, T.label), cells = {} }
  for _, c in ipairs(M.COLUMNS) do
    if c[1] ~= "tier" then
      local t = U.Text(win.rows, c[1] == "list" and T.small or T.body, c[1] == "list" and T.label or T.white)
      if c[1] ~= "name" and c[1] ~= "list" then t:SetJustifyH("RIGHT") end
      t:SetSize(COL[c[1]][2], 17)
      r.cells[c[1]] = t
    end
  end
  r.odd = U.Text(win.rows, T.small, T.white, false, true)  -- in the list's place: the answer stands higher than the list
  r.tier = U.Button(win.rows, "Off spec", function(self)
    local v, name = self.vote, self.target
    M.Choose(self, tierOptions(v.tiers, true), function(tier) M.SetTier(v, name, tier) end)
  end)
  r.award = U.Button(win.rows, "Award", function(self) awardLine(self.vote, self.target, self.tier, self) end)
  r.said = U.Text(win.rows, T.small, T.why)
  r.flag = U.Button(win.rows, "Filter wrong", function(self)
    local v, name = self.vote, self.target
    M.Choose(self, { { "Can use it", "can" }, { "Other", "other" } }, function(why) M.Flag(v, name, why) end)
  end)
  r.let = U.Button(win.rows, "Let answer", function(self)
    local v, name = self.vote, self.target
    if isPug(name) then return M.Allow(v, name) end
    M.Choose(self, tierOptions(v.tiers), function(tier) M.Add(v, name, tier) end)
  end)
  lines[i] = r
  return r
end

local function clear(r)
  r.back:Hide()
  r.head:Hide()
  for _, c in pairs(r.cells) do c:Hide() end
  showAll({ r.tier, r.award, r.said, r.flag, r.let, r.odd }, false)
end

local function set(t, words, x, y, wide)
  t:ClearAllPoints()
  t:SetPoint("TOPLEFT", x, -y)
  if wide then t:SetWidth(wide) end
  t:SetText(words or "")
  t:Show()
end

local function at(b, x, y)
  b:ClearAllPoints()
  b:SetPoint("TOPLEFT", x, -y)
  b:Show()
end


-- the lines of a closed vote; -> the height and how many lines want the item
local function paintRows(v, rows, d)
  local own = 0  -- cells that go by a raider's own newer choice
  local n, y, wanting, passed, left = 0, 0, 0, {}, {}
  local function new()
    n = n + 1
    local r = line(n)
    clear(r)
    for key, t in pairs(r.cells) do t:SetSize(COL[key][2], 17) end
    return r
  end
  local function note(words, hex)
    local r = new()
    set(r.head, fit(words, TABLEW - 8, T.small), 4, y + 2, TABLEW - 8)
    r.head:SetHeight(15)
    U.Ink(r.head, hex or T.label)
    y = y + 18
    return r
  end
  local alts, base = V.Settings().alts, V.Settings().base
  local standings = V.Standings()
  local winner = v.awarded and v.awarded.name or d.winner and d.winner.name
  for i, p in ipairs(rows) do
    if p.name == winner then table.insert(rows, 1, table.remove(rows, i)) break end
  end
  local crafters = v.recipe and db.crafters and db.crafters[v.recipe]
  local function filterButtons(r, name, top)
    r.flag.vote, r.flag.target = v, name
    U.Able(r.flag, V.Locked() and V.LOCK or v.flagged[name] and "Flagged: copy for the website" or nil)
    at(r.flag, TABLEW - r.flag.need, top)
  end
  if crafters then note("Guild crafters first, then by roll") end
  for _, p in ipairs(rows) do
    if v.out[p.name] then
      left[#left + 1] = p.name
    elseif p.tier == "pass" then
      passed[#passed + 1] = p.name
    else
      wanting = wanting + 1
      local tier = L.Tier(v.tiers, p.tier)
      local r = new()
      if p.name == winner then
        r.back:ClearAllPoints()
        r.back:SetPoint("TOPLEFT", 0, -y)
        r.back:SetSize(TABLEW, ROWH - 1)
        r.back:Show()
      end
      set(r.cells.name, V.Color(p.name, V.Class(p.name)) and V.Color(p.name):gsub(p.name, (fit(p.name .. (p.pug and "  pug" or ""), COL.name[2]):gsub("%%", "%%%%"))), COL.name[1], y + 5)
      if p.pug then
        set(r.cells.pr, "-", COL.pr[1], y + 5)
      else
        local ep, gp, pr = L.Of(standings, p.name, base, alts)
        set(r.cells.pr, ("%.2f"):format(pr), COL.pr[1], y + 5)
        set(r.cells.ep, tostring(ep), COL.ep[1], y + 5)
        set(r.cells.gp, tostring(gp), COL.gp[1], y + 5)
      end
      r.tier.vote, r.tier.target = v, p.name
      r.tier:SetText(tier and tier.label or p.pug and word(v.tiers, p.tier) or "Set tier")
      r.tier:SetSize(COL.tier[2], 24)
      U.Able(r.tier, V.Locked() and V.LOCK or p.pug and "A pug only rolls" or nil)
      at(r.tier, COL.tier[1], y + 1)
      set(r.cells.roll, p.roll and tostring(p.roll), COL.roll[1], y + 5)
      if listed then
        local list, newer
        if not p.pug then list, newer = U.Try(M, "CellList", v, p.name) end
        if newer then own = own + 1 end
        local letter, above = U.Try(ns.Wish, "Against", list, v.item, p.tier, v.tiers)
        local words = not list and "no list" or letter and (U.Try(V, "WishWord", letter, v.tiers) or letter) or "not on list"
        if above then
          r.odd:SetSize(COL.list[2], 17)
          set(r.odd, "\226\137\160 " .. words, COL.list[1], y + 6)
        else
          set(r.cells.list, words, COL.list[1], y + 6)
        end
      end
      r.award.vote, r.award.target, r.award.tier = v, p.name, p.tier
      r.award:SetSize(64, 24)
      U.Able(r.award, V.Locked() and V.LOCK or d.blocked and "Set a tier for " .. d.blocked .. " first" or nil, p.name == winner)
      at(r.award, TABLEW - 64, y + 1)
      y = y + ROWH
      local words = not p.pug and not p.tier and L.Guess(p.range) or wants(v, p.name) and "waiting for a roll" or ""
      if v.recipe and not wants(v, p.name) then
        -- what was checked, and who is a guild crafter: only shown once the vote is closed
        words = v.added[p.name] and "added by " .. v.added[p.name]
          or (p.pug or v.src[p.name] == "whisper") and "says so" or v.check[p.name] == "can" and "checked" or "not checked"
        if p.craft and not v.added[p.name] then words = join(words, "guild crafter", p.craft.count .. " so far") end
      end
      if words ~= "" then note(p.name .. ": " .. words) end
      if v.added[p.name] and v.why[p.name] then
        local under = note("Filter said: " .. reason(v, p.name, v.why[p.name]) .. ".")
        under.head:SetWidth(TABLEW - under.flag.need - 12)
        filterButtons(under, p.name, y - 18)
        y = y + 6
      end
    end
  end
  if #left > 0 then
    note("Left out by the filter")
    for _, name in ipairs(left) do
      local r = new()
      set(r.cells.name, V.Color(name), COL.name[1], y + 5)
      local held = v.later[name] and L.Tier(v.tiers, v.later[name])
      local x = TABLEW - r.flag.need - r.let.need - 2 * T.gap - COL.tier[1]
      set(r.said, fit(reason(v, name, v.out[name]) .. (v.asks[name] == "open" and " \194\183 asked" or "")
        .. (held and " \194\183 answered " .. held.label or v.laterRoll[name] and " \194\183 rolled " .. v.laterRoll[name][1] or ""), x, T.small),
        COL.tier[1], y + 7, x)
      r.let.vote, r.let.target = v, name
      U.Able(r.let, V.Locked() and V.LOCK or nil)
      at(r.let, TABLEW - r.flag.need - r.let.need - T.gap, y)
      filterButtons(r, name, y)
      y = y + ROWH + 2
    end
  end
  if #passed > 0 then
    local r = new()
    r.head:SetWordWrap(true)
    set(r.head, "Passed: " .. table.concat(passed, ", "), 4, y + 2, TABLEW - 8)
    U.Ink(r.head, T.label)
    local high = math.ceil(r.head:GetStringHeight() or 14) + 4
    r.head:SetHeight(high)
    y = y + high
  end
  for i = n + 1, #lines do clear(lines[i]) end
  return y, wanting, #passed, own
end

-- this officer's own copy of a vote: the answer in the pop-up's place
local function own(v)
  local me = V.Me()
  for _, x in ipairs(V.votes) do
    if x.id == v.id and x.from == me then return x end
  end
end

local function paintVote(x, say_)
  local v, p = x.vote, win.voting
  local y = ITEMTOP + 22
  local left = secondsOf(v)
  p.track:SetPoint("TOPLEFT", T.pad, -(y + 5))
  p.fill:SetPoint("TOPLEFT", T.pad, -(y + 5))
  p.fill:SetWidth(math.max(1, (WIDE - 90) * left / math.max(1, v.secs)))
  show(p.fill, left > 0)
  show(p.track, true)
  set(p.time, V.Locked() and "paused" or left .. "s", WIDE - T.pad - 56, y + 4)
  local mine = V.Mine(v.id)
  local you = mine and not (mine.mine or V.Barred(mine))  -- the vote waits for him too
  set(p.count, countWords(v) .. " \194\183 " .. (you and "you have not answered: use the Votes window" or "names and answers show when the vote closes"), T.pad, y + 16)
  U.Ink(p.count, you and T.amber or T.why)
  local out = leftOut(v)
  show(win.left_out, #out > 0)
  show(win.everybody, #out > 0)
  win.left_out:SetText("Left out (" .. #out .. ")")
  U.Able(win.left_out, V.Locked() and V.LOCK or nil)
  U.Able(win.everybody, V.Locked() and V.LOCK or nil)
end

local function paintRequest(v, top)
  local name, n = request(v)
  showAll({ win.ask, win.addIt, win.decline }, name and true or false)
  if not name then return false end
  win.addIt.vote, win.addIt.target, win.decline.vote, win.decline.target = v, name, v, name
  win.addIt:SetText(L.Sole(v.tiers[1].key) and "Add as " .. v.tiers[1].label or "Add")
  local x = WIDE - T.pad - win.decline.need
  at(win.decline, x, top)
  x = x - T.gap - win.addIt.need
  at(win.addIt, x, top)
  set(win.ask, fit("! " .. name .. " asked to answer" .. (n > 1 and " (" .. n - 1 .. " more)" or ""), x - T.pad - T.gap), T.pad, top + 5, x - T.pad - T.gap)
  U.Able(win.addIt, V.Locked() and V.LOCK or nil, true)
  U.Able(win.decline, V.Locked() and V.LOCK or nil)
  return true
end

-- a row of buttons of the chosen item: {words, why, lit, fn}
local function paintActs(acts, top)
  local x = T.pad
  for i = 1, 4 do
    local b, a = win.acts[i], acts[i]
    if a then
      if b.says ~= a[1] then
        b.says, b.first = a[1], nil
        b:SetText(a[1])
      end
      b.fn = a[4]
      at(b, x, top)
      U.Able(b, a[2], a[3])
      x = x + b.need + T.gap
    else
      b:Hide()
    end
  end
end

local WHERE = { near = "%s is next to you.", far = "%s is far away.", offline = "%s is offline.", ["not in the raid"] = "%s is not in the raid.",
  ["in a fight"] = "In a fight: trading goes on after it.", ["? range unknown"] = "Range unknown: trade %s by hand." }

local function paintItem(x, notes)
  -- the fields are hidden only where this page has none: a hidden box loses the cursor, and this runs every second of a vote
  if not typing then win.field.holder:Hide() end
  if typing or not x or x.kind ~= "bags" then win.price.holder:Hide() win.secs.holder:Hide() end
  local hide = { win.head, win.sentence, win.priceL, win.gpL, win.secsL, win.sL, win.warning, win.marked,
    win.label, win.scroll2, win.footer, win.pickElse, win.ask, win.addIt, win.takeOff, win.decline, win.left_out, win.everybody,
    win.voting.track, win.voting.fill, win.voting.time, win.voting.count, win.listFoot, win.roll }
  showAll(hide, false)
  showAll(win.acts, false)
  showAll(win.heads, false)
  if x and x.kind == "bags" then keep() else keep() win.of = nil end
  if typing then
    win.of = nil
    set(win.head, "Type an item", T.pad, ITEMTOP + 4)
    set(win.label, "Item", T.pad, ITEMTOP + 31)
    at(win.field.holder, T.pad + 40, ITEMTOP + 26)
    local why = V.Locked() and V.LOCK or V.Lacks("put") or nil
    paintActs({ { "Put up", why, not why, function() M.PutField() end } }, ITEMTOP + 62)
    set(win.sentence, "Shift-click an item to put it up; a GP price can follow it.", T.pad, ITEMTOP + 96)
    return
  end
  if not x then return end
  local left = x.urgent and x.time .. " to trade" or nil  -- under an hour: in red and in words
  U.Ink(win.head, left and T.red or T.label)
  local headWords = join(x.name, left, slotWords(x.item), (x.kind == "closed" or x.kind == "unwanted") and x.vote and priceWords(x) or nil)
  local state_ = x.kind == "vote" and (V.Locked() and "vote paused" or "vote open") or x.kind == "closed" and "vote closed"
    or x.kind == "bags" and x.top or x.kind == "unwanted" and "nobody wanted it" or nil
  set(win.head, fit(join(headWords, state_), WIDE - 2 * T.pad), T.pad, ITEMTOP + 4)
  local locked = V.Locked() and V.LOCK or nil
  local de, bank = x.de, x.bank
  if x.kind == "bags" then
    local d = fields(x)
    if win.of ~= x.key then
      win.price:ClearFocus()  -- another line's words come into the fields: the cursor stays with the line it was put in
      win.secs:ClearFocus()
      local t = typed[x.key] or {}
      win.of, win.item, win.dflt = x.key, x.item, d
      win.price:SetText(t.price or d.price)
      win.secs:SetText(t.secs or d.secs)
    else  -- a repaint never overwrites what was typed
      for k, f in pairs({ price = win.price, secs = win.secs }) do
        if f:GetText() == win.dflt[k] and d[k] ~= win.dflt[k] then f:SetText(d[k]) end
      end
      win.dflt = d
    end
    local top = ITEMTOP + 26
    set(win.priceL, "Price", T.pad, top + 5)
    at(win.price.holder, T.pad + 40, top)
    set(win.gpL, "GP", T.pad + 112, top + 5)
    set(win.secsL, "Vote time", T.pad + 146, top + 5)
    at(win.secs.holder, T.pad + 218, top)
    set(win.sL, "s", T.pad + 280, top + 5)
    local roll = V.RollOnly(x.item)
    if not V.Recipe(x.item) then
      at(win.roll, T.pad + 312, top)
      win.roll.item, win.roll.checked = x.item, roll
      show(win.roll.mark, roll)
      win.roll:Show()
      local m = roll and V.MarkOf(x.item)
      if m and m.on and m.by and m.by ~= "" then  -- under the box, so that a token another officer ticked is not given away unseen
        win.marked:ClearAllPoints()
        win.marked:SetPoint("TOPRIGHT", win.roll:GetParent(), "TOPLEFT", WIDE - T.pad, -(ITEMTOP + 114))
        win.marked:SetText("Marked by " .. m.by .. ", " .. (date("%d %b", m.at):gsub("^0", "")))
        win.marked:Show()
      end
    end
    win.price:SetEnabled(not roll)  -- it has no say then: it shows the 0 it will be
    U.Ink(win.price, roll and T.why or T.white)
    local why = locked or V.Lacks("put")
    local acts = { { x.given and "Up again" or "Put up", why, not why, function() putUp(x) end },
      { "Give to...", locked, false, function(b) give(x, b) end } }
    if x.row then
      if de then acts[3] = { "To disenchanter", de[2], false, function() sendTo(x, "de", de[4]) end } end
      if bank then acts[4] = { "To bank", bank[2], false, function() sendTo(x, "bank", bank[4]) end } end
    elseif x.loose then
      acts[3] = { "Take off", nil, false, function()
        for i, l in ipairs(loose) do
          if l == x.loose then table.remove(loose, i) break end
        end
        M.Draw()
      end }
    end
    paintActs(acts, ITEMTOP + 62)
    if x.row then
      win.takeOff.line = x
      U.Able(win.takeOff)
      at(win.takeOff, WIDE - T.pad - win.takeOff.need, ITEMTOP + ITEMH - 26)
    end
    local said = win.said or not known(x.item) and not V.Recipe(x.item) and "! No price known: type it" or ""
    set(win.warning, said, T.pad, ITEMTOP + 98)
  elseif x.kind == "vote" then
    if x.vote then
      paintVote(x)
      at(win.left_out, T.pad, ITEMTOP + 116)
      at(win.everybody, T.pad + win.left_out.need + T.gap, ITEMTOP + 116)
      local out = leftOut(x.vote)
      show(win.left_out, #out > 0)
      show(win.everybody, #out > 0)
      win.takeOff.line = x
      U.Able(win.takeOff, V.Locked() and V.LOCK or nil)
      at(win.takeOff, WIDE - T.pad - win.takeOff.need, ITEMTOP + 116)
      paintRequest(x.vote, ITEMTOP + 144)
    else
      set(win.sentence, "Another officer's vote: answer in the Votes window.", T.pad, ITEMTOP + 30)
    end
  elseif x.kind == "closed" or x.kind == "unwanted" then
    local v = x.vote
    local rows_, d = rowsOf(v)
    local top = ITEMTOP + 22
    if x.kind == "unwanted" then
      local acts = {}
      if x.row then
        if de then acts[#acts + 1] = { "To disenchanter", de[2], not de[2], function() sendTo(x, "de", de[4]) end } end
        if bank then acts[#acts + 1] = { "To bank", bank[2], false, function() sendTo(x, "bank", bank[4]) end } end
      end
      acts[#acts + 1] = { "Give to...", locked, false, function(b) give(x, b) end }
      local why = locked or V.Lacks("put")
      acts[#acts + 1] = { "Put up again", why, false, function() putUp(x) end }
      paintActs(acts, top)
      top = top + 30
    end
    local lists = U.Try(V, "Lists")
    local drops = x.kind == "closed" and not L.Sole(v.tiers[1].key) and ns.Wish ~= nil
    listed = drops and (lists ~= nil or v.wish ~= nil or U.Try(V, "MyWish") ~= nil)
    columns(WIDE - 520)
    if x.kind == "closed" then
      for i, c in ipairs(M.COLUMNS) do
        local h = win.heads[i]
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", T.pad + COL[c[1]][1], -top)
        h:SetSize(COL[c[1]][2], 14)
        show(h, c[1] ~= "list" or listed)
      end
      top = top + 16
    end
    local asked = paintRequest(v, ITEMTOP + ITEMH - 56)
    local bottom = ITEMTOP + ITEMH - 28 - (asked and 30 or 0) - 16  -- the room of the line about wish lists, always: the same for every vote, nothing moves
    win.scroll2:ClearAllPoints()
    win.scroll2:SetPoint("TOPLEFT", T.pad, -top)
    win.scroll2:SetSize(TABLEW, bottom - top)
    win.scroll2:Show()
    local high, wanting, passed, own = paintRows(v, rows_, d)
    win.rows:SetSize(TABLEW, math.max(1, high))
    local foot
    if listed and (lists or v.wish) then
      foot = U.Try(ns.Wish, "Foot", lists and lists.v, V.night and V.night.Start and V.night.Start() or V.Now(), own)
    elseif drops and V.Officer(V.Me()) then
      foot = "No wish lists here: start the helper, or use Import."
    end
    if foot then set(win.listFoot, fit(foot, NOTE, T.small), T.pad, bottom + 1, NOTE) end
    local more = wanting - math.floor((bottom - top) / ROWH)
    set(win.footer, join(more > 0 and more .. (more == 1 and " more wants it" or " more want it"), passed > 0 and passed .. " passed"),
      T.pad, ITEMTOP + ITEMH - 20)
    at(win.pickElse, WIDE - T.pad - win.pickElse.need, ITEMTOP + ITEMH - 26)
    if x.kind == "closed" then
      win.takeOff.line = x
      U.Able(win.takeOff)
      at(win.takeOff, WIDE - T.pad - win.pickElse.need - T.gap - win.takeOff.need, ITEMTOP + ITEMH - 26)
    end
    U.Able(win.pickElse, locked or d.blocked and "Set a tier for " .. d.blocked .. " to award" or #others(v) == 0 and "Everybody has a line" or nil)
  elseif x.kind == "won" or x.kind == "de" or x.kind == "bank" then
    local r, me = x.row, V.Me()
    local words = r.who == me and (x.kind == "won" and "You won it yourself." or "It stays with you.")
      or x.where and WHERE[x.where] and WHERE[x.where]:format(r.who) or ""
    set(win.head, fit(join(x.name, left, x.kind == "won" and "won by " .. V.Color(r.who) or x.top, x.tier, x.gp), WIDE - 2 * T.pad), T.pad, ITEMTOP + 4)
    set(win.sentence, words, T.pad, ITEMTOP + 28)
    paintActs(x.acts, ITEMTOP + 54)
  else  -- over, gone, handed
    set(win.sentence, x.top, T.pad, ITEMTOP + 28)
    paintActs(x.acts, ITEMTOP + 54)
  end
end

-- ------------------------------------------------ Done

local function doneList()
  if done and not dirty then return done end
  dirty = false
  local entries = V.Entries()
  local undone, waiting, out = V.Undone(entries), {}, {}
  for _, r in ipairs(rows()) do
    if r.state ~= "handed" and r.award then waiting[r.award] = true end
  end
  for _, e in ipairs(L.Awards(entries)) do
    if not waiting[e.id] then out[#out + 1] = { t = e.t, entry = e, undone = undone[e.id], night = e.night } end
  end
  for _, r in ipairs(rows()) do
    if r.state == "handed" and (r.purpose == "de" or r.purpose == "bank") then out[#out + 1] = { t = r.handed, row = r, night = today() } end
  end
  table.sort(out, function(a, b) return a.t > b.t end)
  done = out
  return out
end

local function tonightDone(list)
  local n, key = 0, today()
  for _, x in ipairs(list) do
    if x.night == key then n = n + 1 end
  end
  return n
end

local function changeOptions(e, back)
  local out = {}
  local again = e.night == today() and e.item and { "Vote again", "again" }
  if not back then
    out = { { "Undo", "undo" }, { "Give to...", "give" } }
    if not (e.pug or L.Sole(e.tier)) then out[#out + 1] = { "Other answer", "tier" } end
    out[#out + 1] = { "To disenchanter", "de" }
  end
  if again then out[#out + 1] = again end
  return out
end

local function change(self)
  if self.row then return V.hand.Back(self.row) end
  local e, back = self.entry, self.back
  local id, sole = e.id, L.Sole(e.tier) and e.tier
  M.Choose(self, changeOptions(e, back), function(what)
    if what == "undo" then
      chooseReason(self, function(why) M.Change(id, "undo", why) end)
    elseif what == "give" then
      M.Choose(self, names(), function(who)
        if isPug(who) then return chooseReason(self, function(why) M.Change(id, "give", why, who) end) end
        if sole then return chooseReason(self, function(why) M.Change(id, "give", why, who, sole) end) end
        M.Choose(self, tierOptions(V.Settings().tiers), function(tier)
          chooseReason(self, function(why) M.Change(id, "give", why, who, tier) end)
        end)
      end)
    elseif what == "tier" then
      M.Choose(self, tierOptions(V.Settings().tiers), function(tier)
        chooseReason(self, function(why) M.Change(id, "tier", why, nil, tier) end)
      end, word(V.Settings().tiers, e.tier))
    elseif what == "de" then
      M.Choose(self, { { "Handed back and disenchanted", true } }, function() M.Change(id, "de") end)
    elseif back then
      M.Put("item:" .. e.item, nil, e.name)
    else  -- a standing award: it is taken back, then the item goes up again
      chooseReason(self, function(why)
        M.Change(id, "undo", why)
        M.Put("item:" .. e.item, nil, e.name)
      end)
    end
  end, "")
end

local function doneLine(i)
  if win.done[i] then return win.done[i] end
  local l = { head = U.Text(win.doneList, T.small, T.label), name = U.Text(win.doneList, T.body, T.white),
    sub = U.Text(win.doneList, T.small, T.why), rule = U.Line(win.doneList, T.rule), change = U.Button(win.doneList, "Change", change),
    icon = win.doneList:CreateTexture(nil, "ARTWORK") }
  l.icon:SetSize(32, 32)
  win.done[i] = l
  return l
end

local function paintDone(list)
  local y, n, group, key = 0, 0, nil, today()
  local set_ = V.Settings()
  for _, x in ipairs(list) do
    n = n + 1
    local l = doneLine(n)
    local head = x.night == key and "Tonight" or date("%d %b", x.t)
    if head ~= group then
      group = head
      set(l.head, head, 4, y + 3, 200)
      y = y + 20
    else
      l.head:Hide()
    end
    local e, r = x.entry, x.row
    local name = e and (e.name or V.ItemName(e.item)) or r.name or V.ItemName(r.item)
    local words
    if e then
      words = join(date("%H:%M", e.t), e.who and V.Color(e.who) .. (e.pug and "  pug" or ""), e.tier and word(set_.tiers, e.tier),
        e.gp and e.gp .. " GP", x.undone and (x.undone.why == "disenchant" and "disenchanted" or "undone"))
    else
      words = join(date("%H:%M", r.handed), V.Color(r.who), r.purpose == "de" and "to the disenchanter" or "to the bank")
    end
    local back = not e and r.who == V.Me()  -- kept for the bank or to disenchant: a slip is put right here
    local can = back or e and (not x.undone or #changeOptions(e, true) > 0)
    local wide = LISTW - 46 - (can and l.change.need + T.gap or 0)
    l.icon:SetTexture(V.Icon(e and e.item or r.item))
    l.icon:ClearAllPoints()
    l.icon:SetPoint("TOPLEFT", 4, -(y + 4))
    l.icon:Show()
    set(l.name, fit(name, wide), 42, y + 3, wide)
    local first, rest = words, nil  -- a long line goes on below: the word that says what became of the item is never cut off
    while U.Width(first, T.small) > wide and first:find(" \194\183 ") do
      local cut = first:match(".*() \194\183 ")
      first, rest = first:sub(1, cut - 1), join(first:sub(cut + 4), rest)
    end
    set(l.sub, rest and first .. "\n" .. rest or first, 42, y + 22, wide)
    if can then
      l.change.entry, l.change.back, l.change.row = e, x.undone and true or false, back and r.id or nil
      l.change:SetText(back and "Back" or "Change")
      at(l.change, LISTW - 4 - l.change.need, y + 7)
      U.Able(l.change, V.Locked() and V.LOCK or nil)
    else
      l.change:Hide()
    end
    l.rule:ClearAllPoints()
    local tall = rest and 56 or 40
    l.rule:SetPoint("TOPLEFT", 0, -(y + tall - 1))
    l.rule:SetPoint("TOPRIGHT", win.doneList, "TOPLEFT", LISTW, -(y + tall - 1))
    l.rule:Show()
    y = y + tall
  end
  for i = n + 1, #win.done do
    local l = win.done[i]
    showAll({ l.head, l.name, l.sub, l.rule, l.change, l.icon }, false)
  end
  win.doneList:SetHeight(math.max(1, y))
end

-- ------------------------------------------------ the choices and the frame

local function present(name)
  return name and V.Group()[name] and name or nil
end

local function paintChoices(notes)
  local n = V.pick and U.Try(V.pick, "Names") or {}
  for _, c in ipairs({ { win.collector, n.collector, "collector" }, { win.disenchanter, n.de, "disenchanter" } }) do
    local b, name = c[1], c[2]
    local ok = present(name)
    b.looks = ok and T.button or AMBER
    b:SetText(fit(name or "Choose", 72, T.body))
    b.current = name or "Nobody"
    U.Able(b, not V.pick and "Loot tonight is not there" or nil)
    if V.pick and not ok then
      notes[#notes + 1] = { 4, name and "! No " .. c[3] .. " in the raid: choose one above." or "! No " .. c[3] .. " set: choose one above." }
    end
  end
  win.votetime:Paint()
  if win.votetime.bad then notes[#notes + 1] = { 0, win.votetime.bad } end
end

local function missingBags()
  for _, name in ipairs({ "GetContainerNumSlots", "GetContainerItemInfo" }) do
    if not has(C_Container, name) then return "C_Container." .. name end
  end
end

local function open(list)
  local votes = 0
  for _, v in ipairs(M.votes) do
    if v.open then votes = votes + 1 end
  end
  return votes
end

local function counts()
  if V.hand and V.hand.Counts then return V.hand.Counts() end
  return 0, 0, nil, 0
end

-- a finished line that is only there because the mouse is over the list no longer counts
local function waitCount(list)
  local n = 0
  for _, x in ipairs(list) do
    if x.kind ~= "handed" then n = n + 1 end
  end
  return n
end

local function paintTitle(list, strip_)
  local _, trades, soon, nsoon = counts()
  local words = {}
  if strip_ then
    for _, v in ipairs(M.votes) do
      if v.open then words[#words + 1] = "vote paused \194\183 " .. secondsOf(v) .. "s left" break end
    end
  end
  words[#words + 1] = waitCount(list) .. " to hand out"
  if not strip_ then
    words[#words + 1] = trades .. " to trade"
    if V.Late() then words[#words + 1] = V.Late() end
    if nsoon > 0 then words[#words + 1] = ("|cffffb454! %d runs out in %d min|r"):format(nsoon, math.max(0, math.floor(soon / 60 + 0.5)))
    elseif open(list) > 0 then words[#words + 1] = open(list) .. (open(list) == 1 and " vote open" or " votes open") end
  end
  if tab == "done" then words = { tonightDone(doneList()) .. " done tonight" }
  elseif tab == "night" and V.night then words = { U.Try(V.night, "Words") or "Raid night" } end
  local x = T.pad + U.Width(U.RAIDWIN, T.title, true) + 10
  win.sub:ClearAllPoints()
  win.sub:SetPoint("TOPLEFT", x, -13)
  local room = WIDE - x - 40 - (strip_ and win.show.need + T.gap or 0)
  local says = (V.testing and "Tutorial \194\183 " or "") .. table.concat(words, " \194\183 ")
  win.sub:SetWidth(room)
  while #words > 1 and U.Width(says, T.small) > room do
    words[#words] = nil
    says = (V.testing and "Tutorial \194\183 " or "") .. table.concat(words, " \194\183 ")
  end
  win.sub:SetText(says)
end

-- the window keeps its top left corner when it shrinks to the title line and back
local function resize(high)
  if win:GetHeight() == high and win:GetWidth() == WIDE or win.sizing then return end
  local x, y = win:GetLeft(), win:GetTop()
  if x and y then
    win:ClearAllPoints()
    win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
  end
  win:SetSize(WIDE, high)
end

function M.Draw()
  if not (win and win:IsShown()) or V.testing and not V.fake then return end
  if win.drawing then return end
  win.drawing = true
  local notes = {}
  local list = gather(notes)
  local strip_ = SHRINK and V.Locked() and not expanded
  if strip_ then U.GripStop(win) end  -- a fight starts while he drags: the size is kept, then the strip
  show(win.sizer, not strip_)
  resize(strip_ and TITLE or HIGH)
  show(win.body, not strip_)
  show(win.show, strip_)
  paintTitle(list, strip_)
  if strip_ then
    U.Unchoose()
    win.drawing = false
    return
  end
  local running = M.Open()
  -- not away from the line somebody is typing for
  if win.running and not running and tab == "now" and not (win.price:HasFocus() or win.secs:HasFocus()) then chosen = nil end  -- the last vote closed: the first one to award
  win.running = running
  local x = pick(list)
  local shows = join(tab, chosen or "", x and x.kind or "", typing and "typing" or "")
  if win.shows ~= shows then U.Unchoose() win.said = nil end  -- an open list belongs to what was shown when it opened
  win.shows = shows
  local d = doneList()
  for _, b in ipairs(win.tabs) do
    b:SetText(b.key == "now" and "Now \194\183 " .. waitCount(list) or b.key == "done" and "Done \194\183 " .. tonightDone(d) or "Night")
    U.Able(b, nil, b.key == tab)
  end
  local waiting = waitingLines(list)
  win.listed = list
  U.Able(win.all, V.Locked() and V.LOCK or V.Lacks("put") or (tab ~= "now" or #waiting == 0) and "Nothing is waiting to be put up" or nil, true)
  show(win.nowPanel, tab == "now")
  show(win.donePanel, tab == "done")
  show(win.nightPanel, tab == "night")
  local said = {}
  if V.Locked() then said[#said + 1] = { 1, "! " .. V.LOCK } end
  for _, v in ipairs(tab == "now" and M.votes or {}) do  -- a request shows in its line's own part: said for the lines not chosen
    for name, state_ in pairs(v.open and not (x and x.vote == v) and v.asks or {}) do
      if state_ == "open" then said[#said + 1] = { 2, "! " .. name .. " asks to answer " .. V.ItemName(v.item) .. ": click its line." } end
    end
  end
  local lacks = missingBags()
  if tab == "now" then
    paintChoices(said)
    paintList(list)
    show(win.empty, #list == 0 and not typing)
    show(win.scroll, #list > 0)
    paintItem(x, notes)
    if lacks and V.hand then said[#said + 1] = { 3.9, "! Not possible in this game version: " .. lacks .. " is missing" } end
    for why in pairs(notes) do
      if why ~= V.LOCK then said[#said + 1] = { why:find("^In a fight") and 3 or 5, "! " .. why:gsub("%.$", "") .. "." } end
    end
    if x and x.kind == "closed" then
      local w, dd = winnerOf(x.vote)
      if dd.blocked then said[#said + 1] = { 3.5, "! Set a tier for " .. dd.blocked .. " to award" }
      elseif #dd.need > 0 then
        local who = {}
        for i, p in ipairs(dd.need) do who[i] = p.name end
        said[#said + 1] = { 3.5, "! Waiting for a roll from " .. table.concat(who, ", ") }
      elseif x.vote.recipe and not db.crafters then said[#said + 1] = { 3.7, "No guild crafters read: import the website's text." }
      end
      if w then
        local tier = L.Tier(x.vote.tiers, w.tier)
        said[#said + 1] = { 3.8, join("Winner " .. w.name, w.pug and "pug" or tier.label, not w.pug and cost(x.vote, w.name, tier) .. " GP" or nil,
          SHOW_WHY and dd.why or nil) }
      end
    elseif SlowPatrolDB.voteSecs and SlowPatrolDB.voteSecs ~= V.SiteSecs() and not V.testing then
      said[#said + 1] = { 9, ("Vote time: %d seconds. The website says %d seconds."):format(SlowPatrolDB.voteSecs, V.SiteSecs()) }
    elseif x and x.kind == "bags" then
      said[#said + 1] = { 10, "Alt-click an item in your bags to add it." }
    end
  elseif tab == "done" then
    paintDone(d)
    if #d == 0 then said[#said + 1] = { 8, "Nothing awarded yet" } end
    if #list == 0 and #d > 0 then said[#said + 1] = { 9, "Nothing waits. Change puts an award right." } end
  else
    U.Try(V.night, "PaintTab")
  end
  table.sort(said, function(a, b) return a[1] < b[1] or a[1] == b[1] and a[2] < b[2] end)
  local words = said[1] and said[1][2] or ""
  win.note:SetText(fit(words, NOTE, T.small))
  U.Ink(win.note, words:find("^!") and T.amber or T.label)
  local _, trades = counts()
  U.Able(win.tell, not V.hand and "The list to hand out is not there" or V.Locked() and V.LOCK or trades == 0 and "Nothing to trade" or nil)
  U.Able(win.add, V.Locked() and V.LOCK or nil)
  U.Able(win.copy, V.testing and "Not in the tour" or nil)
  win.drawing = false
end

function M.PaintClock() M.Draw() end

function M.Paint()
  U.Try(V.hand, "Changed")  -- every change of the record and the votes passes here: the list to hand out follows
  dirty = true
  M.Draw()
end

function M.Dirty() dirty = true end

local function addFromBags(self)
  local function typeOne()
    typing, win.said = true, nil
    M.Draw()
    win.field:SetFocus()
  end
  if V.testing then return say("learning: your bags are left alone.") end
  if not V.hand then return typeOne() end
  V.hand.AddFrom(self, typeOne)
end

local function build()
  win = V.Window("SlowPatrolLoot", "lootWindow", "DIALOG", 10, -104)  -- not "loot": that key of the saved file is the record
  win.again = "/sp loot"
  win:SetSize(WIDE, TALL)
  win.head:SetText(U.RAIDWIN)
  U.Font(win.sub, T.small)  -- the longer name leaves less room beside it
  win.body = CreateFrame("Frame", nil, win)
  win.body:SetAllPoints()
  local body = win.body
  win.show = U.Button(win, "Show", function() expanded = true M.Draw() end)
  win.show:SetPoint("TOPRIGHT", -40, -7)
  win.tabs = {}
  local x = T.pad
  for _, key in ipairs({ "now", "done", V.night and "night" }) do
    if key then
      local b = U.Button(body, key == "now" and "Now \194\183 88" or key == "done" and "Done \194\183 888" or "Night", function(self) M.View(self.key) end)
      b.key = key
      b:SetPoint("TOPLEFT", x, -(TITLE + 2))
      x = x + b.need + T.gap
      win.tabs[#win.tabs + 1] = b
    end
  end
  win.all = U.Button(body, "Put up all", function(self)
    local waiting = waitingLines(win.listed or {})
    if #waiting <= MANY then return putAll(win.listed) end
    M.Choose(self, { { "Put up " .. #waiting, true } }, function() putAll(win.listed) end)
  end)
  win.all:SetPoint("TOPRIGHT", -T.pad, -(TITLE + 2))

  local function panel()
    local p = CreateFrame("Frame", nil, body)
    p:SetAllPoints()
    return p
  end
  win.nowPanel, win.donePanel, win.nightPanel = panel(), panel(), panel()
  local now = win.nowPanel
  local y, x = TITLE + 38, T.pad
  local function choice(words, wide, onClick)  -- as U.Option draws a list: its words at the left, a v at the right
    local w = U.Width(words, T.small) + 2
    local label = text(now, T.small, T.label, x, y + 6, w)
    label:SetText(words)
    local b = U.Button(now, "-", onClick)
    U.Drop(b)
    b:SetPoint("TOPLEFT", x + w + 2, -y)
    b:SetSize(wide, T.high)
    local write = b.SetText  -- one width, whatever name is chosen
    function b:SetText(t)
      write(self, t)
      self:SetSize(wide, T.high)
    end
    x = x + w + 2 + wide + 4
    return b, label
  end
  local function people(key, self)
    M.Choose(self, V.pick.People(), function(who)
      V.pick.Set(key, who)
      M.Draw()
    end, self.current)
  end
  win.collector, win.collectorL = choice("Collector", 107, function(self) people("collector", self) end)
  win.disenchanter, win.disenchanterL = choice("Disenchanter", 107, function(self) people("de", self) end)
  win.votetime = V.SecsField(now, M.Paint)
  local w = U.Width("Vote time", T.small) + 2
  win.votetimeL = text(now, T.small, T.label, x, y + 6, w)
  win.votetimeL:SetText("Vote time")
  win.votetime.holder:SetPoint("TOPLEFT", x + w + 2, -y)
  win.votetime.holder:SetSize(44, T.high)
  text(now, T.small, T.label, x + w + 48, y + 6, 12):SetText("s")

  win.scroll = U.Scroll(now)
  win.scroll:SetPoint("TOPLEFT", 6, -LISTTOP)
  win.list = CreateFrame("Frame", nil, win.scroll)
  win.list:SetSize(LISTW, LINE)
  win.scroll:SetScrollChild(win.list)
  win.lines = {}
  win.empty = text(now, T.body, T.label, T.pad, LISTTOP + 10, WIDE - 2 * T.pad)
  win.empty:SetHeight(40)
  win.empty:SetWordWrap(true)
  win.empty:SetText("Nothing to hand out. Items you pick up in a raid appear here.")
  local rule = U.Line(now, T.edge)

  win.head = U.Text(now, T.body, T.label)
  win.sentence = U.Text(now, T.body, T.white)
  win.sentence:SetWidth(WIDE - 2 * T.pad)
  win.priceL, win.gpL, win.secsL, win.sL, win.label = U.Text(now, T.body, T.label), U.Text(now, T.body, T.label), U.Text(now, T.body, T.label),
    U.Text(now, T.body, T.label), U.Text(now, T.body, T.label)
  win.price, win.secs, win.field = U.Field(now), U.Field(now), U.Field(now)
  win.price.holder:SetSize(64, 26)
  win.secs.holder:SetSize(56, 26)
  win.field.holder:SetSize(420, 26)
  local function go()
    local x_ = byKey(win.listed or {}, chosen)
    if x_ then putUp(x_) end
  end
  for _, f in ipairs({ win.price, win.secs }) do
    U.On(f, "OnEnterPressed", go)
    U.On(f, "OnEscapePressed", function(self) self:ClearFocus() end)
  end
  U.On(win.price, "OnTabPressed", function() win.secs:SetFocus() end)
  U.On(win.secs, "OnTabPressed", function() if not win.roll.checked then win.price:SetFocus() end end)
  -- a checkbox: a box that is filled when ticked, and its words; the whole of it takes the click
  local box_ = CreateFrame("Button", nil, now)
  box_.usable = true
  box_.label = U.Text(box_, T.body, T.white)
  box_.label:SetPoint("LEFT", 24, 0)
  box_:SetFontString(box_.label)
  box_:SetText("Roll or Pass")
  box_:SetSize(24 + math.ceil(U.Width("Roll or Pass", T.body)), 26)
  local edge = U.Solid(box_, T.fieldEdge, "BORDER")
  edge:SetSize(18, 18)
  edge:SetPoint("LEFT", 0, 0)
  local ground = U.Solid(box_, T.field, "ARTWORK")
  ground:SetSize(16, 16)
  ground:SetPoint("LEFT", 1, 0)
  box_.mark = U.Solid(box_, T.accent, "OVERLAY")
  box_.mark:SetSize(10, 10)
  box_.mark:SetPoint("LEFT", 4, 0)
  U.On(box_, "OnClick", function(self)
    keep()
    if typed[win.of] then typed[win.of].price = nil end  -- what stood in the price field belonged to the other kind
    V.MarkRoll(self.item, not self.checked)
    win.of = nil  -- the fields are filled anew
    M.Draw()
  end)
  win.roll = box_
  U.On(win.field, "OnEnterPressed", function() M.PutField() end)
  U.On(win.field, "OnEscapePressed", function(self) self:ClearFocus() end)
  win.warning = U.Text(now, T.small, T.amber)
  win.warning:SetWidth(WIDE - 2 * T.pad)
  win.marked = U.Text(now, T.small, T.why)
  win.acts = {}
  for i = 1, 4 do
    win.acts[i] = U.Button(now, "-", function(self)
      if self.fn then self.fn(self) end
    end)
  end

  local v = { track = U.Solid(now, T.rule), fill = U.Solid(now, T.accent, "OVERLAY"), time = U.Text(now, T.body, T.why),
    count = U.Text(now, T.small, T.why) }
  v.track:SetSize(430, 6)
  v.fill:SetSize(1, 6)
  v.count:SetWidth(WIDE - 2 * T.pad)
  win.voting = v


  win.heads = {}
  for i, c in ipairs(M.COLUMNS) do
    local t = U.Text(now, T.small, T.label)
    t:SetSize(COL[c[1]][2], 14)
    if c[1] ~= "name" and c[1] ~= "tier" and c[1] ~= "list" then t:SetJustifyH("RIGHT") end
    t:SetText(c[2])
    win.heads[i] = t
  end
  win.scroll2 = U.Scroll(now)
  win.rows = CreateFrame("Frame", nil, win.scroll2)
  win.rows:SetSize(TABLEW, 1)
  win.scroll2:SetScrollChild(win.rows)
  win.footer = U.Text(now, T.small, T.label)
  win.footer:SetSize(280, 15)
  win.listFoot = U.Text(now, T.small, T.label)
  win.listFoot:SetSize(NOTE, 15)
  win.takeOff = U.Button(now, "Take off", function(self) M.TakeOff(self.line) end)
  win.pickElse = U.Button(now, "Someone without a line", function(self)
    local x_ = byKey(win.listed or {}, chosen)
    if x_ and x_.vote then pickElse(x_.vote, self) end
  end)
  local function theChosen()
    local x_ = byKey(win.listed or {}, chosen)
    return x_ and x_.vote
  end
  win.left_out = U.Button(now, "Left out (0)", function(self)
    local vv = theChosen()
    if not vv then return end
    local out = {}
    for i, name in ipairs(leftOut(vv)) do
      out[i] = { name .. " \194\183 " .. reason(vv, name, vv.out[name]) .. (vv.asks[name] == "open" and " \194\183 asked" or ""), name }
    end
    M.Choose(self, out, function(name) M.Allow(vv, name) end)
  end)
  win.everybody = U.Button(now, "Let everybody answer", function()
    local vv = theChosen()
    if vv then M.Allow(vv) end
  end)
  win.ask = U.Text(now, T.body, T.amber)
  win.ask:SetHeight(17)
  win.addIt = U.Button(now, "Add as Need", function(self)
    local vv, name = self.vote, self.target
    if L.Sole(vv.tiers[1].key) then return M.Add(vv, name, vv.tiers[1].key) end
    M.Choose(self, tierOptions(vv.tiers), function(tier) M.Add(vv, name, tier) end)
  end)
  win.decline = U.Button(now, "Decline", function(self) M.Decline(self.vote, self.target) end)

  win.doneScroll = U.Scroll(win.donePanel)
  win.doneScroll:SetPoint("TOPLEFT", 6, -(TITLE + 34))
  win.doneList = CreateFrame("Frame", nil, win.doneScroll)
  win.doneList:SetSize(LISTW, 1)
  win.doneScroll:SetScrollChild(win.doneList)
  win.done = {}
  if V.night then U.Try(V.night, "Panel", win.nightPanel, TITLE + 34) end

  local low = U.Line(body, T.rule)
  win.add = U.Button(body, "Add from bags", addFromBags)
  win.tell = U.Button(body, "Tell the raid", function() U.Try(V.hand, "Tell") end)
  win.copy = U.Button(body, "Copy for the website", V.Copy)
  win.note = U.Text(body, T.small, T.label)
  win.note:SetSize(NOTE, 15)  -- ends before the grip's arrow
  local function place()  -- what stands lower in a taller window, and wider in a wider one
    win.list:SetWidth(LISTW)
    for _, l in ipairs(win.lines) do
      l.back:SetSize(LISTW, LINE - 1)
      l.rule:SetPoint("TOPRIGHT", win.list, "TOPLEFT", LISTW, l.under)
    end
    win.empty:SetWidth(WIDE - 2 * T.pad)
    win.sentence:SetWidth(WIDE - 2 * T.pad)
    win.warning:SetWidth(WIDE - 2 * T.pad)
    win.field.holder:SetSize(WIDE - 100, 26)
    win.voting.track:SetSize(WIDE - 90, 6)
    win.voting.count:SetWidth(WIDE - 2 * T.pad)
    for i, c in ipairs(M.COLUMNS) do win.heads[i]:SetSize(COL[c[1]][2], 14) end
    for _, r in ipairs(lines) do
      for key, t in pairs(r.cells) do t:SetSize(COL[key][2], 17) end
    end
    win.rows:SetWidth(TABLEW)
    win.doneList:SetWidth(LISTW)
    win.note:SetSize(NOTE, 15)
    if V.night then U.Try(V.night, "Wide", WIDE) end
    win.scroll:SetSize(LISTW, LISTH)
    rule:SetPoint("TOPLEFT", 0, -(ITEMTOP - 1))
    rule:SetPoint("TOPRIGHT", 0, -(ITEMTOP - 1))
    win.doneScroll:SetSize(LISTW, ITEMTOP + ITEMH - TITLE - 36)
    low:SetPoint("TOPLEFT", 0, -(ITEMTOP + ITEMH))
    low:SetPoint("TOPRIGHT", 0, -(ITEMTOP + ITEMH))
    U.Row({ win.add, win.tell, win.copy }, "TOPLEFT", T.pad, -(ITEMTOP + ITEMH + 6))
    win.note:SetPoint("TOPLEFT", T.pad, -(HIGH - 18))
  end
  local function follow(wide, high)
    room(wide, high)
    place()
    M.Draw()
  end
  U.Grip(win, { first = { WIDE, TALL }, least = { WIDE, TALL }, still = true, follow = follow,
    apply = function(wide, high)
      if not (SHRINK and V.Locked() and not expanded) then resize(high) end
      follow(wide, high)
    end })
  U.On(win, "OnHide", function()
    if win:IsShown() then return end  -- the whole screen was hidden
    U.Unchoose()
    typing = false
  end)
end

local function open_()
  if not win then build() end
end

function M.PutField()
  if M.PutText(win.field:GetText()) then
    win.field:SetText("")
    win.field:ClearFocus()
    typing = false
    M.Draw()
  end
end

-- the winner and why, once a vote is closed: the addon's proposal, or what was awarded. Never anything of a running vote
function M.Result(id)
  local v = find(id)
  if not v or v.open then return nil end
  if v.awarded then return v.awarded.name, v.awarded.why end
  local _, d = rowsOf(v)
  if d.winner then return d.winner.name, d.why end
end

local TABS = { vote = "now", put = "now", awards = "done", now = "now", done = "done", night = "night" }

-- the window on a tab ("now", "done", "night"), and on that vote
function M.Goto(to, id)
  if not V.Officer(V.Me()) then return say("running loot is for officers") end
  M.Show()
  M.View(to)
  if id then M.Select(id) end
end

function M.Select(id)
  chosen, typing = "v" .. id, false
  for _, r in ipairs(rows()) do
    if r.vote == id and r.state ~= "handed" then chosen = "r" .. r.id end
  end
  M.Draw()
end

-- what the window shows, to put it back after X.Real
function M.Views(old)
  if not old then return { tab, chosen } end
  tab, chosen = old[1], old[2]
end

-- the tab while the window shows, else false
function M.Shown() return win and win:IsShown() and tab or false end

function M.View(to)
  to = TABS[to] or "now"
  if to == "night" and not V.night then to = "now" end
  tab, typing = to, false
  if to == "now" and V.hand and not V.testing then U.Try(V.hand, "Scan") end
  dirty = true
  M.Draw()
  U.Try(V.test, "Look")
end

function M.Hide()
  if win then win:Hide() end
end

function M.Frame() return win end

-- for the tour (LootTest.lua): what its ring goes round, the window, and whether that is inside the list
function M.Part(what, item)
  if not (win and win:IsShown()) then return end
  if what == "copy" then return { win.copy }, win end
  local key = what:match("^tab:(%a+)$")
  for _, b in ipairs(win.tabs) do
    if b.key == key then return { b }, win end
  end
  if what == "choices" and tab == "now" then
    return { win.collectorL, win.collector, win.disenchanterL, win.disenchanter, win.votetimeL, win.votetime.holder }, win, true
  end
  if what == "change" and tab == "done" then
    for _, l in ipairs(win.done) do
      if l.change:IsShown() and (not item or l.change.entry.item == item) then return { l.change }, win, true end
    end
    return
  end
  if tab ~= "now" then return end
  if what == "wishcol" then  -- the head of the column List on a closed vote
    for i, c in ipairs(M.COLUMNS) do
      if c[1] == "list" and win.heads[i]:IsShown() then return { win.heads[i] }, win, true end
    end
    return
  end
  if what == "list" then  -- what is written in it, not the empty room under it
    local out = {}
    for _, r in ipairs(lines) do
      for _, t in ipairs({ r.head, r.cells.name, r.said }) do
        if t:IsShown() and (t:GetText() or "") ~= "" then out[#out + 1] = t end
      end
    end
    return out, win, true
  end
  if what == "award" then
    local first
    for _, r in ipairs(lines) do
      if r.award:IsShown() then
        if r.award.lit then return { r.award }, win, true end
        first = first or r.award  -- the rolls of a tie are still on their way: nothing is lit yet
      end
    end
    if first then return { first }, win, true end
    return
  end
  for _, l in ipairs(win.lines) do
    if l.line and (not item or l.line.item == item) then
      if what == "trade" then
        if l.button:IsShown() and l.button.says == "Trade" then return { l.button }, win, true end
      else
        local out = { l.name, l.sub, l.top }
        if l.button:IsShown() then out[#out + 1] = l.button end
        return out, win, true
      end
    end
  end
end

-- vote: a vote was just put up
function M.Show(vote)
  if not V.Officer(V.Me()) then return say("running loot is for officers") end
  open_()
  if vote then tab = "now" end
  dirty, expanded = true, false
  win:Show()
  M.Draw()
end

-- the bar's button and /sp loot: open on Now, closed when it shows that already
function M.Toggle(to)
  to = to or "now"
  if win and win:IsShown() and tab == to then return win:Hide() end
  if not V.Officer(V.Me()) then return say("running loot is for officers") end
  open_()
  M.Show()
  M.View(to)
end

-- an alt-clicked item lands in the list, chosen
function M.Single(link)
  local item = idOf(link)
  if not item or not V.Officer(V.Me()) then return end
  open_()
  tab, typing = "now", false
  U.Try(V.hand, "FromBags", link)
  local key
  for _, r in ipairs(rows()) do
    if r.item == item and r.state == "bags" and not r.purpose and not r.vote then key = "r" .. r.id end
  end
  if not key then
    for i = 1, #drops do
      if idOf(drops[i]) == item and state(i) ~= "up" then key = "c" .. item .. ".1" end
    end
  end
  if not key then
    for _, l in ipairs(loose) do
      if l.item == item then key = l.key end
    end
  end
  if not key then
    nLoose = nLoose + 1
    key = "l" .. nLoose
    loose[#loose + 1] = { key = key, item = item, link = link }
  end
  keep()
  chosen = key
  M.Show()
  chosen = key
  M.Draw()
end

-- the lock of a boss fight came or went
function M.Lock()
  if not V.Locked() then expanded = false end
  M.Paint()
end

columns(0)

V.master = M
ns.LootMaster = M
return M
