local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local SQ3 = require("lua-ljsqlite3/init")
local DataStorage = require("datastorage")

local session = ...
local openSaved = session.cards.openSaved
local turnCard = session.cards.turnCard
local endTest = session.endTest
local action = session.gestures.action
local shot = session.gestures.shot
local tap = session.gestures.tap
local top = session.gestures.top
local assertVerticallyCentered = session.header.assertVerticallyCentered
local registerCard = session.header.registerCard
local notes = session.notes
local output = session.output
local reader = session.reader

return function(with_repeat, cards, dictionary_card_id, single_frame)
    local parent = top()
    local standalone = openSaved("run")
    assert(standalone.item.id == with_repeat[1].id and not standalone._kindle_dialog_owner)
    standalone = turnCard(standalone, "next_card")
    assert(standalone.item.id == with_repeat[2].id)
    standalone:onClose()
    assert(top() == parent and not UIManager:isWidgetShown(standalone))
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local seed = with_repeat[1]
    local function saveVariant(word, timestamp)
        assert(notes.saveDefinition({ word = word, note = "A different spelling.", source = seed.source,
            book_title = seed.book_title, time = timestamp }))
    end
    local oldest = assert(with_repeat[#with_repeat].create_time)
    saveVariant("Run", oldest - 10)
    saveVariant("RUN", oldest - 20)
    local folded = assert(notes.getCards("rUn"))
    assert(#folded == 5 and folded[1].id == seed.id and folded[4].word == "Run" and folded[5].word == "RUN",
        "Case-folded lookup did not preserve the saved-card order")
    assert(#assert(notes.getCards("Run")) == 1, "A complete exact spelling should keep precedence")
    db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 7200))
    local due = db:prepare("UPDATE vocabulary SET due_time = ? WHERE id = ?")
    due:bind(0, cards[1].id):step()
    due:clearbind():reset()
    due:bind(1, cards[2].id):step()
    due:close()
    db:close()
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    local review = top()
    local start_review = action(review, "Start review")
    assert(start_review.detail == "2 cards due",
        "Words must use the same clock as Review, got " .. tostring(start_review.detail))
    local list_frame
    for index, item in ipairs(review._list_items) do
        if item.id == dictionary_card_id then
            review:goToPage(math.ceil(index / review._list_items_per_page))
            local in_page = (index - 1) % review._list_items_per_page
            local row = review.main_content[2 + 2 * in_page][1][1]
            local text = row[2][1][1]
            assert(text[3].text and text[3].text:find(item.excerpt, 1, true), "Words did not render a duplicate excerpt")
            assert(text:getSize().h <= row[2].dimen.h, "The duplicate excerpt overflows its Words row")
            shot(output, "run-words")
            tap(row[2].dimen)
            local card = top()
            assert(card.item.id == item.id, "Words opened the wrong card for a duplicate")
            shot(output, "run-word-list-card")
            registerCard(card, "run-word-list-card")
            assertVerticallyCentered(card, review._vocab_frame.dimen)
            list_frame = card.frame.dimen:copy()
            card:onClose()
            assert(top() == review)
            break
        end
    end
    assert(list_frame and list_frame.w == single_frame.w and list_frame.h == single_frame.h,
        "The same card should have the same size in Dictionary and Words")
    local long_id
    for index, item in ipairs(review._list_items) do
        if item.word == "went" and item.excerpt:find("A long reference article", 1, true) then
            review:goToPage(math.ceil(index / review._list_items_per_page))
            UIManager:forceRePaint()
            local in_page = (index - 1) % review._list_items_per_page
            tap(review.main_content[2 + 2 * in_page][1][1][2].dimen)
            local card = top()
            long_id = card.item.id
            assert(long_id == item.id and card.scroll_text_w.v_scroll_bar)
            shot(output, "went-word-list-card")
            registerCard(card, "went-word-list-card")
            assertVerticallyCentered(card, review._vocab_frame.dimen)
            assert(card.frame.dimen.w == list_frame.w and card.frame.dimen.h == list_frame.h,
                "Long definitions should scroll in the same Words preview frame")
            card:onClose()
            assert(top() == review)
            break
        end
    end
    assert(long_id, "Words did not list the long definition")
    action(review, "Start review").callback()
    assert((review._review and review._review.item or review.review_item).id == cards[1].id)
    shot(output, "run-review-front")
    action(review, "Show answer").callback()
    shot(output, "run-review-first")
    local review_source = assert(review.review_answer_widget.text_widget.definition_source)
    assert(review_source.text == "Definition source: Dictionary" and review_source.face.size < review.review_answer_widget.text_widget.face.size)
    action(review, "Remembered").callback()
    assert((review._review and review._review.item or review.review_item).id == cards[2].id)
    action(review, "Show answer").callback()
    shot(output, "run-review-second")
    local first, second = notes.getCardById(cards[1].id), notes.getCardById(cards[2].id)
    assert(first.due_time > os.time() and second.due_time == 1, "Rating one card changed the other")
    assert(notes.saveDefinition({ id = first.id, word = first.word, note = "An edited definition." }, first))
    local edited = notes.getCardById(first.id)
    assert(edited.note == "An edited definition." and edited.due_time == first.due_time
        and edited.definition_word == first.definition_word and notes.getCardById(second.id).note == second.note)
    local stale, reason = notes.saveDefinition({ id = first.id, word = first.word, note = "Stale edit." }, first)
    assert(stale == false and reason == "changed_card", "An old editor could overwrite a later edit")
    endTest(true)
end
