-- The tour, on the page "Tutorial": a pretend evening on your own screen. The windows and the logic are the real ones; the people,
-- the items and the record are not. It never goes on by itself: a callout says what to look at, a ring marks the button, each step waits for Next.
-- While it runs nothing is sent (LootVote.lua: V.testing) and the real record is only touched by what really comes in from others (X.Real).
local _, ns = ...
local L, U, V, M, N = ns.Loot, ns.UI, ns.LootVote, ns.LootMaster, ns.LootNight
local X = {}
local T = U.T

-- name -> class, EP, GP: the invented raiders of the mock-ups. The start of the night adds 50 EP: then the first two stand equal at 3.00
local PEOPLE = { Thornbark = { "DRUID", 1030, 360 }, Vexa = { "ROGUE", 1057, 396 }, ["Old Marrow"] = { "WARRIOR", 1237, 540 }, Kettlebell = { "WARRIOR", 670, 200 },
  ["Pippa Quill"] = { "MAGE", 1090, 380 }, Brisket = { "PALADIN", 1120, 450 }, Mirelle = { "PRIEST", 1219, 495 }, Dunmoor = { "SHAMAN", 742, 261 } }
local PUG = "Grubnatz"
local ITEM, NAME = 1, "Heart of the Drowned Grove"
local PLAN, PLAN_NAME = 2, "Schematic: Pretend Scope"
local SHARD, SHARD_NAME = 277178, "Corrupted Sorrowful Shard"  -- one nobody can wear
-- what the addons of the others "found": one can learn it, one knows it, Vexa is never checked
local CHECKS = { { "Thornbark", "can" }, { "Old Marrow", "known" } }
local ANSWERS = { { 2, "Thornbark", "bis" }, { 3, "Pippa Quill", "bis" }, { 4, "Brisket", "bis" }, { 5, "Vexa", "major" }, { 6, "Mirelle", "major" },
  { 7, "Dunmoor", "minor" }, { 8, "Old Marrow", "pass" }, { 9, "Kettlebell", "os" } }
-- their pretend wish lists for the item (the letter of the choice, false: a list without it). Dunmoor has none, Brisket answers above theirs
local LISTS = { Thornbark = "b", ["Pippa Quill"] = "m", Brisket = "m", Vexa = "m", Mirelle = "m", ["Old Marrow"] = false, Kettlebell = "o" }
local ROLLS = { Thornbark = 71, ["Pippa Quill"] = 38, Brisket = 55, Vexa = 91, Mirelle = 22, Dunmoor = 64, Kettlebell = 12 }
local SECS, IDLE, LATER, TRIES = 3600, 900, 10, 3  -- a pretend vote does not run out while you look; TRIES: how often the question is closed unanswered
local WIDE, GAP, OUT, ASK = 320, 12, 5, 380  -- the callout, its distance to the window, how far the ring stands out, the question
local MORE = "The page Tutorial goes on where you were."

local run, real, fake, pretend, wasOpen, mainWas, boardWas = 0, nil, nil, nil, false, false, false
local bar, at, done, touched, v, note  -- the callout, the step in the chapter, whether its task was done, the last click, the step's vote
local queue, qi, side, dragged, target, ringed, holder = {}, 1, nil, false, nil, nil, nil
local spot, been, had, leaving  -- where the callout stood; the step's place was reached, its target seen; it is about to go on
local pass, finale
local arrived, clicked, busy_  -- the step's arrive() was run; the line about your last click; the screen is being set

local function say(text) print("SlowPatrol: " .. text) end
local function R() return ns.Raid end

-- fn after s seconds, unless the evening has ended by then
local function later(s, fn)
  local mine = run
  local function go()
    if run == mine and V.testing then fn() end
  end
  C_Timer.After(s, function() U.Try({ go = go }, "go") end)
end

local function use(store)
  V.Use(store)
  M.Use(store)
  N.Use(store)
  U.Try(V.hand, "Use", store)
  U.Try(V.pick, "Use", store)
end

-- ---------------------------------------------------------------- your settings: copied at the start, put back at the end

-- not copied: the loot record (the pretend evening keeps it apart and real news must stay), the tour's own progress and what comes in
local KEPT_OUT = { loot = true, learn = true, tourCopy = true, whispers = true }

local function dup(x)
  if type(x) ~= "table" then return x end
  local out = {}
  for k, v_ in pairs(x) do out[k] = dup(v_) end
  return out
end

local function snapshot()
  local out = {}
  for k, x in pairs(SlowPatrolDB) do
    if not KEPT_OUT[k] then out[k] = dup(x) end
  end
  return out
end

-- in place: others hold these tables
local function fill(into, from, skip)
  for k in pairs(into) do
    if from[k] == nil and not (skip and skip[k]) then into[k] = nil end
  end
  for k, x in pairs(from) do
    if type(x) == "table" and type(into[k]) == "table" then fill(into[k], x) else into[k] = dup(x) end
  end
end

-- at the end of the tour, at logout, and at loading when a copy was left behind
function X.Restore()
  local c = SlowPatrolDB and SlowPatrolDB.tourCopy
  if type(c) ~= "table" then return end
  SlowPatrolDB.tourCopy = nil
  if not c.live then fill(SlowPatrolDB, c.data, KEPT_OUT) end  -- live: the real settings are in place already (X.Real)
  U.Scale(c.size)
  U.Try(U, "Face", SlowPatrolDB.font or "auto")
end

