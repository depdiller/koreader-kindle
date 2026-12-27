-- Send A through the actual editor. B may take the screen before A completes or
-- between A's completion and its scheduled save. The destination still belongs to A.
return function(f)
    local store, saves, globals = f.store, f.saves, f.globals
    local files = {}
    local books = { { title = "Book 1", file = "One.epub" }, { title = "Book 2", file = "Two.epub" } }
    local sources = {
        { name = "reader", owner = f.reader, text = "passage", path = "A.epub", method = "document" },
        { name = "general", owner = f.reader, path = "__GENERAL_CHATS__", method = "general" },
        { name = "comparison", owner = files, text = "Compare two books",
          path = "__MULTI_BOOK_CHATS__", method = "multi" },
        { name = "library", owner = files, text = "Title: Library book.",
          path = "Library.epub", method = "document" },
    }

    -- The v1 spy is shared with the rest of the Send tests. In v2, record the
    -- method as well as the storage key to catch misrouted global collections.
    local function record(method, data)
        saves[#saves + 1] = {
            method = method, path = data.document_path, title = data.title,
            messages = data.messages, metadata = data.metadata,
        }
        return data.id
    end
    function store:generateChatId() return "v2-" .. (#saves + 1) end
    function store:saveChatToDocSettings(_, data) return record("document", data) end
    function store:saveGeneralChat(data) return record("general", data) end
    function store:saveMultiBookChat(data) return record("multi", data) end

    local function exercise(source, version, order)
        local label = source.name .. " v" .. version .. " " .. order
        globals.ActiveChatViewer = nil
        f.plugin.ui = source.owner
        f.reader_class.instance = source.owner == f.reader and f.reader or nil
        f.files_class.instance = source.owner == files and files or nil
        local features = { auto_save_all_chats = true, _hide_artifacts = true }
        if source.name == "general" then
            features.is_general_context = true
        elseif source.name == "comparison" then
            features.is_multi_book_context, features.books_info = true, books
        elseif source.name == "library" then
            features.is_book_context = true
            features.book_metadata = { title = "Library book", file = source.path }
        end
        local before = #saves
        local a = f.send(f.show(source.owner, source.text, { features = features }, nil, f.plugin, nil, "Question A"))
        if order == "before draft" then a.done(true, "Answer A") end
        local draft = f.show(source.owner, nil, {
            features = { is_general_context = true, auto_save_all_chats = false },
        }, nil, f.plugin, nil, "Question B")
        if order == "after B" then f.send(draft).done(true, "Answer B") end
        local viewer = globals.ActiveChatViewer
        if order ~= "before draft" then a.done(true, "Answer A") end
        f.tick()
        a.done(true, "duplicate A")
        f.tick()

        assert(#saves == before + 1, label .. " expected one save, got " .. (#saves - before))
        local saved = saves[before + 1]
        assert(saved.path == source.path and saved.title == "Question A", label .. " wrong destination or title")
        if version == 2 then
            assert(saved.method == source.method, label .. " wrong storage method")
        else
            assert(saved.history and not saved.method, label .. " skipped legacy storage")
        end
        local messages = saved.messages or saved.history:getMessages()
        assert(#messages == 2 and messages[1].question == "Question A" and messages[2].content == "Answer A", label)
        if source.name == "comparison" then
            local saved_books = assert(saved.metadata.books_info, label)
            assert(#saved_books == 2 and saved_books[2].file == books[2].file, label)
        elseif source.name == "library" then
            assert(saved.metadata.book_title == "Library book", label)
        end
        assert(globals.ActiveChatViewer == viewer, label .. " A took the screen back")
        if order == "after B" then
            assert(viewer.visible and viewer.text == "Answer B" and not viewer.configuration.features.chat_saved, label)
        else
            assert(draft.visible and f.plugin.current_input_dialog == draft and draft.input == "Question B", label)
            f.ui:close(draft)
        end
        if viewer then f.ui:close(viewer) end
    end

    for version = 1, 2 do
        function store:useDocSettingsStorage() return version == 2 end
        for _, source in ipairs(sources) do
            for _, order in ipairs({ "before draft", "after draft", "after B" }) do
                exercise(source, version, order)
            end
        end
    end
    -- Opening a book after a library request must not place the old result over it.
    globals.ActiveChatViewer = nil
    f.reader_class.instance = nil
    local before = #saves
    local pending = f.send(f.show(files, "Library", { features = {
        auto_save_all_chats = true, is_book_context = true, _hide_artifacts = true,
        book_metadata = { title = "Library", file = "Library.epub" },
    } }, nil, f.plugin, nil, "Question"))
    f.reader_class.instance = f.reader
    pending.done(true, "Library answer")
    f.tick()
    assert(not globals.ActiveChatViewer, "Library answer replaced the newly opened book")
    assert(#saves == before + 1 and saves[#saves].path == "Library.epub")
end
