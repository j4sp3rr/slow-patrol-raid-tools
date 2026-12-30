-- Wish lists from addon to addon (prefix SPWISH): a raider gets their own list from an officer, an officer without the newest set gets
-- all of it from another, and the tab Raid night says for whom there is none. An older addon never registers the prefix.
-- A raider's own choice with a vote (C) is sent by LootVote.lua and read by LootMaster.lua.
local _, ns = ...
local S = {}
ns.WishSync = S
local V, W = ns.LootVote, ns.Wish

local inRaid, lastQ, checked = false, nil, 0
local offers, window = {}, false  -- the officers who said which set they have, gathered for 5 s
local waiting  -- a raider: the H that was sent
local pull, failed  -- an officer: the set asked for, and who did not answer
local boxes = {}  -- a raider: the parts of one list, by sender
local nights = {}  -- the raid nights this addon already said its line for

local function send(text, channel, target, key, low) V.Send(V.WISH, text, channel, target, key, low) end
local function off() return V.testing or V.fake and true or false end
local function set() return ns.UI.Try(V, "Lists") end  -- nil also for a saved set that is not whole
local function officer() return V.Officer(V.Me()) end
local function mine() return type(SlowPatrolDB.wish) == "table" and V.Sound(SlowPatrolDB.wish[V.Me()]) or nil end

local function again()
  ns.UI.Try(V.hub, "Again")
  V.PaintVotes()
  ns.UI.Try(V, "AskMine")
  ns.UI.Try(V, "PaintMine")
end

local function announce()
  if set() and officer() and IsInRaid() then send("V " .. set().v, "RAID", nil, "wishV") end
end

-- this addon read a newer set, from the website or another officer
function S.NewSet()
  if not off() then announce() end
end

function S.Join()
  if V.testing then return C_Timer.After(10, S.Join) end  -- a tour or practice: asked when it is over
  if off() or not (IsInRaid() and V.InGuild()) then return end
  lastQ = GetTime()
  send("Q", "RAID", nil, "wishQ")
  announce()
end

function S.Roster()
  local now = IsInRaid() and true or false
  if now and not inRaid then  -- 10 to 20 s, by the name: a whole raid does not ask in the same second
    local sum = 0
    for i = 1, #(V.Me() or "") do sum = sum + V.Me():byte(i) end
    C_Timer.After(10 + sum % 101 / 10, S.Join)
  end
  inRaid = now
end

