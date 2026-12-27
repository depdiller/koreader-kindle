local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local ModelConstraints = require("model_constraints")

local Summary = {}

-- Helper: Get display text for reasoning config (handles both legacy and new format)
-- Works with both action prompts and edit state objects
function Summary:getReasoningDisplayText(obj)
    -- New format: reasoning_config
    if obj.reasoning_config ~= nil then
        if obj.reasoning_config == "off" then
            return _("Force OFF")
        elseif type(obj.reasoning_config) == "table" then
            -- Per-provider config
            local parts = {}
            if obj.reasoning_config.anthropic then
                if type(obj.reasoning_config.anthropic) == "table" then
                    if obj.reasoning_config.anthropic.effort then
                        table.insert(parts, "A:" .. obj.reasoning_config.anthropic.effort:sub(1,1):upper())
                    end
                    if obj.reasoning_config.anthropic.budget then
                        table.insert(parts, string.format("A:%d", obj.reasoning_config.anthropic.budget))
                    end
                end
            end
            if obj.reasoning_config.openai then
                if type(obj.reasoning_config.openai) == "table" and obj.reasoning_config.openai.effort then
                    table.insert(parts, "O:" .. obj.reasoning_config.openai.effort:sub(1,1):upper())
                end
            end
            if obj.reasoning_config.gemini then
                if type(obj.reasoning_config.gemini) == "table" then
                    if obj.reasoning_config.gemini.level then
                        table.insert(parts, "G:" .. obj.reasoning_config.gemini.level:sub(1,1):upper())
                    end
                    if obj.reasoning_config.gemini.budget then
                        table.insert(parts, "G:" .. obj.reasoning_config.gemini.budget:sub(1,1):upper())
                    end
                elseif obj.reasoning_config.gemini == false then
                    table.insert(parts, "G:OFF")
                end
            end
            -- Binary toggle providers
            local binary_providers = { { key = "zai", label = "Z" }, { key = "deepseek", label = "DS" }, { key = "sambanova", label = "SN" } }
            for _idx, p in ipairs(binary_providers) do
                local val = obj.reasoning_config[p.key]
                if val == true then
                    table.insert(parts, p.label .. ":ON")
                elseif val == false then
                    table.insert(parts, p.label .. ":OFF")
                end
            end
            -- Effort-based providers
            local effort_providers = {
                { key = "openrouter", label = "OR" }, { key = "groq", label = "GQ" },
                { key = "together", label = "TG" }, { key = "fireworks", label = "FW" },
                { key = "xai", label = "X" }, { key = "perplexity", label = "PX" },
            }
            for _idx, p in ipairs(effort_providers) do
                local val = obj.reasoning_config[p.key]
                if val == false then
                    table.insert(parts, p.label .. ":OFF")
                elseif type(val) == "table" and val.effort then
                    table.insert(parts, p.label .. ":" .. val.effort:sub(1,1):upper())
                elseif val == true then
                    table.insert(parts, p.label .. ":ON")
                end
            end
            if #parts > 0 then
                return table.concat(parts, ", ")
            end
            return _("Configured")
        end
    end

    -- Legacy format: extended_thinking
    if obj.extended_thinking == "on" then
        local budget = obj.thinking_budget or ModelConstraints.reasoning_defaults.anthropic.budget
        return T(_("On (%1 tokens)"), budget)
    elseif obj.extended_thinking == "off" then
        return _("Force OFF")
    end

    return _("Global")
end

-- Alias for backward compatibility (same function, different name)
function Summary:getStateReasoningDisplayText(state)
    return self:getReasoningDisplayText(state)
end

return Summary
