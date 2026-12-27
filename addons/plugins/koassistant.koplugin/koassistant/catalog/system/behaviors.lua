-- Built-in behaviors that are specialized (designed for specific actions, not general use)
-- These are sorted at the end of the built-in section in the UI
local SPECIALIZED_BEHAVIORS = {
    dictionary_direct = true,
    dictionary_detailed = true,
    translator_direct = true,
}

return function(SystemPrompts, getBuiltinBehaviors, getAllFileBehaviors)
    -- Get list of available behavior variant names (built-in only)
    -- @return table: Array of variant names
    function SystemPrompts.getVariantNames()
        local builtin = getBuiltinBehaviors()
        local names = {}
        for name, _ in pairs(builtin) do
            table.insert(names, name)
        end
        table.sort(names)
        return names
    end

    -- Get all behaviors from all sources: built-in, folder, and UI-created
    -- @param custom_behaviors: Array of UI-created behaviors from settings (optional)
    -- @return table: { id = { id, name, text, source, display_name } }
    function SystemPrompts.getAllBehaviors(custom_behaviors)
        local all_behaviors = {}

        -- Load all file-based behaviors (builtin + user folder)
        local file_behaviors = getAllFileBehaviors()
        for id, behavior in pairs(file_behaviors) do
            local display_suffix = behavior.source == "builtin" and "" or " (file)"
            all_behaviors[id] = {
                id = id,
                name = behavior.name,
                text = behavior.text,
                source = behavior.source,
                display_name = behavior.name .. display_suffix,
                external = behavior.source ~= "builtin",
                metadata = behavior.metadata,  -- Source, Notes, Date from file comments
                specialized = behavior.source == "builtin" and SPECIALIZED_BEHAVIORS[id] or nil,
            }
        end

        -- Add UI-created behaviors
        if custom_behaviors and type(custom_behaviors) == "table" then
            for _, behavior in ipairs(custom_behaviors) do
                if behavior.id and behavior.text then
                    all_behaviors[behavior.id] = {
                        id = behavior.id,
                        name = behavior.name or behavior.id,
                        text = behavior.text,
                        source = "ui",
                        display_name = (behavior.name or behavior.id) .. " (custom)",
                    }
                end
            end
        end

        return all_behaviors
    end

    -- Get sorted list of behavior entries for UI display
    -- @param custom_behaviors: Array of UI-created behaviors from settings (optional)
    -- @return table: Array of behavior entries sorted by display_name
    function SystemPrompts.getSortedBehaviors(custom_behaviors)
        local all = SystemPrompts.getAllBehaviors(custom_behaviors)
        local sorted = {}

        for _, behavior in pairs(all) do
            table.insert(sorted, behavior)
        end

        table.sort(sorted, function(a, b)
            -- Regular built-ins first, then folders, then UI, then specialized at the end
            local function get_order(item)
                if item.specialized then
                    return 4  -- Specialized always at the end
                elseif item.source == "builtin" then
                    return 1
                elseif item.source == "folder" then
                    return 2
                else  -- ui
                    return 3
                end
            end
            local order_a, order_b = get_order(a), get_order(b)
            if order_a ~= order_b then
                return order_a < order_b
            end
            return (a.display_name or a.name) < (b.display_name or b.name)
        end)

        return sorted
    end

    -- Get a specific behavior by ID
    -- @param id: Behavior ID to look up
    -- @param custom_behaviors: Array of UI-created behaviors from settings (optional)
    -- @return table or nil: Behavior entry or nil if not found
    function SystemPrompts.getBehaviorById(id, custom_behaviors)
        if not id then return nil end

        -- Check all file-based behaviors (builtin + user folder)
        local file_behaviors = getAllFileBehaviors()
        if file_behaviors[id] then
            local behavior = file_behaviors[id]
            local display_suffix = behavior.source == "builtin" and "" or " (file)"
            return {
                id = id,
                name = behavior.name,
                text = behavior.text,
                source = behavior.source,
                display_name = behavior.name .. display_suffix,
                external = behavior.source ~= "builtin",
                metadata = behavior.metadata,  -- Source, Notes, Date from file comments
                specialized = behavior.source == "builtin" and SPECIALIZED_BEHAVIORS[id] or nil,
            }
        end

        -- Check UI-created behaviors
        if custom_behaviors and type(custom_behaviors) == "table" then
            for _, behavior in ipairs(custom_behaviors) do
                if behavior.id == id then
                    return {
                        id = behavior.id,
                        name = behavior.name or behavior.id,
                        text = behavior.text,
                        source = "ui",
                        display_name = (behavior.name or behavior.id) .. " (custom)",
                    }
                end
            end
        end

        return nil
    end
end
