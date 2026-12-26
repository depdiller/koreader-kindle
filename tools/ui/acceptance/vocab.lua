local Device = require("device")
local DataStorage = require("datastorage")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function await(test, description)
    coroutine.yield(test, description)
end

local function gesture(name, point, direction)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, direction = direction, time = time.now() }))
    UIManager:forceRePaint()
end

local function center(box)
    return Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
end

local function tap(button)
    UIManager:forceRePaint()
    gesture("tap", center(button.dimen))
end

local function reviewAction(widget, label)
    for _, row in ipairs(widget.layout) do
        for _, button in ipairs(row) do
            if button.text == label or button.action_label == label then return button end
        end
    end
end

local function state(view)
    local review = view._review or {
        queue = view.review_queue, index = view.review_index,
        item = view.review_item, revealed = view.review_revealed, stats = view.review_stats,
    }
    return {
        id = review.item and review.item.id, queue = review.queue, index = review.index, word = review.item and review.item.word or "",
        note = review.item and review.item.note or "", revealed = review.revealed == true,
        total = review.stats.total, correct = review.stats.correct,
    }
end

local function identical(a, b)
    if a.id ~= b.id or a.index ~= b.index or a.word ~= b.word or a.note ~= b.note or a.revealed ~= b.revealed
            or a.total ~= b.total or a.correct ~= b.correct or #a.queue ~= #b.queue then return false end
    for i, word in ipairs(a.queue) do
        if word ~= b.queue[i] then return false end
    end
    return true
end

local function withDatabase(action)
    local conn = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local ok, err = pcall(action, conn)
    conn:close()
    assert(ok, err)
end

local function exec(sql)
    withDatabase(function(conn) conn:exec(sql) end)
end

local function trigger(sql)
    withDatabase(function(conn)
        local stmt = conn:prepare(sql)
        stmt:step()
        stmt:close()
    end)
end



local BD = require("ui/bidi")
local notes = require("vocab_notes")
local screen = Device.screen
local capture = "vocabulary.capture/compare-save-and-conflict"
local cards = "vocabulary.card/card-menu-format-editor-and-remove"
local filter = "vocabulary.words/search-and-book-filter"
local passage = "vocabulary.source-and-passage/source-details-and-book-page"
local ratings = "vocabulary.review/ratings-and-retry"

local function override(object, key, replacement, run)
    local original = rawget(object, key)
    object[key] = replacement
    local ok, err = xpcall(run, debug.traceback)
    object[key] = original
    assert(ok, err)
end

local function geometry(button)
    local d = assert(button.dimen)
    assert(d.w > 0 and d.h > 0 and d.x >= 0 and d.y >= 0
        and d.x + d.w <= screen:getWidth() and d.y + d.h <= screen:getHeight())
    return table.concat({d.x, d.y, d.w, d.h}, ",")
end

local function buttons(a, b)
    UIManager:forceRePaint()
    assert(a.dimen:notIntersectWith(b.dimen))
    return geometry(a) .. "/" .. geometry(b)
end

