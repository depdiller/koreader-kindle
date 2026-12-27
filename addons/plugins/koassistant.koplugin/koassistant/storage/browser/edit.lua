local ChatActions = require("koassistant_ui.chat_actions")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local InputDialog = require("ui/widget/inputdialog")

local Edit = {}

function Edit:showRenameDialog(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
    local self_ref = self
    local rename_dialog

    rename_dialog = InputDialog:new{
        title = _("Rename Chat"),
        input = chat.title or _("Untitled Chat"),
        buttons = {
            {
                {
                    text = _("Close"),
                    id = "close",
                    callback = function()
                        UIManager:close(rename_dialog)
                    end,
                },
                {
                    text = _("Rename"),
                    callback = function()
                        local new_title = rename_dialog:getInputText()
                        UIManager:close(rename_dialog)

                        local success = chat_history_manager:renameChat(document_path, chat.id, new_title)

                        if success then
                            UIManager:show(InfoMessage:new{
                                text = _("Chat renamed successfully"),
                                timeout = 2,
                            })
                            -- Refresh the chat list
                            if on_list_changed then
                                on_list_changed()
                            elseif document then
                                self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                            end
                        else
                            UIManager:show(InfoMessage:new{
                                text = _("Failed to rename chat"),
                                timeout = 2,
                            })
                        end
                    end,
                },
            },
        },
    }

    UIManager:show(rename_dialog)
end

function Edit:showTagsManager(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
    ChatActions.showTags(nil, document_path, chat.id, chat_history_manager, {
        show = function(dialog) self.current_options_dialog = dialog end,
        done = function(current)
            self:showChatOptions(ui, document_path, current, chat_history_manager, config,
                document, nav_context, on_list_changed)
        end,
    })
end

return Edit
