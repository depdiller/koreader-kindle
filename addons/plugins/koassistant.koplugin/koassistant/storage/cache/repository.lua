local DocSettings = require("docsettings")
local FileStorage = require("koassistant_file_storage")
local dump = require("dump")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

return function(ActionCache, Sidecars, updateArtifactIndex)
    local CACHE_FILENAME = "koassistant_cache.lua"

    --- Get cache file path for a document
    --- @param document_path string The document file path
    --- @return string|nil cache_path The full path to the cache file
    local function getPath(document_path)
        if not document_path
            or document_path == "__GENERAL_CHATS__"
            or document_path == "__MULTI_BOOK_CHATS__" then
            return nil
        end
        local sidecar_dir = DocSettings:getSidecarDir(document_path)
        return sidecar_dir .. "/" .. CACHE_FILENAME
    end

    --- Load cache from file
    --- @param document_path string The document file path
    --- @return table cache The cache table (empty if not found)
    local function loadCache(document_path)
        local path = ActionCache.getPath(document_path)
        if not path then return {} end

        path = Sidecars.resolve(document_path, path, CACHE_FILENAME)
        if lfs.attributes(path, "mode") ~= "file" then return {} end

        local ok, cache = pcall(dofile, path)
        if ok and type(cache) == "table" then
            return cache
        else
            logger.warn("KOAssistant ActionCache: Failed to load cache:", path)
            return {}
        end
    end

    --- Save cache to file
    --- @param document_path string The document file path
    --- @param cache table The cache table to save
    --- @return boolean success Whether save succeeded
    local function saveCache(document_path, cache)
        local path = ActionCache.getPath(document_path)
        if not path then return false end

        if not next(cache) then return ActionCache.clearAll(document_path) end

        path = Sidecars.resolve(document_path, path, CACHE_FILENAME)
        require("util").makePath(path:match("(.*/)"))
        local ok, err = FileStorage.write(path, function(write)
            write("return {\n")
            -- Serialize one entry at a time to avoid a second copy of the whole cache.
            for action_id, entry in pairs(cache) do
                if type(action_id) == "string" and type(entry) == "table" then
                    write(string.format("    [%q] = ", action_id), dump(entry), ",\n")
                end
            end
            write("}\n")
        end)
        if not ok then
            logger.err("KOAssistant ActionCache: Failed to write cache:", err)
            return false
        end

        logger.info("KOAssistant ActionCache: Saved cache for", document_path)
        updateArtifactIndex(document_path, cache)
        return true
    end

    --- Clear all cached entries for a document
    --- @param document_path string The document file path
    --- @return boolean success Whether clear succeeded
    local function clearAll(document_path)
        local path = ActionCache.getPath(document_path)
        if not path then return false end

        if not Sidecars.remove(document_path, path, CACHE_FILENAME) then return false end
        logger.info("KOAssistant ActionCache: Cleared all cache for", document_path)
        updateArtifactIndex(document_path, nil)
        return true
    end

    local function hasCacheFile(document_path)
        local path = ActionCache.getPath(document_path)
        return path and Sidecars.find(document_path, path, CACHE_FILENAME) ~= nil
    end

    --- Refresh the artifact index for a document by loading its cache.
    --- Call this when artifacts are discovered through read-only paths (e.g., viewCache).
    --- @param document_path string The document file path
    local function refreshIndex(document_path)
        local cache = loadCache(document_path)
        updateArtifactIndex(document_path, next(cache) and cache or nil)
    end

    return {
        load = loadCache,
        save = saveCache,
        getPath = getPath,
        clearAll = clearAll,
        hasCacheFile = hasCacheFile,
        refreshIndex = refreshIndex,
    }
end
