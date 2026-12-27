-- How many of something a quest asks for, read from the quest's own words. The log says it once the quest is
-- taken, but whether it is worth taking has to be known before, and QuestieDB has no numbers. "Kill 10
-- Syndicate Highwaymen and 6 Syndicate Mercenaries" does.
-- Pure: works on text, so the tests can check it without a game client.

local _, ns = ...
local Asks = ns.NewModule("Asks")

local WORDS = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9, ten = 10,
    eleven = 11, twelve = 12, fifteen = 15, twenty = 20 }
local ENDINGS = { "'s", "ies", "es", "en", "an", "s", "y" }
local STEM_LETTERS = 7
Asks.NUMBER_LETTERS = 16 -- how far before the name its number may stand: "10 pairs of ..."

--- A word without its ending, so that "Highwaymen" is "Highwayman", "Pouches" is "Pouch" and "Oracles" is "Oracle".
local function stem(word)
    word = word:lower()
    for _, ending in ipairs(ENDINGS) do
        if #word > #ending + 2 and word:sub(-#ending) == ending then
            word = word:sub(1, -#ending - 1)
            break
        end
    end
    return (word:gsub("(..)e$", "%1")):sub(1, STEM_LETTERS)
end

---@return table[] { at, stem, number? }
local function wordsOf(text)
    local words = {}
    for at, word in text:gmatch("()([%a%d'\128-\255]+)") do
        -- The 4 in "XT:4" is part of a name.
        local number = text:sub(at - 1, at - 1) ~= ":" and (tonumber(word) or WORDS[word:lower()]) or nil
        words[#words + 1] = { at = at, stem = stem(word), number = number }
    end
    return words
end

--- How many of the wanted words, from `first` on, stand in the text from `at` on.
local function matching(wanted, first, words, at)
    local count = 0
    while wanted[first + count] and words[at + count] and words[at + count].stem == wanted[first + count].stem do
        count = count + 1
    end
    return count
end

--- The number in front of a word, when it is close enough to belong to it.
local function numberBefore(words, at)
    local before = at - 1
    while words[before] and words[at].at - words[before].at <= Asks.NUMBER_LETTERS do
        if words[before].number then
            return words[before].number
        end
        before = before - 1
    end
end

--- How many the text asks for of the creature, object or item with this name.
---@param text string? the quest's objectives
---@param name string?
---@return number? count 1 when it is named without a number, nil when it is not named
function Asks.Count(text, name)
    if not text or not name then
        return nil
    end
    local wanted, words = wordsOf(name), wordsOf(text)
    local unique = name:find("%d") ~= nil -- "Page 6" and "Reaper 6000": there is one of them
    local best, count = 0, nil
    for at = 1, #words do
        local matched = matching(wanted, 1, words, at)
        if matched > best or matched == best and matched > 0 and not count then
            best, count = matched, not unique and numberBefore(words, at) or nil
        end
    end
    -- Often only the end of the name comes with the number: "Of the Razormane tribe, kill 8 Water Seekers", "Use it on
    -- Lazy Peons. Wake up 5 peons".
    for first = 2, not unique and (best < #wanted or not count) and #wanted or 0 do
        for at = 2, #words do
            if words[at - 1].number and matching(wanted, first, words, at) == #wanted - first + 1 then
                return words[at - 1].number
            end
        end
    end
    return best > 0 and best >= #wanted / 2 and (count or 1) or nil
end
