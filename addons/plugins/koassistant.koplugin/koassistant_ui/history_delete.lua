local ActionMenu = require("koassistant_ui.action_menu")
local UIManager = require("ui/uimanager")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

return function(ChatHistoryDialog)
    function ChatHistoryDialog.showBulkDeleteResult(deleted, failed, book_title)
        local status = _("No saved chats found")
        if deleted == 1 then
            status = _("One chat deleted.")
        elseif deleted > 1 then
            status = T(_("%1 chats deleted."), deleted)
        end
        if failed then
            local warning
            if book_title then
                warning = T(_("Could not delete all chats for \"%1\"."), book_title)
            elseif deleted > 0 then
                warning = _("Some chats could not be deleted. Try again.")
            else
                warning = _("Could not delete the saved chats. Try again.")
            end
            status = deleted > 0 and status .. "\n\n" .. warning or warning
        end
        UIManager:show(InfoMessage:new{
            text = status,
            icon = failed and "notice-warning" or nil,
            timeout = failed and 4 or 2,
        })
    end

    function ChatHistoryDialog:confirmBulkDelete(ui, chat_history_manager, config, document, nav_context)
        local owner = self.current_menu
        local text = document and T(_("Delete all chats for \"%1\"?\n\nThis action cannot be undone."), document.title)
            or _("Delete all saved chats?\n\nThis action cannot be undone.")
        local confirmation
        confirmation = ConfirmBox:new{
            text = text,
            ok_text = _("Delete"),
            keep_dialog_open = true,
            ok_callback = function()
                UIManager:close(confirmation)
                local deleted, failed
                if document then
                    deleted, failed = chat_history_manager:deleteAllChatsForDocument(document.path)
                else
                    local locations, failures
                    deleted, locations, failures = chat_history_manager:deleteAllChats()
                    failed = failures > 0
                end
                if not failed or deleted > 0 then
                    self:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context, true)
                end
                self.showBulkDeleteResult(deleted, failed, document and document.title)
            end,
        }
        ActionMenu.show(owner, confirmation)
    end
end
