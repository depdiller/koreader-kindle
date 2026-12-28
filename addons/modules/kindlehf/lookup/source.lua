local Source = {}

-- A PDF selection can move in place. Keep scalar coordinates as well as
-- the native position identity. EPUB positions are immutable XPointers.
local function endpoint(pos)
    if type(pos) ~= "table" then return function(value) return value == pos end end
    local page, x, y = pos.page, pos.x, pos.y
    return function(value)
        return value == pos and pos.page == page and pos.x == x and pos.y == y
    end
end

function Source.snapshot(selection)
    local first, last = endpoint(selection.pos0), endpoint(selection.pos1)
    local text = selection.text
    return function(range)
        return range and text == range.text and first(range.pos0) and last(range.pos1)
    end
end

function Source.dictionaryWord(query, selected_text)
    if selected_text then
        local word = selected_text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
        if word ~= "" then return word end
    end
    return query
end

function Source.dictionarySelection(owner, document, highlight, selection, current)
    if owner and owner == current and document and owner.document == document
            and highlight and selection and highlight == owner.highlight and highlight.selected_text == selection then
        return selection
    end
end

-- A nested lookup changes the article, but keeps the original book word.
function Source.dictionaryDefinition(context, query, lookup_word, article)
    local entry = context and context.entry
    local word = entry and entry.word or query
    local definition_word = article and article.word or lookup_word or query
    return word, entry, definition_word
end

function Source.translationWord(word)
    if word ~= "" and not word:find("%s") and not word:match("^[%p%d]+$") then return word end
end

function Source.translationContext(text, cleaned, reader, from_highlight, index)
    local highlight = from_highlight and reader and reader.highlight
    return {
        original = text,
        word = Source.translationWord(cleaned),
        reader = reader,
        document = reader and reader.document,
        from_book = from_highlight or index ~= nil,
        selection = highlight and highlight.selected_text,
        annotation_index = index,
        annotation = index and reader and reader.annotation.annotations[index],
    }
end

function Source.liveReader(context, current)
    if current and current == context.reader and current.document == context.document then
        return current
    end
end

function Source.activeHighlight(context, reader)
    local highlight = context.selection and reader and reader.highlight
    if highlight and highlight.selected_text == context.selection then
        return highlight
    end
end

function Source.resultSelection(context, reader)
    local selection = context.selection
    if selection and selection.pos0 and selection.pos1
            and (Source.activeHighlight(context, reader) or (reader and context.detached_selection)) then
        return selection
    end
end

function Source.annotationIndex(context, reader)
    local index = context.annotation_index
    if reader and index and context.annotation
            and reader.annotation.annotations[index] == context.annotation then
        return index
    end
end

-- An invalidated annotation must not silently turn into a new book note.
function Source.noteTarget(context, reader)
    if context.annotation_index then return Source.annotationIndex(context, reader) end
    return nil, Source.resultSelection(context, reader)
end

function Source.vocabularySelection(context, reader)
    return Source.resultSelection(context, reader) or (Source.annotationIndex(context, reader) and context.annotation)
end

return Source
