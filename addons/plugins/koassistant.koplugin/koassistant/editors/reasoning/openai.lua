local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local Openai = {}

-- OpenAI reasoning config
function Openai:showOpenAIReasoningConfig(state)
    local buttons = {
        {
            {
                text = _("Use global setting"),
                callback = function()
                    state.reasoning_config.openai = nil
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("OFF"),
                callback = function()
                    state.reasoning_config.openai = false
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Low effort"),
                callback = function()
                    state.reasoning_config.openai = { effort = "low" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Medium effort"),
                callback = function()
                    state.reasoning_config.openai = { effort = "medium" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("High effort"),
                callback = function()
                    state.reasoning_config.openai = { effort = "high" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Extra High effort (5.2+)"),
                callback = function()
                    state.reasoning_config.openai = { effort = "xhigh" }
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(self.openai_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
    }

    self.openai_dialog = ButtonDialog:new{
        title = _("OpenAI Reasoning"),
        info_text = _("Reasoning effort for per-action override.\nGlobal toggle affects GPT-5.1+ only.\nOther models (o3, GPT-5) always reason at factory defaults."),
        buttons = buttons,
    }

    UIManager:show(self.openai_dialog)
end

return Openai
