-- A text of the website packed into one short code: "!SP1!" + base64 of the raw deflate of (check value + the text as it is).
-- The check value stops a changed or half copied code. It is no signature: this code is public.
local _, ns = ...
local C = {}
if ns then ns.Code = C end

local SALT, MOD = "SlowPatrol code 1", 4294967291
local MOST_CODE, MOST_TEXT = 262144, 2097152  -- characters pasted, and bytes unpacked: far over a full evening's text

C.SHORT = "This code is not complete. Copy it again on the website."
C.NEWER = "Made by a newer website. Update the addon."
C.CANNOT = "This version of the game cannot read the website's codes."

-- every step keeps the sum under 2^53, so plain numbers do it without a bit library; one changed byte always changes it
function C.Check(text)
  local h = 0
  for i = 1, #text, 4096 do
    local bytes = { text:byte(i, math.min(i + 4095, #text)) }
    for k = 1, #bytes do h = (h * 131 + bytes[k]) % MOD end
  end
  return ("%04x%04x"):format(math.floor(h / 65536), h % 65536)
end

-- what the check value is made of: the salt, the purpose ("list": a raider's wish list, "text": everything else), the list's
-- character (else empty) and the text
function C.Summed(text)
  local who = text:match("^SPB1;([^;\r\n]+);")
  return table.concat({ SALT, who and "list" or "text", who or "", text }, "\n")
end

-- the game's own unpacking -> the bytes, or nil
local function unpacked(s)
  local ok, got = pcall(function() return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s)) end)
  return ok and type(got) == "string" and got or nil
end

-- a pasted text -> nil: it is no code; the text inside; or false and what to say
function C.Open(pasted)
  local start = tostring(pasted or ""):gsub("^\239\187\191", ""):match("^%s*(.-)%s*$")
  local form, body = start:match("^!SP(%d+)!(.*)$")
  if not form then
    return nil
  end
  if form ~= "1" then return false, C.NEWER end
  local api = C_EncodingUtil
  if not (type(api) == "table" and api.DecodeBase64 and api.DecompressString) then return false, C.CANNOT end
  body = body:gsub("%s", "")
  if #body > MOST_CODE then return false, C.SHORT end
  local all = unpacked(body)
  if not all or #all > MOST_TEXT + 8 then return false, C.SHORT end
  local check, text = all:sub(1, 8), all:sub(9)
  if C.Check(C.Summed(text)) ~= check then return false, C.SHORT end
  return text
end

return C
