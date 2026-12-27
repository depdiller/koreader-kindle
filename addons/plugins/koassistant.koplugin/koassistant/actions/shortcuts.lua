local Shortcuts = {}

-- Get ordered list of reading features actions (from in_reading_features flag)
-- Unlike highlight/dictionary menus, this returns full action objects
-- Used by settings schema and gesture registration
function Shortcuts:getReadingFeaturesActions()
    if not self.Actions then
        return {}
    end

    local result = {}

    -- Scan book context actions for in_reading_features flag
    if self.Actions.book then
        for _id, action in pairs(self.Actions.book) do
            if action.in_reading_features then
                table.insert(result, {
                    id = action.id,
                    text = action.text,
                    info_text = action.info_text,
                    order = action.in_reading_features,
                })
            end
        end
    end

    -- Sort by order
    table.sort(result, function(a, b) return a.order < b.order end)

    return result
end

-- Build default gesture actions from in_gesture_menu flags
-- Scans all contexts for actions with in_gesture_menu = true
-- Returns map of "context:action_id" -> true
local function buildDefaultGestureActions(actions_module)
    local result = {}
    if not actions_module then return result end

    -- Contexts that support gesture menu (book and general only)
    local gesture_contexts = { "book", "general" }

    for _, context in ipairs(gesture_contexts) do
        if actions_module[context] then
            for _id, action in pairs(actions_module[context]) do
                if action.in_gesture_menu then
                    local key = context .. ":" .. action.id
                    result[key] = true
                end
            end
        end
    end

    return result
end

--- Get processed gesture actions map (with defaults injected)
--- This should be called instead of directly reading features.gesture_actions
--- @return table: Map of "context:action_id" -> true
function Shortcuts:getGestureActions()
    local features = self.settings:readSetting("features") or {}
    local saved = features.gesture_actions

    -- If no saved settings, inject defaults
    if not saved then
        local defaults = buildDefaultGestureActions(self.Actions)
        -- Save defaults to settings
        features.gesture_actions = defaults
        self.settings:saveSetting("features", features)
        self.settings:flush()
        return defaults
    end

    -- Check if we need to inject new defaults (actions added since last save)
    local defaults = buildDefaultGestureActions(self.Actions)
    local changed = false

    for key, _val in pairs(defaults) do
        if saved[key] == nil then
            -- New default action not in saved settings - add it
            saved[key] = true
            changed = true
        end
    end

    if changed then
        features.gesture_actions = saved
        self.settings:saveSetting("features", features)
        self.settings:flush()
    end

    return saved
end

-- Get action display text with data access emoji indicators (static method)
-- When enable_data_access_indicators is enabled, appends emoji showing what data the action accesses:
--   📄 = document text (use_book_text, use_xray_cache, use_analyze_cache, use_summary_cache)
--   📝 = annotations (use_annotations; degrades to highlights-only)
--   📓 = notebook (use_notebook)
--   🌐 = web search active (per-action force-on, or follows global when global is on)
-- @param action: Action definition table (needs flag fields)
-- @param features: Features settings table (needs enable_data_access_indicators, enable_web_search)
-- @return string: Display text with optional emoji suffix
function Shortcuts.getActionDisplayText(action, features)
    local text = action.text or action.id
    if not features or features.enable_data_access_indicators ~= true then
        return text
    end

    local indicators = {}
    -- Document text (direct or via caches derived from document text)
    if action.use_book_text or action.use_xray_cache
       or action.use_analyze_cache or action.use_summary_cache then
        table.insert(indicators, "📄")
    end
    -- Highlights only (no annotations)
    if action.use_highlights and not action.use_annotations then
        table.insert(indicators, "🔖")
    end
    -- Annotations (implies highlights — show single icon)
    if action.use_annotations then
        table.insert(indicators, "📝")
    end
    -- Notebook
    if action.use_notebook then
        table.insert(indicators, "📓")
    end
    -- Web search: show when effectively enabled (per-action override or global setting)
    if action.enable_web_search == true then
        -- Forced on: solid icon
        table.insert(indicators, "🌐")
    elseif action.enable_web_search == nil and features.enable_web_search == true then
        -- Follows global (currently on): parenthesized to distinguish from forced
        table.insert(indicators, "(🌐)")
    end

    if #indicators > 0 then
        text = text .. " " .. table.concat(indicators)
    end
    return text
end

return Shortcuts
