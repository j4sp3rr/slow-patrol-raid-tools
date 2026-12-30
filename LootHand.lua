-- what still has to be handed out: the list from the bags, the trades, and the winner's own strip
local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end
local L, U, V = ns.Loot, ns.UI, ns.LootVote
local T = U.T
local H = {}

local SLOTS, MOST, BAGS = 7, 6, 4                 -- trade slots, of which the seventh is never used
local SOON, LAST, RECENT, KEEP = 1800, 600, 1800, 12 * 3600
local main, db
local mem, stores = nil, {}                       -- per record (the real one, /sp test's): what is only known while the game runs
local trade                                       -- the open trade, or the one being settled
local asked                                       -- who InitiateTrade was last tried on
local fight, noAccept, saidAccept, beating, due = false, false, false, false, false
local handedTo, tradedTo = {}, {}                 -- H.Handed, H.Traded
local strip, won                                  -- the windows; the list itself is the Loot window's (LootMaster.lua)

local function say(text) print("SlowPatrol: " .. text) end
local function has(t, key) return type(t) == "table" and type(t[key]) == "function" end
local function fn(name) return type(_G[name]) == "function" and _G[name] end
local function plain(v) return main and main.plain(v) end
local function idOf(link) return link and tonumber(tostring(link):match("item:(%d+)")) end
local function same(a, b) return a and b and a:match("item:[%-%d:]+") == b:match("item:[%-%d:]+") end
local function later(s, f) C_Timer.After(s, function() U.Try({ f = f }, "f") end) end
local function nameOf(row) return row.name or V.ItemName(row.item) end
local function shown(w) return w and w:IsShown() end
local function listed() return V.master and V.master.Shown() end  -- the Loot window's tab, or false

local function rows() return db.hand end
local function officer() return V.Officer(V.Me()) end
local function fighting()
  return fight or type(InCombatLockdown) == "function" and InCombatLockdown() and true or false
end

function H.Use(store)
  db = store
  if V.testing then trade = nil end  -- its events are not listened to during a test
  db.hand = type(db.hand) == "table" and db.hand or {}
  db.handUsed = type(db.handUsed) == "table" and db.handUsed or {}  -- awards whose row was taken off
  stores[store] = stores[store] or { theirs = {}, said = {}, released = {}, failed = {}, changed = {}, asked = {} }
  mem = stores[store]
  if not V.testing and main then
    mem.said = {}
    H.Changed()
  end
end

-- ---------------------------------------------------------------- the bags

local tip
local function lines(bag, slot)
  if has(C_TooltipInfo, "GetBagItem") then
    local ok, data = pcall(C_TooltipInfo.GetBagItem, bag, slot)
    if ok and type(data) == "table" and type(data.lines) == "table" and #data.lines > 0 then
      local out = {}
      for i, l in ipairs(data.lines) do out[i] = plain(l.leftText) or false end
      return out
    end
  end
  local ok, out = pcall(function()
    tip = tip or CreateFrame("GameTooltip", "SlowPatrolHandTip", nil, "GameTooltipTemplate")
    tip:SetOwner(UIParent, "ANCHOR_NONE")
    tip:SetBagItem(bag, slot)
    local n, found = tip:NumLines(), {}
    for i = 1, n do found[i] = plain(_G["SlowPatrolHandTipTextLeft" .. i]:GetText()) or false end
    return n > 0 and found or nil
  end)
  return ok and out or nil
end

-- "1 hour 5 min" -> seconds; nil when a part of it is not understood
local function duration(words)
  local total
  for n, unit in words:gmatch("(%d+)%s*(%a+)") do
    local u = unit:sub(1, 1):lower()
    local each = u == "h" and 3600 or u == "m" and 60 or u == "s" and 1
    if not each then return nil end
    total = (total or 0) + tonumber(n) * each
  end
  return total
end

-- the time left to trade a bag item: seconds, "free" (does not bind), "bound", or nil for unknown
function H.TradeTime(bag, slot, bound)
  local text = lines(bag, slot)
  local fixed = type(BIND_TRADE_TIME_REMAINING) == "string" and BIND_TRADE_TIME_REMAINING:match("^(.-)%%s")
  if text and fixed and #fixed > 5 then
    for _, line in ipairs(text) do
      local at = line and line:find(fixed, 1, true)
      if at then return duration(line:sub(at + #fixed)) end
    end
  end
  if bound == false then return "free" end
  if bound == true and text and fixed then return "bound" end
end

local function recipe(item)
  if has(C_Item, "GetItemInfoInstant") then return select(6, C_Item.GetItemInfoInstant(item)) == 9 end
end

-- every bag item; nil while the bags cannot be read
local function bags()
  if not (has(C_Container, "GetContainerNumSlots") and has(C_Container, "GetContainerItemInfo")) then return nil end
  if (plain(C_Container.GetContainerNumSlots(0)) or 0) == 0 then return nil end
  local listed, out = {}, {}
  for _, r in ipairs(rows()) do listed[r.item] = true end
  for bag = 0, BAGS do
    for slot = 1, plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local i = C_Container.GetContainerItemInfo(bag, slot)
      local link = i and plain(i.hyperlink)
      local item = i and (plain(i.itemID) or idOf(link))
      if item then
        local s = { bag = bag, slot = slot, item = item, link = link, count = plain(i.stackCount) or 1, locked = plain(i.isLocked),
          quality = plain(i.quality) }
        s.wanted = (s.quality or 0) >= 4 or recipe(item) or false
        if s.wanted or listed[item] then
          s.time = H.TradeTime(bag, slot, plain(i.isBound))
        end
        out[#out + 1] = s
      elseif i then
        return nil  -- something there that the game does not name: nothing is concluded from this reading
      end
    end
  end
  return #out > 0 and out or nil
end

-- ---------------------------------------------------------------- the rows

local function find(id)
  for i, r in ipairs(rows()) do
    if r.id == id then return r, i end
  end
end

local function take(row)
  local _, i = find(row.id)
  if not i then return end
  if row.award then db.handUsed[row.award] = true end
  table.remove(rows(), i)
end

local function add(item, link, from, t)
  db.handSeq = (db.handSeq or 0) + 1
  local r = { id = db.handSeq, item = item, link = link, name = link and link:match("%[(.-)%]") or nil, t = t or V.Now(), from = from, state = "bags" }
  rows()[#rows() + 1] = r
  return r
end

local function arrived()
  local key = date("%Y-%m-%d")
  if db.handOpened == key or fighting() or V.testing then return end
  db.handOpened = key
  if not listed() then H.Show() end
end

local function setTime(row, s, now)
  row.free, row.unknown = s.time == "free" or nil, s.time == nil or nil
  if type(s.time) == "number" then
    local ends = now + s.time
    -- the game speaks in whole minutes: the earlier of two close answers holds
    row.ends = row.ends and math.abs(row.ends - ends) <= 60 and math.min(row.ends, ends) or ends
  elseif s.time == "free" then
    row.ends = nil
  end
end

local function left(r)
  if r.purpose == "won" then
    r.state = "gone"
  else
    say(nameOf(r) .. " left your bags: taken off the list.")
    take(r)
  end
end

-- the list against what the bags hold
function H.Scan()
  if not db or V.testing or trade or not officer() then return end
  local found = bags()
  if not found then return end
  local now, have, open, slots, info = V.Now(), {}, {}, {}, {}
  for _, s in ipairs(found) do
    have[s.item] = (have[s.item] or 0) + s.count
    if s.time ~= "bound" then
      open[s.item] = (open[s.item] or 0) + s.count
      slots[s.item] = slots[s.item] or {}
      table.insert(slots[s.item], s)
    end
    info[s.item] = info[s.item] or s
  end
  for i = #rows(), 1, -1 do
    local r = rows()[i]
    if r.state == "handed" and now - r.handed > KEEP then table.remove(rows(), i) end
  end
  -- what left: the newest unawarded row of an item first
  local mine = {}
  for _, r in ipairs(rows()) do
    if r.state ~= "handed" then
      mine[r.item] = mine[r.item] or {}
      table.insert(mine[r.item], r)
    end
  end
  for item, group in pairs(mine) do
    local here = {}
    for _, r in ipairs(group) do
      if r.state == "bags" and r.seen then here[#here + 1] = r end
    end
    local excess = #here - (have[item] or 0)
    for pass = 1, 2 do
      for i = #here, 1, -1 do
        if excess > 0 and here[i] and (pass == 2 or here[i].purpose ~= "won") then
          left(table.remove(here, i))
          excess = excess - 1
        end
      end
    end
    local n = #here
    for _, r in ipairs(group) do
      if r.state == "gone" and (open[item] or 0) > n then r.state, n = "bags", n + 1 end
    end
    for _, r in ipairs(group) do
      if r.state == "bags" and not r.seen then
        if (open[item] or 0) > n then
          r.seen, r.link, r.name = true, r.link or info[item].link, r.name or info[item].link and info[item].link:match("%[(.-)%]")
          n = n + 1
        elseif now - r.t > 30 then  -- added, and never came
          take(r)
        end
      end
    end
    -- fewer tradeable copies than rows: time ran out, or the copy left and an older bound one stays behind
    local still = {}
    for _, r in ipairs(rows()) do
      if r.item == item and r.state == "bags" and r.seen then still[#still + 1] = r end
    end
    table.sort(still, function(a, b) return (a.ends or math.huge) < (b.ends or math.huge) end)
    local over = #still - (open[item] or 0)
    for _, r in ipairs(still) do
      r.over = nil
      if over > 0 then
        over = over - 1
        if r.ends and r.ends > now + 120 then left(r) else r.over = true end
      end
    end
    -- the shortest time goes to the oldest row
    local times = slots[item] or {}
    table.sort(times, function(a, b)
      return (type(a.time) == "number" and a.time or math.huge) < (type(b.time) == "number" and b.time or math.huge)
    end)
    local k = 0
    for _, r in ipairs(rows()) do
      if r.item == item and r.state == "bags" and r.seen and not r.over then
        k = k + 1
        if times[k] then setTime(r, times[k], now) end
      end
    end
  end
  -- what came: tradeable copies above what was there before the raid and above the rows
  local first, base = db.handBase == nil, db.handBase or {}
  db.handBase = base
  local listed = {}
  for _, r in ipairs(rows()) do
    if r.state == "bags" and not r.over then listed[r.item] = (listed[r.item] or 0) + 1 end
  end
  local came
  for item, s in pairs(info) do
    local spare = math.max(0, (open[item] or 0) - (listed[item] or 0))
    if first or not V.InRaid() then
      base[item] = spare > 0 and spare or nil
    elseif s.wanted then
      for i = 1, spare - (base[item] or 0) do
        local r = add(item, s.link, "bags")
        r.seen, came = true, true
        setTime(r, slots[item][math.min(i, #slots[item])], now)
      end
    end
  end
  for item, n in pairs(base) do
    local spare = math.max(0, (open[item] or 0) - (listed[item] or 0))
    if spare < n then base[item] = spare > 0 and spare or nil end
  end
  if came then arrived() end
  H.Changed()
end

-- ---------------------------------------------------------------- the record and the votes

local function eligible(e, r, now)
  return e.t >= r.t - 60 or mem.released[e.id] or L.Seq(e.id) == V.Me() and now - e.t < RECENT
end

local function claimed(key)
  for holder, claims in pairs(mem.theirs) do
    if claims[key] then return holder end
  end
end

local function pending()
  local out = {}
  for _, v in ipairs(V.master and V.master.votes or {}) do
    if not v.awarded and not v.settled then out[#out + 1] = v end
  end
  return out
end

-- what the one who holds it keeps (won, for the bank or to disenchant themselves) has no trade to wait for: it is handed over at once.
-- Its copy in the bags counts as one that was there before, so the next scan does not list it as new
local function keptByMe(r)
  local me = V.Me()
  if r.state == "bags" and not r.over and db.handBase then db.handBase[r.item] = (db.handBase[r.item] or 0) + 1 end
  r.state, r.handed = "handed", V.Now()
  if V.testing or not V.InRaid() then
    mem.said[r.id] = nil
  else
    local key = mem.said[r.id] and mem.said[r.id].key or r.award or "r" .. r.id
    mem.said[r.id] = nil
    -- as before a trade and after it: the others mark their line as gone to the bank or the disenchanter
    if r.purpose ~= "won" then V.Send(V.HAND, ("I;%d;%s;%s;-;%s"):format(r.item, key, r.purpose, me), "RAID") end
    V.Send(V.HAND, ("H;%d;%s;%s"):format(r.item, key, me), "RAID")
  end
  if not V.testing then
    for _, f in ipairs(handedTo) do U.Try({ f = f }, "f", r, me, {}) end
  end
end

-- kept, and back on the list after all
local function again(r)
  local base = db.handBase
  if base and base[r.item] then base[r.item] = base[r.item] > 1 and base[r.item] - 1 or nil end
  r.was = r.award or r.was
  r.state, r.handed, r.award, r.purpose, r.who, r.vote = "bags", nil, nil, nil, nil, nil
end

-- the Done tab's Back for what the holder kept for the bank or to disenchant: no award there to undo
function H.Back(id)
  local r = find(id)
  if not (r and r.state == "handed" and r.who == V.Me() and not r.award) then return end
  if not V.testing and V.InRaid() then
    -- the others took back nothing with H: saying it once more and then taking it off clears their "to the bank"
    V.Send(V.HAND, ("I;%d;r%d;%s;-;%s"):format(r.item, r.id, r.purpose, r.who), "RAID")
    V.Send(V.HAND, ("W;%d;r%d;gone"):format(r.item, r.id), "RAID")
  end
  U.Try(V.pick, "Unhand", r)
  again(r)
  H.Changed()
end

-- another officer holds what this award gave
local function elsewhere(award)
  local other = claimed(award)
  return other and (L.Seq(award) == other or L.Seq(award) ~= V.Me() and other < V.Me())
end

-- an award belongs to a row: by item, open row, in the order put up
local function link()
  local entries, now = V.Entries(), V.Now()
  local undone = L.Undone(entries)
  local used = {}
  for id in pairs(db.handUsed) do used[id] = true end
  for _, r in ipairs(rows()) do
    -- the own win undone or given on in Done, or it turns out another officer holds that one
    if r.state == "handed" and r.who == V.Me() and r.award and (undone[r.award] or elsewhere(r.award)) then again(r) end
    if r.state ~= "handed" then
      if r.award then
        if db.handUsed[r.award] then
          r.award, r.purpose, r.who, r.vote = nil, nil, nil, nil
        elseif undone[r.award] then
          r.was, r.award, r.purpose, r.who, r.vote = r.award, nil, nil, nil, nil
        elseif elsewhere(r.award) then  -- another officer holds that one
          r.award, r.purpose, r.who, r.vote = nil, nil, nil, nil
        end
      end
    end
    if r.award then used[r.award] = true end
  end
  local all, taken, votes = V.master and V.master.votes or {}, {}, pending()
  for _, r in ipairs(rows()) do
    local v
    for _, x in ipairs(all) do
      if x.id == r.vote and x.item == r.item then v = x end
    end
    local a = v and v.awarded and v.awarded.id
    if not v or taken[v] or a and (undone[a] or used[a]) then r.vote = nil else taken[v] = true end
  end
  for _, r in ipairs(rows()) do
    if r.state == "bags" and not r.purpose and not r.vote then
      for _, v in ipairs(votes) do
        if v.item == r.item and not taken[v] then
          r.vote, taken[v] = v.id, true
          break
        end
      end
    end
  end
  local awards = {}
  for id, e in pairs(entries) do
    if e.kind == "gp" and e.item and e.who and not undone[id] and not used[id] and not claimed(id) then awards[#awards + 1] = e end
  end
  table.sort(awards, function(a, b) return a.t < b.t or a.t == b.t and a.id < b.id end)
  for _, e in ipairs(awards) do
    local of
    for _, v in ipairs(all) do
      if v.awarded and v.awarded.id == e.id then of = v.id end
    end
    local best, score = nil, 0
    for _, r in ipairs(rows()) do
      if r.item == e.item and r.state == "bags" and not r.purpose and eligible(e, r, now) then
        local s = e.ref and r.was == e.ref and 5 or mem.giving == r.id and 4 or of and r.vote == of and 3 or not r.vote and 2 or 1
        if s > score then best, score = r, s end
      end
    end
    if best then
      best.purpose, best.who, best.award, best.was = "won", e.who, e.id, nil
      best.vote = of
      if mem.giving == best.id then mem.giving = nil end
    end
  end
  local me = V.Me()
  for _, r in ipairs(rows()) do  -- also the rows stuck from before an update. seen: it is in the bags, or was
    if r.state ~= "handed" and r.seen and r.purpose and r.who == me then keptByMe(r) end
  end
end

local function secondsLeft(r) return r.ends and r.ends - V.Now() end

local function claimOf(r)
  if r.state == "bags" and not r.over and r.purpose and r.who and r.who ~= V.Me() then
    return r.award or "r" .. r.id
  end
end

local function send(text)
  if V.InRaid() then V.Send(V.HAND, text, "RAID") end
end

-- tells the raid's addons what this one holds, when that changed
local function announce()
  if V.testing then return end
  if not V.InRaid() then mem.said = {} return end  -- nothing gets out: said when in the raid again
  local seen = {}
  for _, r in ipairs(rows()) do
    local key = claimOf(r)
    local old = mem.said[r.id]
    seen[r.id] = true
    if old and old.key ~= key and r.state ~= "handed" then
      send(("W;%d;%s;%s"):format(old.item, old.key, L.Undone(V.Entries())[old.key] and "changed" or "gone"))
      mem.said[r.id] = nil
    end
    if key then
      local s = secondsLeft(r)
      local sig = table.concat({ key, r.who, r.purpose, s and s <= SOON and "soon" or "" }, ";")
      if not (old and old.sig == sig) then
        mem.said[r.id] = { key = key, item = r.item, sig = sig }
        send(("I;%d;%s;%s;%s;%s"):format(r.item, key, r.purpose, s and math.max(0, math.floor(s)) or "-", r.who))
      end
    end
  end
  for id, old in pairs(mem.said) do
    if not seen[id] then
      mem.said[id] = nil
      send(("W;%d;%s;gone"):format(old.item, old.key))
    end
  end
end

-- the group member of that name: unit, online, zone
local function member(name)
  if V.testing then return V.Group()[name] and "test", true end
  for i, unit in ipairs(main.groupUnits()) do
    if main.unitName(unit) == name then
      local zone, on
      if fn("GetRaidRosterInfo") then
        local _
        _, _, _, _, _, _, zone, on = GetRaidRosterInfo(i)
      end
      on = main.plain(on)
      return unit, on ~= false, plain(zone)
    end
  end
end

-- true, false, or nil for unknown. Never asked in combat
local function near(unit)
  if V.testing then return true end
  if not fn("CheckInteractDistance") then return nil end
  local ok, is = pcall(CheckInteractDistance, unit, 2)
  is = ok and plain(is)
  if is == true or is == 1 then return true end
  if is == false then return false end
end

local function warn()
  for _, r in ipairs(rows()) do
    local s = secondsLeft(r)
    if r.state == "bags" and not r.over and s and s > 0 then
      local mark = s <= LAST and LAST or s <= SOON and SOON
      local mins = math.max(1, math.floor(s / 60 + 0.5))
      if mark and (not r.warned or r.warned > mark) then
        r.warned = mark
        say(("%s: %d min left to trade%s."):format(nameOf(r), mins, r.purpose == "won" and " (won by " .. r.who .. ")" or ""))
      end
      if mark and r.purpose == "won" and r.who ~= V.Me() and r.whispered ~= r.who and not V.testing and not V.Locked() then
        local _, online = member(r.who)
        if online and has(C_ChatInfo, "SendChatMessage") then
          r.whispered = r.who
          pcall(C_ChatInfo.SendChatMessage, ("You won %s. Please trade %s within %d minutes, after that it cannot be traded."):format(
            nameOf(r), V.Me(), mins), "WHISPER", nil, r.who)
        end
      end
    end
  end
end

local function mine()
  local out = {}
  local me = V.Me()
  for holder, claims in pairs(mem.theirs) do
    for _, c in pairs(claims) do
      if c.who == me then
        out[holder] = out[holder] or {}
        table.insert(out[holder], c)
      end
    end
  end
  return out
end

local paintWon, paintTrade

local function busy()
  if listed() or shown(won) then return true end
  for _, r in ipairs(rows()) do
    if r.state ~= "handed" then return true end
  end
  return false
end

local ticks = 0
local function beat()
  beating = false
  if not (db and busy()) then return end
  ticks = ticks + 1
  if not V.testing then
    if ticks % 120 == 0 or ticks % 20 == 0 and listed() == "now" then H.Scan() end
    if ticks % 4 == 0 then warn() announce() end
  end
  if not V.testing or V.fake then
    if listed() then V.master.Draw() end
    if shown(won) then paintWon() end
  end
  H.Beat()
end

function H.Beat()
  if beating then return end
  beating = true
  later(0.5, beat)
end

local function askAround()
  local me, now = V.Me(), V.Now()
  local entries = V.Entries()
  local undone = L.Undone(entries)
  for id, e in pairs(entries) do
    if e.kind == "gp" and e.item and e.who == me and not undone[id] and now - e.t < KEEP and not mem.asked[id] then
      mem.asked[id] = true
      later(5, function() if not V.testing and not claimed(id) then send("Q") end end)
    end
  end
end

local function update()
  due = false
  if not db or V.testing and not V.fake then return end
  link()
  warn()
  announce()
  if not V.testing then askAround() end
  U.Try(V.master, "Dirty")
  if listed() then V.master.Draw() end
  if trade and shown(strip) then paintTrade() end
  if busy() then H.Beat() end
end

-- the record, a vote or a row changed. A moment later: the loot master notes which vote was awarded after the entry is made
function H.Changed()
  if due or not db then return end
  due = true
  later(0.05, update)
end

-- ---------------------------------------------------------------- what others call

function H.Rows() return rows() end
function H.Handed(f) handedTo[#handedTo + 1] = f end
function H.Traded(f) tradedTo[#tradedTo + 1] = f end

function H.ToTrade()
  local n = 0
  for _, r in ipairs(rows()) do
    if r.state == "bags" and r.purpose and r.who ~= V.Me() then n = n + 1 end
  end
  return n
end

-- still to hand out, of those to trade, seconds left of the first that runs out, how many run out soon
function H.Counts()
  local hand, trades, soon, nsoon = 0, 0, nil, 0
  for _, r in ipairs(db and rows() or {}) do
    if r.state ~= "handed" then
      hand = hand + 1
      local s = r.ends and r.ends - V.Now()
      if r.state == "bags" and r.purpose and r.who ~= V.Me() and not r.over then trades = trades + 1 end
      if r.state == "bags" and not r.over and s and s <= SOON then
        nsoon, soon = nsoon + 1, math.min(soon or s, s)
      end
    end
  end
  return hand, trades, soon, nsoon
end

function H.CountWords(hand, trades, soon, nsoon)
  return ("%d to hand out \194\183 %d to trade"):format(hand, trades)
    .. (nsoon > 0 and (" \194\183 |cffffb454! %d runs out in %d min|r"):format(nsoon, math.max(0, math.floor(soon / 60 + 0.5))) or "")
end

-- who holds an item this player won, or nil
function H.Holder(item)
  if not db then return nil end
  for holder, claims in pairs(mine()) do
    for _, c in ipairs(claims) do
      if c.item == item then return holder end
    end
  end
end

function H.Send(rowId, purpose, who)
  local r = find(rowId)
  if not r or r.state ~= "bags" or r.purpose == "won" then return end
  r.purpose, r.who = purpose, purpose and who or nil
  if r.vote then U.Try(V.master, "Settle", r.vote, purpose) end  -- its vote no longer waits for an award
  H.Changed()
  return true
end

-- an item put up or given from the own bags is handed out from there, whatever its quality and however long it was there
function H.FromBags(link)
  local item = idOf(link)
  if not (db and item) or V.testing then return end
  local have, copy = 0, nil
  for _, r in ipairs(rows()) do
    if r.item == item and r.state == "bags" and not r.over then
      if not r.purpose and not r.vote then return end
      have = have + 1
    end
  end
  for _, s in ipairs(bags() or {}) do
    if s.item == item then
      s.time = s.time or H.TradeTime(s.bag, s.slot, plain((C_Container.GetContainerItemInfo(s.bag, s.slot) or {}).isBound))
      if s.time ~= "bound" then
        have = have - 1
        if same(s.link, link) then copy = s end
      end
    end
  end
  if have >= 0 or not copy then return end
  local r = add(item, copy.link, "added")
  r.seen = true
  setTime(r, copy, V.Now())
end

-- off the list; the item stays in the bags, and only an alt-click lists it again
function H.TakeOff(id)
  local r = find(id)
  if not r or r.state ~= "bags" or r.award then return end
  take(r)
  if r.seen and not r.over and db.handBase then db.handBase[r.item] = (db.handBase[r.item] or 0) + 1 end
  H.Changed()
end

-- a row by hand or for the picking up; the item may still be on its way to the bags
function H.AddItem(link, purpose, who)
  local item = idOf(link)
  if not (db and item) then return end
  local r
  for _, x in ipairs(rows()) do
    if x.item == item and x.state == "bags" and not x.purpose and V.Now() - x.t < 60 then r = x end
  end
  r = r or add(item, link, "added")
  r.purpose, r.who = purpose, purpose and who or nil
  if not V.testing then H.Scan() end
  H.Changed()
  return r
end

-- ---------------------------------------------------------------- the trade

local function info(side, i)
  local getLink, get = fn("GetTrade" .. side .. "ItemLink"), fn("GetTrade" .. side .. "ItemInfo")
  if not (getLink and get) then return false end  -- unknown is not empty
  local ok, link = pcall(getLink, i)
  local ok2, name, _, count = pcall(get, i)
  if not (ok and ok2) or main.secret(link) or main.secret(name) then return false end
  if link == nil and (name == nil or name == "") then return nil end
  return { item = idOf(link), link = link, name = link and link:match("%[(.-)%]") or plain(name), count = plain(count) or 1 }
end

local function money(name)
  if not fn(name) then return nil end
  local ok, value = pcall(_G[name])
  value = ok and plain(value)
  return value and tonumber(value)
end

local function read()
  trade.mine, trade.theirs = {}, {}
  for i = 1, SLOTS do
    trade.mine[i], trade.theirs[i] = info("Player", i), info("Target", i)
  end
  local n = {}
  for i = 1, MOST do
    local x = trade.mine[i]
    if x and x.item then
      n[x.item] = (n[x.item] or 0) + x.count
      trade.saw[x.item] = math.max(trade.saw[x.item] or 0, n[x.item])
    end
  end
  trade.myMoney, trade.theirMoney = money("GetPlayerTradeMoney"), money("GetTargetTradeMoney")
end

local function owed(partner)
  local out = {}
  for _, r in ipairs(rows()) do
    if r.state == "bags" and not r.over and r.purpose and r.who == partner then out[#out + 1] = r end
  end
  return out
end

local function awarded(r, partner)
  local e = r.award and V.Entries()[r.award]
  return e and e.who == partner and not L.Undone(V.Entries())[r.award] and true or false
end

-- my side holds exactly what was placed
local function exact()
  for i = 1, SLOTS do
    local p, x = trade.placed[i], trade.mine[i]
    if p then
      if not (x and x.item == p.item and x.count == 1) then return false end
    elseif x ~= nil then
      return false
    end
  end
  return true
end

local function stillRight()
  for _, p in pairs(trade.placed) do
    local r = find(p.row)
    if not (r and r.state == "bags" and r.who == trade.partner and (r.purpose ~= "won" or awarded(r, trade.partner))) then return false end
  end
  return true
end

-- why the addon does not accept by itself, or nil when every condition holds
local function refusal()
  local who = trade.partner
  if trade.pending or not next(trade.placed) then return "" end
  if not stillRight() then return "! The award changed: cancel this trade." end
  if not exact() then return "! Not what was won: check before you press Trade." end
  for i = 1, SLOTS do
    local x = trade.theirs[i]
    if x ~= nil then return ("! %s put %s in the trade: not accepted by itself."):format(who, x and x.name or "something") end
  end
  if not (trade.myMoney and trade.theirMoney) then return "! The gold in the trade cannot be read: not accepted by itself." end
  if trade.myMoney ~= 0 or trade.theirMoney ~= 0 then return "! Gold is in the trade: not accepted by itself." end
  if not V.Group()[who] then return "! " .. who .. " is not in the raid: not accepted by itself." end
  for _, p in pairs(trade.placed) do
    if not awarded(find(p.row), who) then return "Not an award: press Trade yourself." end
  end
  if V.pick and not U.Try(V.pick, "Accepts") then return "Accepting by itself is off: press Trade." end
  if V.testing then return "Tutorial: nothing is accepted." end
  if not (V.pick and U.Try(V.pick, "Master")) then return "You are not the loot master: press Trade." end
  if V.Locked() then return "! Boss fight: press Trade yourself." end
  if noAccept or not fn("AcceptTrade") then return "The game does not let the addon accept: press Trade yourself." end
  if not trade.theyAccept then return "Waits for " .. who .. " to press Trade." end
end

local function refused()
  noAccept = true
  if not saidAccept then
    saidAccept = true
    say("the game does not let the addon accept a trade: press Trade yourself.")
  end
  if trade then paintTrade() end
end

local function accept()
  if not (trade and not trade.tried and not trade.closing) then return end
  read()
  if refusal() then return end
  local now = trade
  now.tried = true
  now.accepting = true
  if not pcall(AcceptTrade) then return refused() end
  later(3, function()
    if trade == now and not now.closing and now.accepting and not now.iAccept and now.theyAccept then refused() end
  end)
end

-- the copy the row was made for (one item can have several suffixes), else any copy of the item
local function freeSlot(found, r, used)
  local locked, any
  for _, s in ipairs(found) do
    local key = s.bag * 100 + s.slot
    if s.item == r.item and s.time ~= "bound" and not used[key] then
      if s.locked ~= false then locked = true
      elseif same(s.link, r.link) then any = s break
      else any = any or s end
    end
  end
  if any then used[any.bag * 100 + any.slot] = true end
  return any, locked
end

-- the game shows the item: only then it counts as placed
local function confirm()
  local p = trade and trade.pending
  local x = p and info("Player", p.nr)
  if not (x and x.item == p.item) then return false end
  trade.placed[p.nr], trade.pending = p, nil
  return true
end

-- one item at a time: the next one waits until the game shows this one
local function place()
  if not trade or trade.closing or trade.pending or V.testing then return end
  local todo = owed(trade.partner)
  if #todo == 0 then return end
  local found = bags() or {}
  local retry
  for n = 1, math.min(MOST, #todo) do
    local r, used, done = todo[n], {}, false
    for _, p in pairs(trade.placed) do
      used[p.slot] = true
      done = done or p.row == r.id
    end
    if not done and not trade.skip[r.id] then
      local s, locked = freeSlot(found, r, used)
      local nr = 1
      while nr <= MOST and (trade.placed[nr] or info("Player", nr) ~= nil) do nr = nr + 1 end
      local note
      if not s then
        note = locked and "! " .. nameOf(r) .. " is busy in your bags: drag it in yourself." or "! " .. nameOf(r) .. " is not in your bags."
        if locked and not trade.retried then retry = true else trade.skip[r.id] = true end
      elseif s.count > 1 or nr > MOST or not (has(C_Container, "PickupContainerItem") and fn("ClickTradeButton"))
        or fn("CursorHasItem") and CursorHasItem() then
        note, trade.skip[r.id] = "! Drag " .. nameOf(r) .. " in yourself.", true
      else
        local p = { nr = nr, row = r.id, item = r.item, slot = s.bag * 100 + s.slot }
        trade.pending = p
        local ok = pcall(function()
          C_Container.PickupContainerItem(s.bag, s.slot)
          ClickTradeButton(nr)
        end)
        trade.why[r.id] = nil
        if not (ok and confirm()) then
          local now = trade
          later(ok and 1 or 0, function()
            if trade ~= now or now.pending ~= p then return end
            if not confirm() then
              if fn("ClearCursor") then pcall(ClearCursor) end
              now.pending, now.skip[p.row], now.why[p.row] = nil, true, "! Drag " .. nameOf(r) .. " in yourself."
            end
            place()
          end)
          break
        end
      end
      if note then trade.why[r.id] = note end
    end
  end
  trade.notes = {}
  if #todo > MOST then
    trade.notes[1] = ("! %s has %d items: %d are in this trade, trade again for the other %d."):format(trade.partner, #todo, MOST, #todo - MOST)
  end
  for _, r in ipairs(todo) do trade.notes[#trade.notes + 1] = trade.why[r.id] end
  read()
  paintTrade()
  if retry then
    local now = trade
    now.retried = true
    later(1, function() if trade == now then place() end end)
  end
end

local function count(found, item)
  local n = 0
  for _, s in ipairs(found or {}) do
    if s.item == item then n = n + s.count end
  end
  return n
end

local function hook(all, ...)
  for _, f in ipairs(all) do U.Try({ f = f }, "f", ...) end
end

local function failed(reason)
  if not trade.partner then return end
  local still = {}
  for _, r in ipairs(owed(trade.partner)) do still[#still + 1] = nameOf(r) end
  if #still > 0 then
    say(("trade with %s did not go through%s: %s is still to trade."):format(trade.partner, reason and " (" .. reason .. ")" or "",
      table.concat(still, ", ")))
  end
  if mem.theirs[trade.partner] then mem.failed[trade.partner] = reason or "cancelled" end
end

-- Did it go through? The game's notice, or the bags: an own item of the trade is gone, or one of theirs came.
-- In the real game the notice alone was not enough, and the sides can be empty before the close.
local function through(now, found)
  if now.done then return true end
  if not (now.before and found) then return false end
  for item in pairs(now.saw) do
    if count(found, item) < count(now.before, item) then return true end
  end
  for i = 1, MOST do
    local x = now.last and now.last[i]
    if x and x.item and count(found, x.item) > count(now.before, x.item) then return true end
  end
  return false
end

-- once, a moment after the window closed: the order of notice, bags and close is not known
local function settle()
  if not trade then return end
  local now, found = trade, bags()
  if not through(now, found) then
    failed(now.reason)
  else
    local partner, received, theirs = now.partner, {}, now.last or now.theirs
    for i = 1, MOST do
      local x = theirs[i]
      if x and x.item then received[#received + 1] = { item = x.item, count = x.count } end
    end
    mem.failed[partner or ""] = nil
    for item, n in pairs(now.saw) do
      local gone = now.before and found and count(now.before, item) - count(found, item) or 0
      local theirs, others = {}, {}
      for _, r in ipairs(rows()) do
        if r.item == item and r.state == "bags" then
          table.insert(r.purpose and r.who == partner and theirs or others, r)
        end
      end
      if gone < n and #theirs > 0 then
        say(("trade with %s: %s is still in your bags, not marked as handed over."):format(partner, nameOf(theirs[1])))
      end
      local can = math.min(n, gone)
      for _, r in ipairs(theirs) do
        if can > 0 then
          can = can - 1
          local key = r.award or "r" .. r.id
          r.state, r.handed = "handed", V.Now()
          mem.said[r.id] = nil
          send(("H;%d;%s;%s"):format(r.item, key, partner))
          hook(handedTo, r, partner, received)
        end
      end
      -- to another officer: he holds it from now on, and the award goes with it
      if V.Officer(partner) then
        for _, r in ipairs(others) do
          if can > 0 then
            can = can - 1
            local key = r.award or "r" .. r.id
            mem.said[r.id] = nil
            take(r)
            send(("H;%d;%s;%s"):format(r.item, key, partner))
          end
        end
      end
    end
    local claims = mem.theirs[partner]
    for _, x in ipairs(received) do
      for key, c in pairs(claims or {}) do
        if c.item == x.item and c.who == V.Me() then claims[key] = nil break end
      end
    end
    hook(tradedTo, partner, received)
  end
  trade = nil
  if strip then strip:Hide() end
  H.Scan()
  H.Changed()
  if shown(won) then paintWon() end
end

-- true while the bags still hold what was on my side
local function lagging()
  if not ((trade.done or trade.last) and trade.before) then return false end
  local found = bags()
  for item, n in pairs(trade.saw) do
    if count(trade.before, item) - count(found, item) < n then return true end
  end
  return false
end

local function closing(tries)
  local now = trade
  later(1, function()
    if trade ~= now then return end
    if tries < 3 and lagging() then return closing(tries + 1) end
    settle()
  end)
end

local function opened()
  if trade then settle() end
  local partner = main.unitName("NPC")
  asked = nil
  trade = { partner = partner, mine = {}, theirs = {}, placed = {}, notes = {}, skip = {}, why = {},
    saw = {}, before = bags() }  -- saw: the most of each item that lay on my side
  read()
  if not partner or not officer() then return end
  if #owed(partner) == 0 or not V.Group()[partner] then return end
  local now = trade
  later(0.2, function() if trade == now then place() end end)
end

local function changedSides()
  if not trade or trade.closing then return end
  trade.theyAccept, trade.iAccept, trade.tried = false, false, false
  read()
  if confirm() then
    local now = trade
    later(0, function() if trade == now then place() end end)
  end
  if strip then paintTrade() end
end

local EVENTS = {
  TRADE_SHOW = opened,
  TRADE_PLAYER_ITEM_CHANGED = changedSides,
  TRADE_TARGET_ITEM_CHANGED = changedSides,
  TRADE_MONEY_CHANGED = changedSides,
  TRADE_ACCEPT_UPDATE = function(me, them)
    if not trade or trade.closing then return end
    read()
    trade.iAccept, trade.theyAccept = plain(me) == 1, plain(them) == 1
    if trade.iAccept or trade.theyAccept then trade.last = trade.theirs end  -- their side as it was agreed on
    if strip then paintTrade() end
    if trade.theyAccept and not trade.iAccept and next(trade.placed) then
      local now = trade
      later(1, function() if trade == now and now.theyAccept then accept() end end)
    end
  end,
  TRADE_CLOSED = function()
    if not trade or trade.closing then return end
    trade.closing = true
    if strip then strip:Hide() end
    closing(0)
  end,
  UI_INFO_MESSAGE = function(_, text)
    if trade and type(ERR_TRADE_COMPLETE) == "string" and plain(text) == ERR_TRADE_COMPLETE then trade.done = true end
  end,
  UI_ERROR_MESSAGE = function(_, text)
    if trade then trade.reason = plain(text)
    elseif asked and GetTime() - asked.at < 2 then
      mem.failed[asked.name], asked = plain(text), nil
    end
  end,
  ADDON_ACTION_FORBIDDEN = function(addon)
    if plain(addon) == "SlowPatrolRaidTools" and trade and trade.accepting then refused() end
  end,
  BAG_UPDATE_DELAYED = function() H.Scan() end,
  GROUP_ROSTER_UPDATE = function() H.Changed() end,
  PLAYER_REGEN_DISABLED = function() fight = true H.Changed() end,
  PLAYER_REGEN_ENABLED = function() fight = false H.Scan() H.Changed() end,
  PLAYER_ENTERING_WORLD = function() fight = false H.Changed() end,
}
EVENTS.ADDON_ACTION_BLOCKED = EVENTS.ADDON_ACTION_FORBIDDEN

function H.Event(event, ...)
  if not db then return end
  if V.testing then
    if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then fight = event == "PLAYER_REGEN_DISABLED" end
    return
  end
  if EVENTS[event] then EVENTS[event](...) end
end

-- ---------------------------------------------------------------- messages

local function showWon()
  if not won then H.BuildWon() end
  won:Show()
  paintWon()
  H.Beat()
end

function H.Message(text, channel, sender)
  if text == "Q v" or text:find("^A ") then return U.Try(V, "Who", text, channel, sender) end  -- /sp who
  if text:find("^[GX] ") then return U.Try(V.pick, "Message", text, channel, sender) end  -- group loot, disenchanted
  if not db or channel ~= "RAID" then return end
  local from = V.Resolve(sender, V.Group())
  if not from or from == V.Me() then return end
  if text == "Q" then
    mem.said = {}
    return H.Changed()
  end
  if not V.Officer(from) then return end
  local claims = mem.theirs[from] or {}
  local item, key, purpose, secs, who = text:match("^I;(%d+);([^;]+);(%a+);([%d%-]+);(.+)$")
  if item then
    local old = claims[key]
    if who == V.Me() then db.handMine = V.Now() end
    claims[key] = { item = tonumber(item), purpose = purpose, who = who, till = tonumber(secs) and V.Now() + tonumber(secs) or nil }
    mem.theirs[from] = claims
    if purpose == "de" or purpose == "bank" then U.Try(V, "Went", tonumber(item), purpose) end
    H.Changed()
    if who == V.Me() then
      if not (old and old.who == who) then showWon() elseif shown(won) then paintWon() end
    end
    return
  end
  local kind, i2, k2, rest = text:match("^([HW]);(%d+);([^;]+);(.+)$")
  if not kind then return end
  local c = claims[k2]
  claims[k2] = nil
  -- taken back (or never traded): it no longer reads as gone to the disenchanter or the bank
  if kind == "W" and c and (c.purpose == "de" or c.purpose == "bank") then U.Try(V, "Went", c.item, nil) end
  if kind == "H" and rest == V.Me() then mem.released[k2], db.handUsed[k2] = true, nil end
  if kind == "W" and rest == "changed" and c and c.who == V.Me() then
    mem.changed[#mem.changed + 1] = { item = tonumber(i2), till = V.Now() + 10 }
  end
  H.Changed()
  if shown(won) then paintWon() end
end

-- ---------------------------------------------------------------- the trade's strip

local STRIP = 380

paintTrade = function()
  if not trade or trade.closing or not trade.partner or V.testing and not V.fake then return end
  local who, names, any = trade.partner, {}, nil
  local todo = owed(who)
  for i = 1, MOST do
    local p = trade.placed[i]
    if p then
      local r = find(p.row)
      names[#names + 1] = "\194\183 " .. (r and nameOf(r) or V.ItemName(p.item))
    end
  end
  any = next(trade.placed) or #trade.notes > 0 or officer() and #todo > 0
  if not any then
    if strip then strip:Hide() end
    return
  end
  if not strip then
    strip = V.Window("SlowPatrolTrade", "lootTrade", "DIALOG", 20, -520)
    strip.by = "TradeFrame"
    strip.words = U.Text(strip, T.body, T.white, true)
    strip.words:SetPoint("TOPLEFT", T.pad, -40)
    strip.words:SetWidth(STRIP - 2 * T.pad)
  end
  V.Title(strip, "Trade with " .. who)
  local out, why = {}, refusal()
  local all = not trade.pending and #trade.notes == 0 and exact() and next(trade.placed) and true
  if why and why:find("^!") then
    out[#out + 1] = "|cffffb454" .. why .. "|r"
  elseif all then
    local allWon = true
    for _, p in pairs(trade.placed) do
      local r = find(p.row)
      allWon = allWon and r and r.purpose == "won"
    end
    out[#out + 1] = "|cff58d6ae" .. (allWon and "\226\156\147 Exactly what " .. who .. " won. Press Trade." or "\226\156\147 Everything for " .. who .. " is in. Press Trade.") .. "|r"
    if why and why ~= "" then out[#out + 1] = why end
  end
  for _, n in ipairs(trade.notes) do out[#out + 1] = "|cffffb454" .. n .. "|r" end
  for _, n in ipairs(names) do out[#out + 1] = n end
  strip.words:SetText(table.concat(out, "\n"))
  strip:SetSize(STRIP, 40 + math.ceil(strip.words:GetStringHeight() or 0) + T.pad)
  strip:Show()
end

-- ---------------------------------------------------------------- the winner's strip

local WON = 440

local function openTrade(name)
  if V.testing then return say("learning: no trade is opened.") end
  local unit = member(name)
  if unit and fn("InitiateTrade") and not fighting() then
    asked = { name = name, at = GetTime() }
    if not pcall(InitiateTrade, unit) then say("not possible: target " .. name .. " and trade by hand.") end
  end
end

-- -> the words of one holder's line, and why its button is grey
local function wonLine(holder, claims)
  local names, soon, purpose = {}, nil, claims[1].purpose  -- soon: the first that runs out within the hour
  table.sort(claims, function(a, b) return a.item < b.item end)
  for i, c in ipairs(claims) do
    names[i] = V.ItemName(c.item)
    if c.till and c.till - V.Now() < 3600 then soon = math.min(soon or c.till, c.till) end
  end
  local who, items = V.Color(holder), table.concat(names, ", ")
  local has_ = purpose == "de" and ("%s has %d item%s for you to disenchant."):format(who, #claims, #claims == 1 and "" or "s")
    or #claims == 1 and ("%s has %s for you."):format(who, items) or ("%s has %d items for you: %s."):format(who, #claims, items)
  local words, why = has_, nil
  if fighting() then
    words, why = "! In combat: trade " .. who .. " after the fight.", "In combat"
  else
    local unit, online, zone = member(holder)
    local myZone = unit and not V.testing and select(3, member(V.Me()))
    if not unit then words, why = "You are not in the raid with " .. who .. ".", "Not in the raid with " .. holder
    elseif not online then words, why = who .. " is offline. " .. items .. " waits for you.", holder .. " is offline"
    elseif zone and myZone and zone ~= myZone then words, why = who .. " is somewhere else: " .. zone .. ".", holder .. " is somewhere else"
    elseif trade and not trade.closing then words, why = "Finish the open trade first.", "A trade is open"
    else
      local is = near(unit)
      if is == false then words, why = "Walk to " .. who .. " to get " .. items .. ".", "Get closer to " .. holder
      elseif is == nil then words, why = has_ .. " Range unknown: trade " .. who .. " by hand.", "Range unknown" end
    end
  end
  if soon then
    words = (soon - V.Now() <= SOON and "! " or "") .. ("%d min left: "):format(math.max(0, math.floor((soon - V.Now()) / 60))) .. words
  end
  if mem.failed[holder] then words = words .. "\nThe trade did not go through: " .. mem.failed[holder] .. ". Try again." end
  return words, why, soon and true
end

function H.BuildWon()
  won = V.Window("SlowPatrolWon", "lootWon", "DIALOG", 0, -90, "TOP")
  won.again = "/sp won"
  won.lines, won.high = {}, {}
end

paintWon = function()
  if not shown(won) then return end
  V.Title(won, "Your loot")
  local claims, holders = mine(), {}
  for holder in pairs(claims) do holders[#holders + 1] = holder end
  table.sort(holders)
  local y, n = 40, 0
  local function line()
    n = n + 1
    local l = won.lines[n]
    if not l then
      l = { words = U.Text(won, T.body, T.white, true), button = U.Button(won, "Trade", function(self) openTrade(self.target) end) }
      l.words:SetWidth(WON - 2 * T.pad)
      won.lines[n] = l
    end
    return l
  end
  local function put(l, words, urgent)
    U.Ink(l.words, urgent and T.red or T.white)
    l.words:SetText(words)
    l.words:ClearAllPoints()
    l.words:SetPoint("TOPLEFT", T.pad, -y)
    l.words:Show()
  end
  for _, holder in ipairs(holders) do
    local l = line()
    local words, why, urgent = wonLine(holder, claims[holder])
    put(l, words, urgent)
    -- room for three lines from the start, and never less than it had: the button stays where it is
    won.high[holder] = math.max(won.high[holder] or 3 * math.ceil(T.body * 1.2), math.ceil(l.words:GetStringHeight() or 0))
    y = y + won.high[holder] + 6
    local b = l.button
    if b.target ~= holder then
      b.target, b.first = holder, nil
      b:SetText("Trade with " .. holder)
    end
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", -T.pad, -y)
    U.Able(b, why, true)
    b:Show()
    y = y + T.high + 10
  end
  local gone = false
  for i = #mem.changed, 1, -1 do
    local c = mem.changed[i]
    if c.till <= V.Now() then
      table.remove(mem.changed, i)
      gone = true
    else
      local l = line()
      put(l, "The award of " .. V.ItemName(c.item) .. " was changed.")
      y = y + math.ceil(l.words:GetStringHeight() or 0) + 6
      l.button:Hide()
    end
  end
  for i = n + 1, #won.lines do
    won.lines[i].words:Hide()
    won.lines[i].button:Hide()
  end
  if n == 0 then return won:Hide() end
  won:SetSize(WON, y + 4)
end

-- who holds what for this player: {holder, items = {{item, purpose, till}}, why (no trade now)}, by holder; and how many awards were changed
function H.Held()
  local out, claims = {}, db and mine() or {}
  for holder, list in pairs(claims) do
    local _, why = wonLine(holder, list)
    out[#out + 1] = { holder = holder, items = list, why = why }
  end
  table.sort(out, function(a, b) return a.holder < b.holder end)
  local changed = 0
  for _, c in ipairs(db and mem.changed or {}) do
    if c.till > V.Now() then changed = changed + 1 end
  end
  return out, changed
end

function H.Shown() return listed() == "now" end
function H.WonShown() return shown(won) and true or false end

function H.Won()
  if not db then return end
  if not next(mine()) and #mem.changed == 0 then return say("nobody holds loot for you.") end
  showWon()
end

-- ---------------------------------------------------------------- the list

local function timeWords(r)
  if r.over or r.state ~= "bags" then return "-" end
  if r.free then return "no limit" end
  local s = secondsLeft(r)
  if r.unknown or not s then return "? time unknown" end
  s = math.max(0, math.floor(s / 60 + 0.5))
  local words = s >= 60 and ("%d h %d min"):format(math.floor(s / 60), s % 60) or s .. " min"
  return s <= SOON / 60 and "! " .. words or words
end

local function voteWords(r)
  for _, v in ipairs(V.master and V.master.votes or {}) do
    if v.id == r.vote and not v.awarded and not v.settled then
      if not v.open then return "vote closed: award it", v end
      return V.Locked() and "vote paused" or ("vote open \194\183 %ds"):format(math.max(0, math.ceil(v.ends - GetTime() - 0.01))), v
    end
  end
  for _, v in ipairs(V.votes) do
    if v.item == r.item and v.from ~= V.Me() and not v.closed then return V.Locked() and "vote paused" or "vote open", nil end
  end
end

-- the first of the names who is in the raid and online
local function present(a, b)
  for _, name in ipairs({ a or false, b or false }) do
    if name then
      local unit, online = member(name)
      if unit and online then return name end
    end
  end
end

local function names()
  if not (V.pick and V.pick.Names) then return {} end
  return U.Try(V.pick, "Names") or {}
end

local function where(r, unit, online)
  if not unit then return "not in the raid", r.who .. " is not in the raid" end
  if not online then return "offline", r.who .. " is offline" end
  if fighting() then return "in a fight", "In a fight: trading goes on after it." end
  local is = near(unit)
  if is == true then return "near" end
  if is == false then return "far", "Get closer to " .. r.who end
  return "? range unknown", "Range unknown: trade " .. r.who .. " by hand"
end

local function reasons(anchor, onPick)
  local out = {}
  for i, x in ipairs(L.REASONS) do out[i] = { x[2], x[1] } end
  V.master.Choose(anchor, out, onPick)
end

local ACT = {
  back = function(r) H.Send(r.id) end,
  trade = function(r) openTrade(r.who) end,
  undo = function(r, b) reasons(b, function(why) V.master.Change(r.award, "undo", why) end) end,
  off = function(r) take(r) H.Changed() end,
}

local WORDS = { back = "Back", trade = "Trade", undo = "Undo", off = "Take off" }

-- what one row of the list says and offers: {kind, top, bottom (the state in words), acts = {words, why grey, lit, what a press does},
-- de and bank (who takes it), tier, gp, where}; notes collects the reasons to be read
function H.Describe(r, notes)
  local function grey(why)
    if why then notes[why] = true end
    return why
  end
  local locked = V.Locked() and V.LOCK or nil
  local function act(kind, why, lit)
    return { WORDS[kind], why, lit, function(b) local row = find(r.id) if row then ACT[kind](row, b) end end }
  end
  if r.state == "gone" then
    return { kind = "gone", top = "! not in your bags any more", acts = { act("off"), r.award and act("undo", grey(locked)) or nil } }
  end
  if r.over then
    return { kind = "over", top = "! trade time over: bound to you", acts = { r.award and act("undo", grey(locked)) or act("off") } }
  end
  local me = V.Me()
  if r.purpose then
    local out = { kind = r.purpose, acts = {},
      top = r.purpose == "won" and "won by " .. V.Color(r.who)
        or (r.purpose == "de" and "for the disenchanter" or "for the guild bank") .. " \194\183 " .. V.Color(r.who) }
    local e = r.award and V.Entries()[r.award]
    if e then
      local tier = L.Tier(V.Settings().tiers, e.tier)
      out.tier, out.gp = tier and tier.label, e.gp and e.gp .. " GP"
    end
    local at
    if r.who ~= me then
      local why
      at, why = where(r, member(r.who))
      if fighting() then grey(why) end
      out.acts[1], out.where = act("trade", why, not why), at
    end
    out.acts[#out.acts + 1] = r.purpose == "won" and act("undo", grey(locked)) or act("back")
    local words = {}
    if out.tier then words[#words + 1] = out.tier end
    words[#words + 1] = at
    out.bottom = table.concat(words, " \194\183 ")
    return out
  end
  local vote, v = voteWords(r)
  if v and v.open then return { kind = "vote", top = vote, acts = {} } end
  if vote and not v then return { kind = "vote", top = vote, acts = {} } end  -- another officer's
  local n = names()
  local de, bank = present(n.de, n.de2), present(n.collector)
  local none = not (V.pick and V.pick.Names) and "Loot tonight is not there"
  -- a closed vote comes this way too: with nobody wanting it, the disenchanter and the bank take it from the same row
  return { kind = v and "closed" or "bags", top = vote or "in your bags", acts = {},
    de = { "de", grey(none or not de and (n.de or n.de2) and "No disenchanter in the raid" or not de and "No disenchanter set" or nil), false, de,
      function() H.Send(r.id, "de", de) end },
    bank = { "bank", grey(none or not bank and n.collector and "No collector in the raid" or not bank and "No collector set" or nil), false, bank,
      function() H.Send(r.id, "bank", bank) end } }
end

-- under an hour left to trade: shown in red
function H.Urgent(r)
  local s = r.state == "bags" and not r.over and not r.free and not r.unknown and secondsLeft(r)
  return s and s < 3600 or false
end

function H.Time(r)
  local t = timeWords(r)
  return t ~= "-" and t or nil
end

-- the item is being given from this row
function H.Giving(rowId) mem.giving = rowId end

local PAGE = 29
local function addFrom(anchor, from, typeOne)
  local found = bags()
  if not found then
    say("your bags cannot be read.")
    return typeOne()
  end
  local have = {}
  for _, r in ipairs(rows()) do
    if r.state == "bags" and not r.over then have[r.item] = (have[r.item] or 0) + 1 end
  end
  local can = {}
  for _, s in ipairs(found) do
    s.time = s.time or H.TradeTime(s.bag, s.slot, plain((C_Container.GetContainerItemInfo(s.bag, s.slot) or {}).isBound))
    if s.time ~= "bound" then
      if (have[s.item] or 0) > 0 then have[s.item] = have[s.item] - 1 else can[#can + 1] = s end
    end
  end
  if #can == 0 then
    say("nothing else in your bags can be traded.")
    return typeOne()
  end
  table.sort(can, function(a, b) return (a.quality or 0) > (b.quality or 0) or (a.quality or 0) == (b.quality or 0) and a.item < b.item end)
  local out = {}
  for i = from, math.min(#can, from + PAGE - 1) do
    local s = can[i]
    out[#out + 1] = { s.link and s.link:match("%[(.-)%]") or V.ItemName(s.item), s }
  end
  if from + PAGE <= #can then out[#out + 1] = { "More...", false } end
  out[#out + 1] = { "Type an item", "type" }
  V.master.Choose(anchor, out, function(s)
    if s == "type" then return typeOne() end
    if not s then return addFrom(anchor, from + PAGE, typeOne) end
    local r = add(s.item, s.link, "added")
    r.seen = true
    setTime(r, s, V.Now())
    H.Changed()
  end)
end

local function tell()
  local n, order = {}, {}
  for _, r in ipairs(rows()) do
    if r.state == "bags" and r.purpose == "won" and r.who ~= V.Me() and not r.over then
      if not n[r.who] then order[#order + 1] = r.who end
      n[r.who] = (n[r.who] or 0) + 1
    end
  end
  if #order == 0 then return say("nothing won is waiting to be traded.") end
  local out = {}
  for i, who in ipairs(order) do out[i] = who .. " (" .. n[who] .. ")" end
  V.Say("Still to trade with " .. V.Me() .. ": " .. table.concat(out, ", ") .. ".")
end

function H.AddFrom(anchor, typeOne) addFrom(anchor, 1, typeOne) end
H.Tell = tell

function H.Show()
  if not db then return end
  if not officer() then return say("running loot is for officers") end
  if not V.testing then H.Scan() end
  link()
  V.master.Goto("now")
  H.Beat()
end

function H.Toggle()
  if not db then return end
  if not V.testing then H.Scan() end
  link()
  V.master.Toggle("now")
  H.Beat()
end

-- for the tour (LootTest.lua): the first line of the list, the strip's Trade button, the strip
function H.Part(what)
  if what == "line" then return V.master.Part("line") end
  if not shown(won) then return end
  if what == "strip" then return { won }, won, true end
  local l = won.lines[1]
  if l and l.button:IsShown() then return { l.button }, won end
end

function H.Hide()
  for _, w in pairs({ strip, won }) do w:Hide() end  -- the list is in the Loot window, which stays
end

-- ---------------------------------------------------------------- /sp test: the same list and strip, no bag or trade is touched

function H.Pretend(item, name, secs)
  if not V.testing then return end
  local r = add(item, nil, "added")
  r.name, r.seen, r.ends = name, true, V.Now() + secs
  H.Changed()
end

function H.PretendHanded(item)
  if not V.testing then return end
  for _, r in ipairs(rows()) do
    if r.item == item and r.state == "bags" and r.purpose then
      r.state, r.handed = "handed", V.Now()
      H.Changed()
      return
    end
  end
end

function H.PretendWon(holder, item)
  if not V.testing then return end
  mem.theirs[holder] = { pretend = { item = item, purpose = "won", who = V.Me() } }
  showWon()
end

-- true when an item was held for this player lately, or one was awarded to him
local function waiting()
  if db.handMine and V.Now() - db.handMine < KEEP then return true end
  local me = V.Me()
  for _, e in pairs(V.Entries()) do
    if e.kind == "gp" and e.item and e.who == me and V.Now() - e.t < KEEP then return true end
  end
  return false
end

function H.Loaded(shared, store)
  main = shared
  H.Use(store)
  local mineNow = {}
  for _, r in ipairs(type(store.hand) == "table" and store.hand or {}) do
    if type(r) == "table" and r.item and r.state then mineNow[#mineNow + 1] = r end
  end
  store.hand = mineNow
  later(2, function() H.Scan() H.Changed() end)
  -- after a login or /reload: who holds something for me. Asked only when something was, so that a quiet raid stays quiet,
  -- and only once the roster is there: before, no answer would be believed
  local function ask(tries)
    if not V.Guild() then
      if tries < 12 then later(5, function() ask(tries + 1) end) end
    elseif not V.testing and waiting() then
      send("Q")
    end
  end
  later(4, function() ask(1) end)
end

V.hand = H
ns.LootHand = H
return H
