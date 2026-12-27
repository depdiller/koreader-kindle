--[[--
Notebook module for KOAssistant - Per-book markdown notebooks

Handles:
- Notebook file path resolution (sidecar or vault/central folder)
- Page/chapter info extraction
- Entry formatting (Q+A with highlighted text)
- Appending entries to notebook files
- File stats for indexing
- YAML frontmatter for vault mode (Obsidian integration)

@module koassistant_notebook
]]
local Entry = require("koassistant.notes.notebook_entry")
local Metadata = require("koassistant.notes.notebook_metadata")
local Paths = require("koassistant.notes.notebook_paths")
local Reference = require("koassistant.notes.notebook_reference")
local Files = require("koassistant.notes.notebook_files")
local Migration = require("koassistant.notes.notebook_migration")

local Notebook = {
    stripFrontmatter = Metadata.stripFrontmatter,
    formatEntry = Entry.format,
    append = Files.append,
}

-- Plugin settings reference (set via Notebook.init)
local _settings = nil

-- Read features from plugin settings (with G_reader_settings fallback for safety)
local function getFeatures()
    if _settings then
        return _settings:readSetting("features") or {}
    end
    return G_reader_settings:readSetting("features") or {}
end

--- Initialize with plugin settings reference
--- Must be called from main.lua during plugin init
--- @param settings table LuaSettings instance (self.settings)
function Notebook.init(settings)
    _settings = settings
end

--- Get the base directory for vault/central notebook storage
--- @param features table|nil Plugin features settings (reads from G_reader_settings if nil)
--- @return string|nil base_dir The base directory path, or nil for sidecar mode
function Notebook.getBaseDir(features)
    if not features then
        features = getFeatures()
    end
    local location = features.notebook_save_location or "sidecar"
    if location == "sidecar" then return nil end
    if location == "central" then
        local DataStorage = require("datastorage")
        return DataStorage:getDataDir() .. "/koassistant_notebooks"
    end
    -- custom
    return features.notebook_custom_path
end

local function properties(document_path, doc_props)
    if doc_props then return doc_props end
    return Reference.open(document_path):readSetting("doc_props")
end

function Notebook.generateFilename(document_path, doc_props)
    return Metadata.filename(document_path, properties(document_path, doc_props))
end

function Notebook.generateFrontmatter(document_path, doc_props)
    local props = properties(document_path, doc_props)
    return Metadata.frontmatter(document_path, props, os.date("%Y-%m-%d"))
end

-- Pass the live API into operations that may resolve a different file
-- after creation or a change of storage location.
function Notebook.getPath(document_path)
    return Paths.getPath(Notebook, getFeatures, G_reader_settings, document_path)
end

function Notebook.getPathError(document_path)
    return Paths.getPathError(getFeatures, document_path)
end

function Notebook.exists(document_path)
    return Paths.exists(Notebook, getFeatures, G_reader_settings, document_path)
end

function Notebook.create(document_path)
    return Files.create(Notebook, getFeatures, document_path)
end

function Notebook.read(document_path)
    return Files.read(Notebook, getFeatures, G_reader_settings, document_path)
end

function Notebook.getStats(document_path)
    return Files.getStats(Notebook, getFeatures, G_reader_settings, document_path)
end

function Notebook.resolvePathForLocation(document_path, location, features, index_entry)
    return Paths.resolvePathForLocation(Notebook, document_path, location, features, index_entry)
end

function Notebook.migrateAll(from_location, to_location, features)
    return Migration.migrateAll(Notebook, G_reader_settings, from_location, to_location, features)
end

function Notebook.scanAndRebuildIndex(base_dir)
    return Migration.scanAndRebuildIndex(Notebook, G_reader_settings, base_dir)
end

--- Get current page info from ReaderUI
--- Extracts page number, progress percentage, and chapter title
--- @param ui table|nil ReaderUI instance (optional, will use ReaderUI.instance if not provided)
--- @param document_path string Source document file path
--- @return table page_info Table with page, progress, chapter, timestamp fields
function Notebook.getPageInfo(ui, document_path)
    local info = {
        page = nil,
        total_pages = nil,
        progress = nil,
        chapter = nil,
        timestamp = os.date("%Y-%m-%d %H:%M:%S"),
    }

    -- Use passed ui or try to get from ReaderUI.instance
    local reader_ui = ui
    if not reader_ui then
        local ReaderUI = require("apps/reader/readerui")
        reader_ui = ReaderUI.instance
    end

    if reader_ui and reader_ui.document and reader_ui.document.file == document_path then
        -- Get total pages
        info.total_pages = reader_ui.document.info and reader_ui.document.info.number_of_pages

        -- Get page number (same pattern as context_extractor)
        if reader_ui.document.info.has_pages then
            -- PDF/page-based document
            info.page = reader_ui.view and reader_ui.view.state and reader_ui.view.state.page
        else
            -- EPUB/flowing document
            local xp = reader_ui.document:getXPointer()
            if xp then
                info.page = reader_ui.document:getPageFromXPointer(xp)
            end
        end

        -- Get progress percentage
        if info.page and info.total_pages and info.total_pages > 0 then
            info.progress = math.floor((info.page / info.total_pages) * 100)
        end

        -- Get chapter title from TOC
        if reader_ui.toc and info.page then
            info.chapter = reader_ui.toc:getTocTitleByPage(info.page)
        end
    end

    return info
end

--- Save chat to notebook (convenience function)
--- Extracts Q+A from history and formats as notebook entry
--- Only includes follow-up if user typed additional input (not the full structured message)
--- @param document_path string The document file path
--- @param history table MessageHistory object
--- @param highlighted_text string|nil Selected text (if any)
--- @param ui table|nil ReaderUI instance
--- @param content_format string|nil "response" | "qa" | "full_qa" (default: "qa")
--- @param model_name string|nil Model name to include in entry (e.g. "claude-sonnet-4-20250514")
--- @return boolean success Whether save succeeded
--- @return string|nil error Error message if failed
function Notebook.saveChat(document_path, history, highlighted_text, ui, content_format, model_name)
    local notebook_path = Notebook.getPath(document_path)
    if not notebook_path then
        return false, "Notebook folder not configured"
    end

    -- Auto-create notebook if it doesn't exist (ensures proper header/frontmatter)
    if not Notebook.exists(document_path) then
        local ok, err = Notebook.create(document_path)
        if not ok then return false, err end
        -- Re-resolve path (vault mode may have generated collision-safe name)
        notebook_path = Notebook.getPath(document_path)
        if not notebook_path then return false, "Failed to resolve notebook path" end
    end

    local page_info = Notebook.getPageInfo(ui, document_path)
    content_format = content_format or "qa"
    local messages = history:getMessages() or {}
    local data = Entry.fromMessages(messages, highlighted_text, history.prompt_action, model_name)
    local entry = Notebook.formatEntry(data, page_info, content_format)
    return Notebook.append(notebook_path, entry)
end

return Notebook
