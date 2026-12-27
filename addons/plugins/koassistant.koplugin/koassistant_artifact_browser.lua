--[[--
Artifact Browser for KOAssistant

Browser UI for viewing all documents with cached artifacts (X-Ray, Summary, Analysis, Recap, X-Ray Simple, About, Notes Analysis).
- One entry per document, sorted by most recent artifact date
- Tap to show artifact selector popup (same as "View Artifacts" elsewhere)
- Hold for delete options
- Auto-cleanup stale index entries

@module koassistant_artifact_browser
]]

local InfoMessage = require("ui/widget/infomessage")
local PinnedManager = require("koassistant_pinned_manager")
local UIManager = require("ui/uimanager")
local Constants = require("koassistant_constants")
local _ = require("koassistant_gettext")
local Browser = require("koassistant.notes.browser_menu")
local Index = require("koassistant.notes.artifact_index")
local Groups = require("koassistant.notes.artifact_groups")
local Selector = require("koassistant.notes.artifact_selector")
local PinList = require("koassistant.notes.pin_list")
local PinViewer = require("koassistant.notes.pin_viewer")
local PinOptions = require("koassistant.notes.pin_options")

local ArtifactBrowser = {
    showDocumentOptions = Selector.showDocumentOptions,
    showPinnedList = PinList.showPinnedList,
    showPinnedViewer = PinViewer.showPinnedViewer,
    showPinnedOptions = PinOptions.showPinnedOptions,
    _showPinnedGroupPopup = PinViewer._showPinnedGroupPopup,
    _showSectionGroupPopup = Groups._showSectionGroupPopup,
    _showSectionXrayGroupPopup = Groups._showSectionXrayGroupPopup,
    _showWikiGroupPopup = Groups._showWikiGroupPopup,
}

require("koassistant_ui.artifact_picker")(ArtifactBrowser)

local function pinnedSection(self, items, opts, stats, key, label, entries)
    if not stats or stats.count <= 0 then return end
    local date_str = stats.modified > 0 and os.date("%Y-%m-%d", stats.modified) or ""
    table.insert(items, {
        text = Constants.getEmojiText("\u{1F4CC}", label(), opts and opts.enable_emoji),
        mandatory = tostring(stats.count) .. " \u{00B7} " .. date_str,
        mandatory_dim = true,
        callback = function()
            local pins = entries()
            self:showPinnedList(pins, label(), key, opts)
        end,
    })
end

--- Show the artifact browser (list of documents with artifacts)
--- @param opts table|nil Optional config: { enable_emoji = bool }
function ArtifactBrowser:showArtifactBrowser(opts)
    local docs, pins = Index.read(self, G_reader_settings)
    local menu_items = {}
    local general = PinnedManager.GENERAL_KEY
    local multi = PinnedManager.MULTI_BOOK_KEY
    pinnedSection(self, menu_items, opts, pins[general], general,
        function() return _("General (Pinned)") end,
        function() return PinnedManager.getGeneralPinned() end)
    pinnedSection(self, menu_items, opts, pins[multi], multi,
        function() return _("Multi-Book (Pinned)") end,
        function() return PinnedManager.getMultiBookPinned() end)

    if #docs == 0 and #menu_items == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No artifacts yet.\n\nRun X-Ray, Recap, Document Summary, or Document Analysis to create reusable artifacts.\n\nYou can also pin chat responses as artifacts from the chat viewer."),
            timeout = 5,
        })
        return
    end

    local self_ref = self
    local enable_emoji = opts and opts.enable_emoji
    for _idx, doc in ipairs(docs) do
        local captured_doc = doc
        local date_str = doc.modified > 0 and os.date("%Y-%m-%d", doc.modified) or _("Unknown")
        local total_count = (doc.count or 0) + (doc.pinned_count or 0)
        local count_str = tostring(total_count)
        local right_text = count_str .. " \u{00B7} " .. date_str

        local display_text = doc.title
        if doc.author and doc.author ~= "" then
            display_text = display_text .. " \u{00B7} " .. doc.author
        end
        display_text = Constants.getEmojiText("\u{1F4D6}", display_text, enable_emoji)

        table.insert(menu_items, {
            text = display_text,
            mandatory = right_text,
            mandatory_dim = true,
            help_text = doc.path,
            callback = function()
                self_ref:showArtifactSelector(captured_doc.path, captured_doc.title, opts)
            end,
            hold_callback = function()
                self_ref:showDocumentOptions(captured_doc, opts)
            end,
        })
    end

    Browser.show(self, _("Artifacts"), menu_items, opts)
end

--- Show hamburger menu with cross-browser navigation
--- @param opts table|nil Config passed through for refresh
function ArtifactBrowser:showBrowserMenuOptions(opts)
    Browser.navigate(self, "_cache_selector", _("Notebooks"), function(plugin)
        plugin:showNotebookBrowser()
    end)
end

function ArtifactBrowser:showArtifactSelector(doc_path, doc_title, opts)
    Selector.showArtifactSelector(self, G_reader_settings, doc_path, doc_title, opts)
end

function ArtifactBrowser:migrateExistingArtifacts()
    Index.migrate(G_reader_settings)
end

function ArtifactBrowser:getAskGPTInstance()
    return Browser.instance("Artifacts")
end

return ArtifactBrowser
