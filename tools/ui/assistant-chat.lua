local Device = require("device")
local dbg = require("dbg")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function observe(output, event, fields)
    if os.getenv("KINDLE_ASSISTANT_FLOW_EVIDENCE") ~= "1" then return end
    fields.event = event
    local file = assert(io.open(output .. "/assistant-chat-events.jsonl", "a"))
    assert(file:write(require("json").encode(fields), "\n"))
    file:close()
end

local function tap(x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{ x = x, y = y }, time = time.now(),
    }))
    UIManager:forceRePaint()
end

local function tapButton(button)
    local box = button.dimen
    tap(box.x + math.floor(box.w / 2), box.y + 2)
end

local function openMatchingCard(note)
    local card = UIManager:getTopmostVisibleWidget()
    while assert(card.item, "The Vocabulary card did not open").note ~= note do
        assert(card.next_card and card.next_card.enabled, "Missing Vocabulary card: " .. note)
        tapButton(card.next_card)
        card = UIManager:getTopmostVisibleWidget()
    end
    return card
end

local function selectDefinition(viewer, selected)
    local scroll = viewer.scroll_text_w
    local first, last
    if scroll.htmlbox_widget then
        local html = scroll.htmlbox_widget
        local page = html.document:openPage(html.page_number)
        local lines = page:getPageText()
        page:close()
        local words = {}
        for word in selected:gmatch("%S+") do words[#words + 1] = word end
        local function center(word)
            return Geom:new{
                x = html.dimen.x + math.floor((word.x0 + word.x1) / 2),
                y = html.dimen.y + math.floor((word.y0 + word.y1) / 2),
            }
        end
        for _, line in ipairs(lines) do
            for start = 1, #line - #words + 1 do
                local matched = true
                for index, word in ipairs(words) do
                    if line[start + index - 1].word ~= word then matched = false break end
                end
                if matched then first, last = center(line[start]), center(line[start + #words - 1]) break end
            end
            if first then break end
        end
    else
        local widget = assert(scroll.text_widget)
        local start, finish = assert(widget.text:find(selected, 1, true))
        local split = require("util").splitToChars
        local function center(byte)
            local index = #split(widget.text:sub(1, byte - 1)) + 1
            local x, y = widget:_getXYForCharPos(index)
            return Geom:new{
                x = widget.dimen.x + x + 1,
                y = widget.dimen.y + y + math.floor(widget.line_height_px / 2),
            }
        end
        first, last = center(start + 1), center(finish - 1)
    end
    assert(first and last, "Missing definition fixture: " .. selected)
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold", pos = first, time = time.now() }))
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold_pan", pos = last, time = time.now() }))
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold_release", pos = last, time = time.now() }))
    UIManager:forceRePaint()
    local menu = assert(viewer._text_selection_popup, "The answer selection did not open")
    local minimum = require("kindle_action_layout").target()
    local table_width = menu.buttontable.width
    for _, row in ipairs(menu.buttontable.buttons_layout) do
        local first, last = row[1].dimen, row[#row].dimen
        assert(last.x + last.w - first.x == table_width, "Selection row does not fill the popup")
        for _, button in ipairs(row) do
            local dimen = button.dimen
            assert(dimen.w >= minimum and dimen.h >= minimum, "Selection action touch target is too small")
            assert(math.abs(dimen.w - first.w) <= 1, "Selection actions have unequal column widths")
            if button.image then
                local icon = button.image.dimen
                assert(math.abs((dimen.x + dimen.w / 2) - (icon.x + icon.w / 2)) <= 1,
                    "Selection icon is off center")
            end
        end
    end
    return assert(menu:getButtonById("save_definition"), "The selection has no Save as definition command")
end

local function replaceQuery(query)
    local scope = require("koassistant_dialogs").launchArtifactChat
    for index = 1, debug.getinfo(scope, "u").nups do
        local name, original = debug.getupvalue(scope, index)
        if name == "queryChatGPT" then
            debug.setupvalue(scope, index, query)
            return function() debug.setupvalue(scope, index, original) end
        end
    end
    error("Could not install the local KOAssistant request fixture")
end

local function checkDelayedSelection(reader)
    local ReaderUI = require("apps/reader/readerui")
    local NetworkMgr = require("ui/network/manager")
    local Dialogs = require("koassistant_dialogs")
    local assistant = reader.koassistant
    local old_actions = assistant.settings:readSetting("highlight_menu_actions")
    local old_buttons = {}
    local registered = reader.highlight._highlight_buttons
    for id, callback in pairs(registered) do old_buttons[id] = callback end
    local original_reader, original_document = ReaderUI.instance, reader.document
    local original_network = NetworkMgr.runWhenOnline
    local original_extract = Dialogs.extractSurroundingContext
    local original_execute = rawget(assistant, "executeQuickAction")
    local ok, err = xpcall(function()
        assistant.settings:saveSetting("highlight_menu_actions", { "quick_define", "explain" })
        assistant:registerHighlightMenuActions()
        local pending, dispatched
        NetworkMgr.runWhenOnline = function(_, callback) pending = callback end
        Dialogs.extractSurroundingContext = function(owner, quote)
            assert(owner == reader and quote == "Original passage")
            return "Original nearby text"
        end
        assistant.executeQuickAction = function(_, action, quote, _, selection, nearby)
            assert(quote == "Original passage" and selection.text == quote and selection.pos0 == 42)
            assert(nearby == "Original nearby text")
            dispatched = action.id
        end
        for _, name in ipairs{ "quick_define", "explain" } do
            local factory
            for id, callback in pairs(registered) do
                if id:match("^90_%d%d_koassistant_" .. name .. "$") then factory = callback break end
            end
            assert(factory, "Selection action missing: " .. name)
            local function tapSelection()
                local highlight = {
                    selected_text = { text = "Original passage", pos0 = 42 },
                    onClose = function(self) self.selected_text = nil end,
                }
                pending, dispatched = nil, nil
                factory(highlight).callback()
                assert(not highlight.selected_text, "Selection overlay stayed open")
                return assert(pending, "Selection action never reached the network boundary")
            end

            tapSelection()()
            assert(dispatched == name, "Original selection was lost on reconnection")
            local finish_old_request = tapSelection()
            ReaderUI.instance, reader.document = {}, nil
            finish_old_request()
            assert(not dispatched, "Old selection dispatched after closing the original Reader: " .. name)
            ReaderUI.instance, reader.document = original_reader, original_document
            local finish_replaced_request = tapSelection()
            reader.document = { file = "/different.epub" }
            finish_replaced_request()
            assert(not dispatched, "Old selection dispatched against a different document: " .. name)
            reader.document = original_document
        end
    end, debug.traceback)
    ReaderUI.instance, reader.document = original_reader, original_document
    NetworkMgr.runWhenOnline = original_network
    Dialogs.extractSurroundingContext = original_extract
    assistant.executeQuickAction = original_execute
    assistant.settings:saveSetting("highlight_menu_actions", old_actions)
    for id in pairs(registered) do registered[id] = nil end
    for id, callback in pairs(old_buttons) do registered[id] = callback end
    assert(ok, err)
end

local function checkLiveComposerRotation(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local assistant = reader.koassistant
    local screen = Device.screen
    local original_rotation = screen:getRotationMode()
    local original_width = screen:getWidth()
    local passage = "A passage attached while writing."
    local draft = "Draft with an in-progress edit."
    local configuration = { features = {
        _focused_composer = true,
        _compose_nearby_text = "Nearby evidence.",
        _compose_include_nearby = true,
    } }

    local function run(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then finish(false, err) end
    end

    run(function()
        local compose = Dialogs.showChatGPTDialog(reader, passage, configuration, nil, assistant)
        compose:setInputText(draft, true)
        compose._input_widget:moveCursorToCharPos(9)
        assert(compose:isKeyboardVisible())
        local old_show, replacements = UIManager.show, 0
        UIManager.show = function(self, widget, ...)
            if widget.title == "Ask AI…" then
                replacements = replacements + 1
                assert(replacements == 1, "Rotation repeatedly opened new composers during event dispatch")
            end
            return old_show(self, widget, ...)
        end
        local rotated, err = xpcall(function()
            UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
        end, debug.traceback)
        UIManager.show = old_show
        assert(rotated, err)
        assert(screen:getWidth() ~= original_width, "Open composer prevented screen rotation")
        UIManager:scheduleIn(0.3, function()
            run(function()
                local resized = assert(assistant.current_input_dialog, "Composer disappeared during rotation")
                assert(resized ~= compose and UIManager:isWidgetShown(resized), "Composer did not reflow")
                assert(resized.screen_width == screen:getWidth() and resized.screen_height == screen:getHeight())
                assert(resized:getInputText() == draft and resized._input_widget.charpos == 9)
                assert(resized:isKeyboardVisible() and configuration.features._compose_include_nearby)
                screen:shot(output .. "/chat-composer-rotated.png")
                resized.button_table:getButtonById("attached_passage").callback()
                local options = UIManager:getTopmostVisibleWidget()
                options.button_table:getButtonById("nearby_text").callback()
                assert(not resized:isKeyboardVisible() and configuration.features._compose_include_nearby)
                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                UIManager:scheduleIn(0.3, function()
                    run(function()
                        local restored = assert(assistant.current_input_dialog)
                        local rotated_options = UIManager:getTopmostVisibleWidget()
                        assert(rotated_options.title == options.title and rotated_options ~= options,
                            "Request options became detached from the rotated composer")
                        assert(not UIManager:isWidgetShown(options), "Old request options remained on screen")
                        assert(configuration.features._compose_include_nearby
                            and rotated_options.button_table:getButtonById("nearby_text").text == "Nearby text: excluded",
                            "Rotation lost an unconfirmed option")
                        rotated_options.button_table:getButtonById("apply").callback()
                        assert(not configuration.features._compose_include_nearby and restored:isKeyboardVisible())
                        assert(restored:getInputText() == draft and restored._input_widget.charpos == 9)
                        restored.button_table:getButtonById("attached_passage").callback()
                        local closing_options = UIManager:getTopmostVisibleWidget()
                        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
                        UIManager:close(restored)
                        UIManager:scheduleIn(0.3, function()
                            run(function()
                                assert(not assistant.current_input_dialog, "Pending rotation resurrected a closed composer")
                                assert(not UIManager:isWidgetShown(closing_options), "Closed composer left request options open")
                                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                                finish(true)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end

local function checkLiveReplyRotation(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local launch = Dialogs.launchArtifactChat
    local screen = Device.screen
    local original_rotation = screen:getRotationMode()
    local original_width = screen:getWidth()
    local query_index, original_query
    local index = 1
    while true do
        local name, value = debug.getupvalue(launch, index)
        if not name then break end
        if name == "queryChatGPT" then
            query_index, original_query = index, value
            break
        end
        index = index + 1
    end

    local function run(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then
            if query_index then debug.setupvalue(launch, query_index, original_query) end
            finish(false, err)
        end
    end

    run(function()
        assert(query_index, "Could not install the local reply fixture")
        local pending, calls
        calls = 0
        debug.setupvalue(launch, query_index, function(messages, _, callback)
            calls = calls + 1
            if calls == 1 then
                callback(true, "Original answer before rotation.")
            else
                assert(not pending, "More than one request was submitted")
                local sent = messages[#messages].content
                assert(sent:find("Nearby text:\nNearby evidence for Reply.", 1, true),
                    "Reply did not send the applied nearby text")
                pending = callback
            end
        end)
        launch("Original question", "An artifact.", "Fixture", reader,
            { features = { auto_save_all_chats = false, _compose_nearby_text = "Nearby evidence for Reply." } },
            reader.koassistant)
        local original = assert(_G.ActiveChatViewer)
        original.original_highlighted_text = "Original passage for Reply."
        original:askAnotherQuestion()
        local compose = assert(original._reply_dialog)
        compose:setInputText("Single reply during rotation", true)
        original:showAttachedPassage(compose, true)
        local options = UIManager:getTopmostVisibleWidget()
        options.button_table:getButtonById("nearby_text").callback()
        assert(not original.include_reply_nearby)
        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
        assert(screen:getWidth() ~= original_width, "Screen did not rotate")

        UIManager:scheduleIn(0.3, function()
            run(function()
                local rotated = assert(_G.ActiveChatViewer)
                local reopened_options = UIManager:getTopmostVisibleWidget()
                assert(reopened_options.title == options.title and reopened_options ~= options,
                    "Rotation discarded the unconfirmed Reply options")
                assert(not rotated.include_reply_nearby and not UIManager:isWidgetShown(options))
                assert(reopened_options.button_table:getButtonById("nearby_text").text == "Nearby text: included")
                reopened_options.button_table:getButtonById("apply").callback()
                assert(rotated.include_reply_nearby and not original.include_reply_nearby,
                    "Apply updated the old Reply owner")
                local reopened = assert(rotated._reply_dialog)
                assert(reopened:getInputText() == "Single reply during rotation" and reopened:isKeyboardVisible())
                observe(output, "rotation-draft", {
                    draft = reopened:getInputText(), keyboard = reopened:isKeyboardVisible(),
                    nearby = rotated.include_reply_nearby,
                })
                reopened.button_table:getButtonById("send").callback()
                assert(pending, "Reply did not reach the local request fixture")

                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                local complete = pending
                pending = nil
                complete(true, "Reply arrived while rotating.")
                debug.setupvalue(launch, query_index, original_query)
                UIManager:scheduleIn(0.3, function()
                    run(function()
                        local restored = assert(_G.ActiveChatViewer)
                        assert(restored ~= rotated and UIManager:isWidgetShown(restored), "Chat did not reflow")
                        assert(restored._message_history:getAssistantTurnCount() == 2, "Reply was lost from history")
                        assert(restored.text:find("Reply arrived while rotating.", 1, true),
                            "Reply saved in history is missing from the rotated viewer")
                        assert(not restored.reply_draft, "Sent draft reappeared after rotation")
                        assert(restored.include_reply_nearby, "Rotation lost the applied Reply setting")
                        assert(calls == 2, "A rotation submitted a duplicate request")
                        observe(output, "rotation-reply", {
                            answer = restored.text, requests = calls,
                            turns = restored._message_history:getAssistantTurnCount(),
                            draft = restored.reply_draft or "",
                        })
                        screen:shot(output .. "/chat-reply-rotated.png")
                        restored:showReplyFailure("Test failure before rotation", "Part of a reply.")
                        local previous_failure = UIManager:getTopmostVisibleWidget()
                        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
                        UIManager:scheduleIn(0.3, function()
                            run(function()
                                local chat = assert(_G.ActiveChatViewer)
                                local failure = UIManager:getTopmostVisibleWidget()
                                assert(not UIManager:isWidgetShown(previous_failure)
                                    and failure.text == "Test failure before rotation\n\nPart of a reply.",
                                    "Partial answer did not follow its rotated Chat")
                                UIManager:close(chat)
                                assert(not UIManager:isWidgetShown(failure), "Rotated Chat left its partial answer open")
                                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                                finish(true)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end

local function checkDefinitionVocabulary(reader, point, output, single_card)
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
    local function checkSingleCard(first)
        local function tapLabel(viewer, text)
            local buttons = viewer.button_table or viewer.buttontable
            for _, row in ipairs(buttons.buttons_layout) do
                for _, button in ipairs(row) do
                    if button.text == text then
                        tapButton(button)
                        return
                    end
                end
            end
            error("Missing card action " .. text)
        end
        local card = assert(notes.getCard(word))
        assert(card.note == "Quick Define response" and card.source == first._vocabulary_entry.source,
            "Quick Define did not store only the selected definition with its source")
        local notification = UIManager:getTopmostVisibleWidget()
        if notification ~= first then UIManager:close(notification) end
        UIManager:close(first)

        local reopened, view = openDefinition()
        assert(view.enabled and view.text == "View card" and not view.label_widget:isTruncated(), "Quick Define did not reload the saved card state")
        screen:shot(output .. "/ai-vocab-saved.png")
        tapButton(view)
        local details = UIManager:getTopmostVisibleWidget()
        assert(details.title == word,
            "View card did not open the saved word")
        screen:shot(output .. "/ai-vocab-card.png")
        tapLabel(details, "Source details")
        local source_view = UIManager:getTopmostVisibleWidget()
        assert(source_view.title == "Source details" and not source_view.text:find("Renamed after the request", 1, true))
        local reading_position = reader.rolling.xpointer
        tapLabel(source_view, "View in book")
        local passage = assert(details._book_passage)
        assert(UIManager:getTopmostVisibleWidget() == passage and not UIManager:isWidgetShown(source_view))
        passage:handleEvent(Event:new("Back"))
        assert(UIManager:getTopmostVisibleWidget() == details and not details._book_passage
            and reader.rolling.xpointer == reading_position)
        details:handleEvent(Event:new("Close"))
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == reopened and _G.ActiveChatViewer == reopened
            and reopened.text:find(response, 1, true), "Closing Vocabulary did not return to the original answer")
        tapButton(view)
        local reopened_details = UIManager:getTopmostVisibleWidget()
        assert(reopened_details.title == word and reopened_details._kindle_dialog_owner == reopened)
        UIManager:close(reopened)
        assert(not UIManager:isWidgetShown(reopened_details),
            "Closing an answer left its Vocabulary card open")

        assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
        local existing_words = UIManager:getTopmostVisibleWidget()
        local another_answer, saved = openDefinition()
        tapButton(saved)
        local other_details = UIManager:getTopmostVisibleWidget()
        assert(other_details.title == word and other_details._kindle_dialog_owner == another_answer)
        UIManager:close(another_answer)
        assert(not UIManager:isWidgetShown(other_details) and UIManager:getTopmostVisibleWidget() == existing_words,
            "Closing an answer did not restore the already open Vocabulary")
        existing_words:onClose()

        local last_answer, saved_button = openDefinition()
        tapButton(saved_button)
        local card_to_delete = UIManager:getTopmostVisibleWidget()
        deleteCard(card_to_delete)
        assert(not notes.hasWord(word) and UIManager:getTopmostVisibleWidget() == last_answer
            and saved_button.text == "Add to Vocabulary" and not saved_button.label_widget:isTruncated(),
            "Deleting the card did not restore the full Add to Vocabulary label")
        UIManager:close(last_answer)
    end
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
            return checkSingleCard(first)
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

local function checkReplacementRequests(reader, point, output, single_card)
    local Dialogs = require("koassistant_dialogs")
    local Actions = require("prompts.actions")
    local quick, deep, translate = Actions.special.quick_define, Actions.special.deep, Actions.special.translate
    local wiki = Actions.highlight.wiki
    local plugin = reader.koassistant
    local service = plugin.action_service
    local original_actions = rawget(service, "getDictionaryPopupActionObjects")
    local original_languages = rawget(plugin, "getCombinedLanguages")
    local quote, nearby = "Unique reading term", "Distinct sentence surrounding the term."
    local book_selection
    if not single_card then
        reader.highlight:onHold(nil, { pos = point })
        book_selection = assert(reader.highlight.selected_text)
        reader.highlight:onClose()
    end
    local request, complete
    local restore = replaceQuery(function(messages, config, callback)
        assert(not complete, "Multiple replacement requests are in progress")
        request = { prompt = messages[#messages].content, features = config.features }
        complete = callback
        return { _streaming = true }
    end)
    local function respond(...)
        local callback = assert(complete, "The replacement did not start a provider request")
        complete = nil
        callback(...)
        UIManager:forceRePaint()
    end
    local function current(text)
        local viewer = assert(_G.ActiveChatViewer)
        assert(viewer.text:find(text, 1, true) and UIManager:isWidgetShown(viewer))
        return viewer
    end
    local function showMore(viewer)
        tapButton(assert(viewer.button_table:getButtonById("dictionary_actions")))
        return assert(viewer._actions_menu)
    end
    local function assertPending(owner, opts)
        assert(complete and _G.ActiveChatViewer == owner and UIManager:isWidgetShown(owner),
            opts.label .. " closed the current answer before completion")
        assert(request.prompt:find(quote, 1, true), "Replacement lost the selected passage")
        if opts.nearby ~= nil then
            assert(request.features.dictionary_context_mode == (opts.nearby and "paragraph" or "none")
                and (request.prompt:find(nearby, 1, true) ~= nil) == opts.nearby,
                "Replacement changed the current answer context")
        end
        if opts.language then
            assert(request.features.translation_language == opts.language
                and request.prompt:find(opts.language, 1, true), "Replacement requested the wrong translation language")
        end
    end
    local function tapLabel(menu, text)
        for _, row in ipairs(menu.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == text then
                    tapButton(button)
                    return
                end
            end
        end
        error("Missing replacement option: " .. text)
    end
    local ok, err = xpcall(function()
        service.getDictionaryPopupActionObjects = function() return { quick, deep, wiki } end
        plugin.getCombinedLanguages = function() return { "English", "Russian" } end
        local notes = assert(package.loaded.vocab_notes)
        local headword = "Break new ground"
        Dialogs.executeDirectAction(reader, Actions.special.dictionary, headword, { features = {
            dictionary_text_mode = true, auto_save_all_chats = false, selection_data = book_selection,
        } }, plugin)
        respond(true, "Make an original discovery in a particular field.")
        local dictionary = current("Make an original discovery")
        assert(dictionary.title == "Dict AI")
        tapButton(selectDefinition(dictionary, "original discovery"))
        if single_card then
            local definition = assert(notes.getCard(headword:upper()))
            assert(definition.word == headword and definition.note == "original discovery"
                and dictionary.button_table:getButtonById("vocab_add").text == "View card",
                "Dict AI did not save the selected fragment to its original expression")
            if UIManager:getTopmostVisibleWidget() ~= dictionary then UIManager:close(UIManager:getTopmostVisibleWidget()) end
        else
            local definition = assert(notes.getCard(book_selection.text))
            assert(not notes.hasWord(headword) and definition.word == book_selection.text
                and definition.note == "original discovery"
                and definition.definition_kind == "ai" and definition.definition_word == headword
                and dictionary.button_table:getButtonById("vocab_add").text == "Add to Vocabulary",
                "Dict AI did not save the selected fragment to its original expression")
            if UIManager:getTopmostVisibleWidget() ~= dictionary then UIManager:close(UIManager:getTopmostVisibleWidget()) end
            tapButton(dictionary.button_table:getButtonById("vocab_add"))
            local choice = UIManager:getTopmostVisibleWidget()
            assert(choice.comparison and choice.item.id == definition.id
                and choice.comparison.entry.definition_word == headword)
            choice:onClose()
            assert(UIManager:getTopmostVisibleWidget() == dictionary)
        end
        UIManager:close(dictionary)

        local expression = "A reading expression"
        Dialogs.executeDirectAction(reader, Actions.highlight.explain, expression, { features = {
            auto_save_all_chats = false, selection_data = book_selection,
        } }, plugin)
        respond(true, "A shorter explanation appears here.")
        local explanation = current("A shorter explanation")
        tapButton(selectDefinition(explanation, "shorter explanation"))
        if single_card then
            assert(notes.getDefinition(expression) == "shorter explanation",
                "Explain did not save its selected fragment against the original expression")
        else
            local explained = assert(notes.getCard(expression))
            assert(explained.note == "shorter explanation" and explained.definition_kind == "koassistant",
                "Explain did not save its selected fragment and definition source")
        end
        if UIManager:getTopmostVisibleWidget() ~= explanation then UIManager:close(UIManager:getTopmostVisibleWidget()) end
        UIManager:close(explanation)

        local config = { features = {
            dictionary_context = nearby, dictionary_context_mode = "paragraph", auto_save_all_chats = false,
        } }
        Dialogs.executeDirectAction(reader, quick, quote, config, plugin)
        respond(true, "Previous definition")
        local original = current("Previous definition")
        tapButton(assert(showMore(original):getButtonById("regenerate")))
        assert(original._actions_menu):onClose()
        UIManager:forceRePaint()
        tapButton(showMore(original):getButtonById("switch_action"))
        local switch = { label = "Switch Action", nearby = true }
        assertPending(original, switch)
        assert(request.features.dictionary_view and not request.features.compact_view,
            "Switch Action leaked the previous compact view into Deep Analysis")
        respond(false, nil, "Simulated connection error", nil, nil, "Incomplete analysis", false)
        local failed = UIManager:getTopmostVisibleWidget()
        assert(failed.text == "Simulated connection error\n\nIncomplete analysis" and current("Previous definition") == original)
        observe(output, "connection-failure", { message = failed.text, previous = original.text })
        Device.screen:shot(output .. "/ai-switch-action-failed.png")
        tapButton(failed.button_table:getButtonById("retry"))
        assertPending(original, switch)
        service.getDictionaryPopupActionObjects = function()
            return { quick, deep, Actions.special.dictionary, wiki }
        end
        respond(true, "Completed linguistic analysis")
        local updated = current("Completed linguistic analysis")
        assert(updated.dictionary_view and not updated.compact_view and not UIManager:isWidgetShown(original))
        selectDefinition(updated, "linguistic analysis")
        observe(output, "retried-answer", { answer = updated.text, old_visible = UIManager:isWidgetShown(original) == true })
        assert(updated._text_selection_popup:onClose())
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/ai-switch-action-success.png")
        tapButton(showMore(updated):getButtonById("switch_action"))
        local chooser = assert(updated._actions_menu)
        assert(chooser.title == "Switch action")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/ai-dictionary-switch-action.png")
        tapLabel(chooser, "Quick Define")
        assertPending(updated, switch)
        UIManager:close(updated)
        respond(true, "Result after the answer was closed")
        assert(not _G.ActiveChatViewer and UIManager:getTopmostVisibleWidget() == reader,
            "A late result reopened the answer after closing")
        observe(output, "closed-chat", {
            viewer_active = _G.ActiveChatViewer ~= nil, returned_to_book = UIManager:getTopmostVisibleWidget() == reader,
        })

        Dialogs.executeDirectAction(reader, translate, quote, { features = {
            translation_language = "English", translation_use_primary = false, auto_save_all_chats = false,
            selection_data = not single_card and { text = quote, pos0 = book_selection.pos0, pos1 = book_selection.pos1 } or nil,
        } }, plugin)
        respond(true, "Previous translation")
        local previous_translation = current("Previous translation")
        local function openTranslationMenu(viewer)
            tapButton(viewer._titlebar.left_button)
            return assert(viewer._actions_menu)
        end
        local menu = openTranslationMenu(previous_translation)
        local menu_icon = previous_translation._titlebar.left_button.image.dimen
        assert(menu:getContentSize().y == menu_icon.y + menu_icon.h,
            "AI Translate settings should open at the bottom of their icon when they fit")
        Device.screen:shot(output .. "/ai-translate-settings.png")
        local language_button = assert(menu:getButtonById("change_language"))
        assert(language_button.text == "Translate to Russian")
        tapButton(language_button)
        assert(not previous_translation._actions_menu, "One alternative language opened a picker")
        local language = { label = "Translate Language", language = "Russian" }
        assertPending(previous_translation, language)
        respond(false, nil, "Cancelled", nil, nil, "Incomplete translation", true)
        local stopped = UIManager:getTopmostVisibleWidget()
        assert(stopped.title == "Stopped · partial answer" and stopped.text == "Incomplete translation"
            and current("Previous translation") == previous_translation
            and previous_translation.configuration.features.translation_language == "English")
        Device.screen:shot(output .. "/ai-translate-language-stopped.png")
        tapButton(stopped.button_table:getButtonById("retry"))
        assertPending(previous_translation, language)
        respond(false, nil, "Cancelled before output", nil, nil, nil, true)
        local empty_stop = UIManager:getTopmostVisibleWidget()
        assert(empty_stop.text == "Regeneration stopped." and current("Previous translation") == previous_translation)
        empty_stop.ok_callback()
        UIManager:close(empty_stop)
        assertPending(previous_translation, language)
        respond(false, nil, "Unavailable target")
        local unavailable = UIManager:getTopmostVisibleWidget()
        assert(unavailable.cancel_text == "Keep answer" and current("Previous translation") == previous_translation)
        unavailable.ok_callback()
        UIManager:close(unavailable)
        assertPending(previous_translation, language)
        respond(true, "Completed translation")
        local translated = current("Completed translation")
        assert(translated.translate_view and translated.configuration.features.translation_language == "Russian"
            and not UIManager:isWidgetShown(previous_translation))
        local toolbar = translated.button_table
        assert(#toolbar.buttons_layout == 1 and #toolbar.buttons_layout[1] == (single_card and 2 or 3),
            "AI Translate should display only available actions in one toolbar row")
        local copy_button = assert(toolbar:getButtonById("copy_chat"))
        local save_card = assert(toolbar:getButtonById("vocab_add"))
        assert(copy_button.icon == "hl.copy" and save_card.text == "Add to Vocabulary"
            and not save_card.label_widget:isTruncated())
        Device.screen:shot(output .. "/ai-translate-save-card.png")
        tapButton(copy_button)
        assert(Device.input.getClipboardText():find("Completed translation", 1, true))
        UIManager:close(UIManager:getTopmostVisibleWidget())
        tapButton(save_card)
        local saved = assert(notes.getCard(quote:lower()))
        assert(saved.word == quote and saved.note == "Completed translation" and (single_card or saved.definition_kind == "ai_translation")
            and not notes.hasWord("Unique"), "AI Translate did not save the whole selection and latest answer")
        local notice = UIManager:getTopmostVisibleWidget()
        if notice ~= translated then UIManager:close(notice) end
        local save_selection = selectDefinition(translated, "Completed")
        Device.screen:shot(output .. "/ai-translate-save-definition.png")
        tapButton(save_selection)
        if single_card then
            local compare = UIManager:getTopmostVisibleWidget()
            assert(compare.title == "Compare definitions")
            tapLabel(compare, "Keep current")
            assert(notes.getDefinition(quote) == "Completed translation")
            tapButton(save_selection)
            compare = UIManager:getTopmostVisibleWidget()
            assert(compare.title == "Compare definitions")
            tapLabel(compare, "Replace definition")
            assert(notes.getDefinition(quote:upper()) == "Completed" and not translated._text_selection_popup,
                "AI Translate did not replace the definition with the selected fragment")
            observe(output, "selected-action", {
                quote = saved.word, fragment = notes.getDefinition(quote:upper()),
            })
            notice = UIManager:getTopmostVisibleWidget()
            if notice ~= translated then UIManager:close(notice) end
            local view_card = assert(toolbar:getButtonById("vocab_add"))
            assert(view_card == save_card and view_card.text == "View card")
            tapButton(view_card)
            local card = UIManager:getTopmostVisibleWidget()
            assert(card.title == quote and card.text:find("Completed", 1, true)
                and not card.text:find("Completed translation", 1, true))
            Device.screen:shot(output .. "/ai-translate-vocabulary-card.png")
            UIManager:close(card)
        else
            local comparison = UIManager:getTopmostVisibleWidget()
            assert(comparison.comparison and comparison.item.id == saved.id)
            comparison:onClose()
            assert(UIManager:getTopmostVisibleWidget() == translated._text_selection_popup
                and notes.getCardById(saved.id).note == "Completed translation"
                and #notes.getCards(quote) == 1, "Cancelling changed the saved answer or closed its menu")
            tapButton(save_selection)
            comparison = UIManager:getTopmostVisibleWidget()
            assert(comparison.comparison and comparison.item.id == saved.id)
            tapButton(comparison.button_table:getButtonById("add_new_card"))
            local cards = assert(notes.getCards(quote:upper()))
            assert(#cards == 2 and notes.getCardById(saved.id).note == "Completed translation"
                and not translated._text_selection_popup,
                "AI Translate did not keep the full answer when saving a fragment")
            notice = UIManager:getTopmostVisibleWidget()
            if notice ~= translated then UIManager:close(notice) end
            local view_card = assert(toolbar:getButtonById("vocab_add"))
            assert(view_card == save_card and view_card.text == "View card")
            tapButton(view_card)
            local card = openMatchingCard("Completed")
            assert(card.title == quote and card.item.note == "Completed" and card.item.id ~= saved.id)
            assert(card.item.definition_kind == "ai_translation"
                and card.scroll_text_w.text_widget.definition_source.text == "Definition source: AI translation")
            Device.screen:shot(output .. "/ai-translate-vocabulary-card.png")
            UIManager:close(card)
            assert(UIManager:getTopmostVisibleWidget() == translated)

            -- Replace the fragment in both directions without touching the full answer.
            local fragment = card.item
            for _, selected in ipairs({ "translation", "Completed" }) do
                tapButton(selectDefinition(translated, selected))
                comparison = openMatchingCard(fragment.note)
                assert(comparison.comparison and comparison.item.id == fragment.id)
                tapButton(assert(comparison.button_table:getButtonById("replace_card")))
                fragment = assert(notes.getCardById(fragment.id))
                assert(fragment.note == selected and fragment.definition_kind == "ai_translation"
                    and fragment.definition_word == quote and fragment.source == saved.source
                    and #notes.getCards(quote:upper()) == 2 and notes.getCardById(saved.id).note == saved.note
                    and not translated._text_selection_popup, "AI Translate replaced the wrong definition")
                notice = UIManager:getTopmostVisibleWidget()
                if notice ~= translated then UIManager:close(notice) end
                assert(UIManager:getTopmostVisibleWidget() == translated)
            end
            observe(output, "selected-action", { quote = saved.word, fragment = fragment.note })
        end
        UIManager:close(translated)

        reader.highlight:onHold(nil, { pos = point })
        local selection = assert(reader.highlight.selected_text)
        reader.highlight:clear()
        Dialogs.executeDirectAction(reader, translate, selection.text, { features = {
            selection_data = selection, translate_hide_highlight_mode = "always_hide",
            translation_language = "English", translation_use_primary = false, auto_save_all_chats = false,
            translate_note_content = "response",
        } }, plugin)
        respond(true, "A person who reads.")
        local passage_translation = current("A person who reads.")
        assert(passage_translation.translate_hide_quote)
        local original = assert(openTranslationMenu(passage_translation):getButtonById("toggle_quote"))
        assert(original.text == "Show Original")
        tapButton(original)
        assert(not passage_translation.translate_hide_quote and passage_translation.text:find(selection.text, 1, true))
        local markdown = passage_translation.render_markdown
        tapButton(assert(openTranslationMenu(passage_translation):getButtonById("toggle_markdown")))
        assert(passage_translation.render_markdown ~= markdown)
        tapButton(assert(openTranslationMenu(passage_translation):getButtonById("toggle_markdown")))
        assert(passage_translation.render_markdown == markdown)
        local note_button = assert(passage_translation.button_table:getButtonById("save_to_note"))
        assert(note_button.icon == "hl.note" and note_button.enabled)
        local target = require("kindle_action_layout").target()
        local row = passage_translation.button_table.buttons_layout
        assert(#row == 1 and #row[1] == 3)
        for _, button in ipairs(row[1]) do
            assert(button.dimen.w >= target and button.dimen.h >= target, "AI Translate touch target is too small")
        end
        Device.screen:shot(output .. "/ai-translate-toolbar.png")
        menu = openTranslationMenu(passage_translation)
        local settings_height = menu:getContentSize().h
        tapButton(assert(menu:getButtonById("more_settings")))
        local more_settings = assert(passage_translation._actions_menu)
        assert(more_settings ~= menu and more_settings:getButtonById("font_size")
            and more_settings:getButtonById("alignment"), "AI Translate hid text settings")
        assert(more_settings:onClose())
        assert(menu:onClose())
        UIManager:forceRePaint()

        -- Leave less room below the icon than the menu needs, as after dragging the viewer down.
        local screen = Device.screen
        local icon = passage_translation._titlebar.left_button.image.dimen
        local shift = screen:getHeight() - math.floor(settings_height / 2) - icon.y - icon.h
        passage_translation.movable:_moveBy(0, shift)
        UIManager:forceRePaint()
        menu = openTranslationMenu(passage_translation)
        local box = menu:getContentSize()
        icon = passage_translation._titlebar.left_button.image.dimen
        assert(box.y >= 0 and box.y + box.h == icon.y,
            "AI Translate settings should attach to the top of their icon when there is no room below")
        screen:shot(output .. "/ai-translate-settings-above.png")
        UIManager:close(menu)
        passage_translation.movable:_moveBy(0, -shift)
        UIManager:forceRePaint()

        local annotations = reader.annotation.annotations
        local annotation_count = #annotations
        tapButton(note_button)
        local note_editor
        for _, window in ipairs(UIManager._window_stack) do
            if window.widget.title == "Edit note" and window.widget._input_widget then
                note_editor = window.widget
            end
        end
        assert(note_editor and note_editor:getInputText() == "A person who reads."
            and #annotations == annotation_count + 1 and not UIManager:isWidgetShown(passage_translation),
            string.format("Expected an editor with the translation: input %q, annotations %d (was %d), viewer open %s",
                note_editor and note_editor:getInputText() or "", #annotations, annotation_count,
                tostring(UIManager:isWidgetShown(passage_translation))))
        tapButton(assert(note_editor.button_table:getButtonById("close")))
        assert(#annotations == annotation_count and UIManager:getTopmostVisibleWidget() == reader,
            "Cancelling the translation note should return to reading")

        -- Built-in AI Wiki stays out of the compact chooser but uses the same direct-action entry point.
        assert(wiki.exclude_from_compact)
        Dialogs.executeDirectAction(reader, quick, quote, config, plugin)
        respond(true, "Answer beneath AI Wiki request")
        local prior = current("Answer beneath AI Wiki request")
        Dialogs.executeDirectAction(reader, wiki, quote, config, plugin, prior)
        assertPending(prior, { label = "AI Wiki" })
        respond(false, nil, "Wiki interrupted", nil, nil, "Partial encyclopedia entry", true)
        stopped = UIManager:getTopmostVisibleWidget()
        assert(stopped.title == "Stopped · partial answer" and stopped.text == "Partial encyclopedia entry"
            and current("Answer beneath AI Wiki request") == prior)
        tapButton(stopped.button_table:getButtonById("retry"))
        assertPending(prior, { label = "AI Wiki" })
        respond(true, "Completed encyclopedia entry")
        local article = UIManager:getTopmostVisibleWidget()
        assert(article.simple_view and article.text:find("Completed encyclopedia entry", 1, true)
            and not UIManager:isWidgetShown(prior))
        UIManager:close(article)
        Dialogs.executeDirectAction(reader, quick, quote, config, plugin)
        respond(true, "Answer beneath cached AI Wiki")
        prior = current("Answer beneath cached AI Wiki")
        Dialogs.executeDirectAction(reader, wiki, quote, config, plugin, prior)
        article = UIManager:getTopmostVisibleWidget()
        assert(not complete and article.simple_view and article.text:find("Completed encyclopedia entry", 1, true)
            and not UIManager:isWidgetShown(prior), "Cached AI Wiki did not replace the answer directly")
        UIManager:close(article)
    end, debug.traceback)
    restore()
    service.getDictionaryPopupActionObjects = original_actions
    plugin.getCombinedLanguages = original_languages
    assert(ok, err)
end

local function checkDefinitionRequestOptions(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local action = assert(require("prompts.actions").special.quick_define)
    local translate = require("koassistant_gettext")
    local screen = Device.screen
    local rotation = screen:getRotationMode()
    local other_rotation = (rotation + 1) % 4
    local nearby = "The old navigation chart records the currents and rocks along the coast."
    local quote = "currents"
    local initial_answer = "Here, currents are flows of seawater along the coast."
    local restored_answer = "Regenerated definition from the restored option."
    local calls, complete = {}, nil
    local restore_query
    local settings = reader.koassistant.settings
    local defaults = settings:readSetting("reading_request_nearby")
    local builtin_overrides = settings:readSetting("builtin_action_overrides")
    settings:delSetting("builtin_action_overrides")
    local test_config = { features = {
        dictionary_context = nearby, dictionary_context_mode = "paragraph", auto_save_all_chats = false,
    } }

    local function done(ok, problem)
        settings:saveSetting("reading_request_nearby", defaults)
        settings:saveSetting("builtin_action_overrides", builtin_overrides)
        reader.koassistant.action_service.actions_cache = nil
        settings:flush()
        if restore_query then restore_query() end
        finish(ok, problem)
    end
    local function run(step)
        local ok, err = xpcall(step, debug.traceback)
        if not ok then done(false, err) end
    end
    local function checkBookText(owner, included, shot)
        local status = translate(included and "Sent: selected and nearby text" or "Sent: selected text only")
        local header = owner._titlebar
        local subtitle = header.subtitle_widget
        assert(subtitle.text == status .. "  ›" and not subtitle:isTruncated())
        if shot then screen:shot(output .. "/" .. shot .. "-answer.png") end
        local area = owner:getSentBookTextTouchArea()
        local minimum = require("koassistant_ui.action_grid").target()
        local start_x = header.dimen.x + header.inner_subtitle_group[1]:getSize().w
        assert(area.w >= minimum and area.h >= minimum and start_x >= area.x
            and start_x + subtitle:getSize().w <= area.x + area.w)
        local y = header.dimen.y + header.title_group[1]:getSize().h
            + header.inner_title_group:getSize().h + header.title_subtitle_v_padding
        tap(start_x + 1, y + math.floor(subtitle:getSize().h / 2))
        local sent = assert(owner._actions_menu)
        assert(sent.frame.dimen.y > header.dimen.y + header.dimen.h,
            "The source panel meets the answer header border")
        local footer = owner.button_table:getButtonById("dictionary_actions").dimen
        assert(sent.frame.dimen.y + sent.frame.dimen.h < footer.y,
            "The source panel overlaps the answer footer")
        local expected = translate("Selected text") .. "\n" .. quote
        if included then expected = expected .. "\n\n" .. translate("Nearby text") .. "\n" .. nearby end
        assert(sent.title == translate("Book text sent") and sent.text == expected
            and not sent.button_table:getButtonById("with_nearby") and not complete)
        if shot then screen:shot(output .. "/" .. shot .. "-source.png") end
        tapButton(assert(sent.button_table:getButtonById("close")))
        assert(UIManager:getTopmostVisibleWidget() == owner and not owner._actions_menu)
    end
    local function getOptions(owner)
        tapButton(assert(owner.button_table:getButtonById("dictionary_actions")))
        assert(not owner._actions_menu:getButtonById("selected_passage")
            and not owner._actions_menu:getButtonById("sent_book_text"))
        screen:shot(output .. "/ai-definition-request-menu.png")
        tapButton(assert(owner._actions_menu:getButtonById("regenerate")))
        local options = assert(owner._actions_menu)
        assert(options.title == "Regenerate" and UIManager:getTopmostVisibleWidget() == options)
        assert(not options.show_menu and not options.titlebar.left_button
            and options.frame.dimen.h < screen:getHeight() * 0.7)
        assert(options.button_table:getButtonById("selection_only")
            and options.button_table:getButtonById("with_nearby")
            and not options.button_table:getButtonById("nearby_default"))
        return options
    end
    local function response(...)
        local callback = assert(complete, "Regenerate did not submit a request")
        complete = nil
        callback(...)
        UIManager:forceRePaint()
    end
    local function assertRequest(index, expected_nearby, expected_mode)
        assert(#calls == index, "Unexpected number of requests after changing definition options")
        local request = calls[index]
        assert(request.text:find(quote, 1, true), "Regenerate lost the original selection")
        assert((request.text:find(nearby, 1, true) ~= nil) == expected_nearby,
            "Regenerate sent the wrong nearby text")
        assert(request.mode == expected_mode, "Regenerate sent the wrong context mode")
    end
    local function changeRotation(mode, step)
        UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
        UIManager:scheduleIn(0.3, function()
            run(function()
                UIManager:forceRePaint()
                step(assert(_G.ActiveChatViewer))
            end)
        end)
    end

    run(function()
        restore_query = replaceQuery(function(messages, config, callback)
            assert(not complete, "Multiple definition requests are in progress")
            calls[#calls + 1] = { text = messages[#messages].content, mode = config.features.dictionary_context_mode }
            complete = callback
            return { _streaming = true }
        end)
        Dialogs.executeDirectAction(reader, action, quote, test_config, reader.koassistant)
        assertRequest(1, true, "paragraph")
        response(true, initial_answer)
        local original = assert(_G.ActiveChatViewer)
        checkBookText(original, true, "ai-definition-sent-context")
        local options = getOptions(original)
        assert(options.text == "Nearby text used\n" .. nearby)
        screen:shot(output .. "/ai-definition-nearby.png")
        changeRotation(other_rotation, function(rotated)
            local rotated_options = assert(rotated._actions_menu)
            assert(rotated ~= original and rotated.text:find(initial_answer, 1, true)
                and not UIManager:isWidgetShown(options) and rotated_options.text == options.text,
                "Rotation lost the available definition actions or context")
            screen:shot(output .. "/ai-definition-request-options-rotated.png")
            rotated_options:onClose()
            changeRotation(rotation, function(restored)
                local after_cancel = getOptions(restored)
                assert(after_cancel.text == options.text and #calls == 1,
                    "Closing the picker changed the response or submitted a request")
                tapButton(assert(after_cancel.button_table:getButtonById("selection_only")))
                assertRequest(2, false, "none")
                assert(UIManager:isWidgetShown(restored), "Regenerate hid the current answer before completion")
                response(false, nil, "Simulated connection error", nil, nil, "Unfinished definition", false)
                local failure = UIManager:getTopmostVisibleWidget()
                assert(failure.text == "Simulated connection error\n\nUnfinished definition"
                    and _G.ActiveChatViewer == restored, "A failed regeneration lost the original or partial answer")
                tapButton(failure.button_table:getButtonById("retry"))
                assertRequest(3, false, "none")
                response(true, "Currents are flows of water, air, or electricity in a particular direction.")
                local replacement = assert(_G.ActiveChatViewer)
                assert(replacement ~= restored and replacement.text:find("Currents are flows of water, air, or electricity in a particular direction.", 1, true)
                    and not UIManager:isWidgetShown(restored), "Successful regeneration did not replace the old answer")
                checkBookText(replacement, false, "ai-definition-sent-selection")
                local available = getOptions(replacement)
                assert(available.text == "Nearby text available\n" .. nearby)
                screen:shot(output .. "/ai-definition-default-omitted.png")
                tapButton(assert(available.button_table:getButtonById("with_nearby")))
                assertRequest(4, true, "paragraph")
                response(true, restored_answer)
                local final = assert(_G.ActiveChatViewer)
                assert(final.text:find(restored_answer, 1, true))
                checkBookText(final, true)
                UIManager:close(final)

                Dialogs.executeDirectAction(reader, action, quote, { features = {
                    dictionary_context = "", dictionary_context_mode = "none", auto_save_all_chats = false,
                } }, reader.koassistant)
                assertRequest(5, false, "none")
                response(true, initial_answer)
                local without_nearby = assert(_G.ActiveChatViewer)
                tapButton(assert(without_nearby.button_table:getButtonById("dictionary_actions")))
                local menu = assert(without_nearby._actions_menu)
                local retry = assert(menu:getButtonById("regenerate"))
                assert(retry.text == "Regenerate")
                tapButton(retry)
                assertRequest(6, false, "none")
                response(true, restored_answer)
                UIManager:close(assert(_G.ActiveChatViewer))

                local manager = require("koassistant_ui.prompts_manager"):new(reader.koassistant)
                local function editNearby(prompt, expected, save, shot)
                    manager:showBuiltinSettingsEditor(prompt)
                    local editor = manager.builtin_settings_dialog
                    local toggle = assert(editor:getButtonById("include_nearby"))
                    assert(toggle.text == (expected and "☑ " or "☐ ") .. translate("Include nearby text"))
                    UIManager:forceRePaint()
                    if shot then
                        screen:shot(output .. "/" .. shot .. ".png")
                    end
                    local function tapControl(button)
                        local box = button.dimen
                        tap(box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2))
                    end
                    assert(UIManager:getTopmostVisibleWidget() == editor, "Another widget covers the action settings")
                    tapControl(toggle)
                    local updated = manager.builtin_settings_dialog
                    assert(updated:getButtonById("include_nearby").text
                        == (expected and "☐ " or "☑ ") .. translate("Include nearby text"),
                        "The action setting did not toggle")
                    local buttons = updated.buttontable.buttons_layout
                    local last = buttons[#buttons]
                    local finish_button = last[save and #last or 1]
                    assert(finish_button.text == translate(save and "Save" or "Cancel"))
                    tapControl(finish_button)
                    assert(not UIManager:isWidgetShown(updated), "The action settings editor stayed open")
                    if save then
                        local message = UIManager:getTopmostVisibleWidget()
                        assert(message.text == translate("Settings saved"), "Unexpected action settings confirmation")
                        UIManager:close(message)
                    end
                end
                settings:saveSetting("reading_request_nearby", { explain = true, definition = true })
                editNearby(action, true, false)
                assert(settings:readSetting("reading_request_nearby").definition == true)
                editNearby(require("prompts.actions").getById("explain"), true, false, "explain-settings")
                editNearby(action, true, true, "ai-definition-settings")
                local saved = settings:readSetting("reading_request_nearby")
                assert(saved.definition == false and saved.explain == true)

                editNearby(action, false, true)
                assert(settings:readSetting("reading_request_nearby").definition == true)
                editNearby(action, true, true)
                assert(settings:readSetting("reading_request_nearby").definition == false)
                Dialogs.executeDirectAction(reader, action, quote, test_config, reader.koassistant)
                assertRequest(7, false, "none")
                response(true, restored_answer)
                UIManager:close(assert(_G.ActiveChatViewer))
                done(true)
            end)
        end)
    end)
end

local function checkFontSizeOwnership(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local SpinWidget = require("ui/widget/spinwidget")
    local screen = Device.screen
    local original_rotation = screen:getRotationMode()
    local restore_query
    local function run(step)
        local ok, err = xpcall(step, debug.traceback)
        if not ok then
            if restore_query then restore_query() end
            finish(false, err)
        end
    end
    local function openFontSize(viewer)
        if viewer._language_control then
            tapButton(assert(viewer.button_table:getButtonById("chat_actions")))
            tapButton(assert(viewer._actions_menu:getButtonById("view_settings")))
        else
            tapButton(viewer._titlebar.left_button)
        end
        local settings = assert(viewer._actions_menu)
        tapButton(assert(settings:getButtonById("font_size")))
        local spin = assert(viewer._actions_menu)
        assert(getmetatable(spin) == SpinWidget and not UIManager:isWidgetShown(settings)
            and UIManager:getTopmostVisibleWidget() == spin, "Font Size is not owned by its answer")
        return spin
    end
    local function checkViewer()
        UIManager:forceRePaint()
        local owner = assert(_G.ActiveChatViewer)
        assert(owner.title == "Chat")
        local saves = 0
        owner.settings_callback = function(path, value)
            assert(path == "features.markdown_font_size" and value == 21)
            saves = saves + 1
        end
        local spin = openFontSize(owner)
        spin:onSpinButtonPressed{ 1, false }
        assert(spin.value_widget:getValue() == 21 and owner.markdown_font_size == 20 and saves == 0)
        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
        UIManager:scheduleIn(0.3, function()
            run(function()
                UIManager:forceRePaint()
                local current = assert(_G.ActiveChatViewer)
                local resized = assert(current._actions_menu)
                assert(current ~= owner and resized ~= spin and not UIManager:isWidgetShown(spin)
                    and resized.screen_width == screen:getWidth() and resized.screen_height == screen:getHeight()
                    and resized.value_widget:getValue() == 21 and current.markdown_font_size == 20,
                    "Font Size did not preserve the unconfirmed value on its recreated owner")
                screen:shot(output .. "/chat-font-size-rotated.png")
                local content = current.scroll_text_w
                local set = resized.layout[#resized.layout][2]
                assert(set.text == resized.ok_text and set.enabled)
                tapButton(set)
                assert(current.markdown_font_size == 21 and current.scroll_text_w ~= content
                    and owner.markdown_font_size == 20 and saves == 1 and not UIManager:isWidgetShown(resized),
                    "Set did not update only the visible answer")
                local top = UIManager:getTopmostVisibleWidget()
                if top ~= current then UIManager:close(top) end
                local cancelling = openFontSize(current)
                cancelling:onSpinButtonPressed{ 1, false }
                UIManager:forceRePaint()
                local cancel = cancelling.layout[#cancelling.layout][1]
                tapButton(cancel)
                assert(saves == 1 and current.markdown_font_size == 21 and not UIManager:isWidgetShown(cancelling),
                    "Closing Font Size applied an unconfirmed value")
                local closing = openFontSize(current)
                UIManager:close(current)
                assert(not UIManager:isWidgetShown(closing) and not current._actions_menu,
                    "Font Size outlived its answer")
                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                restore_query = replaceQuery(function(_, _, callback)
                    callback(true, "Artifact answer for the titlebar settings.")
                end)
                Dialogs.launchArtifactChat("Question", "Fixture artifact", "Fixture", reader,
                    { features = { auto_save_all_chats = false } }, reader.koassistant)
                restore_query()
                restore_query = nil
                UIManager:forceRePaint()
                local artifact = assert(_G.ActiveChatViewer)
                assert(not artifact._language_control)
                local artifact_spin = openFontSize(artifact)
                UIManager:close(artifact)
                assert(not UIManager:isWidgetShown(artifact_spin), "Artifact left its size picker open")
                finish(true)
            end)
        end)
    end
    run(function()
        restore_query = replaceQuery(function(_, _, callback)
            callback(true, ("A **readable** answer for the font editor.\n\n"):rep(15))
        end)
        local composer = Dialogs.showChatGPTDialog(reader, "Selected sentence", { features = {
            _focused_composer = true, auto_save_all_chats = false, markdown_font_size = 20, render_markdown = true,
        } }, nil, reader.koassistant)
        composer:setInputText("Question", true)
        composer.button_table:getButtonById("send").callback()
        UIManager:scheduleIn(0.3, function()
            restore_query()
            restore_query = nil
            run(checkViewer)
        end)
    end)
end

local function checkSaveDestinations(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local History = require("koassistant_chat_history_manager")
    local InputDialog = require("ui/widget/inputdialog")
    local Notebook = require("koassistant_notebook")
    local MultiConfirmBox = require("ui/widget/multiconfirmbox")
    local ReaderUI = require("apps/reader/readerui")
    local screen = Device.screen
    local rotation = screen:getRotationMode()
    local document_path = reader.document.file
    local history = History:new()
    local initial_chats = #history:getChatsUnified(reader, document_path)
    local answer = "Local answer for the Save destinations fixture."
    local quote = "Original passage for the Save destinations fixture."
    local restore_query
    local storage_version = G_reader_settings:readSetting("chat_storage_version")
    local function restoreStorage()
        G_reader_settings:saveSetting("chat_storage_version", storage_version)
    end

    local function run(step)
        local ok, err = xpcall(step, debug.traceback)
        if not ok then
            if restore_query then restore_query() end
            restoreStorage()
            finish(false, err)
        end
    end

    local function openAnswer(auto_save, next_step)
        assert(not restore_query)
        restore_query = replaceQuery(function(_, _, callback) callback(true, answer) end)
        local composer = Dialogs.showChatGPTDialog(reader, quote, { features = {
            _focused_composer = true,
            auto_save_all_chats = auto_save,
            storage_key = auto_save and "__SKIP__" or nil,
        } }, nil, reader.koassistant)
        composer:setInputText("Where did this passage come from?", true)
        composer.button_table:getButtonById("send").callback()
        UIManager:scheduleIn(0.3, function()
            run(function()
                restore_query()
                restore_query = nil
                UIManager:forceRePaint()
                local viewer = assert(_G.ActiveChatViewer)
                assert(viewer.original_history and not viewer.original_history.chat_id,
                    "The answer was auto-saved before the Save fixture")
                next_step(viewer)
            end)
        end)
    end

    local function openSave(viewer)
        tapButton(assert(viewer.button_table:getButtonById("save_destinations")))
        local destinations = assert(viewer._actions_menu)
        return destinations
    end

    local function getTitleEditor()
        for widget in UIManager:topdown_widgets_iter() do
            if getmetatable(widget) == InputDialog and widget.title == "Save Chat" then return widget end
        end
        error("Chat History did not open the title editor for an unsaved answer")
    end

    local function openHistory(viewer)
        tapButton(assert(openSave(viewer):getButtonById("save_chat")))
        return getTitleEditor()
    end

    local function openNotebook(viewer, command)
        local button = assert(openSave(viewer):getButtonById("save_to_notebook"))
        tapButton(button)
        if command == "append_chat" and button.text == "Add to Notebook" then
            assert(not viewer._actions_menu, "Adding the first notebook entry opened a menu")
        else
            tapButton(assert(viewer._actions_menu:getButtonById(command)))
        end
        return UIManager:getTopmostVisibleWidget()
    end

    local function rotate(mode, next_step)
        UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
        UIManager:scheduleIn(0.3, function()
            run(function()
                UIManager:forceRePaint()
                next_step(assert(_G.ActiveChatViewer))
            end)
        end)
    end

    local function saveTitle(dialog)
        for _, row in ipairs(dialog.button_table.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == "Save" then
                    tapButton(button)
                    return
                end
            end
        end
        error("Chat title editor has no Save button")
    end

    run(function()
        openAnswer(false, function(viewer)
            local editor = openHistory(viewer)
            editor:setInputText("Title before rotation", true)
            editor:onShowKeyboard()
            editor._input_widget:moveCursorToCharPos(7)
            UIManager:forceRePaint()
            local keyboard = editor:isKeyboardVisible()
            rotate((rotation + 1) % 4, function(rotated)
                local recreated = getTitleEditor()
                assert(rotated ~= viewer and recreated ~= editor and recreated.title == "Save Chat"
                    and recreated:getInputText() == "Title before rotation"
                    and not UIManager:isWidgetShown(editor), "Rotation lost the chat title draft")
                local cursor_retained = recreated._input_widget.charpos == 7
                local keyboard_retained = recreated:isKeyboardVisible() == keyboard
                recreated:setInputText("Title edited after rotation", true)
                screen:shot(output .. "/chat-save-title-rotated.png")
                saveTitle(recreated)
                local chats = history:getChatsUnified(reader, document_path)
                assert(#chats == initial_chats + 1
                    and chats[1].title == "Title edited after rotation"
                    and chats[1].messages[#chats[1].messages].content == answer
                    and not UIManager:isWidgetShown(recreated),
                    "Save after rotation used the stale chat title editor")
                assert(cursor_retained and keyboard_retained, "Rotation reset the title cursor or keyboard")
                local notification = UIManager:getTopmostVisibleWidget()
                if notification ~= rotated then UIManager:close(notification) end
                tapButton(assert(openSave(rotated):getButtonById("save_chat")))
                local updated = assert(history:getChatById(document_path, chats[1].id))
                assert(updated.title == "Title edited after rotation"
                    and #history:getChatsUnified(reader, document_path) == initial_chats + 1,
                    "Saving an existing answer replaced its title or created a duplicate")
                UIManager:close(rotated)

                openAnswer(true, function(unsaved)
                    local cancelling = openHistory(unsaved)
                    cancelling:setInputText("Discard after rotation", true)
                    rotate(rotation, function(current)
                        local cancel_dialog = getTitleEditor()
                        assert(cancel_dialog ~= cancelling and cancel_dialog:getInputText() == "Discard after rotation")
                        tapButton(assert(cancel_dialog.button_table:getButtonById("close")))
                        assert(UIManager:getTopmostVisibleWidget() == current
                            and not UIManager:isWidgetShown(cancel_dialog)
                            and #history:getChatsUnified(reader, document_path) == initial_chats + 1,
                            "Close after rotation saved the title draft or left its editor open")

                        local other_book = {
                            document = { file = "/offline/other.epub", info = { has_pages = true, number_of_pages = 100 } },
                            view = { state = { page = 91 } },
                            toc = { getTocTitleByPage = function() return "Other book chapter" end },
                        }
                        local active_reader = ReaderUI.instance
                        ReaderUI.instance = other_book
                        local ok, result = pcall(openNotebook, current, "append_chat")
                        ReaderUI.instance = active_reader
                        assert(ok, result)
                        if result ~= current then UIManager:close(result) end
                        local document = assert(Notebook.read(document_path))
                        assert(document:find(answer, 1, true) and document:find(quote, 1, true)
                            and not document:find("Page 91", 1, true)
                            and not document:find("Other book chapter", 1, true),
                            "Notebook used page or chapter from another book")

                        local existing_editor = openHistory(current)
                        existing_editor:setInputText("Explicitly saved answer", true)
                        saveTitle(existing_editor)
                        local saved_id = assert(current.original_history.chat_id,
                            "Manual Save did not save an answer that skipped auto-save")
                        local explicitly_saved = assert(history:getChatById(document_path, saved_id))
                        assert(explicitly_saved.title == "Explicitly saved answer")
                        local saved_notification = UIManager:getTopmostVisibleWidget()
                        if saved_notification ~= current then UIManager:close(saved_notification) end

                        local notebook = openNotebook(current, "view_notebook")
                        assert(notebook.text and notebook.text:find(answer, 1, true),
                            "View Notebook did not show the persisted answer")
                        rotate((rotation + 1) % 4, function(with_notebook)
                            local open_notebook = assert(with_notebook._actions_menu)
                            assert(open_notebook ~= notebook and not UIManager:isWidgetShown(notebook)
                                and open_notebook.text:find(answer, 1, true),
                                "Rotation lost the open Notebook")
                            screen:shot(output .. "/chat-save-notebook.png")
                            UIManager:close(open_notebook)
                            assert(UIManager:getTopmostVisibleWidget() == with_notebook,
                                "Closing Notebook did not return to its answer")
                            local editing = openNotebook(with_notebook, "edit_notebook")
                            local draft = editing:getInputText() .. "\nUnconfirmed Notebook edit"
                            editing:setInputText(draft, true)
                            editing._input_widget:moveCursorToCharPos(8)
                            tapButton(assert(editing.button_table:getButtonById("close")))
                            local initial_confirmation = UIManager:getTopmostVisibleWidget()
                            assert(getmetatable(initial_confirmation) == MultiConfirmBox,
                                "Closing the dirty Notebook editor did not ask about unsaved edits")
                            rotate(rotation, function(with_editor)
                                local editor = assert(with_editor._actions_menu)
                                assert(editor ~= editing and not UIManager:isWidgetShown(editing)
                                    and getmetatable(editor) == InputDialog
                                    and editor:getInputText() == draft and editor._input_widget.charpos == 8
                                    and editor.button_table:getButtonById("save").enabled,
                                    "Rotation lost the unsaved Notebook edit, cursor, or Save state")
                                local confirmation = UIManager:getTopmostVisibleWidget()
                                assert(getmetatable(confirmation) == MultiConfirmBox
                                    and confirmation ~= initial_confirmation and not UIManager:isWidgetShown(initial_confirmation),
                                    "Rotation lost the unsaved changes confirmation")
                                screen:shot(output .. "/chat-save-notebook-editor-rotated.png")
                                UIManager:close(with_editor)
                                assert(not UIManager:isWidgetShown(editor) and not UIManager:isWidgetShown(confirmation)
                                    and not Notebook.read(document_path):find("Unconfirmed Notebook edit", 1, true),
                                    "Closing Chat left the Notebook editor open or saved its draft")

                                openAnswer(false, function(closing)
                                    local title_editor = openHistory(closing)
                                    UIManager:close(closing)
                                    assert(not UIManager:isWidgetShown(title_editor),
                                        "Closing Chat left its title editor open")
                                    G_reader_settings:saveSetting("chat_storage_version", 2)
                                    openAnswer(false, function(v2_answer)
                                        local v2_editor = openHistory(v2_answer)
                                        v2_editor:setInputText("DocSettings chat title", true)
                                        saveTitle(v2_editor)
                                        local id = assert(v2_answer.original_history.chat_id)
                                        local saved = assert(history:getChatByIdFromDocSettings(document_path, id))
                                        assert(saved.title == "DocSettings chat title"
                                            and saved.messages[#saved.messages].content == answer,
                                            "Chat History could not save to DocSettings")
                                        local v2_notification = UIManager:getTopmostVisibleWidget()
                                        if v2_notification ~= v2_answer then UIManager:close(v2_notification) end
                                        UIManager:close(v2_answer)
                                        restoreStorage()
                                        finish(true)
                                    end)
                                end)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end

local function checkMoreWorkflows(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local History = require("koassistant_chat_history_manager")
    local HistoryDialog = require("koassistant_chat_history_dialog")
    local InputDialog = require("ui/widget/inputdialog")
    local PathChooser = require("ui/widget/pathchooser")
    local Pins = require("koassistant_pinned_manager")
    local screen = Device.screen
    local rotation = screen:getRotationMode()
    local document = reader.document.file
    local answer = "Fixture answer for Chat actions."
    local history = History:new()
    local storage_version = G_reader_settings:readSetting("chat_storage_version")
    local initial_widgets = {}
    local failures = {}
    local index = 0
    local restore_query
    local nextCase
    for widget in UIManager:topdown_widgets_iter() do initial_widgets[widget] = true end

    local function step(callback)
        local ok, err = xpcall(callback, debug.traceback)
        if not ok then
            failures[#failures + 1] = err
            nextCase()
        end
    end

    local function buttonByText(dialog, label)
        local buttons = dialog.button_table or dialog.buttontable
        for _, row in ipairs(buttons.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == label then return button end
            end
        end
        error("Missing button: " .. label)
    end

    local function findWindow(matches)
        for widget in UIManager:topdown_widgets_iter() do
            if matches(widget) then return widget end
        end
    end

    local function titleEditor(title)
        return assert(findWindow(function(widget)
            return getmetatable(widget) == InputDialog and widget.title == title
        end), "Missing editor: " .. title)
    end

    local function tapMore(viewer, button_id)
        tapButton(assert(viewer.button_table:getButtonById("chat_actions")))
        tapButton(assert(viewer._actions_menu:getButtonById(button_id)))
    end

    local function pinStar(viewer, id)
        tapMore(viewer, "pin_star")
        local button = assert(viewer._actions_menu:getButtonById(id))
        tapButton(button)
        return button.text
    end

    local function removeNotice(viewer)
        local top = UIManager:getTopmostVisibleWidget()
        if top ~= viewer and top.timeout then UIManager:close(top) end
    end

    local function save(viewer, title)
        tapButton(assert(viewer.button_table:getButtonById("save_destinations")))
        if viewer._actions_menu then tapButton(assert(viewer._actions_menu:getButtonById("save_chat"))) end
        local editor = titleEditor("Save Chat")
        editor:setInputText(title, true)
        tapButton(buttonByText(editor, "Save"))
        removeNotice(viewer)
        return assert(viewer.original_history.chat_id)
    end

    local function rotate(callback, currentViewer)
        local target = (screen:getRotationMode() + 1) % 4
        UIManager:broadcastEvent(Event:new("SetRotationMode", target))
        UIManager:scheduleIn(0.3, function()
            step(function()
                UIManager:forceRePaint()
                callback(assert(currentViewer and currentViewer() or _G.ActiveChatViewer))
            end)
        end)
    end

    local function openExport(owner, destination)
        tapMore(owner, "export_chat")
        tapButton(buttonByText(assert(owner._actions_menu), "Reply only"))
        local chooser = UIManager:getTopmostVisibleWidget()
        assert(getmetatable(chooser) == PathChooser, "Export did not open a folder chooser")
        chooser:changeToPath(destination)
        return chooser
    end

    local cases = {
        function(viewer)
            G_reader_settings:saveSetting("chat_storage_version", 2)
            local before = #history:getChatsUnified(reader, document)
            pinStar(viewer, "star")
            local cancelling = titleEditor("Save Chat")
            removeNotice(cancelling)
            tapButton(cancelling.button_table:getButtonById("close"))
            assert(not viewer.original_history.chat_id and #history:getChatsUnified(reader, document) == before,
                "Cancel Star saved an unconfirmed chat")
            pinStar(viewer, "star")
            local editor = titleEditor("Save Chat")
            editor:setInputText("Star after rotation", true)
            rotate(function(rotated)
                tapButton(buttonByText(titleEditor("Save Chat"), "Save"))
                local id = assert(rotated.original_history.chat_id)
                assert(history:getChatById(document, id).starred,
                    "Saving from Star did not star the new conversation")
                reader:saveSettings()
                assert(history:getChatById(document, id).starred, "Reader settings flush lost the Star")
                removeNotice(rotated)
                assert(pinStar(rotated, "star"):find("Unstar Conversation", 1, true))
                reader:saveSettings()
                assert(not history:getChatById(document, id).starred, "Unstar did not survive the Reader settings flush")
                removeNotice(rotated)
                local doc_settings = reader.doc_settings
                local restore_flush = rawget(doc_settings, "flush")
                doc_settings.flush = function() return nil end
                local ok, err = pcall(pinStar, rotated, "star")
                doc_settings.flush = restore_flush
                assert(ok, err)
                reader:saveSettings()
                assert(not history:getChatById(document, id).starred,
                    "A failed Star write updated the live settings and persisted on the next flush")
                nextCase()
            end)
        end,
        function(viewer)
            G_reader_settings:saveSetting("chat_storage_version", 2)
            tapMore(viewer, "tag_chat")
            local saving = titleEditor("Save Chat")
            saving:setInputText("Chat to tag", true)
            tapButton(buttonByText(saving, "Save"))
            local id = assert(viewer.original_history.chat_id)
            removeNotice(viewer)
            local tags = UIManager:getTopmostVisibleWidget()
            tapButton(buttonByText(tags, "+ Add new tag"))
            local editor = titleEditor("New Tag")
            editor:setInputText("Draft tag", true)
            rotate(function(rotated)
                local recreated = titleEditor("New Tag")
                assert(recreated ~= editor and recreated:getInputText() == "Draft tag", "Rotation lost the tag draft")
                recreated:setInputText("#Edited tag", true)
                tapButton(buttonByText(recreated, "Add"))
                local chat = assert(history:getChatById(document, id))
                assert(chat.tags[1] == "Edited tag" and not UIManager:isWidgetShown(recreated),
                    "Adding a tag after rotation used the stale editor")
                reader:saveSettings()
                assert(history:getChatById(document, id).tags[1] == "Edited tag",
                    "Reader settings flush lost the new Tag")
                removeNotice(rotated)
                local refreshed = UIManager:getTopmostVisibleWidget()
                tapButton(buttonByText(refreshed, "#Edited tag ✕"))
                UIManager:close(rotated)
                UIManager:scheduleIn(0.35, function()
                    step(function()
                        reader:saveSettings()
                        assert(#history:getChatById(document, id).tags == 0
                            and not findWindow(function(widget) return widget.title == "Manage Tags" end),
                            "Removing a tag reopened the menu after Chat closed")
                        nextCase()
                    end)
                end)
            end)
        end,
        function(viewer)
            pinStar(viewer, "pin")
            local editor = titleEditor("Pin as Artifact")
            editor:setInputText("Draft pin", true)
            rotate(function(rotated)
                local recreated = titleEditor("Pin as Artifact")
                assert(recreated ~= editor and recreated:getInputText() == "Draft pin",
                    "Pin editor was not restored with its draft on rotation")
                recreated:setInputText("Renamed pin", true)
                tapButton(buttonByText(recreated, "Pin"))
                local entries = Pins.getPinnedForDocument(document)
                assert(#entries == 1 and entries[1].name == "Renamed pin" and entries[1].result == answer,
                    "Pin did not save the edited title and current answer")
                removeNotice(rotated)
                assert(pinStar(rotated, "pin") == "Unpin Artifact" and #Pins.getPinnedForDocument(document) == 0)
                removeNotice(rotated)
                pinStar(rotated, "pin")
                local closing = titleEditor("Pin as Artifact")
                UIManager:close(rotated)
                assert(not UIManager:isWidgetShown(closing), "Pin editor outlived its Chat")
                nextCase()
            end)
        end,
        function(viewer)
            local lfs = require("libs/libkoreader-lfs")
            local destination = output .. "/chat-export"
            assert(lfs.mkdir(destination))
            local function chooseFolder(owner)
                local chooser = openExport(owner, destination)
                chooser:onMenuHold({ path = chooser.path .. "/." })
                UIManager:forceRePaint()
                return chooser, assert(chooser.button_dialog)
            end
            local chooser, confirmation = chooseFolder(viewer)
            rotate(function(rotated)
                local reopened = assert(rotated._actions_menu, "Rotation did not reopen the Export chooser")
                assert(reopened ~= chooser and reopened.path == destination and not UIManager:isWidgetShown(chooser)
                    and not UIManager:isWidgetShown(confirmation) and UIManager:isWidgetShown(reopened.button_dialog),
                    "Export lost the destination or pending confirmation during rotation")
                screen:shot(output .. "/chat-export-rotated.png")
                tapButton(buttonByText(reopened.button_dialog, "Choose"))
                local saved = 0
                for file in lfs.dir(destination) do
                    if file ~= "." and file ~= ".." then
                        local contents = assert(require("util").readFromFile(destination .. "/" .. file))
                        assert(contents:find(answer, 1, true) and not contents:find("Original passage", 1, true),
                            "Export did not honor Reply only")
                        saved = saved + 1
                    end
                end
                assert(saved == 1, "Export wrote the wrong number of files")
                removeNotice(rotated)
                local closing, closing_confirmation = chooseFolder(rotated)
                UIManager:close(rotated)
                assert(not UIManager:isWidgetShown(closing) and not UIManager:isWidgetShown(closing_confirmation),
                    "Export chooser or its folder confirmation outlived Chat")
                nextCase()
            end)
        end,
        function(viewer)
            local lfs = require("libs/libkoreader-lfs")
            local destination = output .. "/chat-export-folders"
            assert(lfs.mkdir(destination))
            local function openFolderAction(chooser, label)
                chooser:onLeftButtonHold()
                UIManager:forceRePaint()
                tapButton(buttonByText(UIManager:getTopmostVisibleWidget(), label))
            end
            local chooser = openExport(viewer, destination)
            openFolderAction(chooser, "Folder shortcuts")
            local shortcuts = UIManager:getTopmostVisibleWidget()
            assert(shortcuts.title == "Folder shortcuts")
            rotate(function(rotated)
                local reopened = assert(rotated._actions_menu)
                local reopened_shortcuts = UIManager:getTopmostVisibleWidget()
                assert(reopened.path == destination and reopened_shortcuts ~= shortcuts
                    and reopened_shortcuts.title == "Folder shortcuts" and not UIManager:isWidgetShown(shortcuts),
                    "Rotation did not recreate Folder shortcuts with its Export chooser")
                UIManager:close(reopened_shortcuts)
                openFolderAction(reopened, "New folder")
                local editor = titleEditor("New folder")
                editor:setInputText("Fixture folder", true)
                editor._input_widget:moveCursorToCharPos(8)
                editor._added_widgets[1][1]:toggleCheck()
                rotate(function(with_folder)
                    local current = titleEditor("New folder")
                    assert(current ~= editor and current:getInputText() == "Fixture folder"
                        and current._input_widget.charpos == 8 and current._added_widgets[1][1].checked
                        and not UIManager:isWidgetShown(editor),
                        "Rotation lost the new folder name, cursor, or enter-folder choice")
                    screen:shot(output .. "/chat-export-folder-rotated.png")
                    tapButton(buttonByText(current, "Create"))
                    local target = destination .. "/Fixture folder"
                    local current_chooser = assert(with_folder._actions_menu)
                    assert(lfs.attributes(target, "mode") == "directory" and current_chooser.path == target,
                        "Creating a folder did not update the current Export chooser")
                    openFolderAction(current_chooser, "New folder")
                    local closing = titleEditor("New folder")
                    closing:setInputText("Unconfirmed folder", true)
                    UIManager:close(with_folder)
                    assert(not UIManager:isWidgetShown(closing) and not UIManager:isWidgetShown(current_chooser)
                        and not lfs.attributes(target .. "/Unconfirmed folder", "mode"),
                        "Closing Chat left a native folder editor open or wrote its draft")
                    nextCase()
                end)
            end)
        end,
        function(viewer)
            local id = save(viewer, "Chat to reopen")
            UIManager:close(viewer)
            local chat = assert(history:getChatById(document, id))
            HistoryDialog:continueChat(reader, document, chat, history, { features = {} })
            local saved_viewer = assert(HistoryDialog.current_chat_viewer)
            UIManager:forceRePaint()
            tapMore(saved_viewer, "tag_chat")
            tapButton(buttonByText(UIManager:getTopmostVisibleWidget(), "+ Add new tag"))
            local editor = titleEditor("New Tag")
            editor:setInputText("Saved legacy tag", true)
            rotate(function(rotated)
                local recreated = titleEditor("New Tag")
                assert(rotated ~= saved_viewer and recreated ~= editor
                    and recreated:getInputText() == "Saved legacy tag",
                    "History Chat did not restore its tag editor with the draft")
                tapButton(buttonByText(recreated, "Add"))
                assert(history:getChatById(document, id).tags[1] == "Saved legacy tag",
                    "Tag did not persist for the legacy History Chat")
                removeNotice(rotated)
                tapButton(buttonByText(UIManager:getTopmostVisibleWidget(), "Done"))
                assert(UIManager:getTopmostVisibleWidget() == rotated, "Closing Tags did not return to History Chat")
                nextCase()
            end, function() return HistoryDialog.current_chat_viewer end)
        end,
    }

    nextCase = function()
        if restore_query then
            restore_query()
            restore_query = nil
        end
        local closing = {}
        for widget in UIManager:topdown_widgets_iter() do
            if not initial_widgets[widget] then closing[#closing + 1] = widget end
        end
        for _, widget in ipairs(closing) do
            if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
        end
        if screen:getRotationMode() ~= rotation then
            UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
        end
        G_reader_settings:saveSetting("chat_storage_version", storage_version)
        index = index + 1
        local current = cases[index]
        if not current then
            finish(#failures == 0, table.concat(failures, "\n"))
            return
        end
        UIManager:scheduleIn(0.4, function()
            step(function()
                restore_query = replaceQuery(function(_, _, callback) callback(true, answer) end)
                local composer = Dialogs.showChatGPTDialog(reader, "Original passage", { features = {
                    _focused_composer = true, auto_save_all_chats = false,
                    export_content = "ask", export_save_directory = "ask",
                } }, nil, reader.koassistant)
                composer:setInputText("Question about the passage", true)
                composer.button_table:getButtonById("send").callback()
                UIManager:scheduleIn(0.3, function()
                    step(function()
                        restore_query()
                        restore_query = nil
                        UIManager:forceRePaint()
                        current(assert(_G.ActiveChatViewer))
                    end)
                end)
            end)
        end)
    end
    nextCase()
end

local function invokeText(dialog, label)
    for _, row in ipairs(dialog.buttons) do
        for _, button in ipairs(row) do
            if button.text == label then return button.callback() end
        end
    end
    error("Missing button: " .. label)
end

local function checkMultiBookSave(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local History = require("koassistant_chat_history_manager")
    local Browser = require("koassistant_chat_history_dialog")
    local history = History:new()
    local key = "__MULTI_BOOK_CHATS__"
    local function captureExport(dialog, name, selected)
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/" .. name .. ".png")
        local target = require("kindle_action_layout").target()
        local control
        for _, row in ipairs(dialog.buttontable.buttons_layout) do
            local button = row[1]
            assert(button.dimen.h >= target and not button.did_truncation_tweaks,
                "Invalid History Export target: " .. button.text)
            if button.text == selected then control = button end
        end
        return control
    end
    local answer = "Both books describe the same harbour from different perspectives."
    local books = {
        { title = "The First Harbour", authors = "First Author" },
        { title = "The Second Harbour", authors = "Second Author" },
    }
    local question = "How do the two descriptions differ?"
    local storage_version = G_reader_settings:readSetting("chat_storage_version")
    local restore_query
    local function done(ok, err)
        G_reader_settings:saveSetting("chat_storage_version", storage_version)
        Browser:closeAllDialogs()
        finish(ok, err)
    end
    local function stage(callback)
        local ok, err = xpcall(callback, debug.traceback)
        if not ok then
            if restore_query then restore_query() end
            done(false, err)
        end
    end

    stage(function()
        G_reader_settings:saveSetting("chat_storage_version", 2)
        local general_count = #history:getGeneralChats()
        restore_query = replaceQuery(function(_, _, done) done(true, answer) end)
        local composer = Dialogs.showChatGPTDialog(nil, "Two books selected for comparison.", { features = {
            _focused_composer = true, is_multi_book_context = true, books_info = books, auto_save_all_chats = true,
        } }, nil, reader.koassistant)
        composer:setInputText(question, true)
        composer.button_table:getButtonById("send").callback()
        UIManager:scheduleIn(0.8, function()
            stage(function()
                restore_query()
                restore_query = nil
                local viewer = assert(_G.ActiveChatViewer)
                local id = assert(viewer.original_history.chat_id, "Compare books never reached auto-save")
                local auto_saved = assert(history:getChatById(key, id), "Compare books saved to the wrong origin")
                assert(#auto_saved.metadata.books_info == 2, "Auto-save did not record both books")
                UIManager:forceRePaint()
                local history_action = assert(viewer.button_table:getButtonById("save_destinations"))
                assert(history_action.text == "Chat History")
                history_action.callback()
                assert(not viewer._actions_menu, "Chat History opened a one-item Save menu")
                local general_same = #history:getGeneralChats() == general_count
                -- Keep the visible creation date identical across isolated runs.
                assert(history:updateMultiBookChat(id, { timestamp = 1704103200 }))
                local saved = assert(history:getChatById(key, id))
                assert(#saved.metadata.books_info == 2, "Manual Save removed the book list")
                local title = ("界"):rep(15)
                assert(history:renameChat(key, id, title))
                UIManager:close(viewer)
                local notice = UIManager:getTopmostVisibleWidget()
                if notice.timeout then UIManager:close(notice) end
                local config = { features = {
                    history_copy_content = "full", export_style = "markdown", export_save_directory = "ask",
                } }
                Browser:showChatHistoryBrowser(reader, key, history, config)
                local menu = assert(Browser.current_menu)
                local entry
                for _, item in ipairs(menu.item_table) do
                    if item.text:find(title, 1, true) then entry = item break end
                end
                menu:onMenuSelect(assert(entry, "Compare books missing from History"))
                invokeText(assert(Browser.current_options_dialog), "Export")
                tapButton(assert(captureExport(Browser.current_options_dialog,
                    "chat-multi-book-history-export", "Copy to Clipboard")))
                local contents = Device.input.getClipboardText()
                assert(contents:find("**Books:**", 1, true) and contents:find('1. "The First Harbour" by First Author', 1, true)
                    and contents:find('2. "The Second Harbour" by Second Author', 1, true)
                    and contents:find(answer, 1, true), "Full History export removed the comparison metadata or answer")
                assert(general_same, "Manual Save changed the General chat history")
                observe(output, "saved-history", {
                    entry = entry.text, book_count = #saved.metadata.books_info, general_same = general_same,
                })
                if os.getenv("KINDLE_ASSISTANT_FLOW_EVIDENCE") == "1" then
                    local evidence = assert(io.open(output .. "/assistant-chat-history.md", "wb"))
                    assert(evidence:write(contents))
                    evidence:close()
                end

                local PathChooser = require("ui/widget/pathchooser")
                local lfs = require("libs/libkoreader-lfs")
                local destination = output .. "/history-export"
                assert(lfs.mkdir(destination))
                local filename_stem = ("界"):rep(8) .. "_" .. os.date("%Y%m%d_%H%M%S", saved.timestamp)
                local previous_path = destination .. "/" .. filename_stem .. ".md"
                local previous = assert(io.open(previous_path, "wb"))
                assert(previous:write("An existing export"))
                assert(previous:close())
                UIManager:close(UIManager:getTopmostVisibleWidget())
                menu:onMenuSelect(entry)
                invokeText(assert(Browser.current_options_dialog), "Export")
                invokeText(assert(Browser.current_options_dialog), "Save to File")
                local chooser = UIManager:getTopmostVisibleWidget()
                assert(getmetatable(chooser) == PathChooser)
                chooser:changeToPath(destination)
                for _, item in ipairs(chooser.item_table) do
                    assert(item.path ~= previous_path, "A folder-only picker listed an unavailable file")
                end
                chooser:onMenuHold({ path = destination })
                local confirmation = assert(chooser.button_dialog)
                local rotation = Device.screen:getRotationMode()
                UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
                UIManager:scheduleIn(0.35, function()
                    stage(function()
                        UIManager:forceRePaint()
                        local reopened
                        for widget in UIManager:topdown_widgets_iter() do
                            if getmetatable(widget) == PathChooser then reopened = widget break end
                        end
                        assert(reopened and reopened ~= chooser and reopened.path == destination,
                            "History Export did not reflow the folder picker with its current directory")
                        assert(not UIManager:isWidgetShown(confirmation) and reopened.button_dialog
                            and UIManager:isWidgetShown(reopened.button_dialog),
                            "History Export lost the current folder confirmation after rotation")
                        Device.screen:shot(output .. "/chat-history-export-rotated.png")
                        invokeText(reopened.button_dialog, "Choose")
                        assert(not UIManager:isWidgetShown(reopened) and UIManager:isWidgetShown(menu))
                        local function readFile(path)
                            local file = assert(io.open(path, "rb"))
                            local text = assert(file:read("*a"))
                            file:close()
                            return text
                        end
                        assert(readFile(previous_path) == "An existing export", "Export overwrote the earlier file")
                        local new_path = destination .. "/" .. filename_stem .. "_2.md"
                        assert(readFile(new_path) == contents, "History file and clipboard exports differ")
                        local notice = UIManager:getTopmostVisibleWidget()
                        if notice.timeout then UIManager:close(notice) end
                        config.features.history_copy_content = "ask"
                        menu:onMenuSelect(entry)
                        invokeText(assert(Browser.current_options_dialog), "Export")
                        local content = assert(Browser.current_options_dialog)
                        captureExport(content, "chat-history-export-content")
                        UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
                        UIManager:scheduleIn(0.35, function()
                            stage(function()
                                UIManager:forceRePaint()
                                assert(not UIManager:isWidgetShown(content))
                                invokeText(assert(Browser.current_options_dialog), "Full (metadata + chat)")
                                local action = assert(Browser.current_options_dialog)
                                UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
                                UIManager:scheduleIn(0.35, function()
                                    stage(function()
                                        UIManager:forceRePaint()
                                        assert(not UIManager:isWidgetShown(action))
                                        invokeText(assert(Browser.current_options_dialog), "Save to File")
                                        local orphan = UIManager:getTopmostVisibleWidget()
                                        assert(getmetatable(orphan) == PathChooser)
                                        Browser:closeAllDialogs()
                                        assert(not UIManager:isWidgetShown(orphan),
                                            "Closing History left its Export picker visible")
                                        UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
                                        done(true)
                                    end)
                                end)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end

return function(reader, point, output, finish)
    local document_scenario = os.getenv("KINDLE_ASSISTANT_DOCUMENT_SCENARIO")
    if document_scenario then
        return dofile(document_scenario)(reader, output, finish)
    end
    local ok, err = xpcall(function()
        -- Only the pinned pre-migration ZIP uses the one-card toolbar and schema.
        local profile = assert(io.open(output .. "/profile.json", "r"))
        local metadata = profile:read("*a")
        profile:close()
        local single_card = require("json").decode(metadata).source == "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
        checkDelayedSelection(reader)
        checkDefinitionVocabulary(reader, point, output, single_card)
        checkReplacementRequests(reader, point, output, single_card)
        local source_scenario = assert(os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO")):gsub("[^/]+$", "assistant-source.lua")
        dofile(source_scenario).checkRequests(reader, output, replaceQuery, tap)
        local Viewer = require("koassistant_chatgptviewer")
        local language = os.getenv("KINDLE_ASSISTANT_CHAT_LANGUAGE")
        local translate = require("koassistant_gettext")
        for _, spec in ipairs{
            { "Failed to get response", false },
            { "Stopped · partial answer", "Part of the answer.", true },
            { "Failed · partial answer", "Part of the answer." },
        } do
            local chat = Viewer:new{
                title = "Chat", text = "Previous response.", onAskQuestion = function() end,
            }
            UIManager:show(chat)
            chat:showReplyFailure("Test provider failed", spec[2], spec[3])
            local failure = UIManager:getTopmostVisibleWidget()
            assert(failure.title:find(spec[1], 1, true))
            if spec[2] then
                local expected = spec[3] and spec[2] or "Test provider failed\n\n" .. spec[2]
                assert(failure.text == expected, "Partial answer did not preserve the request status")
                assert(not failure.show_menu and not failure.titlebar.left_button,
                    "Partial answer exposed the generic viewer menu")
                failure.button_table:getButtonById("copy_partial").callback()
                assert(Device.input.getClipboardText() == spec[2], "Copy partial included the request failure")
            end
            UIManager:forceRePaint()
            local screenshot = spec[3] and "partial-stopped" or spec[2] and "partial-failed" or "error"
            Device.screen:shot(output .. "/chat-reply-" .. screenshot .. ".png")
            UIManager:close(chat)
            assert(not UIManager:isWidgetShown(failure), "Closed Chat left " .. spec[1] .. " open")
        end
        local screen = Device.screen
        local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
        local submitted, saved, pinned
        local notebook_store = require("koassistant_notebook")
        if not notebook_store.exists(reader.document.file) then assert(notebook_store.create(reader.document.file)) end
        local viewer = Viewer:new{
            _plugin = reader.koassistant,
            title = "Chat", text = ("A reply that can be read on a Kindle.\n\n"):rep(100),
            original_highlighted_text = "A book quote.", selection_data = {},
            configuration = {
                document_path = reader.document.file,
                features = { enable_web_search = true },
            },
            onAskQuestion = function(_, draft) submitted = draft end,
            save_callback = function() saved = true end,
            pin_callback = function() pinned = true end,
        }
        local function swipeUp(box)
            UIManager:sendEvent(Event:new("Gesture", {
                ges = "swipe", direction = "north", distance = math.floor(box.h * 0.8),
                pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h * 0.9) },
                time = time.now(),
            }))
            UIManager:forceRePaint()
        end
        local geometry = assert(io.open(output .. "/chat-geometry.tsv", "w"))
        geometry:write("id\tx\ty\tw\th\n")
        local function check(id, button, min_height)
            local box = assert(button, id).dimen
            assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
                and box.y + box.h <= screen:getHeight(), "Offscreen action: " .. id)
            assert(box.w >= minimum and box.h >= (min_height or minimum), "Small action: " .. id)
            assert(not button.did_truncation_tweaks, "Reduced or wrapped label: " .. id)
            geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
        end

        local function checkMenu(id, menu, trigger, below)
            local box = menu.movable.dimen
            local anchor = trigger.dimen
            local above_gap = anchor.y - box.y - box.h
            local below_gap = box.y - anchor.y - anchor.h
            local gap = below and below_gap or above_gap
            if below == "either" then gap = math.max(above_gap, below_gap) end
            assert(gap >= 0 and gap <= screen:scaleBySize(16), id .. " is separated from its trigger: " .. gap)
            assert(box.x < anchor.x + anchor.w and anchor.x < box.x + box.w, id .. " misses the trigger horizontally")
            assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
                and box.y + box.h <= screen:getHeight(), "Offscreen menu: " .. id)
            geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
        end

        local function checkFrameGap(id, box, frame)
            local gap = require("kindle_action_layout").frameClearance()
            local outside = math.max(frame.x - box.x - box.w, box.x - frame.x - frame.w,
                frame.y - box.y - box.h, box.y - frame.y - frame.h) >= gap
            local inside = box.x >= frame.x + gap and box.x + box.w <= frame.x + frame.w - gap
                and box.y >= frame.y + gap and box.y + box.h <= frame.y + frame.h - gap
            assert(inside or outside, ("%s crosses a window border: %s vs %s"):format(id, box, frame))
        end

        local function checkTitleMenu(id, menu, titlebar, bottom)
            local icon, box = titlebar.left_button.image.dimen, menu:getContentSize()
            if icon.y + icon.h + box.h <= bottom then
                assert(box.y == icon.y + icon.h, "The menu should attach below its icon")
            elseif icon.y >= box.h then
                assert(box.y + box.h == icon.y, "The menu should attach above its icon")
            end
            assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
                and box.y + box.h <= bottom, "Offscreen title menu: " .. id)
            geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
        end

        local function checkAttached(id, menu, trigger, parent, frame)
            local box = menu:getContentSize()
            local anchor = trigger.dimen
            assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
                and box.y + box.h <= screen:getHeight(), "Offscreen menu: " .. id)
            assert(box:notIntersectWith(anchor), ("%s covers its trigger: %s vs %s"):format(id, box, anchor))
            if frame then checkFrameGap(id, box, frame) end
            if parent then
                assert(UIManager:isWidgetShown(parent), id .. " replaced its parent")
                if parent.getContentSize then checkFrameGap(id, box, parent:getContentSize()) end
            end
            geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", id, box.x, box.y, box.w, box.h))
        end

        local function showMore()
            tapButton(viewer.button_table:getButtonById("chat_actions"))
            return assert(viewer._actions_menu)
        end
        local function checkPositionAfterRecreation()
            local state = viewer:captureState()
            local bar = viewer.scroll_text_w.v_scroll_bar
            local low, high = bar.low, bar.high
            assert(low > 0 and state.scroll_ratio > low and state.scroll_ratio < high)
            local restored = Viewer:new{
                title = state.title, text = state.text, configuration = state.configuration,
                width = viewer.width - screen:scaleBySize(40),
                session_web_search_override = state.session_web_search_override,
                hide_highlighted_text = state.hide_highlighted_text,
            }
            UIManager:show(restored)
            restored:restoreScrollPosition(state.scroll_ratio)
            UIManager:forceRePaint()
            assert(restored.session_web_search_override == false and restored.hide_highlighted_text == true)
            local restored_bar = restored.scroll_text_w.v_scroll_bar
            assert(restored_bar.low <= state.scroll_ratio and restored_bar.high >= state.scroll_ratio
                and restored_bar.low > 0, "Restored chat lost its reading position")
            UIManager:close(restored)
            UIManager:forceRePaint()
        end

        local mid_languages = require("koassistant_languages").getAllIds()
        local mid_viewer = Viewer:new{
            title = "Chat", text = "An answer with seven configured languages.",
            original_highlighted_text = ("A complete attached passage. "):rep(30),
            configuration = { features = {} },
            _plugin = {
                getCombinedLanguages = function()
                    return { unpack(mid_languages, 1, 7) }
                end,
            },
        }
        UIManager:show(mid_viewer)
        UIManager:forceRePaint()
        local mid_globe = mid_viewer._titlebar.left_button
        tapButton(mid_globe)
        local mid_picker = assert(mid_viewer._actions_menu)
        local mid_more = assert(mid_picker:getButtonById("more_languages"))
        checkAttached("language-menu-mid-picker", mid_picker, mid_globe, nil, mid_viewer.frame.dimen)
        tapButton(mid_more)
        local mid_choices = assert(mid_viewer._actions_menu)
        screen:shot(output .. "/chat-language-mid.png")
        checkAttached("language-menu-mid", mid_choices, mid_more, mid_picker, mid_viewer.frame.dimen)
        assert(mid_choices:getContentSize():notIntersectWith(mid_picker:getContentSize()),
            "More languages covers the first language menu")
        assert(not mid_choices.cropping_widget and not mid_choices:getButtonById("language_auto"))
        tap(screen:getWidth() - 1, 0)
        tap(screen:getWidth() - 1, 0)
        tapButton(mid_viewer.button_table:getButtonById("chat_actions"))
        tapButton(mid_viewer._actions_menu:getButtonById("request_options"))
        local request_options = UIManager:getTopmostVisibleWidget()
        assert(request_options.title == "Request options")
        UIManager:close(mid_viewer)
        assert(not UIManager:isWidgetShown(request_options), "Closed Chat left Request options open")

        UIManager:show(viewer)
        UIManager:forceRePaint()
        screen:shot(output .. "/chat.png")
        local toolbar = viewer.button_table
        assert(toolbar:getButtonById("close") == nil, "Chat has a duplicate Close")
        for _, row in ipairs(toolbar.buttons) do
            for _, spec in ipairs(row) do
                check(spec.id, toolbar:getButtonById(spec.id))
            end
        end
        local reply = toolbar:getButtonById("ask_another_question")
        assert(reply.text == "Reply…" and reply.text_font_bold
            and reply.dimen.w > toolbar:getButtonById("chat_actions").dimen.w)
        local save = toolbar:getButtonById("save_destinations")
        local more = toolbar:getButtonById("chat_actions")
        local save_label, reply_label = save.label_widget, reply.label_widget
        assert(reply_label.face.size == save_label.face.size and reply_label.bold and not save_label.bold
            and not reply_label:isTruncated() and not save_label:isTruncated(), "Chat toolbar typography")
        local copy = toolbar:getButtonById("copy_chat")
        assert(more.icon == "appbar.menu" and more.dimen.w == copy.dimen.w,
            "Chat menu should match the Copy touch target")
        assert(copy.dimen.y == more.dimen.y and more.dimen.y == save.dimen.y and more.dimen.y == reply.dimen.y,
            "Compact chat toolbar no longer fits on one row")
        local row = toolbar.buttons[1]
        for i = 1, #row - 1 do
            assert(not row[i].no_vertical_sep, "Chat toolbar needs a separator after " .. row[i].id)
        end
        tapButton(save)
        local destinations = UIManager:getTopmostVisibleWidget()
        screen:shot(output .. "/chat-save-menu.png")
        checkMenu("save-menu", destinations, save)
        assert(destinations.title == "Save reply")
        assert(toolbar:getButtonById("copy_chat").icon == "hl.copy")
        local notebook_button = assert(destinations:getButtonById("save_to_notebook"))
        tapButton(notebook_button)
        local notebook_menu = assert(viewer._actions_menu)
        assert(notebook_menu.title == "Notebook" and notebook_menu:getButtonById("append_chat"))
        checkAttached("notebook-menu", notebook_menu, notebook_button, destinations, viewer.frame.dimen)
        screen:shot(output .. "/chat-notebook-menu.png")
        tap(screen:getWidth() - 1, 0)
        assert(UIManager:isWidgetShown(destinations) and not UIManager:isWidgetShown(notebook_menu)
            and viewer._actions_menu == destinations, "Outside tap must close only Notebook")
        tapButton(destinations:getButtonById("save_chat"))
        assert(saved and toolbar:getButtonById("save_destinations").text == "Save…")
        assert(toolbar:getButtonById("chat_actions").icon == "appbar.menu")
        tapButton(toolbar:getButtonById("copy_chat"))
        assert(UIManager:getTopmostVisibleWidget().text == translate("No chat to copy"))
        UIManager:close(UIManager:getTopmostVisibleWidget())
        UIManager:forceRePaint()

        local history = require("koassistant_message_history"):new()
        history:addUserMessage("Question for the clipboard fixture.")
        local raw_answer = ("Visible **formatting** and [source] metadata.\n\n"):rep(60)
            .. "\n```lua\n  a[1] = b ** c\n```\n\nLast authored line."
        history:addAssistantMessage(raw_answer)
        local highlight = reader.highlight
        highlight:onHold(nil, { pos = point })
        local word_selection = assert(highlight.selected_text)
        highlight:clear()
        local definition = Viewer:new{
            title = "Quick Define", text = "A book definition.", original_history = history,
            selection_data = word_selection, original_highlighted_text = word_selection.text,
            configuration = {
                document_path = reader.document.file,
                _rerun_action = { id = "quick_define" },
                features = { minimal_buttons = true },
            },
        }
        local annotations = reader.annotation.annotations
        local annotation_count = #annotations
        UIManager:show(definition)
        UIManager:forceRePaint()
        tapButton(assert(definition.button_table:getButtonById("dictionary_actions")))
        tapButton(assert(definition._actions_menu:getButtonById("save_destinations")))
        local save_menu = definition._actions_menu
        local book_note = save_menu and save_menu.getButtonById and save_menu:getButtonById("book_note")
        if book_note then tapButton(book_note) end
        local note_editor
        for widget in UIManager:topdown_widgets_iter() do
            if widget._input_widget then
                note_editor = widget
                break
            end
        end
        assert(note_editor and #annotations == annotation_count + 1,
            "Quick Define did not open a book note editor for the selected word")
        local note
        for _, item in ipairs(annotations) do
            if item.pos0 == word_selection.pos0 and item.pos1 == word_selection.pos1 then note = item end
        end
        assert(note and note.drawer == "none", "Quick Define created a highlight or extended the word")
        local cancel = assert(note_editor.button_table:getButtonById("close"))
        tapButton(cancel)
        assert(#annotations == annotation_count and UIManager:isWidgetShown(definition),
            "Cancel must remove only the new note and return to Quick Define")
        UIManager:close(definition)
        UIManager:forceRePaint()

        viewer.original_history = history
        viewer.configuration.features.copy_content = "ask"
        tapButton(toolbar:getButtonById("copy_chat"))
        assert(UIManager:getTopmostVisibleWidget().text == "Copied")
        assert(Device.input.getClipboardText() == raw_answer)
        UIManager:close(UIManager:getTopmostVisibleWidget())
        viewer.original_history = nil

        local refresh = assert(io.open(output .. "/more-refresh.tsv", "w"))
        refresh:write("phase\tmode\tx\ty\tw\th\n")
        local function traceRefresh(phase, action)
            local original = dbg.v
            local count = 0
            function dbg:v(message, update, ...)
                if message == "triggering refresh" then
                    local box = update.region
                    assert(box.w < screen:getWidth() and box.h < screen:getHeight(),
                        "Opening or dismissing More requested a full-screen refresh")
                    refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n",
                        phase, update.mode, box.x, box.y, box.w, box.h))
                    count = count + 1
                end
                return original(self, message, update, ...)
            end
            local success, result = pcall(action)
            dbg.v = original
            assert(success, result)
            assert(count > 0, "No refresh for More " .. phase)
            return result
        end

        local more = traceRefresh("open", showMore)
        screen:shot(output .. "/chat-more.png")
        local labels = {
            { { "view_settings", "View settings…" }, { "request_options", "Request options…" } },
            { { "tag_chat", "Tags" }, { "pin_star", "Pin / Star" } },
            { { "export_chat", "Export" }, { "toggle_markdown", "View as plain text" } },
            { { "toggle_web_search", "Web Search · ON" }, { "toggle_highlight", "Hide Quote" } },
            { { "top", "Top" }, { "bottom", "Bottom" } },
        }
        for _, row in ipairs(labels) do
            for _, spec in ipairs(row) do
                local button = assert(more:getButtonById(spec[1]))
                assert(button.text == spec[2] and button.align == "center")
                check(spec[1], button)
            end
        end
        local menu_box = more.movable.dimen
        assert(menu_box.y + menu_box.h <= toolbar:getButtonById("chat_actions").dimen.y,
            "More covers its trigger")
        traceRefresh("close", function()
            tap(viewer.frame.dimen.x + 1, viewer.frame.dimen.y + 1)
        end)
        refresh:close()
        screen:shot(output .. "/chat-more-dismissed.png")
        assert(not viewer._actions_menu and UIManager:isWidgetShown(viewer))
        more = showMore()
        tapButton(more:getButtonById("toggle_web_search"))
        assert(viewer.session_web_search_override == false and viewer:captureState().session_web_search_override == false)
        more = showMore()
        local web_off = more:getButtonById("toggle_web_search")
        assert(web_off.text == "Web Search · OFF")
        check("web-off", web_off)
        local pin_star = more:getButtonById("pin_star")
        tapButton(pin_star)
        local pin_menu = assert(viewer._actions_menu)
        screen:shot(output .. "/chat-pin-menu.png")
        assert(pin_menu ~= more and UIManager:isWidgetShown(more), "Pin menu replaced the More panel")
        local parent_box = more:getContentSize()
        local pin_box = pin_menu:getContentSize()
        assert(pin_box.x + pin_box.w <= parent_box.x or pin_box.y + pin_box.h <= parent_box.y
            or parent_box.x + parent_box.w <= pin_box.x or parent_box.y + parent_box.h <= pin_box.y,
            "The short Pin menu hides the More panel")
        checkAttached("pin-menu", pin_menu, pin_star, more, viewer.frame.dimen)
        tap(viewer.frame.dimen.x + 1, viewer.frame.dimen.y + 1)
        assert(viewer._actions_menu == more and UIManager:isWidgetShown(more)
            and not UIManager:isWidgetShown(pin_menu), "An outside tap did not dismiss exactly one menu")
        tapButton(pin_star)
        pin_menu = assert(viewer._actions_menu)
        assert(pin_menu:getButtonById("pin").text == "Pin as Artifact")
        check("pin", pin_menu:getButtonById("pin"))
        check("star", pin_menu:getButtonById("star"))
        tapButton(pin_menu:getButtonById("pin"))
        assert(pinned and not viewer._actions_menu)

        viewer.original_history = history
        viewer.configuration.features.export_content = "ask"
        more = showMore()
        local export = more:getButtonById("export_chat")
        tapButton(export)
        local export_menu = assert(viewer._actions_menu)
        assert(export_menu.title == "Export Content")
        checkAttached("export-menu", export_menu, export, more, viewer.frame.dimen)
        screen:shot(output .. "/chat-export-menu.png")
        tap(viewer.frame.dimen.x + 1, viewer.frame.dimen.y + 1)
        assert(viewer._actions_menu == more and not UIManager:isWidgetShown(export_menu))
        viewer.original_history = nil
        local view_settings = more:getButtonById("view_settings")
        tapButton(view_settings)
        local settings_menu = assert(viewer._actions_menu)
        assert(settings_menu.title == "View settings")
        checkAttached("view-settings-menu", settings_menu, view_settings, more, viewer.frame.dimen)
        screen:shot(output .. "/chat-view-settings-menu.png")
        UIManager:close(settings_menu)
        assert(viewer._actions_menu == more)
        tapButton(more:getButtonById("toggle_highlight"))
        assert(viewer.hide_highlighted_text == true)
        UIManager:close(UIManager:getTopmostVisibleWidget())
        more = showMore()
        assert(more:getButtonById("toggle_highlight").text == "Show Quote")
        tapButton(more:getButtonById("bottom"))
        checkPositionAfterRecreation()
        more = showMore()
        tapButton(more:getButtonById("top"))
        assert(viewer.scroll_text_w.v_scroll_bar.low == 0)
        more = showMore()
        local markdown = viewer.render_markdown
        tapButton(more:getButtonById("toggle_markdown"))
        assert(viewer.render_markdown ~= markdown)
        more = showMore()
        tapButton(more:getButtonById("bottom"))
        checkPositionAfterRecreation()

        tapButton(reply)
        local dialog = assert(viewer._reply_dialog)
        assert(dialog:isKeyboardVisible())
        local keyboard = dialog._input_widget.keyboard
        assert(keyboard:getKeyboardLayout() == language)
        local button_table = dialog.button_table
        local close, send = button_table:getButtonById("close"), button_table:getButtonById("send")
        assert(dialog.title == "Reply" and close.text == "Cancel" and send.text == "Send")
        check("reply-close", close)
        check("reply-send", send)
        assert(dialog.dialog_frame.dimen.y + dialog.dialog_frame.dimen.h <= keyboard.dimen.y,
            "Reply overlaps its keyboard")
        assert(close.dimen.y + close.dimen.h <= keyboard.dimen.y and send.dimen.y + send.dimen.h <= keyboard.dimen.y,
            "Reply commands overlap the keyboard")
        assert(send.text_font_bold and not button_table:getButtonById("attached_passage").text_font_bold)
        tap(send.dimen.x + math.floor(send.dimen.w / 2), send.dimen.y + math.floor(send.dimen.h / 2))
        local empty_reply_notice = UIManager:getTopmostVisibleWidget()
        assert(empty_reply_notice.text == "Type a reply first." and submitted == nil
            and viewer._reply_dialog == dialog and dialog:isKeyboardVisible(),
            string.format("Empty reply produced %s; submitted=%s, drawer=%s, keyboard=%s, current=%s",
                tostring(empty_reply_notice.text), tostring(submitted), tostring(viewer._reply_dialog == dialog),
                tostring(dialog:isKeyboardVisible()), tostring(dialog:getInputText())))
        screen:shot(output .. "/reply-empty.png")
        UIManager:close(empty_reply_notice)
        local draft = "Сохранённый черновик. Draft text."
        dialog:setInputText(draft, true)
        UIManager:forceRePaint()
        screen:shot(output .. "/reply.png")
        assert(viewer:captureState().reply_draft == draft)
        tapButton(close)
        assert(viewer.reply_draft == draft and not viewer._reply_dialog and not UIManager:isWidgetShown(keyboard))
        tapButton(reply)
        dialog = assert(viewer._reply_dialog)
        assert(dialog:getInputText() == draft)
        tapButton(dialog.button_table:getButtonById("send"))
        assert(submitted == draft and viewer.reply_draft == draft and not viewer._reply_dialog)
        observe(output, "keyboard-draft", {
            layout = keyboard:getKeyboardLayout(), draft = viewer.reply_draft, sent = submitted,
        })

        viewer:markChatSaved(false)
        assert(toolbar:getButtonById("save_destinations").text == "Save…")
        UIManager:forceRePaint()
        check("saved", toolbar:getButtonById("save_destinations"))
        viewer:markChatSaved(true)
        assert(toolbar:getButtonById("save_destinations").text == "Save…")
        UIManager:forceRePaint()
        check("saved-auto", toolbar:getButtonById("save_destinations"))

        more = showMore()
        tapButton(more:getButtonById("pin_star"))
        local nested = assert(viewer._actions_menu)
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(more) and not UIManager:isWidgetShown(nested)
            and not viewer._actions_menu, "Closing Chat left an owned submenu")

        local notebook_owner = Viewer:new{
            title = "Chat", text = "Chat attached to a book.",
            _plugin = reader.koassistant,
            configuration = { document_path = reader.document.file, features = {} },
        }
        UIManager:show(notebook_owner)
        UIManager:forceRePaint()
        local notebook_button = assert(notebook_owner.button_table:getButtonById("save_destinations"))
        assert(notebook_button.text == "Notebook…")
        tapButton(notebook_button)
        local nested_notebook = assert(notebook_owner._actions_menu)
        assert(nested_notebook.title == "Notebook" and nested_notebook:getButtonById("view_notebook"))
        UIManager:close(notebook_owner)
        assert(not UIManager:isWidgetShown(nested_notebook)
            and not notebook_owner._actions_menu, "Closing Chat left Notebook open")

        local autosaved = Viewer:new{
            title = "Chat", text = "Saved reply.",
            configuration = { features = { auto_save_all_chats = true } },
        }
        UIManager:show(autosaved)
        UIManager:forceRePaint()
        local save_button = autosaved.button_table:getButtonById("save_destinations")
        assert(save_button.text == "Save" and not save_button.enabled)
        check("autosaved", save_button)
        UIManager:close(autosaved)
        local assistant = reader.koassistant
        local passage = ("A long selected line in two scripts: «слово». "):rep(80)
            .. "Last selected words."
        local long_viewer = Viewer:new{
            title = "Chat", text = raw_answer, original_history = history,
            original_highlighted_text = passage,
            configuration = {
                features = { _assistant_passage_preview = true, render_markdown = true,
                    _compose_nearby_text = ">>>A long selected line... Nearby evidence <reader> & book. End of surrounding text." },
            },
            _plugin = {
                getCombinedLanguages = function() return { "English", "Russian" } end,
            },
        }
        UIManager:show(long_viewer)
        UIManager:forceRePaint()
        screen:shot(output .. "/chat-long-formatted.png")
        local globe = long_viewer._titlebar.left_button
        check("answer-language", globe)
        local icon = globe.image.dimen
        local globe_box = globe.dimen
        assert(math.abs(2 * (icon.y - globe_box.y) + icon.h - globe_box.h) <= 2,
            "The globe is vertically off center in its touch area")
        assert(long_viewer._titlebar.subtitle_widget.text == "Follow input")
        tapButton(globe)
        local languages = UIManager:getTopmostVisibleWidget()
        screen:shot(output .. "/chat-language-menu.png")
        checkMenu("language-menu", languages, globe, true)
        local lang_box = languages.movable.dimen
        assert(lang_box.w < long_viewer.width * 0.8 and lang_box.h < screen:getHeight() * 0.55,
            "Three answer-language choices should occupy a compact popup")
        assert(languages.title == "Language for next reply" and not languages.cropping_widget)
        local auto = languages:getButtonById("language_auto")
        local english = languages:getButtonById("language_English")
        local russian = languages:getButtonById("language_Russian")
        check("language-auto", auto)
        check("language-english", english)
        check("language-russian", russian)
        assert(auto.text == "✓  Follow question or selection" and russian.text == "Russian")
        tapButton(russian)
        local confirm = UIManager:getTopmostVisibleWidget()
        assert(confirm.ok_text == "Use")
        confirm.ok_callback()
        UIManager:close(confirm)
        assert(long_viewer.configuration.features.response_language == "Russian")
        assert(long_viewer._titlebar.subtitle_widget.text == "Russian")
        UIManager:forceRePaint()
        tapButton(globe)
        languages = assert(long_viewer._actions_menu)
        assert(languages:getButtonById("language_Russian").text == "✓  Russian")
        screen:shot(output .. "/chat-language-selected.png")
        tapButton(languages:getButtonById("language_auto"))
        confirm = assert(long_viewer._actions_menu)
        assert(confirm.ok_text == "Use" and confirm.text == "Follow the language of your question or selection?")
        UIManager:close(confirm)
        UIManager:forceRePaint()
        assert(long_viewer.configuration.features.response_language == "Russian")
        long_viewer._plugin.getCombinedLanguages = function() return {} end
        local primary = require("prompts/system_prompts").parseUserLanguages(nil)
        tapButton(globe)
        languages = assert(long_viewer._actions_menu)
        check("language-fallback", languages:getButtonById("language_" .. primary))
        assert(languages:getButtonById("language_Russian").text == "✓  Russian")
        UIManager:close(languages)
        UIManager:forceRePaint()
        tapButton(long_viewer._passage_button)
        local context = UIManager:getTopmostVisibleWidget()
        assert(context.text:find("Selected passage\n" .. passage, 1, true),
            "An incomplete nearby excerpt must keep the original selection in full")
        assert(context.text:find("End of surrounding text.", 1, true))
        local context_scroll = context.scroll_text_w
        local context_html = context_scroll.htmlbox_widget
        assert(context_html.page_count > 1, "The complete source is not scrollable")
        local first_page = context_html.document:openPage(1)
        local first_point, last_point
        for _, line in ipairs(first_page:getPageText()) do
            if line[1].word == "A" and line[2] and line[2].word == "long" and line[3] then
                local function point(word)
                    return Geom:new{
                        x = context_html.dimen.x + math.floor((word.x0 + word.x1) / 2),
                        y = context_html.dimen.y + math.floor((word.y0 + word.y1) / 2),
                    }
                end
                first_point, last_point = point(line[1]), point(line[3])
                break
            end
        end
        first_page:close()
        assert(first_point and last_point, "The fixture quote is missing from the first source page")
        local copied
        local native_copy = Device.input.setClipboardText
        Device.input.setClipboardText = function(text) copied = text end
        UIManager:sendEvent(Event:new("Gesture", { ges = "hold", pos = first_point, time = time.now() }))
        UIManager:sendEvent(Event:new("Gesture", { ges = "hold_pan", pos = last_point, time = time.now() }))
        UIManager:sendEvent(Event:new("Gesture", { ges = "hold_release", pos = last_point, time = time.now() }))
        Device.input.setClipboardText = native_copy
        local toast = UIManager:getTopmostVisibleWidget()
        assert(copied == "A long selected" and toast ~= context, "The selected words were not copied")
        local copied_notice = require("koassistant_gettext")("Copied to clipboard.")
        assert(toast.text == copied_notice and not context_html.highlight_rects,
            "Copying the source should clear its selection and acknowledge the copied text")
        UIManager:close(toast)
        context_scroll:scrollToRatio(1)
        assert(context_scroll.v_scroll_bar.high == 1)
        local page = context_html.document:openPage(context_html.page_number)
        local last_words = {}
        for _, line in ipairs(page:getPageText()) do
            for _, word in ipairs(line) do last_words[#last_words + 1] = word.word end
        end
        page:close()
        assert(table.concat(last_words, " "):find("<reader> & book. End of surrounding text.", 1, true),
            "The rendered source lost the last line or did not treat the quote as literal text")
        UIManager:close(context)
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == long_viewer)
        local Key = require("device/key")
        UIManager:sendEvent(Event:new("KeyPress", Key:new("Up", {})))
        assert(long_viewer.button_table:getFocusItem() == long_viewer._passage_button
            and long_viewer._passage_button.frame.invert, "D-pad focus should reach the quote button")
        UIManager:forceRePaint()
        screen:shot(output .. "/explain-quote-key-focus.png")
        UIManager:sendEvent(Event:new("KeyPress", Key:new("Press", {})))
        local keyed_context = UIManager:getTopmostVisibleWidget()
        assert(keyed_context ~= long_viewer and keyed_context.title == require("koassistant_gettext")("Nearby text"),
            "D-pad confirmation did not open the full quote")
        UIManager:close(keyed_context)
        assert(UIManager:getTopmostVisibleWidget() == long_viewer
            and long_viewer.button_table:getFocusItem() == long_viewer._passage_button,
            "Closing the full quote should return focus to Explain")
        local html = long_viewer.scroll_text_w.htmlbox_widget
        assert(html.page_count > 1)
        local words = {}
        for number = math.max(1, html.page_count - 1), html.page_count do
            local page = html.document:openPage(number)
            for _, line in ipairs(page:getPageText()) do
                for _, item in ipairs(line) do
                    if item.word then words[#words + 1] = item.word end
                end
            end
            page:close()
        end
        local rendered_tail = table.concat(words, " ")
        assert(rendered_tail:find("a[1] = b ** c", 1, true), rendered_tail)
        assert(rendered_tail:find("Last authored line.", 1, true), rendered_tail)
        long_viewer.scroll_text_w:scrollToRatio(1)
        long_viewer:toggleMarkdown()
        UIManager:forceRePaint()
        assert(long_viewer.scroll_text_w.text_widget.text == raw_answer)
        assert(long_viewer.scroll_text_w.v_scroll_bar.high == 1, "Format switch left the last line below view")
        screen:shot(output .. "/chat-long-plain.png")
        tapButton(long_viewer.button_table:getButtonById("copy_chat"))
        assert(Device.input.getClipboardText() == raw_answer)
        UIManager:close(UIManager:getTopmostVisibleWidget())
        UIManager:close(long_viewer)
        UIManager:forceRePaint()

        local BD = require("ui/bidi")
        local locale = require("gettext").current_lang
        BD.setup("ar")
        local mixed = ("مختصر مفيد — Mixed English, русский и مصدر 20٪.\n\n"):rep(15)
        local mirrored = Viewer:new{
            title = "Chat", text = mixed,
            configuration = { features = { response_language = "Arabic", render_markdown = true } },
            _plugin = {
                getCombinedLanguages = function() return { "English", "Arabic", "Russian" } end,
            },
        }
        UIManager:show(mirrored)
        UIManager:forceRePaint()
        screen:shot(output .. "/chat-mixed-rtl.png")
        local rtl_globe = mirrored._titlebar.left_button
        assert(rtl_globe.dimen.x > screen:getWidth() / 2)
        tapButton(rtl_globe)
        local rtl_menu = assert(mirrored._actions_menu)
        screen:shot(output .. "/chat-language-rtl.png")
        checkMenu("language-rtl", rtl_menu, rtl_globe, true)
        assert(rtl_menu:getButtonById("language_Arabic").text == "✓  Arabic")
        UIManager:close(mirrored)
        assert(not UIManager:isWidgetShown(rtl_menu))
        BD.setup(locale)
        UIManager:forceRePaint()

        local Dialogs = require("koassistant_dialogs")
        local compose_config = {
            features = {
                _focused_composer = true,
                _compose_nearby_text = "Neighbouring text.",
            },
        }
        local compose = Dialogs.showChatGPTDialog(reader, passage, compose_config, nil, assistant)
        UIManager:forceRePaint()
        assert(compose.title == "Ask AI…" and compose:isKeyboardVisible())
        assert(compose:getInputText() == "")
        local compose_send = compose.button_table:getButtonById("send")
        assert(compose_send.text_font_bold and not compose.button_table:getButtonById("attached_passage").text_font_bold)
        screen:shot(output .. "/chat-composer-empty.png")
        tapButton(compose_send)
        local empty_question_notice = UIManager:getTopmostVisibleWidget()
        assert(empty_question_notice.text == "Type a question first."
            and UIManager:isWidgetShown(compose) and compose:isKeyboardVisible())
        screen:shot(output .. "/chat-composer-empty-send.png")
        UIManager:close(empty_question_notice)
        compose:setInputText("Draft kept on return.", true)
        tapButton(compose.button_table:getButtonById("attached_passage"))
        local options = UIManager:getTopmostVisibleWidget()
        assert(options.text:find("Last selected words.", 1, true))
        tapButton(options.button_table:getButtonById("nearby_text"))
        tapButton(options.button_table:getButtonById("apply"))
        assert(compose_config.features._compose_include_nearby == true)
        assert(compose:isKeyboardVisible() and compose:getInputText() == "Draft kept on return.")
        UIManager:close(compose)

        local input_actions = Dialogs.showChatGPTDialog(reader, passage, { features = {} }, nil, assistant)
        UIManager:forceRePaint()
        local keyboard_visible = input_actions:isKeyboardVisible()
        local input_gear = assert(input_actions.title_bar.left_button)
        tapButton(input_gear)
        local menu = assert(input_actions._assistant_submenu)
        local keyboard_height = keyboard_visible and input_actions._input_widget:getKeyboardDimen().h or 0
        checkTitleMenu("input-gear", menu, input_actions.title_bar, screen:getHeight() - keyboard_height)
        screen:shot(output .. "/input-gear.png")
        tap(screen:getWidth() - 1, 0)
        assert(UIManager:isWidgetShown(input_actions) and not input_actions._assistant_submenu
            and input_actions:isKeyboardVisible() == keyboard_visible, "Outside tap changed the composer")
        tapButton(input_gear)
        menu = assert(input_actions._assistant_submenu)
        UIManager:close(input_actions)
        assert(not UIManager:isWidgetShown(menu), "Composer close left its gear menu showing")

        local panel_height = math.ceil(8.5 * (Device.display_dpi or screen:getDPI()) / 25.4)
        for _, spec in ipairs{
            { "Quick Settings", "quick-settings", assistant.onKOAssistantAISettings },
            { "Quick Actions", "quick-actions", assistant.onKOAssistantQuickActions },
        } do
            spec[3](assistant)
            UIManager:forceRePaint()
            local dialog = UIManager:getTopmostVisibleWidget()
            local box = dialog.movable.dimen
            local scrollbar = dialog.cropping_widget and dialog.cropping_widget:getScrollbarWidth() or 0
            local max_width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.9) + scrollbar
            assert(dialog.title == spec[1] and box.w <= max_width, "Unexpected size or title for " .. spec[1])
            assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
                and box.y + box.h <= screen:getHeight())
            local found_pair = false
            local found_bypass_pair = false
            local viewport = dialog.cropping_widget and dialog.cropping_widget.dimen or box
            for _, row in ipairs(dialog.buttontable.buttons_layout) do
                local first = row[1].dimen
                found_pair = found_pair or #row == 2
                found_bypass_pair = found_bypass_pair or (#row == 2
                    and row[1].text == "Skip highlight menu: OFF" and row[2].text == "AI word lookup: OFF")
                for _, button in ipairs(row) do
                    assert(button.align == "center" and not button.did_truncation_tweaks,
                        "Unexpected button style: " .. button.text)
                    if first.y >= viewport.y and first.y + first.h <= viewport.y + viewport.h then
                        check(spec[2] .. "-" .. button.text, button, panel_height)
                    end
                end
            end
            assert(found_pair, "No two-column rows in " .. spec[1])
            assert(spec[2] ~= "quick-settings" or found_bypass_pair, "Quick Settings bypass labels do not share a row")
            geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", spec[2], box.x, box.y, box.w, box.h))
            screen:shot(output .. "/" .. spec[2] .. ".png")
            if spec[2] == "quick-settings" then
                local ai_lookup = assert(dialog.buttontable:getButtonById("dictionary_language"))
                assert(ai_lookup.text:match("^AI lookup: "), "Quick Settings did not identify the AI lookup language")
                local provider = assert(dialog.buttontable:getButtonById("provider"))
                tapButton(provider)
                local choices = assert(dialog._assistant_submenu)
                checkAttached("quick-settings-provider", choices, provider, dialog)
                for _, row in ipairs(choices.buttons) do
                    for _, option in ipairs(row) do assert(option.text ~= "Close" and option.text ~= "Back") end
                end
                screen:shot(output .. "/quick-settings-provider.png")
                tap(screen:getWidth() - 1, 0)
                assert(UIManager:isWidgetShown(dialog) and not dialog._assistant_submenu)
            end
            if dialog.cropping_widget then
                local crop = dialog.cropping_widget
                local original_y = crop:getScrolledOffset().y
                swipeUp(viewport)
                assert(crop:getScrolledOffset().y > original_y, "Swipe did not scroll " .. spec[1])
                screen:shot(output .. "/" .. spec[2] .. "-swiped.png")
            end
            local gear = assert(dialog.title_bar.left_button)
            tapButton(gear)
            local child = assert(dialog._assistant_submenu)
            assert(UIManager:isWidgetShown(dialog))
            checkTitleMenu(spec[2] .. "-gear", child, dialog.title_bar, screen:getHeight())
            screen:shot(output .. "/" .. spec[2] .. "-gear.png")
            UIManager:close(dialog)
            assert(not UIManager:isWidgetShown(dialog) and not UIManager:isWidgetShown(child))
        end
        local configured = require("koassistant_languages").getAllIds()
        local last = configured[#configured]
        local many_languages = Viewer:new{
            title = "Chat", text = "An answer with many configured languages.",
            configuration = { features = { response_language = last } },
            _plugin = { getCombinedLanguages = function() return configured end },
        }
        UIManager:show(many_languages)
        UIManager:forceRePaint()
        local many_globe = many_languages._titlebar.left_button
        tapButton(many_globe)
        local picker = assert(many_languages._actions_menu)
        screen:shot(output .. "/chat-language-many.png")
        checkMenu("language-menu-many", picker, many_globe, true)
        local checked = picker:getButtonById("language_" .. last)
        assert(checked.text == "✓  " .. last and not picker.cropping_widget)
        check("configured-language-selected", checked)
        local browse = picker:getButtonById("more_languages")
        check("more-languages", browse)
        tapButton(browse)
        local all_languages = assert(many_languages._actions_menu)
        local crop = assert(all_languages.cropping_widget)
        assert(not all_languages.item_table and UIManager:isWidgetShown(picker))
        checkAttached("language-menu-all", all_languages, browse, picker)
        screen:shot(output .. "/chat-language-all.png")
        tap(screen:getWidth() - 1, 0)
        assert(many_languages._actions_menu == picker and not UIManager:isWidgetShown(all_languages))
        tapButton(browse)
        all_languages = assert(many_languages._actions_menu)
        crop = assert(all_languages.cropping_widget)
        local viewport = crop.dimen
        local other = configured[#configured - 1]
        local target = all_languages:getButtonById("language_" .. other)
        for _ = 1, #configured do
            if target.dimen.y >= viewport.y and target.dimen.y + target.dimen.h <= viewport.y + viewport.h then break end
            local before_y = crop:getScrolledOffset().y
            swipeUp(viewport)
            assert(crop:getScrolledOffset().y > before_y, "Last configured language is out of swipe reach")
        end
        assert(target.dimen.y >= viewport.y and target.dimen.y + target.dimen.h <= viewport.y + viewport.h)
        screen:shot(output .. "/chat-language-all-swiped.png")
        tapButton(target)
        assert(not UIManager:isWidgetShown(all_languages) and not UIManager:isWidgetShown(picker))
        local confirmation = UIManager:getTopmostVisibleWidget()
        assert(confirmation.ok_text == "Use")
        confirmation.ok_callback()
        UIManager:close(confirmation)
        assert(many_languages.configuration.features.response_language == other)
        UIManager:close(many_languages)
        geometry:close()
    end, debug.traceback)
    if ok then
        checkLiveComposerRotation(reader, output, function(success, failure)
            if success then
                checkLiveReplyRotation(reader, output, function(reply_success, reply_failure)
                    if not reply_success then
                        finish(false, reply_failure)
                        return
                    end
                    checkDefinitionRequestOptions(reader, output, function(options_success, options_failure)
                        if options_success then
                            checkFontSizeOwnership(reader, output, function(font_success, font_failure)
                                if font_success then
                                    checkSaveDestinations(reader, output, function(save_success, save_failure)
                                        if save_success then
                                            checkMoreWorkflows(reader, output, function(more_success, more_failure)
                                                if not more_success then return finish(false, more_failure) end
                                                checkMultiBookSave(reader, output, function(history_success, history_failure)
                                                    if not history_success then return finish(false, history_failure) end
                                                    local scenario = assert(os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO"))
                                                    local scenarios_dir = assert(scenario:match("^(.*/)"))
                                                    local bulk = dofile(scenarios_dir .. "assistant-history-bulk.lua")
                                                    bulk(reader, output, function(bulk_success, bulk_failure)
                                                        if not bulk_success then return finish(false, bulk_failure) end
                                                        local source = dofile(scenarios_dir .. "assistant-source.lua")
                                                        source.checkLifecycle(reader, output, replaceQuery, tap, finish)
                                                    end)
                                                end)
                                            end)
                                        else
                                            finish(false, save_failure)
                                        end
                                    end)
                                else
                                    finish(false, font_failure)
                                end
                            end)
                        else
                            finish(false, options_failure)
                        end
                    end)
                end)
            else
                finish(false, failure)
            end
        end)
    else
        finish(false, err)
    end
end
