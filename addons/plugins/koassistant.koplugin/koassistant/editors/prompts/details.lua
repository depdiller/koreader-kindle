local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local TextViewer = require("ui/widget/textviewer")
local DetailText = require("koassistant.editors.prompts.detail_text")
local DetailToggles = require("koassistant.editors.prompts.detail_toggles")
local Nearby = require("koassistant.editors.prompts.nearby")

local Details = {}

function Details:showPromptDetails(prompt)
    local info_text = DetailText.describe(self, prompt)
    local buttons = {}

    -- Duplicate button (reused across source types)
    local duplicate_btn
    if self.plugin.action_service and not prompt.no_duplicate then
        duplicate_btn = {
            text = _("Duplicate"),
            callback = function()
                UIManager:close(self.details_dialog)
                self:duplicateAction(prompt)
            end,
        }
    end

    -- Top rows: Edit/Quick Edit + Duplicate (or Delete for UI-created)
    if prompt.source == "ui" then
        -- Row 1: [Quick Edit] [Duplicate]
        local row = {
            {
                text = _("Quick Edit"),
                callback = function()
                    if self.details_dialog then
                        UIManager:close(self.details_dialog)
                    end
                    self:showCustomQuickSettings(prompt)
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
    elseif prompt.source == "config" then
        -- Row 1: [Edit file] [Duplicate]
        local row = {
            {
                text = _("Edit file"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("This action is defined in custom_actions.lua.\nPlease edit that file directly to modify it."),
                    })
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
    elseif prompt.source == "builtin" and not prompt.local_handler then
        -- Row 1: [Edit Settings] [Duplicate]
        local row = {
            {
                text = _("Edit Settings"),
                callback = function()
                    if self.details_dialog then
                        UIManager:close(self.details_dialog)
                    end
                    self:showBuiltinSettingsEditor(prompt)
                end,
            },
        }
        if duplicate_btn then table.insert(row, duplicate_btn) end
        table.insert(buttons, row)
        -- Optional: [Reset to Default] row if overrides exist
        local nearby_key = require("koassistant_chatgptviewer").nearbyDefaultKey(prompt)
        if prompt.has_override or Nearby.read(self.plugin.settings, nearby_key) ~= nil then
            table.insert(buttons, {
                {
                    text = _("Reset to Default"),
                    callback = function()
                        UIManager:show(ConfirmBox:new{
                            text = _("Reset this action to default settings?"),
                            ok_callback = function()
                                self:resetBuiltinOverride(prompt)
                                if self.details_dialog then
                                    UIManager:close(self.details_dialog)
                                end
                                self:refreshMenu()
                            end,
                        })
                    end,
                },
            })
        end
    elseif duplicate_btn then
        -- Other sources (e.g., builtin local_handler): just Duplicate
        table.insert(buttons, { duplicate_btn })
    end

    DetailToggles.append(self, prompt, buttons)

    -- Delete button at the bottom for UI-created actions
    if prompt.source == "ui" then
        table.insert(buttons, {
            {
                text = _("Delete"),
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("Delete this action?"),
                        ok_callback = function()
                            self:deletePrompt(prompt)
                            if self.details_dialog then
                                UIManager:close(self.details_dialog)
                            end
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        })
    end

    self.details_dialog = TextViewer:new{
        title = _("Action Details"),
        text = info_text,
        buttons_table = buttons,
        width = self.width * 0.9,
        height = self.height * 0.8,
    }
    UIManager:show(self.details_dialog)
end

return Details
