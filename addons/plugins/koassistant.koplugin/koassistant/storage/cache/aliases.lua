local DocSettings = require("docsettings")
local FileStorage = require("koassistant_file_storage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

return function(ActionCache, Sidecars)
    local Aliases = {}

    local ALIASES_FILENAME = "koassistant_user_aliases.lua"

    --- Get path to user aliases file for a document
    --- @param document_path string The document file path
    --- @return string|nil path Full path, or nil if not applicable
    function Aliases.getUserAliasesPath(document_path)
        if not document_path
            or document_path == "__GENERAL_CHATS__"
            or document_path == "__MULTI_BOOK_CHATS__" then
            return nil
        end
        local sidecar_dir = DocSettings:getSidecarDir(document_path)
        return sidecar_dir .. "/" .. ALIASES_FILENAME
    end

    --- Load user-defined search term edits for X-Ray items
    --- Format: { [item_name] = { add = { ... }, ignore = { ... } } }
    --- Backward compatible with old format { [item_name] = { "alias1", "alias2" } }
    --- @param document_path string The document file path
    --- @return table aliases Mapping of item name → { add = {...}, ignore = {...} }
    function Aliases.getUserAliases(document_path)
        local path = ActionCache.getUserAliasesPath(document_path)
        if not path then return {} end

        path = Sidecars.resolve(document_path, path, ALIASES_FILENAME)
        if lfs.attributes(path, "mode") ~= "file" then return {} end

        local ok, data = pcall(dofile, path)
        if not ok or type(data) ~= "table" then
            logger.warn("KOAssistant ActionCache: Failed to load user aliases:", path)
            return {}
        end

        -- Normalize: old format { [name] = { "a", "b" } } → { [name] = { add = { "a", "b" } } }
        for name, entry in pairs(data) do
            if type(entry) == "table" and not entry.add and not entry.ignore then
                -- Old format: plain array of strings
                data[name] = { add = entry }
            end
        end
        return data
    end

    --- Save user-defined search term edits for X-Ray items
    --- @param document_path string The document file path
    --- @param aliases_table table Mapping of item name → { add = {...}, ignore = {...} }
    --- @return boolean success Whether save succeeded
    function Aliases.setUserAliases(document_path, aliases_table)
        local path = ActionCache.getUserAliasesPath(document_path)
        if not path then return false end

        local aliases = {}
        for name, entry in pairs(aliases_table) do
            if type(entry) == "table" and (#(entry.add or {}) > 0 or #(entry.ignore or {}) > 0) then
                aliases[name] = { add = entry.add or {}, ignore = entry.ignore }
            end
        end
        if not next(aliases) then return Sidecars.remove(document_path, path, ALIASES_FILENAME) end

        path = Sidecars.resolve(document_path, path, ALIASES_FILENAME)
        require("util").makePath(path:match("(.*/)"))
        local ok, err = FileStorage.writeTable(path, aliases)
        if not ok then
            logger.err("KOAssistant ActionCache: Failed to write user aliases:", err)
            return false
        end

        logger.info("KOAssistant ActionCache: Saved user aliases for", document_path)
        return true
    end

    return Aliases
end
