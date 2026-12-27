local logger = require("logger")
local Constants = require("koassistant_constants")
local applyOverrides = require("koassistant.actions.overrides")

local Catalog = {}

-- Load all actions into cache
function Catalog:loadActions()
    logger.info("ActionService: Loading all actions")

    self.actions_cache = {
        highlight = {},
        book = {},
        multi_book = {},
        general = {},
    }

    local disabled_actions = self.settings:readSetting("disabled_actions") or {}
    local builtin_overrides = self.settings:readSetting("builtin_action_overrides") or {}

    -- 1. Load built-in actions from prompts/actions.lua
    if self.Actions then
        for _, context in ipairs(Constants.getAllContexts()) do
            local builtin_actions = self.Actions.getForContext(context)
            for _, action in ipairs(builtin_actions) do
                local key = context .. ":" .. action.id
                local action_data = self:copyAction(action)
                action_data.enabled = not disabled_actions[key]
                action_data.source = "builtin"
                -- Preserve original context for compound contexts (both)
                action_data.original_context = action.context
                applyOverrides(action_data, builtin_overrides[key])
                table.insert(self.actions_cache[context], action_data)
            end
        end
    end

    -- 2. Load custom actions from custom_actions.lua (future)
    local custom_actions_path = self:getCustomActionsPath()
    if custom_actions_path then
        local ok, custom_actions = pcall(dofile, custom_actions_path)
        if ok and custom_actions then
            logger.info("ActionService: Loading custom actions from custom_actions.lua")
            for i, action in ipairs(custom_actions) do
                local id = "config_" .. i
                self:addCustomAction(id, action, "config", disabled_actions)
            end
        end
    end

    -- 3. Resolve stable identities before inferring flags on legacy entries.
    local ui_actions = self:_userActions()
    self:migrateCustomActionsOpenBookFlags()
    local count = 0
    for _, action in ipairs(ui_actions) do
        if action.context then
            self:addCustomAction(action.ui_id, action, "ui", disabled_actions)
            count = count + 1
        end
    end
    logger.info("ActionService: Loaded " .. count .. " UI-created actions")

    -- Log summary
    self:logLoadSummary()
end

-- Copy action with all fields
function Catalog:copyAction(action)
    local copy = {}
    for k, v in pairs(action) do
        if type(v) == "table" then
            copy[k] = {}
            for k2, v2 in pairs(v) do
                copy[k][k2] = v2
            end
        else
            copy[k] = v
        end
    end
    return copy
end

-- Add a custom action to the cache
function Catalog:addCustomAction(id, action, source, disabled_actions)
    local contexts = self:expandContexts(action.context)

    for _, context in ipairs(contexts) do
        local key = context .. ":" .. id
        local action_data = self:copyAction(action)
        action_data.id = id
        action_data.enabled = not disabled_actions[key]
        action_data.source = source
        action_data.builtin = false
        -- Preserve original context for compound contexts (both)
        action_data.original_context = action.context
        table.insert(self.actions_cache[context], action_data)
    end
end

-- Expand context specifiers to array
-- Delegates to Constants.expandContext() for single source of truth
function Catalog:expandContexts(context)
    return Constants.expandContext(context)
end

-- Log summary of loaded actions
function Catalog:logLoadSummary()
    local counts = {}
    for context, actions in pairs(self.actions_cache) do
        counts[context] = #actions
    end
    logger.info(string.format(
        "ActionService: Loaded %d highlight, %d book, %d multi_book, %d general actions",
        counts.highlight or 0,
        counts.book or 0,
        counts.multi_book or 0,
        counts.general or 0
    ))
end

-- Get all actions for a specific context
-- @param context: "highlight", "book", "multi_book", "general"
-- @param include_disabled: Include disabled actions
-- @param has_open_book: Whether a book is currently open (for filtering requires_open_book actions)
-- @return table: Array of action definitions
function Catalog:getAllActions(context, include_disabled, has_open_book)
    if not self.actions_cache then
        self:loadActions()
    end

    local actions = {}
    local context_actions = self.actions_cache[context] or {}
    local metadata = { has_open_book = has_open_book }

    for _, action in ipairs(context_actions) do
        if include_disabled or action.enabled then
            -- Filter actions that require an open book when no book is open
            if self.Actions.checkRequirements(action, metadata) then
                table.insert(actions, action)
            end
        end
    end

    -- Sort alphabetically by action text (case-insensitive) for predictable ordering
    table.sort(actions, function(a, b)
        return (a.text or ""):lower() < (b.text or ""):lower()
    end)

    return actions
end

-- Get a specific action by ID
-- @param context: Context to search in (or nil for all)
-- @param action_id: The action's unique identifier
-- @return table or nil: Action definition if found
function Catalog:getAction(context, action_id)
    if not self.actions_cache then
        self:loadActions()
    end

    if context then
        local context_actions = self.actions_cache[context] or {}
        for _, action in ipairs(context_actions) do
            if action.id == action_id then
                return action
            end
        end
    else
        -- Search all contexts
        for _, ctx in ipairs(Constants.getAllContexts()) do
            local context_actions = self.actions_cache[ctx] or {}
            for _, action in ipairs(context_actions) do
                if action.id == action_id then
                    return action
                end
            end
        end
    end

    return nil
end

return Catalog
