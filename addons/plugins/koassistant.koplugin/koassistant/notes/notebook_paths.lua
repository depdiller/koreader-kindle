local _ = require("koassistant_gettext")
local DocSettings = require("docsettings")
local lfs = require("libs/libkoreader-lfs")
local Reference = require("koassistant.notes.notebook_reference")
local migrateSidecarIfNeeded = require("koassistant.notes.sidecar")

local Paths = {}

--- Get notebook file path for a document
--- Location-aware: resolves to sidecar, central, or custom folder based on settings
--- Returns nil for general/multi-book chats (no per-book context)
--- @param document_path string|nil The document file path
--- @return string|nil notebook_path The full path to the notebook file
function Paths.getPath(Notebook, getFeatures, reader_settings, document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__MULTI_BOOK_CHATS__" then
        return nil
    end

    local features = getFeatures()
    local location = features.notebook_save_location or "sidecar"

    local index = reader_settings:readSetting("koassistant_notebook_index", {})
    local entry = index[document_path]
    if entry and entry.migration_source and lfs.attributes(entry.migration_source, "mode") == "file" then
        return entry.migration_source
    end

    if location == "sidecar" then
        return DocSettings:getSidecarDir(document_path) .. "/koassistant_notebook.md"
    end

    local base_dir = Notebook.getBaseDir(features)
    if not base_dir then return nil end
    if entry and entry.filename then
        return base_dir .. "/" .. entry.filename
    end

    -- Fallback: check DocSettings ref
    local doc_settings = Reference.open(document_path)
    local ref = doc_settings:readSetting("koassistant_notebook_ref")
    if ref and ref.filename then
        return base_dir .. "/" .. ref.filename
    end

    -- New notebook: generate filename (collision check happens in create())
    return base_dir .. "/" .. Notebook.generateFilename(document_path)
end

--- Get a user-facing error message explaining why getPath() returned nil
--- Centralizes error messaging so callers don't need to duplicate checks
--- @param document_path string|nil The document file path
--- @return string error_message Localized error message for display
function Paths.getPathError(getFeatures, document_path)
    if not document_path
        or document_path == "__GENERAL_CHATS__"
        or document_path == "__MULTI_BOOK_CHATS__" then
        return _("Notebooks are only available for single-book chats")
    end
    local features = getFeatures()
    if (features.notebook_save_location or "sidecar") == "custom" and not features.notebook_custom_path then
        return _("Custom notebook folder not set.\n\nPlease set a folder in Settings → Notebook Settings → Save Location.")
    end
    return _("No notebook available for this document")
end

--- Check if notebook exists for a document
--- @param document_path string The document file path
--- @return boolean exists Whether the notebook file exists
function Paths.exists(Notebook, getFeatures, reader_settings, document_path)
    local path = Notebook.getPath(document_path)
    if not path then return false end
    local attr = lfs.attributes(path)
    if attr and attr.mode == "file" then return true end
    -- Lazy sidecar migration only applies in sidecar mode
    local features = getFeatures()
    if (features.notebook_save_location or "sidecar") == "sidecar" then
        return migrateSidecarIfNeeded(reader_settings, document_path, path, "koassistant_notebook.md")
    end
    return false
end

--- Resolve the notebook path for a document using a specific location setting
--- Used by migration to find files at old/new locations without changing the global setting
--- @param document_path string The document file path
--- @param location string "sidecar", "central", or "custom"
--- @param features table Features settings (for custom path)
--- @param index_entry table|nil Index entry with optional filename
--- @return string|nil path The resolved notebook file path
function Paths.resolvePathForLocation(Notebook, document_path, location, features, index_entry)
    if location == "sidecar" then
        local sidecar_dir = DocSettings:getSidecarDir(document_path)
        return sidecar_dir .. "/koassistant_notebook.md"
    end

    -- Vault/central mode
    local base_dir
    if location == "central" then
        local DataStorage = require("datastorage")
        base_dir = DataStorage:getDataDir() .. "/koassistant_notebooks"
    else
        base_dir = features.notebook_custom_path
    end
    if not base_dir then return nil end

    -- Check index for filename
    if index_entry and index_entry.filename then
        return base_dir .. "/" .. index_entry.filename
    end

    -- Check DocSettings ref
    local doc_settings = Reference.open(document_path)
    local ref = doc_settings:readSetting("koassistant_notebook_ref")
    if ref and ref.filename then
        return base_dir .. "/" .. ref.filename
    end

    -- Generate filename
    return base_dir .. "/" .. Notebook.generateFilename(document_path)
end

return Paths
