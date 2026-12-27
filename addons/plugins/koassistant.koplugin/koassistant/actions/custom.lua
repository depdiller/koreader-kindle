local logger = require("logger")
local Slots = require("koassistant_action_slots")

local Custom = {}

-- Migrate custom actions to infer open book flags from prompt text
-- This runs once per session to fix actions created before flag inference was added
-- SECURITY: Never infers double-gated flags - those require explicit user checkbox
-- @return boolean: true if any actions were migrated
function Custom:migrateCustomActionsOpenBookFlags()
    if not self.Actions or not self.Actions.inferOpenBookFlags then
        return false
    end

    local custom_actions = self.settings:readSetting("custom_actions") or {}
    if #custom_actions == 0 then
        return false
    end

    local migrated_count = 0
    local open_book_flags = self.Actions.OPEN_BOOK_FLAGS or {}

    -- Build lookup table for double-gated flags (must never be auto-inferred)
    local double_gated = {}
    for _, flag in ipairs(self.Actions.DOUBLE_GATED_FLAGS or {}) do
        double_gated[flag] = true
    end

    for _idx, action in ipairs(custom_actions) do
        -- Check if action already has any open book flags set
        local has_existing_flags = false
        for _, flag in ipairs(open_book_flags) do
            if action[flag] then
                has_existing_flags = true
                break
            end
        end

        -- If no existing flags, try to infer from prompt text
        -- But SKIP double-gated flags - those require explicit user consent
        if action.context and not has_existing_flags and action.prompt then
            local inferred = self.Actions.inferOpenBookFlags(action.prompt)
            local flags_added = false
            for flag, value in pairs(inferred) do
                -- Only set non-sensitive flags (e.g., use_reading_progress, use_reading_stats)
                if value and not double_gated[flag] then
                    action[flag] = true
                    flags_added = true
                end
            end
            if flags_added then
                migrated_count = migrated_count + 1
            end
        end
    end

    if migrated_count > 0 then
        self.settings:saveSetting("custom_actions", custom_actions)
        self.settings:flush()
        logger.info("ActionService: Migrated " .. migrated_count .. " custom action(s) with inferred open book flags")
    end

    return migrated_count > 0
end

-- Set action enabled state
-- Handles compound contexts (all, both) by expanding to individual contexts
function Custom:setActionEnabled(context, action_id, enabled)
    local disabled_actions = self.settings:readSetting("disabled_actions") or {}

    -- Expand compound contexts to individual contexts
    local contexts = self:expandContexts(context)

    for _, ctx in ipairs(contexts) do
        local key = ctx .. ":" .. action_id
        if enabled then
            disabled_actions[key] = nil
        else
            disabled_actions[key] = true
        end
    end

    self.settings:saveSetting("disabled_actions", disabled_actions)
    self.settings:flush()

    -- Invalidate cache
    self.actions_cache = nil
end

function Custom:_userActions()
    local actions = self.settings:readSetting("custom_actions") or {}
    local slots = Slots.restore(actions, self.settings.data, self.settings:readSetting("features") or {},
        function(action) return self:copyAction(action) end)
    if slots ~= actions then
        self.settings:saveSetting("custom_actions", slots)
        self.settings:flush()
    end
    return slots
end

function Custom:_saveUserActions(actions)
    self.settings:saveSetting("custom_actions", actions)
    self.settings:flush()
    self.actions_cache = nil
end

function Custom:addUserAction(action_data)
    local actions = self:_userActions()
    local action = self:copyAction(action_data)
    Slots.append(actions, action, self.settings.data, self.settings:readSetting("features") or {})
    self:_saveUserActions(actions)
    return action.ui_id
end

function Custom:updateUserAction(id, action_data)
    local actions = self:_userActions()
    local i = type(id) == "number" and id or Slots.number(id) -- previous service API
    if not actions[i] or not actions[i].context then return false end
    local action = self:copyAction(action_data)
    action.ui_id = "ui_" .. i
    actions[i] = action
    self:_saveUserActions(actions)
    return true
end

function Custom:deleteUserAction(id)
    local actions = self:_userActions()
    local i = type(id) == "number" and id or Slots.number(id) -- previous service API
    if not actions[i] or not actions[i].context then return false end
    actions[i] = Slots.retire(i)
    self:_saveUserActions(actions)
    return true
end

function Custom:resetUserActions()
    local actions = self:_userActions()
    if #actions == 0 then return end
    for i = 1, #actions do actions[i] = Slots.retire(i) end
    self:_saveUserActions(actions)
end

return Custom
