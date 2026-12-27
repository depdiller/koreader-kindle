-- One editor survives rotation. A send belongs to one attempt, document and answer slot.
local Compose = {}

function Compose.source(ui, path, reader)
    local owner = reader()
    local document = ui and ui.document
    local file = document and document.file
    local function valid()
        if ui and ui.document ~= document then return false end
        if document and (document.file ~= file or reader() ~= owner) then return false end
        return not document or not owner or owner == ui
    end
    return {
        valid = valid,
        path = (not document or (file == path and owner == ui)) and path or nil,
    }
end

-- Preserve the storage order used by ordinary Send, including file manager chats.
local function defaultPath(document_path, features)
    return document_path
        or (features.is_general_context and "__GENERAL_CHATS__")
        or (features.is_multi_book_context and "__MULTI_BOOK_CHATS__")
        or nil
end

function Compose.autoPath(document_path, features)
    if features.storage_key == "__SKIP__" then return false end
    return features.storage_key or defaultPath(document_path, features)
end

function Compose.begin(state, focused, current, shown, features)
    local source = state.source
    local attempt = {}
    state.pending = attempt
    local function live()
        return source.valid() and (not focused or (state.dialog and shown(state.dialog)))
    end

    function attempt.ready()
        if state.pending ~= attempt then return false end
        if live() and current() then return true end
        state.pending = nil
        return false
    end

    function attempt.finish(success, answer)
        if state.pending ~= attempt then return end
        state.pending = nil
        if not live() then return end
        local complete = success and answer and answer ~= ""
        if current() then return complete and "show" or "error" end
        -- A later draft owns the screen. Keep the original destination and
        -- reject a redirected key, an absent destination or an explicit opt-out.
        local path = Compose.autoPath(source.path, features)
        if complete and features.auto_save_all_chats and path and path == defaultPath(source.path, features) then
            return "save"
        end
    end

    function attempt.retry()
        if state.pending or not live() or not current() then return end
        return state.dialog
    end

    return attempt
end

-- Preserve the exact request text and the sources used to label excerpts in the viewer.
function Compose.addQuestion(history, features, question, selection, book, prefix)
    local parts, sources = {}, {}
    local function source(kind, text)
        if not prefix and not features._no_context_available and text ~= "" then
            sources[#sources + 1] = { kind = kind, text = text }
        end
    end
    if selection and selection ~= "" then history.source_highlight = selection end
    local author = book and book.author
    local by = author and author ~= "" and (" by " .. author) or ""
    if features.is_book_context then
        parts[#parts + 1] = "[Context]"
        if book then
            parts[#parts + 1] = string.format('Book: "%s"%s', book.title or "Unknown", by)
        elseif selection then
            parts[#parts + 1] = selection
        end
        parts[#parts + 1] = ""
    elseif not features.is_general_context and selection then
        parts[#parts + 1] = "[Context]"
        if book and book.title then
            parts[#parts + 1] = string.format('From "%s"%s', book.title, by)
            parts[#parts + 1] = ""
        end
        if prefix then
            parts[#parts + 1] = prefix
            parts[#parts + 1] = ""
        end
        parts[#parts + 1] = "Selected text:"
        parts[#parts + 1] = '"' .. selection .. '"'
        source("selection", selection)
        parts[#parts + 1] = ""
    end
    local nearby = features._compose_nearby_text
    if features._compose_include_nearby and nearby then
        parts[#parts + 1] = "Nearby text:"
        parts[#parts + 1] = nearby
        source("nearby", nearby)
        parts[#parts + 1] = ""
    end
    local has_question = question and question ~= ""
    if has_question then
        history.source_input = question
        parts[#parts + 1] = "[User Question]"
        parts[#parts + 1] = question
    end
    history:addUserMessage(table.concat(parts, "\n"), not has_question, has_question and question or nil, sources)
end

return Compose
