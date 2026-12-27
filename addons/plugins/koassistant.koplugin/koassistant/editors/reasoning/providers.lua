local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local ModelConstraints = require("model_constraints")
local Choices = require("koassistant.editors.reasoning.choices")

local Providers = {}

-- Per-provider reasoning configuration menu
-- @param state: Action state being edited
-- @param refresh_callback: Optional callback to refresh the parent dialog
function Providers:showPerProviderReasoningMenu(state, refresh_callback)
    -- Store refresh callback in state for use by sub-dialogs
    state._refresh_callback = refresh_callback

    -- Initialize reasoning_config if needed
    if type(state.reasoning_config) ~= "table" then
        state.reasoning_config = {}
    end

    -- Determine refresh behavior for Done button
    local function refreshParent()
        if refresh_callback then
            refresh_callback()
        elseif state.prompt and state.prompt.source then
            -- Builtin action: has prompt reference with source field
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        else
            -- Custom action wizard: refresh step 4
            UIManager:close(self.advanced_dialog)
            self:showStep4_Advanced(state)
        end
    end

    local rd = ModelConstraints.reasoning_defaults

    local buttons = {
        {
            {
                text = _("Anthropic: ") .. Choices.status(state, "anthropic"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    self:showAnthropicReasoningConfig(state)
                end,
            },
        },
        {
            {
                text = _("OpenAI: ") .. Choices.status(state, "openai"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    self:showOpenAIReasoningConfig(state)
                end,
            },
        },
        {
            {
                text = _("Gemini: ") .. Choices.status(state, "gemini"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    self:showGeminiReasoningConfig(state)
                end,
            },
        },
        {
            {
                text = _("DeepSeek: ") .. Choices.status(state, "deepseek"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.binary(self, state, "deepseek", _("DeepSeek Thinking"))
                end,
            },
            {
                text = _("Z.AI: ") .. Choices.status(state, "zai"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.binary(self, state, "zai", _("Z.AI Thinking"))
                end,
            },
        },
        {
            {
                text = _("OpenRouter: ") .. Choices.status(state, "openrouter"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.effort(self, state, "openrouter", _("OpenRouter Reasoning"), rd.openrouter.effort_options)
                end,
            },
            {
                text = _("SambaNova: ") .. Choices.status(state, "sambanova"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.binary(self, state, "sambanova", _("SambaNova Thinking"))
                end,
            },
        },
        -- Always-on providers: effort level only (no OFF option)
        {
            {
                text = _("xAI: ") .. Choices.status(state, "xai"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.effort(self, state, "xai", _("xAI Reasoning Effort"), rd.xai.effort_options, true)
                end,
            },
            {
                text = _("Perplexity: ") .. Choices.status(state, "perplexity"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.effort(self, state, "perplexity", _("Perplexity Reasoning Effort"), rd.perplexity.effort_options, true)
                end,
            },
        },
        {
            {
                text = _("Groq: ") .. Choices.status(state, "groq"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.effort(self, state, "groq", _("Groq Reasoning Effort"), rd.groq.effort_options, true)
                end,
            },
            {
                text = _("Together: ") .. Choices.status(state, "together"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.effort(self, state, "together", _("Together Reasoning Effort"), rd.together.effort_options, true)
                end,
            },
        },
        {
            {
                text = _("Fireworks: ") .. Choices.status(state, "fireworks"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    Choices.effort(self, state, "fireworks", _("Fireworks Reasoning Effort"), rd.fireworks.effort_options, true)
                end,
            },
        },
        {
            {
                text = _("Done"),
                callback = function()
                    UIManager:close(self.per_provider_dialog)
                    refreshParent()
                end,
            },
        },
    }

    self.per_provider_dialog = ButtonDialog:new{
        title = _("Per-Provider Reasoning"),
        info_text = _("Configure reasoning per provider.\nToggleable providers: Global/OFF/ON.\nAlways-on providers: effort level only (cannot be turned off)."),
        buttons = buttons,
    }

    UIManager:show(self.per_provider_dialog)
end

return Providers
