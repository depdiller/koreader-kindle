local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local Gemini = {}

-- Gemini reasoning config
function Gemini:showGeminiReasoningConfig(state)
    local function setAndClose(value)
        state.reasoning_config.gemini = value
        UIManager:close(self.gemini_dialog)
        self:showPerProviderReasoningMenu(state)
    end

    local buttons = {
        {
            { text = _("Use global setting"), callback = function() setAndClose(nil) end },
        },
        {
            { text = _("OFF (disable thinking)"), callback = function() setAndClose(false) end },
        },
        -- Gemini 3: thinking level
        {
            { text = _("Level: Low"), callback = function() setAndClose({ level = "low" }) end },
            { text = _("Level: Medium"), callback = function() setAndClose({ level = "medium" }) end },
        },
        {
            { text = _("Level: High"), callback = function() setAndClose({ level = "high" }) end },
        },
        -- Gemini 2.5: thinking budget
        {
            { text = _("Budget: Dynamic"), callback = function() setAndClose({ budget = "dynamic" }) end },
            { text = _("Budget: Low"), callback = function() setAndClose({ budget = "low" }) end },
        },
        {
            { text = _("Budget: Medium"), callback = function() setAndClose({ budget = "medium" }) end },
            { text = _("Budget: High"), callback = function() setAndClose({ budget = "high" }) end },
        },
        {
            { text = _("Budget: Max"), callback = function() setAndClose({ budget = "max" }) end },
        },
        {
            { text = _("Cancel"), callback = function()
                UIManager:close(self.gemini_dialog)
                self:showPerProviderReasoningMenu(state)
            end },
        },
    }

    self.gemini_dialog = ButtonDialog:new{
        title = _("Gemini Thinking"),
        info_text = _("Level options: Gemini 3 models (thinkingLevel).\nBudget options: Gemini 2.5 models (thinkingBudget).\nOFF disables thinking for both."),
        buttons = buttons,
    }

    UIManager:show(self.gemini_dialog)
end

return Gemini
