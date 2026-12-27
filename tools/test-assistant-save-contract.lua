-- Manual save and autosave share one history. Preserve identity, title and flags on updates.
local newWriter = dofile("addons/plugins/koassistant.koplugin/koassistant_chat_save.lua")
local store, ui, config = {}, {}, { features = {}, system = { text = "summary" } }
local messages = { { role = "assistant", content = "result" } }
local history = {
    getMessages = function() return messages end, getModel = function() return "test" end,
    domain = "literature", used_cache = true, cached_progress = 37, book_text_truncated = true,
}
local write = newWriter(store, ui, history, {
    highlight = "quote", book = { title = "Book", author = "Author" }, launch = { file = "A.epub" },
})
local previous, generated, saved = nil, 0, {}
function store:useDocSettingsStorage() return true end
function store:generateChatId()
    generated = generated + 1
    return "new"
end
function store:getChatById(path, id)
    assert(path == "A.epub" and id == "new")
    return previous
end
function store:saveChatToDocSettings(reader, data)
    assert(reader == ui and data.document_path == "A.epub" and data.id == "new")
    saved[#saved + 1] = data
    return data.id
end
local save = store.saveChatToDocSettings
for _, failure in ipairs({ function() return false end, function() error("write failed") end }) do
    store.saveChatToDocSettings = failure
    local ok, id = pcall(write, "A.epub", config, "Suggested", "Manual")
    assert(not ok or not id)
    assert(not history.chat_id and not history.saved_document_path and not config.features.chat_saved)
end
store.saveChatToDocSettings = save
assert(write("A.epub", config, "Suggested", "Manual") == "new")
assert(history.chat_id == "new" and history.saved_document_path == "A.epub" and config.features.chat_saved)
local first = saved[1]
assert(first.title == "Manual" and first.messages == messages and first.model == "test")
assert(first.book_title == "Book" and first.book_author == "Author" and first.original_highlighted_text == "quote")
assert(first.launch_context.file == "A.epub" and first.domain == "literature" and first.system_metadata == config.system)
assert(first.used_cache and first.cached_progress == 37 and first.book_text_truncated)

previous = { title = "Edited", starred = true, tags = { "reader" } }
assert(write("A.epub", config, "New suggestion") == "new")
assert(generated == 3 and #saved == 2 and saved[2].metadata.id == "new")
assert(saved[2].title == "Edited" and saved[2].tags[1] == "reader" and saved[2].starred)
previous.starred = false
assert(write("A.epub", config, "Latest") == "new" and saved[3].starred == false)
print("KOAssistant manual save, metadata, retry and follow-up update passed")
