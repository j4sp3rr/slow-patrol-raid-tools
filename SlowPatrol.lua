local _, ns = ...
if setfenv and ns.RaidEnv then setfenv(1, ns.RaidEnv) end
local Text = ns.Text
local Raid = ns.Raid  -- the raid night (Raid.lua)
-- loot: everybody's part, the officer's part, the raid night, the test mode. Any of them may be missing or broken: only ever called through U.Try
local Vote, Master, Night, Test = ns.LootVote, ns.LootMaster, ns.LootNight, ns.LootTest
local Hand, Pick = ns.LootHand, ns.LootPick
local Hub = ns.Hub  -- the bar of windows, the page list and their pages; without it this file's own window is all there is
local U = ns.UI
local T = U.T

local GAP, TIMEOUT, TICK = 1.6, 5, 0.25
local ROW = T.row
local WHISPER_AGE = 12 * 3600
local MAX_BYTES = 255  -- one chat message
local UNREADABLE = "not readable right now"
local SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }  -- no shirt, no tabard
local HIDDEN = { declined = true, declined_full = true, declined_delisted = true, invitedeclined = true,
  cancelled = true, timedout = true, failed = true }
-- "level" is character level (search list only); "extra" is applicant/raid in the group list and the
-- spec in the search list; "result" is for the group list only, the search list has its buttons there.
-- The widths are the least: a column is as wide as its widest text
local COLUMNS = { { "name", 150 }, { "level", 35 }, { "role", 110 }, { "extra", 80 }, { "fit", 28 }, { "gear", 40 },
  { "bis", 38 }, { "ilvl", 32 }, { "result", 200 } }
