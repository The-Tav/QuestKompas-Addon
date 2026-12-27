-- QuestKompas: shared namespace and QuestieDB handshake.
-- The first file after the texts (Locales/), so that it can say what is wrong in the player's language.
-- Every file receives the same private table `ns` from the client; nothing is put in _G
-- except the SavedVariables the TOC declares and the slash commands.

local addonName, ns = ...

ns.name = addonName

--- Contract we are written against. See QuestieDB docs/api.md "Contract version". 6 is the
--- oldest with GetLibQuestieDB; the one contract-7 call (corrections callback) is optional.
ns.QUESTIEDB_CONTRACT = 6

local function readVersion()
    local getMetadata = C_AddOns and C_AddOns.GetAddOnMetadata
    local version = getMetadata and getMetadata(addonName, "Version")
    -- An unpackaged checkout still carries the packager token.
    if not version or version:find("@", 1, true) then
        return "dev"
    end
    return version
end
ns.version = readVersion()

--- Small module registry so files can declare a module once and look others up by name.
--- Modules are plain tables; load order in the TOC decides when they exist.
ns.modules = {}

---@param name string
---@return table
function ns.NewModule(name)
    assert(not ns.modules[name], "QuestKompas: module defined twice: " .. name)
    local module = {}
    ns.modules[name] = module
    ns[name] = module
    return module
end

--- Stops the addon and says why: now, again once the player is in the world (a message
--- printed while addons load is easy to miss), and on every /qk.
local function disable(reason)
    ns.disabled = true
    ns.disabledReason = reason
    local message = "|cffff5555QuestKompas|r: " .. reason
    print(message)
    local frame = CreateFrame("Frame")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:SetScript("OnEvent", function(self)
        self:UnregisterAllEvents()
        print(message)
    end)
end

-- QuestieDB handshake. QuestieDB is an optional dependency in the TOC on purpose: as a hard
-- dependency the client would silently skip us without it, and /qk would be an unknown
-- command. Loaded after QuestieDB when it is there; says what is missing when it is not.
if type(GetLibQuestieDB) ~= "function" then
    disable(ns.L.QUESTIEDB_MISSING)
    return
end

local lib, reason = GetLibQuestieDB(ns.QUESTIEDB_CONTRACT, addonName)
if not lib then
    -- QuestieDB prints its own explanation for the player; keep ours short.
    disable(ns.L.QUESTIEDB_REFUSED:format(tostring(reason)))
    return
end
ns.LibQuestieDB = lib
