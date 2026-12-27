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

--- Gives a sentence its first capital, also behind a colour code.
---@param text string
---@return string
function Util.Capitalize(text)
    local code, rest = text:match("^(|c%x%x%x%x%x%x%x%x)(.*)$")
    rest = rest or text
    return (code or "") .. rest:sub(1, 1):upper() .. rest:sub(2)
end

--- Formats an integer with thousands separators, as English writes them: 12500 -> "12,500".
---@param value number
---@return string
function Util.FormatNumber(value)
    local text = tostring(floor((value or 0) + 0.5))
    local sign, digits = text:match("^(-?)(%d+)$")
    if not digits then
        return text
    end
    local formatted = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if formatted:sub(1, 1) == "," then
        formatted = formatted:sub(2)
    end
    return sign .. formatted
end

--- Case-insensitive plain substring test, used to match quest log objective text to database names.
---@param haystack string?
---@param needle string?
---@return boolean
function Util.ContainsIgnoreCase(haystack, needle)
    if not haystack or not needle or needle == "" then
        return false
    end
    return haystack:lower():find(needle:lower(), 1, true) ~= nil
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
