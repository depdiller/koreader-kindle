local ActionCache = require("koassistant_action_cache")
local ActionMenu = require("koassistant_ui.action_menu")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local Index = require("koassistant.notes.artifact_index")

local Selector = {}

local function openArtifact(browser, artifact, doc_path, doc_title, plugin)
    local selector = browser._cache_selector
    local function close() UIManager:close(selector) end

    if artifact.is_section_xray_group then
        browser:_showSectionXrayGroupPopup(artifact.data, doc_path, doc_title, plugin,
            artifact._excluded_section_key, close)
    elseif artifact.is_section_group then
        browser:_showSectionGroupPopup(artifact.data, doc_path, doc_title, plugin,
            artifact.section_type, artifact._excluded_section_key, close)
    elseif artifact.is_wiki_group then
        browser:_showWikiGroupPopup(artifact.data, doc_path, plugin, doc_title, close)
    elseif artifact.is_pinned_group then
        browser:_showPinnedGroupPopup(artifact.data, doc_path, doc_title, close)
    elseif artifact.is_per_action then
        close()
        plugin:viewCachedAction({ text = artifact.name }, artifact.key, artifact.data,
            { file = doc_path, book_title = doc_title })
    else
        close()
        plugin:showCacheViewer({
            name = artifact.name, key = artifact.key, data = artifact.data,
            book_title = doc_title, file = doc_path })
    end
end

--- Show artifact selector popup for a document (same pattern as "View Artifacts" elsewhere)
--- @param doc_path string The document file path
--- @param doc_title string The document title
--- @param opts table|nil Config passed through for refresh
function Selector:showArtifactSelector(settings, doc_path, doc_title, opts)
    -- Load all artifacts including pinned; pass doc for section promotion if this is the open book
    local ReaderUI = require("apps/reader/readerui")
    local open_doc = ReaderUI.instance and ReaderUI.instance.document
        and ReaderUI.instance.document.file == doc_path and ReaderUI.instance.document or nil
    local all_artifacts = ActionCache.getAvailableArtifactsWithPinned(doc_path, nil, open_doc)

    if #all_artifacts == 0 then
        Index.forget(settings, doc_path)
        UIManager:show(InfoMessage:new{
            text = _("No artifacts found for this document."),
        })
        self:showArtifactBrowser(opts)
        return
    end

    local AskGPT = self:getAskGPTInstance()
    if not AskGPT then
        UIManager:show(InfoMessage:new{ text = _("Could not open viewer.") })
        return
    end

    -- Build buttons for all artifacts (cached + pinned)
    local self_ref = self
    local buttons = {}
    for _idx, artifact in ipairs(all_artifacts) do
        local captured = artifact
        table.insert(buttons, {{
            text = captured.name,
            callback = function()
                openArtifact(self_ref, captured, doc_path, doc_title, AskGPT)
            end,
        }})
    end

    table.insert(buttons, {{
        text = _("Open Book"),
        callback = function()
            UIManager:close(self_ref._cache_selector)
            if self_ref.current_menu then
                UIManager:close(self_ref.current_menu)
                self_ref.current_menu = nil
            end
            require("apps/reader/readerui"):showReader(doc_path)
        end,
    }})
    table.insert(buttons, {{
        text = _("Cancel"),
        callback = function()
            UIManager:close(self._cache_selector)
        end,
    }})

    self:_showPicker("_cache_selector", doc_title, buttons)
end

local function clearDocument(self_ref, doc, opts)
    if not ActionCache.clearAll(doc.path) then
        UIManager:show(Notification:new{
            text = _("Failed to clear action cache."),
            timeout = 3,
        })
        return
    end
    -- Invalidate file browser row cache
    local AskGPT = self_ref:getAskGPTInstance()
    if AskGPT then
        AskGPT._file_dialog_row_cache = { file = nil, rows = nil }
    end
    UIManager:show(Notification:new{
        text = _("All artifacts deleted"),
        timeout = 2,
    })
    -- Refresh browser
    self_ref:showArtifactBrowser(opts)
end

--- Show options for a document's artifacts (hold menu)
--- @param doc table The document entry: { path, title, count }
--- @param opts table|nil Config passed through for refresh
function Selector:showDocumentOptions(doc, opts)
    local self_ref = self

    local dialog
    dialog = ActionMenu.titledDialog{
        title = doc.title,
        buttons = {
            {
                {
                    text = _("View"),
                    callback = function()
                        UIManager:close(dialog)
                        self_ref:showArtifactSelector(doc.path, doc.title, opts)
                    end,
                },
            },
            {
                {
                    text = _("Delete All"),
                    callback = function()
                        UIManager:close(dialog)
                        UIManager:show(ConfirmBox:new{
                            text = _("Delete all artifacts for this document?\n\nThis cannot be undone."),
                            ok_text = _("Delete"),
                            ok_callback = function()
                                clearDocument(self_ref, doc, opts)
                            end,
                        })
                    end,
                },
            },
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

return Selector
