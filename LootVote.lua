-- Loot, the part everybody has: the record and its live sync, the vote pop-up, the standings, the website's text.
-- Running loot is LootMaster.lua; nothing here needs it. Only what every raider may see is kept or shown.
local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end
local L, U, Text = ns.Loot, ns.UI, ns.Text
local T = U.T
local V = {}  -- published as ns.LootVote at the end: a file that breaks half way is not there at all

local RECORD, VOTE = "SPLOOT", "SPVOTE"
V.RECORD, V.VOTE = RECORD, VOTE  -- the practice raid's partners speak them
V.HAND = "SPHAND"           -- who holds which won item, on the raid channel (LootHand.lua)
V.WISH = "SPWISH"           -- wish lists from addon to addon (WishSync.lua)
V.NIGHT = "SPNIGHT"         -- the raid night between officers (LootNight.lua), on the guild channel
local HELLO, ASK = 15, 500  -- seconds after login; entries in one question
local POP = 440
local main, db            -- what SlowPatrol.lua shares; SlowPatrolDB.loot
local queue, pumping = L.Queue(), false
local members             -- the guild roster, read once until the game says it changed
local partial             -- until when a list without yourself holds: after a /reload the game can give an unfinished one
local rankNames           -- rank number -> name, read with it
local boxes, theirs = {}, {}
local heard, ticking = false, false
local begged = {}         -- author -> {n, t}: up to where their entries were asked for, and when the last one came. One officer is enough
local entryAskers             -- who asked for which entries in the last seconds: name -> {{author, from, to}}
V.votes = {}              -- the votes this player sees, newest last; kept as db.seen
-- /sp test (LootTest.lua): V.testing while it runs, then nothing is sent; V.fake = the pretend people and items, while the pretend record is in use
local pops = {}           -- pop-ups by place: a vote keeps its place until it is closed
-- a closed pop-up goes by itself: this long after the close, and this long after the winner is known
local SHUT, AWARDED = 60, 20
local shut = setmetatable({}, { __mode = "k" })  -- vote -> {at, won, keep}: never saved
local closing = false
local board               -- the standings window

local function has(t, key) return type(t) == "table" and type(t[key]) == "function" end
function V.Now() return type(GetServerTime) == "function" and GetServerTime() or time() end
function V.Locked() return not V.fake and has(C_ChatInfo, "InChatMessagingLockdown") and C_ChatInfo.InChatMessagingLockdown() end

-- ---------------------------------------------------------------- who is who

function V.Me() return main.unitName("player") end

-- name -> {rank, class}; nil while the game gives no roster: then nobody is an officer and nobody is called a pug
function V.Guild()
  if V.fake then return V.fake.guild end
  if members and not (partial and GetTime() > partial) then return members end
  if type(GetNumGuildMembers) ~= "function" or type(GetGuildRosterInfo) ~= "function" then return nil end
  local n = GetNumGuildMembers()
  if not n or n == 0 then return nil end
  local out, short, ranks = {}, {}, {}
  for i = 1, n do
    local name, rankName, rank, _, _, _, _, _, _, _, class = GetGuildRosterInfo(i)  -- the notes are not read
    name, rankName = main.plain(name), main.plain(rankName)
    if type(rankName) == "string" and type(main.plain(rank)) == "number" then ranks[main.plain(rank)] = rankName end
    if name then
      local m = { rank = main.plain(rank), class = main.plain(class) }
      out[Text.Name(name)] = m
      short[Text.Name((name:gsub("%-[^%-]*$", "")))] = m  -- in case the roster names carry a realm
    end
  end
  for name, m in pairs(short) do out[name] = out[name] or m end
  members, rankNames, partial = out, ranks, not out[V.Me() or ""] and GetTime() + 5 or nil
  return out
end

-- rank number -> name, as the game gives them
function V.Ranks() return V.Guild() and rankNames or nil end

-- In a boss fight no answer and no announcement gets through: an open vote stands still, and has at least a few seconds left afterwards.
-- Every client does this for itself, from the same lock
V.LOCK = "Boss fight: chat is blocked. Votes are paused and go on after it."
V.TOUR = "Not during the tour: nothing is sent"
-- true while the tour runs, and then the callout says what the click would have done. False while what really comes in is handled
function V.Tour(would)
  if not (V.testing and V.fake) then return false end
  U.Try(V.test, "Clicked", would)
  return true
end
local AFTER = 15
function V.Hold(vote)
  local now = GetTime()
  local last = vote.looked or now
  if last > now or now - last > 5 then last = now end  -- kept from before a /reload
  vote.looked = now
  if V.Locked() then
    vote.ends, vote.till, vote.held = vote.ends + now - last, vote.till + now - last, true
  elseif vote.held then
    vote.held = nil
    if vote.ends < now + AFTER then vote.ends, vote.till = now + AFTER, V.Now() + AFTER end
  end
end

function V.InGuild() return V.fake and true or type(IsInGuild) == "function" and IsInGuild() and true or false end
function V.InRaid() return V.fake and true or IsInRaid() and true or false end

-- the name in `set` that a sender of a message stands for: "First Last", "First-Last", either with a realm behind it
function V.Resolve(sender, set)
  if not (sender and set) then return nil end
  local a = Text.Name(sender)
  if set[a] then return a end
  local b = Text.Name((sender:gsub("%-[^%-]*$", "")))
  if set[b] then return b end
end

function V.SiteSecs() return (db.settings or {}).secs or L.SECS end
function V.SiteAt() return db.settings and db.settings.v end  -- when the website's loot text was copied there

-- how long a vote runs: a number typed in Options or in Raid control; empty: the website's.
-- Kept while it is typed: a click on Put up does not take the cursor out of a field, and Enter is not needed
V.LEAST, V.MOST = 10, 300
function V.SecsField(parent, changed)
  local e = U.Field(parent)
  local function own() return tostring(SlowPatrolDB.voteSecs or V.SiteSecs()) end
  function e:Paint()
    if not self.typing then self:SetText(own()) end
  end
  local function leave(self)
    self.typing, self.bad = nil, nil
    self:Paint()
    changed()
  end
  e:SetMaxLetters(3)
  U.On(e, "OnEditFocusGained", function(self) self.typing = true end)
  U.On(e, "OnTextChanged", function(self, typed)
    if not typed then return end
    self.typing = true
    local words = self:GetText():match("^%s*(.-)%s*$")
    local n = words:match("^%d+$") and tonumber(words)
    local ok = words == "" or n and n >= V.LEAST and n <= V.MOST
    self.bad = not ok and ("! %d to %d seconds"):format(V.LEAST, V.MOST) or nil
    if ok then SlowPatrolDB.voteSecs = n or nil end
    changed()
  end)
  U.On(e, "OnEditFocusLost", leave)
  U.On(e, "OnEnterPressed", function(self) self:ClearFocus() end)
  U.On(e, "OnEscapePressed", function(self) self:ClearFocus() end)
  return e
end

-- the list of raid leaders names its guild: it counts for a character whose guild the game calls that
local function ourList(s)
  s = s or db.settings
  local want = s and s.leadGuild
  if not (want and V.InGuild() and type(GetGuildInfo) == "function") then return false end
  local name = main.plain((GetGuildInfo("player")))
  return name ~= nil and name:lower() == want:lower()
end

-- a list is saved and the game has not named the guild yet: whose it is cannot be told, so no groups go either way
function V.Unnamed()
  local s = db and db.settings
  if not (s and s.leadGuild and s.leads and next(s.leads) and V.InGuild() and type(GetGuildInfo) == "function") then return false end
  return main.plain((GetGuildInfo("player"))) == nil
end

function V.Settings()  -- voteSecs: this officer's own choice, else the website's
  local s = db.settings or {}
  return { base = s.base or L.BASE, secs = not V.testing and SlowPatrolDB.voteSecs or s.secs or L.SECS, pug = s.pug, tiers = s.tiers or L.TIERS, slots = s.slots, items = s.items,
    alts = s.alts or {}, ranks = s.ranks or { [0] = true, [1] = true }, ep = s.ep or { start = 50, every = 15, tick = 10, boss = 20 },
    nights = s.nights or {}, recipe = s.recipe or L.RECIPE, rules = s.rules or {}, de = s.de or {}, leads = s.leads and next(s.leads) and ourList() and s.leads or nil }
end

function V.Officer(name)
  local g = V.InGuild() and V.Guild()
  local m = g and name and g[name]
  return m and V.Settings().ranks[m.rank] and true or false
end

-- whether this player gets the raid-lead parts, by the website's list (a lead's alts count). nil: there is no list, and whoever asks
-- decides as before
function V.Lead(name)
  if not (db and name) then return nil end
  local s = V.Settings()
  if not s.leads then return nil end
  return (s.leads[name] or s.leads[L.Person(s.alts, name)]) and true or false
end

-- name -> {unit, class} of your group, yourself included
function V.Group()
  if V.fake then return V.fake.group end
  local out = {}
  for _, unit in ipairs(main.groupUnits()) do
    local name = main.unitName(unit)
    if name then out[name] = { class = main.plain(select(2, UnitClass(unit))) } end
  end
  return out
end

-- at least half of the people in the raid are on the guild list; no list: no
function V.GuildRaid()
  if V.fake then return true end
  local guild = V.InGuild() and V.Guild()
  if not guild then return false end
  local all, ours = #main.groupUnits(), 0
  for name in pairs(V.Group()) do
    if guild[name] then ours = ours + 1 end
  end
  return all > 0 and 2 * ours >= all
end

function V.Class(name)
  local g, m = V.Guild(), V.Group()[name]
  return m and m.class or g and g[name] and g[name].class
end

function V.Color(name, class)
  class = class or V.Class(name)
  local c = class and C_ClassColor.GetClassColor(class)
  return c and ("|cff%02x%02x%02x%s|r"):format(c.r * 255, c.g * 255, c.b * 255, name) or name
end

-- ---------------------------------------------------------------- items

function V.EquipLoc(id)
  if V.fake and V.fake.loc[id] then return V.fake.loc[id] end
  if has(C_Item, "GetItemInfoInstant") then return (select(4, C_Item.GetItemInfoInstant(id))) end
end

-- the game's name of an item; "item 123" while it has none
local names = {}  -- the game may forget an item's name again: what it has said once is kept
function V.ItemName(id)
  if V.fake and V.fake.items[id] then return V.fake.items[id] end
  local name = has(C_Item, "GetItemInfo") and main.plain((C_Item.GetItemInfo(id)))
  if name and name ~= "" then names[id] = name end  -- "": the game is still fetching it
  if names[id] then return names[id] end
  if has(C_Item, "RequestLoadItemDataByID") then C_Item.RequestLoadItemDataByID(id) end
  return "item " .. id
end

