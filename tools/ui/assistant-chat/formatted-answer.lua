return function(session, history, raw_answer, passage)
    local Device = session.Device
    local Event = session.Event
    local Geom = session.Geom
    local UIManager = session.UIManager
    local time = session.time
    local tapButton = session.tapButton
    local output = session.output
    local Viewer = session.Viewer
    local screen = session.screen
    local check = session.check
    local checkMenu = session.checkMenu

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
end
