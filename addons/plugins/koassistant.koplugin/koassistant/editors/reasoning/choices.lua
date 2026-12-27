local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local Choices = {}

function Choices.status(state, provider)
    local cfg = state.reasoning_config[provider]
    if cfg == nil then return _("(global)") end
    if cfg == false then return _("OFF") end
    if provider == "anthropic" then
        local status_parts = {}
        if cfg.effort then
            table.insert(status_parts, _("adaptive: ") .. cfg.effort)
        end
        if cfg.budget then
            table.insert(status_parts, T(_("%1 tokens"), cfg.budget))
        end
        if #status_parts > 0 then
            return _("ON (") .. table.concat(status_parts, ", ") .. ")"
        end
        return _("ON")
    elseif provider == "openai" and type(cfg) == "table" and cfg.effort then
        return _("ON (") .. cfg.effort .. ")"
    elseif provider == "gemini" then
        if type(cfg) == "table" then
            if cfg.level and cfg.budget then
                return _("ON (") .. cfg.level .. ", " .. cfg.budget .. ")"
            elseif cfg.level then
                return _("ON (") .. cfg.level .. ")"
            elseif cfg.budget then
                return _("ON (") .. cfg.budget .. ")"
            end
        end
    elseif type(cfg) == "table" and cfg.effort then
        -- Effort-based providers (openrouter, groq, together, fireworks, xai, perplexity)
        return _("ON (") .. cfg.effort .. ")"
    end
    return _("ON")
end

-- Helper to create a binary config dialog (Global/OFF/ON)
function Choices.binary(self, state, provider, title)
    local function setAndClose(value)
        state.reasoning_config[provider] = value
        UIManager:close(self.binary_dialog)
        self:showPerProviderReasoningMenu(state)
    end
    self.binary_dialog = ButtonDialog:new{
        title = title,
        buttons = {
            { { text = _("Use global setting"), callback = function() setAndClose(nil) end } },
            { { text = _("OFF"), callback = function() setAndClose(false) end } },
            { { text = _("ON"), callback = function() setAndClose(true) end } },
            { { text = _("Cancel"), callback = function()
                UIManager:close(self.binary_dialog)
                self:showPerProviderReasoningMenu(state)
            end } },
        },
    }
    UIManager:show(self.binary_dialog)
end

function Choices.effort(self, state, provider, title, effort_options, always_on)
    local function setAndClose(value)
        state.reasoning_config[provider] = value
        UIManager:close(self.effort_dialog)
        self:showPerProviderReasoningMenu(state)
    end
    local btns = {
        { { text = _("Use global setting"), callback = function() setAndClose(nil) end } },
    }
    if not always_on then
        table.insert(btns, { { text = _("OFF"), callback = function() setAndClose(false) end } })
    end
    for _idx, effort in ipairs(effort_options) do
        local label = effort:sub(1,1):upper() .. effort:sub(2) .. _(" effort")
        table.insert(btns, { { text = label, callback = function()
            setAndClose({ effort = effort })
        end } })
    end
    table.insert(btns, { { text = _("Cancel"), callback = function()
        UIManager:close(self.effort_dialog)
        self:showPerProviderReasoningMenu(state)
    end } })
    self.effort_dialog = ButtonDialog:new{
        title = title,
        buttons = btns,
    }
    UIManager:show(self.effort_dialog)
end

return Choices
