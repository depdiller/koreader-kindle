local function nonblank(value)
    return type(value) == "string" and value:gsub("\194\160", ""):find("%S") ~= nil
end

local function validateSource(source)
    local position = source[3]
    local has_position = nonblank(position)
        or (type(position) == "number" and position >= 1 and position % 1 == 0)
    if nonblank(source[1]) and nonblank(source[2]) and has_position and nonblank(source[4])
            and type(source[5]) == "string" and type(source[6]) == "string" then
        return source
    end
end

local definition_kinds = {
    dictionary = true, ai = true, translate = true, ai_translation = true, koassistant = true,
}

local function definitionOrigin(entry)
    local kind = entry.definition_kind
    if definition_kinds[kind] then
        return kind, nonblank(entry.definition_word) and entry.definition_word or nil
    end
end

local initial_review_delay = 300

local function sameContent(first, second)
    return first.word == second.word and first.note == second.note and first.source == second.source
        and first.book_title == second.book_title and first.prev_context == second.prev_context
        and first.next_context == second.next_context and first.highlight == second.highlight
        and first.definition_kind == second.definition_kind and first.definition_word == second.definition_word
end

return {
    nonblank = nonblank,
    validateSource = validateSource,
    definitionOrigin = definitionOrigin,
    initial_review_delay = initial_review_delay,
    sameContent = sameContent,
}
