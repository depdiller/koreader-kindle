local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local Drafts = require("koassistant.editors.prompts.drafts")
local Options = require("koassistant.editors.quick.options")
local Nearby = require("koassistant.editors.prompts.nearby")

local Dialogs = {}

-- The actual dialog for builtin settings
function Dialogs:showBuiltinSettingsDialog(state)
    local prompt = state.prompt
    local buttons = {}
    Options.rows(self, state, buttons, true)

    -- Cancel / Help / Save row
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.builtin_settings_dialog)
            end,
        },
        {
            text = _("Help"),
            callback = function()
                UIManager:show(InfoMessage:new{
                    text = _([[These settings override the defaults for this built-in action.

Set to "Global" to use the default setting.

Tip: To edit the action prompt, use 'Duplicate' to create a custom copy.]]),
                })
            end,
        },
        {
            text = _("Save"),
            callback = function()
                UIManager:close(self.builtin_settings_dialog)
                if state.nearby ~= state.original_nearby then
                    Nearby.write(self.plugin.settings, state.nearby_key, state.nearby)
                end
                self:saveBuiltinOverride(prompt, state)
                self:refreshMenu()
            end,
        },
    })

    self.builtin_settings_dialog = ButtonDialog:new{
        title = T(_("Edit Built-in: %1"), prompt.text),
        buttons = buttons,
    }

    UIManager:show(self.builtin_settings_dialog)
end

-- Quick settings editor for custom (UI-created) actions
-- Shows a single dialog for quick edits, with option to go to full wizard
function Dialogs:showCustomQuickSettings(prompt)
    self:showCustomQuickSettingsDialog(Drafts.quick(prompt))
end

-- The actual dialog for custom action quick settings
function Dialogs:showCustomQuickSettingsDialog(state)
    local buttons = {
        -- Name (editable, full width)
        {
            {
                text = _("Name: ") .. state.name,
                callback = function()
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomNameEditor(state)
                end,
            },
        },
    }
    Options.rows(self, state, buttons, false)

    -- Action row: Cancel | Full Editor | Save
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_quick_dialog)
            end,
        },
        {
            text = _("Full Editor"),
            callback = function()
                UIManager:close(self.custom_quick_dialog)
                -- Go to full wizard with current state
                self:showPromptEditor(state.existing_prompt)
            end,
        },
        {
            text = _("Save"),
            callback = function()
                UIManager:close(self.custom_quick_dialog)
                self:updatePrompt(state.existing_prompt, state)
                self:refreshMenu()
            end,
        },
    })

    local info = T(_([[Quick edit: %1

For name, context, or prompt text changes, use Full Editor.]]), state.name)

    self.custom_quick_dialog = ButtonDialog:new{
        title = _("Edit Custom Action"),
        info_text = info,
        buttons = buttons,
    }

    UIManager:show(self.custom_quick_dialog)
end

return Dialogs
