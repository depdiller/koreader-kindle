local DebugUtils = require("koassistant_debug_utils")

local appendConfig = require("koassistant.storage.messages.debug_config")

-- Debug truncation settings for chat view (smaller than terminal for readability)
local DEBUG_MAX_CONTENT = 5000  -- Total chars to show in debug
local DEBUG_EDGE_SIZE = 2000   -- Chars to show from each end

--- Truncate long text for debug display
--- Uses shared DebugUtils for consistent truncation format across all contexts
--- @param text string The text to truncate
--- @return string Truncated text with notice, or original if short enough
local function truncateForDebug(text)
    return DebugUtils.truncate(text, DEBUG_MAX_CONTENT, DEBUG_EDGE_SIZE)
end

local function appendSystem(result, config)
    -- Determine header based on provider (Anthropic uses array format)
    local provider = config.provider or config.default_provider or "unknown"
    local header = (provider == "anthropic") and "● System Array:\n" or "● System Prompt:\n"
    table.insert(result, header)

    -- Handle unified format (v0.5.2+): { text, enable_caching, components }
    if config.system.text ~= nil then
        local cached = config.system.enable_caching and " [CACHED]" or ""

        -- Build component names list for the header
        local comp_names = {}
        local comps = config.system.components or {}
        if comps.behavior then table.insert(comp_names, "behavior") end
        if comps.domain then table.insert(comp_names, "domain") end
        if comps.language then table.insert(comp_names, "language") end

        if #comp_names > 0 then
            -- Show combined header like "behavior+domain+language [CACHED]:"
            local combined = table.concat(comp_names, "+")
            table.insert(result, string.format("  %s%s:\n", combined, cached))

            -- Show each component as sub-item
            if comps.behavior then
                local preview = comps.behavior:sub(1, 80):gsub("\n", " ")
                if #comps.behavior > 80 then preview = preview .. "..." end
                table.insert(result, string.format("    - behavior: %s\n", preview))
            end
            if comps.domain then
                local preview = comps.domain:sub(1, 80):gsub("\n", " ")
                if #comps.domain > 80 then preview = preview .. "..." end
                table.insert(result, string.format("    - domain: %s\n", preview))
            end
            if comps.language then
                local preview = comps.language:sub(1, 80):gsub("\n", " ")
                if #comps.language > 80 then preview = preview .. "..." end
                table.insert(result, string.format("    - language: %s\n", preview))
            end
        else
            -- Fallback: show combined text
            local preview = config.system.text or ""
            if #preview > 100 then
                preview = preview:sub(1, 100):gsub("\n", " ") .. "..."
            else
                preview = preview:gsub("\n", " ")
            end
            table.insert(result, string.format("  text%s: %s\n", cached, preview))
        end
    -- Legacy array format (for backwards compatibility)
    elseif #config.system > 0 then
        for _, block in ipairs(config.system) do
            local label = block.label or "unknown"
            local cached_flag = block.cache_control and " [CACHED]" or ""
            local preview = block.text or ""
            if #preview > 100 then
                preview = preview:sub(1, 100):gsub("\n", " ") .. "..."
            else
                preview = preview:gsub("\n", " ")
            end
            table.insert(result, string.format("  %s%s: %s\n", label, cached_flag, preview))
        end
    else
        table.insert(result, "  (empty)\n")
    end
    table.insert(result, "\n")
end

return function(result, self, config)
    local display_level = config.features.debug_display_level or "names"

    table.insert(result, "--- Debug Info ---\n\n")

    -- Show system config info based on display level
    if display_level == "names" or display_level == "full" then
        appendConfig(result, self, config)
    end
    if display_level == "full" and config.system then
        appendSystem(result, config)
    end

    -- Show messages (always, but label based on level)
    if display_level ~= "minimal" then
        table.insert(result, "● Messages:\n")
    end

    -- Find the last user message (current query)
    local last_user_index = #self.messages
    for i = #self.messages, 1, -1 do
        if self.messages[i].role == self.ROLES.USER then
            last_user_index = i
            break
        end
    end

    -- Show all messages up to and including the last user message
    for i = 1, last_user_index do
        local msg = self.messages[i]
        local role_text = msg.role:gsub("^%l", string.upper)
        local context_tag = msg.is_context and " [Initial]" or ""
        local prefix = ""
        if msg.role == self.ROLES.USER then
            prefix = "▶ "
        elseif msg.role == self.ROLES.ASSISTANT then
            prefix = "◉ "
        else
            prefix = "● "  -- For system messages
        end
        table.insert(result, prefix .. role_text .. context_tag .. ": " .. truncateForDebug(msg.content) .. "\n\n")
    end
    table.insert(result, "------------------\n\n")
end
