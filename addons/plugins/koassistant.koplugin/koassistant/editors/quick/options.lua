local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local SystemPrompts = require("prompts/system_prompts")
local ReadingOptions = require("koassistant.editors.prompts.reading_options")

local Options = {}

local function behaviorDisplay(state)
    local behavior_display
    if state.behavior_override and state.behavior_override ~= "" then
        behavior_display = _("Custom")
    elseif state.behavior_variant == "none" then
        behavior_display = _("None")
    elseif state.behavior_variant then
        -- Look up the behavior name from built-ins
        local behavior = SystemPrompts.getBehaviorById(state.behavior_variant, nil)
        if behavior then
            behavior_display = behavior.name
        else
            behavior_display = state.behavior_variant  -- Fallback to ID
        end
    else
        behavior_display = _("Global")
    end
    return behavior_display
end

function Options.rows(self, state, buttons, builtin)
    local subject = builtin and state.prompt or state
    local function close()
        if builtin then
            UIManager:close(self.builtin_settings_dialog)
        else
            UIManager:close(self.custom_quick_dialog)
        end
    end

    local function refresh()
        close()
        if builtin then
            self:showBuiltinSettingsDialog(state)
        else
            self:showCustomQuickSettingsDialog(state)
        end
    end

    local behavior_display = behaviorDisplay(state)
    -- Temperature display
    local temp_display = state.temperature and string.format("%.1f", state.temperature) or _("Global")

    -- Reasoning display (handles both legacy and new format)
    local thinking_display = self:getStateReasoningDisplayText(state)

    -- Provider/model display
    local provider_display = state.provider or _("Global")
    local model_display = state.model or _("Global")
    local items = {}
    local function add(text, callback)
        table.insert(items, { text = text, callback = callback })
    end
    add(_("AI Behavior: ") .. behavior_display, function()
        close()
        if builtin then
            self:showBuiltinBehaviorSelector(state)
        else
            self:showCustomBehaviorQuickSelector(state)
        end
    end)
    add(_("Temp: ") .. temp_display, function()
        if builtin then
            self:showBuiltinTemperatureSelector(state)
        else
            self:showCustomTemperatureSelector(state)
        end
    end)
    add(_("Reasoning: ") .. thinking_display, function()
        if builtin then
            self:showThinkingSelector(state)
        else
            self:showThinkingSelector(state, refresh)
        end
    end)
    -- Web search setting (tri-state)
    local web_display = state.enable_web_search == true and _("Always")
        or state.enable_web_search == false and _("Never")
        or _("Global")
    add(_("Web:") .. " " .. web_display, function()
        self:showWebSearchSelector(state, refresh)
    end)
    add(_("Provider: ") .. provider_display, function()
        if builtin then
            self:showBuiltinProviderSelector(state)
        else
            self:showCustomProviderSelector(state)
        end
    end)
    add(_("Model: ") .. model_display, function()
        if not state.provider then
            UIManager:show(InfoMessage:new{
                text = _("Please select a provider first"),
            })
            return
        end
        if builtin then
            self:showBuiltinModelSelector(state)
        else
            self:showCustomModelSelector(state)
        end
    end)
    if self:contextIncludesHighlight(subject.context) then
        add(_("View: ") .. self:getViewModeDisplayText(state), function()
            self:showViewModeSelector(state, refresh)
        end)
    end

    local function toggle(field, label, id)
        table.insert(items, {
            id = id,
            text = (state[field] and "☑ " or "☐ ") .. label,
            callback = function()
                state[field] = not state[field]
                refresh()
            end,
        })
    end
    toggle("skip_language_instruction", _("Skip language"))
    toggle("skip_domain", _("Skip domain"))
    if self:contextIncludesHighlight(subject.context) then
        toggle("include_book_context", _("Include book info"))
    end
    if builtin and state.nearby_key then
        toggle("nearby", _("Include nearby text"), "include_nearby")
    end
    for _, button in ipairs(ReadingOptions.buttons(self, state, subject, refresh)) do
        table.insert(items, button)
    end

    -- Add items in rows of 2
    for i = 1, #items, 2 do
        if items[i + 1] then
            table.insert(buttons, { items[i], items[i + 1] })
        else
            table.insert(buttons, { items[i] })
        end
    end
end

return Options
