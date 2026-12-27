local controls = ...
local Device = controls.Device
local Event = controls.Event
local Size = controls.Size
local UIManager = controls.UIManager
local time = controls.time
local tap = controls.tap
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery
local dir = controls.dir
local openMatchingCard = controls.openMatchingCard
local selectDefinition = controls.selectDefinition

local checkSingleCard = dofile(dir .. "single-card.lua")

return function(reader, point, output, single_card)
    local Dialogs = require("koassistant_dialogs")
    local notes = assert(package.loaded.vocab_notes)
    local action = assert(require("prompts.actions").special.quick_define)
    local screen = Device.screen
    local response = "A Quick Define response from the local fixture."
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold", pos = point, time = time.now() }))
    local selection = assert(reader.highlight.selected_text)
    local word, position = selection.text, selection.pos0
    assert(word == "Reader" and reader.document:isXPointerInDocument(position))
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold_release", pos = point, time = time.now() }))
    reader.highlight:onClose()
    assert(notes.hasWord(word) == false, "The test word already exists in Vocabulary")

    local pending
    local restore_query = replaceQuery(function(_, _, callback) pending = callback end)
    local doc_props = reader.doc_props
    local function openDefinition()
        Dialogs.executeDirectAction(reader, action, word, { features = {
            selection_data = selection, auto_save_all_chats = false,
        } }, reader.koassistant)
        local complete = assert(pending, "Quick Define did not reach the local request fixture")
        pending = nil
        -- Source metadata can change while a response is in flight.
        reader.doc_props = { title = "Renamed after the request", display_title = "Renamed after the request" }
        complete(true, response)
        reader.doc_props = doc_props
        UIManager:forceRePaint()
        local viewer = assert(_G.ActiveChatViewer)
        local button = assert(viewer.button_table:getButtonById("vocab_add"))
        assert(viewer.text:find(response, 1, true))
        assert(viewer.title == "Quick Define" and action.text == "Quick Define")
        return viewer, button
    end
    local function openSaved(viewer, count, note)
        tapButton(assert(viewer.button_table:getButtonById("dictionary_actions")))
        local view = assert(viewer._actions_menu:getButtonById("vocab_view"))
        assert(view.text == (count == 1 and "View card" or ("View cards (%d)"):format(count)))
        tapButton(view)
        if count == 1 then return UIManager:getTopmostVisibleWidget() end
        return openMatchingCard(note)
    end
    local function deleteCard(details)
        details:onShowMenu()
        local menu = UIManager:getTopmostVisibleWidget()
        for _, row in ipairs(menu.buttons_table or menu.buttons) do
            for _, command in ipairs(row) do
                if command.text == "Delete" then command.callback() end
            end
        end
        local confirm = UIManager:getTopmostVisibleWidget()
        assert(confirm.text == "Delete this Vocabulary card?")
        confirm.ok_callback()
        UIManager:forceRePaint()
    end

    local session = {
        UIManager = UIManager,
        Event = Event,
        tapButton = tapButton,
        reader = reader,
        output = output,
        screen = screen,
        notes = notes,
        word = word,
        response = response,
        openDefinition = openDefinition,
        deleteCard = deleteCard,
    }

    local ok, err = xpcall(function()
        local first, add = openDefinition()
        assert(add.enabled and add.text == "Add to Vocabulary" and not add.label_widget:isTruncated())
        local copy = first.button_table:getButtonById("copy_chat")
        local minimum = require("kindle_action_layout").target()
        assert(copy.dimen.w == minimum and add.dimen.w >= minimum and add.dimen.h >= minimum,
            "Quick Define lost its icon slot or Vocabulary touch target")
        local more = assert(first.button_table:getButtonById("dictionary_actions"))
        local chat = assert(first.button_table:getButtonById("open_in_chat"))
        local more_label, chat_label = more.label_widget, chat.label_widget
        assert(more_label.face.size == chat_label.face.size and chat_label.bold and not more_label.bold
            and not chat.did_truncation_tweaks and not more.did_truncation_tweaks
            and not chat_label:isTruncated() and not more_label:isTruncated(), "Quick Define toolbar typography")
        assert(more.dimen.w - more.label_widget:getSize().w >= 2 * Size.padding.large,
            "Quick Define More lacks horizontal whitespace")
        local width, height = add.dimen.w, add.dimen.h
        screen:shot(output .. "/ai-vocab-add.png")
        -- Compare the same unsaved state. After Add, only the single-card toolbar switches to View card.
        local selected = "Quick Define response"
        selectDefinition(first, selected)
        screen:shot(output .. "/quick-define-selection.png")
        assert(first._text_selection_popup:onClose())
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == first and not notes.hasWord(word),
            "Dismissing the selection menu changed Vocabulary or closed Quick Define")
        tapButton(add)
        local card = assert(notes.getCard(word), "Quick Define Add did not persist the word")
        if single_card then
            assert(not card.note or card.note == "", "Historical Quick Define should initially save only the source")
        else
            assert(card.note == response, "Quick Define did not store the displayed answer")
            assert(card.definition_kind == "ai" and card.definition_word == word,
                "Quick Define did not store its entry")
        end
        local saved_label = single_card and "View card" or "Add to Vocabulary"
        assert(add.enabled and add.text == saved_label and not add.label_widget:isTruncated()
            and add.dimen.w == width and add.dimen.h == height, "Unexpected saved label or geometry")
        local source = assert(notes.decodeSource(card), "Quick Define Add lost the source")
        assert(source[1] == reader.document.file and source[3] == position and source[4] == word
            and notes.resolveSource(card, reader) == position and card.book_title == notes.getBookTitle(reader),
            "Quick Define Add did not retain the original edition and selection")
        local notification = UIManager:getTopmostVisibleWidget()
        if notification ~= first then UIManager:close(notification) end
        local save_selection = selectDefinition(first, selected)
        screen:shot(output .. "/quick-define-selection-saved.png")
        tapButton(save_selection)
        if single_card then
            return checkSingleCard(session, first)
        end
        local comparison = assert(UIManager:getTopmostVisibleWidget())
        assert(comparison.comparison)
        tapButton(assert(comparison.button_table:getButtonById("add_new_card")))
        local cards = assert(notes.getCards(word))
        assert(#cards == 2, "Quick Define should preserve both definitions")
        local selected_card = cards[1].id == card.id and cards[2] or cards[1]
        assert(selected_card.id ~= card.id and selected_card.note == selected
            and selected_card.source == first._vocabulary_entry.source
            and selected_card.definition_kind == "ai" and selected_card.definition_word == word
            and notes.getCardById(card.id).note == response,
            "Quick Define did not store the fragment as a separate card with the original source")
        notification = UIManager:getTopmostVisibleWidget()
        if notification ~= first then UIManager:close(notification) end
        UIManager:close(first)

        local reopened, add_again = openDefinition()
        assert(add_again.enabled and add_again.text == "Add to Vocabulary" and not add_again.label_widget:isTruncated(),
            "Quick Define did not keep its independent add action")
        screen:shot(output .. "/ai-vocab-saved.png")
        local details = openSaved(reopened, 2, selected)
        assert(details.title == word and details.item.id == selected_card.id,
            "View cards did not open the chosen card")
        screen:shot(output .. "/ai-vocab-card.png")
        assert(details.book_label:find(card.book_title, 1, true)
            and not details.book_label:find("Renamed after the request", 1, true)
            and details.quote:find("【" .. word .. "】", 1, true),
            "View card did not display the captured source")
        local reading_position = reader.rolling.xpointer
        local quote = assert(details.source_quote)[1].dimen
        tap(quote.x + math.floor(quote.w / 2), quote.y + math.floor(quote.h / 2))
        local passage = assert(details._book_passage)
        assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(details))
        passage:handleEvent(Event:new("Back"))
        assert(UIManager:getTopmostVisibleWidget() == details and not details._book_passage
            and reader.rolling.xpointer == reading_position)
        details:handleEvent(Event:new("Close"))
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == reopened and _G.ActiveChatViewer == reopened
            and reopened.text:find(response, 1, true), "Closing Vocabulary did not return to the original answer")
        local reopened_details = openSaved(reopened, 2, response)
        assert(reopened_details.title == word and reopened_details.item.id == card.id
            and reopened_details._kindle_dialog_owner == reopened)
        UIManager:close(reopened)
        assert(not UIManager:isWidgetShown(reopened_details),
            "Closing an answer left its Vocabulary open")

        assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
        local existing_words = UIManager:getTopmostVisibleWidget()
        local another_answer = openDefinition()
        local other_details = openSaved(another_answer, 2, selected)
        assert(other_details.title == word and other_details._kindle_dialog_owner == another_answer)
        UIManager:close(another_answer)
        assert(not UIManager:isWidgetShown(other_details)
            and UIManager:getTopmostVisibleWidget() == existing_words,
            "Closing an answer did not restore the already open Vocabulary")
        existing_words:onClose()

        local last_answer, saved_button = openDefinition()
        local card_to_delete = openSaved(last_answer, 2, selected)
        deleteCard(card_to_delete)
        local remaining = UIManager:getTopmostVisibleWidget()
        assert(not notes.getCardById(selected_card.id) and notes.getCardById(card.id).note == response
            and remaining.item.id == card.id and not remaining.next_card,
            "Deleting one card did not show the remaining definition")
        deleteCard(remaining)
        assert(not notes.hasWord(word) and UIManager:getTopmostVisibleWidget() == last_answer
            and saved_button.text == "Add to Vocabulary" and not saved_button.label_widget:isTruncated(),
            "Deleting the last card did not retain the full Add to Vocabulary label")
        UIManager:close(last_answer)
    end, debug.traceback)
    restore_query()
    reader.doc_props = doc_props
    assert(ok, err)
end
