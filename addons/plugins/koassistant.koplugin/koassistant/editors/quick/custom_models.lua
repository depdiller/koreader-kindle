local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")

local CustomModels = {}

-- Provider selector for custom quick settings
function CustomModels:showCustomProviderSelector(state)
    local ModelLists = require("koassistant_model_lists")
    local buttons = {}

    -- Global option
    table.insert(buttons, {
        {
            text = (state.provider == nil and "● " or "○ ") .. _("Global (use setting)"),
            callback = function()
                state.provider = nil
                state.model = nil
                UIManager:close(self.custom_provider_dialog)
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- Provider list
    local providers = ModelLists.getAllProvidersWithCustom(self.plugin.settings)
    for _idx, provider in ipairs(providers) do
        local is_selected = state.provider == provider.id
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. provider.name,
                callback = function()
                    state.provider = provider.id
                    state.model = nil  -- Reset model when provider changes
                    UIManager:close(self.custom_provider_dialog)
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end,
            },
        })
    end

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_provider_dialog)
            end,
        },
    })

    self.custom_provider_dialog = ButtonDialog:new{
        title = _("Select Provider"),
        buttons = buttons,
    }
    UIManager:show(self.custom_provider_dialog)
end

-- Model selector for custom quick settings
function CustomModels:showCustomModelSelector(state)
    local ModelLists = require("koassistant_model_lists")
    local buttons = {}

    -- Get models for selected provider
    local models = ModelLists.getModelsForProvider(state.provider, self.plugin.settings)

    for _idx, model in ipairs(models) do
        local is_selected = state.model == model
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. model,
                callback = function()
                    state.model = model
                    UIManager:close(self.custom_model_dialog)
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end,
            },
        })
    end

    -- Custom model option
    table.insert(buttons, {
        {
            text = _("Custom model..."),
            callback = function()
                UIManager:close(self.custom_model_dialog)
                self:showCustomModelQuickInput(state)
            end,
        },
    })

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_model_dialog)
            end,
        },
    })

    self.custom_model_dialog = ButtonDialog:new{
        title = _("Select Model"),
        buttons = buttons,
    }
    UIManager:show(self.custom_model_dialog)
end

-- Custom model input for custom quick settings
function CustomModels:showCustomModelQuickInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom Model"),
        input = state.model or "",
        input_hint = _("Enter model name"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        self:showCustomModelSelector(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local model = dialog:getInputText()
                        if model and model ~= "" then
                            state.model = model
                        end
                        UIManager:close(dialog)
                        UIManager:close(self.custom_quick_dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

return CustomModels