local function askH(list, k, v)
  local to = list[(k - 1) % #list + 1]
  local me = mine()
  local asked = { from = to.name, v = to.v, k = k }
  waiting = asked
  send("H " .. (me and me.at or 0), "WHISPER", to.sender, "wishH")
  C_Timer.After(10, function()
    if waiting ~= asked then return end
    if k < 3 then askH(list, k + 1) else waiting = nil end
  end)
end

local function askG(to, tries)
  local asked = { from = to.name, v = to.v, lists = {}, boxes = {}, count = 0, last = GetTime() }
  pull, failed = asked, nil
  send("G " .. to.v, "WHISPER", to.sender, "wishG")
  local function check()
    if pull ~= asked then return end
    if GetTime() - asked.last < 20 then return C_Timer.After(1, check) end
    if tries < 3 then askG(to, tries + 1) else pull, failed = nil, to.name end
    again()
  end
  C_Timer.After(1, check)
end

local function choose()
  window = false
  local list = {}
  for name, o in pairs(offers) do list[#list + 1] = { name = name, v = o.v, sender = o.sender } end
  offers = {}
  table.sort(list, function(a, b)
    if a.v ~= b.v then return a.v > b.v end
    return a.name < b.name
  end)
  if not list[1] or off() then return end
  if officer() then
    if not pull and (not set() or list[1].v > set().v) then askG(list[1], 1) again() end
  else
    askH(list, 1)
  end
end

local function offered(name, sender, v)
  local needed
  if officer() then needed = not pull and (not set() or v > set().v)
  else needed = not waiting and v > math.max(checked, mine() and mine().checked or 0) end
  if not needed then return end
  offers[name] = { v = v, sender = sender }
  if not window then
    window = true
    C_Timer.After(5, choose)
  end
end

-- one part of a list: true when all are here -> the items
local function part(box, key, at, i, n, items)
  local b = box[key]
  if not b or b.at ~= at or b.n ~= n then
    b = { at = at, n = n, parts = {} }
    box[key] = b
  end
  b.parts[i] = items
  for k = 1, n do
    if not b.parts[k] then return nil end
  end
  box[key] = nil
  return W.Read(table.concat(b.parts))
end

local function got(v)
  checked = math.max(checked, v)
  if mine() then mine().checked = v end
  waiting = nil
end

local function sendList(target, words, list, low, key)
  local parts = W.Split(list.items, 255 - #words - 8)  -- 8: " 12/12 " and one to spare
  for i, p in ipairs(parts) do send(("%s %d/%d %s"):format(words, i, #parts, p), "WHISPER", target, key and key .. i, low) end
end

local function whole(target)
  local names = {}
  for name in pairs(set().lists) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local list = V.ListOf(name)
    if list then sendList(target, ("L %s %d"):format(name, list.at), list, true, "L" .. target .. name) end
  end
  send(("D %d %d"):format(set().v, #names), "WHISPER", target, "D" .. target, true)
end

function S.Message(text, channel, sender)
  if off() or not V.InGuild() then return end
  local guild = V.Guild()
  local from = V.Resolve(sender, guild)
  if not from or from == V.Me() then return end  -- only guild members are heard
  local here, boss = V.Group()[from], V.Officer(from)
  if text == "Q" then
    if channel == "RAID" and here and set() and officer() then
      C_Timer.After(math.random() * 3, function()
        if set() then send("V " .. set().v, "WHISPER", sender, "wishV" .. sender) end
      end)
    end
    return
  end
  local v = tonumber(text:match("^V (%d+)$"))
  if v then
    if boss then offered(from, sender, v) end
    return
  end
  if channel ~= "WHISPER" then return end
  local at = tonumber(text:match("^H (%d+)$"))
  if at then
    if not (here and set() and officer()) then return end
    local list = V.ListOf(from)
    if list and list.at > at then sendList(sender, "W " .. list.at, list)
    else send("N " .. set().v, "WHISPER", sender, "wishN" .. sender) end
    return
  end
  local g = tonumber(text:match("^G (%d+)$"))
  if g then
    if boss and set() and officer() then whole(sender) end
    return
  end
  if not boss then return end
  local none = tonumber(text:match("^N (%d+)$"))
  if none then
    if waiting and waiting.from == from then got(none) end
    return
  end
  local wat, i, n, items = text:match("^W (%d+) (%d+)/(%d+) (%w+)$")
  if wat then
    wat, i, n = tonumber(wat), tonumber(i), tonumber(n)
    local list = i >= 1 and i <= n and n <= 20 and part(boxes, from, wat, i, n, items)
    if not list then return end
    local me = mine()
    if not me or wat > me.at then
      if type(SlowPatrolDB.wish) ~= "table" then SlowPatrolDB.wish = {} end
      SlowPatrolDB.wish[V.Me()] = { at = wat, items = list, from = "raid", checked = me and me.checked }
    end
    if waiting and waiting.from == from then got(waiting.v) end
    again()
    return
  end
  if not (pull and pull.from == from) then return end
  local name, lat, li, ln, litems = text:match("^L (.-) (%d+) (%d+)/(%d+) (%w+)$")
  if name then
    pull.last = GetTime()
    lat, li, ln = tonumber(lat), tonumber(li), tonumber(ln)
    local list = li >= 1 and li <= ln and ln <= 20 and part(pull.boxes, name, lat, li, ln, litems)
    if list then
      if not pull.lists[name] then pull.count = pull.count + 1 end
      pull.lists[name] = { at = lat, items = list }
    end
    return
  end
  local dv, count = text:match("^D (%d+) (%d+)$")
  if dv then
    pull.last = GetTime()
    if pull.count ~= tonumber(count) then return end  -- a line is missing: asked again after 20 s
    dv = tonumber(dv)
    local lists = pull.lists
    pull = nil
    if not set() or dv > set().v then
      SlowPatrolDB.loot.wish = { v = dv, lists = lists }
      announce()
    end
    again()
  end
end

-- the guild members in the raid without a list in this set, and how many guild members are here
local function missing(lists)
  local guild, names, all = V.Guild(), {}, 0
  for name in pairs(V.Group()) do
    if guild[name] then
      all = all + 1
      if not lists[name] then names[#names + 1] = name end
    end
  end
  table.sort(names)
  return names, all
end

local function asking(words)
  if V.testing then return words end
  if pull then return words .. " \194\183 asking " .. pull.from .. " for newer lists" end
  if failed then return words .. " \194\183 " .. failed .. " did not answer" end
  return words
end

-- -> the words of the line Wish lists, whether it is amber, and the names it stands for
function S.Words()
  local s = V.Lists()  -- in the tour the pretend ones
  if not s then return asking("none in this addon: start the helper, or paste the website's text"), true end
  local days = math.floor(((V.night and V.night.Start() or V.Now()) - s.v) / 86400)
  local words, names = "read " .. W.When(s.v), nil
  if days >= 1 then words = words .. " \194\183 " .. days .. (days == 1 and " day old" or " days old") end
  if not (IsInRaid() or V.fake) then
    local n = 0
    for _ in pairs(s.lists) do n = n + 1 end
    words = words .. " \194\183 " .. n .. (n == 1 and " list" or " lists")
  elseif not V.Guild() then
    words = words .. " \194\183 the guild list is not read yet"
  else
    local without, all = missing(s.lists)
    if #without == 0 then
      words = words .. " \194\183 all " .. all .. " guild members here have one"
    else
      words, names = words .. " \194\183 no list here for " .. #without .. " of " .. all, without
    end
  end
  return asking(words), days >= 1, names
end

-- a raid night started here, or was heard of: asks again, and says once in this officer's own chat how the lists stand
function S.Night(key)
  if off() or nights[key] or not officer() then return end
  nights[key] = true
  if not lastQ or GetTime() - lastQ > 60 then S.Join() end
  local from = GetTime()
  local function tell()
    local waited = GetTime() - from
    if waited < 30 and (waited < 9 or window or pull) then return C_Timer.After(1, tell) end
    local words = S.Words()
    print("SlowPatrol: " .. (set() and "wish lists " .. words or "no wish lists in this addon: start the helper, or paste the website's text."))
  end
  C_Timer.After(1, tell)
end
