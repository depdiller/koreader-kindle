local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local FileStorage = require("koassistant_file_storage")
local Reference = require("koassistant.notes.notebook_reference")

local Migration = {}

local function readSource(Notebook, doc_path, entry, from_location, features)
    local old_path = entry.migration_source
    if not old_path or not lfs.attributes(old_path) then
        old_path = Notebook.resolvePathForLocation(doc_path, from_location, features, entry)
    end
    local file = old_path and io.open(old_path, "rb")
    local content
    if file then
        content = file:read("*a")
        file:close()
    end
    return old_path, content
end

-- Keep the source name on an in-place migration. Otherwise reserve a free name.
local function vaultTarget(Notebook, util, doc_path, old_path, base_dir, content)
    util.makePath(base_dir)
    local settings = Reference.open(doc_path)
    local doc_props = settings:readSetting("doc_props")
    local filename = Notebook.generateFilename(doc_path, doc_props)
    local new_path = base_dir .. "/" .. filename

    local stem = filename:match("^(.+)%.md$") or filename
    local counter = 1
    while new_path ~= old_path and lfs.attributes(new_path) do
        counter = counter + 1
        filename = stem .. " (" .. counter .. ").md"
        new_path = base_dir .. "/" .. filename
    end
    if not content:match("^%-%-%-\n") then
        content = Notebook.generateFrontmatter(doc_path, doc_props) .. content
    end
    return new_path, settings, filename, content
end

local function destination(Notebook, util, doc_path, old_path, to_location, features, content)
    if not content then return end
    if to_location == "sidecar" then
        local path = Notebook.resolvePathForLocation(doc_path, "sidecar", features)
        if not path then return end
        local dir = path:match("(.*/)") or ""
        if dir ~= "" then util.makePath(dir) end
        local body = Notebook.stripFrontmatter(content)
        return path, Reference.open(doc_path), nil, body
    end

    local base_dir = Notebook.getBaseDir{
        notebook_save_location = to_location,
        notebook_custom_path = features.notebook_custom_path,
    }
    if base_dir then
        return vaultTarget(Notebook, util, doc_path, old_path, base_dir, content)
    end
end

--- Migrate all notebooks from one location to another
--- Handles frontmatter add/strip, filename generation, DocSettings refs, index updates
--- @param from_location string Old location setting ("sidecar", "central", "custom")
--- @param to_location string New location setting ("sidecar", "central", "custom")
--- @param features table Current features settings (contains paths)
--- @return number moved Count of successfully moved notebooks
--- @return number failed Count of failed moves
function Migration.migrateAll(Notebook, reader_settings, from_location, to_location, features)
    local util = require("util")
    local index = reader_settings:readSetting("koassistant_notebook_index", {})

    local moved, failed = 0, 0
    local new_index = {}
    local copied_sources = {}

    -- Read and copy one notebook at a time so memory is bounded by the largest notebook.
    for doc_path, entry in pairs(index) do
        local old_path, source = readSource(Notebook, doc_path, entry, from_location, features)
        local new_path, settings, filename, content =
            destination(Notebook, util, doc_path, old_path, to_location, features, source)

        local copied = new_path and (new_path == old_path or not lfs.attributes(new_path))
            and FileStorage.write(new_path, function(write) write(content) end)
        if copied and Reference.save(settings, filename) then
            -- Multiple books can share an adopted vault file. Remove it only
            -- when every reference has been copied to another file.
            if new_path == old_path then
                copied_sources[old_path] = false
            elseif copied_sources[old_path] == nil then
                copied_sources[old_path] = true
            end
            moved = moved + 1
            new_index[doc_path] = {
                modified = os.time(),
                size = lfs.attributes(new_path, "size") or 0,
                filename = filename,
            }
        else
            if copied and new_path ~= old_path then FileStorage.remove(new_path) end
            failed = failed + 1
            if old_path then copied_sources[old_path] = false end
            entry.migration_source = old_path
            new_index[doc_path] = entry
        end
    end

    reader_settings:saveSetting("koassistant_notebook_index", new_index)
    reader_settings:flush()

    for path, copied in pairs(copied_sources) do
        if copied then
            local removed, err = FileStorage.remove(path)
            if not removed then logger.warn("KOAssistant Notebook: Could not remove source:", err) end
        end
    end
    return moved, failed
end

--- Scan vault directory and rebuild missing index entries
--- Recovery mechanism for when index gets wiped/corrupted
--- Only works for vault/central mode (single directory to scan)
--- @param base_dir string|nil Override base directory (for scanning old locations during migration)
--- @return number count Number of entries rebuilt
function Migration.scanAndRebuildIndex(Notebook, reader_settings, base_dir)
    if not base_dir then
        base_dir = Notebook.getBaseDir()
    end
    if not base_dir then return 0 end

    local dir_attr = lfs.attributes(base_dir)
    if not dir_attr or dir_attr.mode ~= "directory" then return 0 end

    local index = reader_settings:readSetting("koassistant_notebook_index", {})
    local count = 0

    for filename in lfs.dir(base_dir) do
        if filename:match("%.md$") then
            local filepath = base_dir .. "/" .. filename
            local attr = lfs.attributes(filepath)
            if attr and attr.mode == "file" then
                -- Read first 1KB to extract frontmatter book_path
                local file = io.open(filepath, "r")
                if file then
                    local header = file:read(1024)
                    file:close()
                    local book_path = header and header:match('book_path:%s*"([^"]*)"')
                    if book_path and not index[book_path] then
                        index[book_path] = {
                            modified = attr.modification,
                            size = attr.size,
                            filename = filename,
                        }
                        count = count + 1
                    end
                end
            end
        end
    end

    if count > 0 then
        reader_settings:saveSetting("koassistant_notebook_index", index)
        reader_settings:flush()
        logger.info("KOAssistant Notebook: Rebuilt", count, "index entries from vault scan")
    end

    return count
end

return Migration
