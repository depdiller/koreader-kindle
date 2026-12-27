local DocSettings = require("docsettings")
local FileStorage = require("koassistant_file_storage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

return function(settings)
    -- Metadata can live beside books, in the central directory, or under a hash.
    local function alternateSidecarPaths(document_path, filename)
        local current = settings():readSetting("document_metadata_folder", "doc")
        local locations = { "doc", "dir" }
        if DocSettings.isHashLocationEnabled() then locations[#locations + 1] = "hash" end
        local paths = {}
        for _, location in ipairs(locations) do
            if location ~= current then
                local directory = DocSettings:getSidecarDir(document_path, location)
                if directory then paths[#paths + 1] = directory .. "/" .. filename end
            end
        end
        return paths
    end

    local function findSidecar(document_path, path, filename)
        if lfs.attributes(path, "mode") == "file" then return path end
        for _, alternate in ipairs(alternateSidecarPaths(document_path, filename)) do
            if lfs.attributes(alternate, "mode") == "file" then return alternate end
        end
    end

    local function resolveSidecar(document_path, path, filename)
        local existing = findSidecar(document_path, path, filename)
        if not existing or existing == path then return path end

        require("util").makePath(path:match("(.*/)"))
        local ok, err = os.rename(existing, path)
        if ok then return path end

        -- Keep using the existing file when a location change cannot be applied.
        logger.warn("KOAssistant: Failed to migrate sidecar file", filename, ":", err)
        return existing
    end

    local function removeSidecars(document_path, path, filename)
        local paths = alternateSidecarPaths(document_path, filename)
        paths[#paths + 1] = path
        for _, candidate in ipairs(paths) do
            local ok, err = FileStorage.remove(candidate)
            if not ok then
                logger.warn("KOAssistant: Failed to remove sidecar file", filename, ":", err)
                return false
            end
        end
        return true
    end

    return { find = findSidecar, resolve = resolveSidecar, remove = removeSidecars }
end
