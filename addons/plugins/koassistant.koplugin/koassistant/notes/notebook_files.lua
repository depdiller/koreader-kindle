local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ffiutil = require("ffi/util")
local FileStorage = require("koassistant_file_storage")
local Reference = require("koassistant.notes.notebook_reference")
local migrateSidecarIfNeeded = require("koassistant.notes.sidecar")

local Files = {}

--- Append entry to notebook file
--- Creates sidecar directory if needed
--- @param notebook_path string Full path to the notebook file
--- @param entry string Formatted entry text to append
--- @return boolean success Whether the append succeeded
--- @return string|nil error Error message if failed
function Files.append(notebook_path, entry)
    if not notebook_path then
        return false, "No notebook path"
    end

    -- Ensure sidecar directory exists
    local util = require("util")
    local dir = notebook_path:match("(.*/)")
    if dir then
        util.makePath(dir)
    end

    local file, err = io.open(notebook_path, "a")
    if not file then
        logger.err("KOAssistant Notebook: Failed to open file:", err)
        return false, "Failed to open: " .. (err or "unknown")
    end

    -- Keep appends proportional to the new entry even for large notebooks.
    local ok, write_err = file:write(entry)
    if ok then ok, write_err = file:flush() end
    if ok then ok, write_err = ffiutil.fsyncOpenedFile(file) end
    local closed, close_err = file:close()
    if not ok or not closed then
        return false, write_err or close_err
    end
    return true, nil
end

--- Read notebook content
--- @param document_path string The document file path
--- @return string|nil content The notebook content or nil if not found
function Files.read(Notebook, getFeatures, reader_settings, document_path)
    local path = Notebook.getPath(document_path)
    if not path then return nil end

    local file = io.open(path, "r")
    if not file then
        -- Lazy sidecar migration only applies in sidecar mode
        local features = getFeatures()
        if (features.notebook_save_location or "sidecar") == "sidecar" then
            if migrateSidecarIfNeeded(reader_settings, document_path, path, "koassistant_notebook.md") then
                file = io.open(path, "r")
            end
        end
        if not file then return nil end
    end

    local content = file:read("*all")
    file:close()
    -- Strip YAML frontmatter (vault mode adds it for Obsidian, not needed for display/context)
    return Notebook.stripFrontmatter(content)
end

--- Get file stats for index
--- Includes filename field in vault/central mode for fast index lookups
--- @param document_path string The document file path
--- @return table|nil stats Table with size, modified, and optional filename
function Files.getStats(Notebook, getFeatures, reader_settings, document_path)
    local path = Notebook.getPath(document_path)
    if not path then return nil end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then return nil end

    local stats = {
        size = attr.size,
        modified = attr.modification,
    }

    local index = reader_settings:readSetting("koassistant_notebook_index", {})
    local entry = index[document_path]
    if entry and entry.migration_source == path then
        stats.filename = entry.filename
        stats.migration_source = path
    elseif (getFeatures().notebook_save_location or "sidecar") ~= "sidecar" then
        stats.filename = path:match("([^/]+)$")
    end

    return stats
end

--- Create empty notebook with header (and frontmatter in vault mode)
--- In vault mode: generates filename with collision handling, stores DocSettings ref
--- @param document_path string The document file path
--- @return boolean success Whether creation succeeded
--- @return string|nil error Error message if failed
function Files.create(Notebook, getFeatures, document_path)
    local features = getFeatures()
    local location = features.notebook_save_location or "sidecar"

    -- Get metadata (shared for frontmatter, header, filename)
    local doc_settings = Reference.open(document_path)
    local doc_props = doc_settings:readSetting("doc_props")

    local notebook_path, final_filename
    if location == "sidecar" then
        notebook_path = Notebook.getPath(document_path)
    else
        -- Vault mode: generate filename, adopt existing on collision (relink)
        local base_dir = Notebook.getBaseDir(features)
        if not base_dir then return false, "No notebook directory configured" end
        final_filename = Notebook.generateFilename(document_path, doc_props)
        notebook_path = base_dir .. "/" .. final_filename
        -- If file already exists, adopt it (likely same book moved/re-added)
        if lfs.attributes(notebook_path, "mode") == "file" then
            logger.info("KOAssistant Notebook: Adopting existing notebook:", final_filename)
            return Reference.save(doc_settings, final_filename)
        end
    end

    if not notebook_path then
        return false, "Invalid document path"
    end

    -- Build content
    local content_parts = {}

    -- YAML frontmatter (vault mode only)
    if location ~= "sidecar" then
        table.insert(content_parts, Notebook.generateFrontmatter(document_path, doc_props))
    end

    -- Book name for header
    local book_name = doc_props and (doc_props.display_title or doc_props.title) or nil
    if not book_name or book_name == "" then
        book_name = document_path:match("([^/]+)%.[^%.]+$") or "Unknown"
    end
    table.insert(content_parts, "# Notebook: " .. book_name .. "\n\n---\n\n")

    -- Ensure directory exists
    local util = require("util")
    local dir = notebook_path:match("(.*/)") or ""
    if dir ~= "" then
        util.makePath(dir)
    end

    local ok, err = FileStorage.write(notebook_path, function(write)
        write(table.concat(content_parts))
    end)
    if not ok then
        logger.err("KOAssistant Notebook: Failed to create file:", err)
        return false, "Failed to create: " .. (err or "unknown")
    end

    -- Store DocSettings ref for vault mode (travels with book on move)
    if location ~= "sidecar" and final_filename then
        return Reference.save(doc_settings, final_filename)
    end

    return true, nil
end

return Files
