local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local filter, controls, layout, edit = ...
local center = controls.center
local exec = controls.exec
local find = controls.find
local gesture = controls.gesture
local input = controls.input
local notice = controls.notice
local openWords = controls.openWords
local override = controls.override
local reject = controls.reject
local reviewAction = controls.reviewAction
local tap = controls.tap
local top = controls.top
local buttons = layout.buttons
local geometry = layout.geometry
local strip = layout.strip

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

return function(reader, probe, repair)
    local words = openWords(reader)
    assert(#words._list_items == 1 and words._list_pages == 1 and #words.layout == 2)
    strip(words, "top", {{"Search words", false}, {"Filter books", false}}, true)
    strip(words, "bottom", {{"Start review", true, "0 cards due"}}, true)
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
    local due = {{"Start review", true, "80 cards due"}}
    strip(words, "bottom", due)
    tap(words.main_content[2][1][1][1])
    assert(#words.layout == 2 and not reviewAction(words, "Start review"))
    local selected = strip(words, "bottom", {{"Delete", false}, {"Clear selection", false, "1 selected"}}, true)
    probe("vocabulary.words/empty-one-page-and-multipage", "long-selected", buttons(selected[1], selected[2]))
    local clear = selected[2].dimen
    gesture("tap", Geom:new{x = clear.x, y = center(clear).y})
    assert(#words.layout == 2 and not next(words._list_selected))
    strip(words, "bottom", due)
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
