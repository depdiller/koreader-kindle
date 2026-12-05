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
        restore_query = replaceQuery(function(messages, config, callback)
            local source = config.features.selection_data
            assert(source and source.text == "Reader" and not highlight.selected_text,
                "The AI request did not take ownership of the selection")
            assert(not complete, "Concurrent AI fixture requests")
            request_prompt = messages[#messages].content
            request_mode = config.features.dictionary_context_mode
            complete = callback
            return { _streaming = true }
        end)
        for _, action in ipairs({ { "AI Definition", "quick_define" }, { "Explain", "explain" } }) do
            pressAI(action[1])
            assert(complete, "Missing request from " .. action[1])(true, "AI fixture response.")
            complete = nil
            result = top()
            assert(result.text and result.text:find("AI fixture response.", 1, true), "Missing AI action result")
            if action[2] == "explain" then
                local context = assert(result._passage_button)
                assert(context.text == "Nearby text…" and not context.label_widget:isTruncated())
                UIManager:forceRePaint()
                Device.screen:shot(output .. "/explain-quote.png")
                tap(assert(result.button_table:getButtonById("chat_actions")))
                UIManager:forceRePaint()
                local menu = top()
                assert(not menu:getButtonById("request_options") and not menu:getButtonById("regenerate"),
                    "Explain offered a duplicate path to nearby text")
                menu:onClose()
                tap(context)
                local source = top()
                local stored = result.configuration.features._original_context
                assert(source.title == "Nearby text" and not source.text:find("Selected passage", 1, true)
                    and source.text:find("【Reader】", 1, true)
                    and source.frame.dimen.h < Device.screen:getHeight() * 0.5
                    and source.scroll_text_w.htmlbox_widget.page_count == 1
                    and source.frame.background == Blitbuffer.COLOR_WHITE
                    and stored:find(">>>Reader<<<", 1, true),
                    "Explain should show a compact excerpt with the original selection once")
                local checked, unchecked = "☑  Include nearby text", "☐  Include nearby text"
                local function regenerate(with_context)
                    local checkbox = assert(source.button_table:getButtonById("nearby_text"))
                    assert(checkbox.text == (with_context and unchecked or checked))
                    tap(checkbox)
                    assert(not complete, "Toggling nearby text submitted an Explain request")
                    UIManager:forceRePaint()
                    Device.screen:shot(output .. "/explain-source" .. (with_context and "" or "-excluded") .. ".png")
                    tap(assert(source.button_table:getButtonById("regenerate")))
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
                local was_included = source.button_table:getButtonById("nearby_text").text == checked
                regenerate(not was_included)
                tap(assert(result._passage_button))
                source = top()
                regenerate(was_included)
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
        local more = assert(result._passage_button, "A clipped excerpt needs an expander")
        UIManager:forceRePaint()
        local target = require("koassistant_ui.action_grid").target()
        assert(more.text == "Nearby text…" and more.dimen.w >= target and more.dimen.h >= target,
            "The excerpt control must keep a full-size tap target")
        Device.screen:shot(output .. "/explain-quote-overflow.png")
        tap(more)
        local long_source = top()
        assert(long_source.title == "Nearby text" and long_source.text:find(last_words, 1, true),
            "Expanding the excerpt must reveal its end")
        long_source:onClose()
        assert(top() == result, "Closing a long excerpt left Explain")
        closeResult("ai-explain-overflow", function() result:onClose() end)

        if os.getenv("KINDLE_DESIGN_BASELINE") ~= "1" then
            highlight.getSelectedWordContext = function() return "", "" end
            local started, err = pcall(pressAI, "Explain")
            highlight.getSelectedWordContext = original_context
            assert(started, err)
            assert(complete)(true, "Explain without nearby text.")
            complete = nil
            result = top()
            assert(not result._passage_button, "Explain offered a quote control without any nearby text")
            UIManager:forceRePaint()
            tap(assert(result.button_table:getButtonById("chat_actions")))
            UIManager:forceRePaint()
            tap(assert(top():getButtonById("regenerate")))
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
        end, debug.traceback))
    end)
end
