local ActionServiceModule = require("action_service")
local _ = require("koassistant_gettext")
local getAllPrompts = require("koassistant.dialogs.prompts").list
local inputAction = require("koassistant.dialogs.input_action")
local logger = require("logger")

return function(session, input_context, has_open_book, exclude_action_flags)
    local configuration, plugin = session.configuration, session.plugin
    local function executeInputAction(action, id)
        inputAction(session, action, id)
    end
    -- Action buttons (collected separately, then arranged in rows of 2)
    local action_buttons = {}
    local prompts, prompt_keys
    -- Use per-context ordering for non-general contexts
    local action_service = plugin and plugin.action_service
    if input_context ~= "general" and action_service then
        local ordered_actions = action_service:getInputActionObjects(input_context)
        prompts = {}
        prompt_keys = {}
        for _idx, action in ipairs(ordered_actions) do
            local key = action.id or ("prompt_" .. #prompt_keys + 1)
            prompts[key] = action
            table.insert(prompt_keys, key)
        end
        logger.info("buildInputDialogButtons: Got " .. #prompt_keys .. " prompts from input context: " .. input_context)
    else
        prompts, prompt_keys = getAllPrompts(configuration, plugin)
        logger.info("buildInputDialogButtons: Got " .. #prompt_keys .. " prompts from getAllPrompts")
    end
    for _idx, custom_prompt_type in ipairs(prompt_keys) do
        local prompt = prompts[custom_prompt_type]
        if prompt and prompt.text then
            -- Skip actions with excluded flags (e.g., from X-Ray browser "Chat about this")
            local exclude_flags = exclude_action_flags
            local excluded = false
            if exclude_flags then
                for _idx2, flag in ipairs(exclude_flags) do
                    if prompt[flag] then excluded = true; break end
                end
            end
            if excluded then
                logger.info("Skipping excluded prompt: " .. custom_prompt_type)
            else
                logger.info("Adding button for prompt: " .. custom_prompt_type .. " with text: " .. prompt.text)
                table.insert(action_buttons, {
                    text = ActionServiceModule.getActionDisplayText(prompt, (configuration or {}).features),
                    prompt_type = custom_prompt_type,
                    callback = function()
                        executeInputAction(prompt, custom_prompt_type)
                    end
                })
            end
        else
            logger.warn("Skipping prompt " .. custom_prompt_type .. " - missing or invalid")
        end
    end

    -- "Show More Actions…" — compute remaining actions and optionally show in-grid button
    if action_service then
        -- Compute "more actions": enabled actions eligible for this context but not in the favorites list
        local shown_set = {}
        for _idx2, key in ipairs(prompt_keys) do shown_set[key] = true end
        local more_actions = {}
        if input_context == "general" then
            local all_general = action_service:getAllActions("general", false, has_open_book)
            for _idx2, action in ipairs(all_general) do
                if action.id and not shown_set[action.id] and action.enabled then
                    table.insert(more_actions, action)
                end
            end
        else
            local eligible_ids = action_service:_getEligibleInputActionIds(input_context)
            for _idx2, id in ipairs(eligible_ids) do
                if not shown_set[id] then
                    local action = action_service:getAction(nil, id)
                    if action and action.enabled then
                        -- Apply exclude_action_flags filter
                        local excluded = false
                        if exclude_action_flags then
                            for _idx3, flag in ipairs(exclude_action_flags) do
                                if action[flag] then excluded = true; break end
                            end
                        end
                        if not excluded then
                            table.insert(more_actions, action)
                        end
                    end
                end
            end
        end

        if session.show_all or (#more_actions == 1 and input_context ~= "general") then
            -- A single extra action also fits inline without an expansion control.
            for _idx2, action in ipairs(more_actions) do
                table.insert(action_buttons, {
                    text = ActionServiceModule.getActionDisplayText(action, (configuration or {}).features),
                    prompt_type = action.id,
                    callback = function()
                        executeInputAction(action, action.id)
                    end
                })
            end
        elseif #more_actions > 0 and input_context ~= "general" then
            -- Collapsed: show in-grid button (non-general only; general uses gear menu toggle)
            table.insert(action_buttons, {
                text = _("Show More Actions…"),
                callback = function()
                    session.show_all = true
                    session.refresh()
                end,
            })
        end
    end
    return action_buttons
end
