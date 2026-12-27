local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local FileStorage = require("koassistant_file_storage")
local migrateSidecar = require("koassistant.notes.sidecar")

local Store = {}

--- Check alternate storage mode locations for a sidecar file (lazy migration on mode switch)
--- Only applies to book-context paths (not general/multi-book which use settings dir)
--- @param document_path string The document file path
--- @param current_path string The expected path in current storage mode
--- @param filename string The sidecar filename
--- @return boolean migrated Whether a file was migrated to current_path
local function migrateSidecarIfNeeded(manager, reader_settings, document_path, current_path, filename)
    -- Skip for non-book contexts (stored in settings dir, not sidecar)
    if document_path == manager.GENERAL_KEY
        or document_path == manager.MULTI_BOOK_KEY then
        return false
    end
    return migrateSidecar(reader_settings, document_path, current_path, filename)
end

--- Load pinned artifacts from file.
--- @param document_path string Document path or special key
--- @return table Array of pinned entries
function Store.load(manager, reader_settings, document_path)
    local path = manager.getPath(document_path)
    if not path then return {} end

    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        -- Try alternate storage mode locations (lazy migration on mode switch)
        if not migrateSidecarIfNeeded(manager, reader_settings, document_path, path, "koassistant_pinned.lua") then
            return {}
        end
    end

    local ok, data = pcall(dofile, path)
    if ok and type(data) == "table" then
        return data
    else
        logger.warn("KOAssistant PinnedManager: Failed to load:", path)
        return {}
    end
end

--- Save pinned artifacts to file with safe serialization.
--- @param document_path string Document path or special key
--- @param pinned table Array of pinned entries
--- @return boolean success
function Store.save(manager, document_path, pinned)
    local path = manager.getPath(document_path)
    if not path then return false end

    -- Ensure directory exists
    local util = require("util")
    local dir = path:match("(.*/)")
    if dir then
        util.makePath(dir)
    end

    local ok, err = FileStorage.writeTable(path, pinned)
    if not ok then
        logger.err("KOAssistant PinnedManager: Failed to save:", err)
        return false
    end

    logger.info("KOAssistant PinnedManager: Saved pinned for", document_path)
    return true
end

function Store.remove(manager, document_path)
    local path = manager.getPath(document_path)
    if not path then return false end
    local ok, err = FileStorage.remove(path)
    if not ok then logger.err("KOAssistant PinnedManager: Failed to remove:", err) end
    return ok
end

--- Update the pinned index in G_reader_settings.
--- Tracks count and last modified timestamp per document.
--- @param document_path string Document path or special key
--- @param pinned table|nil Array of pinned entries (nil = removed)
local function updatePinnedIndex(reader_settings, document_path, pinned)
    local index = reader_settings:readSetting("koassistant_pinned_index", {})

    local changed = false
    if pinned and #pinned > 0 then
        -- Find latest timestamp
        local latest = 0
        for _idx, entry in ipairs(pinned) do
            if (entry.timestamp or 0) > latest then
                latest = entry.timestamp or 0
            end
        end
        local prev = index[document_path]
        if not prev or prev.count ~= #pinned or prev.modified ~= latest then
            index[document_path] = { count = #pinned, modified = latest }
            changed = true
        end
    elseif index[document_path] then
        index[document_path] = nil
        changed = true
    end

    if changed then
        reader_settings:saveSetting("koassistant_pinned_index", index)
        reader_settings:flush()
    end
end

--- Invalidate file browser dialog row cache so pin changes are reflected.
--- The file browser caches button rows per-file; pin add/remove must clear it.
local function invalidateFileDialogCache()
    local ok1, FileManager = pcall(require, "apps/filemanager/filemanager")
    if ok1 and FileManager.instance and FileManager.instance.koassistant then
        FileManager.instance.koassistant._file_dialog_row_cache = { file = nil, rows = nil }
    end
    local ok2, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok2 and ReaderUI.instance and ReaderUI.instance.koassistant then
        ReaderUI.instance.koassistant._file_dialog_row_cache = { file = nil, rows = nil }
    end
end

function Store.publish(reader_settings, document_path, pinned)
    updatePinnedIndex(reader_settings, document_path, pinned)
    invalidateFileDialogCache()
end

return Store
