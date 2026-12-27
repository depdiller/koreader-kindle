local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local _ = require("gettext")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local tapCenter = fixture.controls.tapCenter
local vocabularyInputDialog = fixture.controls.vocabularyInputDialog
local widgetAction = fixture.controls.widgetAction
local dismissNotification = fixture.lookup.dismissNotification

local function failWordsRead(callback)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    db:exec("ALTER TABLE vocabulary RENAME TO unavailable_vocabulary")
    local ok, err = pcall(callback)
    db:exec("ALTER TABLE unavailable_vocabulary RENAME TO vocabulary")
    db:close()
    assert(ok, err)
end

local function checkFilterRecovery(words, output)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local source_id = assert(tonumber(db:rowexec("SELECT title_id FROM vocabulary WHERE word = 'Reader'")))
    local shared_prefix = ("A very long shared book title "):rep(12)
    local first_title = shared_prefix .. "one"
    local second_title = shared_prefix .. "two"
    local stmt = db:prepare("UPDATE title SET name = ? WHERE id = ?")
    stmt:bind(first_title, source_id):step()
    stmt:close()
    stmt = db:prepare("INSERT INTO title (name) VALUES (?)")
    stmt:bind(second_title):step()
    stmt:close()
    local second_id = assert(tonumber(db:rowexec("SELECT last_insert_rowid()")))
    db:exec("UPDATE vocabulary SET title_id = " .. second_id .. " WHERE word = 'Next Review fixture'")
    words:reloadItems()
    local function traceLabel(widget)
        if not widget then return end
        local box = widget:getSize():copy()
        local paint = widget.paintTo
        widget.paintTo = function(self, bb, x, y)
            box.x, box.y = x, y
            self.paintTo = paint
            return paint(self, bb, x, y)
        end
        return box
    end
    local labels = {}
    for index, item in ipairs(words._list_items) do
        local row = words.main_content[2 * index][1][1]
        local text = row[2][1][1]
        local word, details = text[1], text[3]
        local book, due = details[1], details[3]
        labels[index] = {
            book = book, due = due, word_box = traceLabel(word),
            book_box = traceLabel(book), due_box = traceLabel(due),
        }
    end
    UIManager:setDirty(words, "ui")
    UIManager:forceRePaint()
    local due_edge
    for index, item in ipairs(words._list_items) do
        local label = labels[index]
        local word, book, due = label.word_box, label.book_box, label.due_box
        local expected_title = item.word == "Next Review fixture" and second_title or first_title
        local fitted, clipped = label.book:getFittedText()
        assert(label.book.text == expected_title and fitted ~= expected_title and clipped
            and book.x == word.x and book.y > word.y,
            "Words did not fit the source title below the word")
        if item.due_time <= os.time() then
            local edge = due.x + due.w
            assert(label.due.text == _("Due") and label.due.fgcolor == Blitbuffer.COLOR_GRAY_3
                and due.x > book.x + book.w
                and math.abs(due.y - book.y) <= 1 and (not due_edge or edge == due_edge),
                "Due did not align in its own column")
            due_edge = edge
        else
            assert(not due, "Words marked a future card as due")
        end
    end
    assert(due_edge, "Fixture has no due cards")
    Device.screen:shot(output .. "/vocabulary-list-book-due.png")

    local function openFilter()
        widgetAction(words, "Filter books").callback()
        local books = UIManager:getTopmostVisibleWidget()
        assert(books.title == "Filter words from books")
        UIManager:forceRePaint()
        return books
    end
    local function findBook(books, title)
        for _, row in ipairs(books.main_content) do
            if row.item and row.item.text == title then return row end
        end
        error("Missing Vocabulary book: " .. title)
    end
    local function filters()
        return db:rowexec("SELECT SUM(filter) FROM title WHERE id IN (" .. source_id .. "," .. second_id .. ")")
    end
    local books = openFilter()
    local first = findBook(books, first_title)
    local second = findBook(books, second_title)
    Device.screen:shot(output .. "/vocabulary-book-filter.png")
    tapCenter(first[1].dimen)
    UIManager:forceRePaint()
    tapCenter(findBook(books, second_title)[1].dimen)
    UIManager:forceRePaint()
    assert(not first.item.checked_func() and not second.item.checked_func())
    local cancel_filter = assert(books.title_bar.right_button)
    tapCenter(cancel_filter.dimen)
    assert(not UIManager:isWidgetShown(books) and tonumber(filters()) == 2,
        "Closing the book filter applied draft changes")

    books = openFilter()
    first = findBook(books, first_title)
    second = findBook(books, second_title)
    tapCenter(first[1].dimen)
    UIManager:forceRePaint()
    tapCenter(findBook(books, second_title)[1].dimen)
    UIManager:forceRePaint()
    db:execsql(([=[
        CREATE TRIGGER reject_filter BEFORE UPDATE OF filter ON title
        WHEN (SELECT SUM(filter) FROM title WHERE id IN (%d, %d)) = 1
        BEGIN SELECT RAISE(FAIL, 'test rejection after the first filter write'); END;
    ]=]):format(source_id, second_id))
    assert(tonumber(db:rowexec("SELECT COUNT(*) FROM sqlite_master WHERE name = 'reject_filter'")) == 1)
    local ok, err = pcall(tapCenter, books.footer_ok.dimen)
    db:exec("DROP TRIGGER reject_filter")
    assert(ok, "Applying the book filter raised its SQLite error: " .. tostring(err))
    dismissNotification("Unable to update the book filter.")
    assert(UIManager:isWidgetShown(books) and not first.item.checked_func() and not second.item.checked_func()
        and tonumber(filters()) == 2 and #words._list_items == 4,
        "A failed book filter changed stored filters, active results or the draft")
    tapCenter(books.footer_ok.dimen)
    assert(not UIManager:isWidgetShown(books) and tonumber(filters()) == 0 and #words._list_items == 0,
        "Retrying the filter did not apply the displayed checks")

    books = openFilter()
    first = findBook(books, first_title)
    tapCenter(first[1].dimen)
    UIManager:forceRePaint()
    tapCenter(findBook(books, second_title)[1].dimen)
    UIManager:forceRePaint()
    tapCenter(books.footer_ok.dimen)
    assert(tonumber(filters()) == 2 and #words._list_items == 4, "Clearing the filter did not restore Words")

    books = openFilter()
    first = findBook(books, first_title)
    local row = first[1].dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "hold", pos = Geom:new{ x = row.x + math.floor(row.w / 2), y = row.y + math.floor(row.h / 2) },
        time = time.now(),
    }))
    local actions = UIManager:getTopmostVisibleWidget()
    local change_title = assert(actions:getButtonById("change_title"))
    UIManager:forceRePaint()
    tapCenter(change_title.dimen)
    local title = vocabularyInputDialog("Change book title to:")
    assert(title:getInputText() == first_title, "Book actions lost the identity of a truncated title")
    title:setInputText(second_title)
    title.buttons[1][2].callback()
    dismissNotification("Book title already in use.")
    assert(UIManager:isWidgetShown(title) and title:isKeyboardVisible() and title:getInputText() == second_title,
        "A duplicate title lost the rename draft or its keyboard")
    local new_title = "Renamed source"
    title:setInputText(new_title)
    title.buttons[1][2].callback()
    assert(not UIManager:isWidgetShown(title) and not title:isKeyboardVisible(), "Renaming left the input visible")
    assert(findBook(books, new_title) and findBook(books, second_title))
    UIManager:forceRePaint()
    tapCenter(books.title_bar.right_button.dimen)
    assert(not UIManager:isWidgetShown(books) and #words._list_items == 4)
    for _, item in ipairs(words._list_items) do
        local expected_title = item.word == "Next Review fixture" and second_title or new_title
        assert(item.book_title == expected_title, "Words did not reflect the renamed source")
    end
    db:exec("UPDATE vocabulary SET title_id = " .. source_id .. " WHERE word = 'Next Review fixture'")
    assert(db:rowexec("SELECT name FROM title WHERE id = " .. second_id) == second_title,
        "Renaming changed the wrong long title")
    db:close()
end

return {
    failWordsRead = failWordsRead,
    checkFilterRecovery = checkFilterRecovery,
}
