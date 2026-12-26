local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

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

return function(reader, point, output, finish, repaint)
    local screen = Device.screen
    local highlight, dictionary, assistant = reader.highlight, reader.dictionary, reader.koassistant
    local original_lookup, original_stardict = dictionary.startSdcv, dictionary.stardictLookup
    local original_translate = Trapper.dismissableRunInSubprocess
    local original_defer, original_online = NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline
    local original_bypass = rawget(assistant, "executeHighlightBypassAction")
    local original_features = assistant.settings:readSetting("features")
    local original_dictionary_actions = assistant.settings:readSetting("dictionary_popup_actions")
    local restore_query
    local default_action = G_reader_settings:readSetting("default_highlight_action")
    local mode, deferred, complete, composer_for_failure

    local function top()
        return UIManager:getTopmostVisibleWidget()
    end

    local function gesture(name, pos)
        UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
    end

    local function tap(button)
        local box = button.dimen
        gesture("tap", Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + 2 })
    end

    local function selectWord()
        gesture("hold", point)
        assert(highlight.selected_text and highlight.selected_text.text == "Reader")
        gesture("hold_release", point)
        UIManager:forceRePaint()
        return highlight.highlight_dialog
    end

    local function pressIcon(icon)
        local menu = assert(selectWord())
        for _, row in ipairs(menu.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.icon == icon then
                    tap(button)
                    UIManager:forceRePaint()
                    return
                end
            end
        end
        error("Missing selection action " .. icon)
    end

    local function pressAI(label)
        local menu = assert(selectWord())
        tap(assert(menu:getButtonById("highlight_ai")))
        UIManager:forceRePaint()
        for _, row in ipairs(top().buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == label then
                    tap(button)
                    UIManager:forceRePaint()
                    return
                end
            end
        end
        error("Missing AI selection action " .. label)
    end

    local function assertCleared(label)
        assert(top() == reader and not highlight.highlight_dialog, label .. " left a popup open")
        assert(not highlight.hold_pos and not highlight.selected_text and not highlight.clear_id,
            label .. " left the book selection active")
        assert(not next(reader.view.highlight.temp), label .. " left temporary highlight rectangles")
    end

    local function closeResult(label, close)
        repaint("result-" .. label, close)
        assertCleared(label)
        screen:shot(output .. "/result-" .. label .. ".png")
    end

    local function closeMessage(text)
        local message = top()
        assert(message ~= reader and message.text and message.text:find(text, 1, true), "Missing status: " .. text)
        UIManager:close(message)
    end

    if os.getenv("KINDLE_STACKED_LOOKUPS") == "1" then
        local ok, err = xpcall(function()
            local scenario = assert(os.getenv("KINDLE_SELECTION_RESULTS_SCENARIO"))
            local helper = dofile((scenario:gsub("selection%-results%.lua$", "lookup-results.lua")))
            helper(reader, output, finish, pressIcon, pressAI, replaceQuery)
        end, debug.traceback)
        if not ok then finish(false, err) end
        return
    end

    local ok, err = xpcall(function()
        dictionary.startSdcv = function()
            return { { dict = "Fixture", word = "Reader", definition = "One who reads." } }
        end
        Trapper.dismissableRunInSubprocess = function()
            local language = mode == "malformed-language" and {} or "en"
            return mode ~= "interrupted", mode == "failed" and {} or { { { "Translated text.", "Reader" } }, nil, language }
        end
        NetworkMgr.willRerunWhenOnline = function() return false end
        NetworkMgr.runWhenOnline = function(_, run) run() end

        assertCleared("Initial reader")
        screen:shot(output .. "/result-before.png")

        selectWord()
        local document, active = reader.document, highlight.selected_text
        local capture = assert(package.loaded.vocab_notes.capture)
        local old_context, old_text = rawget(document, "getSelectedWordContext"), rawget(document, "getTextFromXPointers")
        local extract_text = document.getTextFromXPointers
        local restored
        document.getSelectedWordContext = function(self)
            self:clearSelection()
            error("Fixture context extraction failed")
        end
        document.getTextFromXPointers = function(self, first, last, visible)
            restored = first == active.pos0 and last == active.pos1 and visible
            return extract_text(self, first, last, visible)
        end
        local captured, entry = pcall(capture, "Reader", "Definition", reader, active)
        document.getSelectedWordContext, document.getTextFromXPointers = old_context, old_text
        assert(captured and entry.word == "Reader" and restored, "Context capture lost an active selection on error")
        closeResult("vocabulary-context-error", function() highlight:onClose() end)
        pressIcon("hl.dict")
        local result = top()
        assert(result == dictionary.dict_window and highlight.selected_text, "Missing Dictionary lookup")
        closeResult("dictionary-direct", function() UIManager:close(result) end)
        gesture("tap", point)
        assertCleared("Tap after direct Dictionary close")

        pressIcon("hl.dict")
        result = top()
        assert(result == dictionary.dict_window and highlight.selected_text, "Missing Dictionary lookup")
        closeResult("dictionary-outside", function()
            local box = result.dimen
            local x = box.x > 4 and 2 or screen:getWidth() - 3
            local y = box.y > 4 and 2 or screen:getHeight() - 3
            gesture("tap", Geom:new{ x = x, y = y })
        end)

        pressIcon("hl.dict")
        result = top()
        local selection = highlight.selected_text
        result:setTemporaryLargeWindowMode()
        local enlarged = top()
        assert(enlarged ~= result and enlarged == dictionary.dict_window
            and UIManager:isWidgetShown(result) and highlight.selected_text == selection,
            "Large Dictionary window did not inherit the source")
        UIManager:forceRePaint()
        closeResult("dictionary-expanded", function() enlarged:onClose() end)

        pressIcon("hl.dict")
        top():setTemporaryLargeWindowMode()
        enlarged = top()
        assert(enlarged._is_temporary_large_window)
        closeResult("dictionary-expanded-direct", function() UIManager:close(enlarged) end)
        assert(not DictQuickLookup.temp_large_window_request, "Direct close left temporary large mode enabled")

        -- A selection callback can end without opening a result at all.
        dictionary.stardictLookup = function() end
        pressIcon("hl.dict")
        assert(top() == reader and highlight.hold_pos)
        closeResult("next-tap", function() gesture("tap", point) end)
        dictionary.stardictLookup = original_stardict

        pressIcon("hl.translate")
        result = top()
        assert(result.context and result.context.original == "Reader", "Missing Translate result")
        closeResult("translate", function() result:onClose() end)

        mode = "malformed-language"
        pressIcon("hl.translate")
        result = top()
        assert(result.context and result.context.original == "Reader", "Invalid detected language prevented translation")
        closeResult("translate-malformed-language", function() result:onClose() end)

        mode = "failed"
        pressIcon("hl.translate")
        closeResult("translate-failed", function() closeMessage("Translation failed.") end)
        gesture("tap", point)
        assertCleared("Tap after failed Translate")

        mode = "interrupted"
        pressIcon("hl.translate")
        closeResult("translate-cancel", function() closeMessage("Translation interrupted.") end)
        G_reader_settings:saveSetting("default_highlight_action", "translate")
        assert(not selectWord(), "Hold Translate opened a selection menu")
        closeResult("translate-hold-cancel", function() closeMessage("Translation interrupted.") end)
        mode = "failed"
        assert(not selectWord(), "Hold Translate opened a selection menu")
        closeResult("translate-hold-failed", function() closeMessage("Translation failed.") end)
        gesture("tap", point)
        assertCleared("Tap after interrupted Hold Translate")
        G_reader_settings:saveSetting("default_highlight_action", default_action)

        mode = nil
        NetworkMgr.willRerunWhenOnline = function(_, run)
            deferred = run
            return true
        end
        pressIcon("hl.translate")
        assertCleared("Pending Wi-Fi")
        assert(deferred, "Translate did not defer the request")()
        result = top()
        assert(result.context and result.context.original == "Reader")
        UIManager:forceRePaint()
        tap(result.titlebar.left_button)
        local translate_menu = assert(result.child)
        assert(translate_menu:getButtonById("book_note"), "Deferred Translate lost its source actions")
        assert(translate_menu:onClose() and top() == result)
        closeResult("translate-after-wifi", function() result:onClose() end)

        deferred = nil
        Translator:showTranslation("Reader", true, nil, nil, true)
        local ReaderUI = require("apps/reader/readerui")
        local open_reader = ReaderUI.instance
        ReaderUI.instance = nil
        local invoked, failure = pcall(deferred)
        ReaderUI.instance = open_reader
        assert(invoked, failure)
        assertCleared("Deferred translation after the book closes")

        NetworkMgr.willRerunWhenOnline = original_defer

        pressAI("Ask AI… →")
        local composer = assert(assistant.current_input_dialog, "Missing Ask AI composer")
        closeResult("ai-ask", function() composer:onCloseDialog() end)

        local request_prompt, request_mode
        local expected_selection = "Reader"
        restore_query = replaceQuery(function(messages, config, callback)
            local source = config.features.selection_data
            assert(source and source.text == expected_selection and not highlight.selected_text,
                "The AI request did not take ownership of the selection")
            assert(not complete, "Concurrent AI fixture requests")
            request_prompt = messages[#messages].content
            request_mode = config.features.dictionary_context_mode
            complete = callback
            return { _streaming = true }
        end)
        local function openBookText(viewer, included)
            local subtitle = assert(viewer._titlebar.subtitle_widget)
            local status = included and "Sent: selected and nearby text" or "Sent: selected text only"
            assert(subtitle.text == status .. "  ›" and not subtitle:isTruncated())
            local area = viewer:getSentBookTextTouchArea()
            gesture("tap", Geom:new{
                x = area.x + math.floor(area.w / 2),
                y = area.y + math.floor(area.h / 2),
            })
            UIManager:forceRePaint()
            local sent = top()
            assert(sent ~= viewer and sent.title == "Book text sent" and not complete)
            return sent
        end
        for _, action in ipairs({ { "Quick Define", "quick_define" }, { "Explain", "explain" } }) do
            pressAI(action[1])
            if action[2] == "quick_define" then
                assert(request_prompt:find("One line only.", 1, true), "Quick Define sent the wrong prompt")
            end
            local answer = action[2] == "explain"
                and ("AI fixture response. A paragraph long enough to scroll.\n\n"):rep(110)
                or "AI fixture response."
            assert(complete, "Missing request from " .. action[1])(true, answer)
            complete = nil
            result = top()
            assert(result.text and result.text:find("AI fixture response.", 1, true), "Missing AI action result")
            if action[2] == "explain" then
                assert(not result._passage_button and result._titlebar.title == "Explain · Reader")
                UIManager:forceRePaint()
                Device.screen:shot(output .. "/explain-quote.png")
                local function more()
                    tap(assert(result.button_table:getButtonById("chat_actions")))
                    return top()
                end
                local menu = more()
                assert(not menu:getButtonById("top") and not menu:getButtonById("bottom")
                    and not menu:getButtonById("request_options"))
                Device.screen:shot(output .. "/explain-actions.png")
                menu:onClose()
                UIManager:forceRePaint()
                local beginning, ending = result.button_table:getButtonById("top"), result.button_table:getButtonById("bottom")
                for _, expected_markdown in ipairs({ result.render_markdown, not result.render_markdown }) do
                    assert(result.render_markdown == expected_markdown)
                    assert(not beginning.enabled and ending.enabled)
                    tap(ending)
                    assert(result.scroll_text_w.v_scroll_bar.high == 1 and beginning.enabled and not ending.enabled)
                    tap(beginning)
                    assert(result.scroll_text_w.v_scroll_bar.low == 0 and not beginning.enabled and ending.enabled)
                    result:toggleMarkdown()
                    UIManager:forceRePaint()
                end
                Device.screen:shot(output .. "/explain-navigation.png")
                local stored = result.configuration.features._original_context
                local was_sent = result._message_history:getBookSourceKinds().nearby == true
                local sent = openBookText(result, was_sent)
                assert(sent.text:find("Selected text\nReader", 1, true)
                    and (sent.text:find("Nearby text\n", 1, true) ~= nil) == was_sent)
                Device.screen:shot(output .. "/explain-sent-source.png")
                sent:onClose()
                local function regenerate(with_context, used)
                    tap(assert(more():getButtonById("regenerate")))
                    local source = top()
                    assert(source.title == "Regenerate"
                        and source.text:find("【Reader】", 1, true)
                        and source.text:find(used and "Nearby text used" or "Nearby text available", 1, true)
                        and source.frame.dimen.h < Device.screen:getHeight() * 0.7
                        and not source.button_table:getButtonById("nearby_default")
                        and stored:find(">>>Reader<<<", 1, true))
                    Device.screen:shot(output .. (used and "/explain-request.png" or "/explain-source-excluded.png"))
                    tap(assert(source.button_table:getButtonById(with_context and "with_nearby" or "selection_only")))
                    assert(request_prompt:find("Reader", 1, true)
                        and (request_prompt:find(stored, 1, true) ~= nil) == with_context
                        and (request_mode ~= "none") == with_context,
                        "Explain sent the wrong context to the provider")
                    assert(UIManager:isWidgetShown(result), "Explain closed before the new answer arrived")
                    assert(complete)(true, "Regenerated Explain response.")
                    complete = nil
                    UIManager:forceRePaint()
                    local previous = result
                    result = top()
                    assert(result.text:find("Regenerated Explain response.", 1, true)
                        and not UIManager:isWidgetShown(previous))
                end
                regenerate(not was_sent, was_sent)
                regenerate(was_sent, not was_sent)
            end
            closeResult("ai-" .. action[2], function() UIManager:close(result) end)

            pressAI(action[1])
            assert(complete, "Missing request from " .. action[1])(false, nil, "Fixture provider error")
            complete = nil
            closeResult("ai-" .. action[2] .. "-failed", function() closeMessage("Fixture provider error") end)
            gesture("tap", point)
            assertCleared("Tap after failed " .. action[1])
        end

        local original_context = rawget(highlight, "getSelectedWordContext")
        local last_words = "and returns to the library."
        highlight.getSelectedWordContext = function()
            return "A ", (" walks through the city and along the river"):rep(10) .. " " .. last_words
        end
        local launched, problem = pcall(pressAI, "Explain")
        highlight.getSelectedWordContext = original_context
        assert(launched, problem)
        assert(complete, "Missing Explain request with a long excerpt")(true, "AI fixture response.")
        complete = nil
        result = top()
        local function openExplainAction(id, title)
            UIManager:forceRePaint()
            tap(assert(result.button_table:getButtonById("chat_actions")))
            UIManager:forceRePaint()
            local button = assert(top():getButtonById(id))
            local target = require("koassistant_ui.action_grid").target()
            assert(button.dimen.w >= target and button.dimen.h >= target)
            tap(button)
            local view = top()
            assert(view.title == title)
            return view
        end
        local long_source = openExplainAction("regenerate", "Regenerate")
        assert(long_source.text:find(last_words, 1, true), "The nearby text should include its ending")
        long_source:onClose()
        assert(top() == result, "Closing a long excerpt left Explain")
        closeResult("ai-explain-overflow", function() result:onClose() end)

        local Dialogs = require("koassistant_dialogs")
        local selected = "Beginning of selection. " .. ("Selected sentences fill the page. "):rep(28)
            .. "End of selection."
        local nearby = "Beginning of context. " .. ("Words before the selection. "):rep(14)
            .. " >>>" .. selected .. "<<< " .. ("Words after the selection. "):rep(35) .. "End of context."
        expected_selection = selected
        Dialogs.executeDirectAction(reader, assert(result.configuration._rerun_action), selected, { features = {
            selection_data = { text = selected }, _original_context = nearby,
            dictionary_context = "", dictionary_context_mode = "none", auto_save_all_chats = false,
        } }, assistant)
        assert(complete)(true, "Explain with long excerpts.")
        complete = nil
        expected_selection = "Reader"
        result = top()
        UIManager:forceRePaint()
        assert(result._titlebar.title_widget:isTruncated(), "Long selection expanded the heading")
        Device.screen:shot(output .. "/explain-selection-long-answer.png")
        local long_selection = openBookText(result, false)
        assert(long_selection.text == "Selected text\n" .. selected)
        Device.screen:shot(output .. "/explain-selection-long-start.png")
        long_selection.scroll_text_w:scrollToRatio(1)
        assert(long_selection.scroll_text_w.v_scroll_bar.high == 1)
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/explain-selection-long-end.png")
        long_selection:onClose()
        local long_request = openExplainAction("regenerate", "Regenerate")
        local scroll = long_request.scroll_text_w
        local html = scroll.htmlbox_widget
        assert(html.page_count > 1 and long_request.text:find("Beginning of context.", 1, true))
        assert(not long_request.text:find(">>>", 1, true) and long_request.text:find("[…]", 1, true)
            and not long_request.text:find("End of selection.", 1, true)
            and long_request.text:find("End of context.", 1, true))
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/explain-request-long-start.png")
        local regenerate = assert(long_request.button_table:getButtonById("with_nearby"))
        local footer_y = regenerate.dimen.y
        scroll:scrollToRatio(1)
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/explain-request-long-end.png")
        assert(scroll.v_scroll_bar.high == 1 and regenerate.dimen.y == footer_y
            and not regenerate.label_widget:isTruncated())
        long_request:onClose()
        closeResult("ai-explain-long-request", function() result:onClose() end)

        if os.getenv("KINDLE_DESIGN_BASELINE") ~= "1" then
            highlight.getSelectedWordContext = function() return "", "" end
            local started, err = pcall(pressAI, "Explain")
            highlight.getSelectedWordContext = original_context
            assert(started, err)
            assert(complete)(true, "Explain without nearby text.")
            complete = nil
            result = top()
            UIManager:forceRePaint()
            tap(assert(result.button_table:getButtonById("chat_actions")))
            UIManager:forceRePaint()
            local regenerate = assert(top():getButtonById("regenerate"))
            assert(regenerate.text == "Regenerate")
            tap(regenerate)
            assert(request_prompt:find("Reader", 1, true)
                and not request_prompt:find("Surrounding text:", 1, true)
                and UIManager:isWidgetShown(result))
            assert(complete)(true, "Explain regenerated without nearby text.")
            complete = nil
            local refreshed = top()
            closeResult("ai-explain-no-nearby", function() refreshed:onClose() end)

            local Viewer = require("koassistant_chatgptviewer")
            local selection_only = Viewer.showRequestOptions("Reader", ">>>Reader<<<", false, { compact = true })
            assert(selection_only.title == "Selected passage" and selection_only.text == "Reader"
                and not selection_only.button_table:getButtonById("nearby_text"),
                "A stored context containing only the selection should still display the passage")
            selection_only:onClose()

            local request = Viewer.showRequestOptions("Reader",
                ("A reader followed the coast and returned to the library.\n"):rep(110), true, {})
            assert(top() == request)
            local checkQuote = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
            checkQuote.check(request, request.scroll_text_w)
            checkQuote.checkHtmlSelection(request)
            local html = request.scroll_text_w.htmlbox_widget
            request:onClose()
            assert(not html.document, "Closing Request options left its HTML document open")
        end

        local bypass_features = {}
        for key, value in pairs(original_features or {}) do bypass_features[key] = value end
        bypass_features.highlight_bypass_enabled = true
        bypass_features.highlight_bypass_action = "explain"
        assistant.settings:saveSetting("features", bypass_features)
        assistant:syncHighlightBypass()
        local dispatch_error = "Fixture AI dispatch error"
        assistant.executeHighlightBypassAction = function(_, action, text, selection)
            assert(action.id == "explain" and text == "Reader" and selection.pos0 and selection.pos1
                and not highlight.selected_text, "Bypass did not preserve the source after closing the selection")
            error(dispatch_error, 0)
        end
        local dispatched, failure = pcall(selectWord)
        assert(not dispatched and failure == dispatch_error, "Missing AI dispatch failure")
        closeResult("ai-bypass-failed", function() end)
        gesture("tap", point)
        assertCleared("Tap after failed AI bypass")
        assistant.settings:saveSetting("features", original_features)
        assistant:syncHighlightBypass()

        pressAI("Ask AI… →")
        composer_for_failure = assert(assistant.current_input_dialog, "Missing Ask AI composer")
        composer_for_failure:setInputText("What does this mean?", true)
        composer_for_failure.button_table:getButtonById("send").callback()
    end, debug.traceback)

    local function done(passed, failure)
        G_reader_settings:saveSetting("default_highlight_action", default_action)
        dictionary.startSdcv, dictionary.stardictLookup = original_lookup, original_stardict
        Trapper.dismissableRunInSubprocess = original_translate
        NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline = original_defer, original_online
        if restore_query then restore_query() end
        assistant.settings:saveSetting("dictionary_popup_actions", original_dictionary_actions)
        assistant.executeHighlightBypassAction = original_bypass
        assistant.settings:saveSetting("features", original_features)
        assistant:syncHighlightBypass()
        finish(passed, failure)
    end
    if not ok then
        done(ok, err)
        return
    end
    -- The composer dispatches Send on the UI loop.
    UIManager:scheduleIn(0.2, function()
        done(xpcall(function()
            assert(complete, "Ask AI did not send the request")(false, nil, "Fixture chat provider error")
            closeResult("ai-ask-failed", function()
                closeMessage("Fixture chat provider error")
                composer_for_failure:onCloseDialog()
            end)
            gesture("tap", point)
            assertCleared("Tap after failed Ask AI")

            if os.getenv("KINDLE_DESIGN_BASELINE") == "1" then return end
            restore_query()
            local answer_callback
            restore_query = replaceQuery(function(_, config, callback)
                assert(config.features.selection_data.text == "Reader")
                answer_callback = callback
            end)
            assistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
            pressIcon("hl.dict")
            local popup = assert(dictionary.dict_window)
            tap(assert(popup.button_table:getButtonById("koa_dictionary_dictionary")))
            local response = "**One who reads.**\n\nExample: The reader turned a page."
            assert(answer_callback, "Dict AI did not send the dictionary request")(true, response)
            UIManager:forceRePaint()
            local answer = top()
            assert(answer:isDefinitionView() and answer.configuration._rerun_action.id == "dictionary")
            local notes = assert(package.loaded.vocab_notes)
            local button = assert(answer.button_table:getButtonById("vocab_add"))
            assert(button.text == "Add to Vocabulary" and not notes.hasWord("Reader"))
            tap(button)
            local saved = assert(notes.getCard("Reader"))
            assert(saved.note == response and notes.resolveSource(saved, reader) == highlight.selected_text.pos0,
                "Dict AI did not keep the complete displayed answer and its book selection")
            if top() ~= answer then UIManager:close(top()) end
            assert(button.text == "Add to Vocabulary" and saved.definition_kind == "ai"
                and saved.definition_word == "Reader")
            assert(button.hold_callback, "Dict AI lost access to the saved card")()
            UIManager:forceRePaint()
            local card = top()
            assert(card.title == "Reader" and card.text:find("The reader turned a page.", 1, true))
            UIManager:forceRePaint()
            screen:shot(output .. "/dict-ai-saved-card.png")
            card:onShowMenu()
            local card_menu = top()
            for _, row in ipairs(card_menu.buttons_table or card_menu.buttons) do
                for _, command in ipairs(row) do
                    if command.text == "Delete" then command.callback() end
                end
            end
            local confirm = top()
            assert(confirm.text == "Delete this Vocabulary card?")
            confirm.ok_callback()
            assert(not notes.hasWord("Reader") and top() == answer)
            UIManager:close(answer)
            if UIManager:isWidgetShown(popup) then popup:onClose() end
            assertCleared("Closing the saved Dict AI answer")
        end, debug.traceback))
    end)
end
