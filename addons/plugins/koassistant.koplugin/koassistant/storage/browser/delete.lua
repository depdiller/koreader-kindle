local UIManager = require("ui/uimanager")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")

local safeClose = require("koassistant.storage.browser.close")

local Delete = {}

-- Simple delete confirmation - menu is already closed before this is called
function Delete:confirmDeleteSimple(ui, document_path, chat_id, chat_history_manager, config, document, nav_context, on_list_changed)
    local self_ref = self

    UIManager:show(ConfirmBox:new{
        text = _("Are you sure you want to delete this chat?"),
        ok_text = _("Delete"),
        ok_callback = function()
            local success = chat_history_manager:deleteChat(document_path, chat_id)

            if success then
                UIManager:show(InfoMessage:new{
                    text = _("Chat deleted"),
                    timeout = 2,
                })

                if on_list_changed then
                    on_list_changed()
                else
                    -- Check if there are any chats left for this document
                    local remaining_chats = chat_history_manager:getChatsUnified(ui, document.path)
                    if #remaining_chats == 0 then
                        -- No chats left, go back to document list
                        self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
                    else
                        -- Still have chats, reload the chat list
                        self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                    end
                end
            else
                UIManager:show(InfoMessage:new{
                    text = _("Failed to delete chat"),
                    timeout = 2,
                })
            end
        end,
    })
end

-- Delete confirmation that closes menu only on confirm (not on cancel)
function Delete:confirmDeleteWithClose(ui, document_path, chat_id, chat_history_manager, config, document, nav_context, menu_to_close, on_list_changed)
    local self_ref = self

    UIManager:show(ConfirmBox:new{
        text = _("Are you sure you want to delete this chat?"),
        ok_text = _("Delete"),
        ok_callback = function()
            -- Delete the chat first
            local success = chat_history_manager:deleteChat(document_path, chat_id)

            if success then
                -- Show info message
                UIManager:show(InfoMessage:new{
                    text = _("Chat deleted"),
                    timeout = 2,
                })

                if on_list_changed then
                    on_list_changed()
                else
                    -- Close the menu AFTER delete succeeds
                    safeClose(menu_to_close)
                    self_ref.current_menu = nil

                    -- Check if there are any chats left for this document
                    local remaining_chats = chat_history_manager:getChatsUnified(ui, document.path)
                    if #remaining_chats == 0 then
                        -- No chats left, go back to document list
                        self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
                    else
                        -- Still have chats, reload the chat list
                        self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                    end
                end
            else
                UIManager:show(InfoMessage:new{
                    text = _("Failed to delete chat"),
                    timeout = 2,
                })
            end
        end,
        -- On cancel, menu stays open - nothing to do
    })
end

-- Legacy confirmDelete for backwards compatibility
function Delete:confirmDelete(ui, document_path, chat_id, chat_history_manager, config, document, nav_context)
    -- Close current menu first if it exists
    if self.current_menu then
        UIManager:close(self.current_menu)
        self.current_menu = nil
    end
    self:confirmDeleteSimple(ui, document_path, chat_id, chat_history_manager, config, document, nav_context)
end

return Delete
