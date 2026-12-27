local session = ...
local top = session.top
local write = session.write
local tap = session.tap
local book_title = session.book_title
local author = session.author
local Browser = session.Browser
local first_book = session.first_book
local second_book = session.second_book
local title = session.title
local question = session.question
local paragraph = session.paragraph
local answer = session.answer
local draft = session.draft
local timestamp = session.timestamp
local id = session.id
local other_id = session.other_id
local history = session.history
local previous_path = session.previous_path
local record = session.record
local shot = session.shot
local letViewerScroll = session.letViewerScroll
local choose = session.choose
local selectSession = session.selectSession

return function(reader)
    G_reader_settings:saveSetting("chat_storage_version", 2)
    write(second_book, "Another book with independent chat history.")
    write(previous_path, "Existing standalone export\n")
    assert(history:saveChatToDocSettings(reader, {
        id = id, document_path = first_book, title = title, book_title = book_title, book_author = author,
        timestamp = timestamp, model = "fixture-model", tags = { "harbour", "local" },
        original_highlighted_text = "Chart from the original book.",
        metadata = { original_highlighted_text = "Chart from the original book." },
        messages = { { role = "user", content = question }, { role = "assistant", content = answer } },
    }))
    assert(history:saveChatToDocSettings(nil, {
        id = other_id, document_path = second_book, title = "Other history", book_title = "Other Book",
        timestamp = timestamp, messages = { { role = "assistant", content = "Unrelated answer." } },
    }))

    selectSession(reader, first_book)
    shot("entry")
    record("entry-title", title)
    choose(Browser.current_options_dialog, "Continue Chat")
    local viewer = assert(Browser.current_chat_viewer, "History did not reload the saved conversation")
    assert(top() == viewer and viewer.configuration.document_path == first_book
        and viewer.text:find(paragraph, 1, true) and viewer.text:find("End of the local answer.", 1, true))
    letViewerScroll()
    record("loaded-book", book_title)
    tap(assert(viewer.button_table:getButtonById("ask_another_question")))
    local reply = assert(viewer._reply_dialog)
    reply:setInputText(draft, true)
    choose(reply, "Cancel")
    assert(viewer.reply_draft == draft)
    tap(assert(viewer.button_table:getButtonById("ask_another_question")))
    reply = assert(viewer._reply_dialog)
    assert(reply:getInputText() == draft)
    shot("draft")
    return viewer, reply
end
