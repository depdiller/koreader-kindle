local ActionMenu = require("koassistant_ui.action_menu")
local ConfirmBox = require("ui/widget/confirmbox")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("koassistant_gettext")

local Options = {}

--- Show options menu for a notebook
--- @param doc_path string The document file path
--- @param doc_title string The document title for display
function Options:showNotebookOptions(doc_path, doc_title)
    local Notebook = require("koassistant_notebook")
    local notebook_path = Notebook.getPath(doc_path)
    local self_ref = self

    local dialog
    -- Close previous options dialog if still open
    if self._current_options_dialog then
        UIManager:close(self._current_options_dialog)
        self._current_options_dialog = nil
    end
    dialog = ActionMenu.titledDialog{
        title = doc_title,
        buttons = {
            {
                {
                    text = _("View"),
                    callback = function()
                        UIManager:close(dialog)
                        local AskGPT = self_ref:getAskGPTInstance()
                        if AskGPT then
                            AskGPT:openNotebookForFile(doc_path)  -- view mode
                        end
                    end,
                },
                {
                    text = _("Edit"),
                    callback = function()
                        UIManager:close(dialog)
                        local AskGPT = self_ref:getAskGPTInstance()
                        if AskGPT then
                            AskGPT:openNotebookForFile(doc_path, true)  -- edit mode
                        end
                    end,
                },
            },
            {
                {
                    text = _("Open Book"),
                    callback = function()
                        UIManager:close(dialog)
                        if self_ref.current_menu then
                            UIManager:close(self_ref.current_menu)
                            self_ref.current_menu = nil
                        end
                        local ReaderUI = require("apps/reader/readerui")
                        ReaderUI:showReader(doc_path)
                    end,
                },
                {
                    text = _("Delete Notebook"),
                    callback = function()
                        UIManager:close(dialog)
                        UIManager:show(ConfirmBox:new{
                            text = _("Delete this notebook?\n\nThis cannot be undone."),
                            ok_text = _("Delete"),
                            ok_callback = function()
                                -- Delete file
                                local ok, err = os.remove(notebook_path)
                                if ok == nil and err then
                                    logger.warn("KOAssistant Notebook: Failed to delete:", err)
                                end
                                -- Update index
                                local AskGPT = self_ref:getAskGPTInstance()
                                if AskGPT then
                                    AskGPT:updateNotebookIndex(doc_path, "remove")
                                end
                                -- Refresh view (re-show browser)
                                self_ref:showNotebookBrowser()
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
    self._current_options_dialog = dialog
    UIManager:show(dialog)
end

return Options
