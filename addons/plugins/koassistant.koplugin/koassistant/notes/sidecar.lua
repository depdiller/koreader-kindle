local DocSettings = require("docsettings")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

--- Check alternate storage mode locations for a sidecar file (lazy migration on mode switch)
--- @param document_path string The document file path
--- @param current_path string The expected path in current storage mode
--- @param filename string The sidecar filename
--- @return boolean migrated Whether a file was migrated to current_path
return function(reader_settings, document_path, current_path, filename)
    local current = reader_settings:readSetting("document_metadata_folder", "doc")
    local alternates = { "doc", "dir" }
    if DocSettings.isHashLocationEnabled() then
        table.insert(alternates, "hash")
    end
    for _idx, loc in ipairs(alternates) do
        if loc ~= current then
            local alt_dir = DocSettings:getSidecarDir(document_path, loc)
            local alt_path = alt_dir .. "/" .. filename
            if lfs.attributes(alt_path, "mode") == "file" then
                local util = require("util")
                local dir = current_path:match("(.*/)") or ""
                if dir ~= "" then util.makePath(dir) end
                local ok, err = os.rename(alt_path, current_path)
                if ok then
                    logger.info("KOAssistant: Migrated sidecar file", filename, "from alternate storage location")
                    return true
                else
                    logger.warn("KOAssistant: Failed to migrate sidecar file", filename, ":", err)
                end
            end
        end
    end
    return false
end