-- sorted words of a value, to see that something changed
local function words_of(x)
  if type(x) ~= "table" then return tostring(x) end
  local keys, out = {}, {}
  for k in pairs(x) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for i, k in ipairs(keys) do out[i] = tostring(k) .. "=" .. words_of(x[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end

local sig  -- your settings as the callout last saw them

-- does something with the real record and the real settings while the tour runs
function X.Real(fn)
  if not V.testing then return fn() end
  local view, copy_, mine = M.Views(), SlowPatrolDB.tourCopy, nil
  if copy_ then
    mine = snapshot()
    fill(SlowPatrolDB, copy_.data, KEPT_OUT)
    copy_.live = true  -- if fn ends the tour: keep what is there, still put the size, font and Boss bar back
  end
  V.fake = nil
  use(real)
  local ok, err = pcall(fn)
  if V.testing then  -- fn may have ended the tour
    if copy_ then
      copy_.data, copy_.live = snapshot(), nil
      fill(SlowPatrolDB, mine, KEPT_OUT)
      sig = nil
    end
    V.fake = fake
    use(pretend)
    M.Views(view)
  end
  if not ok then error(err, 0) end
end

local function night()
  if not N.Running() then
    N.Begin(true)
    if pretend.night then pretend.night.stop = V.Now() + 4 * 3600 end  -- no end question before its step
  end
end

-- 50 EP and the items' votes of a chapter that shows priorities
local function started()
  night()
  N.Hide()
end

-- what the others do in the vote on the item, after their seconds; never in your name
local function answers(vote, now)
  local me = V.Me()
  local function after(s, fn) if now then fn() else later(s, fn) end end
  for _, a in ipairs(ANSWERS) do
    if a[2] ~= me then
      after(a[1], function()
        M.Answered(vote.id, a[2], a[3], a[2])
        if a[2] == "Pippa Quill" then M.Choice(vote.id, a[2], (N.Start() or V.Now()) - 600, "b") end  -- a newer choice from their own addon, made before the raid
      end)
    end
  end
  after(6, function() M.Roll(PUG, 63, 1, 100) end)
end

local function replies(vote, now)
  local me = V.Me()
  local function after(s, fn) if now then fn() else later(s, fn) end end
  for _, c in ipairs(CHECKS) do
    if c[1] ~= me then after(1, function() M.Checked(vote.id, c[1], c[2]) end) end
  end
  for i, name in ipairs({ "Thornbark", "Vexa", "Pippa Quill" }) do  -- Vexa and Pippa are never checked; one of them may be you
    if name ~= me then after(i + 1, function() M.Answered(vote.id, name, "need", name) end) end
  end
end

-- after your own answer on the shard: two others roll, the vote closes, and the highest roll is awarded, so the card names it
local function rolled(vote, now)
  local me, others = V.Me(), {}
  for _, name in ipairs({ "Thornbark", "Vexa", "Pippa Quill" }) do
    if name ~= me then others[#others + 1] = name end
  end
  local function after(s, fn) if now then fn() else later(s, fn) end end
  after(1, function()
    for i = 1, 2 do M.Answered(vote.id, others[i], "roll", others[i]) end
  end)
  after(3, function()
    M.Close(vote)
    M.Roll(others[1], 12, 1, 100)
    M.Roll(others[2], 47, 1, 100)
  end)
  after(5, function() M.Win(vote) end)
end

-- the loot master's pretend vote of "An item drops": answered by the others, and it does not run out while you look
local function adopt()
  if v and v.item == ITEM and v.answers then return true end
  for _, x in ipairs(M.votes) do
    if x.item == ITEM and not x.awarded then
      v = x
      x.ends, x.till, x.secs = GetTime() + SECS, V.Now() + SECS, SECS
      local mine = V.Mine(x.id)
      if mine then mine.ends, mine.secs = x.ends, SECS end
      answers(x)
      return true
    end
  end
  return false
end

local function dropped()
  for _, r in ipairs(U.Try(V.hand, "Rows") or {}) do
    if r.item == ITEM then return end
  end
  U.Try(V.hand, "Pretend", ITEM, NAME, 3 * 3600 + 12 * 60)
end

local function putUp()
  dropped()
  if not adopt() then
    M.Put("item:" .. ITEM, nil, NAME)
    adopt()
  end
end

-- the Loot window on the line of the chapter's vote
local function onVote()
  U.Try(ns.Main, "Hide")  -- the way here went over the main window, which would lie beside the Loot window
  V.CloseVotes()
  M.View("now")
  if v then M.Select(v.id) end
end

-- a vote as a raider gets it: from an invented loot master
local function theirs(again, also)
  if again and v then return V.ShowVote(v) end
  local from, id = V.Me() == "Brisket" and "Mirelle" or "Brisket", "learn." .. run .. (also or "")
  V.Opened({ id = id, item = ITEM, secs = SECS, price = 100, tiers = V.Settings().tiers }, from, from)
  for _, x in ipairs(V.votes) do
    if x.id == id then v = x end
  end
end

-- the vote is over: what everybody said, by priority
local function result()
  if not v then return end
  local me, set, standings = V.Me(), V.Settings(), V.Standings()
  local rows = {}
  local function row(name, tier)
    local _, _, pr = L.Of(standings, name, set.base, set.alts)
    local t = L.Tier(v.tiers, tier)
    rows[#rows + 1] = { name = name, tier = tier, pr = pr, roll = (name == "Thornbark" or name == "Pippa Quill") and ROLLS[name] or nil,
      rank = t and t.pct or -1 }
  end
  for _, a in ipairs(ANSWERS) do
    if a[2] ~= me and a[3] ~= "pass" then row(a[2], a[3]) end
  end
  if v.mine and v.mine ~= "pass" then row(me, v.mine) end
  table.sort(rows, function(a, b) return a.rank > b.rank or a.rank == b.rank and (a.pr > b.pr or a.pr == b.pr and (a.roll or 0) > (b.roll or 0)) end)
  V.Closed(v.id, v.from)
  V.Results(v.id, v.from, rows, true)
  if rows[1] then  -- the card then names a winner, as after an award
    local t = L.Tier(v.tiers, rows[1].tier)
    V.Won(v.id, v.from, rows[1].name, rows[1].tier, L.Cost(100, t and t.pct or 0))
  end
  V.ShowVote(v)
end

local function chat(...)
  local lines = {}
  for i, l in ipairs({ ... }) do lines[i] = "\194\183 " .. l end
  return table.concat(lines, "\n")
end

local function page(name) U.Try(ns.Main, "Show", name) end
local function on(name) return function() page(name) end end
-- the bar's Votes and Your loot are lit in the tour, with a pretend vote and a pretend won item behind them
local function examples()
  if not (v and not v.closed) then theirs(false, "bar") end
  V.CloseVotes()
  U.Try(V.hand, "PretendWon", "Thornbark", ITEM)
  U.Try(V.hand, "Hide")
end
-- the page Recruit with invented players, scores and whispers; nothing of it is saved, and nothing is searched
local function recruits(searched)
  local now = time()
  local function who(name, class, roles, spec) return { name = name, invite = name, class = class, level = 60, roles = roles, listedSpec = spec } end
  local function answer(gear, bis) return { status = "ok", text = "", gear = gear, bis = bis, at = now } end
  return function()
    local data = U.Try(R(), "Parse", "SPC1;barrow;The Barrow Deeps\nR;1;Marrow\nP;Marrow;WARRIOR;T;1\nP;Tessa;PRIEST;H;1\nP;Vexa;MAGE;D;1\n"
      .. "SPN1;The Barrow Deeps|S;1;T;WARRIOR;Protection;100;a|S;2;H;PRIEST;Holy;92;a|S;3;R;MAGE;Fire;81;a|S;3;M;WARRIOR;Fury;70;a"
      .. "|Q;Marrow;T;1|Q;Tessa;H;2|Q;Vexa;R;3")
    local members = { { name = "Marrow", class = "WARRIOR", group = 1, online = true }, { name = "Vexa", class = "MAGE", group = 1, online = true } }
    U.Try(ns.Main, "Pretend", { raid = "The Barrow Deeps", live = data and { data = data, members = members }, searched = searched, whisper = "Barrow Deeps tonight. Want an invite?",
      weights = { title = "The Barrow Deeps, Raid 1", at = now, open = { T = 1, H = 1, R = 1, M = 1 }, rows = {
        { role = "H", class = "PRIEST", spec = "Holy", score = 92 }, { role = "R", class = "MAGE", spec = "Fire", score = 81 },
        { role = "M", class = "WARRIOR", spec = "Fury", score = 70 } } },
      results = { Tindra = answer(104, "12/17"), Quillon = answer(101, "11/17"), Orlo = answer(93, "8/17") },
      found = { who("Tindra", "PRIEST", "H", "Holy"), who("Quillon", "MAGE", "D", "Fire"), who("Orlo", "WARRIOR", "D", "Fury") },
      whispers = { ["Old Fennick"] = { class = "ROGUE", level = 60, message = "Room for a rogue?", at = now } },
      rows = { { name = "Tindra", class = "PRIEST", roles = "H", where = "raid" }, { name = "Orlo", class = "WARRIOR", roles = "D", where = "applicant" } } })
  end
end
local function main(what) return function() return U.Try(ns.Main, "Part", what) end end
-- what the ring goes round: the things, their window, and true when they cannot hold the ring themselves (words, or inside a list)
local function hub(what) return function() return U.Try(V.hub, "Part", what) end end

-- ---------------------------------------------------------------- places, and the way to them

local function mainShown() return U.Try(ns.Main, "Shown") end
local function popup() return v and V.Part(V.Mine(v.id), "results") end
local function turtle() return not ns.minimapOurs or ns.minimapOurs() end
-- the minimap button; collected by another addon or hidden: nothing to ring
local function theTurtle()
  if turtle() then return U.Try(ns.Main, "Part") end
  return {}, ns.minimap
end

local PLACES = {
  main = { there = mainShown, words = "Click the turtle (minimap or button bar), or type /sp.", always = true,  -- a way also without a ring
    ring = theTurtle, go = function() page() end },
}
for key, label in pairs({ tonight = "Overview", loot = "Loot", bosses = "Bosses", recruit = "Recruit", options = "Options" }) do
  PLACES[key] = { via = "main", words = "Click **" .. label .. "** in the list of pages.", ring = hub("nav:" .. key), go = on(key),
    there = function() return mainShown() and U.Try(V.hub, "Page") == key end }
end
local PARTPAGES = { general = "General", votes = "Votes", job = "Your assignments", loottonight = "Loot tonight" }
PLACES.options.there = function() return mainShown() and PARTPAGES[U.Try(V.hub, "Page")] ~= nil end
for _, key in ipairs({ "votes", "loottonight" }) do
  PLACES[key] = { via = "options", words = "Click **" .. PARTPAGES[key] .. "** in the row at the top of Options.", ring = hub("nav:" .. key), go = on(key),
    there = function() return mainShown() and U.Try(V.hub, "Page") == key end }
end
local function onBar(key, button, label, there, go)
  PLACES[key] = { via = "main", words = "Click **" .. label .. "** on the bar of windows.", ring = hub("bar:" .. button), there = there, go = go }
end
onBar("me", "me", "Your assignments", function() return U.Try(R(), "Part", "own") end, function() U.Try(R(), "PretendShown") end)
onBar("standings", "standings", "Standings", function() return V.StandingsShown() end, function() V.ToggleStandings() end)
onBar("raidbar", "raidbar", "Boss bar", function() return U.Try(R(), "Part", "bar") end, function() U.Try(R(), "ToggleBar") end)
onBar("lootwindow", "loot", U.RAIDWIN, function() return M.Shown() and true or false end, function() M.Show() end)
-- a vote that is closed cannot be called back by the bar: then the callout offers to show it again
onBar("pop", "votes", "Votes", function() return not v or v.closed or popup() end, function() V.Reopen() end)
onBar("strip", "won", "Your loot", function() return U.Try(V.hand, "Part", "strip") end, function() U.Try(V.hand, "Won") end)
PLACES.tankorder = { via = "bosses", words = "Click **Tank order**.", there = function() return U.Try(R(), "Part", "ordershown") end,
  ring = function()
    local b, win = U.Try(ns.Main, "Part", "tanksrow")
    if b then return { b[#b] }, win end
  end, go = function() U.Try(R(), "PretendOrder") end }
-- the loot window's tabs
for key, t in pairs({ lootnow = { "now", "Now" }, done = { "done", "Done" }, night = { "night", "Night" } }) do
  PLACES[key] = { via = "lootwindow", words = "Click **" .. t[2] .. "** in " .. U.RAIDWIN .. ".", there = function() return M.Shown() == t[1] end,
    ring = function() return M.Part("tab:" .. t[1]) end, go = function() M.View(t[1]) end }
end

-- the first place on the way to this one that you are not at, and whose button is on screen (without a button there is no way)
local function missing(key)
  local p = key and PLACES[key]
  if not p or p.there() then return nil end
  if p.via and not PLACES[p.via].there() then return missing(p.via) end
  local things = p.ring()
  return (p.always or things and #things > 0) and p or nil
end

-- ---------------------------------------------------------------- the chapters

-- each step: at, where it happens (PLACES: the callout shows the way there); words; small; show(again) makes what happens to you, it opens
-- nothing that a button opens; point() what the ring marks; done() says you did what was asked; skip() does it for you; arrive() once you
-- are there; near: the window the words are about; leave() clears up; lines() what guild chat would say
local CHAPTERS = {
  { key = "window", name = "The window", course = "basics", v = 10, steps = {
    { words = function()
        return turtle() and "This button opens Slow Patrol Raid Tools. Click it now, or type /sp."
          or "Slow Patrol's button is the turtle: on the minimap, or in your button bar if an addon collects them. Click it now, or type /sp."
      end,
      show = function() U.Try(ns.Main, "Hide") end,
      point = theTurtle,
      done = function() return U.Try(ns.Main, "Shown") end,
      skip = function() page("tonight") end },
    { new = 2, words = function()
        return "These buttons open the small windows. The second line says what each one is doing; a grey button has nothing to show right now. Lost a window? The list **Windows** on the Boss bar, or a right click on the minimap button, has every window and opens it in its own place."
          .. (turtle() and " The minimap button can be dragged along the minimap." or "")
      end,
      at = "main", show = examples, point = hub("bar") },
    { new = 9, words = "Drag the corner to make a window larger.", at = "main", point = hub("grip") },
    { new = 10, words = "The pages. Overview is the evening so far, Loot the votes and what you won, Tutorial this tour, Options your settings, its parts in a row at the top. Click **Loot** now.",
      small = "The line at the bottom of a page says why a button is grey. When a newer version is out, a window says so once a day; /sp update shows it again.", at = "main", point = hub("pages"),
      done = function() return U.Try(V.hub, "Page") == "loot" end, skip = on("loot") },
  } },
  { key = "job", name = "Your assignments", course = "basics", v = 5, steps = {
    { new = 4, words = "Click **Your assignments**: a small window shows your group and what you do on the boss the raid leader posted. Click it again and the window is hidden.",
      small = "On a raid night the window comes by itself when a boss is posted, lights up and makes a sound when it changes, and lights up at a ready check. Closed with its cross, it comes back then. With the Boss bar open, your assignment is in the bar and follows the boss it is on. Under your jobs: what you give on that boss, your blessings and your auras.",
      at = "main", show = examples, point = hub("bar:me"),
      done = function() return U.Try(R(), "Part", "own") and true end, skip = function() U.Try(R(), "PretendShown") end },
    { new = 5, words = "Overview has the same words, and the evening so far: bosses, loot and the EP you earned. Nothing here needs a click.",
      small = "After the raid the last night stays here. Import the next raid's groups and that one shows, with the last raid on a line below.",
      at = "tonight", point = hub("facts") },
    { new = 5, words = "The raid leader asks the tanks for the order. Click a place, choose who takes it, then **Send my order**. **Fine as it is** agrees.",
      small = "Only tanks get this window. /sp tanks opens it again.",
      show = function() U.Try(ns.Main, "Hide") U.Try(R(), "PretendAsk") end,
      point = function() return U.Try(R(), "Part", "order") end,
      done = function() return U.Try(R(), "PretendAnswered") end,
      skip = function() end,
      leave = function() U.Try(R(), "PretendClose") end },
  } },
  { key = "voting", name = "Voting", course = "basics", v = 4, steps = {
    { new = 3, words = "All votes are in one window: every item up is a card. Say how much you want it: BiS, Major, Minor, Off spec or Pass. Under each is what it costs in GP.",
      small = "You can change your answer until the time is up. Closed without an answer, the window comes back once with 20 seconds left. A token for other classes shows too, already passed.",
      at = "pop", show = theirs, point = function() return V.Part(v, "tiers") end,
      done = function() return v and v.mine ~= nil end,
      skip = function() if v then V.Answer(v, "pass") end end },
    { new = 3, words = "When a vote is over the winner is on the card. The highest priority (PR) in the best tier wins; equal priority goes to a roll.",
      small = "A closed card goes by itself; Keep holds it. The cross hides all votes, /sp vote brings them back.",
      at = "pop", show = function(again)
        if not v then theirs() end
        if again then return V.ShowVote(v) end
        result()
      end, point = function() return V.Part(v, "results") end },
    { words = "You won something. This strip says who has it. Stand next to them and press **Trade**: the item is put in the trade for you.",
      small = "Pretend: no trade is opened here.", at = "strip",
      show = function()
        V.CloseVotes()
        U.Try(V.hand, "PretendWon", "Thornbark", ITEM)
      end, point = function() return U.Try(V.hand, "Part", "trade") end,
      leave = function() U.Try(V.hand, "Hide") end },
    { words = "Closed a vote by accident? Click **Votes**: every running vote comes back. **Your loot** does the same for the strip.",
      at = "main", show = examples, point = hub("bar:votes"),
      done = function() return popup() and true end, skip = function() V.Reopen() end,
      leave = function()
        V.CloseVotes()
        U.Try(V.hand, "Hide")
      end },
    { new = 4, words = "The white edge and the words **your list** show what you chose on the website. Nothing is pressed for you: click your answer.",
      small = "To get your list in: on the website, Your page, Copy for the addon. Then type /sp, open **Import** and paste. In a raid with an officer it comes by itself. To see it: page Loot, **Show my list**.",
      at = "pop", show = function(again)
        V.CloseVotes()
        theirs(again, ".list")
      end, point = function() return V.Part(v, "tiers") end,
      leave = function() V.CloseVotes() end },
  } },
  { key = "points", name = "Your points", course = "basics", steps = {
    { words = "Everybody's points. EP you earn by raiding, GP you pay for loot, PR is EP divided by GP.",
      small = "The line at the bottom says how fresh the numbers are.",
      at = "standings", point = function() return V.Part(nil, "me") end,
      leave = function() if V.StandingsShown() then V.ToggleStandings() end end },
    { words = "Two settings worth knowing: a sound when a vote starts, and passing by itself on items only other classes can use.",
      small = "Try them: what you change in the tour is back afterwards.", at = "votes", point = hub("votes") },
  } },
  { key = "lead", name = "Leading a raid", course = "lead", v = 8, steps = {
    { words = "Before the raid: on the website open Groups and press Copy for the addon. Then press **Import** in the menu and Ctrl+V: that fills Bosses with tonight's groups and assignments.",
      small = "When the website marks raid leaders, only they have Bosses, Recruit and the Boss bar. An alt counts when the website knows it.",
      at = "main", point = hub("paste") },
    { new = 5, words = "**Bosses** has the boss list. Pick the boss; **Post** tells everybody their assignment, and the buffs the first time. **Set up groups** moves people to their groups. Both need raid leader or assistant.",
      small = "In the tour these buttons only say what they would do.", at = "bosses", point = main("bossbuttons") },
    { new = 6, words = "Is somebody in the wrong group? **Groups** turns amber. A ready check or a pull timer then warns you above the middle of your screen: one click stops the pull and moves everybody.",
      small = "Only you see that warning. **Pull 10s** on the bar starts a pull timer. While any timer runs it is **Cancel**.",
      at = "raidbar", show = examples, point = function() return U.Try(R(), "Part", "bar") end },
    { new = 4, words = "The Boss bar is one panel: the boss, the buttons, the tanks, your own assignment and the notes. Drag the small squares in its lower right corner to set its size; the notes scroll.",
      at = "raidbar", show = examples, point = function() return U.Try(R(), "Part", "bar") end },
    { new = 7, words = "At the bottom of the bar are the notes of this boss for you to call out, your own role first. **Windows** has **Notes**: In the bar, Own window, Off.",
      small = "The cross of the own window puts them back in the bar. Your assignments shows the notes for your own role.",
      at = "raidbar", show = examples, point = function() return U.Try(R(), "Part", "bar") end },
    { new = 7, words = "**Ready check** asks everybody if they are ready, as the game's own does. Groups not set up? The warning comes first.",
      at = "raidbar", show = examples, point = function() return U.Try(R(), "Part", "ready") end },
    { new = 7, words = "A tank wants another order? The line under the tanks says who. **Review** opens the Tank order window: take their order or keep yours.",
      small = "With no request the button says All and opens the same window.",
      at = "raidbar", show = examples, point = function() return U.Try(R(), "Part", "review") end },
    { new = 7, words = "The tanks of this boss, in order. Click a place to choose who takes it; with two tanks the click swaps them.",
      at = "bosses", point = main("tanksrow"),
      done = function() return U.Try(R(), "PretendPlaced") end, skip = function() U.Try(R(), "PretendSwap") end },
    { new = 4, words = "**All bosses** sets the order for the whole evening. A boss with fewer tanks keeps it without the others. **Ask all bosses** sends it to the tanks; **Website's order** takes it back.",
      at = "tankorder", point = function() return U.Try(R(), "Part", "allbosses") end,
      leave = function() U.Try(R(), "PretendClose") end },
    { new = 8, words = "**Recruit** finds pugs. Pick the zone in the list at the right, then press **1 Search**: single players who listed themselves show up, best for who is missing first.",
      small = "Paste the groups once before the raid; Recruit sees who is missing. Pretend: no search goes out.",
      at = "recruit", show = recruits(false), point = main("search"), done = function() return U.Try(ns.Main, "Searched") end },
    { new = 8, words = "**2 Copy names**, paste them in the website's Pug helper, then **3 Paste answer**, Ctrl+V and Import, with what it gives back: their gear and fit show in the list.",
      small = "Every zone keeps its pasted text and its own search results. When the text holds two raids, the list above the zone picks Raid 1 or Raid 2.",
      at = "recruit", show = recruits(true), point = main("names") },
    { new = 2, words = "**Invite** or **Whisper** per row; Whisper sends the text under the list. The tabs **Whispers** and **Raid** show who wrote you and who is with you.",
      at = "recruit", show = recruits(true), point = main("row") },
  } },
  { key = "start", name = "Start of the night", course = "loot", v = 4, steps = {
    { words = "A raid night starts by itself: this is its pop-up and the tab Night. Press OK, or Undo to take everything back.",
      show = function()
        night()
        if not N.Shown() then N.Toggle() end
      end,
      point = function() return N.Part("start", "OK") end,
      done = function() return not N.Asking("start") end,
      skip = function() N.Hide() end },
    { words = "Somebody joins who is not in the groups and not in the guild. This is the real question: pick a spec or Not now, nothing is written.",
      show = function()
        N.Hide()
        U.Try(V.pug, "Pretend", PUG, "HUNTER", function(pick)
          note = pick and "In a raid, " .. PUG .. " would go to the website as " .. V.pug.Label(pick[1]) .. " (" .. pick[2] .. ")."
            or "In a raid, " .. PUG .. " would not be asked about again tonight."
        end)
      end,
      point = function() return U.Try(V.pug, "Part") end,
      done = function() return note ~= nil end,
      leave = function() U.Try(V.pug, "Unpretend") end },
    { new = 3, words = "Three choices are here: who collects the rest, who disenchants, and how long a vote runs. The first two start empty at every new raid night; the vote time is a number you type, per item of Put up all; empty it for the website's.",
      at = "lootnow", show = function() N.Hide() M.View("now") end, point = function() return M.Part("choices") end },
    { new = 4, words = "**Wish lists** says when your lists were read and for whom there is none here.",
      small = "Click the number for the names. The helper or the website's text brings the lists; officers pass them to each other.",
      at = "night", show = function()
        night()
        N.Hide()
      end, point = function() return N.Part("wish") end },
  } },
  { key = "item", name = "An item drops", course = "loot", v = 6, steps = {
    { new = 3, words = "Everything you pick up lands in this one window. Put up starts the vote for it. Alt-click an item in your bags to add one.",
      small = "Raid chat hears about the vote only when somebody here has no addon, and always who won.",
      at = "lootnow", show = function(again)
        started()
        if not again then v = nil end
        V.CloseVotes()
        dropped()
      end,
      point = function() return M.Part("line", ITEM) end,
      done = function() return adopt() end,
      skip = putUp },
    { new = 5, words = "Your own answer goes in the **Votes** window, like everybody's: a card per vote, with your GP under each answer.",
      small = "Until the vote closes even you see only the count. A wrong item? Take off in Raid control ends its vote.",
      at = "pop", show = function()
        started()
        putUp()
        M.Hide()
        U.Try(ns.Main, "Hide")
        if v then V.ShowVote(V.Mine(v.id)) end
      end,
      point = function() return V.Part(v and V.Mine(v.id), "tiers") end,
      leave = function() if v and not v.open then M.Show() onVote() end end,  -- the award is next, in Raid control
      done = function() return v and not v.open end,
      skip = function()
        if not v then return end
        answers(v, true)
        v.ends = GetTime() + 5
        M.Countdown()
        M.Close(v)
      end },
    { new = 6, words = "**List** is what each raider chose on the website for this item. \226\137\160 marks an answer above their list. You decide.",
      small = "A raider's own addon can send a newer choice with the answer; the foot line says how many did.",
      at = "lootnow", show = onVote, point = function() return M.Part("wishcol") end },
    { new = 2, words = "The vote closed: the lines that want it, best first. Award on a line gives it; the lit one is the proposal.",
      small = "Award writes the GP. A wrong award is put right at the end of this chapter, with Undo.",
      at = "lootnow", show = onVote,
      point = function() return M.Part("award") end,
      done = function() return v and v.awarded ~= nil end,
      skip = function()
        if not v then return end
        for _, n in ipairs(v.need or {}) do M.Roll(n.name, ROLLS[n.name] or 50, 1, n.range) end  -- rolls still on their way
        M.Win(v)
      end },
    { new = 2, words = "The same line now says who won it and whether they are near. Trade puts it in the trade for you.",
      small = "A real trade with the winner fills itself.",
      at = "lootnow", point = function()
        local things, frame, inside = M.Part("trade", ITEM)
        if things then return things, frame, inside end
        return M.Part("line", ITEM)
      end },
    { new = 2, words = "A finished item leaves the list and is here.",
      at = "lootwindow", show = function()
        U.Try(ns.Main, "Hide")
        M.View("now")
        U.Try(V.hand, "PretendHanded", ITEM)
      end, point = function() return M.Part("tab:done") end },
    { new = 2, words = "A wrong award is put right here: Change, Undo.",
      at = "done", point = function() return M.Part("change", ITEM) end,
      done = function() return v and v.awarded and L.Undone(V.Entries())[v.awarded.id] ~= nil end,
      skip = function() if v and v.awarded then M.Change(v.awarded.id, "undo", "mistake") end end },
  } },
  { key = "recipes", name = "Recipes", course = "loot", v = 2, steps = {
    { words = "A recipe is up: **Need** or **Pass** on its card. The others answer too.",
      at = "pop", show = function(again)
        M.Hide()
        if again and v then return V.Reopen() end
        M.Put("item:" .. PLAN, nil, PLAN_NAME)
        M.Hide()  -- putting up opens the loot window: here only the pop-up is what happens to you
        v = M.votes[#M.votes]
        if v then V.ShowVote(V.Mine(v.id)) end
        if v and v.recipe then replies(v) end
      end,
      point = function() return V.Part(v and V.Mine(v.id), "tiers") end,
      done = function()
        local mine = v and v.answers[V.Me()]
        return mine and mine.tier and true or false
      end },
    { words = "The loot master's recipe list: who cannot learn it is left out, and a player who was not checked says so on their row.",
      show = function()
        if v then
          replies(v, true)
          M.Close(v)
        end
        onVote()
      end,
      at = "lootnow", point = function() return M.Part("list") end,
      leave = function() M.Hide() end },
    { new = 2, words = "Nobody can wear a shard, so it is **Roll or Pass**. Press **Roll**: the highest roll wins, for 0 GP.",
      small = "Raid control ticks **Roll or Pass** for such items. Tick or untick it for any item not put up yet: the other officers get your tick too.",
      at = "pop", show = function(again)
        M.Hide()
        if again and v then return V.Reopen() end
        V.CloseVotes()
        V.MarkRoll(SHARD, true)  -- in the tour's own record: the game knows nothing of this item
        M.Put("item:" .. SHARD, nil, SHARD_NAME)
        M.Hide()
        v = M.votes[#M.votes]
        if v then V.ShowVote(V.Mine(v.id)) end
      end,
      point = function()
        local card = v and V.Mine(v.id)
        return V.Part(card, card and card.winner and "results" or "tiers")
      end,
      done = function()
        local mine = v and v.answers[V.Me()]
        if not (mine and mine.tier) then return false end
        rolled(v)
        return true
      end,
      skip = function()
        if not v then return end
        M.Answered(v.id, V.Me(), "roll", V.Me())
        rolled(v, true)
      end },
  } },
  { key = "bosses", name = "Bosses and the end", course = "loot", v = 2, steps = {
    { new = 2, words = function()
        return "A boss dies: " .. V.Settings().ep.boss .. " EP for everybody in the guild, nothing for " .. PUG .. ". Guild chat gets the line below; here nothing is sent."
      end,
      small = "The addon notices a kill by itself. **Add missed boss** is for a kill it missed.",
      at = "night", show = function()
        night()
        N.Hide()
      end,
      arrive = function() N.Down(nil, "Pretend boss") end,
      point = function() return N.Part("boss") end,
      lines = function()
        local clock, ep = N.Clock(V.Now()), V.Settings().ep.boss
        return "Guild chat would say:\n" .. chat(N.CHAT.alone:format("Pretend boss", clock, ep),
          "with two raids: " .. N.CHAT.first:format("Raid 1", "Pretend boss", clock, ep))
      end },
    { words = "The planned end of the night. **Ended** closes it, **Not yet** keeps it open: ticks have stopped, bosses still count.",
      show = function()
        night()
        N.Hide()
        N.AskEnd()
      end,
      point = function() return N.Part("end", "Ended") end,
      done = function() return not N.Asking("end") end,
      skip = function() N.Close() end,
      leave = function()
        N.Close()
        N.Hide()
      end },
    { words = "After Ended, a 10-player raid with bosses left unseen asks this. Answer either way: nothing is written.",
      show = function()
        N.Hide()  -- a question closed a moment ago would otherwise stay away for a minute
        N.PretendCleared(function(why)
          note = why == "cleared" and "In a raid, your raid would also get the EP ticks the other raid still makes."
            or "In a raid, your raid's EP ticks would stop here."
        end)
      end,
      point = function() return N.Part("cleared") end,
      done = function() return note ~= nil end,
      leave = function() N.Hide() end },
    { words = "When both 10-player raids are done, guild chat gets the overview below.", near = function() return select(2, N.Part("boss")) end,
      show = function()
        night()
        if not N.Shown() then N.Toggle() end
      end,
      lines = function()
        local ep = V.Settings().ep.boss
        return "Guild chat would say:\n" .. chat(N.CHAT.earned:format("Raid 1", 2 * ep, "Pretend boss and Second boss"),
          N.CHAT.earned:format("Raid 2", ep, "Third boss"))
      end },
    { new = 2, words = "After the raid: **Copy for the website**, Ctrl+C, and paste on the website's Ledger. That is how tonight's points and awards get onto the site.",
      small = "Grey here: a pretend evening has nothing to copy.",
      at = "lootwindow", show = started, point = function() return M.Part("copy") end },
  } },
}
local BY = {}
for _, c in ipairs(CHAPTERS) do BY[c.key] = c end

-- ---------------------------------------------------------------- who may see what, and what is kept

local function learn()
  SlowPatrolDB.learn = type(SlowPatrolDB.learn) == "table" and SlowPatrolDB.learn or {}
  return SlowPatrolDB.learn
end

local function finished(key)
  local l = SlowPatrolDB.learn
  return l and l.done and l.done[key] or false
end

-- the number a chapter was finished at; true, saved before there were numbers, is 1
local function finishedAt(key)
  local x = finished(key)
  return x == true and 1 or tonumber(x) or nil
end

-- read from the real state: inside the pretend evening everybody who is an officer in truth, and only they, stands as one
local function roles()
  return U.Try(ns.Hub, "Roles") or { officer = V.Officer(V.Me()) and true or false, lead = V.Officer(V.Me()) and true or false }
end

local function may(course, role)
  return course == "basics" or course == "lead" and role.lead or course == "loot" and role.officer or false
end

-- a whole new chapter: every step new, and this player finished every other chapter of its course, of which there is one at least
local function added(c)
  for _, s in ipairs(c.steps) do
    if not s.new then return false end
  end
  local others = 0
  for _, o in ipairs(CHAPTERS) do
    if o.course == c.course and o ~= c then
      if not finished(o.key) then return false end
      others = others + 1
    end
  end
  return others > 0
end

-- what changed since this player learned it: a chapter each with only the new steps. skipped: also what was answered with Skip
function X.News(role, skipped)
  local l, out = SlowPatrolDB.learn or {}, {}
  for _, c in ipairs(CHAPTERS) do
    local v = c.v or 1
    local from = finishedAt(c.key) or added(c) and 0
    if from and v > 1 and may(c.course, role) then
      if not skipped then from = math.max(from, l.skipped and l.skipped[c.key] or 0) end
      local steps = {}
      for _, s in ipairs(c.steps) do
        if (s.new or 0) > from then steps[#steps + 1] = s end
      end
      if #steps > 0 then out[#out + 1] = { key = c.key, name = c.name, course = c.course, v = v, steps = steps, news = true } end
    end
  end
  return out
end

-- the chapters of this player: {key, name, course, steps, done, new}
function X.Chapters()
  local role, out, new = X.role or roles(), {}, {}
  for _, c in ipairs(X.News(role, true)) do new[c.key] = true end
  for _, c in ipairs(CHAPTERS) do
    if may(c.course, role) then
      out[#out + 1] = { key = c.key, name = c.name, course = c.course, steps = #c.steps, done = finished(c.key) and true or false, new = new[c.key] }
    end
  end
  return out
end

-- what: "basics" (an officer goes on with the loot master's after it), "loot", "all" (from the first not done on), "new" (what changed),
-- a chapter, or nil: /sp test
local function plan(what, role)
  if what == "new" then return X.News(role, true) end
  local out = {}
  local function add(course)
    for _, c in ipairs(CHAPTERS) do
      if (not course or c.course == course) and may(c.course, role) then out[#out + 1] = c end
    end
  end
  what = what or (role.officer and "loot" or "basics")
  if what == "all" then
    add()
    local first = 1
    for i = #out, 1, -1 do
      if not finished(out[i].key) then first = i end
    end
    for _ = 2, first do table.remove(out, 1) end
  elseif what == "basics" then
    add("basics")
    add("loot")
  elseif what == "loot" then
    add("loot")
  elseif BY[what] and may(BY[what].course, role) then
    out[1] = BY[what]
  end
  return out
end

-- ---------------------------------------------------------------- the ring and the callout

local rings = {}
local shownRing

local function scaleOf(w)
  if not w.GetEffectiveScale and w.GetParent then w = w:GetParent() end  -- words and textures: their frame's
  if not (w.GetEffectiveScale and UIParent.GetEffectiveScale) then return 1 end
  return w:GetEffectiveScale() / UIParent:GetEffectiveScale()
end

-- left, top, right, bottom on the screen, down is more
local function boxOf(w)
  local l, t, r, b = w:GetLeft(), w:GetTop(), w:GetRight(), w:GetBottom()
  if not (l and t and r and b) then return end
  local k, high = scaleOf(w), UIParent:GetHeight()
  return l * k, high - t * k, r * k, high - b * k
end

local function seen(w)
  if w.IsVisible then return w:IsVisible() end
  return w:IsShown()
end

-- the box of a thing, cut to what every list it lies in shows. -> left, top, right, bottom (empty when scrolled out of view), the list
-- that cuts it, the list it lies in
local function inView(w)
  local l, t, r, b = boxOf(w)
  local cut, list
  local p = l and w.GetParent and w:GetParent()
  while p do
    if p.GetObjectType and p:GetObjectType() == "ScrollFrame" then
      local a, c, d, e = boxOf(p)
      if a then
        list = list or p
        if l < a - .5 or t < c - .5 or r > d + .5 or b > e + .5 then cut = p end
        l, t, r, b = math.max(l, a), math.max(t, c), math.min(r, d), math.min(b, e)
      end
    end
    p = p.GetParent and p:GetParent()
  end
  return l, t, r, b, cut, list
end

-- the box round what shows of these things, with the scroll bar of a list that goes on beyond it; and that list
local function around(all)
  local l, t, r, b, cut, view
  local function add(a, c, d, e) l, t, r, b = math.min(l or a, a), math.min(t or c, c), math.max(r or d, d), math.max(b or e, e) end
  for _, w in ipairs(all) do
    local a, c, d, e, cuts, list = inView(w)
    if not a then return end
    cut, view = cut or cuts, view or list
    if not list or a < d and c < e then add(a, c, d, e) end
  end
  if not l and view then  -- all of it scrolled away: the list itself
    cut = view
    add(boxOf(view))
  end
  if cut and cut.bar and seen(cut.bar) then add(boxOf(cut.bar)) end
  return l, t, r, b, cut
end

local function unring()
  if shownRing then shownRing:Hide() end
  shownRing = nil
end

local function makeRing(host, dark)
  local r = CreateFrame("Frame", nil, host)
  if r.SetFrameLevel and host.GetFrameLevel then r:SetFrameLevel(host:GetFrameLevel() + 20) end
  local function edge(hex, out, wide)
    for _, side_ in ipairs({ { "TOPLEFT", "TOPRIGHT", "SetHeight" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "SetHeight" },
      { "TOPLEFT", "BOTTOMLEFT", "SetWidth" }, { "TOPRIGHT", "BOTTOMRIGHT", "SetWidth" } }) do
      local t = U.Solid(r, hex, "OVERLAY")
      for _, p in ipairs({ side_[1], side_[2] }) do
        t:SetPoint(p, r, p, p:find("LEFT") and -out or out, p:find("TOP") and out or -out)
      end
      t[side_[3]](t, wide)
    end
  end
  edge(T.head, 0, 2)
  if dark then edge(T.window, 2, 2) end  -- the game behind the minimap can be bright
  return r
end

local function overlaps(a, b, c, d, e, f, g, h) return a < g and e < c and b < h and f < d end

local function within(w, win)
  while w and w ~= win do w = w.GetParent and w:GetParent() end
  return w == win and win ~= nil
end

local function ringRound(things, win, inWindow)
  local l, t, rt, b, cut = around(things)
  local host = (inWindow or cut) and win or things[1]
  local r = rings[host]
  if not r then
    r = makeRing(host, things[1] == ns.minimap)
    rings[host] = r
  end
  if shownRing ~= r then unring() end
  if r.SetFrameStrata then r:SetFrameStrata(win and win.behind and "LOW" or "FULLSCREEN_DIALOG") end  -- down with a window that is
  local k = scaleOf(host)
  local x1, y1, x2, y2 = l - OUT * k, t - OUT * k, rt + OUT * k, b + OUT * k
  for _, other in ipairs(U.Buttons()) do  -- the ring's overhang stops at a button beside what is ringed
    if within(other, win) and seen(other) then
      local a, c, d, e = inView(other)
      if a and a < d and c < e and overlaps(x1, y1, x2, y2, a, c, d, e) and not overlaps(l, t, rt, b, a, c, d, e) then
        if a >= rt then x2 = math.min(x2, a) elseif d <= l then x1 = math.max(x1, d) elseif c >= b then y2 = math.min(y2, c) else y1 = math.max(y1, e) end
      end
    end
  end
  local anchor = cut or things[1]  -- not a line of a list that scrolls
  local a, c = boxOf(anchor)
  r:ClearAllPoints()
  r:SetPoint("TOPLEFT", anchor, "TOPLEFT", (x1 - a) / k, (c - y1) / k)
  r:SetSize((x2 - x1) / k, (y2 - y1) / k)
  r:Show()
  shownRing = r
  return x1, y1, x2, y2
end

-- no window of the addon that shows lies under that place
local function free(a, b, c, d)
  for _, w in ipairs(U.Windows()) do
    if w ~= bar and seen(w) then
      local l, t, r, under = boxOf(w)
      if l and overlaps(a, b, c, d, l, t, r, under) then return false end
    end
  end
  return true
end

local function clamp(x, most) return math.max(0, math.min(x, most)) end

-- left and top on the screen; tip: the edge the small point is on, towards what lies at tx, ty; on: what it hangs on, so that it goes
-- along with a window that is dragged
local function stand(x, y, tip, tx, ty, on_)
  local k = scaleOf(bar)
  spot = { x, y }
  bar:ClearAllPoints()
  local a, c
  if on_ then a, c = boxOf(on_) end
  if a then
    bar:SetPoint("TOPLEFT", on_, "TOPLEFT", (x - a) / k, (c - y) / k)
  else
    bar:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x / k, -y / k)
  end
  if not tip then return bar.tip:Hide() end
  local wide, high = bar:GetWidth(), bar:GetHeight()
  bar.tip:ClearAllPoints()
  if tip == "LEFT" or tip == "RIGHT" then
    bar.tip:SetPoint("CENTER", bar, "TOP" .. tip, 0, -math.max(12, math.min((ty - y) / k, high - 12)))
  else
    bar.tip:SetPoint("CENTER", bar, tip .. "LEFT", math.max(12, math.min((tx - x) / k, wide - 12)), 0)
  end
  bar.tip:Show()
end

local function middle()
  local k = scaleOf(bar)
  local wide, high = bar:GetWidth() * k, bar:GetHeight() * k
  local W, H = UIParent:GetWidth(), UIParent:GetHeight()
  side = nil
  stand(clamp((W - wide) / 2, W - wide), clamp(H / 2 - 80 - high / 2, H - high))
end

-- right next to a box, GAP away and never over it: right of it, left, under, above. First a side that covers no window of the addon, else
-- the first that is whole on the screen. A side once taken is kept while it still counts. false: none counts
local function by(l, t, r, b, on_, around_)
  local k = scaleOf(bar)
  local wide, high = bar:GetWidth() * k, bar:GetHeight() * k
  local W, H = UIParent:GetWidth(), UIParent:GetHeight()
  local y, x = clamp(t - 4, H - high), clamp((l + r) / 2 - wide / 2, W - wide)
  local places = { right = { r + GAP, y, "LEFT" }, left = { l - GAP - wide, y, "RIGHT" }, under = { x, b + GAP, "TOP" }, above = { x, t - GAP - high, "BOTTOM" } }
  -- what is ringed may sit inside a wide window: beside that window is free too
  local wl, _, wr
  if around_ then wl, _, wr = boxOf(around_) end
  if wl then places.wright, places.wleft = { wr + GAP, y, "LEFT" }, { wl - GAP - wide, y, "RIGHT" } end
  local function counts(name)
    local p = places[name]
    if not p then return false end
    return p[1] >= 0 and p[2] >= 0 and p[1] + wide <= W and p[2] + high <= H
  end
  local kept = side and side:sub(1, 1) == "w" and counts(side) and places[side]  -- beside the window only while that is free
  if kept and not free(kept[1], kept[2], kept[1] + wide, kept[2] + high) then side = nil end
  if not (side and counts(side)) then
    side = nil
    for _, clear_ in ipairs({ true, false }) do
      for _, name in ipairs({ "right", "left", "under", "above", clear_ and "wright" or nil, clear_ and "wleft" or nil }) do
        local p = places[name]
        if not side and counts(name) and (not clear_ or free(p[1], p[2], p[1] + wide, p[2] + high)) then side = name end
      end
    end
  end
  if not side then return false end
  local p = places[side]
  stand(p[1], p[2], p[3], (l + r) / 2, (t + b) / 2, on_)
  return true
end

local function step() return queue[qi] and queue[qi].steps[at] end

-- where it was, on the screen: it does not jump when what it stood by has gone
local function stay()
  local k = scaleOf(bar)
  side = nil
  stand(clamp(spot[1], UIParent:GetWidth() - bar:GetWidth() * k), clamp(spot[2], UIParent:GetHeight() - bar:GetHeight() * k))
end

-- where the callout stands: by what is ringed, else by the window the words are about, else where it was; in the middle only when the
-- step has nothing to point at (or there is no "was" yet)
local function place()
  if dragged then return end
  if bar.isLost then
    if spot then stay() end
    return
  end
  if target and by(target[1], target[2], target[3], target[4], ringed, holder) then return end
  local s = step()
  local near = not target and s.near and s.near()
  if near and seen(near) then
    local l, t, r, b = boxOf(near)
    if l and by(l, t, r, b, near) then return end
  end
  if spot and (s.point or s.near) then return stay() end
  middle()
end

-- these things and their window, all to be seen
local function there(things, win)
  local yes = things and #things > 0 and seen(win)
  for _, w in ipairs(yes and things or {}) do yes = yes and seen(w) end
  return yes
end

-- a done step whose place or target has gone
local function gone()
  local s = step()
  if missing(s.at) then return true end
  return s.point and not there(s.point()) or false
end

-- the ring round the way's button, or round what the step points at. false: it points at something that is not there
local function aim()
  local s = step()
  local way = not done and missing(s.at) or nil  -- a done step is never walked back to
  local ring = way and way.ring or s.point
  local things, win, inWindow
  if ring then things, win, inWindow = ring() end
  if not there(things, win) or not around(things) then
    unring()
    target = nil
    return way ~= nil or not s.point or done or win == ns.minimap
  end
  local new = { ringRound(things, win, inWindow) }
  ringed, holder = things[1], win
  if not target or math.abs(new[1] - target[1]) + math.abs(new[2] - target[2]) > 1 then side = nil end
  target = new
  return true
end

local function chapterEnd()
  if at < #queue[qi].steps then return nil end
  local after = queue[qi + 1]
  return after and "Last step of this chapter. Next goes on with " .. after.name .. "." or "That was the tour. You find it again on the page Tutorial."
end

local function bold(words) return (words:gsub("%*%*(.-)%*%*", "|cffffffff%1|r")) end

local function paintBar(lost)
  local s, chapter, way = step(), queue[qi], not done and missing(step().at) or nil
  bar.title:SetText(("%s \194\183 %s \194\183 %d of %d"):format(chapter.news and "New" or "Tutorial", chapter.name, at, #chapter.steps))
  local y = 11 + math.ceil(bar.title:GetStringHeight() or 0) + 9
  local function put(text, words)
    if not words then return text:Hide() end
    text:SetText(words)
    text:SetPoint("TOPLEFT", T.pad, -y)
    text:Show()
    y = y + math.ceil(text:GetStringHeight() or 0) + 8
  end
  put(bar.words, bold(way and way.words or type(s.words) == "function" and s.words() or s.words))
  local small, last = s.small, chapterEnd()
  if way then put(bar.small, "This step is there.") else put(bar.small, last and (small and small .. " " .. last or last) or small) end
  put(bar.lines, not way and s.lines and s.lines() or nil)
  put(bar.click, clicked)
  put(bar.done, not way and done and "Done." .. (note and " " .. note or "") or nil)
  put(bar.lost, lost and "This window was closed." or nil)
  if lost then
    bar.show:SetPoint("TOPLEFT", T.pad, -y)
    bar.show:Show()
    y = y + T.high + 8
  else
    bar.show:Hide()
  end
  bar.isLost = lost
  bar.next:SetText(way and "Take me there" or "Next")
  bar:SetSize(WIDE, y + T.high + 18)
  bar:Show()
end

local function redraw()
  local lost = not aim()
  paintBar(lost)
  place()
end

-- what you did shows at once: the step's place, its task, a setting
function X.Look()
  if not (V.testing and bar and queue[qi]) or busy_ then return end
  busy_ = true
  local s = step()
  if not missing(s.at) then
    been = true
    if s.arrive and not arrived then
      arrived = true
      U.Try(s, "arrive")
    end
  end
  -- been there once: what you did counts, also when that very click closed the place
  if been and s.done and not done and s.done() then
    done, touched = true, GetTime()
  end
  local now = words_of(snapshot())
  if sig and now ~= sig then
    clicked = "Your click: changed for the tour only. It is back when the tour ends." ..
      (SlowPatrolDB.font ~= (SlowPatrolDB.tourCopy and SlowPatrolDB.tourCopy.data.font) and " A font stays on screen until /reload." or "")
  end
  sig = now
  redraw()
  busy_ = false
  if not missing(s.at) and (not s.point or there(s.point())) then had = true end
  if done and had and not leaving and gone() then  -- on by itself; three seconds where there is a result to read
    leaving = true
    local q, n = qi, at
    later((note or clicked) and 3 or 0, function()
      if qi ~= q or at ~= n then return end
      leaving = false
      if gone() then pass() end
    end)
  end
end

-- a button that would have done something real says what, under the words (LootVote.lua: V.Tour)
function X.Clicked(would)
  local words = "Your click: " .. would .. ". Not in the tour."
  if not (bar and bar:IsShown()) then return say(words) end
  clicked, touched = words, GetTime()
  redraw()
end

local function enter(i)
  at, done, note, side, dragged, arrived, clicked, target = i, false, nil, nil, false, false, nil, nil
  been, had, leaving = false, false, false
  unring()
  busy_ = true  -- the step's own windows are not a way being walked
  if step().show then U.Try(step(), "show") end
  busy_, sig, bar.isLost = false, nil, false
  X.Look()
end

local function watch()
  later(1, watch)  -- first: a step that throws must not stop the looking
  busy_ = false  -- a step that threw
  X.Look()
  if GetTime() - touched >= IDLE then return X.Stop(false, "after 15 minutes without a click") end
end

-- ---------------------------------------------------------------- on and off

-- everything the pretend evening put on the screen
local function clear(stays)
  run = run + 1
  unring()
  U.Try(ns.Main, "Unpretend")
  U.Try(V.pug, "Unpretend")
  U.Try(R(), "Unpretend")
  if V.StandingsShown() then V.ToggleStandings() end
  V.CloseVotes()
  N.Hide()
  M.Hide()
  U.Try(V.hand, "Hide")
  if not stays then U.Try(ns.Main, "Hide") end
end

-- everything that shows your settings, after they are back
local function repaint()
  U.Try(R(), "Paint")
  U.Try(ns.Main, "Restored")
  U.Try(V.pick, "Changed")
end

-- typed: said so when there is none; why: what ended it; other: something real did, so it says where to go on.
-- What stood open before comes back only when the player ended it with End, /sp tutorial off or the last Next: never over a pull or a real vote
function X.Stop(typed, why, other)
  if not V.testing then
    if typed then say("no tour is running.") end
    return
  end
  clear()
  V.testing, V.fake, X.role = nil, nil, nil
  if bar then bar:Hide() end
  spot = nil
  use(real)
  local c = SlowPatrolDB.tourCopy
  if c and U.Try(R(), "Part", "bar") and not c.bar then U.Try(R(), "ToggleBar") end
  if c and c.bar and not U.Try(R(), "Part", "bar") then U.Try(R(), "ToggleBar") end
  X.Restore()
  if wasOpen then M.Show() end
  local back = not why
  if boardWas and back then V.ToggleStandings() end
  V.PaintStandings()
  U.Try(V, "PaintMine")  -- your own list again, or no window without one
  if V.missed then V.Greet() end  -- the others asked something meanwhile
  V.missed = nil
  repaint()
  say("the tour ended" .. (why and (other and ", " or " ") .. why or "") .. ". " .. (other and MORE or "Your own record is as it was."))
  if mainWas and back then U.Try(ns.Main, "Show") else U.Try(V.hub, "Paint") end
end

-- the invented raid of ten on Bosses and the Boss bar: the tour's own people, one of them not there yet, two in each other's group
local function pretendRaid(me)
  local places = { { "Old Marrow", "T", 1 }, { "Thornbark", "H", 1, 2 }, { "Mirelle", "H", 1 }, { "Brisket", "M", 1 }, { "Dunmoor", "H", 1 },
    { me, "M", 2 }, { "Kettlebell", "T", 2 }, { "Vexa", "M", 2, 1 }, { "Pippa Quill", "R", 2 }, { PUG, "R", 2 } }
  local away = me == "Dunmoor" and "Mirelle" or "Dunmoor"
  local text, here = { "SPC1;barrow;The Barrow Deeps", "R;1;" .. me }, {}
  for i, p in ipairs(places) do
    local name, role, group, now = unpack(p)
    if i == 6 or name ~= me then
      local class = name == me and V.Class(me) or name == PUG and "HUNTER" or PEOPLE[name][1]
      text[#text + 1] = ("P;%s;%s;%s;%d"):format(name, class or "", role, group)
      if name ~= away then here[#here + 1] = { name = name, class = class, group = name == me and group or now or group } end
    end
  end
  local function add(line) text[#text + 1] = line end
  for i, boss in ipairs({ "Pretend boss", "Second boss", "Third boss", "Fourth boss", "Fifth boss" }) do
    add("B;" .. boss)
    for _, pair in ipairs(i < 3 and { { "Old Marrow", "Kettlebell" }, { "Kettlebell", "Old Marrow" } } or { { "Old Marrow", "Kettlebell" } }) do
      add("V;" .. pair[1])
      add("M;Stay behind the boss and out of the fire.")
      add("W;For tanks: Face the boss away. Swap at three stacks.")
      add("W;For healers: Big heal at half health.")
      add("J;Tanks;main " .. pair[1] .. ", off-tank " .. pair[2])
      add("J;Interrupts;" .. me .. ", then Vexa")
    end
    add("Y;the better geared tank first")
  end
  for _, line in ipairs({ "B;Buffs", "M;Mirelle: Fortitude on both groups", "M;Thornbark: Mark of the Wild" }) do add(line) end
  return { text = table.concat(text, "\n"), here = here }
end

-- a fresh pretend evening: every chapter starts with its own
local function evening(between)  -- between chapters the main window stays
  clear(between)
  local me, officer = V.Me(), X.role.officer
  local guild = { [me] = { rank = officer and 0 or 2, class = V.Class(me) } }
  local group = { [me] = { class = V.Class(me) }, [PUG] = { class = "HUNTER" } }
  local names, online, entries = { me, PUG }, { [me] = true, [PUG] = true }, { ["test:1"] = { id = "test:1", t = 1, kind = "import", who = me, ep = 500, gp = 50 } }
  local nr, now = 1, V.Now()
  for name, p in pairs(PEOPLE) do
    if name ~= me then
      nr = nr + 1
      guild[name], group[name], names[#names + 1], online[name] = { rank = 2, class = p[1] }, { class = p[1] }, name, true
      entries["test:" .. nr] = { id = "test:" .. nr, t = 1, kind = "import", who = name, ep = p[2], gp = p[3] - L.BASE }
    end
  end
  local boss = V.Me() == "Brisket" and "Mirelle" or "Brisket"
  if guild[boss] then guild[boss].rank = 0 end  -- the invented loot master of a raider's vote
  -- the basics show an evening that is under way; a raider's own record has no raid night to press
  if queue[qi].course == "basics" then
    for i, name in ipairs(names) do
      if name ~= PUG then
        entries["on:" .. i] = { id = "on:" .. i, t = now, kind = "ep", who = name, ep = 50, why = "on_time", night = date("%Y-%m-%d", now - 6 * 3600) }
      end
    end
  end
  table.sort(names)
  pretend = { entries = entries, fromSite = {}, settings = { secs = SECS },
    pick = { checked = {}, said = {}, rare = "collector", unc = "collector" }, wish = { v = now - 3600, lists = {} } }
  for name, letter in pairs(LISTS) do pretend.wish.lists[name] = { at = now - 7200, items = { [ITEM] = letter or nil } } end
  pretend.wish.lists[me] = { at = now - 7200, items = { [ITEM] = "m" } }  -- yours: the white edge at the vote
  fake = { guild = guild, group = group, loc = { [ITEM] = "INVTYPE_TRINKET", [PLAN] = "", [SHARD] = "" }, items = { [ITEM] = NAME, [PLAN] = PLAN_NAME, [SHARD] = SHARD_NAME },
    recipe = { [PLAN] = 3 },
    roster = function()
      return { names = table.concat(names, "|"), total = #names, inside = #names - 1, online = online, leader = me, zone = "Barrow Deeps" }
    end,
    dice = function(range)
      say("your roll, not a real one.")
      later(1, function() M.Roll(me, math.random(range), 1, range) end)
    end,
    say = function(text, channel) say((channel == "GUILD" and "guild" or "raid") .. " chat would say: " .. text) end,
    send = function(text, target_)  -- only a question for a roll gets an answer
      local range = tonumber(text:match("^T %S+ (%d+)$"))
      if range and ROLLS[target_] then later(1 + ROLLS[target_] % 4, function() M.Roll(target_, ROLLS[target_], 1, range) end) end
    end }
  V.testing, V.fake = true, fake
  use(pretend)
  V.PaintStandings()
  U.Try(V, "PaintMine")
  pretend.asked = date("%Y-%m-%d", now)  -- no "Start raid night?" of its own
  local function who(name) return V.Color(name) end
  U.Try(R(), "Pretend", { boss = "Pretend boss", group = 2, lines = { { label = "Tanks", text = who("Old Marrow") .. ", " .. who("Kettlebell") },
    { label = "Interrupts", text = "you, then " .. who("Vexa") } } }, pretendRaid(me))
  U.Try(R(), "Paint")  -- between chapters the page and the bar stay up
  U.Try(V.hub, "Paint")
  v = nil
  later(1, watch)
end

-- on to the next step, the next chapter or the end
function pass()
  U.Try(step(), "leave")
  if at < #queue[qi].steps then return enter(at + 1) end
  if not queue[qi].example then
    local l, v_ = learn(), queue[qi].v or 1
    l.done = l.done or {}
    l.done[queue[qi].key] = v_ > 1 and v_ or true
  end
  if not queue[qi + 1] then
    X.Stop()
    return finale()
  end
  qi = qi + 1
  evening(true)
  enter(1)
end

local function onNext()
  if not V.testing then return end
  local s = step()
  touched, clicked = GetTime(), nil
  local first = not done and missing(s.at)
  if first then  -- walk the rest of the way, then show the step; it is not passed
    busy_ = true
    for _ = 1, 4 do
      local way = missing(s.at)
      if not way then break end
      U.Try(way, "go")
    end
    busy_, sig = false, nil
    if missing(s.at) ~= first then return X.Look() end  -- a place that cannot be reached is passed, never a dead end
  end
  if s.done and not done then U.Try(s, "skip") end
  pass()
end

-- the turtle left of a title, so that a window that comes by itself says whose it is. -> where the title starts
local function logo(w)
  if not ns.textures then return T.pad end
  local turtle = w:CreateTexture(nil, "ARTWORK")
  turtle:SetTexture(U.LOGO)
  turtle:SetSize(20, 20)
  turtle:SetPoint("TOPLEFT", T.pad, -9)
  return T.pad + U.LOGO_ROOM
end

local function buildBar()
  bar = U.Window("SlowPatrolTestBar", {}, "bar", "FULLSCREEN_DIALOG", "CENTER", 0, 80)  -- its place is never saved: it follows the ring
  bar.raises = nil  -- a click on it must not put it over a list or a question opened after it
  bar:SetToplevel(false)
  bar:Hide()
  U.Escape(bar, "last")
  for _, p in ipairs({ { "TOPLEFT", "TOPRIGHT", "SetHeight" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "SetHeight" },
    { "TOPLEFT", "BOTTOMLEFT", "SetWidth" }, { "TOPRIGHT", "BOTTOMRIGHT", "SetWidth" } }) do
    local t = U.Solid(bar, T.head, "OVERLAY")
    t:SetPoint(p[1])
    t:SetPoint(p[2])
    t[p[3]](t, 1)
  end
  bar.tip = U.Solid(bar, T.head, "BORDER")  -- the small point towards the window
  bar.tip:SetSize(9, 9)
  if bar.tip.SetRotation then bar.tip:SetRotation(math.pi / 4) end
  bar.title = U.Text(bar, T.title, T.head, true, true)
  local x = logo(bar)
  bar.title:SetPoint("TOPLEFT", x, -11)
  bar.title:SetWidth(WIDE - x - T.pad)
  bar.words = U.Text(bar, T.body, T.text, true)
  bar.small = U.Text(bar, T.small, T.why, true)
  bar.lines = U.Text(bar, T.small, T.why, true)
  bar.click = U.Text(bar, T.small, T.why, true)
  bar.done = U.Text(bar, T.body, T.green, true)
  bar.lost = U.Text(bar, T.body, T.amber, true)
  for _, text in ipairs({ bar.words, bar.small, bar.lines, bar.click, bar.done, bar.lost }) do text:SetWidth(WIDE - 2 * T.pad) end
  bar.show = U.Button(bar, "Show it again", function()
    bar.isLost, side, dragged = false, nil, false
    busy_ = true
    if step().show then U.Try(step(), "show", true) end
    busy_ = false
    redraw()
  end)
  bar.dragged = function()
    dragged = true
    bar.tip:Hide()
  end
  -- a click anywhere, also in the windows a step shows, says you are still there
  U.On(bar, "OnEvent", function() touched, clicked = GetTime(), nil end)
  pcall(bar.RegisterEvent, bar, "GLOBAL_MOUSE_DOWN")
  bar.next = U.Button(bar, "Take me there", onNext)  -- made with the longer words, so it never changes its width
  U.Row({ bar.next, U.Button(bar, "Chapters", function() page("learn") end), U.Button(bar, "End", function() X.Stop() end) },
    "BOTTOMRIGHT", -T.pad, 10)
end

function X.Ring() return shownRing and shownRing:IsShown() and shownRing or nil end

-- why no tour starts now, or nil
function X.Why()
  if ns.practice then return "end the practice raid first" end
  if V.testing then return nil end
  if not (M and N) then return "This part did not load. /sp check says what your game lacks." end
  if M.Open() or V.Open() then return "not now: a vote is running." end
  if N.Running() then return "not now: a raid night is running." end
end

-- the copy of your saved things that X.Restore puts back; the practice raid takes it too
function X.Hold()
  if type(SlowPatrolDB.tourCopy) == "table" then return end
  SlowPatrolDB.tourCopy = { data = snapshot(), size = select(2, U.Scale()), bar = U.Try(R(), "Part", "bar") and true or false }
end

function X.Start(what)
  if V.testing and not what then return say("the tour is already running. /sp tutorial off ends it.") end
  local why = X.Why()
  if why then return say(why) end
  if not V.Me() then return end
  local role = X.role or roles()
  local chapters = type(what) == "table" and what or plan(what, role)
  if #chapters == 0 then return end
  if type(what) == "table" and not may(chapters[1].course, role) then return say("the Recruit page is for " .. (role.listed and "raid leaders" or "raid leaders and officers")) end
  local fresh = not V.testing
  if fresh then
    real, wasOpen = SlowPatrolDB.loot, M.Shown()
    mainWas, boardWas = U.Try(ns.Main, "Shown"), V.StandingsShown()
    say("a pretend evening on your screen only. Nothing is sent and nothing is kept. Next goes on, /sp tutorial off ends it.")
  end
  X.role, queue, qi = role, chapters, 1
  if fresh then
    X.Restore()  -- one that was left behind
    X.Hold()
  end
  if not bar then buildBar() end
  touched = GetTime()
  evening(not fresh)
  enter(1)
  U.Try(R(), "Paint")
  U.Try(V.hub, "Paint")
end

-- ---------------------------------------------------------------- the question after login

local ask, answered, waiting, entered, asked

-- "officer" or "basics", nil while the role is not known yet
local function rankKnown()
  if not V.InGuild() then return nil end
  local me, guild = V.Me(), V.Guild()
  if not (me and guild and guild[me] and guild[me].rank) then return nil end
  return V.Officer(me) and "officer" or "basics"
end

-- "officer" or "basics": which question this player has not had yet, or nil
function X.Due()
  local kind = rankKnown()
  if not kind then return nil end
  local l = SlowPatrolDB.learn
  if l and l.asked and l.asked[kind] then return nil end
  return kind
end

-- answered with Start or Skip; an officer's answer covers the basics too
local function answer(kind)
  local l = learn()
  l.asked, l.later = l.asked or {}, nil
  l.asked[kind], l.asked.basics = true, true
end

-- the page Tutorial: once more at the next login, or not again
function X.Offer(again)
  if again then
    local l = learn()
    l.asked, l.later, waiting = nil, nil, nil
  else
    answer(V.Officer(V.Me()) and "officer" or "basics")
  end
end

local function skip(kind)
  answer(kind)
  say("the tour is on the page Tutorial.")
end

-- per chapter and number: how often the question about it was closed unanswered ("closed") or answered with Show me ("shown")
local function count(chapters, what)
  local l = learn()
  l[what] = l[what] or {}
  for _, c in ipairs(chapters) do
    local key = c.key .. ":" .. c.v
    l[what][key] = (l[what][key] or 0) + 1
  end
end

-- the changes still to ask about: after Show me that was not finished once more, closed unanswered twice more
local function toAsk()
  local l, out = SlowPatrolDB.learn or {}, {}
  if not rankKnown() then return out end
  for _, c in ipairs(X.News(roles())) do
    local key = c.key .. ":" .. c.v
    if (l.shown and l.shown[key] or 0) < 2 and (l.closed and l.closed[key] or 0) < TRIES then out[#out + 1] = c end
  end
  return out
end

local function skipNews(chapters)
  local l = learn()
  l.skipped = l.skipped or {}
  for _, c in ipairs(chapters) do l.skipped[c.key] = c.v end
  say("what is new is on the page Tutorial.")
end

local function build()
  ask = U.Window("SlowPatrolLearnAsk", SlowPatrolDB, "learnAsk", "DIALOG", "CENTER")
  ask:Hide()
  U.Escape(ask, true)
  ask.title = U.Text(ask, T.title, T.head, false, true)
  ask.title:SetPoint("TOPLEFT", logo(ask), -11)
  U.Close(ask, function() ask:Hide() end)
  ask.body = U.Text(ask, T.body, T.text, true)
  ask.body:SetWidth(ASK - 2 * T.pad)
  ask.small = U.Text(ask, T.small, T.why, true)
  ask.small:SetWidth(ASK - 2 * T.pad)
  local function choose(what)
    return function()
      answered = true
      ask:Hide()
      if not what then return skip(ask.kind) end
      answer(ask.kind)
      X.Start(what)
    end
  end
  ask.one = { U.Button(ask, "Start the tour", choose("basics")), U.Button(ask, "Skip", choose()) }
  local function change(show)
    return function()
      answered = true
      ask:Hide()
      if ask.kind == "example" then return show and X.Start(ask.news) end  -- the example: nothing is kept
      if not show then return skipNews(ask.news) end
      count(ask.news, "shown")
      X.Start("new")
    end
  end
  ask.changed = { U.Button(ask, "Show me", change(true)), U.Button(ask, "Skip", change(false)) }
  ask.two = { U.Button(ask, "The basics", choose("basics")), U.Button(ask, "Loot master", choose("loot")), U.Button(ask, "Skip", choose()) }
  ask.closing = { U.Button(ask, "Close", function() ask:Hide() end) }
  -- closed with the cross or Escape: not now, asked again at a later login, then as Skip
  U.On(CreateFrame("Frame", nil, ask), "OnHide", function()
    if answered or ask:IsShown() or ask.kind == "example" then return end
    if ask.kind == "news" then return count(ask.news, "closed") end
    local l = learn()
    l.later = (l.later or 0) + 1
    if l.later >= TRIES then skip(ask.kind) end
  end)
end

-- the words and one row of buttons under them
local function lay(body, small, row)
  ask.body:SetText(body)
  ask.small:SetText(small)
  local y = 40
  ask.body:SetPoint("TOPLEFT", T.pad, -y)
  y = y + math.ceil(ask.body:GetStringHeight() or 0) + 8
  ask.small:SetPoint("TOPLEFT", T.pad, -y)
  y = y + (small ~= "" and math.ceil(ask.small:GetStringHeight() or 0) + 12 or 4)
  for _, set in ipairs({ ask.one, ask.two, ask.changed, ask.closing }) do
    for _, b in ipairs(set) do b:Hide() end
  end
  local x = -T.pad
  for i = #row, 1, -1 do
    local b = row[i]
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", x, -y)
    U.Able(b, nil, i == 1)
    b:Show()
    x = x - b.need - T.gap
  end
  ask:SetSize(ASK, y + T.high + 12)
  ask:Show()
end

-- after the last step: closing it is no answer to anything
function finale()
  if not ask then build() end
  ask.kind, ask.news, answered = "end", nil, true
  ask.title:SetText("All done")
  lay("You find the tour again on the page Tutorial.", "", ask.closing)
end

local function question(kind, chapters)
  if not ask then build() end
  ask.kind, ask.news, answered = kind, chapters, false
  ask.title:SetText("Slow Patrol Raid Tools")
  local officer, news = kind == "officer", chapters ~= nil
  local body, small
  if news then
    local names, n = {}, 0
    for i, c in ipairs(chapters) do names[i], n = c.name, n + #c.steps end
    body = (("What's new: %s changed since your tour. %d %s what is new."):format(table.concat(names, ", "), n, n == 1 and "step shows you" or "steps show you"))
    small = ("The people in it are invented. Nothing is sent and nothing is kept. You find it later on the page Tutorial.")
  else
    body = (officer and "Take a tour of this addon. The basics show every raider's buttons in 12 steps. The loot master's tour is a pretend evening in 16 steps: raid night, a vote, award, hand out, undo, a pug, the end."
      or "Take a tour of this addon: 12 short steps show you your assignments, voting, your loot and your points.")
    small = ("The people in it are invented. Nothing is sent and nothing is kept. You find " .. (officer and "both" or "it") .. " later on the page Tutorial.")
  end
  lay(body, small, news and ask.changed or officer and ask.two or ask.one)
end

local function busy()
  return InCombatLockdown() or type(IsInInstance) == "function" and IsInInstance() or IsInGroup() or V.testing or X.Why() ~= nil or N.Asking("start")
end

local function offer()
  if not waiting or busy() then return end
  local kind, news = X.Due(), nil
  if not kind then  -- never both at one login: the first question goes first
    news = toAsk()
    if #news == 0 then return end
    kind = "news"
  end
  waiting, asked = false, true
  question(kind, news)
end

-- /sp tutorial example: the question about changes as somebody who had the tour before Recruit gets it, for the test list. Nothing is kept
function X.Example()
  local c, steps = BY.lead, {}
  for _, s in ipairs(c.steps) do
    if s.new then steps[#steps + 1] = s end
  end
  question("example", { { key = c.key, name = c.name, course = c.course, v = c.v, steps = steps, news = true, example = true } })
end

-- from SlowPatrol.lua: a fight, a change of group or zone, the first loading screen, the guild list
function X.Event(event)
  if not (V and M and N) then return end
  if event == "PLAYER_REGEN_DISABLED" then
    if ask and ask:IsShown() then  -- not an answer: it comes back after the fight
      answered = true
      ask:Hide()
      waiting = ask.kind ~= "example" and ask.kind ~= "end" or waiting
    end
    return X.Stop(false, "a fight started", true)
  end
  if event == "PLAYER_ENTERING_WORLD" and not entered then
    entered = true
    local function try(times)
      waiting = not asked
      U.Try({ offer = offer }, "offer")
      if waiting and times > 1 and not rankKnown() then C_Timer.After(LATER, function() try(times - 1) end) end  -- no event has to follow
    end
    C_Timer.After(LATER, function() try(6) end)
    return
  end
  offer()
end

X.CHAPTERS = CHAPTERS
V.test = X
ns.LootTest = X
return X
