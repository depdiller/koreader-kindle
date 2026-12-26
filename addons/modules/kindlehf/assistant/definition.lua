local Definition = {}

-- A nested lookup changes the query but keeps the original book selection.
function Definition.word(entry, query)
    local word = entry and entry.word or query
    if word and word:find("%S") then return word end
end

function Definition.kind(translation_view, definition_view, action)
    if translation_view or (action and action.translate_view) then return "ai_translation" end
    if definition_view or (action and (action.compact_view or action.dictionary_view or action.minimal_buttons)) then
        return "ai"
    end
    return "koassistant"
end

return Definition
