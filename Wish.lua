-- Wish lists: what this character wants from the drops. The readers and words only, no WoW calls but date(), so tests can run them.
local _, ns = ...
local W = {}
if ns then ns.Wish = W end

W.KEYS = { b = "bis", m = "major", n = "minor", o = "os" }

-- "wish;<character>;<at>;<items>", items = <item id><letter> joined -> character, {at, items = {[id] = letter}}; nil when it is not one
function W.Line(line)
  local name, at, items = tostring(line):match("^wish;([^;]+);(%d+);([%dbmno]+)$")
  if not name then return nil end
  local list, rest = { at = tonumber(at), items = {} }, items:gsub("(%d+)([bmno])", "")
  if rest ~= "" then return nil end
  for id, letter in items:gmatch("(%d+)([bmno])") do list.items[tonumber(id)] = letter end
  return name, list
end

-- Copy for the addon on Your page: "SPB1;<character>;<at>" and that character's wish line.
-- -> character, list; false when it starts as one but is not whole; nil when the text is something else
function W.Paste(text)
  local all = {}
  for l in tostring(text or ""):gsub("^\239\187\191", ""):gmatch("[^\r\n]+") do all[#all + 1] = l:match("^%s*(.-)%s*$") end
  for i, l in ipairs(all) do
    if l:match("^SPB1;") then
      local who = l:match("^SPB1;([^;]+);%d+$")
      local name, list = W.Line(all[i + 1] or "")
      if who and name == who then return name, list end
      return false
    end
  end
end

function W.Count(list)
  local n = 0
  for _ in pairs(list.items) do n = n + 1 end
  return n
end

-- "23 items - from the website, 27 Dec 14:02", and its age when the newest change is more than 14 days back
function W.About(list, now)
  local n = W.Count(list)
  local words = n .. (n == 1 and " item" or " items") .. " \194\183 from the website, " .. date("%d %b %H:%M", list.at):gsub("^0", "")
  local days = math.floor((now - list.at) / 86400)
  return days > 14 and words .. " \194\183 " .. days .. " days old" or words
end

-- The loot master's column List: what the list says for this item (nil: not on it), and whether the answer stands higher
-- than that in the vote's order of tiers. Not on the list is lowest; no list is never marked
function W.Against(list, item, answer, tiers)
  if not list then return nil, false end
  local function rank(key)
    for i, t in ipairs(tiers) do
      if t.key == key then return i end
    end
  end
  local letter, mine = list.items[item], rank(answer)
  if not mine then return letter, false end
  if not letter then return nil, true end
  local theirs = rank(W.KEYS[letter])
  return letter, theirs ~= nil and mine < theirs
end

function W.When(t) return (date("%d %b %H:%M", t):gsub("^0", "")) end

-- the line under the table: when the set was copied on the website, its age when that is more than a day before `at` (the start of
-- the raid night, or now), and how many cells come from a raider's own addon. No set: they all do
function W.Foot(made, at, own)
  if not made then return "List: from their own addon." end
  local words = "List: website, read " .. W.When(made)
  local days = math.floor((at - made) / 86400)
  if days >= 1 then words = words .. " \194\183 " .. days .. (days == 1 and " day old" or " days old") end
  if own and own > 0 then words = words .. " \194\183 " .. own .. " from their addon" end
  return words
end

-- "<id><letter>" joined, sorted by id, in pieces of at most `room` bytes
function W.Split(items, room)
  local ids, out, now = {}, {}, ""
  for id in pairs(items) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local one = id .. items[id]
    if #now + #one > room then out[#out + 1], now = now, "" end
    now = now .. one
  end
  out[#out + 1] = now
  return out
end

-- the items of such pieces put together again; nil when they are not whole
function W.Read(text)
  local _, list = W.Line("wish;x;0;" .. text)
  return list and list.items
end

return W
