-- Normalize the unified system prompt and strip non-API fields from legacy blocks.
local Blocks = {}

function Blocks:createBlock(text)
    return { type = "text", text = text }
end

function Blocks:createCachedBlock(text)
    local block = Blocks:createBlock(text)
    block.cache_control = { type = "ephemeral" }
    return block
end

function Blocks:buildSystemFromLegacy(system_text, enable_caching)
    if not system_text or system_text == "" then return nil end
    if enable_caching == false then return { Blocks:createBlock(system_text) } end
    return { Blocks:createCachedBlock(system_text) }
end

function Blocks.system(system)
    if not system then return end
    if system.text and system.text ~= "" then
        return Blocks:buildSystemFromLegacy(system.text, not not system.enable_caching)
    end
    if #system == 0 then return end
    local cleaned = {}
    for _, block in ipairs(system) do
        local copy = { type = block.type, text = block.text }
        if block.cache_control then copy.cache_control = block.cache_control end
        table.insert(cleaned, copy)
    end
    return cleaned
end

return Blocks
