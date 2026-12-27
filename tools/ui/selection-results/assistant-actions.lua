local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

return function(session)
    local reader, point, output, highlight = session.reader, session.point, session.output, session.highlight
    local assistant, top, tap, pressAI = session.assistant, session.top, session.tap, session.pressAI
    local gesture, assertCleared, closeResult = session.gesture, session.assertCleared, session.closeResult
    local closeMessage, replaceQuery = session.closeMessage, session.replaceQuery

    local complete, result
    local request_prompt, request_mode
    local expected_selection = "Reader"
    session.restore_query = replaceQuery(function(messages, config, callback)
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

    -- Ask AI dispatches through the same provider on a later UI tick.
    return function() return complete end
end
