local ActionMenu = require("koassistant_ui.action_menu")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local safeClose = require("koassistant.storage.browser.close")

local DocumentActions = {}

--- Hold options for level 1 document items
function DocumentActions:showDocumentHoldOptions(ui, doc, chat_history_manager, config, nav_context)
    local self_ref = self
    local dialog
    local buttons = {}

    -- "Open Book" only for real book documents
    if doc.path ~= "__GENERAL_CHATS__" and doc.path ~= "__MULTI_BOOK_CHATS__" then
        table.insert(buttons, {
            {
                text = _("Open Book"),
                callback = function()
                    safeClose(dialog)
                    safeClose(self_ref.current_menu)
                    self_ref.current_menu = nil
                    local ReaderUI = require("apps/reader/readerui")
                    ReaderUI:showReader(doc.path)
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Delete All Chats"),
            callback = function()
                safeClose(dialog)
                self_ref:confirmBulkDelete(ui, chat_history_manager, config, doc, nav_context)
            end,
        },
    })

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                safeClose(dialog)
            end,
        },
    })

    dialog = ActionMenu.titledDialog{
        title = doc.title,
        buttons = buttons,
    }
    UIManager:show(dialog)
end

return DocumentActions
