-- What a pasted text would bring in, told before the press: nothing is saved, sent or stopped by looking.
local _, ns = ...
local P = {}
ns.Paste = P

local function count(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

local NOLEAD = "Groups and scores not kept: the website does not mark you Raid leader"

-- -> may it be imported, and the line under the box. The line begins with what it is, so it never hangs on its colour
function P.Judge(text)
  local V, Raid, Text = ns.LootVote, ns.Raid, ns.Text
  if (text or ""):match("^%s*$") then return false, "Nothing to import yet: paste a text from the website." end
  if ns.practice then return false, "Cannot import: practice is on. Stop practice first." end
  if V and V.testing and V.fake then return false, "Cannot import: the tutorial is on. Close it first." end
  local loot, rest = nil, text
  if V then loot, rest = ns.UI.Try(V, "Preview", text) end
  rest = rest or text
  local me = ns.UI.Try(V, "Me")
  local lead
  if loot and not loot.noguild then lead = loot.lead else lead = ns.UI.Try(V, "Lead", me) end
  local groups, skipped
  if Raid then groups, skipped = ns.UI.Try(Raid, "Parse", rest) end
  local results, weights
  if not groups then results, weights = Text.Split(rest) end
  local comes, warns = {}, {}
  if lead == false and (groups or results or weights) then
    warns[#warns + 1] = NOLEAD
  elseif groups then
    local n = 0
    for _, raid in ipairs(groups.raids) do n = n + #raid.players end
    comes[#comes + 1] = "raid groups for " .. count(n, "player")
    if skipped > 0 then warns[#warns + 1] = count(skipped, "line") .. " cannot be read" end
    local mine = ns.UI.Try(Raid, "Made")  -- an older Raid.lua has none
    if mine and (groups.made or 0) < mine then warns[#warns + 1] = "these groups are older than yours" end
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
      warns[#warns + 1] = "the loot part is cut off or damaged: copy it again on the website"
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
  if why ~= "" then return true, "Warning: " .. why:sub(1, 1):upper() .. why:sub(2) .. ". " .. words end
  return true, words
end
