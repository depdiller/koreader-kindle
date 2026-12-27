local fixture = ...
local DataStorage = require("datastorage")
local SQ3 = require("lua-ljsqlite3/init")

local function pendingPageRequest(view)
    return view.requests and view.requests.pending or view.page_request
end

local function reviewState(widget)
    -- Base and candidate use the same test and keep the same observable session state.
    return widget._review or {
        queue = widget.review_queue, index = widget.review_index, revealed = widget.review_revealed,
        item = widget.review_item, stats = widget.review_stats, status = widget._review_status,
    }
end

local function vocabularyRow(word)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    -- The single-card release stores only the nine columns used by the boundary probe.
    local metadata = fixture.single_card
        and "" or ", vocabulary.id, vocabulary.definition_kind, vocabulary.definition_word"
    local query = db:prepare([[
        SELECT vocabulary.word, title.name, vocabulary.note,
            vocabulary.prev_context, vocabulary.next_context, vocabulary.highlight,
            vocabulary.source, vocabulary.due_time, vocabulary.review_count]] .. metadata .. [[
        FROM vocabulary LEFT JOIN title ON vocabulary.title_id = title.id
        WHERE vocabulary.word = ?
    ]])
    query:bind(word)
    local row = query:step()
    query:close()
    db:close()
    return row
end

return {
    pendingPageRequest = pendingPageRequest,
    reviewState = reviewState,
    vocabularyRow = vocabularyRow,
}