local function find(dialog, label)
    for _, row in ipairs((dialog.button_table or dialog.buttontable).buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing " .. label)
end

local function input(title)
    for w in UIManager:topdown_widgets_iter() do
        if w.title == title and w.getInputText then return w end
    end
    error("Missing editor " .. title)
end

local function notice(probe, surface, label, expected)
    for w in UIManager:topdown_widgets_iter() do
        if w.toast and w.text == expected then
            probe(surface, label, w.text)
            UIManager:close(w)
            return
        end
    end
    error("Missing notification " .. expected .. ", top = " .. tostring(top().text))
end

local function reject(event)
    trigger("CREATE TRIGGER reject " .. event .. " BEGIN SELECT RAISE(ABORT, 'fixture'); END")
end

local function edit(probe, parent, label)
    local card = top()
    assert(card.title == "Reader" and card.item.note ~= "")
    UIManager:forceRePaint()
    probe(cards, label .. "-details", geometry(card.frame))
    tap(card.titlebar.left_button)
    local menu = top()
    local font = assert(menu:getButtonById("font_size"))
    probe(cards, label .. "-format", geometry(font))
    tap(font)
    local size = top()
    assert(getmetatable(size) == require("ui/widget/spinwidget"))
    probe(cards, label .. "-size", tostring(size.value))
    UIManager:close(size)
    tap(find(card, "Edit definition"))
    local editor = input("Definition")
    local save = editor.button_table:getButtonById("save_definition")
    local cancel = editor.button_table:getButtonById("close")
    assert(editor:isKeyboardVisible() and editor:getInputText() == card.item.note)
    probe(cards, label .. "-keyboard", buttons(cancel, save))
    editor:setInputText("")
    tap(save)
    assert(UIManager:isWidgetShown(editor) and editor:getInputText() == "")
    probe(cards, label .. "-empty", buttons(cancel, save))
    editor:setInputText("Draft\nsecond line")
    reject("BEFORE UPDATE ON vocabulary")
    tap(save)
    exec("DROP TRIGGER reject")
    assert(editor:getInputText() == "Draft\nsecond line")
    notice(probe, cards, label .. "-error", "Unable to save the definition.")
    editor:onCloseKeyboard()
    assert(not editor:isKeyboardVisible())
    probe(cards, label .. "-draft", buttons(cancel, save))
    tap(cancel)
    assert(top() == card and not UIManager:isWidgetShown(editor))
    tap(find(card, "Edit definition"))
    editor = input("Definition")
    editor:setInputText(string.rep("An edited definition with a second line.\n", 25))
    save = editor.button_table:getButtonById("save_definition")
    cancel = editor.button_table:getButtonById("close")
    probe(cards, label .. "-multiline", buttons(cancel, save))
    local updated = editor:getInputText()
    tap(save)
    notice(probe, cards, label .. "-saved", "Definition saved to Vocabulary.")
    local previous = card.item
    card = top()
    assert(card.item.id == previous.id and card.item.note == updated
        and card.item.source == previous.source and card.item.due_time == previous.due_time)
    probe(cards, label .. "-reopened", geometry(card.frame))
    exec("UPDATE vocabulary SET note='Original definition'")
    card:onShowMenu()
    tap(find(top(), "Delete"))
    local confirm = top()
    assert(confirm.text == "Delete this Vocabulary card?")
    probe(cards, label .. "-confirm", confirm.text)
    UIManager:close(confirm)
    card:onClose()
    assert(top() == parent)
end

local function compare(probe, label, failure, button)
    local owner = top()
    override(notes, "getCards", function() return nil, "injected read failure" end, function() tap(button) end)
    notice(probe, capture, label .. "-read", label == "dictionary-full" and failure or "Unable to read Vocabulary.")
    assert(top() == owner)
    override(package.loaded, "vocab_compare", function() return false end, function() tap(button) end)
    notice(probe, capture, label .. "-open", "Unable to open the saved cards for Reader.")
    assert(top() == owner)
    tap(button)
    local dialog = top()
    local add = assert(dialog.button_table:getButtonById("add_new_card"))
    local replace = assert(dialog.button_table:getButtonById("replace_card"))
    assert(add.enabled and replace.enabled)
    probe(capture, label .. "-compare", buttons(add, replace))
    for _, operation in ipairs({{"INSERT", add}, {"UPDATE", replace}}) do
        reject("BEFORE " .. operation[1] .. " ON vocabulary")
        tap(operation[2])
        exec("DROP TRIGGER reject")
        assert(UIManager:isWidgetShown(dialog) and #notes.getCards("Reader") == 1)
        notice(probe, capture, label .. "-" .. operation[1]:lower(), failure)
    end
    local old = dialog.item.note
    assert(old == "Original definition")
    exec("UPDATE vocabulary SET note='Concurrent edit'")
    tap(replace)
    assert(not UIManager:isWidgetShown(dialog) and notes.getCards("Reader")[1].note == "Concurrent edit")
    notice(probe, capture, label .. "-conflict", "This Vocabulary card changed. Reopen it before editing.")
    exec("UPDATE vocabulary SET note='" .. old:gsub("'", "''") .. "'")
end

local function selectText(text)
    UIManager:forceRePaint()
    local x, y = text:_getXYForCharPos(3)
    local p = Geom:new{ x = text.dimen.x + x + 1, y = text.dimen.y + y + 3 }
    gesture("hold", p)
    gesture("hold_release", p)
end

local function captureCases(reader, point, probe)
    reader.doc_props.title, reader.doc_props.authors = "Vocabulary Test Book", "Test Author"
    gesture("hold", point)
    local selection = assert(reader.highlight.selected_text)
    assert(selection.text == "Reader", selection.text)
    local entry = notes.capture("Reader", "Original definition", reader, selection)
    entry.prev_context, entry.next_context = "Before ", " after"
    assert(entry.source and notes.saveDefinition(entry))
    gesture("hold_release", point)
    local dialog = assert(reader.highlight.highlight_dialog)
    local dictionary
    for i, row in ipairs(dialog.buttons) do
        for j, button in ipairs(row) do
            if button.icon == "hl.dict" then dictionary = dialog.buttontable.buttons_layout[i][j] end
        end
    end
    tap(assert(dictionary))
    await(function()
        local popup = reader.dictionary.dict_window
        return popup and UIManager:isWidgetShown(popup)
    end, "Dictionary")
    local popup = reader.dictionary.dict_window
    popup:openVocabularyCards()
    edit(probe, popup, "dictionary")
    override(popup.results[popup.dict_index], "definition", "", function()
        tap(popup.button_table:getButtonById("vocabulary"))
    end)
    notice(probe, capture, "empty-article", "No dictionary definition to save.")
    local save = require("vocab_selection")
    save("Reader", "", reader, selection, {owner = popup})
    notice(probe, capture, "blank-selection", "Select a word and its definition first.")
    save("Reader", "Definition", reader, nil, {owner = popup, entry = {word = "Reader"}})
    notice(probe, capture, "missing-selection", "Select text in a book to save its source.")
    override(notes, "capture", function() error("injected capture failure") end, function()
        save("Reader", "Definition", reader, selection, {owner = popup})
    end)
    notice(probe, capture, "source-read-error", "Unable to read the definition source.")
    override(package.loaded, "vocab_notes", nil, function()
        save("Reader", "Definition", reader, selection, {owner = popup})
    end)
    notice(probe, capture, "storage-unavailable", "Vocabulary is unavailable.")
    compare(probe, "dictionary-full", "Unable to add to Vocabulary.", popup.button_table:getButtonById("vocabulary"))
    selectText(popup.stw_widget.text_widget)
    compare(probe, "dictionary-selected", "Unable to save the definition.", top():getButtonById("save_definition"))
    popup:onClose()

    local Viewer = require("koassistant_chatgptviewer")
    local history = require("koassistant_message_history"):new()
    history:addAssistantMessage("An offline answer.")
    local viewer = Viewer:new{
        original_history = history, _vocabulary_entry = entry,
        title = "Quick Define", text = "An offline answer.",
        original_highlighted_text = "AI fixture", _ui = reader,
        configuration = { features = { dictionary_view = true, minimal_buttons = true, vocab_word_auto_added = true } },
    }
    UIManager:show(viewer)
    viewer:openVocabularyCards()
    edit(probe, viewer, "assistant")
    compare(probe, "assistant-full", "Unable to save the definition.", viewer.button_table:getButtonById("vocab_add"))
    Viewer.buildTextSelectionPopup("Offline selected AI definition", {
        owner = viewer, ui = reader, vocabulary_entry = entry, original_highlighted_text = "AI fixture",
    })
    compare(probe, "assistant-selected", "Unable to save the definition.", top():getButtonById("save_definition"))
    viewer:onClose()

    gesture("hold", point)
    gesture("hold_release", point)
    local translator = require("ui/translator")
    override(require("ui/trapper"), "dismissableRunInSubprocess", function()
        return true, { { { "Fixture means example.", "Reader" } }, nil, "en" }
    end, function() translator:_showTranslation("Reader", true, "en", "en", true) end)
    local translation = top()
    translation:onShowMenu()
    tap(top():getButtonById("view_card"))
    edit(probe, translation, "translation")
    selectText(translation.scroll_text_w.text_widget)
    assert(translation.selected_translation == "Fixture")
    compare(probe, "translation-selected", "Unable to save the definition.", translation.button_table:getButtonById("save_definition"))
    translation:onClose()
end


local function openWords(reader)
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    UIManager:forceRePaint()
    local words = top()
    assert(words._view_mode == "list")
    return words
end

local function bootstrap(reader, probe)
    local first = openWords(reader)
    local class, plugin = getmetatable(first), first.vocabbuilder
    assert(reviewAction(first, "Return"))
    probe("vocabulary.words/empty-one-page-and-multipage", "empty-list", geometry(reviewAction(first, "Return")))
    first:onClose()
    -- Count direct calls in the window builder, excluding nested native widget construction.
    for _, spec in ipairs({
        {"titlebar", 1}, {"verticalspan", 2}, {"linewidget", 2}, {"horizontalgroup", 1},
        {"verticalgroup", 4}, {"container/bottomcontainer", 1}, {"overlapgroup", 1},
        {"container/framecontainer", 1}, {"container/centercontainer", 1},
    }) do
        local constructor = require("ui/widget/" .. spec[1])
        for index = 1, spec[2] do
            local w = class:new{title = first.title, vocabbuilder = plugin, ui = reader}
            plugin.widget = w
            local function show()
                if plugin.showVocabularyWidget then plugin:showVocabularyWidget(w) else UIManager:show(w) end
            end
            local old, calls = constructor.new, 0
            local frame, title, content, keys = w[1], w.title_bar, w.main_content, w.key_events
            local label = spec[1]:gsub("container/", "") .. "-" .. index
            override(constructor, "new", function(self, ...)
                local caller = debug.getinfo(2, "S").source
                if self == constructor and debug.getinfo(3, "f").func == pcall
                        and (caller:match("27%-vocab%-anki.lua$") or caller:match("/window.lua$")) then
                    calls = calls + 1
                    if calls == index then error("injected " .. label) end
                end
                return old(self, ...)
            end, show)
            assert(calls == index and top() == w and not w._anki_patched and w[1] == frame
                and w.title_bar == title and w.main_content == content and w.key_events == keys, label)
            probe("vocabulary.words/initialization-and-retry", label .. "-native", tostring(calls))
            UIManager:close(w)
            show()
            assert(top() == w and w._anki_patched and w._view_mode == "list")
            probe("vocabulary.words/initialization-and-retry", label .. "-retry", w._view_mode)
            w:onClose()
        end
    end
end

local function filters(words, probe)
    tap(reviewAction(words, "Search words"))
    local search = input("Search words")
    search:setInputText("Reader")
    exec("ALTER TABLE vocabulary RENAME TO hidden")
    tap(find(search, "Search"))
    exec("ALTER TABLE hidden RENAME TO vocabulary")
    assert(search:getInputText() == "Reader" and not words._search_query)
    notice(probe, filter, "search-read-error", "Couldn’t load your cards")
    search:onCloseDialog()
    tap(reviewAction(words, "Filter books"))
    local books = top()
    assert(books.title == "Filter words from books")
    local function edge(id, right)
        local row = books.main_content[2][1].dimen
        gesture("hold", center(row))
        local menu = top()
        local box = menu:getContentSize()
        assert(box.y >= row.y + row.h or box.y + box.h <= row.y)
        local button = id == "all" and find(menu, "Select all books") or menu:getButtonById(id)
        probe(filter, "books-" .. id:gsub("_", "-"), geometry(button))
        local d = button.dimen
        gesture("tap", Geom:new{x = d.x + (right and d.w - 2 or 1), y = d.y + (right and 1 or d.h - 2)})
        assert(not UIManager:isWidgetShown(menu))
    end
    for _, id in ipairs({"deselect_page", "select_page", "select_only", "all"}) do
        edge(id, id == "select_page" or id == "all")
        assert(top() == books)
        for i, item in ipairs(books.item_table) do
            assert(item.checked_func() == (id ~= "deselect_page" and (id ~= "select_only" or i == 1)))
        end
    end
    edge("change_title", true)
    local editor = input("Change book title to:")
    editor:setInputText(books.item_table[2].text)
    tap(find(editor, "Change title"))
    notice(probe, filter, "book-duplicate", "Book title already in use.")
    editor:setInputText("Changed book")
    reject("BEFORE UPDATE ON title")
    tap(find(editor, "Change title"))
    exec("DROP TRIGGER reject")
    notice(probe, filter, "book-rename-error", "Unable to change the book title.")
    editor:onCloseDialog()
    UIManager:forceRePaint()
    tap(books.main_content[2][1])
    reject("BEFORE UPDATE OF filter ON title")
    tap(books.footer_ok)
    exec("DROP TRIGGER reject")
    assert(not books.item_table[1].checked_func() and #words._list_items == 81)
    notice(probe, filter, "book-filter-error", "Unable to update the book filter.")
    tap(books.footer_ok)
    assert(top() == words and #words._list_items < 81)
    words:onClose()
    exec("UPDATE title SET filter=1")
end

local function wordsCases(reader, probe, repair)
    local words = openWords(reader)
    assert(#words._list_items == 1 and words._list_pages == 1)
    probe("vocabulary.words/empty-one-page-and-multipage", "one-page", geometry(reviewAction(words, "Start review")))
    tap(words.main_content[2][1][1][2])
    edit(probe, words, "words")
    words:onClose()
    exec("INSERT INTO title(name) VALUES ('" .. string.rep("Long title ", 15) .. "')")
    exec([[WITH RECURSIVE seq(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM seq WHERE i<80)
        INSERT INTO vocabulary(word,title_id,create_time,due_time,note,source,prev_context,next_context)
        SELECT printf('%03d ',i) || replace(hex(zeroblob(90)), '0','W'), (SELECT MAX(id) FROM title),
        create_time+i, 1, note, source, prev_context, next_context FROM vocabulary,seq WHERE word='Reader']])
    words = openWords(reader)
    local function nav(page, label)
        local row = words.main_content[#words.main_content-1][1]
        assert(words._list_pages > 2 and words._list_page == page)
        assert(row[1].enabled == (page > 1) and row[5].enabled == (page < words._list_pages))
        assert(row[2].enabled and row[4].enabled)
        probe("vocabulary.words/empty-one-page-and-multipage", label, row[3].text .. "/" .. buttons(row[1], row[5]))
        return row
    end
    local check = words.main_content[2][1][1][1]
    tap(check)
    local clear = reviewAction(words, "Clear selection")
    assert(clear.detail == "1 selected")
    probe("vocabulary.words/empty-one-page-and-multipage", "long-selected", buttons(reviewAction(words, "Delete"), clear))
    tap(clear)
    tap(nav(1, "first-page")[4])
    tap(nav(2, "middle-page")[5])
    tap(nav(words._list_pages, "last-page")[1])
    local page = nav(1, "wrap-first")[3]
    tap(page)
    local dialog = input("Enter page number")
    dialog:setInputText("2")
    local go = find(dialog, "Go to page")
    assert(dialog:isKeyboardVisible())
    probe("vocabulary.words/empty-one-page-and-multipage", "page-keyboard", geometry(go))
    words:onClose()
    local base = os.getenv("KINDLE_ACCEPT_SIDE") == "base"
    local visible, keyboard = UIManager:isWidgetShown(dialog) == true, dialog:isKeyboardVisible() == true
    assert(not UIManager:isWidgetShown(words) and visible == base and keyboard == base)
    if not base then assert(top() == reader and not words._words_page_input) end
    repair("words-orphan", "dialog=" .. tostring(visible) .. " keyboard=" .. tostring(keyboard))

    local redraws = 0
    local refresh = words._populateItems
    override(words, "_populateItems", function(self, ...)
        redraws = redraws + 1
        return refresh(self, ...)
    end, function()
        if base then tap(go) else go.callback() end
    end)
    assert(not UIManager:isWidgetShown(dialog) and not dialog:isKeyboardVisible() and top() == reader)
    if base then assert(redraws == 1 and words._list_page == 2)
    else assert(redraws == 0 and words._list_page == 1) end
    probe("vocabulary.words/empty-one-page-and-multipage", "late-go", tostring(UIManager:isWidgetShown(dialog)))

    local old = words
    words = openWords(reader)
    assert(words ~= old)
    local button = nav(1, "new-owner")[3]
    gesture("hold", center(button.dimen))
    gesture("hold_release", center(button.dimen))
    local current = input("Enter page number")
    current:setInputText("2")
    if not base then
        go.callback()
        assert(not old._words_page_input and old._list_page == 1 and words._words_page_input == current)
    end
    assert(current ~= dialog and current:isKeyboardVisible() and UIManager:isWidgetShown(current)
        and current:getInputText() == "2" and words._list_page == 1)
    local live = find(current, "Go to page")
    probe("vocabulary.words/empty-one-page-and-multipage", "new-page-keyboard", geometry(live))
    tap(live)
    assert(not UIManager:isWidgetShown(current) and not current:isKeyboardVisible() and not words._words_page_input)
    tap(nav(2, "live-go")[1])
    assert(words._list_page == 1)
    filters(words, probe)
    exec("DELETE FROM vocabulary WHERE word <> 'Reader'")
end


local function startReview(reader)
    exec("UPDATE vocabulary SET due_time=0, review_count=0, streak_count=0, review_time=NULL")
    local words = openWords(reader)
    tap(reviewAction(words, "Start review"))
    assert(words._view_mode == "card" and state(words).word == "Reader")
    return words
end

local function grade(reader, probe, label, size)
    local words = startReview(reader)
    local Scroll = require("ui/widget/scrolltextwidget")
    local create = Scroll.new
    local face = require("ui/font"):getFace("cfont", size)
    override(Scroll, "new", function(self, spec)
        if spec.dialog == words and spec.text:find("Original definition", 1, true) then spec.face = face end
        return create(self, spec)
    end, function()
        local Button = require("ui/widget/button")
        local init = Button.init
        override(Button, "init", function(button)
            if button.text == "Again" or button.text == "Remembered" then
                button.text_font_size = size == 16 and 16 or 20
            end
            return init(button)
        end, function() tap(reviewAction(words, "Show answer")) end)
    end)
    local original = state(words)
    assert(original.revealed and words.review_answer_widget.face == face)
    local again, remembered = reviewAction(words, "Again"), reviewAction(words, "Remembered")
    assert((again.dimen.x > remembered.dimen.x) == BD.mirroredUILayout())
    local a, b = again.dimen, remembered.dimen
    assert(a.y == b.y and a.h == b.h and math.abs(a.w - b.w) <= 1)
    for _, button in ipairs({again, remembered}) do
        assert(button.text_font_size == (size == 16 and 16 or 20))
        local labels = button.label_container[1]
        assert(not button.did_truncation_tweaks and not labels[2]:isTruncated()
            and labels:getSize().h <= button.dimen.h)
    end
    probe(ratings, label .. "-ratings", buttons(again, remembered) .. "/" .. face.size .. "/" .. again.text_font_size)
    local left = a.x < b.x and a or b
    -- GestureRange contains the right edge. Record the dispatch without grading.
    local hit = 0
    override(a.x < b.x and again or remembered, "callback", function() hit = hit + 1 end, function()
        gesture("tap", Geom:new{x = left.x + left.w, y = left.y + math.floor(left.h / 2)})
    end)
    assert(hit == 1)
    assert(identical(original, state(words)))
    reject("BEFORE UPDATE OF review_count ON vocabulary")
    gesture("tap", Geom:new{x = b.x + (a.x < b.x and 0 or b.w - 1), y = b.y + math.floor(b.h / 2)})
    exec("DROP TRIGGER reject")
    assert(identical(original, state(words)))
    notice(probe, ratings, label .. "-failure", "Unable to save review progress.")
    exec("UPDATE vocabulary SET note='Revised answer'")
    tap(remembered)
    local stale = state(words)
    assert(not stale.revealed and stale.total == 0 and stale.note == "Revised answer")
    notice(probe, ratings, label .. "-changed", "This card changed. Show the answer again.")
    tap(reviewAction(words, "Show answer"))
    tap(reviewAction(words, "Remembered"))
    local done = state(words)
    assert(done.total == 1 and done.correct == 1)
    probe(ratings, label .. "-remembered", tostring(done.correct))
    words:onClose()
    exec("UPDATE vocabulary SET note='Original definition'")
    words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    local edge = reviewAction(words, "Again").dimen
    gesture("tap", Geom:new{x = edge.x + (BD.mirroredUILayout() and 0 or edge.w - 1),
        y = edge.y + math.floor(edge.h / 2)})
    done = state(words)
    assert(done.total == 1 and done.correct == 0)
    probe(ratings, label .. "-again", tostring(done.correct))
    words:onClose()
end

local function sources(reader, probe)
    local thumbnail = reader.thumbnail
    local pointer = reader.document:getXPointer()
    thumbnail:onShowPageBrowser()
    local browser = top()
    assert(browser.ui == reader and browser.grid)
    local count
    await(function()
        count = 0
        for _, frame in ipairs(browser.grid) do
            if frame[1] and frame[1][1] and frame[1][1].is_page_thumbnail then count = count + 1 end
        end
        return count > 0 and not thumbnail.req_in_progress and not thumbnail._standby_prevented
    end, "PageBrowser")
    probe(passage, "page-browser", tostring(count))
    local id = browser.requests_batch_id
    browser:onClose()
    assert(not thumbnail.thumbnails_requests[id] and reader.document:getXPointer() == pointer)
    local words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    local original = state(words)
    local view, callbacks = nil, {}
    local function pending()
        return view.requests and view.requests.pending or view.page_request
    end
    local function holdWorker()
        local batch = assert(pending())
        local req = thumbnail.thumbnails_requests[batch][1]
        assert(req.vocab_preview and req.source_range)
        local done = req.when_generated_callback
        callbacks[#callbacks + 1] = function(tile) done(tile, batch, true) end
    end
    local function open()
        tap(reviewAction(words, "View in book"))
        view = assert(words._book_passage)
        assert(view == top())
    end
    local obsolete = setmetatable({}, {__index = function() error("Obsolete tile accessed") end})
    override(thumbnail, "_ensureTileGeneration_action", function() end, function()
        open()
        holdWorker()
        probe(passage, "review-loading", view.status.text)
        view:loadPage(view.page)
        holdWorker()
        callbacks[2](nil)
        callbacks[1](obsolete)
        assert(not view.image and not pending() and view.status.text == "Unable to display page. Tap to retry.")
        probe(passage, "review-late-error", view.status.text)
        view:onTap()
        holdWorker()
        view.source_matches = function() return false end
        callbacks[3](obsolete)
        assert(not view.image and not pending() and view.status.text == "This passage is no longer available.")
        probe(passage, "review-lost", view.status.text)
        tap(view.close_button)
        assert(top() == words and identical(original, state(words)))
    end)
    words:onClose()
    words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    override(thumbnail, "_ensureTileGeneration_action", function() end, function()
        open()
        holdWorker()
    end)
    local mode = screen:getRotationMode()
    UIManager:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    await(function() return not UIManager:isWidgetShown(view) end, "Passage rotation")
    assert(not words._book_passage and not pending() and screen:getRotationMode() ~= mode)
    local dirty = UIManager.setDirty
    override(UIManager, "setDirty", function(manager, widget, ...)
        assert(widget ~= view and widget ~= words, "Late tile invalidated Review")
        return dirty(manager, widget, ...)
    end, function() callbacks[4](obsolete) end)
    assert(not view.image and not pending())
    if UIManager:isWidgetShown(words) then
        assert(identical(original, state(words)))
        words:onClose()
    end
    assert(top() == reader)
    probe(passage, "rotated-after-late-tile", tostring(screen:getRotationMode()))
    UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
    await(function() return screen:getRotationMode() == mode end, "Restore orientation")
    words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    open()
    await(function() return view.image and not pending() end, "Review source")
    assert(view.source_range and view.page_label.text == "Page " .. view.page)
    probe(passage, "review-source", view.page_label.text)
    tap(view.close_button)
    assert(top() == words and identical(original, state(words)) and not words._book_passage)
    probe(passage, "review-return", state(words).word)
    words:onClose()
end

return function(reader, point, probe, finish, repair)
    local current_time = os.time
    os.time = function(date) if date then return current_time(date) end return 1700000000 end
    local thread = coroutine.create(function()
        bootstrap(reader, probe)
        captureCases(reader, point, probe)
        wordsCases(reader, probe, repair)
        grade(reader, probe, "small", 16)
        BD.invert()
        local ok, err = xpcall(function() grade(reader, probe, "large-rtl", 26) end, debug.traceback)
        BD.invert()
        assert(ok, err)
        sources(reader, probe)
    end)
    local function complete(ok, error)
        os.time = current_time
        finish(ok, error)
    end
    local function resume()
        local ok, test, description = coroutine.resume(thread)
        if not ok then
            complete(false, debug.traceback(thread, test))
        elseif coroutine.status(thread) == "dead" then
            complete(true)
        else
            local deadline = time.now() + time.s(15)
            local function poll()
                local checked, ready = pcall(test)
                if not checked then complete(false, ready)
                elseif ready then resume()
                elseif time.now() >= deadline then complete(false, "Timed out: " .. description)
                else UIManager:scheduleIn(0.05, poll) end
            end
            UIManager:scheduleIn(0.05, poll)
        end
    end
    resume()
end
