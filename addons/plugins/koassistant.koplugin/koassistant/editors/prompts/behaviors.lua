local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local SystemPrompts = require("prompts/system_prompts")

local Behaviors = {}

-- Helper: Get built-in behavior options for action editing
-- Returns array of { id, text, desc } for radio button display
function Behaviors.options()
    local options = {}
    local builtin_behaviors = SystemPrompts.getSortedBehaviors(nil)  -- Only built-ins, no custom

    for _idx,behavior in ipairs(builtin_behaviors) do
        if behavior.source == "builtin" then
            -- Estimate tokens from text length (rough: chars/4)
            local tokens = behavior.text and math.floor(#behavior.text / 4) or 0
            table.insert(options, {
                id = behavior.id,
                text = behavior.name,
                desc = T(_("~%1 tokens"), tokens),
            })
        end
    end

    return options
end

-- Helper: Check if a behavior_variant is a known built-in
function Behaviors.isBuiltin(variant)
    if not variant then return false end
    local behavior = SystemPrompts.getBehaviorById(variant, nil)
    return behavior and behavior.source == "builtin"
end

return Behaviors
