local Device = require("device")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local _ = require("koassistant_gettext")

return function(chat_history_manager, document_path, chat, config)
    -- Copy chat using user's export settings
    local features = config and config.features or {}
    local content = features.copy_content or "full"
    local style = features.export_style or "markdown"

    -- Helper to perform the copy
    local function doCopy(selected_content)
        local text = chat_history_manager:exportChat(document_path, chat.id, selected_content, style)
        if text then
            Device.input.setClipboardText(text)
            local Notification = require("ui/widget/notification")
            UIManager:show(Notification:new{
                text = _("Chat copied to clipboard"),
                timeout = 2,
            })
        end
    end

    if content == "ask" then
        -- Show content picker dialog
        local content_dialog
        local options = {
            { value = "full", label = _("Full (metadata + chat)") },
            { value = "qa", label = _("Question + Response") },
            { value = "response", label = _("Response only") },
            { value = "everything", label = _("Everything (debug)") },
        }

        local buttons = {}
        for _idx, opt in ipairs(options) do
            table.insert(buttons, {
                {
                    text = opt.label,
                    callback = function()
                        UIManager:close(content_dialog)
                        doCopy(opt.value)
                    end,
                },
            })
        end
        table.insert(buttons, {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(content_dialog)
                end,
            },
        })

        content_dialog = ButtonDialog:new{
            title = _("Copy Content"),
            buttons = buttons,
        }
        UIManager:show(content_dialog)
    else
        doCopy(content)
    end
end
