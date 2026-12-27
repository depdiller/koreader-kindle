local INPUT_CONTEXTS = require("koassistant.actions.input_contexts")
local Choices = require("koassistant.actions.choices")
local Preferences = require("koassistant.actions.preferences")

local Input = {}

-- Get all eligible action IDs for an input context (respects enabled state and open book filtering)
function Input:_getEligibleInputActionIds(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    local all = self:getAllActions(ctx.action_context, false, ctx.has_open_book)
    local ids = {}
    for _, action in ipairs(all) do
        if action.id then
            table.insert(ids, action.id)
        end
    end
    return ids
end

-- Build default ordered list for an input context
function Input:_buildInputDefaults(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    if ctx.default_ids then
        -- Curated defaults: filter to only those that actually exist and are eligible
        local eligible_set = {}
        for _, id in ipairs(self:_getEligibleInputActionIds(ctx_name)) do
            eligible_set[id] = true
        end
        local result = {}
        for _, id in ipairs(ctx.default_ids) do
            if eligible_set[id] then
                table.insert(result, id)
            end
        end
        return result
    else
        -- Default all: return all eligible actions
        return self:_getEligibleInputActionIds(ctx_name)
    end
end

-- Process a saved input action list: prune stale, inject new defaults (respecting dismissals)
function Input:_processInputList(ctx_name, saved)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return saved end

    local dismissed = self.settings:readSetting(ctx.dismissed_key) or {}
    local dismissed_set = {}
    for _, id in ipairs(dismissed) do dismissed_set[id] = true end

    -- Build set of all eligible IDs
    local eligible_ids = self:_getEligibleInputActionIds(ctx_name)
    local eligible_set = {}
    for _, id in ipairs(eligible_ids) do eligible_set[id] = true end

    -- Prune stale IDs (actions that no longer exist or aren't eligible)
    local pruned = {}
    for _, id in ipairs(saved) do
        if eligible_set[id] then
            table.insert(pruned, id)
        end
    end

    -- For non-curated contexts: inject new eligible actions not yet in list and not dismissed
    if not ctx.default_ids then
        local current_set = {}
        for _, id in ipairs(pruned) do current_set[id] = true end
        for _, id in ipairs(eligible_ids) do
            if not current_set[id] and not dismissed_set[id] then
                table.insert(pruned, id)
            end
        end
    end

    return pruned
end

-- Get ordered list of action IDs for an input context
function Input:getInputActions(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    local saved = self.settings:readSetting(ctx.settings_key)
    if not saved then
        return self:_buildInputDefaults(ctx_name)
    end
    local processed = self:_processInputList(ctx_name, saved)
    self.settings:saveSetting(ctx.settings_key, processed)
    return processed
end

-- Get ordered action objects for an input context (resolved, enabled only)
function Input:getInputActionObjects(ctx_name)
    local action_ids = self:getInputActions(ctx_name)
    local result = {}
    for _, id in ipairs(action_ids) do
        -- Search across contexts since "both" actions appear in highlight and book
        local action = self:getAction(nil, id)
        if action and action.enabled then
            table.insert(result, action)
        end
    end
    return result
end

-- Check if action is in input context
function Input:isInInput(ctx_name, action_id)
    local actions = self:getInputActions(ctx_name)
    for _, id in ipairs(actions) do
        if id == action_id then return true end
    end
    return false
end

-- Add action to input context (appends to end)
function Input:addToInput(ctx_name, action_id)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    if self:isInInput(ctx_name, action_id) then return end
    Preferences.append(self.settings, ctx, self:getInputActions(ctx_name), action_id)
end

-- Remove action from input context
function Input:removeFromInput(ctx_name, action_id)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    Preferences.remove(self.settings, ctx, self:getInputActions(ctx_name), action_id)
end

-- Toggle action in input context
-- Returns: true if now in context, false if removed
function Input:toggleInputAction(ctx_name, action_id)
    if self:isInInput(ctx_name, action_id) then
        self:removeFromInput(ctx_name, action_id)
        return false
    else
        self:addToInput(ctx_name, action_id)
        return true
    end
end

-- Move action within input context (reorder)
function Input:moveInputAction(ctx_name, action_id, direction)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    Preferences.move(self.settings, ctx, self:getInputActions(ctx_name), action_id, direction)
end

-- Get all eligible actions with input membership info (for sorting manager UI)
-- Returns array of { action, in_input, input_position }
function Input:getAllActionsWithInputState(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return {} end
    local input_ids = self:getInputActions(ctx_name)
    local eligible = {}
    local all = self:getAllActions(ctx.action_context, true, ctx.has_open_book)
    for _, action in ipairs(all) do
        if action.id then table.insert(eligible, action) end
    end
    return Choices.rows(eligible, input_ids, "in_input", "input_position", true)
end

-- Reset input context to defaults
function Input:resetInputActions(ctx_name)
    local ctx = INPUT_CONTEXTS[ctx_name]
    if not ctx then return end
    self.settings:delSetting(ctx.settings_key)
    self.settings:delSetting(ctx.dismissed_key)
    self.settings:flush()
end

-- Get the input context name for an action based on its context type
-- Returns ctx_name or nil if action doesn't belong to any input context
function Input.getInputContextForAction(action)
    if not action then return nil end
    local context = action.context
    if context == "book" then
        return "book"
    elseif context == "highlight" or context == "both" then
        return "highlight"
    elseif context == "multi_book" then
        return "multi_book"
    end
    -- general context actions use the existing general menu system, not input contexts
    return nil
end

return Input