-- the game's own icon of an item; a question mark until the game knows it (GET_ITEM_INFO_RECEIVED paints again)
function V.Icon(id)
  local icon = not V.fake and has(C_Item, "GetItemIconByID") and main.plain(C_Item.GetItemIconByID(id)) or nil
  return icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- {id, loc, class, sub (the game's numbers for the type), tname}
function V.Info(id)
  local out = { id = id, loc = V.EquipLoc(id) }
  if not V.fake and has(C_Item, "GetItemInfoInstant") then
    local ok, _, _, tname, _, _, class, sub = pcall(C_Item.GetItemInfoInstant, id)
    if ok then out.tname, out.class, out.sub = main.plain(tname), main.plain(class), main.plain(sub) end
  end
  return out
end

-- the profession's number when the item is a recipe of one (item class 9; subclass 0 is a book), else nil
function V.Recipe(id)
  if V.fake then return V.fake.recipe and V.fake.recipe[id] end
  local it = V.Info(id)
  if it.class == 9 and it.sub and L.PROFESSIONS[it.sub] then return it.sub end
end

-- Roll or Pass instead of points. The rule: nothing to wear, no recipe of a profession, no price of its own, no set token. In doubt it is not one and
-- asks for a price: without the website's prices, when the game does not know the item, or (V.TokenLike) when it could be a token nobody listed
local TOME = 16665
local NOWHERE = { [""] = true, INVTYPE_NON_EQUIP = true, INVTYPE_NON_EQUIP_IGNORE = true }
function V.RollRule(id)
  local own = V.Settings().items
  if V.fake or not (own and next(own)) or own[id] or L.TOKENS[id] or V.Recipe(id) then return false end
  local it = V.Info(id)
  if it.class == nil or not NOWHERE[it.loc or "?"] then return false end
  return it.class == 9 or id == TOME or not V.TokenLike(id)  -- a book (class 9) may name its class: the Tome of Tranquilizing Shot
end

-- An officer's mark on an item: {on = true, false, or nil when cleared (the rule again), at = server time, by = who}. Officers share them and the
-- website keeps them; the newest change of an item wins. A plain true or false is from before that: the oldest there is
local function markOf(id)
  local m = db.roll and db.roll[id]
  if type(m) == "boolean" then return { on = m, at = 0, by = V.Me() } end
  return m
end

local function rankOf(on) return on == true and 2 or on == false and 1 or 0 end  -- of two changes at one moment: on, then off

-- a mark from anywhere; true when it is the newer one and now stands
function V.TakeMark(id, on, at, by)
  if at > V.Now() + 86400 then return false end
  local m = markOf(id)
  if m and (m.at > at or m.at == at and rankOf(m.on) >= rankOf(on)) then return false end
  db.roll = db.roll or {}
  db.roll[id] = { on = on, at = at, by = by }
  return true
end

-- {on, at, by} as it came from an officer or the website; nil without one, and for one from before marks had a name
function V.MarkOf(id)
  local m = db.roll and db.roll[id]
  return type(m) == "table" and m or nil
end

-- every mark, by item: {{item, on, at, by}}
function V.Marks()
  local out = {}
  for id in pairs(db.roll or {}) do
    local m = markOf(id)
    out[#out + 1] = { item = id, on = m.on, at = m.at, by = m.by }
  end
  table.sort(out, function(a, b) return a.item < b.item end)
  return out
end

local function markMessage(m) return ("M %d %s %d %s"):format(m.item, L.MarkWord(m.on), m.at, m.by) end

-- what the checkbox of Raid control says: an officer's mark, else the rule. A recipe has its own vote. A vote that runs keeps what it was put up with
function V.RollOnly(id)
  if V.Recipe(id) then return false end
  local m = markOf(id)
  if m == nil or m.on == nil then return V.RollRule(id) end
  return m.on
end

-- the checkbox was clicked. Back to what the rule says clears the mark, and that is a change like any other
function V.MarkRoll(id, on)
  local old, mark = markOf(id), on
  if on == V.RollRule(id) then
    if not old then return end
    mark = nil
  end
  local at = math.max(V.Now(), old and old.at + 1 or 0)
  V.TakeMark(id, mark, at, V.Me())
  if not (V.testing or V.fake) and V.Officer(V.Me()) then
    V.Send(RECORD, markMessage({ item = id, on = mark, at = at, by = V.Me() }), "GUILD", nil, "M" .. id)
  end
end

-- ---------------------------------------------------------------- what the player's own game says about an item

local function isRed(c)
  if type(c) ~= "table" then return nil end
  local r, g, b = main.plain(c.r), main.plain(c.g), main.plain(c.b)
  if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then return nil end
  return r > 0.9 and g < 0.2 and b < 0.2
end

-- the tooltip's lines: {text, red, redRight}; empty while the game has none
function V.Lines(item)
  local out = {}
  if V.fake or not has(C_TooltipInfo, "GetHyperlink") then return out end
  local ok, tip = pcall(C_TooltipInfo.GetHyperlink, "item:" .. item)
  for _, line in ipairs(ok and tip and tip.lines or {}) do
    local text = main.plain(line.leftText)
    if type(text) == "string" then
      out[#out + 1] = { text = (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")), red = isRed(line.leftColor), redRight = isRed(line.rightColor) }
    end
  end
  return out
end

-- a recipe's tooltip also holds that of what it makes, from the "Use:" line on: those requirements are not the recipe's
local function ownLines(item)
  local all = V.Lines(item)
  if not V.Recipe(item) then return all end
  local use = type(ITEM_SPELL_TRIGGER_ONUSE) == "string" and ITEM_SPELL_TRIGGER_ONUSE or "Use:"
  local out = {}
  for _, l in ipairs(all) do
    if l.text:sub(1, #use) == use then break end
    out[#out + 1] = l
  end
  return out
end

-- the game's text with %s and %d -> a pattern
local function pattern(format)
  if type(format) ~= "string" then return nil end
  return "^" .. format:gsub("%p", "%%%0"):gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)") .. "$"
end

-- what the recipe asks for: profession (the game's word), skill, and whether the game marks that line as not met
function V.Requirement(item)
  local p = pattern(ITEM_MIN_SKILL)
  if not p then return nil end
  for _, l in ipairs(ownLines(item)) do
    local name, need = l.text:match(p)
    if name then return name, tonumber(need), l.red end
  end
end

-- has the profession (nil: cannot be told), own skill
local function skill(name)
  if type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function" then
    local n, closed = main.plain(GetNumSkillLines()) or 0, false
    for i = 1, n do
      local ok, word, header, open, rank = pcall(GetSkillLineInfo, i)
      word, header = ok and main.plain(word), ok and main.plain(header)
      if header and header ~= 0 then closed = closed or not main.plain(open)  -- a folded group hides its lines
      elseif word == name then return true, main.plain(rank) end
    end
    if n > 0 and not closed then return false end
  elseif type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
    local got = { pcall(GetProfessions) }
    if not got[1] then return nil end
    for k = 2, 8 do
      if got[k] then
        local ok, word, _, rank = pcall(GetProfessionInfo, got[k])
        if ok and main.plain(word) == name then return true, main.plain(rank) end
      end
    end
    return false
  end
end

local function recipeFacts(item, sub)
  local prof, need, red = V.Requirement(item)
  local f = { prof = prof or L.PROFESSIONS[sub], need = need, red = red }
  local all = V.Lines(item)
  if #all == 0 and has(C_Item, "RequestLoadItemDataByID") then C_Item.RequestLoadItemDataByID(item) end
  local known = type(ITEM_SPELL_KNOWN) == "string" and ITEM_SPELL_KNOWN or "Already known"
  for _, l in ipairs(all) do
    if l.text == known then f.known = true end
  end
  if prof then f.has, f.have = skill(prof) end
  local want, min = pattern(ITEM_REQ_SKILL), pattern(ITEM_MIN_SKILL)
  for _, l in ipairs(want and prof and ownLines(item) or {}) do
    local word = l.text:match(want)
    -- only a specialisation of this profession: "Requires %s" is also how levels and reputations read
    if word and l.red and word ~= prof and word:find(prof, 1, true) and not (min and l.text:match(min)) then f.spec = word end
  end
  return f
end

-- could it be a set token: the game names classes for it, or has no tooltip yet to say
function V.TokenLike(id)
  local lines = V.Lines(id)
  if not lines[1] or type(ITEM_CLASSES_ALLOWED) ~= "string" then return true end
  local p = pattern(ITEM_CLASSES_ALLOWED)
  for _, l in ipairs(lines) do
    if l.text == RETRIEVING_ITEM_INFO or l.text:match(p) then return true end
  end
  return false
end

-- true when the item's own "Classes:" line names classes and `class` is none of them. An unread line or word: false
function V.Excludes(item, class)
  if V.fake or not class or type(ITEM_CLASSES_ALLOWED) ~= "string" then return false end
  local token = {}  -- class word, either form -> class
  for _, words in pairs({ m = LOCALIZED_CLASS_NAMES_MALE, f = LOCALIZED_CLASS_NAMES_FEMALE }) do
    for c, word in pairs(words) do token[word] = c end
  end
  local p = pattern(ITEM_CLASSES_ALLOWED)
  for _, l in ipairs(ownLines(item)) do
    local list = l.text:match(p)
    if list then
      for word in list:gmatch("[^,]+") do
        local c = token[word:match("^%s*(.-)%s*$")]
        if not c or c == class then return false end
      end
      return true
    end
  end
  return false
end

-- this player against a vote's item: {code, have, need, prof, spec, never (the officers say never leave out)}; code nil: nothing to say
function V.Judge(item)
  if V.fake then return V.fake.judge and V.fake.judge(item) or {} end
  local mine = main.plain(select(2, UnitClass("player")))
  local sub, c = V.Recipe(item), {}
  if sub then
    local f = recipeFacts(item, sub)
    c = { code = L.CheckRecipe(f), need = f.need, have = f.have, prof = f.prof, spec = f.spec }
  end
  local rule = L.Rule(V.Settings().rules, V.Info(item), mine)
  if rule == "always" then c.code = "set"
  elseif rule == "never" then
    c.never = true
    if L.LEFT[c.code] then c.code = "unknown" end
  elseif V.Excludes(item, mine) then
    c.code = SlowPatrolDB.autopass == false and "off" or "class"
  end
  return c
end

-- the game colours a requirement red on this player's own tooltip: a warning, never a block
function V.Marked(item)
  if V.Recipe(item) then return false end
  for _, l in ipairs(V.Lines(item)) do
    if l.red or l.redRight then return true end
  end
  return false
end

-- ---------------------------------------------------------------- sending

local TRIES, WHISPER_TRIES = 20, 4

-- the settings can wait until the fight is over
local function fighting()
  return type(IsEncounterInProgress) == "function" and main.plain(IsEncounterInProgress()) and true or InCombatLockdown() and true or false
end

local function pump()
  if not queue.items[1] then pumping = false return end
  pumping = true
  local wait = 0.2
  local item = queue:peek(GetTime())
  if item and item.calm and fighting() then  -- behind the others, so that it holds up nothing
    table.remove(queue.items, 1)
    queue:push(item, nil, true)
    item = nil
  end
  if item and not V.testing and not V.Locked() then  -- locked chat, or a test: it waits
    local ok = true
    if item.channel == "RAID" and not IsInRaid() then
      ok = true  -- nobody left to tell
    elseif item.chat then
      ok = pcall(C_ChatInfo.SendChatMessage, item.text, item.channel)
    else
      local went, result = pcall(C_ChatInfo.SendAddonMessage, item.prefix, item.text, item.channel, item.target)
      result = main.plain(result)
      ok = went and (result == nil or result == true or result == 0)
    end
    item.tries = (item.tries or 0) + 1
    if ok then
      queue:sent(GetTime())
      if item.done then U.Try(item, "done") end
    elseif item.channel == "WHISPER" and item.tries >= WHISPER_TRIES then  -- gone: the rest for that player too
      queue:drop(function(x) return x.channel == "WHISPER" and x.target == item.target end)
    elseif item.tries >= TRIES then
      queue:sent(GetTime())
    else
      wait = 1.5
    end
  end
  C_Timer.After(wait, pump)
end

local function send(item, key)
  queue:push(item, key, item.prefix == RECORD or item.low)
  if not pumping then pump() end
end

function V.Send(prefix, text, channel, target, key, low, done)  -- low: behind everything else. done: the game took it
  if V.fake then
    V.fake.send(text, target)
    if done then done() end
    return
  end
  if V.testing then V.missed = true return end  -- an answer to the others that waits until the test is over
  if has(C_ChatInfo, "SendAddonMessage") then send({ prefix = prefix, text = text, channel = channel, target = target, low = low, calm = low, done = done }, key) end
end

function V.Say(text, channel)
  if V.fake then return V.fake.say(text, channel) end
  if V.testing then return end
  if has(C_ChatInfo, "SendChatMessage") then send({ chat = true, text = text, channel = channel or "RAID" }) end
end

function V.Hush() queue.items = {} end  -- what was not sent yet is never sent

-- a roll of this player
function V.Dice(range)
  if V.fake then return V.fake.dice(range) end
  if type(RandomRoll) == "function" then RandomRoll(1, range) end
end

-- ---------------------------------------------------------------- what the loot part needs of the game

local NEEDS = {  -- function, the parts that need it, what does not work without it
  { "C_ChatInfo.SendAddonMessage", "put night", "votes, awards and points do not reach the others" },
  { "C_ChatInfo.RegisterAddonMessagePrefix", "put", "nothing comes in from the others" },
  { "C_ChatInfo.SendChatMessage", "put", "nothing is announced in raid chat" },
  { "IsInGuild", "put night", "nobody is known to be in the guild" },
  { "GetNumGuildMembers", "put night", "nobody is known to be an officer" },
  { "GetGuildRosterInfo", "put night", "nobody is known to be an officer" },
  { "GetRaidRosterInfo", "night", "a raid night cannot be counted" },
  { "IsInInstance", "auto", "a raid night does not start by itself" },
  { "RandomRoll", "roll", "you type /roll yourself" },
  { "C_Item.GetItemInfoInstant", "price", "type the price in GP behind each item" },
  { "GetNumLootItems", "loot", "the loot window is not listed: shift-click the items" },
  { "GetLootSlotLink", "loot", "the loot window is not listed: shift-click the items" },
  { "GetLootSlotInfo", "loot", "the loot window is not listed: shift-click the items" },
  { "hooksecurefunc", "link", "shift-click does not fill the item field: use /sp loot" },
}

local function there(path)
  local x = _G
  for part in path:gmatch("[^%.]+") do x = type(x) == "table" and x[part] or nil end
  return type(x) == "function"
end

-- why a part cannot work in this client, or nil
function V.Lacks(part)
  for _, n in ipairs(NEEDS) do
    if (" " .. n[2] .. " "):find(" " .. part .. " ", 1, true) and not there(n[1]) then return "Not possible in this game version: " .. n[1] .. " is missing" end
  end
end

-- what /sp check says, one line each
function V.CheckLines()
  local out = {}
  for _, n in ipairs(NEEDS) do
    if not there(n[1]) then out[#out + 1] = "missing " .. n[1] .. ": " .. n[3] end
  end
  for _, event in ipairs(V.refused or {}) do out[#out + 1] = "the game does not know the event " .. event end
  if #out == 0 then out[1] = "Everything the loot part needs is there." end
  return out
end

-- /sp check
function V.Check()
  for _, line in ipairs(V.CheckLines()) do print("SlowPatrol: " .. line) end
end

-- ---------------------------------------------------------------- the record

function V.Entries() return db.entries end

-- kept until the record or the settings change: adding up hundreds of lines for every name in a window made the game stutter
local points = {}
function V.Standings()
  local s = V.Settings()
  local alts = db.settings and db.settings.alts
  if points.entries ~= db.entries or points.base ~= s.base or points.alts ~= alts then
    points = { entries = db.entries, base = s.base, alts = alts, out = L.Standings(db.entries, s.base, s.alts) }
  end
  return points.out
end

-- L.Undone of the record, worked out once per change of it, as the points are
local taken = {}
function V.Undone(entries)
  if not db or entries ~= db.entries then return L.Undone(entries) end
  if taken.entries ~= entries then taken = { entries = entries, out = L.Undone(entries) } end
  return taken.out
end

local function changed()
  if V.testing and not V.fake then return end  -- the windows show the test
  V.PaintStandings()
  V.PaintVotes()
  U.Try(V, "PaintMine")
  U.Try(V.master, "Paint")
  U.Try(V.hub, "Paint")
end

local function store(e)
  if db.entries[e.id] then return false end
  db.entries[e.id] = e
  points, taken = {}, {}
  return true
end

-- The settings (prices, tiers, alts, officer ranks, EP) go from officer to addon like the entries: V says which copy one has, G asks for it, P is a
-- part of it. The website's time of copying is the version; the sum tells whether it came whole, and whether a newer copy says anything new.
local KINDS = { base = true, timer = true, pug = true, ranks = true, tier = true, price = true, item = true, alt = true, ep = true, night = true }
local setBoxes, asked, askers = {}, nil, nil
-- Passed on as "base;<line>": an addon before 1.16.0 keeps such a line with its copy (so the sum matches, and it passes it on) but reads
-- nothing from it. "crafter" and "rankgroup" are never passed on
local WRAPPED = { rule = true, recipe = true, de = true, lead = true, mark = true }
local LINE = 200  -- bytes of a passed line; a longer list of names goes over several

-- -1: none that can be passed on; 0: from a website that does not name the time
local function version() return db.settings and db.settings.lines and (db.settings.v or 0) or -1 end

local function leadLine(line) return line:find("^base;lead;") ~= nil end

-- the one rule for every way in: of two lists of raid leaders the one of the newer text stays, whatever the rest of the copy is.
-- `into` gets the other's when that is newer, lines and all -> whether it did
local function keepLeads(into, other)
  local latest = V.Now() + 86400  -- a list from further ahead than that is not taken
  local bad = into.leadAt and into.leadAt > latest
  local take = other and other.leadAt and other.leadAt <= latest and (bad or not into.leadAt or into.leadAt < other.leadAt)
  if not (take or bad) then return false end
  other = take and other or {}
  local lines = {}
  for _, line in ipairs(into.lines or {}) do
    if not leadLine(line) then lines[#lines + 1] = line end
  end
  for _, line in ipairs(other.lines or {}) do
    if leadLine(line) then lines[#lines + 1] = line end
  end
  into.lines, into.leads, into.leadAt, into.leadGuild = lines, other.leads, other.leadAt, other.leadGuild
  return true
end

-- what this character passes on: another guild's list of raid leaders is not this guild's
local function outLines()
  if ourList() then return db.settings.lines end
  local out = {}
  for _, line in ipairs(db.settings.lines) do
    if not leadLine(line) then out[#out + 1] = line end
  end
  return out
end

local function sum(lines)
  local h = 7
  for c in table.concat(lines, "\n"):gmatch(".") do h = (h * 31 + c:byte()) % 2147483647 end
  return h
end

-- the website writes a price for every slot: a loot part without one line of them was not copied whole, and in a plain text
-- (a code has its own check) neither was one with fewer prices than are saved here
local function whole(loot, set, coded)
  if not ("\n" .. loot):find("\n%s*price;[^;\n]+;%d+") then return false end
  local new, old = 0, 0
  for _ in pairs(set.slots or {}) do new = new + 1 end
  for _ in pairs(db.settings and db.settings.slots or {}) do old = old + 1 end
  return coded or new >= old
end

-- the loot part of the website's text -> settings, entries, lines not read
local function readText(loot)
  local made = tonumber(loot:match("^%s*SPL1;%d+;(%d+)")) or 0
  -- Loot.lua does not know these two: ep;<start>;<every>;<tick>;<boss> and night;<key>;<start>;<end>
  local kept, own, ep, nights, wish = {}, {}, nil, {}, {}
  for line in (loot .. "\n"):gmatch("(.-)\n") do
    if WRAPPED[line:match("^base;(%l+);") or ""] then line = line:sub(6) end
    local kind = line:match("^(%l+);") or ""
    if kind == "lead" and line:match("^lead;[^;]*;[^;]*$") then line = "lead;" .. made .. line:sub(5) end  -- the site names no time
    local head, names = line:match("^(de;)(.*)$")
    if kind == "lead" then head, names = line:match("^(lead;%d+;[^;]+;)(.*)$") end
    if KINDS[kind] then own[#own + 1] = line
    elseif head then
      local now
      for name in names:gmatch("[^,]+") do
        if now and #now + #name < LINE then now = now .. "," .. name
        else
          if now then own[#own + 1] = now end
          now = "base;" .. head .. name
        end
      end
      own[#own + 1] = now
    elseif WRAPPED[kind] then own[#own + 1] = "base;" .. line end
    local start, every, tick_, boss = line:match("^ep;(%d+);(%d+);(%d+);(%d+)$")
    local key, from, to = line:match("^night;([^;| ]+);(%d+);(%d+)$")
    if start and tonumber(every) > 0 then
      ep = { start = tonumber(start), every = tonumber(every), tick = tonumber(tick_), boss = tonumber(boss) }
    elseif key and tonumber(to) > tonumber(from) then
      nights[#nights + 1] = { key = key, start = tonumber(from), stop = tonumber(to) }
    else
      local name, list
      if ns.Wish then name, list = ns.Wish.Line(line) end
      if name then wish[name] = list else kept[#kept + 1] = line end
    end
  end
  local set, entries, bad = L.ReadPaste(table.concat(kept, "\n"))
  set.ep, set.nights, set.lines, set.v = ep, nights, own, made
  -- apart from the settings: an incoming copy replaces those, and these belong to the officer who pasted them
  local crafters, groups, marks = set.crafters, set.rankgroup, set.marks
  set.crafters, set.rankgroup, set.marks = nil, nil, nil
  return set, entries, bad, crafters, groups, wish, marks
end

local function takeMarks(marks)
  for _, m in ipairs(marks) do V.TakeMark(m.item, m.on, m.at, m.by) end
end

local function sendSettings(text, channel, target, key)
  if V.fake or V.testing then return V.Send(RECORD, text, channel, target, key) end
  if has(C_ChatInfo, "SendAddonMessage") then send({ prefix = RECORD, text = text, channel = channel, target = target, calm = true }, key) end
end

local function offer(channel, target)
  sendSettings(("V %d %d"):format(version(), version() >= 0 and sum(outLines()) or 0), channel, target, "V" .. channel .. (target or ""))
end

local function pass(channel, target)
  local lines = outLines()
  local parts = L.Chunks((" "):rep(40), lines, "\t")  -- 40: room for the words in front
  for i, p in ipairs(parts) do
    sendSettings(("P %d %d %d/%d %s"):format(version(), sum(lines), i, #parts, p:sub(41)), channel, target)
  end
end

-- asks an officer for his copy, and twice more when it does not arrive whole
local function want(v, sender, tries)
  asked = { v = v, at = GetTime() }
  local mine = asked
  if tries > 0 then sendSettings("G " .. v, "WHISPER", sender, "G") end
  local function check()
    if asked ~= mine or version() >= v then return end
    if GetTime() - mine.at < 20 then return C_Timer.After(10, check) end  -- still coming in
    if tries < 3 then want(v, sender, tries + 1) else asked = nil end
  end
  C_Timer.After(20, check)
end

local askedFor = {}  -- "version:sum" of a copy unlike ours that was asked for once: two games never go on asking each other

-- true when the message was about the settings. officer: whether it came from one
local function settings(text, channel, sender, officer)
  local v, h = text:match("^V (%-?%d+) (%d+)$")
  if v then
    v, h = tonumber(v), tonumber(h)
    if officer and v > version() then
      if version() >= 0 and h == sum(outLines()) then
        db.settings.v = v
      elseif not (asked and asked.v >= v) then  -- one officer is enough
        want(v, sender, 1)
      end
    elseif v == version() and v >= 0 and h ~= sum(outLines()) then  -- the same text, another list of raid leaders on one side
      if officer and not askedFor[v .. ":" .. h] then
        askedFor[v .. ":" .. h] = true
        sendSettings("G " .. v, "WHISPER", sender, "G")
      end
      if channel == "GUILD" and V.Officer(V.Me()) then offer("WHISPER", sender) end  -- so that the other one asks, if ours is newer
    elseif channel == "GUILD" and v < version() and V.Officer(V.Me()) then
      offer("WHISPER", sender)
    end
    return true
  end
  if text:match("^G %-?%d+$") then
    if not V.Officer(V.Me()) or version() < 0 then return true end
    if askers then askers[sender] = true return true end
    askers = { [sender] = true }
    C_Timer.After(3, function()  -- several at once get it on the guild channel, one time
      local first = next(askers)
      local more = next(askers, first)
      askers = nil
      if version() < 0 then return end
      if more then pass("GUILD") else pass("WHISPER", first) end
    end)
    return true
  end
  local pv, ph, i, n, part = text:match("^P (%d+) (%d+) (%d+)/(%d+) (.+)$")
  if not pv then return false end
  pv, ph, i, n = tonumber(pv), tonumber(ph), tonumber(i), tonumber(n)
  if not officer or pv < 0 or i < 1 or i > n or n > 200 then return true end
  if asked and asked.v >= pv then asked.at = GetTime() elseif pv > version() then want(pv, sender, 0) end
  local box = setBoxes[sender]
  if not box or box.v ~= pv or box.sum ~= ph or box.n ~= n then
    box = { v = pv, sum = ph, n = n, parts = {} }
    setBoxes[sender] = box
  end
  box.parts[i] = part
  for k = 1, n do
    if not box.parts[k] then return true end
  end
  setBoxes[sender] = nil
  if asked and asked.v <= pv then asked = nil end
  local set, _, _, _, _, _, marks = readText("SPL1;0;" .. pv .. "\n" .. table.concat(box.parts, "\t"):gsub("\t", "\n"))
  if sum(set.lines) == ph then
    takeMarks(marks)
    if pv > version() then
      keepLeads(set, db.settings)
      db.settings = set
    elseif not keepLeads(db.settings, set) then return true end  -- not a newer text: at most its list of raid leaders is
    changed()
    U.Try(ns.Raid, "Paint")  -- a new list of raid leaders: what is no longer this player's closes
    U.Try(V.hub, "Again")
  end
  return true
end

-- the marks in one number, to see whether two officers hold the same
local function markSum()
  local lines = {}
  for i, m in ipairs(V.Marks()) do lines[i] = m.item .. " " .. L.MarkWord(m.on) .. " " .. m.at end
  return sum(lines)
end

local function sendMarks(target)
  for _, m in ipairs(V.Marks()) do V.Send(RECORD, markMessage(m), "WHISPER", target, "M" .. m.item .. target) end
end

local function sendHave(channel, target)
  if not V.InGuild() then return end
  offer(channel, target)
  if V.Officer(V.Me()) then V.Send(RECORD, "K " .. markSum(), channel, target, "K" .. (target or "")) end
  for i, text in ipairs(L.Have(L.Frontier(db.entries))) do V.Send(RECORD, text, channel, target, "H" .. i .. (target or "")) end
end

-- asks the officers for what this copy of the record lacks
function V.Hello() sendHave("GUILD") end

-- new entries of this character: numbered, kept, and told to the guild. An entry may bring its own time
function V.CreateAll(list)
  local me = V.Me()
  local nr = math.max(L.NextSeq(db.entries, me), (not V.fake and theirs[me] or 0) + 1)  -- never a number the others already have from a file this game lost
  for i, e in ipairs(list) do
    e.id, e.t = me .. ":" .. nr + i - 1, e.t or V.Now()
    store(e)
    for _, text in ipairs(L.EntryMessages(e)) do V.Send(RECORD, text, "GUILD") end
  end
  sendHave("GUILD")
  changed()
end

function V.Create(e)
  V.CreateAll({ e })
  return e
end

-- true while an officer has entries this copy has not
function V.Behind() return #L.Missing(L.Frontier(db.entries), theirs) > 0 end

-- why a priority shown now would be wrong, or nil
function V.Late() return not next(db.entries) and "points not in yet" or V.Behind() and "points still coming in" or nil end

-- what several asked for goes out once, on the guild channel; what one asked for as a whisper. A whole raid that starts with nothing is one telling
local function tellEntries()
  local wanted = entryAskers
  entryAskers = nil
  for author, who in pairs(wanted or {}) do
    local first = next(who)
    local many, from, to = next(who, first), math.huge, 0
    for _, r in pairs(who) do from, to = math.min(from, r[1]), math.max(to, r[2]) end
    for n = from, to do
      local e = db.entries[author .. ":" .. n]
      for _, part in ipairs(e and L.EntryMessages(e) or {}) do V.Send(RECORD, part, many and "GUILD" or "WHISPER", not many and first or nil) end
    end
  end
end

-- the record travels on the guild channel and by whisper between guild members, never to a raid
local function record(text, channel, sender)
  if channel ~= "GUILD" and channel ~= "WHISPER" or not V.InGuild() then return end
  local from, me = V.Resolve(sender, V.Guild()), V.Me()
  if not from or from == me then return end
  local have = L.ReadHave(text)
  if have then
    if V.Officer(from) then
      heard = true
      for a, n in pairs(have) do theirs[a] = math.max(theirs[a] or 0, n) end
      for _, m in ipairs(L.Missing(L.Frontier(db.entries), have)) do
        local b, from_ = begged[m[1]], m[2]
        if b and GetTime() - b.t < 30 then from_ = math.max(from_, b.n + 1) end  -- the rest is on its way
        if from_ <= m[3] then
          begged[m[1]] = { n = m[3], t = GetTime() }
          V.Send(RECORD, ("Q %s %d %d"):format(m[1], from_, m[3]), "WHISPER", sender, "Q" .. m[1])
        end
      end
    end
    if channel == "GUILD" and V.Officer(me) and #L.Missing(have, L.Frontier(db.entries)) > 0 then sendHave("WHISPER", sender) end
    return V.PaintStandings()
  end
  local author, a, b = text:match("^Q (.+) (%d+) (%d+)$")
  if author then
    if not V.Officer(me) then return end
    if not entryAskers then
      entryAskers = {}
      C_Timer.After(3, tellEntries)
    end
    entryAskers[author] = entryAskers[author] or {}
    entryAskers[author][sender] = { tonumber(a), math.min(tonumber(b), tonumber(a) + ASK - 1) }
    return
  end
  -- Roll or Pass marks, from officers only. "K" comes with the catch-up of the record: who differs gets the other's marks, both ways
  local item, word, at, by = text:match("^M (%d+) ([01-]) (%d+) (.+)$")
  if item then
    local on = L.MarkOn(word)
    if V.Officer(from) and V.TakeMark(tonumber(item), on, tonumber(at), Text.Clean(by)) then U.Try(V.master, "Paint") end
    return
  end
  local theirSum = text:match("^K (%d+)$")
  if theirSum then
    if V.Officer(from) and V.Officer(me) and tonumber(theirSum) ~= markSum() then
      sendMarks(sender)
      if channel == "GUILD" then V.Send(RECORD, "K " .. markSum(), "WHISPER", sender, "K" .. sender) end  -- theirs may hold what mine lacks
    end
    return
  end
  if settings(text, channel, sender, V.Officer(from)) or not V.Officer(from) then return end
  local e = L.Collect(boxes, sender, text)
  local b = e and begged[L.Seq(e.id) or ""]
  if b then b.t = GetTime() end
  if e and store(e) then
    U.Try(V.master, "Stored", e)
    U.Try(V.night, "Stored", e)
    changed()
  end
end

-- ---------------------------------------------------------------- windows

-- popup: a list or a question; Escape closes it before any window
-- popup false: Escape never closes it, and it never holds up the game menu
function V.Window(name, key, strata, x, y, at, popup)
  local w = U.Window(name, SlowPatrolDB, key, strata, at or "TOPLEFT", x, y)
  w:Hide()
  -- what a raid still needs of you stays: the votes, the loot window, the trade strip and "Your loot"
  if popup ~= false and not (key == "lootWindow" or key == "lootTrade" or key == "lootWon" or key:match("^lootVote%d")) then U.Escape(w, popup) end
  w.head = U.Text(w, T.title, T.head, false, true)
  w.head:SetPoint("TOPLEFT", T.pad, -11)
  w.head:SetText("SlowPatrol")
  w.sub = U.Text(w, T.body, T.label)
  w.sub:SetPoint("TOPLEFT", T.pad + U.Width("SlowPatrol", T.title, true) + 12, -13)
  w.close = U.Close(w, function() U.Shut(w) end)
  w.close:SetSize(24, 24)
  return w
end

function V.Title(w, words) w.sub:SetText((V.testing and "Tutorial \194\183 " or "") .. words) end

-- ---------------------------------------------------------------- the vote pop-up

local function myCost(vote, tier)
  local set, loc, class = V.Settings(), V.EquipLoc(vote.item), V.Class(V.Me())
  local price = vote.price
  if class == "HUNTER" and L.SlotOf(loc) == "ranged" then price = L.Price(set, vote.item, loc, class) end
  return L.Cost(price, tier.pct)
end

local function left(vote) return math.max(0, math.ceil(vote.ends - GetTime() - 0.01)) end
V.Left = left
V.MyCost = myCost

-- the answers of a vote as its result has them: {name, word, pr, roll}
function V.Rows(vote)
  local out = {}
  for i, r in ipairs(vote.rows or {}) do
    local t = L.Tier(vote.tiers, r.tier)
    local word = t and t.label or r.tier == "pass" and "Pass" or r.tier == "ms" and "main spec (pug)" or r.tier == "os" and "off spec (pug)"
      or "tier not chosen"
    out[i] = { name = r.name, word = word, pr = r.pr, roll = r.roll }
  end
  return out
end

-- ---------------------------------------------------------------- the Votes window: one card per vote

local CARD, HEAD, FOOT, MOST, BAR = 100, 36, 24, 6, 18
local vw                  -- the window; pops[i] is the card at place i from the top, shown while the place is in use
local count = 0           -- places in use
local render              -- paints the window

local fit = U.Fit

local function myRow(vote)
  local me = V.Me()
  for _, r in ipairs(vote.rows or {}) do
    if r.name == me then return r end
  end
end

local OUT = {
  known = function() return "you know this recipe" end,
  low = function(c) return ("needs %s %d, yours is %s"):format(c.prof or "a profession", c.need or 0, tostring(c.have or "lower")) end,
  none = function(c) return ("needs %s"):format(c.prof or "a profession") end,
  spec = function(c) return ("needs %s"):format(c.spec or "a specialisation") end,
  class = function() return "not for your class" end,
  set = function() return "set by the officers" end,
}

-- only Pass and "This is incorrect": left out, or an item of other classes for somebody who answers by hand (/sp autopass off)
function V.Barred(vote)
  local c = vote.check
  return (vote.out or vote.k and not vote.let and c and c.code == "off") and true or false
end

-- what this player's list says about the item of a vote; "" without a list, and for a recipe
function V.Wished(vote)
  local list = U.Try(V, "MyWish")
  if not list or L.Sole(vote.tiers[1].key) then return "" end
  local letter = list.items[vote.item]
  return " \194\183 " .. (letter and "Wish list: " .. V.WishWord(letter, vote.tiers) or "not on your list")
end

-- this player can press an answer and has not: the answers, the card's edge and the time bar are amber
local function pressable(vote)
  if vote.asked and vote.reply == nil and not vote.let then return false end  -- "This is incorrect" is pressed: the loot master's turn
  return not (vote.closed or vote.winner or vote.mine or vote.added or vote.out or V.Locked())
end

-- where this player stands with a vote: words, colour; true: no room for the slot before them; more words, plain; true: a tick before them;
-- a hint; words for the slot's row
local function standing(vote)
  local c, t = vote.check or {}, vote.mine and L.Tier(vote.tiers, vote.mine)
  local mine = myRow(vote)
  local roll = mine and mine.roll and " \194\183 you rolled " .. mine.roll or ""
  local wish = U.Try(V, "Wished", vote) or ""
  if vote.reply == "no" then return "not added" .. wish, T.amber end
  if vote.added then
    local a = L.Tier(vote.tiers, vote.added)
    return "the loot master added you: " .. (a and a.label or vote.added) .. roll .. wish, T.green
  end
  if V.Barred(vote) then
    if vote.asked and not vote.winner then
      return (vote.closed and "your request is still open" or "asked the loot master: stays open until the item is given out") .. wish, T.amber, not vote.closed
    end
    local reason = OUT[vote.out or "class"](c)
    if not (vote.out or vote.mine) then return reason .. ": you have not answered yet" .. wish, T.amber, true end  -- /sp autopass off: nothing was passed
    return "passed for you: " .. reason .. wish, T.amber
  end
  if vote.auto and vote.mine == "pass" then return "passed for you: you cannot use this" .. wish, T.amber end
  local own  -- what this player's own game says, last: it is the first to be cut
  if not vote.closed then
    if vote.tiers[1].key == "need" then
      own = vote.k and not c.never and (c.code == "can" and "you can learn it" or c.code == "unknown" and (c.prof or "profession") .. " not checked")
    elseif V.Marked(vote.item) then
      own = "marked unusable by the game"
    end
  end
  local after = own and " \194\183 " .. own or ""
  local label = vote.mine and (t and t.label or "Pass")
  if pressable(vote) then
    local listed = wish:match("Wish list: .+$")
    listed = listed and listed .. "."
    -- with a note the state is short and the note comes first: it says why an item is marked and is read whole
    if own then return "Not answered", T.amber, true, after, false, nil, listed end
    return "! Not answered. Press an answer.", T.amber, false, listed or ""
  end
  if vote.mine and vote.sent and not (vote.closed or V.Locked()) then
    return "Your answer: " .. label .. ", sent" .. roll .. ".", T.green, own and true, after, true, "Press another to change it."
  end
  local words, hex = "you have not answered yet", T.amber
  if vote.mine then words, hex = "your answer: " .. label .. roll, T.label end
  if own then return (vote.mine and words or "not answered yet") .. wish .. after, hex, true end
  return words .. wish, hex
end

local function mayShut(vote)
  if V.testing or not vote.closed then return end
  local s = shut[vote]
  if not s then
    s = { at = GetTime() + SHUT }
    shut[vote] = s
  end
  if vote.winner and not s.won then s.won, s.at = true, GetTime() + AWARDED end
  return s
end

local function countdown(s)
  local left_ = math.max(0, math.ceil(s.at - GetTime() - 0.01))
  return (s.keep or left_ > AWARDED) and "" or "goes in " .. left_ .. "s"
end

local TIMEW = 84
local function paintTime(w)
  local vote = w.vote
  local s = vote.closed and 0 or left(vote)
  w.fill:SetWidth(math.max(1, POP * s / math.max(1, vote.secs)))
  if s == 0 then w.fill:Hide() else w.fill:Show() end
  local paused = not vote.closed and V.Locked()
  w.time:SetText(vote.closed and "closed" or paused and "paused" or s .. "s")
  U.Ink(w.time, paused and T.amber or T.head)
  local d = shut[vote]
  w.under:SetText(paused and s .. "s left" or d and countdown(d) or "")
end

-- the lines of a card whose vote has a winner: who won, then who else wanted it. Where the roll does not fit behind the winner,
-- it has the second line to itself and who else wanted it the third
local function outcome(vote, wide)
  local win, me = vote.winner, V.Me()
  local t, has_it = L.Tier(vote.tiers, win.tier), nil
  local rows, top, also, passed = V.Rows(vote), nil, {}, 0
  for _, r in ipairs(rows) do
    if r.name == win.name then top = r end
  end
  for _, r in ipairs(rows) do
    if r.name ~= win.name then
      if r.word == "Pass" then passed = passed + 1 else also[#also + 1] = { r.name == me and "you" or r.name, r.word, r.name } end
    end
  end
  local one = "Winner " .. win.name .. (t and (" \194\183 %s \194\183 %d GP"):format(t.label, win.gp) or " (pug)")
  -- what decided, when rolls did; "beats" only for a roll that really is higher. The result carries the first rolls only:
  -- vote.reroll is nil when the loot master did not say (1.2.0), false when an officer picked among equal ones
  local rolled
  local re, roll_or_pass = vote.reroll, t and t.key == "roll"
  local dice = not t or t.mode == "roll"  -- a pug, or a tier the dice alone decide
  local mine, next_, equal = top and top.roll, nil, false  -- next_: the best of the others it is measured against
  for _, r in ipairs(rows) do
    if r.name ~= win.name and top and r.word == top.word and r.roll then
      if (roll_or_pass or r.pr and r.pr == top.pr) and (not next_ or r.roll > next_) then next_ = r.roll end
      if dice and r.roll == mine then equal = true end
    end
  end
  equal = mine and (equal or next_ == mine) and not (next_ and next_ > mine)
  local at = not dice and next_ and ("tie at %.2f: "):format(top.pr) or ""
  if re then rolled = at .. ("reroll %d beats %d"):format(re[1], re[2])
  elseif roll_or_pass and (not mine or top.word ~= t.label) or next_ and (not mine or next_ > mine) or equal and re == false and roll_or_pass then
    rolled = "given by an officer"
  elseif equal then
    if re == nil then rolled = "won after a tie" end  -- an officer may have picked: no more is claimed
  elseif next_ then rolled = at .. ("roll %d beats %d"):format(mine, next_)
  elseif roll_or_pass then rolled = "roll " .. mine end
  if win.name == me then
    local holder = U.Try(V.hand, "Holder", vote.item)
    one = one .. " \194\183 you won it"
    if type(holder) == "string" and holder ~= me then has_it = holder .. " has it for you." end
  end
  local own  -- the roll after "you won it"; on a line of its own rather than cut
  if rolled and U.Width(one .. " \194\183 " .. rolled, T.small) <= wide then one = one .. " \194\183 " .. rolled else own = rolled end
  one = fit(one, wide, T.small):gsub(win.name:gsub("%p", "%%%0"), function() return V.Color(win.name) end, 1)
  local tail = passed > 0 and passed .. " passed" or nil
  local shown = #also
  local function line(n, colored)
    local parts = {}
    for i = 1, n do
      parts[i] = (colored and also[i][1] ~= "you" and V.Color(also[i][3]) or also[i][1]) .. " " .. also[i][2]
    end
    if #also > n then parts[#parts + 1] = #also - n .. " more" end
    if tail then parts[#parts + 1] = tail end
    local words = #parts > 0 and "Also: " .. table.concat(parts, " \194\183 ") or ""
    return has_it and has_it .. (words ~= "" and " \194\183 " or "") .. words or words
  end
  while shown > 0 and U.Width(line(shown), T.small) > wide do shown = shown - 1 end
  if own then return one, own, line(shown, true) end
  return one, line(shown, true), ""
end

local closer
local function watchShut()
  if not closing then
    closing = true
    C_Timer.After(1, function() U.Try({ go = closer }, "go") end)
  end
end

local function paintCard(w)
  local vote = w.vote
  for _, f in ipairs(w.parts) do f:Hide() end
  for _, b in ipairs(w.tiers) do
    b:Hide()
    b.tick:Hide()
  end
  for _, edge in ipairs(w.edge) do edge:Hide() end
  w.tick:Hide()
  w.rest:Hide()
  if not vote then
    w.gone:SetText(w.words or "")
    w.gone:Show()
    return
  end
  for _, f in ipairs({ w.item, w.slot, w.answer, w.icon, w.hover, w.time, w.under, w.track, w.fill }) do f:Show() end
  w.icon:SetTexture(V.Icon(vote.item))
  local s = mayShut(vote)
  paintTime(w)
  local x = T.pad + 40
  -- closed with no winner yet: Keep stands in the corner, the time beside it, and the grey answers keep their width
  local corner = s and not vote.winner and w.keep.need + T.gap or 0
  w.time:SetPoint("TOPLEFT", POP - T.pad - TIMEW - corner, -6)
  w.under:SetPoint("TOPLEFT", POP - T.pad - TIMEW - corner, -24)
  w.keep:ClearAllPoints()
  w.keep:SetPoint("TOPLEFT", POP - T.pad - w.keep.need, vote.winner and -54 or -10)
  local room = POP - x - T.pad - corner - (w.under:GetText() ~= "" and TIMEW + T.gap or 0)
  w.item:SetText(fit(V.ItemName(vote.item), POP - x - T.pad - corner - TIMEW - T.gap, T.body))
  local recipe, c = vote.tiers[1].key == "need", vote.check or {}
  local words, hex, long, rest, tick, hint, aside = standing(vote)
  local press = pressable(vote)
  local r, g, bl = U.RGB(press and T.amber or T.accent)
  w.fill:SetColorTexture(r, g, bl, 1)
  if press then
    for _, edge in ipairs(w.edge) do edge:Show() end
  end
  local list = U.Try(V, "MyWish")
  local off = list and 16 or 0
  w.track:SetPoint("TOPLEFT", 0, -96 - off)
  w.fill:SetPoint("TOPLEFT", 0, -96 - off)
  local slot = L.SlotOf(V.EquipLoc(vote.item))
  local kind = recipe and "Recipe" .. (c.prof and c.need and " \194\183 " .. c.prof .. " " .. c.need or "") or slot and L.SLOT_WORDS[slot] or ""
  local own = list and not (vote.closed and vote.winner)  -- with a wish list the card is taller: the words have a row to themselves
  local mark = tick and 16 or 0
  -- the words after the state are cut before the slot goes: it stays where it was when this player answers
  local whole = mark + U.Width(kind .. " \194\183 " .. words, T.small)
  if not own and (long or (list or rest) and whole > room) then kind = "" end
  local slotted = kind
  if kind ~= "" and not own then kind = kind .. " \194\183 " end
  w.slot:SetText(kind)
  local at = own and T.pad or x + (kind ~= "" and U.Width(kind, T.small) or 0)
  local y, far = own and -42 or -24, own and POP - T.pad or x + room
  if tick then
    w.tick:ClearAllPoints()
    w.tick:SetPoint("TOPLEFT", at, y)
    w.tick:Show()
    at = at + mark
  end
  w.answer:ClearAllPoints()
  w.answer:SetPoint("TOPLEFT", at, y)
  local noted = rest and rest:find("^ \194\183 ")  -- what the game says of the item, behind the state
  if noted and hint and not own and U.Width(words .. " " .. rest:gsub("^ ", ""), T.small) > far - at then  -- no free row: sent, in short
    words = words:gsub("^Your answer: (.-), sent(.-)%.$", "Sent: %1%2")
  end
  local said = fit(words, far - at, T.small)
  w.answer:SetText(said)
  U.Ink(w.answer, hex)
  at = at + U.Width(said, T.small) + U.Width(" ", T.small)
  -- a hint is shown whole or not at all; what follows it is cut like any other words
  local more = rest and (rest:gsub("^ \194\183 ", "\194\183 ")) or ""
  if hint and U.Width(hint, T.small) <= far - at then
    local both = more ~= "" and hint .. " " .. more or hint
    if U.Width(both, T.small) <= far - at then more = both elseif not noted then more = hint end  -- never instead of a note
  end
  -- a card with a wish list has the slot's row free behind the slot: a note that does not fit behind the state stands there whole,
  -- and so does the list's choice when the note has its place. Nothing moves
  if own and noted and more ~= "" and U.Width(more, T.small) > far - at then aside, more = more:gsub("^\194\183 ", ""), "" end
  if aside then
    local both = slotted ~= "" and slotted .. " \194\183 " .. aside or aside
    w.slot:SetText(fit(U.Width(both, T.small) <= room and both or aside, room, T.small))
  end
  if more ~= "" and far - at > 30 then
    w.rest:ClearAllPoints()
    w.rest:SetPoint("TOPLEFT", at, y)
    w.rest:SetText(fit(more, far - at, T.small))
    w.rest:Show()
  end
  if vote.closed and vote.winner then
    local wide = POP - 2 * T.pad - (s and w.keep.need + T.gap or 0)
    local one, two, three = outcome(vote, wide)
    w.line1:SetText(one)
    w.line2:SetText(two)
    w.line3:SetText(three)
    w.line1:Show()
    w.line2:Show()
    w.line3:Show()
    if s then
      w.keep:Show()
      U.Able(w.keep, nil, s.keep)
      if not s.keep then watchShut() end
    end
    return
  end
  if s then
    w.keep:Show()
    U.Able(w.keep, nil, s.keep)
    if not s.keep then watchShut() end
  end
  local barred = V.Barred(vote)
  local state_ = (barred and "b" or "") .. (vote.asked and "a" or "")
  if w.of == vote and w.state ~= state_ then w.ready = GetTime() + 0.5 end  -- other buttons now stand under the mouse
  w.of, w.state = vote, state_
  local asking = barred and vote.reply ~= "no" and not vote.winner
  local n = barred and (asking and 2 or 1) or #vote.tiers + 1
  local edge, gap = 6, 4  -- five answers across 440 with their words whole
  local wide = math.floor((POP - 2 * edge - (n - 1) * gap) / n)
  if barred then wide = math.floor((POP - 2 * edge - gap) / 2) end
  local bx = edge
  for i, b in ipairs(w.tiers) do
    local tier = vote.tiers[i]
    local pass = i == #vote.tiers + 1
    if tier and not barred or pass then
      b.key = pass and "pass" or tier.key
      b:SetText(fit(pass and "Pass" or tier.label, wide - 6, T.body))
      b.cost:SetText(pass and "" or myCost(vote, tier) .. " GP")
      b:SetSize(wide, 40)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", bx, -44 - off)
      bx = bx + wide + gap
      local why = vote.closed and "The vote is closed" or V.Locked() and V.LOCK or nil
      b.looks = press and T.alarm or T.button
      U.Able(b, why, vote.mine == b.key)
      if tick and vote.mine == b.key then  -- only with the word "sent" above it
        -- beside the word where there is room, else in the corner: the word stays where it was
        b.tick:ClearAllPoints()
        if U.Width(b:GetText(), T.body) + 30 <= wide then
          b.tick:SetPoint("RIGHT", b.label, "LEFT", -2, 0)
        else
          b.tick:SetPoint("TOPLEFT", 2, -2)
        end
        b.tick:Show()
      end
      b:Show()
    end
  end
  if asking then
    w.ask:SetSize(wide, 40)
    w.ask:ClearAllPoints()
    w.ask:SetPoint("TOPLEFT", bx, -44 - off)
    U.Able(w.ask, vote.asked and "Asked already" or V.Locked() and V.LOCK or nil)
    w.ask:Show()
  end
end

-- "C": what this character's own list says for the item, to the loot master just before the first answer (again only for another list)
function V.SendChoice(vote)
  if vote.from == V.Me() or L.Sole(vote.tiers[1].key) then return end
  local list = V.MyWish()
  if not list or vote.cAt == list.at then return end
  vote.cAt = list.at
  V.Send(V.WISH, ("C %s %d %s"):format(vote.id, list.at, list.items[vote.item] or "x"), "WHISPER", vote.sender)
end

function V.Answer(vote, tier)
  if vote.closed or vote.out then return end
  vote.mine, vote.sent, vote.nr = tier, nil, (vote.nr or 0) + 1
  if vote.from == V.Me() then
    U.Try(V.master, "Answered", vote.id, vote.from, tier)
    vote.sent = true
  else
    local nr = vote.nr
    U.Try(V, "SendChoice", vote)
    V.Send(VOTE, "A " .. vote.id .. " " .. tier, "WHISPER", vote.sender, nil, nil, function()
      if vote.nr ~= nr then return end  -- an earlier answer: the newest one still waits
      vote.sent = true
      V.PaintVotes()
    end)
  end
  V.PaintVotes()
end

-- a click on a card that has just come under the mouse, where the line of a vote that left stood, does nothing
local function ready(w) return GetTime() >= (w.ready or 0) end

-- the game's own green tick, as a picture: not every font has the sign
local function tickMark(parent)
  local t = parent:CreateTexture(nil, "OVERLAY")
  t:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
  t:SetSize(12, 12)
  t:Hide()
  return t
end

local function card(i)
  if pops[i] then return pops[i] end
  local w = CreateFrame("Frame", "SlowPatrolVote" .. i, vw.list)
  w:SetSize(POP, CARD)
  w:SetPoint("TOPLEFT", 0, -(i - 1) * CARD)
  local x = T.pad + 40
  w.item = U.Text(w, T.body, T.head, false, true)
  w.item:SetPoint("TOPLEFT", x, -6)
  w.slot = U.Text(w, T.small, T.label)
  w.slot:SetPoint("TOPLEFT", x, -24)
  w.answer = U.Text(w, T.small, T.label)
  w.icon = w:CreateTexture(nil, "ARTWORK")
  w.icon:SetPoint("TOPLEFT", T.pad, -6)
  w.icon:SetSize(32, 32)
  -- the icon and the name are the item: hover for its tooltip, click to link it or try it on as anywhere in the game
  w.hover = CreateFrame("Button", nil, w)
  w.hover:SetPoint("TOPLEFT", T.pad, -4)
  w.hover:SetSize(POP - 2 * T.pad - TIMEW - T.gap, 36)
  local function link() return not V.fake and has(C_Item, "GetItemInfo") and main.plain((select(2, C_Item.GetItemInfo(w.vote.item)))) or nil end
  U.On(w.hover, "OnEnter", function(self)
    U.Tip(self)
    if V.fake then GameTooltip:SetText(V.ItemName(w.vote.item)) else GameTooltip:SetHyperlink(link() or "item:" .. w.vote.item) end
    GameTooltip:Show()
  end)
  U.On(w.hover, "OnLeave", function() GameTooltip:Hide() end)
  U.On(w.hover, "OnClick", function()
    local l = link()
    if l and type(HandleModifiedItemClick) == "function" then HandleModifiedItemClick(l) end
  end)
  w.time = U.Text(w, T.body, T.head)
  w.time:SetPoint("TOPLEFT", POP - T.pad - TIMEW, -6)
  w.time:SetSize(TIMEW, 16)
  w.time:SetJustifyH("RIGHT")
  w.under = U.Text(w, T.small, T.why)
  w.under:SetPoint("TOPLEFT", POP - T.pad - TIMEW, -24)
  w.under:SetSize(TIMEW, 14)
  w.under:SetJustifyH("RIGHT")
  w.tiers = {}
  for k = 1, 9 do
    local b = U.Button(w, "-", function(self)
      if not ready(w) then return end
      if not w.vote.out then w.vote.auto = nil end  -- from here on the answer is this player's own; left out, it stays the filter's pass
      w.vote.added = nil  -- a press of one's own replaces what the loot master added: the line says this one
      V.Answer(w.vote, self.key)
    end)
    b.label:ClearAllPoints()
    b.label:SetPoint("CENTER", 0, 8)
    b.cost = U.Text(b, T.small, T.why)
    b.cost:SetPoint("CENTER", 0, -10)
    b.tick = tickMark(b)
    w.tiers[k] = b
  end
  w.tick = tickMark(w)
  w.rest = U.Text(w, T.small, T.text)
  -- the card's own edge, amber while this player has not answered
  w.edge = {}
  for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
    local edge = U.Solid(w, T.amber, "OVERLAY")
    edge:SetPoint(side[1])
    edge:SetPoint(side[2])
    if i > 2 then edge:SetWidth(1) else edge:SetHeight(1) end
    edge:Hide()
    w.edge[i] = edge
  end
  w.ask = U.Button(w, "This is incorrect", function() if ready(w) then V.Ask(w.vote) end end)
  w.ask.label:ClearAllPoints()
  w.ask.label:SetPoint("CENTER", 0, 8)
  local small = U.Text(w.ask, T.small, T.why)
  small:SetPoint("CENTER", 0, -10)
  small:SetText("ask the loot master")
  w.line1 = U.Text(w, T.small, T.text)
  w.line1:SetPoint("TOPLEFT", T.pad, -46)
  w.line2 = U.Text(w, T.small, T.label)
  w.line2:SetPoint("TOPLEFT", T.pad, -66)
  w.line3 = U.Text(w, T.small, T.label)
  w.line3:SetPoint("TOPLEFT", T.pad, -82)
  w.keep = U.Button(w, "Keep", function()
    local s = w.vote and shut[w.vote]
    if not s then return end
    s.keep = true
    render()
  end, { high = 26 })
  w.gone = U.Text(w, T.small, T.label)
  w.gone:SetPoint("TOPLEFT", T.pad, -42)
  w.track = U.Solid(w, T.rule)
  w.track:SetPoint("TOPLEFT", 0, -96)
  w.track:SetSize(POP, 4)
  w.fill = U.Solid(w, T.accent, "OVERLAY")
  w.fill:SetPoint("TOPLEFT", 0, -96)
  w.fill:SetSize(1, 4)
  w.parts = { w.item, w.slot, w.answer, w.icon, w.hover, w.time, w.under, w.ask, w.line1, w.line2, w.line3, w.keep, w.gone, w.track, w.fill }
  pops[i] = w
  return w
end

-- the window grows and shrinks at its lower end only: held by its top left corner, whatever a drag or an old saved place made of it
local function topLeft()
  local x, y = vw:GetLeft(), vw:GetTop()
  if x and y then
    vw:ClearAllPoints()
    vw:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
  end
end

local function closeVotes()
  for i = 1, count do
    pops[i].vote, pops[i].words, pops[i].ready = nil, nil, nil
    pops[i]:Hide()
  end
  count = 0
  if vw then vw:Hide() end
end

local function window_()
  if vw then return vw end
  vw = V.Window("SlowPatrolVotes", "lootVote1", "FULLSCREEN", 40, -100, "TOPLEFT", false)  -- where the first pop-up of 1.0 stood
  vw.head:SetText("Votes")
  vw.sub:ClearAllPoints()
  vw.sub:SetPoint("TOPLEFT", T.pad + U.Width("Votes", T.title, true) + 10, -13)
  U.Font(vw.sub, T.small)
  vw.still = true  -- growing does not move it off another window: nothing jumps
  local hint  -- the cross empties the window first: what to say is noted before
  vw.shut = function()
    hint = nil
    for i = 1, count do
      if pops[i].vote and not pops[i].vote.closed then hint = "/sp vote" end
    end
    closeVotes()
  end
  vw.again = function() return hint end
  vw.scroll = U.Scroll(vw)
  vw.scroll:SetPoint("TOPLEFT", 0, -HEAD)
  vw.list = CreateFrame("Frame", nil, vw.scroll)
  vw.list:SetSize(POP, CARD)
  vw.scroll:SetScrollChild(vw.list)
  vw.foot = U.Text(vw, T.small, T.label)
  vw.foot:SetPoint("BOTTOMLEFT", T.pad, 6)
  return vw
end

function render()
  if count == 0 then return closeVotes() end
  local high_ = CARD + (U.Try(V, "MyWish") and 16 or 0)
  for i = 1, count do
    pops[i]:SetSize(POP, high_)
    pops[i]:SetPoint("TOPLEFT", 0, -(i - 1) * high_)
    paintCard(pops[i])
  end
  local open, unanswered = 0, 0
  for i = 1, count do
    local v = pops[i].vote
    if v and not v.closed then
      open = open + 1
      if not (v.mine or v.added or V.Barred(v)) then unanswered = unanswered + 1 end
    end
  end
  local words = {}
  if open > 0 then words[#words + 1] = open .. (V.Locked() and " paused" or " open") end
  if unanswered > 0 then words[#words + 1] = unanswered .. " not answered" end
  local _, _, pr = L.Of(V.Standings(), V.Me(), V.Settings().base, V.Settings().alts)
  words[#words + 1] = V.Late() and "your priority: " .. V.Late() or ("your priority %.2f"):format(pr)
  local room = POP - U.Width("Votes", T.title, true) - T.pad - 50 - (V.testing and U.Width("Tutorial \194\183 ", T.small) or 0)
  while #words > 1 and U.Width(table.concat(words, " \194\183 "), T.small) > room do table.remove(words, 1) end  -- the priority stays
  V.Title(vw, U.Fit(table.concat(words, " \194\183 "), room, T.small))
  vw.foot:SetText(V.Locked() and "! Boss fight: votes are paused and go on after it." or "\195\151 hides this window. /sp vote brings it back.")
  U.Ink(vw.foot, V.Locked() and T.amber or T.label)
  local top = vw:GetTop()
  local most = math.max(1, math.min(MOST, top and math.floor((top - HEAD - FOOT) / high_) or MOST))
  local high = high_ * math.min(count, most)
  vw.list:SetSize(POP, high_ * count)
  vw.scroll:SetSize(POP, high)
  topLeft()
  vw:SetSize(POP + (count > most and BAR or 0), HEAD + high + FOOT)
end

-- places whose vote left are closed up; never while the mouse is over the window
local function compact()
  local held = {}
  for i = 1, count do
    if pops[i].vote then held[#held + 1] = pops[i].vote end
  end
  for i = 1, count do
    pops[i].vote, pops[i].words, pops[i].ready = held[i], nil, nil
    if not held[i] then pops[i]:Hide() end
  end
  count = #held
end

function closer()
  closing = false
  local waiting, changed, empty = false, false, false
  for i = 1, count do
    local w = pops[i]
    local vote = w.vote
    local s = vote and mayShut(vote)
    if s and not s.keep then
      local mine = vote.winner and vote.winner.name == V.Me() and U.Try(V.hand, "WonShown")
      if (mine or GetTime() >= s.at) and not w:IsMouseOver() then
        w.words = V.ItemName(vote.item) .. (vote.winner and " went to " .. V.Color(vote.winner.name) .. "." or ": vote over.")
        w.vote, changed = nil, true
      else
        paintTime(w)
        waiting = true
      end
    end
    empty = empty or not w.vote
  end
  if empty then
    if vw:IsMouseOver() then waiting = true else compact() changed = true end
  end
  if changed then render() end
  if waiting then watchShut() end
end

-- a vote this player's request still waits on
local function waits(vote) return vote.asked and not vote.winner and vote.reply == nil end

-- the vote's card: the one it has, else the first empty place, else one below
local function put(vote)
  local free
  for i = 1, count do
    if pops[i].vote == vote then return pops[i] end
    free = free or not pops[i].vote and i
  end
  if not free then
    count = count + 1
    free = count
  end
  local w = card(free)
  if w.words and vw:IsShown() and vw:IsMouseOver() then w.ready = GetTime() + 0.5 end
  w.vote, w.words = vote, nil
  w:Show()
  return w
end

local function show(vote)
  window_()
  local opening = not vw:IsShown()
  if opening then  -- it comes back with every vote that is still open, in the order they came
    closeVotes()
    for _, v in ipairs(V.votes) do
      if (v == vote or not v.closed or waits(v)) then put(v) end
    end
  end
  local w = put(vote)
  render()
  if opening then
    vw:Show()
    for i = 1, count do pops[i].ready = pops[i].vote.from == V.Me() and GetTime() + 0.5 or pops[i].ready end  -- the second click of a double click on Put up answers nothing
    render()  -- now that it has its place: how many cards fit under it
  end
  return w
end

function V.PaintVotes()
  if vw and vw:IsShown() then render() end
  if V.master and V.master.Shown and V.master.Shown() then V.master.Draw() end
end

-- for the tour (LootTest.lua): the vote of that number, its card shown again, and what its ring goes round
function V.Mine(id)
  for _, vote in ipairs(V.votes) do
    if vote.id == id then return vote end
  end
end
V.ShowVote = show

function V.Part(vote, what)
  if what == "me" then
    if not (board and board:IsShown()) then return end
    for _, r in ipairs(board.rows) do
      if r.back:IsShown() then return { r.back }, board, true end
    end
    return
  end
  if not (vw and vw:IsShown()) then return end
  for i = 1, count do
    local w = pops[i]
    if w.vote == vote then
      if what == "results" then return { w.line1, w.line2, w.line3 }, w, true end
      local out = {}
      for _, b in ipairs(w.tiers) do
        if b:IsShown() then out[#out + 1] = b end
      end
      return out, w
    end
  end
end

-- while a vote this player sees is open: /sp test then does not start
function V.Open()
  for _, vote in ipairs(V.votes) do
    if not vote.closed then return true end
  end
  return false
end

V.CloseVotes = closeVotes

-- /sp vote: the votes still open, again
function V.Reopen()
  for _, vote in ipairs(V.votes) do
    if not vote.closed or waits(vote) then show(vote) end
  end
end

local AGAIN = 20  -- seconds left at which a vote without your answer comes back
local function tick()
  local open = false
  for _, vote in ipairs(V.votes) do
    if not vote.closed then
      open = true
      V.Hold(vote)
      if left(vote) == 0 then vote.closed = true V.PaintVotes() end
      if not vote.again and vote.secs > AGAIN and left(vote) <= AGAIN and not V.testing and not V.Locked() then
        vote.again = true
        if not (vote.closed or vote.mine or vote.out or vote.asked) then  -- closed by accident, or not seen: once more, never an answer for you
          local w = show(vote)
          if w then
            if vw.Raise then vw:Raise() end
            U.Flash(w, 6)
          end
        end
      end
    end
  end
  if vw and vw:IsShown() then
    for i = 1, count do
      if pops[i].vote then paintTime(pops[i]) end
    end
  end
  ticking = open
  if open then C_Timer.After(1, tick) end
end

local function find(id, from)
  for _, vote in ipairs(V.votes) do
    if vote.id == id and vote.from == from then return vote end
  end
end

-- ---------------------------------------------------------------- sound, passing by itself, the price on a tooltip

function V.Chime() return U.Sound("vote") end

-- true only when the item's own "Classes:" line names classes and yours is none of them. Armour and weapon skills can be trained later,
-- and the game's red text also stands for a level or a reputation: none of those is "never"
function V.Never(item) return V.Excludes(item, main.plain(select(2, UnitClass("player")))) end

-- On unless this player typed /sp autopass off: a new vote for such an item is answered Pass. With a loot master who handles checks
-- (V.Apply) that leaves the player out; with an older one the buttons stay usable
function V.AutoPass(vote)
  if not (vote.try and SlowPatrolDB.autopass ~= false) or vote.closed or vote.mine or vote.let or vote.check and vote.check.never
    or not V.Never(vote.item) then return end
  vote.auto = true
  V.Answer(vote, "pass")
end

-- /sp sound, /sp autopass; value: "on", "off" or "" for the other one
function V.Option(key, value)
  local on
  if key == "sound" then on = SlowPatrolDB.sound ~= false else on = SlowPatrolDB.autopass ~= false end
  if value == "on" then on = true elseif value == "off" then on = false elseif value == "" then on = not on end
  SlowPatrolDB[key] = on
  if key == "sound" then
    local heard = on and V.Chime()  -- you hear at once what you switched on
    return print("SlowPatrol: the sound for a new vote is " .. (not on and "off."
      or heard == "other" and "on, but the game did not play the addon's own sound: this was one of the game's."
      or heard and "on: this is it." or "on, but the game did not play it. Is the game's sound on?"))
  end
  if not on then return print("SlowPatrol: auto-pass is off.") end
  if not has(C_TooltipInfo, "GetHyperlink") then
    return print("SlowPatrol: auto-pass is on, but not possible in this game version: C_TooltipInfo.GetHyperlink is missing.")
  end
  print("SlowPatrol: auto-pass is on: a vote for an item the game lists for other classes only is answered Pass for you.")
end

-- "GP: 100 BiS, 50 Major, ..." on the tooltip of an epic with a price; a hunter sees the hunter's price
local function priceLine(tooltip, id)
  if not V.InGuild() or not has(C_Item, "GetItemInfo") or (main.plain((select(3, C_Item.GetItemInfo(id)))) or 0) < 4 then return end
  local set = V.Settings()
  local price = L.Price(set, id, V.EquipLoc(id), main.plain(select(2, UnitClass("player"))))
  if not price then return end
  local words = {}
  for i, t in ipairs(set.tiers) do words[i] = L.Cost(price, t.pct) .. " " .. t.label end
  tooltip:AddLine("GP: " .. table.concat(words, ", "), 1, 0.82, 0)
end

function V.PriceLine(tooltip, data)
  if not db or tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip or tooltip:IsForbidden() then return end
  local id = main.plain(data) and main.plain(data.id)
  if type(id) ~= "number" then return end
  priceLine(tooltip, id)
  local list = U.Try(V, "MyWish")
  local word = list and list.items[id] and U.Try(V, "WishWord", list.items[id], V.Settings().tiers)
  if word then tooltip:AddLine("Wish list: " .. word, 1, 1, 1) end
end

-- ---------------------------------------------------------------- who has the addon

local answering

local function ownVersion()
  if not has(C_AddOns, "GetAddOnMetadata") then return "?" end
  local ok, v = pcall(C_AddOns.GetAddOnMetadata, "SlowPatrolRaidTools", "Version")
  v = ok and main.plain(v)
  return type(v) == "string" and v:match("^%S+$") or "?"
end
V.Version = ownVersion
function V.Shared() return main end  -- what SlowPatrol.lua shares, for Check.lua

-- "Q v" and "A <version>" on the hidden raid channel ("Q" alone is LootHand.lua's own question); it passes them on. A pug cannot tell who is an officer, so anyone in the
-- raid is answered
function V.Who(text, channel, sender)
  local from = db and channel == "RAID" and V.Resolve(sender, V.Group())
  if not from or from == V.Me() then return end
  if text == "Q v" then
    if answering then return end
    answering = true
    local function answer()
      answering = false
      V.Send(V.HAND, "A " .. ownVersion(), "RAID", nil, "whoA")
    end
    C_Timer.After(math.random() * 3, function() U.Try({ go = answer }, "go") end)  -- not all of the raid at once
  else
    local v = text:match("^A (%S+)$")
    if v then U.Try(ns.Check, "Answer", from, v) end
  end
end

-- /sp who: the officers' window "Addon check" (Check.lua)
function V.AskWho()
  if not V.InRaid() then return print("SlowPatrol: you are not in a raid group") end
  U.Try(ns.Check, "Open")
end

-- who has the addon: any message of ours says so, and who was asked once and said nothing has not. Raid chat says only what they need
local talks, asked = {}, {}
local OURS = { SlowPatrol = true, [RECORD] = true, [VOTE] = true, [V.HAND] = true, [V.NIGHT] = true, [V.WISH] = true }
function V.Heard(prefix, sender)
  prefix, sender = main.plain(prefix), main.plain(sender)
  if not OURS[prefix] or type(sender) ~= "string" or talks[sender] then return end
  local name = V.Resolve(sender, V.Group())
  if name then talks[sender], talks[name] = true, true end
end

function V.HasAddon(name) return talks[name] and true or false end

-- -> the guild members here without the addon, the pugs (they roll, addon or not), and who was never asked
function V.Without()
  if V.fake then return { "" }, { "" }, {} end
  local out, pugs, new, guild, me = {}, {}, {}, V.Guild(), V.Me()
  for _, unit in ipairs(main.groupUnits()) do
    local name = main.unitName(unit) or ""  -- a name the game hides: not known, so it counts
    if name ~= me and main.plain(UnitIsConnected(unit)) ~= false then
      if guild and name ~= "" and not guild[name] then pugs[#pugs + 1] = name
      elseif not talks[name] then
        out[#out + 1] = name
        if name ~= "" and not asked[name] then new[#new + 1] = name end
      end
    end
  end
  return out, pugs, new
end

-- true: asked just now, the answers are here within five seconds
function V.AskNew()
  local _, _, new = V.Without()
  if #new == 0 then return false end
  for _, name in ipairs(new) do asked[name] = true end
  V.Send(V.HAND, "Q v", "RAID", nil, "whoQ")
  return true
end

-- to the loot master: by whisper, or straight when that is this player
local function tell(vote, text, what, ...)
  if vote.from == V.Me() then U.Try(V.master, what, vote.id, V.Me(), ...)
  else V.Send(VOTE, text, "WHISPER", vote.sender, text:sub(1, 1) .. vote.id) end
end

-- a vote opened by `from`: the message, or the loot master's own. Announced again (the loot master was away for a moment): the pop-up
-- comes back, and an answer given in between is sent again
function V.Opened(vote, from, sender)
  if not V.InGuild() then return end
  local old = find(vote.id, from)
  if old and old.winner then return end
  if old then
    old.closed, old.rows, old.secs, old.went, old.dropped = nil, nil, vote.secs, nil, nil
    shut[old], old.again = nil, nil
    vote = old
  else
    V.votes[#V.votes + 1] = vote
    if #V.votes > 20 then table.remove(V.votes, 1) end
    vote.try = SlowPatrolDB.autopass ~= false
    vote.at = V.Now()  -- when this player first saw it: the end moves during a lock
  end
  vote.from, vote.sender, vote.ends, vote.till = from, sender, GetTime() + vote.secs, V.Now() + vote.secs
  vote.check = vote.check or U.Try(V, "Judge", vote.item)  -- made once, when the vote opens
  if old then old.cAt = nil end  -- the loot master may have lost it too
  if old and old.mine then V.Answer(old, old.mine) end
  if old and old.asked and waits(old) then tell(old, "Q " .. old.id, "Asked") end
  show(vote)
  if not ticking then ticking = true C_Timer.After(1, tick) end
  if not old then U.Try(V, "Chime") end  -- not for one announced again
  U.Try(V, "AutoPass", vote)
end

-- what the check found, once the loot master has said he can undo it
function V.Apply(vote)
  local c = vote.check
  if not (vote.k and c) or vote.closed or vote.let then return end
  local code = c.code
  if L.LEFT[code] then
    vote.out, vote.auto, vote.mine = code, true, "pass"
    if vote.from == V.Me() then U.Try(V.master, "Answered", vote.id, vote.from, "pass")
    else
      U.Try(V, "SendChoice", vote)
      V.Send(VOTE, "A " .. vote.id .. " pass", "WHISPER", vote.sender)
    end
  end
  if vote.tiers[1].key == "need" or code == "off" or L.LEFT[code] then
    tell(vote, ("S %s %s %s"):format(vote.id, code or "unknown", tostring(c.have or "-")), "Checked", code or "unknown", c.have)
  end
  V.PaintVotes()
end

-- "K": the loot master handles checks
function V.Checks(id, from)
  local vote = find(id, from)
  if not vote then return end
  vote.k = true
  vote.check = vote.check or V.Judge(vote.item)
  V.Apply(vote)
  V.PaintVotes()
end

-- the item's text may only now be there
function V.Look(vote)
  if vote.closed or vote.out or vote.let or vote.mine and not vote.auto then return end
  vote.check = V.Judge(vote.item)
  V.Apply(vote)
end

function V.Ask(vote)
  if not V.Barred(vote) or vote.asked or vote.winner then return end
  vote.asked = true
  tell(vote, "Q " .. vote.id, "Asked")
  V.PaintVotes()
end

-- "U <vote> <name|*> [<tier>|no]": this player may answer, was added with that answer, or was not
function V.Unlock(id, from, rest)
  local vote = find(id, from)
  if not vote then return end
  local me = V.Me()
  local mine, word = rest == "*" or V.Resolve(rest, { [me] = true }) ~= nil, nil
  if not mine then
    local name, last = rest:match("^(.+) ([%w_]+)$")
    if not (name and V.Resolve(name, { [me] = true })) then return end
    mine, word = true, last
  end
  if word == "no" then
    vote.reply = "no"
  else
    vote.let = true
    if vote.out then
      vote.out = nil
      if vote.auto then vote.mine, vote.auto = nil, nil end
    end
    if word then vote.mine, vote.added, vote.auto, vote.reply = word, word, nil, "added" end
  end
  if word then show(vote) else V.PaintVotes() end
end

function V.Closed(id, from)
  local vote = find(id, from)
  if vote then vote.closed = true V.PaintVotes() end
end

-- how many have answered, for the loot master's own copy: his messages do not come back to him
function V.Count(id, from, n, of)
  local vote = find(id, from)
  if vote then vote.count, vote.of = n, of end
end

function V.Results(id, from, rows, first)
  local vote = find(id, from)
  if not vote then return end
  if first or not vote.rows then vote.rows = {} end
  for _, r in ipairs(rows) do
    local at
    for i, old in ipairs(vote.rows) do
      if old.name == r.name then at = i end
    end
    vote.rows[at or #vote.rows + 1] = r
  end
  V.PaintVotes()
end

-- an officer holds the item for the disenchanter or the bank: the closed vote nobody won says so, also after the hand-over
function V.Went(item, how)
  for i = #V.votes, 1, -1 do
    local v = V.votes[i]
    if v.item == item and v.closed and not v.winner then
      v.went = how
      U.Try(V.hub, "Paint")
      return
    end
  end
end

-- told: "<won> <lost>" of the deciding reroll, or "-": an officer picked among equal first rolls
function V.Reroll(id, from, told)
  local vote = find(id, from)
  local won, lost = told:match("^(%d+) (%d+)$")
  if vote then vote.reroll = won and { tonumber(won), tonumber(lost) } or false end
end

function V.Won(id, from, name, tier, gp)
  local vote = find(id, from)
  if vote then vote.winner = { name = name, tier = tier, gp = gp } V.PaintVotes() end
end

-- a vote that is running and never came in here (a loading screen, a guild list not read yet): ask its loot master for it, at most every 5 s
local missed = {}
local function miss(id, from)
  if find(id, from) or not V.Officer(from) or GetTime() - (missed[id] or -5) < 5 then return end
  missed[id] = GetTime()
  V.Send(VOTE, "M " .. id, "WHISPER", from)
end

local sentBack = {}  -- sentBack[loot master]: what another raider has already sent back to them

-- "L <seconds>": a loot master asks which votes of theirs this player still holds, their game may have crashed. Not all of the raid
-- answers at once, and what one has sent the others leave out: a copy that says something else still goes.
-- "B <age> <loot master>;<O ...>": the vote runs. "D <age> <loot master>;<id> <item> <winner or ->": it is over, never again
local function copy(vote)  -- what a copy says, without the time that was left
  return L.OpenMessage({ id = vote.id, item = vote.item, secs = 0, price = vote.price, tiers = vote.tiers })
end

local function holding(asker, far)
  sentBack[asker] = {}
  C_Timer.After(0.5 + math.random() * 4.5, function()
    if V.testing then return end
    for _, vote in ipairs(V.votes) do
      local age = V.Now() - (vote.at or vote.till - vote.secs)
      if vote.from == asker and age <= far then
        local over = vote.winner or vote.went or vote.dropped
        local head = ("%s %d %s;"):format(over and "D" or "B", math.max(0, age), asker)
        local body = over and ("%s %d %s"):format(vote.id, vote.item, vote.winner and vote.winner.name or "-") or L.OpenMessage(vote)
        local what = over and "D" .. vote.id or copy(vote)
        if not over and #head + #body > 255 then  -- the vote filled its message: the copy goes without tiers, "-" in their place
          body = ("O %s %d %d %d -"):format(vote.id, vote.item, vote.secs, vote.price)
          what = body
        end
        if not sentBack[asker][what] then V.Send(VOTE, head .. body, "RAID", nil, "B" .. vote.id) end
      end
    end
  end)
end

local function voteMessage(text, channel, sender)
  if not V.InGuild() then return end
  local me = V.Me()
  local kind, version = text:match("^V([?!]) (%S+)$")  -- is a newer version out (Check.lua)
  if kind then
    local from = channel == "GUILD" and V.Resolve(sender, V.Guild())
    if from and from ~= me then U.Try(ns.Check, "Version", kind, version, from) end
    return
  end
  local open = L.ReadOpen(text)
  if open then
    local from = V.Resolve(sender, V.Guild())
    if (channel == "RAID" or channel == "WHISPER" and missed[open.id]) and from and from ~= me and V.Officer(from) then
      if V.testing then V.test.Stop(false, "a vote came in", true) end  -- the real one goes first
      V.Opened(open, from, sender)
    end
    return
  end
  local from = V.Resolve(sender, V.Group())
  if not from or from == me then return end
  local far = text:match("^L (%d+)$")
  if far then
    if channel == "RAID" and V.Officer(from) then holding(from, tonumber(far)) end
    return
  end
  local age, master, body = text:match("^B (%d+) ([^;]+);(.+)$")
  if age then
    local bare = body:match("^(O %S+ %d+ %d+ %d+) %-$")
    local held = channel == "RAID" and L.ReadOpen(bare and bare .. " x:x:0:roll" or body)
    if held then
      if bare then held.tiers = nil end
      if sentBack[master] then sentBack[master][bare and body or copy(held)] = true end
      if master == me then U.Try(V.master, "Back", held, tonumber(age)) end
    end
    return
  end
  local past, whose, over, item, winner = text:match("^D (%d+) ([^;]+);(%S+) (%d+) (.+)$")
  if past then
    if channel ~= "RAID" then return end
    if sentBack[whose] then sentBack[whose]["D" .. over] = true end
    if whose == me then U.Try(V.master, "Done", over, tonumber(item), winner ~= "-" and winner or nil, tonumber(past)) end
    return
  end
  local off = text:match("^X (%S+)$")  -- the loot master took the vote off the list, or put the item up anew
  if off then
    local vote = channel == "RAID" and find(off, from)
    if vote then vote.dropped = true end
    return
  end
  local id, tier = text:match("^A (%S+) ([%w_]+)$")
  if id then
    if channel == "WHISPER" then U.Try(V.master, "Answered", id, from, tier, sender) end
    return
  end
  local sid, code, have = text:match("^S (%S+) (%a+) (%S+)$")
  if sid then
    if channel == "WHISPER" then U.Try(V.master, "Checked", sid, from, code, tonumber(have), sender) end
    return
  end
  local qid = text:match("^Q (%S+)$")
  if qid then
    if channel == "WHISPER" then U.Try(V.master, "Asked", qid, from, sender) end
    return
  end
  local mid = text:match("^M (%S+)$")
  if mid then
    if channel == "WHISPER" then U.Try(V.master, "Missed", mid, from, sender) end
    return
  end
  -- everything else only from whoever opened that vote
  local roll, range = text:match("^T (%S+) (%d+)$")
  if roll then
    local vote = channel == "WHISPER" and find(roll, from)
    range = tonumber(range)
    if vote and (range == 100 or range == 99) then V.Dice(range) end
    return
  end
  local kid = text:match("^K (%S+) 1$")
  if channel ~= "RAID" and not (kid and missed[kid]) then return end
  if kid then return V.Checks(kid, from) end
  local uid, rest = text:match("^U (%S+) (.+)$")
  if uid then return V.Unlock(uid, from, rest) end
  local closed = text:match("^C (%S+)$")
  if closed then return V.Closed(closed, from) end
  local rid, rows = L.ReadResult(text)
  if rid then return V.Results(rid, from, rows) end
  local yid, told = text:match("^Y (%S+) ([%d %-]+)$")
  if yid then return V.Reroll(yid, from, told) end
  local wid, winner, wtier, gp = text:match("^W (%S+) (.+) ([%w_]+) (%d+)$")
  if wid then return V.Won(wid, from, winner, wtier, tonumber(gp)) end
  local nid, n, of = text:match("^N (%S+) (%d+) (%d+)$")
  local vote = nid and find(nid, from)
  if nid and not vote then miss(nid, from) end
  if vote then vote.count, vote.of = tonumber(n), tonumber(of) end
end

-- CHAT_MSG_ADDON
function V.Message(prefix, text, channel, sender)
  prefix, text, channel, sender = main.plain(prefix), main.plain(text), main.plain(channel), main.plain(sender)
  if not db or type(text) ~= "string" or type(sender) ~= "string" then return end
  local function read()
    if prefix == RECORD then record(text, channel, sender) elseif prefix == VOTE then voteMessage(text, channel, sender)
    elseif prefix == V.HAND then
      U.Try(V.hand, "Message", text, channel, sender)
      U.Try(V, "PaintVotes")  -- "<name> has it" on the winner's pop-up comes after the win
    elseif prefix == V.NIGHT then U.Try(V.night, "Message", text, channel, sender)
    elseif prefix == V.WISH then
      local at, letter, id
      id, at, letter = text:match("^C (%S+) (%d+) ([bmnox])$")
      if not id then U.Try(ns.WishSync, "Message", text, channel, sender)
      elseif channel == "WHISPER" then U.Try(V.master, "Choice", id, V.Resolve(sender, V.Group()), tonumber(at), letter) end
    end
  end
  if prefix ~= RECORD and prefix ~= VOTE and prefix ~= V.NIGHT and prefix ~= V.HAND and prefix ~= V.WISH then return end
  if V.testing then V.test.Real(read) else read() end
end

-- ---------------------------------------------------------------- standings

local site, siteAt  -- the helper's file: waiting to be read, and the time of the one that was
local WIDE, TALL = 460, 520

local function when(t) return t and (date("%d %b %H:%M", t):gsub("^0", "")) end

function V.Status()
  local at = when(L.Newest(db.entries))
  if not at then return "No points recorded yet. They come from an officer's addon or the website's text.", T.why end
  if #L.Missing(L.Frontier(db.entries), theirs) > 0 then return "! Behind, catching up as of " .. at, T.amber end
  if not heard and V.Officer(V.Me()) then return "Your own copy, as of " .. at, T.why end  -- an officer is the source: no other one has to be online
  if not heard then return "! Not checked with an officer yet, as of " .. at, T.amber end
  return "Current as of " .. at, T.green
end

-- the four columns share the extra width, the headers with them
local COLUMNS = { { "Name", 6, 200 }, { "EP", 214, 60 }, { "GP", 282, 60 }, { "PR", 350, 60 } }
local wider = 0  -- how much wider than at first
local function placeRow(r, i)
  r.back:SetSize(WIDE + wider - 46, T.row)
  for k, c in ipairs(COLUMNS) do
    r.cells[k]:SetPoint("TOPLEFT", c[2] + (k - 1) * wider / 4, -(i - 1) * T.row)
    r.cells[k]:SetSize(c[3] + wider / 4, T.row)
  end
end

local function lay(wide)
  wider = wide - WIDE
  for k, c in ipairs(COLUMNS) do
    board.heads[k]:SetPoint("TOPLEFT", T.pad + c[2] + (k - 1) * wider / 4, -44)
    board.heads[k]:SetSize(c[3] + wider / 4, 16)
  end
  for i, r in ipairs(board.rows) do placeRow(r, i) end
  board.list:SetWidth(wide - 46)
  board.status:SetSize(wide - 2 * T.pad - 30, 16)  -- the corner is the grip's
end

local function boardRow(i)
  if board.rows[i] then return board.rows[i] end
  local r = { back = U.Solid(board.list, T.current, "BACKGROUND"), cells = {} }
  r.back:SetPoint("TOPLEFT", 0, -(i - 1) * T.row)
  for k in ipairs(COLUMNS) do
    r.cells[k] = U.Text(board.list, T.body, T.white)
    if k > 1 then r.cells[k]:SetJustifyH("RIGHT") end
  end
  placeRow(r, i)
  board.rows[i] = r
  return r
end

function V.PaintStandings()
  if not (board and board:IsShown()) then return end
  V.Title(board, "Standings" .. (siteAt and " \194\183 site data of " .. date("%H:%M", siteAt) or ""))
  local list, me = L.Ranking(V.Standings()), L.Person(V.Settings().alts, V.Me())
  for i, p in ipairs(list) do
    local r = boardRow(i)
    r.cells[1]:SetText(V.Color(p.name) .. (p.name == me and "  (you)" or ""))
    r.cells[2]:SetText(tostring(p.ep))
    r.cells[3]:SetText(tostring(p.gp))
    r.cells[4]:SetText(("%.2f"):format(p.pr))
    for _, c in ipairs(r.cells) do c:Show() end
    if p.name == me then r.back:Show() else r.back:Hide() end
  end
  for i = #list + 1, #board.rows do
    board.rows[i].back:Hide()
    for _, c in ipairs(board.rows[i].cells) do c:Hide() end
  end
  board.list:SetHeight(math.max(1, #list) * T.row)
  local words, hex = V.Status()
  board.status:SetText(words)
  U.Ink(board.status, hex)
end

function V.StandingsShown() return board and board:IsShown() and true or false end

function V.ToggleStandings()
  if not V.InGuild() then return print("SlowPatrol: loot and standings are for guild members") end
  if not board then
    board = V.Window("SlowPatrolStandings", "lootStandings", "DIALOG", 120, -100)
    board:SetSize(WIDE, TALL)
    board.heads = {}
    for k, c in ipairs(COLUMNS) do
      local t = U.Text(board, T.small, T.label)
      if k > 1 then t:SetJustifyH("RIGHT") end
      t:SetText(c[1])
      board.heads[k] = t
    end
    local scroll = U.Scroll(board)
    scroll:SetPoint("TOPLEFT", T.pad, -64)
    scroll:SetPoint("BOTTOMRIGHT", -34, 40)
    board.list, board.rows = CreateFrame("Frame", nil, scroll), {}
    board.list:SetSize(WIDE - 46, T.row)
    scroll:SetScrollChild(board.list)
    board.status = U.Text(board, T.body, T.why)
    board.status:SetPoint("BOTTOMLEFT", T.pad, 14)
    U.Grip(board, { first = { WIDE, TALL }, least = { WIDE, 272 }, still = true, follow = lay,
      apply = function(wide, high)
        board:SetSize(wide, high)
        lay(wide)
      end })
  elseif board:IsShown() then
    return board:Hide()
  end
  board:Show()
  V.PaintStandings()
end

-- ---------------------------------------------------------------- the website's text

-- a saved list that is not whole counts as none: a broken one never stops a vote
local function sound(list)
  return type(list) == "table" and type(list.at) == "number" and type(list.items) == "table" and list or nil
end
V.Sound = sound

-- this player's own lists by character; a saved value that is none is replaced
local function ownLists()
  if type(SlowPatrolDB.wish) ~= "table" then SlowPatrolDB.wish = {} end
  return SlowPatrolDB.wish
end

-- An officer keeps the whole set of the newest text, a raider only their own line. SlowPatrolDB.wish holds own characters only
local function keepWishes(wish, made)
  local me = V.Me()
  if V.Officer(me) then
    local kept = V.Lists()  -- a damaged saved set counts as none, so the next text repairs it
    if not kept or made >= kept.v then
      local newer = not kept or made > kept.v
      db.wish = { v = made, lists = wish }
      if newer then U.Try(ns.WishSync, "NewSet") end
    end
    return
  end
  local mine, old = wish[me], type(SlowPatrolDB.wish) == "table" and sound(SlowPatrolDB.wish[me])
  if mine and not (old and old.at > mine.at) then
    ownLists()[me] = { at = mine.at, items = mine.items, from = "paste" }
  end
end

-- this character's list, the newer of the one pasted and the one in an officer's set; nil: none.
-- The tour and practice have only the pretend set, never your own pasted list
function V.MyWish()
  if not (db and ns.Wish) then return nil end
  local me = V.Me()
  local own = not V.testing and type(SlowPatrolDB.wish) == "table" and sound(SlowPatrolDB.wish[me])
  local set = V.Lists()
  local a, b = own or nil, set and sound(set.lists[me])
  if a and b then return a.at >= b.at and a or b end
  return a or b
end

-- the lists an officer holds (in the tour and practice: the pretend ones); nil: none
function V.Lists()
  local set = ns.Wish and db and db.wish
  return type(set) == "table" and type(set.v) == "number" and type(set.lists) == "table" and set or nil
end

-- one raider's list: the loot master's column takes it from here
function V.ListOf(name)
  local set = V.Lists()
  return set and sound(set.lists[name])
end

-- "Copy for the addon" of Your page -> what to say, and true when it was kept; nil: the text is something else
function V.JudgeWish(text, coded)  -- coded: it came as a code, the only way a list is taken
  if not (ns.Wish and db) then return nil end
  local name, list = ns.Wish.Paste(text)
  if name == nil then return nil end
  if not name then return false, "That is not a wish list." end
  if not coded then return false, "A wish list is taken only as the code: Copy for the addon on the website." end
  if name ~= V.Me() then return false, "This code is for " .. name .. ". Log in on that character." end
  return name, list
end

function V.PasteWish(text, coded)  -- -> what to say, and true when it was kept; nil: the text is something else
  local name, list = V.JudgeWish(text, coded)
  if name == nil then return nil end
  if not name then return list end
  if V.testing then V.test.Stop() end
  ownLists()[name] = { at = list.at, items = list.items, from = "paste" }
  U.Try(V, "AskMine")
  changed()
  local n = ns.Wish.Count(list)
  return "Wish list read: " .. n .. (n == 1 and " item" or " items"), true
end

-- the word of a list's letter, in the tiers of a vote or of the settings
function V.WishWord(letter, tiers)
  local key = ns.Wish.KEYS[letter]
  local t = L.Tier(tiers, key) or L.Tier(L.TIERS, key)
  return t.label
end

-- ---------------------------------------------------------------- your list, to read

do  -- nothing is changed here, and it is only ever your own list
  local WIDE, TALL, ROW, TOP, WAIT = 360, 440, 20, 76, 3
  local GROUPS = { "b", "m", "n", "o" }
  local win
  V.failed = {}  -- items the game answered with no name, until the window is opened anew

  -- the name in its quality colour; while the game has none: "Loading...", or "Item 123" for an item it does not know
  -- an item the game does not know is not asked for: the answer would paint again, for ever. -> words, name to sort by
  local function label(id)
    if not (V.fake and V.fake.items[id]) and has(C_Item, "GetItemInfoInstant") and not C_Item.GetItemInfoInstant(id) then
      return "Item " .. id, "item " .. id
    end
    -- the game has said it has no name: even reading it would ask again, and that answer would paint again
    if V.failed[id] then return "Item " .. id, "item " .. id end
    local name = V.ItemName(id)
    if name == "item " .. id then return "Loading...", name end
    local quality = not V.fake and has(C_Item, "GetItemInfo") and main.plain((select(3, C_Item.GetItemInfo(id))))
    local c = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    return c and c.hex .. name .. "|r" or name, name
  end

  local function row(i)
    local r = win.rows[i]
    if r then return r end
    r = CreateFrame("Frame", nil, win.list)
    r:SetHeight(ROW)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(16, 16)
    r.icon:SetPoint("LEFT")
    r.words = U.Text(r, T.body, T.white)
    r:EnableMouse(true)
    U.On(r, "OnEnter", function(self)
      if not self.id then return end
      U.Tip(self)
      if V.fake then GameTooltip:SetText(V.ItemName(self.id)) else GameTooltip:SetHyperlink("item:" .. self.id) end
      GameTooltip:Show()
    end)
    U.On(r, "OnLeave", function() GameTooltip:Hide() end)
    win.rows[i] = r
    return r
  end

  local function lay(wide)
    local room = wide - 2 * T.pad - 22
    win.list:SetWidth(room)
    win.who:SetWidth(wide - 2 * T.pad)
    win.when:SetWidth(wide - 2 * T.pad)
    win.loading:SetWidth(wide - 2 * T.pad)
    win.foot:SetWidth(wide - 2 * T.pad - 30)
    for _, r in ipairs(win.rows) do
      r:SetWidth(room)
      r.words:SetWidth(room - (r.id and 22 or 0))
    end
  end

  -- the game's names of your own list, asked for before the window is wanted
  function V.AskMine()
    local list = V.MyWish()
    for id in pairs(list and list.items or {}) do label(id) end
  end

  local function set(r, words, loading)
    if r.shown == words then return end
    r.shown = words
    r.words:SetText(words)
    U.Ink(r.words, loading and T.why or r.id and T.white or T.head)
  end

  -- The rows are drawn once for a list, when the names are in or after WAIT: a name that comes later fills its own row and no row moves
  function V.PaintMine()
    if not (win and win:IsShown()) then return end
    local list = V.MyWish()
    if not list then return win:Hide() end
    V.Title(win, "Your wish list")
    local ids, key, missing = {}, { list.at }, false
    for id, letter in pairs(list.items) do
      ids[#ids + 1] = id
      key[#key + 1] = id .. letter
    end
    table.sort(key, function(a, b) return tostring(a) < tostring(b) end)
    key = table.concat(key, " ")
    local names = {}
    for _, id in ipairs(ids) do
      local words, name = label(id)
      names[id] = { words = words, name = name, loading = words == "Loading..." }
      missing = missing or names[id].loading
    end
    local same = win.drawn == key
    local waiting = not same and missing and not win.late
    if waiting and not win.wait then
      local token = {}
      win.wait = token
      C_Timer.After(WAIT, function()
        if win.wait == token then win.late = true U.Try(V, "PaintMine") end
      end)
    end
    if waiting and win.drawn then return end  -- a newer list: the one on screen stays until the new one is complete
    win.who:SetText(V.Color(V.Me()) .. " \194\183 " .. #ids .. (#ids == 1 and " item" or " items"))
    win.when:SetText("Last changed on the website: " .. ns.Wish.When(list.at))
    if waiting then win.loading:Show() return lay(win:GetWidth()) end
    win.loading:Hide()
    if same then
      win.wait, win.late = nil, nil
      for _, r in ipairs(win.rows) do
        if r.id and names[r.id] then set(r, names[r.id].words, names[r.id].loading) end
      end
      return
    end
    win.drawn, win.wait, win.late = key, nil, nil
    local n = 0
    local function put(words, id, loading)
      n = n + 1
      local r = row(n)
      r.id, r.shown = id, nil
      r.words:ClearAllPoints()
      r.words:SetPoint("LEFT", id and 22 or 0, 0)
      set(r, words, loading)
      if id then r.icon:SetTexture(V.Icon(id)) r.icon:Show() else r.icon:Hide() end
      r:Show()
    end
    for _, letter in ipairs(GROUPS) do
      local group = {}
      for _, id in ipairs(ids) do
        if list.items[id] == letter then group[#group + 1] = id end
      end
      if #group > 0 then
        table.sort(group, function(a, b)  -- by name; what has none yet at the end
          local x, y = names[a], names[b]
          if x.loading ~= y.loading then return y.loading end
          if not x.loading and x.name ~= y.name then return x.name < y.name end
          return a < b
        end)
        put(V.WishWord(letter, V.Settings().tiers) .. " (" .. #group .. ")")
        for _, id in ipairs(group) do put(names[id].words, id, names[id].loading) end
      end
    end
    for i = n + 1, #win.rows do
      win.rows[i].id = nil
      win.rows[i]:Hide()
    end
    win.list:SetHeight(math.max(1, n) * ROW)
    lay(win:GetWidth())
  end

  function V.ShowMine()
    if not V.MyWish() then return end
    if not win then
      win = V.Window("SlowPatrolMyList", "wishWindow", "DIALOG", 420, -120)
      win:SetSize(WIDE, TALL)
      win.who = U.Text(win, T.body, T.white)
      win.who:SetPoint("TOPLEFT", T.pad, -36)
      win.when = U.Text(win, T.small, T.why)
      win.when:SetPoint("TOPLEFT", T.pad, -54)
      local scroll = U.Scroll(win)
      scroll:SetPoint("TOPLEFT", T.pad, -TOP)
      scroll:SetPoint("BOTTOMRIGHT", -34, 36)
      win.list, win.rows = CreateFrame("Frame", nil, scroll), {}
      win.list:SetSize(WIDE - 2 * T.pad - 22, ROW)
      scroll:SetScrollChild(win.list)
      win.loading = U.Text(win, T.body, T.why)
      win.loading:SetPoint("TOPLEFT", T.pad, -TOP)
      win.loading:SetText("Loading your list...")
      win.foot = U.Text(win, T.small, T.why)
      win.foot:SetPoint("BOTTOMLEFT", T.pad, 14)
      win.foot:SetText("Change it on Your page of the website.")
      U.Grip(win, { first = { WIDE, TALL }, least = { WIDE, 272 }, still = true, follow = lay,
        apply = function(wide, high)
          win:SetSize(wide, high)
          lay(wide)
        end })
    end
    if not win:IsShown() then  -- opened anew: sorted anew
      win.drawn, win.wait, win.late = nil, nil, nil
      V.failed = {}
      for _, r in ipairs(win.rows) do r:Hide() r.id = nil end
    end
    win:Show()
    V.PaintMine()
  end
end

-- what V.Paste would do with a text, without doing it: nothing is saved, sent or stopped.
-- -> nil and the text when it holds no loot part, else what it is, and the rest of the text
function V.Preview(text, coded)
  local loot, rest = L.Cut(text)
  if not loot or not db then return nil, text end
  if not V.InGuild() then return { noguild = true }, rest end
  local set, entries, bad = readText(loot)
  local older = set.v < version()
  -- which list of raid leaders would stand afterwards, by the same rule as a paste
  local into, other = older and db.settings or set, older and set or db.settings
  local after = {}
  for k, v in pairs(into or {}) do after[k] = v end
  keepLeads(after, other)
  local lead
  if after.leads and next(after.leads) and ourList(after) then
    local me = V.Me()
    lead = (after.leads[me] or after.leads[L.Person(after.alts or {}, me)]) and true or false
  end
  return { older = older, bad = bad, lead = lead, empty = not whole(loot, set, coded) }, rest
end

-- takes the loot part out of a paste. -> what was read (nil when it held none), and the rest of the text
function V.Paste(text, coded)
  local loot, rest = L.Cut(text)
  if not loot or not db or ns.Text.Whole and not ns.Text.Whole(text) then return nil, text end
  if not V.InGuild() then return "Loot not read: this character is not in a guild", rest end
  local set, entries, bad, crafters, groups, wish, marks = readText(loot)
  if not whole(loot, set, coded) then return nil, rest end  -- cut off or damaged: it replaces nothing and nobody is offered it
  if V.testing then V.test.Stop() end
  takeMarks(marks)  -- whatever the age of the text: the newest change of each item wins
  if next(wish) then keepWishes(wish, set.v) end
  local older, news = set.v < version(), nil
  if older then
    news = keepLeads(db.settings, set) or nil
    if news then
      U.Try(ns.Raid, "Paint")
      U.Try(V.hub, "Again")
    end
  else
    keepLeads(set, db.settings)
    news = version() < 0 or sum(set.lines) ~= sum(db.settings.lines)
    db.settings = set
    U.Try(ns.Raid, "Paint")
    U.Try(V.hub, "Again")
    if V.Officer(V.Me()) then
      db.crafters, db.rankgroup = next(crafters) and crafters or nil, next(groups) and groups or nil
    end
  end
  local new = 0
  for _, e in ipairs(entries) do
    db.fromSite[e.id] = true
    if store(e) then new = new + 1 end
  end
  if V.Officer(V.Me()) then
    if news then pass("GUILD") end
    if new > 0 or news or not older then sendHave("GUILD") end
  end
  changed()
  return (older and "Loot: you have newer prices and tiers, those stay; %d new entries" or "Loot: prices and tiers read, %d new entries"):format(new) .. (bad > 0 and ", " .. bad .. " lines not read" or ""), rest
end

function V.Export()
  local officer = V.Officer(V.Me())
  return L.Export(db.entries, db.fromSite, V.Now(), db.facts, db.flags, officer and V.Ranks() or nil, db.pugs, officer and V.Marks() or nil)
end

function V.Copy()
  local text, n = V.Export()
  local pugs = #(db.pugs or {})
  main.open(text, n .. " entries" .. (pugs > 0 and " and " .. pugs .. (pugs == 1 and " pug" or " pugs") or "") .. " selected: press Ctrl+C, then paste on the website's Ledger")
end

-- ---------------------------------------------------------------- called by SlowPatrol.lua

-- the helper's file (the addon SlowPatrol_Data): taken at login, read once the guild and the own rank are known, not in a fight
local function siteData()
  if not site or V.testing or fighting() or not V.InGuild() then return end
  local guild = V.Guild()
  local mine = guild and guild[V.Me() or ""]
  if not (mine and mine.rank) then return end
  local data = site
  site = nil
  -- also once more when it carries wish lists and none is kept: an update from a version that did not read them
  local lists = ns.Wish and not db.wish and V.Officer(V.Me()) and data.text:find("\nwish;")
  if data.mark ~= db.mark or lists then
    if not U.Try(V, "Paste", data.text) then return end  -- nil: nothing was read, so it is tried at the next login
    db.mark = data.mark
  end
  siteAt = type(data.at) == "number" and data.at or nil
  V.PaintStandings()
end

local wasLocked = false
local function watch()  -- the lock comes and goes without an event: the windows say so within a second
  C_Timer.After(1, watch)
  siteData()
  local is = U.Try(V, "Locked") and true or false
  if is then U.Try(ns.Check, "Locked") end
  if is == wasLocked then return end
  wasLocked = is
  U.Try(V, "PaintVotes")
  U.Try(V.master, "Lock")
end

local function round()
  C_Timer.After(300, round)
  if not V.testing and IsInRaid() and V.Officer(V.Me()) then sendHave("GUILD") end
end
V.Greet = function() sendHave("GUILD") end

-- which record the windows and buttons work on: the real one, or that of a test
function V.Use(store)
  db = store
  db.seen = type(db.seen) == "table" and db.seen or {}
  V.votes = db.seen
end

-- the pop-ups of the votes that still run, after this player's own /reload
local function again()
  if V.testing then return end
  V.Reopen()
  for _, vote in ipairs(V.votes) do
    if not vote.closed or waits(vote) then
      vote.cAt = nil
      if vote.mine then V.Answer(vote, vote.mine) end  -- it may not have been sent any more
      U.Try(V, "Apply", vote)
    end
  end
  if #V.votes > 0 and not ticking then ticking = true tick() end
end

function V.Loaded(shared)
  main = shared
  SlowPatrolDB.loot = type(SlowPatrolDB.loot) == "table" and SlowPatrolDB.loot or {}
  db = SlowPatrolDB.loot
  local data = SlowPatrolData
  SlowPatrolData = nil
  if type(data) == "table" and type(data.text) == "string" and type(data.mark) == "string" then site = data end
  for _, k in ipairs({ "entries", "fromSite" }) do db[k] = type(db[k]) == "table" and db[k] or {} end
  local kept, running = {}, false
  for _, vote in ipairs(type(db.seen) == "table" and db.seen or {}) do
    if type(vote) == "table" and type(vote.till) == "number" and V.Now() - vote.till < 12 * 3600 then  -- the evening's closed ones stay on the Loot page
      vote.ends = GetTime() + vote.till - V.Now()
      vote.closed = vote.closed or vote.till <= V.Now()
      running = running or not vote.closed or waits(vote)  -- a request still waits, also over a /reload
      kept[#kept + 1] = vote
    end
  end
  db.seen = kept
  -- a copy received by an older version holds the lines it could not read
  local s = db.settings
  if type(s) == "table" and s.lines and (not s.rules or s.leadAt == nil and table.concat(s.lines, "\n"):find("base;lead;", 1, true)) then
    db.settings = readText("SPL1;0;" .. (s.v or 0) .. "\n" .. table.concat(s.lines, "\n"))
    db.settings.v = s.v
  end
  V.Use(db)
  U.Try(V, "AskMine")  -- early, so that the window is complete when it opens
  U.Try(ns.Raid, "Paint")  -- the list of raid leaders is here: a Boss bar left open by who is none closes
  if running then C_Timer.After(3, again) end
  if has(C_ChatInfo, "RegisterAddonMessagePrefix") then
    C_ChatInfo.RegisterAddonMessagePrefix(RECORD)
    C_ChatInfo.RegisterAddonMessagePrefix(VOTE)
    C_ChatInfo.RegisterAddonMessagePrefix(V.NIGHT)
    C_ChatInfo.RegisterAddonMessagePrefix(V.HAND)
    C_ChatInfo.RegisterAddonMessagePrefix(V.WISH)
  end
  local function hello(tries)
    if not V.InGuild() then return end
    if not V.Guild() or partial then
      if has(C_GuildInfo, "GuildRoster") then C_GuildInfo.GuildRoster() end
      if tries < 5 then C_Timer.After(HELLO, function() hello(tries + 1) end) end
      return
    end
    sendHave("GUILD")
  end
  C_Timer.After(HELLO, function() hello(1) end)
  C_Timer.After(1, watch)
  C_Timer.After(300, round)
  U.Try(V.master, "Loaded", main, db)
  U.Try(V.night, "Loaded", main, db)
  U.Try(V.pug, "Loaded", main, db)
  U.Try(V.hand, "Loaded", main, db)
  U.Try(V.pick, "Loaded", main, db)
  U.Try(ns.WishSync, "Roster")  -- a /reload inside a raid
  if TooltipDataProcessor and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, function(tooltip, data) U.Try(V, "PriceLine", tooltip, data) end)
  end
end

-- the item's name, icon and tooltip may only now be there
local loading
local function known()
  if not db then return end
  for _, vote in ipairs(V.votes) do
    U.Try(V, "Look", vote)
    U.Try(V, "AutoPass", vote)
  end
  V.PaintVotes()
  U.Try(V, "PaintMine")
  U.Try(V.master, "Paint")
end

function V.Event(event, id, ok)
  if event == "GUILD_ROSTER_UPDATE" then
    members, partial = nil, nil
    if db then  -- the guild may be named only now: the pages follow
      U.Try(ns.Raid, "Paint")
      U.Try(V.hub, "Again")
    end
  elseif event == "GET_ITEM_INFO_RECEIVED" and db then  -- dozens come at once: the first now, one repaint for all the others
    if id and V.failed then V.failed[id] = ok == false or nil end
    if loading then loading = 2 return end
    loading = 1
    known()
    C_Timer.After(0.5, function()
      local more = loading == 2
      loading = nil
      if more then U.Try({ known = known }, "known") end
    end)
  end
end

ns.LootVote = V
return V
