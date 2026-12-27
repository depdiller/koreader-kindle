--[[--
Pinned Artifacts module for KOAssistant

Manages user-pinned chat response snapshots. Pinned artifacts are read-only
snapshots stored alongside a book (sidecar) or in settings dir (general/multi-book).
They appear in the artifact browser with a pin indicator, distinct from
AI-generated cached artifacts.

Storage locations:
- Book context: sidecar_dir/koassistant_pinned.lua
- General context: settings_dir/koassistant_pinned_general.lua
- Multi-book context: settings_dir/koassistant_pinned_multi_book.lua

@module koassistant_pinned_manager
]]

local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local Store = require("koassistant.notes.pin_store")

local PinnedManager = {}

-- Pinned format version
local PINNED_VERSION = 1

-- File paths for non-book contexts
PinnedManager.GENERAL_PINNED_FILE = DataStorage:getSettingsDir() .. "/koassistant_pinned_general.lua"
PinnedManager.MULTI_BOOK_PINNED_FILE = DataStorage:getSettingsDir() .. "/koassistant_pinned_multi_book.lua"

-- Special path constants (match chat history convention)
PinnedManager.GENERAL_KEY = "__GENERAL_CHATS__"
PinnedManager.MULTI_BOOK_KEY = "__MULTI_BOOK_CHATS__"

--- Get storage file path for a given context.
--- @param document_path string Document path or special key
--- @return string|nil path The file path, or nil if invalid
function PinnedManager.getPath(document_path)
    if not document_path then return nil end
    if document_path == PinnedManager.GENERAL_KEY then
        return PinnedManager.GENERAL_PINNED_FILE
    elseif document_path == PinnedManager.MULTI_BOOK_KEY then
        return PinnedManager.MULTI_BOOK_PINNED_FILE
    else
        local sidecar_dir = DocSettings:getSidecarDir(document_path)
        return sidecar_dir .. "/koassistant_pinned.lua"
    end
end

--- Add a pinned artifact.
--- @param document_path string Document path or special key
--- @param entry table Pinned entry (must include id, result, action_text, etc.)
--- @return boolean success
function PinnedManager.addPin(document_path, entry)
    if not document_path or not entry or not entry.result then
        return false
    end
    entry.version = PINNED_VERSION
    entry.timestamp = entry.timestamp or os.time()

    local pinned = Store.load(PinnedManager, G_reader_settings, document_path)
    table.insert(pinned, entry)

    local ok = Store.save(PinnedManager, document_path, pinned)
    if ok then
        Store.publish(G_reader_settings, document_path, pinned)
    end
    return ok
end

--- Remove a pinned artifact by ID.
--- @param document_path string Document path or special key
--- @param pin_id string The pin ID to remove
--- @return boolean success
function PinnedManager.removePin(document_path, pin_id)
    if not document_path or not pin_id then return false end

    local pinned = Store.load(PinnedManager, G_reader_settings, document_path)
    local found = false
    for i = #pinned, 1, -1 do
        if pinned[i].id == pin_id then
            table.remove(pinned, i)
            found = true
            break
        end
    end

    if not found then return false end

    local ok
    if #pinned == 0 then
        ok = Store.remove(PinnedManager, document_path)
    else
        ok = Store.save(PinnedManager, document_path, pinned)
    end

    if ok then
        Store.publish(G_reader_settings, document_path, #pinned > 0 and pinned or nil)
    end
    return ok or false
end

--- Update fields on an existing pinned artifact.
--- @param document_path string Document path or special key
--- @param pin_id string The pin ID to update
--- @param updates table Key-value pairs to merge into the entry
--- @return boolean success
function PinnedManager.updatePin(document_path, pin_id, updates)
    if not document_path or not pin_id or not updates then return false end

    local pinned = Store.load(PinnedManager, G_reader_settings, document_path)
    for _idx, entry in ipairs(pinned) do
        if entry.id == pin_id then
            for k, v in pairs(updates) do
                entry[k] = v
            end
            return Store.save(PinnedManager, document_path, pinned) or false
        end
    end
    return false
end

--- Get all pinned artifacts for a document.
--- @param document_path string Document path or special key
--- @return table Array of pinned entries (newest first)
function PinnedManager.getPinnedForDocument(document_path)
    local pinned = Store.load(PinnedManager, G_reader_settings, document_path)
    -- Sort newest first
    table.sort(pinned, function(a, b)
        return (a.timestamp or 0) > (b.timestamp or 0)
    end)
    return pinned
end

--- Get general pinned artifacts.
--- @return table Array of pinned entries
function PinnedManager.getGeneralPinned()
    return PinnedManager.getPinnedForDocument(PinnedManager.GENERAL_KEY)
end

--- Get multi-book pinned artifacts.
--- @return table Array of pinned entries
function PinnedManager.getMultiBookPinned()
    return PinnedManager.getPinnedForDocument(PinnedManager.MULTI_BOOK_KEY)
end

--- Get pinned count for a document (from index, no file I/O).
--- @param document_path string Document path or special key
--- @return number count
function PinnedManager.getPinnedCount(document_path)
    local index = G_reader_settings:readSetting("koassistant_pinned_index", {})
    local entry = index[document_path]
    return entry and entry.count or 0
end

--- Check if any pinned artifacts exist for a document.
--- @param document_path string Document path or special key
--- @return boolean
function PinnedManager.hasPinned(document_path)
    return PinnedManager.getPinnedCount(document_path) > 0
end

--- Get full pinned index (all documents with pinned artifacts).
--- @return table { [document_path] = { count, modified } }
function PinnedManager.getPinnedIndex()
    return G_reader_settings:readSetting("koassistant_pinned_index", {})
end

--- Generate a unique pin ID.
--- @return string id Format: "pin_<timestamp>_<random>"
function PinnedManager.generateId()
    return "pin_" .. os.time() .. "_" .. tostring(math.random(100000, 999999))
end

return PinnedManager
