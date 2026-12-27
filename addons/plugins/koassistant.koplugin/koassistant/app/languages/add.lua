local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

-- Helper to show custom language input dialog and add to array
local function showAddCustomLanguageDialog(self_ref, array_key, touchmenu_instance)
    local InputDialog = require("ui/widget/inputdialog")
    local input_dialog
    input_dialog = InputDialog:new{
        title = _("Add Custom Language"),
        input = "",
        input_hint = _("e.g., Esperanto, Swahili"),
        description = _("Enter a language name to add."),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = _("Add"),
                    is_enter_default = true,
                    callback = function()
                        local new_lang = input_dialog:getInputText()
                        if new_lang and new_lang ~= "" then
                            new_lang = new_lang:match("^%s*(.-)%s*$")  -- Trim whitespace
                            if new_lang ~= "" then
                                local f = self_ref.settings:readSetting("features") or {}
                                local langs = f[array_key] or {}
                                -- Check if already exists
                                local exists = false
                                for _i, lang in ipairs(langs) do
                                    if lang == new_lang then
                                        exists = true
                                        break
                                    end
                                end
                                if not exists then
                                    table.insert(langs, new_lang)
                                    f[array_key] = langs
                                    -- Also update user_languages for backward compatibility (interaction only)
                                    if array_key == "interaction_languages" then
                                        f.user_languages = table.concat(langs, ", ")
                                    end
                                    self_ref.settings:saveSetting("features", f)
                                    self_ref.settings:flush()
                                    self_ref:updateConfigFromSettings()
                                    UIManager:show(Notification:new{
                                        text = T(_("Added: %1"), new_lang),
                                        timeout = 2,
                                    })
                                    -- Refresh the menu
                                    if touchmenu_instance then
                                        touchmenu_instance:updateItems()
                                    end
                                else
                                    UIManager:show(Notification:new{
                                        text = T(_("'%1' is already added"), new_lang),
                                        timeout = 2,
                                    })
                                end
                            end
                        end
                        UIManager:close(input_dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

return showAddCustomLanguageDialog
