--[[--
Notebook Manager for KOAssistant

Browser UI for viewing all notebooks across documents.
- Shows list of documents with notebooks (sorted by last modified)
- Tap for options menu (View, Edit, Delete)
- Auto-cleanup stale index entries

@module koassistant_notebook_manager
]]

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local Constants = require("koassistant_constants")
local _ = require("koassistant_gettext")
local Browser = require("koassistant.notes.browser_menu")
local Index = require("koassistant.notes.document_index")
local Options = require("koassistant.notes.notebook_options")

local NotebookManager = {
    showNotebookOptions = Options.showNotebookOptions,
}

--- Show the notebook browser (list of all documents with notebooks)
--- @param opts table|nil Optional config: { enable_emoji = bool }
function NotebookManager:showNotebookBrowser(opts)
    local Notebook = require("koassistant_notebook")
    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})

    -- If index is empty, try rebuilding from vault directory scan
    if not next(index) then
        local rebuilt = Notebook.scanAndRebuildIndex()
        if rebuilt > 0 then
            index = G_reader_settings:readSetting("koassistant_notebook_index", {})
        end
    end

    local docs = Index.scan(G_reader_settings, "koassistant_notebook_index", index, "Notebook",
        function(path) return Notebook.exists(path) end, "size")

    -- Handle empty state
    if #docs == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No notebooks yet.\n\nUse the Notebook button in chat viewer to save conversations to a per-book notebook."),
            timeout = 5,
        })
        return
    end

    -- Build menu items
    local menu_items = {}
    local self_ref = self

    local enable_emoji = opts and opts.enable_emoji
    for _idx, doc in ipairs(docs) do
        local captured_doc = doc
        local date_str = doc.modified > 0 and os.date("%Y-%m-%d", doc.modified) or _("Unknown")

        local display_text = doc.title
        if doc.author and doc.author ~= "" then
            display_text = display_text .. " \u{00B7} " .. doc.author
        end
        display_text = Constants.getEmojiText("\u{1F4D3}", display_text, enable_emoji)

        table.insert(menu_items, {
            text = display_text,
            mandatory = date_str,
            mandatory_dim = true,
            help_text = doc.path,
            callback = function()
                self_ref:showNotebookOptions(captured_doc.path, captured_doc.title)
            end,
        })
    end

    Browser.show(self, _("Notebooks"), menu_items, opts)
end

--- Show hamburger menu with cross-browser navigation
--- @param opts table|nil Config passed through for refresh
function NotebookManager:showBrowserMenuOptions(opts)
    Browser.navigate(self, "_current_options_dialog", _("Artifacts"), function(plugin)
        plugin:showArtifactBrowser()
    end)
end

function NotebookManager:getAskGPTInstance()
    return Browser.instance("Notebook")
end

return NotebookManager