local EDGE = 12 + 34  -- left of a list, and right of it with the scroll bar
local BASE = 10 + T.high + 10  -- the lowest line above the buttons
local RAIDS = 114              -- Blizzard's own number for the raids category, the only one the addon names
local ANSWER = 15              -- seconds a search may take (LFG Forever's limit; Blizzard has none)

local HEADS = {
  search = { "Name", "Level", "Role", "Spec", "Fit", "Gear", "BiS", "iLvl", "" },
  whispers = { "Name", "Level", "", "Spec", "Fit", "Gear", "BiS", "iLvl", "Their message" },
  group = { "Name", "", "Role", "Where", "Fit", "Gear", "BiS", "iLvl", "Result" },
}

-- how a search of ours went; nothing is kept of it
local function tell(how, why) end

local inspected = {}  -- name -> {ilvl, status, text}, this session only
local run             -- the running "Inspect raid"
local win, box, listScroll, boxScroll, list, note, title, info, readButton, whisperBox, whisperLabel
local head, heads, lines = nil, {}, {}
local views, bottom = {}, {}  -- the tabs, every button of the page
local raidButton, searchButton, copyButton, pasteButton, moreButton, clearButton, backButton, hint, tabLine
local status, status2, emptyHead, emptyText
local showing = "list"        -- "list", "box" (copy, paste) or "raid" (the raid night)
local wide, corner = T.wide, 0  -- the window; what the raid night has in its top right corner
local boxText
-- with Hub.lua: the gear check is the page Recruit and the raid night the page Bosses, both in body; at = which of them shows
local body, hubbed, at
local recruit, bosses, inspectButton  -- which of the two parts is built
local scoresButton                    -- Recruit: Raid 1 or Raid 2, above the zone list
local SCORES = { "Raid 1", "Raid 2" }
local lastView = "search"             -- the Recruit page's own view
local whispered = {}  -- name -> last message sent, this session only
local view = "search"
local found, hiddenResults, underLevel = {}, 0, 0  -- solo players of the last search in the client
-- our own search: running (the buttons wait), pending (answered, not read yet), ending of the last one, label (the zone it searched)
local search = { token = 0 }
local greys, refresh, paint, room, listWide  -- written further down
local trial, kept  -- the tour (LootTest.lua): invented results, scores, whispers and players in place of the saved ones; what was there

-- no Tour to ask: still nothing goes out
local function refusedInTour(would)
  local v = ns.LootVote
  return v and v.testing and (not v.Tour or v.Tour(would))
end
local boxNames  -- the copy box holds the list's names: it goes on with "3 Paste answer"
local searchQueued = false
local cleared = false  -- after "Clear" the old search stays away until Refresh or a new search
local itemsMissing, itemsQueued, refreshQueued = false, false, false
local listed = 0  -- players in the list that shows
local requested = {}  -- item ids asked for, once each
local applicants, applicantsDirty = {}, true  -- for the tooltip: the game's list is not walked on every one

-- A secret value may not even be tested, so this comes before anything else touches it.
local function secret(v) return issecretvalue and issecretvalue(v) end
local function plain(v) if secret(v) then return nil end return v end
local function readable(t)
  return not secret(t) and type(t) == "table" and not (canaccesstable and not canaccesstable(t))
end

local function say(text)
  if hubbed then U.Try(Hub, "Note", text) elseif note then note:SetText(text) end
end

local function groupUnits()
  local units = {}
  if IsInRaid() then
    for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
  elseif IsInGroup() then
    units[1] = "player"
    for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
  end
  return units
end

local function findUnit(guid)
  for _, unit in ipairs(groupUnits()) do
    local g = plain(UnitGUID(unit))
    if g == guid then return unit end
  end
end

-- name, or nil plus whether it was hidden from us
local function unitName(unit)
  local first, surname = UnitNameUnmodified(unit)
  if secret(first) or secret(surname) then return nil, true end
  if not first or first == "" or first == UNKNOWNOBJECT then return nil end
  if surname and surname ~= "" then first = first .. " " .. surname end
  return Text.Name(first)
end

local function isMe(unit) return plain(UnitIsUnit(unit, "player")) end

local function raidRows(out, have)
  local role = { TANK = "T", HEALER = "H", DAMAGER = "D" }
  for _, unit in ipairs(groupUnits()) do
    local name, hidden = unitName(unit)
    if hidden then
      out[#out + 1] = { where = "raid" }
    elseif name then
      local _, class = UnitClass(unit)
      local r = plain(UnitGroupRolesAssigned(unit))
      local ilvl = inspected[name] and inspected[name].ilvl
      if isMe(unit) then ilvl = select(2, GetAverageItemLevel()) end
      out[#out + 1] = { name = name, class = plain(class), ilvl = Text.Level(plain(ilvl)), roles = r and role[r] or "", where = "raid" }
      have[name] = true
    end
  end
end

-- false when the applicant list is hidden from us
local function applicantRows(out, have)
  if not (C_LFGList and C_LFGList.GetApplicants) then return true end
  local ids = C_LFGList.GetApplicants()
  if secret(ids) then return false end
  if ids == nil then return true end
  if not readable(ids) then return false end
  for _, id in ipairs(ids) do
    local info
    if not secret(id) then info = C_LFGList.GetApplicantInfo(id) end
    if not secret(id) and not secret(info) and info == nil then
    elseif not readable(info) then
      out[#out + 1] = { where = "applicant" }
    else
      local status, pending = plain(info.applicationStatus), plain(info.pendingApplicationStatus)
      if not (status and HIDDEN[status] and not pending) then
        for k = 1, plain(info.numMembers) or 1 do
          local name, class, _, _, ilvl, _, tank, healer, damage = C_LFGList.GetApplicantMemberInfo(id, k)
          if secret(name) then
            out[#out + 1] = { where = "applicant" }
          elseif name then
            name = Text.Name(name)
            if not have[name] then
              out[#out + 1] = { name = name, class = plain(class), ilvl = Text.Level(plain(ilvl)),
                roles = Text.Roles(plain(tank), plain(healer), plain(damage)), where = "applicant" }
              have[name] = true
            end
          end
        end
      end
    end
  end
  return true
end

-- Forever gives the class's own name as the spec ("Warlock", seen in the client): that is no spec
local function specOf(spec, class)
  if not spec or spec == "" or not class then return nil end
  local male, female = LOCALIZED_CLASS_NAMES_MALE or {}, LOCALIZED_CLASS_NAMES_FEMALE or {}
  if spec:upper() == class or spec == male[class] or spec == female[class] then return nil end
  return spec
end

-- Found players belong to their zone. The game holds the results of one search: owner is the zone they were found for, asked the zone
-- of our own search while its answer is out (then what the game holds is not read), lists what each zone's last search found
-- shown: the zone `found` was made for. One table: the file is at Lua's limit of locals
local Z = { lists = {} }
local zone  -- written further down

-- the game's last search -> single players of every level, and how many cannot be read; nil when it gives nothing
function Z.game()
  if not (C_LFGList and C_LFGList.GetFilteredSearchResults) then return end
  local _, ids = C_LFGList.GetFilteredSearchResults()
  if secret(ids) then return {}, 1 end
  if not readable(ids) then return end
  local players, unread = {}, 0
  for _, id in ipairs(ids) do
    local r
    if not secret(id) then r = C_LFGList.GetSearchResultInfo(id) end
    local gone = not secret(id) and not secret(r) and r == nil
    local n = readable(r) and plain(r.numMembers)
    if gone then
    elseif not n then
      unread = unread + 1
    elseif n == 1 and not plain(r.hasSelf) and not plain(r.isDelisted) then
      local p = C_LFGList.GetSearchResultPlayerInfo(id, 1)
      -- the name exactly as the client has it goes to InviteUnit
      local raw = readable(p) and (plain(r.leaderName) or plain(p.name))
      if not raw then
        unread = unread + 1
      else
        local offered = readable(p.lfgRoles) and p.lfgRoles or {}
        players[#players + 1] = { name = Text.Name(raw), invite = raw, class = plain(p.classFilename),
          level = Text.Level(plain(p.level)), listedSpec = specOf(plain(p.specName), plain(p.classFilename)),
          roles = Text.Roles(plain(offered.tank), plain(offered.healer), plain(offered.dps)) }
      end
    end
  end
  return players, unread
end

-- the game's results are taken for their zone: at its answer, a change of one, or "Reread the last search"
function Z.take()
  if not Z.owner or cleared then return end
  local players, unread = Z.game()
  if players then Z.lists[Z.owner] = { players = players, unread = unread } end
end

-- the players of the zone that is picked; never searches
local function readSearch()
  found, hiddenResults, underLevel, Z.shown = {}, 0, 0, zone()
  if trial then
    for _, p in ipairs(trial.searched and trial.found or {}) do
      local who = {}
      for k, v in pairs(p) do who[k] = v end
      found[#found + 1] = who
    end
    return
  end
  if cleared then return end
  local list = Z.lists[Z.shown]
  if not list then return end
  hiddenResults = list.unread
  for _, p in ipairs(list.players) do
    if SlowPatrolDB.level60 ~= false and p.level and p.level ~= 60 then  -- an unknown level stays
      underLevel = underLevel + 1
    else
      local who = {}
      for k, v in pairs(p) do who[k] = v end
      found[#found + 1] = who
    end
  end
end

local function collect()
  if trial then return trial.rows, true end
  local out, have = {}, {}
  raidRows(out, have)
  local ok = applicantRows(out, have)
  return out, ok
end

-- what is saved, or the tour's invented stand-in for it
local function store() return trial or SlowPatrolDB end

-- the zone Recruit is about: the one picked or last pasted, else the pasted groups', else the first
function zone()
  return store().zone or Raid and Raid.Title and Text.ZoneOf(U.Try(Raid, "Title")) or Text.ZONES[1]
end

-- the website's text of that zone, or nil
local function pasted()
  local texts = store().texts
  return texts and texts[zone()]
end

-- what is chosen by hand holds until the next paste of groups or /reload (neither is saved): Z.hand, Z.any
-- the pasted groups, the real group and the paste they are from; the tour has its own
function Z.live()
  if trial then
    local t = trial.live
    if t then return t.data, t.members, t end
    return
  end
  local data, members = U.Try(Raid, "Group")
  return data, members, U.Try(Raid, "BroughtAt")
end

-- Recruit's scores worked out from who is missing, when the pasted groups are of the zone that shows and carry the line for it:
-- weights, the raid's number, whether there are two. nil otherwise
function Z.needs()
  local data, members, paste = Z.live()
  if not (data and data.needs) then return end
  if Z.line ~= data.needs then Z.line, Z.parsed = data.needs, Text.ParseNeeds(data.needs) end
  -- either title: the practice raid's groups are "Practice raid", its line is about the Barrow Deeps
  if Text.ZoneOf(Z.parsed.title) ~= zone() and Text.ZoneOf(data.title) ~= zone() then return end
  local me, raid = unitName("player"), nil
  if Z.hand and Z.hand.paste == paste then
    for _, r in ipairs(data.raids) do
      if r.no == Z.hand.no then raid = r end
    end
  end
  local own = U.Try(ns.Pug, "RaidOf", data, members, me) or U.Try(Raid, "Pick", data, me) or data.raids[1]
  raid = raid or own
  local here = Raid.Here(raid, members)
  -- only in the raid your group is does somebody from outside it stand in; another raid chosen by hand: just its own players
  if raid ~= own then here.extra, here.bench = {}, {} end
  for _, list in ipairs({ here.extra, here.bench }) do
    for _, p in ipairs(list) do p.spec = (store().results[p.name] or {}).spec end
  end
  local any = Z.any ~= nil and Z.any == paste
  local w = Text.Needs(Z.parsed, raid, here, U.Try(ns.Pug, "Roles", data.date), any, me)
  w.needs.raid, w.needs.two, w.needs.any, w.needs.paste = raid.no, #data.raids > 1, any, paste
  return w, raid.no, #data.raids > 1
end

-- the switch "Any damage dealer": on the page, grey with its reason while it changes nothing
function Z.switch()
  local w = Z.needs()
  local n = w and w.needs
  local on = n and n.any or false
  Z.anyButton:SetText("Any damage dealer: " .. (on and "on" or "off"))
  U.Able(Z.anyButton, not n and "Only with the groups pasted from the website's Groups page"
    or not on and not n.sides and "No melee or ranged place is open" or nil, on)
end

-- the raid Recruit shows, when the text holds both: the one picked by hand, else the first with an open place, else Raid 1
local function scoresRaid()
  local w, n, two = Z.needs()
  if w then return two and n or nil end
  local raids = (pasted() or {}).raids
  if not raids then return nil end
  local picked = (store().picked or {})[zone()]
  if raids[picked or 0] then return picked end
  local function open(n)
    local o = raids[n].open
    return o.T + o.H + o.M + o.R > 0
  end
  return not open(1) and open(2) and 2 or 1
end

-- the zone's scores; when its text holds both raids, the shown raid's own list and open places
local function weights()
  local needed = Z.needs()
  if needed then return needed end
  local w, n = pasted(), scoresRaid()
  if n then
    local raid = w.raids[n]
    return { title = w.title, rows = raid.rows, open = raid.open, at = w.at }, n
  end
  return w
end

-- what the website said about this player, or an empty table
local function webOf(name) return name and store().results[name] or {} end

local function inGuild()
  if Vote and Vote.fake then return true end
  return type(IsInGuild) == "function" and IsInGuild() and true or false
end

local function guildList() return Vote and U.Try(Vote, "Guild") end

-- a guild member, whose gear results are not shown. While the list is not in, everybody counts as one
local function member(name)
  if not inGuild() then return false end
  local guild = guildList()
  return not guild or guild[name or ""] ~= nil
end

local function inGroup()
  local have = {}
  if not trial then raidRows({}, have) end
  return have
end

-- the search list, best first, without your own group; plus how many were left out because no open place fits them
local function searchPlayers()
  if Z.shown ~= zone() then readSearch() end
  local ranked, out, have = {}, {}, inGroup()
  for _, p in ipairs(found) do
    if not have[p.name] then
      local web = webOf(p.name)
      p.guild = member(p.name)
      if p.guild then
        p.gear, p.spec = nil, p.listedSpec  -- their gear does not place them
      else
        p.gear, p.spec = web.gear, web.spec or p.listedSpec
      end
      p.where = "search"
      ranked[#ranked + 1] = p
      have[p.name] = true
    end
  end
  local w = weights()
  for _, p in ipairs(Text.Rank(ranked, w)) do
    if not Text.NoPlace(p, w) then out[#out + 1] = p end
  end
  return out, #ranked - #out
end

-- who whispered you, one row each with the last message, best for the open places first. Nobody is left out: they asked.
local function whisperPlayers()
  local out, have = {}, inGroup()
  for name, w in pairs(store().whispers) do
    if time() - w.at > WHISPER_AGE then
      store().whispers[name] = nil
    elseif not have[name] then
      local web, guild = webOf(name), member(name)
      out[#out + 1] = { name = name, class = w.class, level = w.level, message = w.message, at = w.at, where = "whisper", guild = guild,
        gear = not guild and web.gear or nil, spec = not guild and web.spec or nil, roles = "THD" }  -- a whisper names no role: any may count
    end
  end
  table.sort(out, function(a, b)
    if a.at ~= b.at then return a.at > b.at end
    return a.name < b.name
  end)
  local w = weights()
  Text.Rank(out, w)
  for _, p in ipairs(out) do
    p.noPlace = not p.guild and Text.NoPlace(p, w)
    p.roles = ""
  end
  return out
end

local function gotWhisper(message, sender, guid)
  message, sender, guid = plain(message), plain(sender), plain(guid)
  if not (message and sender and SlowPatrolDB) then return end
  if U.Try(Master, "Whisper", message, sender) then return end  -- a loot answer: not shown while the vote runs
  local class, level, _
  if guid and guid ~= "" then _, class, _, _, _, _, _, level = GetPlayerInfoByGUID(guid) end
  message = message:gsub("|H.-|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn.-:", ""):gsub("|r", "")
  SlowPatrolDB.whispers[Text.Name(sender)] = { class = plain(class), level = Text.Level(plain(level)),
    message = Text.Clean(message), at = time() }
end

-- "Copy names" copies the list that shows: the search, the whispers, or raid and applicants
local function shownPlayers()
  if view == "group" or view == "raid" then return (collect()) end
  if view == "whispers" then return whisperPlayers() end
  readSearch()
  return (searchPlayers())
end

-- the game's item level for an id; nil while the item still loads
local function levelOfItem(id)
  local level = plain(C_Item.GetDetailedItemLevelInfo(id))
  if level and level > 0 then return level end
  itemsMissing = true
  if C_Item.RequestLoadItemDataByID and not requested[id] then
    requested[id] = true
    C_Item.RequestLoadItemDataByID(id)
  end
end

local function roleWords(roles)
  local out = {}
  if roles:find("T") then out[#out + 1] = "Tank" end
  if roles:find("H") then out[#out + 1] = "Healer" end
  if roles:find("D") then out[#out + 1] = "DPS" end
  return table.concat(out, "/")
end

local function cellsAt(parent, hex)
  local cells = {}
  for _, column in ipairs(COLUMNS) do cells[column[1]] = U.Text(parent, T.body, hex) end
  return cells
end

local function put(text, x, y, width)
  text:SetPoint("TOPLEFT", x, y)
  text:SetSize(width, ROW)
end

-- places the columns for the texts that are in them now, and what stands behind them. The row buttons stand right after iLvl; a whisper is
-- the only text that may be cut.
local function align(n)
  local x = 0
  local first = lines[1]
  local invite = first and first.invite.need or U.Width("Invite", T.small) + 2 * T.tight
  local whisper = first and first.whisper.need or U.Width("Whisper", T.small) + 2 * T.tight
  for _, column in ipairs(COLUMNS) do
    local key, width = column[1], math.max(column[2], U.Width(heads[column[1]]:GetText(), T.body))
    for i = 1, n do width = math.max(width, U.Width(lines[i][key]:GetText(), T.body)) end
    if key ~= "result" then
      put(heads[key], x, 0, width)
      for i, cells in ipairs(lines) do put(cells[key], x, -(i - 1) * ROW, width) end
      x = x + width + 8
    else  -- after the buttons: the result of the raid list, "Their message" of the whispers
      local at = x + (view == "group" and whisper + T.gap or invite + whisper + 2 * T.gap + 4)
      if view == "group" then wide = math.max(wide, EDGE + at + width) end
      local room = room() - EDGE - at
      put(heads.result, at, 0, room)
      for i, cells in ipairs(lines) do
        local y = -(i - 1) * ROW
        put(cells.result, at, y, room)
        put(cells.message, at, y, room)
        U.Row({ cells.invite, cells.whisper }, "TOPLEFT", x, y - 2)
        cells.whisperGroup:SetPoint("TOPLEFT", x, y - 2)
      end
    end
  end
end

-- One message, typed once, to one player per click. Sent directly: opening the game's chat box from an addon can break
-- the chat until /reload.
local function whisperTo(name, button)
  local text = whisperBox:GetText():match("^%s*(.-)%s*$")
  if text == "" then
    whisperBox:SetFocus()
    return say("Type your whisper below first, then press Whisper again")
  end
  if #text > MAX_BYTES then return say("Too long for one whisper") end
  if refusedInTour("Whisper would send your text to " .. name) then return end
  if whispered[name] == text then return say(name .. " already got this message") end
  if C_ChatInfo.InChatMessagingLockdown() then return say("Whispers are locked in a boss fight") end
  C_ChatInfo.SendChatMessage(text, "WHISPER", nil, name)
  whispered[name] = text
  button:SetText("Sent")
  say("Whispered " .. name)
end

local function rowButton(label, onClick)
  return U.Button(list, label, function(self) if self.target then onClick(self.target, self) end end,  -- only ever on this click
    { small = true, high = hubbed and ROW or nil })  -- in the window with pages no button is under 24 high
end

local function line(i)
  if lines[i] then return lines[i] end
  local cells = cellsAt(list, T.white)
  cells.invite = rowButton("Invite", function(name)
    if refusedInTour("Invite would invite " .. name) then return end
    C_PartyInfo.InviteUnit(name)
  end)
  cells.whisper = rowButton("Whisper", whisperTo)
  cells.message = U.Text(list, T.body, T.text)
  cells.whisperGroup = rowButton("Whisper", whisperTo)
  lines[i] = cells
  return cells
end

local function fill(cells, r, level, extra, fit, result, look)
  local web = not r.guild and webOf(r.name) or {}
  local c = r.class and C_ClassColor.GetClassColor(r.class)
  cells.name:SetText(r.name or "?")
  cells.name:SetTextColor(c and c.r or 1, c and c.g or 1, c and c.b or 1)
  cells.level:SetText(level or "")
  cells.gear:SetText(web.gear and web.gear .. "%" or "")
  cells.bis:SetText(web.bis or "")
  cells.ilvl:SetText(not r.guild and (Text.ItemLevel(web.items, levelOfItem) or r.ilvl) or "")
  cells.role:SetText(roleWords(r.roles or ""))
  cells.extra:SetText(extra or "")
  cells.fit:SetText(not r.guild and fit or "")
  cells.result:SetText(result or "")
  U.Ink(cells.result, look and T.amber or T.grey)
  for _, column in ipairs(COLUMNS) do cells[column[1]]:Show() end
end

local function paintPlayers(players)
  for i, p in ipairs(players) do
    local cells = line(i)
    local spec = Text.SpecWords(p.spec) or (not p.guild and "spec?") or ""
    fill(cells, p, p.level, spec, p.fit)
    cells.result:Hide()
    cells.invite.target, cells.whisper.target = p.invite or p.name, p.name
    cells.invite:Show()
    cells.whisper:SetText(whispered[p.name] and "Sent" or "Whisper")
    cells.whisper:Show()
    cells.whisperGroup:Hide()
    cells.message:SetText((p.noPlace and "(no open place) " or "") .. (p.message or ""))
    cells.message:Show()
  end
end

-- ---------------------------------------------------------------- the raid to search

-- what the game offers this character now: {category, {id, category, fullName, shortName}}; asked at each look, it costs no request
local function activities()
  local list, raids = {}, false
  if not (C_LFGList and C_LFGList.GetAvailableCategories and C_LFGList.GetAvailableActivities and C_LFGList.GetActivityInfoTable) then
    return list, raids
  end
  local categories = C_LFGList.GetAvailableCategories()
  if not readable(categories) then return list, raids end
  for _, category in ipairs(categories) do
    category = plain(category)
    if category == RAIDS then raids = true end
    local ids = category and C_LFGList.GetAvailableActivities(category)
    for _, id in ipairs(readable(ids) and ids or {}) do
      local info = plain(id) and C_LFGList.GetActivityInfoTable(id)
      if readable(info) then
        list[#list + 1] = { id = id, category = category, fullName = plain(info.fullName), shortName = plain(info.shortName) }
      end
    end
  end
  return list, raids
end

-- -> {category, title = the zone, mine = its ids in the game, label = the game's name for it, else the zone}
local function raidChoice()
  local title = zone()
  if trial then return { category = RAIDS, title = title, mine = { 0 }, label = title } end
  local list, raids = activities()
  local mine, category, name = Text.RaidIds(title, list)
  return { category = category or raids and RAIDS or nil, title = title, mine = mine, label = name or title }
end

local function offered(o) return o.category and o.mine end

local function unmatched(o)
  if o.category and not o.mine then say((o.title .. " is not in the game's raid list") .. ".") end
end

-- ---------------------------------------------------------------- what the page says

local function inspectWhy()
  if InCombatLockdown() then return "In a fight" end
  local units = groupUnits()
  if #units == 0 then return "You are not in a group" end
  if inGuild() and not guildList() then return "The guild list is not in yet" end
  for _, unit in ipairs(units) do
    local name = unitName(unit)
    if not name or not member(name) then return nil end
  end
  return "No pugs in your raid"
end

-- the grey buttons of the page, each with its reason
function greys(o)
  if not (searchButton and (not hubbed or at == "recruit")) then return end
  o = o or raidChoice()
  local why = search.running and "Searching, at most 15 seconds" or not o.category and "The game offers no raid search here"
    or not o.mine and (o.title .. " is not in the game's raid list") or nil
  U.Able(searchButton, why)
  U.Able(scoresButton, not scoresRaid() and "Only a text with two raids has a choice" or nil)
  U.Able(copyButton, listed == 0 and "The list is empty" or nil)
  U.Able(inspectButton, inspectWhy())
  Z.switch()
end

local function counts(noPlace)
  local out = {}
  if underLevel > 0 then out[#out + 1] = underLevel .. " under level 60" end
  if noPlace > 0 then out[#out + 1] = noPlace .. " without an open place" end
  local w = Z.needs()
  if w and w.needs.noRole > 0 then out[#out + 1] = w.needs.noRole .. " in your group without a known role" end
  if hiddenResults > 0 then out[#out + 1] = hiddenResults .. " " .. UNREADABLE end
  return table.concat(out, " \194\183 ")
end

-- line 1 over a list with players
-- "Raid 2 has no open places" when the chosen raid is full
local function fullWords()
  local w, raid = weights()
  local open = raid and w.open
  if open and open.T + open.H + open.M + open.R == 0 then return "Raid " .. raid .. " has no open places" end
end

-- what has to be said of the zone before anything else: no text for it, or the raid is full
local function zoneWords()
  local w = Z.needs()
  if w then
    local n = w.needs
    local wide = room() - 2 * T.pad - listWide() - T.gap
    return Text.NeedsWords(n, n.raid, n.two, function(words) return U.Width(words, T.body) <= wide end)
  end
  if not weights() then return "No scores for " .. zone() .. ": paste its text from the website." end
  return fullWords()
end

local function nextWords()
  local w = weights()
  if zoneWords() then return zoneWords() end  -- with groups always
  return (w.title ~= "" and w.title .. " \194\183 best" or "Best") .. " for the open places first"
end

local ENDINGS = { failed = "The search failed. Press 1 Search again.", noanswer = "No answer from the game. Press 1 Search again.",
  refused = "The game refused the search. Press 1 Search again; if it stays, /reload." }

-- the three paints give: how many rows, line 1, line 2, and for an empty list its two lines
local function paintWhispers()
  local players = whisperPlayers()
  paintPlayers(players)
  if #players == 0 then
    return 0, "", "", "Nobody whispered you in the last 12 hours.", "Who whispers you shows up here with their message."
  end
  return #players, nextWords(), ""
end

local function paintSearch(o)
  local players, noPlace = searchPlayers()
  paintPlayers(players)
  local line1
  if search.running or search.pending then
    line1 = "Searching " .. (search.label or o.label) .. (search.own and ", your language only..." or ", all languages...")
  elseif search.ending and search.ending ~= "answered" and (not search.zone or search.zone == zone()) then
    line1 = ENDINGS[search.ending] .. (search.why and " (" .. search.why .. ")" or "")
  end
  if #players > 0 then return #players, line1 or nextWords(), counts(noPlace) end
  local head, text
  if search.running or search.pending or line1 then  -- the empty list says nothing that is not known
  elseif not o.category then
    head, text = "No players yet.", "Search in the game's own group finder; single players show up here."
  elseif not o.mine then
    head, text = "No players yet.", (o.title .. " is not in the game's raid list") .. "."
  elseif cleared then
    head, text = "Cleared.", "Press 1 Search, or More, Reread the last search."
  elseif Z.lists[zone()] or trial and search.ending == "answered" then
    head, text = "Nobody is looking for " .. o.label .. " right now.", "Search again later."
  else
    head, text = "No players yet.", "Press 1 Search. Single players looking for " .. o.label .. " show up here."
  end
  return 0, line1 or "", counts(noPlace), head, text
end

local function paintGroup()
  local rows, ok = collect()
  local w = weights()
  for i, r in ipairs(rows) do
    local look, result = nil, UNREADABLE
    r.guild = r.name and member(r.name) or false
    local spec = not r.guild and webOf(r.name).spec or nil
    if r.guild then
      result = "guild member"
    elseif r.name then
      look, result = Text.Shown(store().results[r.name], inspected[r.name])
    end
    if spec then result = Text.SpecWords(spec) .. (result ~= "" and ": " .. result or "") end
    local cells = line(i)
    fill(cells, r, nil, r.where, (Text.Fit(w, r.class, spec, r.roles)), result, look == "look")
    cells.invite:Hide()
    cells.whisper:Hide()
    cells.message:Hide()
    cells.whisperGroup.target = r.name
    cells.whisperGroup:SetText(whispered[r.name or ""] and "Sent" or "Whisper")
    if r.name and r.where == "applicant" then cells.whisperGroup:Show() else cells.whisperGroup:Hide() end
  end
  if #rows == 0 and ok then
    return 0, "", "", "You are not in a group and nobody applied.", "Your raid and the applicants of your listing show up here."
  end
  return #rows, ok and "" or "Applicants: " .. UNREADABLE,
    "Inspect raid reads item level, missing enchants and empty slots of the pugs in range. Guild members are left out."
end

-- how wide the row of tabs and steps is
local function need(label) return 2 * T.room + math.ceil(U.Width(label, T.body)) end
-- the zones of the list: the three, plus one of a text the website titled otherwise
local function zones()
  local out, more = { unpack(Text.ZONES) }, {}
  for name in pairs(store().texts or {}) do
    if name ~= Text.ZONES[1] and name ~= Text.ZONES[2] and name ~= Text.ZONES[3] then more[#more + 1] = name end
  end
  table.sort(more)
  for _, name in ipairs(more) do out[#out + 1] = name end
  return out
end

-- both lists are as wide as the widest thing either can say
function listWide()
  local most = U.Width("One raid", T.body)
  for _, name in ipairs(zones()) do most = math.max(most, U.Width(name, T.body)) end
  return math.ceil(most) + T.tight + 4 + 24  -- and the arrow's part of a list
end
local function topRow()
  local labels = { "LFG search", "Whispers", "Raid", "1 Search", "2 Copy names", "3 Paste answer" }
  if not hubbed and Raid then labels[#labels + 1] = "Raid night" end
  local width = 2 * T.pad + listWide() + 20 + #labels * T.gap
  for _, label in ipairs(labels) do width = width + need(label) end
  return width
end

local function rowTop() return hubbed and 8 or 36 end

local function bottomRight(b, x, y)
  b:ClearAllPoints()
  b:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -x, y)
end

-- row A: the tabs from the left, the three steps from the right, each in its own fixed place
local function placeTop()
  local y, x = rowTop(), T.pad
  for _, key in ipairs({ "search", "whispers", "group", "raid" }) do
    local b = views[key]
    if b then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", body, "TOPLEFT", x, -y)
      if key == view then
        tabLine:ClearAllPoints()
        tabLine:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2)
        tabLine:SetSize(b.need, 2)
      end
      x = x + b.need + T.gap
    end
  end
  -- the two lists at the far right, the raid above the zone; the three steps to their left
  local right = T.pad
  for i, b in ipairs({ scoresButton, raidButton }) do
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", body, "TOPRIGHT", -right, -y - (i - 1) * (T.high + 4))
    b:SetSize(listWide(), T.high)
  end
  right = right + listWide() + T.gap
  for _, b in ipairs({ pasteButton, copyButton, searchButton }) do
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", body, "TOPRIGHT", -right, -y)
    right = right + b.need + T.gap
  end
end

-- how wide the page is now: the window with pages may be wider than what is needed
function room()
  return hubbed and U.Try(Hub, "Size", wide) or wide
end

-- Gives the window its width and stacks everything in it.
local function settle()
  local raid, boxed = showing == "raid", showing == "box"
  if recruit and not hubbed then wide = math.max(wide, topRow()) end
  if not hubbed then win:SetSize(wide, T.tall) end
  local wide = room()
  local z = hubbed and 8 or 10  -- row Z and the buttons of the box, from the bottom
  local y = rowTop()
  if recruit then placeTop() end
  if boxed then
    info:ClearAllPoints()
    info:SetPoint("TOPLEFT", T.pad, -y)
    info:SetWidth(wide - 2 * T.pad)
    local top = y + math.max(17, info:GetStringHeight() or 0)
    status2:ClearAllPoints()
    status2:SetPoint("TOPLEFT", T.pad, -top - 2)
    status2:SetWidth(wide - 2 * T.pad)
    if at == "import" and not boxText then top = top + 60 end  -- "Last brought in": its place is kept for all four lines
    local under = z + T.high + 8 + (hubbed and 0 or 22)
    note:SetPoint("BOTTOMLEFT", T.pad, z + T.high + 6)
    -- the frame, and 8 inside it the text; the scroll bar is inside too. Above the buttons room for the line a Read may say
    boxScroll.frame:SetPoint("TOPLEFT", T.pad, -top - 20)
    -- under it the line that says what a press would do, two lines high whatever it says
    ns.Paste.line:ClearAllPoints()
    ns.Paste.line:SetPoint("BOTTOMLEFT", T.pad, under + (hubbed and 18 or 0))
    ns.Paste.line:SetSize(wide - 2 * T.pad, 30)
    boxScroll.frame:SetPoint("BOTTOMRIGHT", -T.pad, under + (hubbed and 18 or 0) + (boxText and 0 or 34))
    boxScroll:SetPoint("TOPLEFT", boxScroll.frame, "TOPLEFT", 8, -8)
    boxScroll:SetPoint("BOTTOMRIGHT", boxScroll.frame, "BOTTOMRIGHT", -26, 8)
    box:SetWidth(wide - 2 * T.pad - 34)
    bottomRight(backButton, T.pad, z)
    local x = at == "import" and T.pad or T.pad + backButton.need + T.gap
    if readButton:IsShown() then bottomRight(readButton, x, z) end
    if pasteButton and pasteButton:IsShown() then bottomRight(pasteButton, x, z) end
  elseif raid then
    local top = y + (recruit and not hubbed and T.high + 8 or 0)
    info:ClearAllPoints()
    info:SetPoint("TOPLEFT", T.pad, -top)
    info:SetWidth(wide - 2 * T.pad - (hubbed and corner or 0))
    top = top + math.max(info:GetStringHeight() or 0, T.high) + 9
    local lower = Raid.FootHeight(wide)
    note:SetPoint("BOTTOMLEFT", T.pad, BASE + lower + 6)
    if not hubbed then
      bottomRight(clearButton, T.pad, 10)
      bottomRight(readButton, T.pad + clearButton.need + T.gap, 10)
    end
    Raid.PlacePane(top, BASE + lower + (hubbed and 4 or 26))
  elseif recruit then
    status:SetPoint("TOPLEFT", T.pad, -(y + 32))
    local room = wide - 2 * T.pad - listWide() - T.gap  -- the zone list stands beside the two lines
    status:SetSize(room, 17)
    status2:ClearAllPoints()
    status2:SetPoint("TOPLEFT", T.pad, -(y + 50))
    status2:SetSize(room, 15)
    local top = y + 68
    head:SetPoint("TOPLEFT", T.pad, -top)
    head:SetSize(wide - EDGE, ROW)
    local under = z + T.high + 8 + (hubbed and 0 or 22)
    listScroll:SetPoint("TOPLEFT", T.pad, -top - ROW)
    listScroll:SetPoint("BOTTOMRIGHT", T.pad - EDGE, under)
    list:SetWidth(wide - EDGE)
    emptyHead:SetPoint("TOPLEFT", T.pad, -top - ROW - 16)
    emptyText:SetPoint("TOPLEFT", T.pad, -top - ROW - 38)
    emptyText:SetWidth(wide - 2 * T.pad)
    note:SetPoint("BOTTOMLEFT", T.pad, z + T.high + 6)
    bottomRight(moreButton, T.pad, z)
    bottomRight(inspectButton, T.pad + moreButton.need + T.gap, z)
    bottomRight(Z.anyButton, T.pad + moreButton.need + inspectButton.need + 2 * T.gap, z)
    whisperLabel:SetPoint("BOTTOMLEFT", T.pad, z + 5)
    whisperBox.holder:ClearAllPoints()
    whisperBox.holder:SetPoint("BOTTOMLEFT", T.pad + whisperLabel.wide + 10, z)
    whisperBox.holder:SetSize(wide - 2 * T.pad - whisperLabel.wide - 10 - moreButton.need - inspectButton.need - Z.anyButton.need - 3 * T.gap, T.high)
  end
end

local function paintRaid()
  local text, wanted, right = Raid.PaintPane(room())
  if wanted > room() then
    wide = wanted
    text, wanted, right = Raid.PaintPane(room())
  end
  corner = right
  info:SetText(text)
  settle()
end

local function set(thing, on)
  if on then thing:Show() else thing:Hide() end
end

function paint()
  if not (win and win:IsShown() and body:IsShown()) then return end
  if ns.Paste.held and not ns.practice and showing == "box" and not boxText then ns.Paste.shown() end  -- practice stopped over a pasted text
  if showing == "box" or hubbed and at ~= "recruit" and at ~= "bosses" then return settle() end
  if view == "raid" then return paintRaid() end
  if not recruit then return end
  Text.Prune(store().results, time())
  local o = raidChoice()
  for i, column in ipairs(COLUMNS) do heads[column[1]]:SetText(HEADS[view][i]) end
  local n, line1, line2, empty, text
  if view == "search" then n, line1, line2, empty, text = paintSearch(o)
  elseif view == "whispers" then n, line1, line2, empty, text = paintWhispers()
  else n, line1, line2, empty, text = paintGroup() end
  listed = n
  for i = n + 1, #lines do
    for _, cell in pairs(lines[i]) do cell:Hide() end
  end
  list:SetHeight(math.max(1, n) * ROW)
  align(n)
  if (line1 or "") == "" then line1 = zoneWords() end
  status:SetText(line1 or "")
  status2:SetText(line2 or "")
  emptyHead:SetText(empty or "")
  emptyText:SetText(text or "")
  raidButton:SetText(o.title)
  scoresButton:SetText(SCORES[scoresRaid()] or "One raid")
  set(raidButton, true)
  set(scoresButton, true)
  set(searchButton, view == "search")
  set(inspectButton, view == "group")
  greys(o)
  settle()
end

-- a list that moves under the mouse could put somebody else under the Invite button, so wait
function refresh()
  if view ~= "group" and view ~= "raid" and win and win:IsShown() and recruit and listScroll:IsMouseOver() then
    if not refreshQueued then
      refreshQueued = true
      C_Timer.After(1, function() refreshQueued = false refresh() end)
    end
    return
  end
  paint()
end

local function searchDue()
  if win and win:IsShown() and view == "search" and recruit and listScroll:IsMouseOver() then
    return C_Timer.After(1, searchDue)
  end
  searchQueued = false
  if search.pending then
    search.pending, search.ending, search.why = false, "answered", nil
    tell("answered")
  end
  Z.take()
  readSearch()
  paint()
end

local function queueSearch()  -- at most once a second
  if searchQueued then return end
  searchQueued = true
  C_Timer.After(1, searchDue)
end

local function itemsDue()
  itemsQueued = false
  refresh()
end

local function itemLoaded()  -- only when a row was waiting, and in one go
  if not itemsMissing or itemsQueued then return end
  itemsMissing, itemsQueued = false, true
  C_Timer.After(0.5, itemsDue)
end

-- ---------------------------------------------------------------- tooltip

local function onTooltip(tooltip, data)
  if tooltip ~= GameTooltip or tooltip:IsForbidden() or not SlowPatrolDB then return end
  local _, unit = tooltip:GetUnit()
  if secret(unit) then  -- some raid frames hide the unit: find a group member by GUID instead
    local guid = readable(data) and plain(data.guid)
    unit = guid and findUnit(guid)
  end
  if not unit or not plain(UnitIsPlayer(unit)) then return end
  local name = unitName(unit)
  if not name or member(name) then return end
  -- role and spec as far as they are known: from the applicant list or the search, else the group role
  local who
  if applicantsDirty then
    applicants, applicantsDirty = {}, false
    applicantRows(applicants, {})
  end
  for _, list_ in ipairs({ found, applicants }) do
    for _, p in ipairs(list_) do
      if p.name == name then who = p end
    end
  end
  local _, class = UnitClass(unit)
  local roles = who and who.roles
  if not roles then
    local r = plain(UnitGroupRolesAssigned(unit))
    roles = ({ TANK = "T", HEALER = "H", DAMAGER = "D" })[r or ""]
  end
  local web = webOf(name)
  local text = Text.Tip(web.gear, web.bis, (Text.Fit(weights(), plain(class), web.spec or who and who.listedSpec, roles)))
  if text then tooltip:AddLine(text, 1, 0.82, 0) end
end

-- ---------------------------------------------------------------- inspect

-- {ilvl, status, text}; nil when it cannot be read; false while items still load
local function readGear(unit)
  local missing, empty, worn, twoHand, offEmpty = 0, 0, 0, false, false
  for _, slot in ipairs(SLOTS) do
    local id = GetInventoryItemID(unit, slot)
    if secret(id) then return nil end
    if not id then
      if slot == 17 then offEmpty = true else empty = empty + 1 end
    else
      local link = GetInventoryItemLink(unit, slot)
      if secret(link) then return nil end
      if not link then return false end
      worn = worn + 1
      if slot == 16 then twoHand = select(4, C_Item.GetItemInfoInstant(id)) == "INVTYPE_2HWEAPON" end
      local enchantable = Text.ENCHANT_SLOTS[slot]
        or slot == 17 and select(4, C_Item.GetItemInfoInstant(id)) == "INVTYPE_SHIELD"
      if enchantable and Text.MissingEnchant(link) then missing = missing + 1 end
    end
  end
  if worn == 0 then return nil end  -- nothing at all means the data never came, not 17 empty slots
  if offEmpty and not twoHand then empty = empty + 1 end
  local ilvl
  if isMe(unit) then
    ilvl = select(2, GetAverageItemLevel())
  elseif C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel then
    ilvl = C_PaperDollInfo.GetInspectItemLevel(unit)
  end
  local status, text = Text.Gear(missing, empty)
  return { ilvl = Text.Level(plain(ilvl)), status = status, text = text }
end

local function userInspecting() return InspectFrame and InspectFrame:IsShown() end

local function finish(text)
  run = nil
  paint()
  say(text)
end

local function step()
  if not run then return end
  if InCombatLockdown() then return finish("Stopped: in combat") end
  local now, current = GetTime(), run.current
  if current then
    local unit = current.ready and findUnit(current.guid)
    local gear = unit and readGear(unit)
    if gear or (current.ready and gear == nil) or now - current.at >= TIMEOUT then
      if gear then
        inspected[current.name] = gear
        run.read = run.read + 1
      else
        run.failed = run.failed + 1
      end
      run.current = nil
      if current.ready and not userInspecting() then ClearInspectPlayer() end
      paint()
    end
  elseif userInspecting() then
    say("Close the inspect window to go on")
  elseif now - run.asked >= GAP then
    while run.queue[1] and not run.current do
      local nextUp = table.remove(run.queue, 1)
      local unit = findUnit(nextUp.guid)
      -- CheckInteractDistance is protected in combat; combat was ruled out above
      if unit and UnitIsConnected(unit) and CanInspect(unit) and CheckInteractDistance(unit, 1) then
        run.current = { guid = nextUp.guid, name = nextUp.name, at = now }
        run.asked = now
        say("Inspecting " .. (run.total - #run.queue) .. " of " .. run.total)
        NotifyInspect(unit)
      else
        run.far = run.far + 1
      end
    end
  end
  if not run.current and #run.queue == 0 then
    return finish(("Done: %d read, %d out of range, %d not read"):format(run.read, run.far, run.failed)
      .. (run.left > 0 and ", " .. run.left .. (run.left == 1 and " guild member" or " guild members") .. " left out" or ""))
  end
  C_Timer.After(TICK, step)
end

local function inspectRaid()
  if run or refusedInTour("Inspect raid would read the gear of the pugs in range") then return end
  if InCombatLockdown() then return say("Not in combat") end
  if inGuild() and not guildList() then return say("The guild list is not in yet") end
  run = { queue = {}, read = 0, far = 0, failed = 0, left = 0, asked = -GAP }
  local units = groupUnits()
  if #units == 0 then return finish("Not in a group") end
  for _, unit in ipairs(units) do
    local name = unitName(unit)
    local guid = plain(UnitGUID(unit))
    if name and member(name) then  -- the game keeps nothing about them
      run.left = run.left + 1
    elseif not (name and guid) then
      run.failed = run.failed + 1
    elseif isMe(unit) then
      local gear = readGear(unit)
      if gear then
        inspected[name] = gear
        run.read = run.read + 1
      else
        run.failed = run.failed + 1
      end
    else
      run.queue[#run.queue + 1] = { guid = guid, name = name }
    end
  end
  run.total = #run.queue
  step()
end

-- ---------------------------------------------------------------- window

local function show(what)
  showing = what
  local mine = not hubbed or at == "recruit"
  if recruit then
    local listing, tabs = mine and what == "list", mine and what ~= "box"
    for _, x in ipairs({ listScroll, head, status, emptyHead, emptyText, whisperLabel, whisperBox.holder, moreButton, Z.anyButton }) do set(x, listing) end
    for _, b in pairs(views) do set(b, tabs) end
    set(tabLine, tabs)
    set(copyButton, tabs)
    set(pasteButton, tabs or mine and what == "box" and boxNames)
    set(searchButton, listing and view == "search")
    set(raidButton, listing)
    set(scoresButton, listing)
    set(inspectButton, listing and view == "group")
    if clearButton then set(clearButton, what == "raid") end
  end
  set(info, what ~= "list")
  set(status2, what == "box" or mine and what == "list")
  set(backButton, what == "box" and at ~= "import")
  set(ns.Paste.line, what == "box" and not boxText)
  set(boxScroll, what == "box")
  set(boxScroll.frame, what == "box")
  for name, b in pairs(views) do U.Able(b, nil, name == view) end
  if Raid and bosses then Raid.ShowPane(what == "raid") end
  if what == "raid" and not hubbed then  -- grey in the raid night, as in the approved drawing
    U.Able(readButton, true)
    readButton:Show()
  end
  settle()
end

local showBox
local function showList()
  boxText = nil
  box:ClearFocus()
  readButton:Hide()
  if hubbed and at ~= "recruit" and at ~= "bosses" then return body:Hide() end
  -- the old window, when the pages did not load: Recruit and Bosses are for raid leaders here too. An officer still pastes
  if not hubbed and Vote and U.Try(Vote, "Lead", U.Try(Vote, "Me")) == false then
    local officer = U.Try(Vote, "Officer", U.Try(Vote, "Me"))
    local words = "Recruit and Bosses are for raid leaders."
    return showBox(not officer and "" or nil, officer and words .. " The website's text: press Ctrl+V, then Import." or words)
  end
  show(view == "raid" and "raid" or "list")
  paint()
end

-- out of the copy or paste box: to the list, or to the page the box was opened from
local function back()
  if hubbed then U.Try(Hub, "Go") else showList() end
end

-- copy: the text, selected. paste: empty, with a button to read it. names: it is the list's names
function showBox(text, help, more, names)
  local invented = ns.practice and text and text:find("^!SP1!")  -- practice codes, which are invented: real exports are never codes
  if ns.practice and text and not invented then
    text, help, more = "Practice raid: nothing to paste.", "Stop practice to copy your real data", nil
  elseif ns.staging and text and not invented then  -- the staging copy (tools/make_staging_copy.py): its data never goes to the website
    text, help, more = "Staging copy: nothing to paste.", "The website takes this from the real addon only", nil
  end
  body:Show()
  U.Unchoose()
  local import = at == "import" and not text
  if hubbed and not import then U.Try(Hub, "Box", text and "Copy" or "Paste") end
  U.Able(readButton, nil)
  boxNames = names
  backButton:SetText((not hubbed and view ~= "raid" or at == "recruit") and "Back to the list" or "Back")
  if text then readButton:Hide() ns.Paste.line:Hide() else readButton:Show() ns.Paste.line:Show() end
  info:SetText(help)
  status2:SetText(import and "Last brought in:\n" .. (U.Try(Hub, "Brought") or "") or more or "")
  show("box")
  boxText = text
  box:SetText(text or "")
  box:SetFocus()
  box:HighlightText()
  boxScroll.frame.paint()
  if not text then ns.Paste.shown() end
  if hubbed then settle() end
  say("")
end

local function paste() showBox(nil, "Press Ctrl+V, then Import.") end

-- the line under the box says what a press would do; the button is grey until there is something to bring in
function ns.Paste.shown()
  local ok, words, unsaid = ns.Paste.Judge(box:GetText())
  ns.Paste.unsaid = unsaid and unsaid ~= "" and unsaid or nil
  ns.Paste.held = ns.practice  -- judged in practice: to be looked at again once it stops
  ns.Paste.line:SetText(words)
  U.Ink(ns.Paste.line, (words:find("^Comes in") or words:find("^Nothing")) and T.label or T.amber)
  U.Able(readButton, not ok and true or nil)
  return ok
end

function ns.Paste.soon()  -- once, when the text has settled: a long one comes in many pieces
  ns.Paste.turn = (ns.Paste.turn or 0) + 1
  local mine = ns.Paste.turn
  U.Able(readButton, true)
  C_Timer.After(0.3, function()
    if mine == ns.Paste.turn and not boxText and showing == "box" then ns.Paste.shown() end
  end)
end

-- the page Import: the box itself, what to paste above it and when something last came
function ns.Paste.page()
  showBox(nil, ns.Paste.Raider() and "Your wish list: on Your page of the website press Copy for the addon, then press Ctrl+V here."
    or "Copy for the addon on the website, then press Ctrl+V here: raid groups and boss notes, loot prices and points, gear checks and open places, your wish list.")
end

local function copyNames()
  local out = Text.Export(shownPlayers())
  local n = select(2, out:gsub("\n", ""))
  showBox(out, n .. (n == 1 and " name is" or " names are") .. " selected. Press Ctrl+C.",
    "Then on the website: Pug helper, paste, Check gear, Copy for the addon.", true)
end

local function readPaste()
  if ns.practice then
    local _, words = U.Try(ns, "PracticeImport", box:GetText(), true)
    if not words then return say("Stop practice first: a paste goes into your real groups and points") end
    if at == "import" then ns.Paste.page() else back() end
    return say(words)
  end
  if refusedInTour("the pasted text would be read") then return end
  if not ns.Paste.shown() then return end  -- before anything is read: a new list of raid leaders draws the page anew, box empty
  local pasted, lootRead = box:GetText(), nil
  local unsaid = ns.Paste.unsaid  -- what the line warned of and the reading below does not repeat
  local function tell(words) say(words .. (unsaid and ". Warning: " .. unsaid or "")) end
  local inner, why
  if ns.Code then inner, why = ns.Code.Open(pasted) end
  if inner == false then return say(why) end
  local coded = inner ~= nil
  pasted = inner or pasted
  local said, kept
  if Vote then said, kept = U.Try(Vote, "PasteWish", pasted, coded) end
  if said then
    if kept then
      back()
      if hubbed then U.Try(Hub, "Open", "loot") end
    end
    return tell(said)
  end
  if Vote then  -- takes the loot part out; an old text is left as it is
    local read, rest = U.Try(Vote, "Paste", pasted, coded)
    lootRead, pasted = read, rest or pasted
  end
  if lootRead and hubbed then U.Try(Hub, "Again") end  -- a new list of raid leaders: pages come and go at once
  local function stay()  -- nothing to move to: the page Import is empty again, with the new time
    if at == "import" then ns.Paste.page() else back() end
  end
  local function to(page)  -- to the page the text is about, where this player has it
    if hubbed then U.Try(Hub, "Open", page) else showList() end  -- anew: the loot part may just have made you a raid leader
  end
  -- the website names its raid leaders and you are none: the loot part is read, groups and scores are not kept
  if Vote and U.Try(Vote, "Lead", U.Try(Vote, "Me")) == false then
    local results, weights_ = Text.Split(pasted)
    if (Raid and Raid.Parse(pasted)) or results or weights_ then
      stay()
      return tell("Groups and scores not kept: the website does not mark you Raid leader" .. (lootRead and ". " .. lootRead or ""))
    end
  end
  local raidRead = Raid and Raid.Read(pasted)
  if raidRead then
    local data = U.Try(Raid, "Group")
    if data and data.needs then SlowPatrolDB.zone = Text.ZoneOf(Text.ParseNeeds(data.needs).title) or SlowPatrolDB.zone end
    view = "raid"
    to("bosses")
    return tell(raidRead .. (lootRead and ". " .. lootRead or ""))
  end
  local resultText, weightText = Text.Split(pasted)
  if not (resultText or weightText) then
    if not lootRead then return tell("Not read: copy the text with the website's button first") end
    stay()
    return tell(lootRead)
  end
  local done, bad = {}, 0
  if resultText then
    local results, read, notRead, badItems = Text.Parse(resultText)
    for name, r in pairs(results) do
      r.at = time()
      SlowPatrolDB.results[name] = r
    end
    bad = bad + notRead
    done[#done + 1] = read .. " results read" .. (badItems > 0 and ", " .. badItems .. " item lists not read" or "")
  end
  if weightText then
    local w, notRead = Text.ParseWeights(weightText)
    bad = bad + notRead
    if #w.rows > 0 then
      w.at = time()
      local to_ = Text.ZoneOf(w.title) or zone()
      SlowPatrolDB.texts = SlowPatrolDB.texts or {}
      SlowPatrolDB.texts[to_], SlowPatrolDB.zone = w, to_
      if not w.raids and SlowPatrolDB.picked then SlowPatrolDB.picked[to_] = nil end
    end
    done[#done + 1] = #w.rows .. " scores read"
  end
  to("recruit")
  tell(table.concat(done, ", ") .. (bad > 0 and ", " .. bad .. " lines not read" or "") .. (lootRead and ". " .. lootRead or ""))
end

local function button(label, onClick)
  local b = U.Button(body, label, onClick)
  bottom[#bottom + 1] = b
  return b
end

local function scroller()
  return U.Scroll(body)
end

-- how wide the page is with nothing in it: the window with pages is that wide from the start, so that Recruit does not widen it
local function recruitWidth()
  local x = 0
  for i, column in ipairs(COLUMNS) do
    if column[1] ~= "result" then
      local width = column[2]
      for _, heads_ in pairs(HEADS) do width = math.max(width, U.Width(heads_[i], T.body)) end
      x = x + width + 8
    end
  end
  return math.max(EDGE + x + 200 + U.Width("Whisper", T.small) + 2 * T.tight + T.gap, topRow())
end

local function clearGroups()
  if refusedInTour("Clear would forget the pasted groups") then return end
  Raid.Clear()
  showList()
  return say("The website's groups are cleared, your boss order and tank swaps kept")
end

-- ---------------------------------------------------------------- our own search

-- every language the game knows, or nil: then it searches the player's own only
local function languages()
  local ok, codes = pcall(C_LFGList.GetAvailableLanguageSearchFilter)
  if not ok or not readable(codes) then return nil end
  local out
  for _, code in ipairs(codes) do
    if plain(code) then
      out = out or {}
      out[code] = true
    end
  end
  return out
end

local function ended(how, why)
  tell(how, why)
  Z.asked = nil  -- refused: no list changes
  search.running, search.pending, search.ending, search.why = false, false, how, why
  greys()
  refresh()
end

-- One search per click, never by itself: the game takes one only from a real click, so this handler makes the call itself
local function doSearch()
  if trial then  -- the tour: invented players, no search goes out
    trial.searched, cleared, search.ending = true, false, "answered"
    readSearch()
    paint()
    return refusedInTour("1 Search would search the game's group finder; these players are invented")
  end
  if refusedInTour("1 Search would search the game's group finder") or search.running then return end
  local o = raidChoice()
  if not offered(o) then
    unmatched(o)
    return greys(o)
  end
  local all, s = languages(), search
  s.token = s.token + 1
  s.running, s.pending, s.ending, s.why = true, false, nil, nil
  s.label, s.own = o.label, not all
  local token = s.token
  say("")
  unmatched(o)
  -- categoryID, filter, preferred filters, languages, cross-faction, advanced filter, activities: as Blizzard's own Browse tab
  tell("asked")
  Z.asked, Z.askedAt, Z.owner, s.zone = zone(), GetTime(), nil, zone()  -- what the game holds is nobody's until the answer
  if not pcall(C_LFGList.Search, o.category, 0, 0, all, false, nil, o.mine) then return ended("refused") end
  C_Timer.After(ANSWER, function()
    if s.token ~= token or not s.running then return end
    s.running, s.ending = false, "noanswer"
    tell("noanswer")
    greys()
    refresh()
  end)
  paint()
end

local function pickZone()
  local options = {}
  for i, name in ipairs(zones()) do options[i] = { name, name } end
  U.Choose(raidButton, options, function(name)
    store().zone = name
    readSearch()
    say("")
    unmatched(raidChoice())
    paint()
  end, zone())
end

local function pickScores()
  local options = {}
  for i, name in ipairs(SCORES) do options[i] = { name, i } end
  U.Choose(scoresButton, options, function(raid)
    local w = Z.needs()
    if w then
      Z.hand = { paste = w.needs.paste, no = raid }
      return paint()
    end
    store().picked = store().picked or {}
    store().picked[zone()] = raid
    paint()
  end, SCORES[scoresRaid()])
end

-- the players and what is known about them; the fit scores stay
local function clearList()
  if refusedInTour("Clear would forget the players and gear answers") then return end
  if run then finish("") end
  cleared, inspected, SlowPatrolDB.results, search.ending, Z.lists = true, {}, {}, nil, {}
  if view == "whispers" then SlowPatrolDB.whispers = {} end
  readSearch()
  showList()
  say("Players and gear results cleared, fit scores kept")
end

local function more()
  local on = SlowPatrolDB.level60 ~= false
  U.Choose(moreButton, { { "Reread the last search", "reread" }, { "Level 60 only: " .. (on and "on" or "off"), "level" },
    { view == "whispers" and "Clear whispers, list and gear answers" or "Clear list and gear answers", "clear" } }, function(v)
    if v == "clear" then return clearList() end
    if v == "level" then SlowPatrolDB.level60 = not on else
      cleared, search.ending, Z.owner = false, nil, zone()  -- the game's results, for the zone that is picked
      Z.take()
    end
    readSearch()
    showList()
    if v == "reread" and view == "search" then
      say(#found .. " players in the last search")
    end
  end, "")
end

local function buildRecruit()
  recruit = true
  listScroll = scroller()
  list = CreateFrame("Frame", nil, listScroll)
  list:SetSize(1, ROW)
  listScroll:SetScrollChild(list)

  head = CreateFrame("Frame", nil, body)
  heads = cellsAt(head, T.label)

  status = U.Text(body, T.body, T.white)
  emptyHead = U.Text(body, T.body, T.white)
  emptyText = U.Text(body, T.body, T.why, true)

  whisperLabel = U.Text(body, T.body, T.label)
  whisperLabel:SetText("Whisper sends")
  whisperLabel.wide = U.Width("Whisper sends", T.body)
  whisperBox = U.Field(body)
  whisperBox:SetMaxBytes(MAX_BYTES + 1)  -- the game counts the end of the text too
  whisperBox:SetText(store().whisper or "")
  whisperBox:SetCursorPosition(0)
  -- its own words, never in the field: that text is saved and sent
  hint = U.Text(whisperBox, T.body, T.grey)
  hint:SetPoint("LEFT", 0, 0)
  hint:SetText("Type what your Whisper buttons send")
  local typing = false
  local function hinted() set(hint, not typing and whisperBox:GetText() == "") end
  U.On(whisperBox, "OnTextChanged", function(self)
    local text = self:GetText()
    if text ~= (store().whisper or "") then store().whisper = text end  -- only what was typed is saved
    hinted()
  end)
  U.On(whisperBox, "OnEditFocusGained", function() typing = true hinted() end)
  U.On(whisperBox, "OnEditFocusLost", function() typing = false hinted() end)
  U.On(whisperBox, "OnEnterPressed", function(self) self:ClearFocus() end)
  U.On(whisperBox, "OnEscapePressed", function(self) self:ClearFocus() end)
  hinted()

  local function switch(to) view, lastView = to, to say("") showList() end
  views.search = button("LFG search", function() switch("search") end)
  views.whispers = button("Whispers", function() switch("whispers") end)
  views.group = button("Raid", function() switch("group") end)
  views.raid = Raid and not hubbed and button("Raid night", function() view = "raid" say("") showList() end) or nil
  tabLine = U.Solid(body, T.accent, "OVERLAY")
  local function list_(words, pick)
    local b = button(words, pick)
    return U.Drop(b)
  end
  raidButton = list_(Text.ZONES[1], pickZone)
  scoresButton = list_("One raid", pickScores)
  searchButton = button("1 Search", doSearch)
  copyButton = button("2 Copy names", copyNames)
  pasteButton = button("3 Paste answer", paste)
  inspectButton = button("Inspect raid", function() switch("group") inspectRaid() end)
  moreButton = button("More", more)
  Z.anyButton = button("Any damage dealer: off", function()
    local w = Z.needs()
    if w then
      Z.any = not w.needs.any and w.needs.paste or nil
      paint()
    end
  end)
  if not hubbed then
    clearButton = button("Clear", clearGroups)
    bottom[#bottom + 1] = readButton
  end
end

local function buildBosses()
  if not Raid then return end
  bosses = true
  Raid.BuildPane(body, hubbed and { clear = clearGroups } or nil)
end

-- the shell of the window: what both parts and the copy box need
local function build()
  win = U.Window("SlowPatrolFrame", SlowPatrolDB, "pos", "DIALOG", "CENTER")
  win:Hide()
  U.Escape(win)

  title = U.Text(win, T.title, T.head, false, true)
  title:SetPoint("TOPLEFT", T.pad + U.LOGO_ROOM, -11)
  title:SetText("SlowPatrol")
  if ns.textures then  -- a picture, not tinted and not a button
    local turtle = win:CreateTexture(nil, "ARTWORK")
    turtle:SetTexture(U.LOGO)
    turtle:SetSize(20, 20)
    turtle:SetPoint("TOPLEFT", T.pad, -9)
  end
  local close = U.Close(win, function() win:Hide() end)

  body = CreateFrame("Frame", nil, win)
  body:SetAllPoints()

  local frame = U.BoxFrame(body)
  boxScroll = U.Scroll(frame)  -- inside the frame, so drawn over its ground
  boxScroll.frame = frame
  box = CreateFrame("EditBox", nil, boxScroll)
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  U.Font(box, T.body)
  U.Ink(box, T.white)
  U.On(box, "OnEscapePressed", function(self)  -- the next one closes the window
    self:ClearFocus()
    if at ~= "import" then back() end
  end)
  local hint = U.Text(box, T.body, T.label)  -- where the cursor will stand
  hint:SetPoint("TOPLEFT")
  hint:SetText("Click here, then press Ctrl+V")
  function frame.paint()
    frame:Picked(box.typing)
    if box.typing or boxText or (box:GetText() or "") ~= "" then hint:Hide() else hint:Show() end
  end
  U.On(box, "OnEditFocusGained", function(self) self.typing = true frame.paint() end)
  U.On(box, "OnEditFocusLost", function(self) self.typing = false frame.paint() end)
  U.On(box, "OnTextChanged", function(self)  -- typing cannot spoil the copy text
    frame.paint()
    if boxText and self:GetText() ~= boxText then
      self:SetText(boxText)
      self:HighlightText()
    end
    if not boxText then ns.Paste.soon() end
  end)
  boxScroll:SetScrollChild(box)
  -- the box is only as high as its lines: a click anywhere in its area puts the cursor back, on a copy text with it selected
  local function pick()
    box:SetFocus()
    if boxText then box:HighlightText() end
  end
  for _, area in ipairs({ boxScroll, frame }) do  -- the frame's own 8 round the text too
    area:EnableMouse(true)
    U.On(area, "OnMouseDown", pick)
  end

  info = U.Text(body, T.body, T.white, true)
  status2 = U.Text(body, T.small, T.grey, true)
  note = U.Text(body, T.body, T.white)
  readButton = U.Button(body, "Import", readPaste)
  ns.Paste.line = U.Text(body, T.small, T.amber, true)
  backButton = U.Button(body, "Back to the list", back)
  status2:Hide()
  backButton:Hide()
  hubbed = Hub and U.Try(Hub, "Build", win, {
    body = body,
    -- "recruit", "bosses" or nil (another page): builds the part when it is first asked for
    page = function(what)
      at, boxText = what, nil
      say("")
      if what == "import" then
        body:Show()
        return ns.Paste.page()
      elseif what == "recruit" then
        if not recruit then buildRecruit() end
        view = lastView
        readSearch()
      elseif what == "bosses" then
        if not bosses then buildBosses() end
        view = "raid"
      else
        return body:Hide()
      end
      body:Show()
      showList()
      if what == "recruit" then unmatched(raidChoice()) end
    end,
    least = recruitWidth,
    size = function(words) SlashCmdList.SLOWPATROL("scale " .. words) end,
    face = function(words) SlashCmdList.SLOWPATROL("font " .. words) end,
    -- the buttons of the part that shows, for the line that says why one is grey
    buttons = function()
      local out = {}
      if not body:IsShown() then return out end
      if at == "bosses" then
        for _, b in ipairs(Raid.Buttons()) do out[#out + 1] = b end
      end
      for _, b in ipairs(bottom) do
        if b:IsShown() then out[#out + 1] = b end
      end
      return out
    end,
    combat = function() greys() end,
    redraw = function() if body:IsShown() then paint() end end,
  }) == true
  if hubbed then
    close:SetSize(T.high, T.high)
    local _, needed = U.Try(Hub, "Size", 0)
    wide = needed or wide
  end

  if not hubbed then
    buildRecruit()
    buildBosses()
  end
end

local function openRaid()
  if not win then build() end
  win:Show()
  if hubbed then return U.Try(Hub, "Open", "bosses") end
  view = "raid"
  say("")
  showList()
end

local function toggle()
  if not win then build() end
  if win:IsShown() then return win:Hide() end
  win:Show()
  say("")
  if hubbed then return U.Try(Hub, "Open") end
  view = "search"
  readSearch()
  showList()
end

-- for the tour (LootTest.lua): the main window on a page it names, and the minimap button its first ring goes round
ns.Main = {
  Show = function(page)
    if not win then build() end
    win:Show()
    say("")
    if hubbed then U.Try(Hub, "Open", page) end
  end,
  Hide = function() if win then win:Hide() end end,
  Shown = function() return win and win:IsShown() and true or false end,
  -- nil: the minimap button; "search", "names" (the steps) or "row" (the first player's buttons) on the page Recruit
  Part = function(what)
    if not what then return ns.minimap and { ns.minimap }, ns.minimap end
    if what == "bossbuttons" or what == "tanksrow" then
      if not (Raid and win and win:IsShown() and at == "bosses") then return end
      if what == "tanksrow" then return Raid.Part(what), win end
      return Raid.Buttons(), win
    end
    if not (recruit and at == "recruit" and win:IsShown()) then return end
    if what == "search" then return { raidButton, searchButton }, win end
    if what == "names" then return { copyButton, pasteButton }, win end
    if what == "row" and lines[1] then return { lines[1].invite, lines[1].whisper }, win end
  end,
  -- the tour: its own results, scores, whispers, players and whisper text; yours are put aside until Unpretend
  Pretend = function(data)
    if not trial then
      kept = { found = found, inspected = inspected, whispered = whispered, cleared = cleared, view = view, lastView = lastView,
        search = search, hidden = hiddenResults, under = underLevel }
    end
    trial = data
    data.texts, data.zone, data.picked = { [data.raid] = data.weights }, data.raid, {}
    found, inspected, whispered, cleared, search = {}, {}, {}, false, { token = 0 }
    hiddenResults, underLevel, view, lastView = 0, 0, "search", "search"
    readSearch()
    if whisperBox then whisperBox:SetText(data.whisper or "") end
    if win and win:IsShown() then paint() end
  end,
  Unpretend = function()
    if not trial then return end
    trial = nil
    found, inspected, whispered, cleared, view, lastView = kept.found, kept.inspected, kept.whispered, kept.cleared, kept.view, kept.lastView
    search, hiddenResults, underLevel, kept = kept.search, kept.hidden, kept.under, nil
    if whisperBox then whisperBox:SetText(SlowPatrolDB.whisper or "") end
  end,
  Searched = function() return trial and trial.searched or false end,
  Refresh = function() refresh() end,
  -- your settings are back after the tour
  Restored = function()
    if whisperBox then whisperBox:SetText(SlowPatrolDB.whisper or "") end
    if win and win:IsShown() then paint() end
  end,
}

-- /sp scale 1.2: the size of all windows
local function setSize(words)
  local now, was, least, most = U.Scale(tonumber(words))
  if now then
    SlowPatrolDB.scale = now
    paint()
    if Raid then Raid.Paint() end
  end
  print("SlowPatrol: the size is " .. (now or was) .. ((now or words == "") and "" or (", choose between %.1f and %.1f"):format(least, most)))
end

-- /sp font Expressway: the face of the words; /sp font auto: the one of the rest of the UI
local function setFace(words)
  if words == "" then return print("SlowPatrol: the font is " .. U.Face() .. ". /sp font <name> chooses one, /sp font auto follows your UI.") end
  local now, names = U.Face(words)
  if not now then
    return print("SlowPatrol: no font called " .. words .. (#names > 0 and ". There are: " .. table.concat(names, ", ") or ". No addon here shares fonts."))
  end
  SlowPatrolDB.font = now ~= "auto" and now or nil
  print("SlowPatrol: the font is " .. now .. ". Type /reload to see it everywhere.")
end

SLASH_SLOWPATROL1 = "/sp"
SlashCmdList.SLOWPATROL = function(text)
  if Raid and type(text) == "string" and text:lower():match("^%s*raid%s*$") then return Raid.ToggleBar() end
  if Raid and type(text) == "string" and text:lower():match("^%s*me%s*$") then return Raid.ToggleOwn() end
  if Raid and type(text) == "string" and text:lower():match("^%s*tanks%s*$") then return Raid.ToggleAsk() end
  local size = type(text) == "string" and text:lower():match("^%s*scale%s*(.-)%s*$")
  if size then return setSize(size) end
  local loot = Master and type(text) == "string" and text:match("^%s*[Ll][Oo][Oo][Tt]%f[%A]%s*(.-)%s*$")
  if loot == "" then return U.Try(Master, "Toggle") end
  if loot then  -- an item link, and maybe a GP price behind it
    return U.Try(Master, "PutText", loot)
  end
  local word = type(text) == "string" and text:lower():match("^%s*(.-)%s*$")
  if Night and word == "night" then return U.Try(Night, "Toggle") end
  if Hand and word == "hand" then return U.Try(Hand, "Toggle") end
  if Hand and word == "won" then return U.Try(Hand, "Won") end
  if Pick and word == "pick" then return U.Try(Pick, "Toggle") end
  if word and word:match("^learn%f[%A]") then return print("SlowPatrol: This is now /sp tutorial.") end
  word = word and word:gsub("^tutorial%f[%A]", "learn")  -- the page's key is still "learn"
  if Test and (word == "test" or word == "test off" or word == "learn off") then
    if word == "test" then return U.Try(Test, "Start") end
    return U.Try(Test, "Stop", true)
  end
  if Test and word == "learn" then return U.Try(ns.Main, "Show", "learn") end
  if Test and word == "learn example" then return U.Try(Test, "Example") end
  if Vote and word == "check" then return U.Try(Vote, "Check") end
  if Vote and word == "who" then return U.Try(Vote, "AskWho") end
  if word == "update" then return U.Try(ns.Check, "Update") end
  local option, value = (word or ""):match("^(%a+)%s*(%a*)$")
  if Vote and (option == "sound" or option == "autopass") then return U.Try(Vote, "Option", option, value) end
  if Vote and type(text) == "string" and text:lower():match("^%s*standings%s*$") then return U.Try(Vote, "ToggleStandings") end
  if Vote and type(text) == "string" and text:lower():match("^%s*vote%s*$") then return U.Try(Vote, "Reopen") end
  local font = type(text) == "string" and text:match("^%s*[Ff][Oo][Nn][Tt]%s*(.-)%s*$")
  if font then return setFace(font) end
  toggle()
end

do
  local button = CreateFrame("Button", "SlowPatrolMinimapButton", Minimap)
  ns.minimap = button
  button:SetSize(32, 32)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  local x, y
  -- an addon that gathers the minimap's buttons has put it somewhere else: then its place is that addon's
  local function ours()
    local _, to, _, px, py = button:GetPoint(1)
    return to == Minimap and math.abs((px or 0) - x) < 0.5 and math.abs((py or 0) - y) < 0.5
  end
  local function place()
    if x and not ours() then return end
    local angle = math.rad(SlowPatrolDB and tonumber(SlowPatrolDB.minimap) or 235)
    local cos, sin = math.cos(angle), math.sin(angle)
    if GetMinimapShape and GetMinimapShape() == "SQUARE" then
      local most = math.max(math.abs(cos), math.abs(sin))
      cos, sin = cos / most, sin / most
    end
    x, y = cos * (Minimap:GetWidth() / 2 + 5), sin * (Minimap:GetHeight() / 2 + 5)
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
  end
  place()
  ns.PlaceMinimap = place
  -- at its own place and to be seen: not collected by another addon, hidden or see-through (the tour asks)
  ns.minimapOurs = function()
    return ours() and button:IsVisible() and (not button.GetEffectiveAlpha or button:GetEffectiveAlpha() > 0)
  end
  Minimap:HookScript("OnSizeChanged", place)
  button:RegisterForDrag("LeftButton")
  U.On(button, "OnDragStart", function(self)
    if not ours() then return end
    GameTooltip:Hide()
    U.On(self, "OnUpdate", function()
      local scale, cx, cy = Minimap:GetEffectiveScale(), GetCursorPosition()
      local mx, my = Minimap:GetCenter()
      SlowPatrolDB.minimap = math.floor(math.deg(math.atan2(cy / scale - my, cx / scale - mx)) + 0.5)
      place()
    end)
  end)
  local function drop(self) self:SetScript("OnUpdate", nil) end
  U.On(button, "OnDragStop", drop)
  U.On(button, "OnHide", drop)
  local icon = button:CreateTexture(nil, "ARTWORK")
  if ns.textures then
    local back = button:CreateTexture(nil, "BACKGROUND")  -- dark and round, so that the turtle reads on any map
    back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    back:SetSize(24, 24)
    back:SetPoint("CENTER")
    icon:SetTexture(U.LOGO)
    icon:SetSize(20, 20)
  else
    icon:SetTexture("Interface\\Icons\\Ability_Hunter_Pet_Turtle")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetSize(18, 18)
  end
  icon:SetPoint("CENTER")
  local ring = button:CreateTexture(nil, "OVERLAY")
  ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  ring:SetSize(54, 54)
  ring:SetPoint("TOPLEFT")
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  U.On(button, "OnClick", function(_, mouse)
    if Raid and mouse == "RightButton" then
      if Hub and Hub.Windows then return U.Try(Hub, "Windows", button) end
      return Raid.ToggleBar()
    end
    toggle()
  end)
  U.On(button, "OnEnter", function(self)
    U.Tip(self)
    GameTooltip:SetText("Slow Patrol Raid Tools")
    GameTooltip:AddLine("Click: open or close the window", 1, 1, 1)
    if Raid then GameTooltip:AddLine(Hub and Hub.Windows and "Right click: every window" or "Right click: open or close the Boss bar", 1, 1, 1) end
    if ours() then GameTooltip:AddLine("Drag: move it along the minimap", 1, 1, 1) end
    GameTooltip:Show()
  end)
  U.On(button, "OnLeave", function() GameTooltip:Hide() end)
end

local events = CreateFrame("Frame")
ns.Events = events
for _, event in ipairs({ "ADDON_LOADED", "GROUP_ROSTER_UPDATE", "LFG_LIST_APPLICANT_LIST_UPDATED",
  "LFG_LIST_APPLICANT_UPDATED", "GET_ITEM_INFO_RECEIVED", "LFG_LIST_SEARCH_RESULTS_RECEIVED", "LFG_LIST_SEARCH_RESULT_UPDATED",
  "ADDON_RESTRICTION_STATE_CHANGED", "INSPECT_READY", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "CHAT_MSG_WHISPER", "CHAT_MSG_ADDON", "PLAYER_LOGOUT" }) do
  events:RegisterEvent(event)
end
if Vote then
  Vote.refused = {}
  for _, event in ipairs({ "CHAT_MSG_SYSTEM", "GUILD_ROSTER_UPDATE", "LOOT_READY", "LOOT_OPENED", "LOOT_SLOT_CLEARED", "LOOT_CLOSED",  -- the first: roll lines
    "ENCOUNTER_END", "BOSS_KILL" }) do
    if not pcall(events.RegisterEvent, events, event) then table.insert(Vote.refused, event) end  -- a client that does not know it
  end
end
-- events of the list to hand out and of picking up; true: nothing else here wants it
local LOOTING = {}
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "TRADE_SHOW", "TRADE_CLOSED", "TRADE_ACCEPT_UPDATE", "TRADE_PLAYER_ITEM_CHANGED",
  "TRADE_TARGET_ITEM_CHANGED", "TRADE_MONEY_CHANGED", "UI_INFO_MESSAGE", "UI_ERROR_MESSAGE", "ADDON_ACTION_FORBIDDEN", "ADDON_ACTION_BLOCKED",
  "START_LOOT_ROLL", "CONFIRM_LOOT_ROLL", "PARTY_LOOT_METHOD_CHANGED", "UNIT_SPELLCAST_SUCCEEDED", "CHAT_MSG_LOOT" }) do
  LOOTING[event] = Vote and pcall(events.RegisterEvent, events, event) or nil
end
for _, event in ipairs({ "LFG_LIST_SEARCH_FAILED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "ENCOUNTER_START", "READY_CHECK", "READY_CHECK_CONFIRM", "READY_CHECK_FINISHED", "START_PLAYER_COUNTDOWN", "CANCEL_PLAYER_COUNTDOWN" }) do  -- how a search can end; a boss pull
  pcall(events.RegisterEvent, events, event)
end
for _, event in ipairs({ "LOOT_READY", "LOOT_OPENED", "LOOT_SLOT_CLEARED", "LOOT_CLOSED", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_DISABLED",
  "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "ENCOUNTER_END" }) do
  LOOTING[event] = false
end
-- while the tour runs, what really comes in lands in your real settings and record (LootTest.lua: X.Real)
local function real(fn)
  if Test and Vote and Vote.testing then return U.Try(Test, "Real", fn) end
  fn()
end

pcall(events.RegisterEvent, events, "UNIT_CONNECTION")
U.On(events, "OnEvent", function(_, event, first, ...)
  if ns.Outside and ns.Outside(event, first, ...) then return end
  if event == "GROUP_ROSTER_UPDATE" or event == "UNIT_CONNECTION" then
    U.Try(Master, "Seen")  -- since when somebody is offline: a vote waits two minutes for them
    if event == "GROUP_ROSTER_UPDATE" then U.Try(ns.WishSync, "Roster") end
    if event == "UNIT_CONNECTION" then return end
  end
  if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA"
    or event == "GROUP_ROSTER_UPDATE" or event == "GUILD_ROSTER_UPDATE" then
    if event == "GUILD_ROSTER_UPDATE" then U.Try(Vote, "Event", event) end  -- the old list goes first: the tour's question reads the new one
    U.Try(Test, "Event", event)
    U.Try(ns.Check, "Event", event)
    if event == "ZONE_CHANGED_NEW_AREA" then return end
  end
  if search.running and (event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN") and plain(first) == "SlowPatrolRaidTools"
    and tostring(plain((...))):find("C_LFGList.Search", 1, true) then
    return ended("refused")
  end
  if LOOTING[event] ~= nil then
    U.Try(Hand, "Event", event, first, ...)
    U.Try(Pick, "Event", event, first, ...)
    if LOOTING[event] then return end
  end
  if event == "ADDON_LOADED" then
    if first ~= "SlowPatrolRaidTools" then return end
    SlowPatrolDB = type(SlowPatrolDB) == "table" and SlowPatrolDB or {}
    U.Try(Test, "Restore")  -- a tour that never ended: its copy first, before anything reads or prunes
    SlowPatrolDB.results = type(SlowPatrolDB.results) == "table" and SlowPatrolDB.results or {}
    SlowPatrolDB.whispers = type(SlowPatrolDB.whispers) == "table" and SlowPatrolDB.whispers or {}
    U.Scale(SlowPatrolDB.scale)
    ns.PlaceMinimap()
    if type(SlowPatrolDB.font) == "string" then U.Face(SlowPatrolDB.font) end
    Text.Prune(SlowPatrolDB.results, time())
    for _, key in ipairs({ "texts", "picked" }) do
      SlowPatrolDB[key] = type(SlowPatrolDB[key]) == "table" and SlowPatrolDB[key] or {}
    end
    local texts, old = SlowPatrolDB.texts, SlowPatrolDB.weights  -- old: 1.1.0 kept one text, it becomes its own zone's
    if type(old) == "table" then
      local its = Text.ZoneOf(type(old.title) == "string" and old.title or nil) or Text.ZONES[1]
      texts[its] = texts[its] or old
      SlowPatrolDB.zone = SlowPatrolDB.zone or its
      SlowPatrolDB.weights = nil
    end
    for name, w in pairs(texts) do
      if not (type(w) == "table" and type(w.rows) == "table" and time() - (w.at or 0) <= 7 * 24 * 3600) then texts[name] = nil end
    end
    if TooltipDataProcessor and Enum and Enum.TooltipDataType then
      TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, onTooltip)
    end
    if Raid then
      Raid.Loaded({ secret = secret, plain = plain, unitName = unitName, isMe = isMe, groupUnits = groupUnits, say = say, paint = paint,
        open = openRaid, copy = function(text, help) showBox(text, help) end,
        view = function() return win and win:IsShown() and body:IsShown() and view end })
    end
    if Vote then
      U.Try(Vote, "Loaded", { plain = plain, secret = secret, isMe = isMe, unitName = unitName, groupUnits = groupUnits,
        open = function(text, help)  -- the copy box of the main window
          if not win then build() end
          if not win:IsShown() then
            win:Show()
            if hubbed then U.Try(Hub, "Open") end
          end
          showList()
          showBox(text, help)
        end })
    end
  elseif event == "PLAYER_LOGOUT" then  -- before the game writes the file: nothing of a tour goes into it
    U.Try(Test, "Restore")
  elseif event == "READY_CHECK" then
    if Raid and not (Vote and Vote.testing) then Raid.ReadyCheck(first, (...)) end
  elseif event == "READY_CHECK_CONFIRM" or event == "READY_CHECK_FINISHED" then
    if Raid and not (Vote and Vote.testing) then U.Try(Raid, "ReadyState", event == "READY_CHECK_FINISHED") end
  elseif event == "START_PLAYER_COUNTDOWN" or event == "CANCEL_PLAYER_COUNTDOWN" then
    if Raid and not (Vote and Vote.testing) then U.Try(Raid, event == "START_PLAYER_COUNTDOWN" and "Countdown" or "CountdownOff", first, (...)) end
  elseif event == "CHAT_MSG_ADDON" then  -- every addon's messages come by here
    U.Try(Vote, "Heard", first, (select(3, ...)))
    if Raid and plain(first) == "SlowPatrol" then  -- only ours: the tour's swapping is not for every addon's chatter
      local rest = { ... }
      real(function() Raid.Message(first, unpack(rest)) end)
    end
    U.Try(Vote, "Message", first, ...)
  elseif event == "CHAT_MSG_WHISPER" then
    gotWhisper(first, (...), (select(11, ...)))
    if view == "whispers" then refresh() end
  elseif event == "CHAT_MSG_SYSTEM" then
    U.Try(Master, "System", first)
  elseif event == "GUILD_ROSTER_UPDATE" then
    refresh()  -- who is in the guild decides what a row shows
  elseif event == "LOOT_READY" or event == "LOOT_OPENED" or event == "LOOT_SLOT_CLEARED" or event == "LOOT_CLOSED" then
    U.Try(Master, "Loot", event)
  elseif event == "ENCOUNTER_END" or event == "BOSS_KILL" then
    U.Try(Night, "Event", event, first, ...)
    if Raid and event == "ENCOUNTER_END" then Raid.Event(event) end  -- a tank's request that waited out the fight
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    itemLoaded()
    U.Try(Vote, "Event", event, first, ...)
  elseif event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" or event == "LFG_LIST_SEARCH_RESULT_UPDATED" then
    if event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then  -- ours, or a search made elsewhere: the game keeps one
      -- ours goes to the zone it was asked for; one made in the game's own finder to the zone that is picked now
      Z.owner, Z.asked = Z.asked and GetTime() - Z.askedAt <= 60 and Z.asked or zone(), nil
      cleared, search.running, search.pending = false, false, true
      greys()
    end
    queueSearch()
  elseif event == "LFG_LIST_SEARCH_FAILED" then
    local why = plain(first)
    Z.asked = nil  -- also after the 15 seconds: what the game holds next is not the answer to ours
    if search.running then ended("failed", type(why) == "string" and why or nil) end
  elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    return
  elseif event == "INSPECT_READY" then
    local guid = plain(first)  -- other addons inspect too: only the one we asked for counts
    if guid and run and run.current and run.current.guid == guid then run.current.ready = true end
  elseif event == "ENCOUNTER_START" then
    if Raid then Raid.Event(event) end
  elseif event == "PLAYER_REGEN_DISABLED" then
    if run then finish("Stopped: in combat") end
    if Raid then Raid.Event(event) end
    U.Try(Night, "Event", event)
  elseif event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_ENTERING_WORLD" then
    if Raid then Raid.Event(event) end
    if event == "PLAYER_ENTERING_WORLD" and (first or (...)) and C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("SlowPatrol") then  -- login or /reload
      print("SlowPatrol: the old version is still installed, so everything shows twice. Delete the folder SlowPatrol from your AddOns folder, then type /reload.")
    end
  else
    applicantsDirty = true
    if event == "GROUP_ROSTER_UPDATE" and Raid then real(function() Raid.Event(event) end) end
    if event == "ADDON_RESTRICTION_STATE_CHANGED" then queueSearch() end
    refresh()
  end
end)
