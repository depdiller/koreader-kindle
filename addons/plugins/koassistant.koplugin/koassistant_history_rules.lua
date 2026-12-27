local function getLastAnswer(messages)
    for i = #messages, 1, -1 do
        local message = messages[i]
        if message.role == "assistant" and message.content and message.content ~= "" then
            for j = i - 1, 1, -1 do
                local prompt = messages[j]
                if prompt.role == "user" and not prompt.is_context then
                    return message.content, prompt.content or ""
                end
            end
            return message.content, ""
        end
    end
end

local function findPin(answer, pins)
    for _, pin in ipairs(pins) do
        if pin.result == answer or pin.result == answer .. "\n" then return true, pin.id end
    end
    return false
end

local function availableTags(tags, all_tags)
    local current, available = {}, {}
    for _, tag in ipairs(tags) do current[tag] = true end
    for _, tag in ipairs(all_tags) do
        if not current[tag] then
            available[#available + 1] = tag
            if #available == 5 then break end
        end
    end
    return available
end

local function normalizeTag(text)
    return text:match("^%s*#?%s*(.-)%s*$")
end

local function importLegacy(existing, legacy_chats, copyFields, equal)
    local chats = copyFields(existing)
    for _, chat in ipairs(legacy_chats) do
        -- A retry can see chats from a completed batch. Preserve any different
        -- chat that already owns this ID and reuse a previous collision slot.
        local candidate = chat
        if chats[chat.id] and not equal(chats[chat.id], chat) then
            candidate = copyFields(chat)
            local suffix = 1
            repeat
                candidate.id = chat.id .. "_v1_" .. suffix
                suffix = suffix + 1
            until not chats[candidate.id] or equal(chats[candidate.id], candidate)
        end
        chats[candidate.id] = candidate
    end
    return chats
end

return {
    importLegacy = importLegacy,
    lastAnswer = getLastAnswer,
    findPin = findPin,
    availableTags = availableTags,
    normalizeTag = normalizeTag,
}
