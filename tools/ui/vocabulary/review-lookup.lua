local dbg = require("dbg")
local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local baseline = fixture.baseline
local deleteCard = fixture.controls.deleteCard
local tapCenter = fixture.controls.tapCenter
local viewerAction = fixture.controls.viewerAction
local widgetAction = fixture.controls.widgetAction
local openDictionaryCard = fixture.lookup.openDictionaryCard
local selectDefinition = fixture.lookup.selectDefinition
local waitForLookup = fixture.lookup.waitForLookup
local checkPreviewRanges = fixture.passage.checkPreviewRanges
local previewHasHighlight = fixture.passage.previewHasHighlight
local waitForPassage = fixture.passage.waitForPassage
local withUnavailableSource = fixture.passage.withUnavailableSource
local pendingPageRequest = fixture.state.pendingPageRequest
local reviewState = fixture.state.reviewState
local vocabularyRow = fixture.state.vocabularyRow

return function(reader, output, finish)
    local function openReviewLookup(on_ready)
        local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
        db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 7200))
        db:exec("UPDATE vocabulary SET due_time = -1 WHERE word = 'person'")
        db:exec("UPDATE vocabulary SET due_time = 0 WHERE word = 'Reader'")
        db:close()
        assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
        local words = UIManager:getTopmostVisibleWidget()
        assert(words._view_mode == "list")
        widgetAction(words, "Start review").callback()
        assert(reviewState(words).item.word == "person")
        widgetAction(words, "Show answer").callback()
        local grade = words.layout[#words.layout][2]
        assert(grade.text:find("^Remembered"))
        grade.callback()
        assert(reviewState(words).item.word == "Reader" and reviewState(words).stats.total == 1)
        widgetAction(words, "Show answer").callback()
        local previous = reader.dictionary.dict_window
        reader.dictionary:onLookupWord("Reader", true)
        waitForLookup(reader, previous, function(lookup)
            assert(lookup.lookupword == "Reader" and lookup._vocabulary_saved)
            openDictionaryCard(lookup)
            local card = UIManager:getTopmostVisibleWidget()
            assert(card.title == "Reader" and UIManager:isWidgetShown(words))
            on_ready(words, lookup, card)
        end, finish)
    end
    openReviewLookup(function(words, lookup, card)
        card:handleEvent(Event:new("Close"))
        assert(UIManager:getTopmostVisibleWidget() == lookup)
        selectDefinition(lookup):getButtonById("lookup_selection").callback()
        waitForLookup(reader, lookup, function(child)
            assert(child.lookupword == "person" and child._vocabulary_saved)
            openDictionaryCard(child)
            local nested_card = UIManager:getTopmostVisibleWidget()
            local notes = require("vocab_notes")
            local source_data = notes.decodeSource(notes.getCard("person"))
            local document = reader.document
            local pos0 = source_data[3]
            local pos1 = source_data[7] and source_data[7][2] or document:getNextVisibleWordEnd(pos0)
            local other_start = document:getNextVisibleWordStart(pos0)
            local other_end = document:getNextVisibleWordEnd(other_start)
            local quote_box = assert(document:getScreenBoxesFromPositions(pos0, pos1, true)[1])
            local other_box = assert(document:getScreenBoxesFromPositions(other_start, other_end, true)[1])
            assert(quote_box.x + quote_box.w <= other_box.x, "Fixture must have separate highlights")
            local unrelated = { page = other_start, pos0 = other_start, pos1 = other_end,
                text = document:getTextFromXPointers(other_start, other_end, false), drawer = "lighten" }
            local annotation_index = reader.annotation:addItem(unrelated)
            reader.view.highlight.page_boxes = {}
            reader.thumbnail:resetCache()
            local position = reader.rolling.xpointer
            local history = #reader.link.location_stack
            local queue, index = reviewState(words).queue, reviewState(words).index
            local opening_updates = {}
            local original_log = dbg.v
            dbg.v = function(self, message, update, ...)
                if message == "triggering refresh" then opening_updates[#opening_updates + 1] = update end
                return original_log(self, message, update, ...)
            end
            viewerAction(nested_card, "View in book").callback()
            UIManager:forceRePaint()
            dbg.v = original_log
            local passage = assert(nested_card._book_passage)
            assert(#opening_updates == 1 and opening_updates[1].region == passage.dimen,
                "The first frame must refresh over every pixel of the previously visible screen")
            assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(nested_card)
                and UIManager:isWidgetShown(child) and UIManager:isWidgetShown(lookup)
                and UIManager:isWidgetShown(words), "Preview lost its owners")
            waitForPassage(passage, function()
                UIManager:forceRePaint()
                local area = passage.page_area
                assert(passage.image:getWidth() <= area.w and passage.image:getHeight() <= area.h
                    and passage.dimen.w - (area.x + area.w) == area.x
                    and passage.pager_top - (area.y + area.h) == area.y,
                    "The rendered page must fit inside equal viewport margins")
                local previous, following = passage.previous_button, passage.next_button
                local target = require("kindle_action_layout").target()
                assert(previous.dimen.h >= target and following.dimen.h >= target
                    and previous.dimen.w >= target and following.dimen.w >= target
                    and following.dimen.y >= area.y + area.h + Size.padding.default
                    and following.dimen.y + following.dimen.h + Size.padding.default <= passage.dimen.h,
                    "Page controls need a full touch target and clearance from the image and screen edge")
                Device.screen:shot(output .. "/vocabulary-book-passage.png")
                if not baseline then
                    assert(previewHasHighlight(passage, quote_box), "The saved source is missing its highlight")
                    assert(not previewHasHighlight(passage, other_box), "Preview drew an unrelated book highlight")
                end
                assert(reader.annotation.annotations[annotation_index] == unrelated,
                    "Preview changed a saved highlight in the live reader")
                table.remove(reader.annotation.annotations, annotation_index)
                reader.view.highlight.page_boxes = {}
                local close = passage.close_button.dimen
                local initial_page = passage.page
                local next_page = reader.document:getNextPage(initial_page)
                local nav_right = math.max(previous.dimen.x + previous.dimen.w, following.dimen.x + following.dimen.w)
                assert(close.w >= target and close.h >= target and close.y == following.dimen.y
                    and close.x >= nav_right and close.x + close.w + Size.padding.default <= passage.dimen.w,
                    "The close button should sit beside the pager without overlapping its touch targets")
                local geometry = assert(io.open(output .. "/vocabulary-passage-geometry.tsv", "w"))
                geometry:write("screen_w\tscreen_h\tpage_w\tpage_h\tfooter_top\tbutton_w\tbutton_h\n")
                geometry:write(("%d\t%d\t%d\t%d\t%d\t%d\t%d\n"):format(passage.dimen.w, passage.dimen.h,
                    passage.image:getWidth(), passage.image:getHeight(), passage.pager_top, close.w, close.h))
                geometry:close()
                tapCenter(passage.tap_backward)
                local previous_page = reader.document:getPrevPage(initial_page)
                assert(passage.page == (previous_page == 0 and initial_page or previous_page),
                    "The preview did not respect the start of the book")
                if previous_page > 0 then
                    tapCenter(passage.tap_forward)
                end
                assert(passage.page_label.text == "Page " .. initial_page)
                local tap_setting = G_reader_settings:readSetting("page_turns_disable_tap")
                local swipe_setting = G_reader_settings:readSetting("page_turns_disable_swipe")
                G_reader_settings:saveSetting("page_turns_disable_tap", true)
                G_reader_settings:saveSetting("page_turns_disable_swipe", true)
                tapCenter(following.dimen)
                G_reader_settings:saveSetting("page_turns_disable_tap", tap_setting)
                G_reader_settings:saveSetting("page_turns_disable_swipe", swipe_setting)
                assert(passage.page == next_page, "The next button must work with reading gestures disabled")
                tapCenter(previous.dimen)
                assert(passage.page == initial_page, "The previous arrow must work before the new page has painted")
                tapCenter(following.dimen)
                assert(passage.page == next_page)
                waitForPassage(passage, function()
                    UIManager:forceRePaint()
                    Device.screen:shot(output .. "/vocabulary-book-passage-next.png")
                    assert(passage.page_label.text == "Page " .. next_page)
                    tapCenter(previous.dimen)
                    assert(passage.page == initial_page, "The previous button did not turn back")
                    tapCenter(passage.tap_forward)
                    assert(passage.page == next_page, "The forward tap zone did not turn the page")
                    tapCenter(passage.tap_backward)
                    assert(passage.page == initial_page, "The backward tap zone did not turn back")
                    local function swipe(direction)
                        UIManager:sendEvent(Event:new("Gesture", {
                            ges = "swipe", direction = direction, time = time.now(),
                            pos = Geom:new{ x = math.floor(passage.dimen.w / 2), y = passage.pager_top + 1 },
                        }))
                    end
                    G_reader_settings:saveSetting("page_turns_disable_swipe", true)
                    swipe("west")
                    assert(passage.page == next_page, "Swiping left must turn the preview even over the footer")
                    swipe("east")
                    G_reader_settings:saveSetting("page_turns_disable_swipe", swipe_setting)
                    assert(passage.page == initial_page, "Swiping right did not turn back")
                    for page = initial_page + 1, reader.document:getPageCount() do
                        tapCenter(passage.tap_forward)
                        assert(passage.page == page, "The preview skipped a page before the end of the book")
                    end
                    tapCenter(passage.tap_forward)
                    assert(passage.page == reader.document:getPageCount(), "The preview went past the end of the book")
                    tapCenter(close)
                    assert(UIManager:getTopmostVisibleWidget() == nested_card
                        and not UIManager:isWidgetShown(passage), "Return did not reveal the original card")
                    assert(reader.rolling.xpointer == position and #reader.link.location_stack == history,
                        "Preview moved the original reading position or changed history")
                    assert(reviewState(words).queue == queue and reviewState(words).index == index
                        and reviewState(words).revealed and reviewState(words).stats.total == 1,
                        "Preview changed Review progress")
                    nested_card:onClose()
                    child:onHoldClose()
                    assert(UIManager:getTopmostVisibleWidget() == words)
                    UIManager:forceRePaint()
                    tapCenter(widgetAction(words, "View in book").dimen)
                    local review_passage = assert(words._book_passage)
                    assert(review_passage.close_button)
                    waitForPassage(review_passage, function()
                        UIManager:forceRePaint()
                        Device.screen:shot(output .. "/vocabulary-review-book-passage.png")
                        withUnavailableSource(reader, function()
                            tapCenter(review_passage.next_button.dimen)
                            assert(not review_passage.image and not pendingPageRequest(review_passage)
                                and review_passage.status.text == "This passage is no longer available.",
                                "The open preview kept browsing the replaced book")
                        end, true)
                        tapCenter(review_passage.close_button.dimen)
                        assert(UIManager:getTopmostVisibleWidget() == words and reviewState(words).queue == queue
                            and reviewState(words).index == index and reviewState(words).revealed
                            and reviewState(words).stats.total == 1 and reader.rolling.xpointer == position,
                            "Return did not restore the revealed review card")
                        assert(not pcall(widgetAction, words, "View in book"),
                            "Review kept the source action after a replacement was detected")
                        UIManager:forceRePaint()
                        Device.screen:shot(output .. "/vocabulary-review-after-passage.png")
                        words:onClose()

                        openReviewLookup(function(review, current_lookup, current_card)
                            deleteCard(current_card)
                            local confirmation = UIManager:getTopmostVisibleWidget()
                            assert(confirmation.text == "Delete this Vocabulary card?")
                            confirmation.ok_callback()
                            assert(not vocabularyRow("Reader") and not UIManager:isWidgetShown(confirmation)
                                and UIManager:getTopmostVisibleWidget() == current_lookup
                                and current_lookup.button_table:getButtonById("vocabulary").text == "Add to Vocabulary"
                                and not current_lookup._vocabulary_saved,
                                "Deleting a card did not update the lookup it was opened from")
                            assert(reviewState(review).stats.total == 1 and reviewState(review).stats.correct == 1,
                                "Deleting the current card reset the review session")
                            current_lookup:onClose()
                            review:onClose()
                            if baseline then
                                finish(true)
                            else
                                checkPreviewRanges(reader, source_data, quote_box, other_box, unrelated, finish)
                            end
                        end)
                    end, finish)
                end, finish)
            end, finish)
        end, finish)
    end)
end
