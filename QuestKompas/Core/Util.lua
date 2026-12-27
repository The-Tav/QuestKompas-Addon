-- Small pure helpers shared by every module. No WoW API calls here, so tests can load it as is.

local _, ns = ...
local Util = ns.NewModule("Util")

local floor, sqrt = math.floor, math.sqrt

--- Whether an id from QuestieDB points at something: it reads 0 for none.
function Util.IsSet(id)
    return id ~= nil and id ~= 0
end

--- Tests one flag in a bitmask with arithmetic instead of bit.band.
--- QuestieDB race masks exceed 32 bits (Skyborne uses bits 32 and 33), where bit.band breaks.
---@param mask number
---@param flag number a power of two
---@return boolean
function Util.HasFlag(mask, flag)
    if not mask or mask == 0 or not flag or flag <= 0 then
        return false
    end
    return (mask % (2 * flag)) >= flag
end

--- A requirement mask of 0 or nil means "everyone".
---@param requiredMask number?
---@param playerFlag number?
---@return boolean
function Util.MatchesMask(requiredMask, playerFlag)
    if not requiredMask or requiredMask == 0 then
        return true
    end
    if not playerFlag then
        return false
    end
    return Util.HasFlag(requiredMask, playerFlag)
end

---@param list table?
---@return table<any, boolean>
function Util.ToSet(list)
    local set = {}
    if list then
        for i = 1, #list do
            set[list[i]] = true
        end
    end
    return set
end

---@param list table?
---@param set table<any, any>
---@return boolean any whether something in the list is in the set
function Util.AnyIn(list, set)
    if list then
        for i = 1, #list do
            if set[list[i]] then
                return true
            end
        end
    end
    return false
end

---@return number
function Util.Distance(x1, y1, x2, y2)
    local dx, dy = x1 - x2, y1 - y2
    return sqrt(dx * dx + dy * dy)
end

--- Whether a name says that the thing is a leftover in the game's data. Blizzard renames what it takes
--- out of use to put it at the end of its lists, such as "zzOLDRiverglades, Farholde Keep".
---@param name string?
---@return boolean
function Util.IsLeftover(name)
    return name ~= nil and (name:find("^zz") ~= nil or name:find("^<?UNUSED") ~= nil
        or name:find("DEPRECATED", 1, true) ~= nil)
end

-- The two bytes of the letters that string.upper and string.lower leave alone, by capital: those of Western Europe
-- and the Cyrillic ones.
local CAPITALS, SMALLS = {}, {}
local function pairLetters(first, last, capitalLead, smallLead, offset)
    for byte = first, last do
        local capital = string.char(capitalLead, byte)
        local small = string.char(smallLead, byte + offset)
        CAPITALS[small], SMALLS[capital] = capital, small
    end
end
pairLetters(0x80, 0x96, 0xC3, 0xC3, 0x20)  -- À to Ö
pairLetters(0x98, 0x9E, 0xC3, 0xC3, 0x20)  -- Ø to Þ, without the sign ×
pairLetters(0x92, 0x92, 0xC5, 0xC5, 1)     -- Œ
pairLetters(0x81, 0x81, 0xD0, 0xD1, 0x10)  -- Ё
pairLetters(0x90, 0x9F, 0xD0, 0xD0, 0x20)  -- А to П
pairLetters(0xA0, 0xAF, 0xD0, 0xD1, -0x20) -- Р to Я
local TWO_BYTES = "[\195\197\208\209][\128-\191]"

--- Small letters, also those with accents and the Cyrillic ones.
---@param text string
---@return string
function Util.Lower(text)
    return (text:lower():gsub(TWO_BYTES, SMALLS))
end

--- Gives a sentence its first capital, also behind a colour code.
---@param text string
---@return string
function Util.Capitalize(text)
    local code, rest = text:match("^(|c%x%x%x%x%x%x%x%x)(.*)$")
    rest = rest or text
    local letter = rest:match("^" .. TWO_BYTES)
    if letter then
        return (code or "") .. (CAPITALS[letter] or letter) .. rest:sub(3)
    end
    return (code or "") .. rest:sub(1, 1):upper() .. rest:sub(2)
end

local thousands, decimalPoint -- of a language the player chose; else the game knows

--- For a language that is not the game's.
function Util.SetSeparators(large, decimal)
    thousands, decimalPoint = large, decimal
end

--- Writes a number with decimals as the player's language does: "2.5" or "2,5".
---@param value number
---@param decimals number
---@return string
function Util.FormatDecimal(value, decimals)
    return ((("%%.%df"):format(decimals)):format(value):gsub("%.", decimalPoint or DECIMAL_SEPERATOR or "."))
end

--- Formats an integer with thousands separators as the player's language has them: "12,500", "12.500" or "12500".
---@param value number
---@return string
function Util.FormatNumber(value)
    local text = tostring(floor((value or 0) + 0.5))
    local sign, digits = text:match("^(-?)(%d+)$")
    if not digits then
        return text
    end
    local formatted = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return sign .. formatted:gsub(",", thousands or LARGE_NUMBER_SEPERATOR or ",") -- the game spells it this way
end

--- Case-insensitive plain substring test, used to match quest log objective text to database names.
---@param haystack string?
---@param needle string?
---@return boolean
function Util.ContainsIgnoreCase(haystack, needle)
    if not haystack or not needle or needle == "" then
        return false
    end
    return Util.Lower(haystack):find(Util.Lower(needle), 1, true) ~= nil
end

---@param t table?
---@return number
function Util.Count(t)
    local n = 0
    if t then
        for _ in pairs(t) do
            n = n + 1
        end
    end
    return n
end

--- Whether the game keeps a value to itself: then it cannot be compared or looked into.
---@return boolean
function Util.IsSecret(value)
    return issecretvalue ~= nil and issecretvalue(value) == true
end

--- Which NPC a unit is; nil for players, things and nobody.
---@param unit string e.g. "target", or "npc" for the one the player talks to
---@return number? npcId
function Util.NpcId(unit)
    local guid = UnitGUID and UnitGUID(unit)
    if not guid or Util.IsSecret(guid) then
        return nil
    end
    local kind, _, _, _, _, id = strsplit("-", guid)
    return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil
end

--- Puts a key in a binary heap, a list of { cost, key } that gives the cheapest one back first.
function Util.HeapPush(heap, cost, key)
    local i = #heap + 1
    heap[i] = { cost, key }
    while i > 1 do
        local parent = floor(i / 2)
        if heap[parent][1] <= heap[i][1] then
            break
        end
        heap[parent], heap[i] = heap[i], heap[parent]
        i = parent
    end
end

--- Takes the cheapest key out of a heap that is not empty.
---@return number cost, any key
function Util.HeapPop(heap)
    local top = heap[1]
    local last = table.remove(heap)
    if #heap > 0 then
        heap[1] = last
        local i = 1
        while true do
            local left, right, smallest = i * 2, i * 2 + 1, i
            if heap[left] and heap[left][1] < heap[smallest][1] then smallest = left end
            if heap[right] and heap[right][1] < heap[smallest][1] then smallest = right end
            if smallest == i then
                break
            end
            heap[i], heap[smallest] = heap[smallest], heap[i]
            i = smallest
        end
    end
    return top[1], top[2]
end

function Util.Print(message)
    print("|cff4fc3f7QuestKompas|r: " .. tostring(message))
end

function Util.Debug(message)
    if ns.Settings and ns.Settings.Get("debug") then
        print("|cff888888QuestKompas debug|r: " .. tostring(message))
    end
end
