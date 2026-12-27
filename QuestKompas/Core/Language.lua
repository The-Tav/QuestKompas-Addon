-- The language QuestKompas is written in. It follows the game, and that needs nothing from here: the files in
-- Locales/ know the client's language as they load. But some languages the game does not come in, and the player
-- can choose those. The names of quests, people and places stay as the game has them, and what the addon reads from
-- the game goes by the game's language too: ns.locale and ns.translated say nothing about what is chosen here.
--
-- The choice is in the SavedVariables, which are there from ADDON_LOADED on. So no file may read a text while it
-- loads. It keeps the name of the text and looks it up when it is needed; tests/spec/language_spec.lua checks that.
-- What is on the screen was written once, so a change takes effect when the interface is loaded again.

local _, ns = ...
local Language = ns.NewModule("Language")

local L, Util = ns.L, ns.Util

Language.DEFAULT = "game"

local KEYS = { "game", "daDK" }
-- `word` is what to type after /qk language. The separators are those of numbers: "12.500" and "2,5".
local LANGUAGES = {
    game = { name = "LANGUAGE_GAME", note = "LANGUAGE_GAME_NOTE", word = "game" },
    daDK = { name = "LANGUAGE_DANISH", note = "LANGUAGE_DANISH_NOTE", word = "dansk", thousands = ".", decimal = "," },
}

local current = Language.DEFAULT -- what the texts are in now
local question                   -- the one about loading the interface again, while it is up

--- Puts the texts of the chosen language over those of the game's. Once, right after Settings.Initialize.
function Language.Initialize()
    current = ns.Settings.Get("language")
    local spec = LANGUAGES[current]
    if not spec then -- edited by hand, or from a newer version
        current = Language.DEFAULT
        ns.Settings.Set("language", current)
    elseif ns.chosenTexts[current] then
        ns.Translate(ns.chosenTexts[current])
        Util.SetSeparators(spec.thousands, spec.decimal)
    end
end

---@return string[] keys in the order to show them
function Language.Keys()
    return KEYS
end

---@return { name: string, note: string, word: string }? names of texts, and the word for the command
function Language.Get(key)
    return LANGUAGES[key]
end

---@return string key of the language the texts are in
function Language.Current()
    return current
end

--- The language somebody means: the beginning of its word or its name.
---@param text string
---@return string? key
function Language.Find(text)
    text = Util.Lower(text)
    for _, key in ipairs(KEYS) do
        for _, name in ipairs({ LANGUAGES[key].word, Util.Lower(L[LANGUAGES[key].name]) }) do
            if name:sub(1, #text) == text then
                return key
            end
        end
    end
end

local function waits()
    question = nil
    Util.Print(L.LANGUAGE_WAITS)
end

--- The player chose a language: offers to load the interface again, if that is what it takes.
function Language.Changed()
    if question then
        StaticPopup_Hide("GENERIC_CONFIRMATION", question)
        question = nil
    end
    if ns.Settings.Get("language") == current then
        return
    end
    if InCombatLockdown() then
        waits()
        return
    end
    question = {
        text = L.LANGUAGE_RELOAD, acceptText = L.LANGUAGE_NOW, cancelText = L.LANGUAGE_LATER,
        callback = function()
            ns.WelcomeFrame.ComeBack()
            ReloadUI()
        end,
        cancelCallback = waits,
    }
    StaticPopup_ShowCustomGenericConfirmation(question)
end
