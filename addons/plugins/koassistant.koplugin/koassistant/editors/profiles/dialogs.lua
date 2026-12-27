local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")

local Dialogs = {}

function Dialogs.name(manager, options)
    local name_dialog
    name_dialog = InputDialog:new{
        title = options.title,
        input = options.input,
        input_hint = options.input_hint,
        description = options.description,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(name_dialog)
                        manager:refreshMenu()
                    end,
                },
                {
                    text = _("Use Template..."),
                    callback = function()
                        local current_name = name_dialog:getInputText()
                        UIManager:close(name_dialog)
                        manager:showTemplateSelector(function(selected_text, selected_name)
                            -- Reopen editor with template
                            local use_name = current_name ~= "" and current_name
                                or (selected_name and selected_name .. " (custom)")
                            options.reopen(selected_text, use_name)
                        end)
                    end,
                },
                {
                    text = _("Next"),
                    is_enter_default = true,
                    callback = function()
                        local name = name_dialog:getInputText()
                        if name == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Please enter a name"),
                                timeout = 2,
                            })
                            return
                        end
                        UIManager:close(name_dialog)
                        options.next(name)
                    end,
                },
            },
        },
    }

    UIManager:show(name_dialog)
end

function Dialogs.content(manager, options)
    local dialog
    local buttons = {
        {
            text = _("Cancel"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
                manager:refreshMenu()
            end,
        },
    }
    if options.load then
        table.insert(buttons, {
            text = _("Load Built-in..."),
            callback = function()
                options.load(function(text)
                    if text then
                        dialog:setInputText(text)
                    end
                end)
            end,
        })
    end
    table.insert(buttons, {
        text = _("Save"),
        is_enter_default = true,
        callback = function()
            local text = dialog:getInputText()
            if text == "" then
                UIManager:show(InfoMessage:new{ text = options.empty_message(), timeout = 2 })
                return
            end
            UIManager:close(dialog)
            options.save(text)
            UIManager:show(InfoMessage:new{
                text = T(options.is_new and _("Created: %1") or _("Updated: %1"), options.name),
                timeout = 1,
            })
            manager:refreshMenu()
        end,
    })
    dialog = InputDialog:new{
        title = options.title,
        input = options.input,
        input_hint = options.input_hint,
        description = options.description,
        input_type = "text",
        allow_newline = true,
        fullscreen = true,
        buttons = { buttons },
    }
    UIManager:show(dialog)
end

return Dialogs
