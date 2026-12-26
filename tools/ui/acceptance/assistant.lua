local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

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

local screen = Device.screen
local function top()
    UIManager:forceRePaint()
    return assert(UIManager:getTopmostVisibleWidget())
end

local function bounds(box)
    assert(box.w > 0 and box.h > 0 and box.x >= 0 and box.y >= 0
        and box.x + box.w <= screen:getWidth() and box.y + box.h <= screen:getHeight(),
        "Offscreen control " .. tostring(box))
    return table.concat({box.x, box.y, box.w, box.h}, ",")
end

local function layout(dialog)
    assert(top() == dialog)
    local result = {}
    if dialog.movable then result[1] = bounds(dialog.movable.dimen) end
    for _, row in ipairs((dialog.buttontable or dialog.button_table).buttons_layout) do
        for _, b in ipairs(row) do
            local box = b.dimen
            local pos = dialog.cropping_widget and table.concat({box.w, box.h}, ",") or bounds(box)
            result[#result + 1] = (b.text or b.icon or "?") .. "=" .. pos
        end
    end
    assert(#result > 0)
    return (table.concat(result, "|"):gsub("%c", " "))
end

local function named(dialog, label)
    for _, row in ipairs((dialog.buttontable or dialog.button_table).buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing " .. label .. " in " .. layout(dialog))
end

local function editorWidget()
    for widget in UIManager:topdown_widgets_iter() do
        if widget._input_widget then return widget end
    end
    error("No editor")
end

local function closeTo(owner)
    for _ = 1, 8 do
        local widget = top()
        if widget == owner then return end
        assert(UIManager:isWidgetShown(owner) and widget ~= require("apps/reader/readerui").instance)
        UIManager:close(widget)
    end
    error("Did not return to owner")
end

local function popupCases(reader, point, probe, repair)
    local Dialogs = require("koassistant_dialogs")
    local actions = require("prompts.actions")
    local plugin = reader.koassistant
    reader.highlight:onHold(nil, {pos = point})
    local selection = assert(reader.highlight.selected_text)
    reader.highlight:onClose()
    local pending
    local restore = replaceQuery(function(_, _, callback)
        assert(not pending)
        pending = callback
        return { _streaming = true }
    end)
    local function request(action)
        Dialogs.executeDirectAction(reader, action, selection.text, { features = {
            auto_save_all_chats = false, selection_data = selection,
            dictionary_text_mode = action == actions.special.dictionary,
            translation_language = "English", translation_use_primary = false,
            translate_hide_highlight_mode = "always_hide",
        } }, plugin)
        assert(pending, "No request")
    end
    local function answer(response)
        local callback = assert(pending)
        pending = nil
        callback(true, response)
        local viewer = assert(_G.ActiveChatViewer)
        assert(viewer == top() and viewer.text:find(response, 1, true))
        return viewer
    end
    local function nested(viewer, capture)
        local fragment = "ocean currents"
        local function menu()
            viewer:showTextSelectionPopup(fragment)
            local popup = assert(viewer._text_selection_popup)
            assert(popup == top() and popup:getButtonById("lookup_selection"))
            return popup
        end
        local popup = menu()
        capture("menu", layout(popup))
        tapButton(assert(popup:getButtonById("copy_selection")))
        assert(Device.input.getClipboardText() == fragment and not UIManager:isWidgetShown(popup))
        closeTo(viewer)
        tapButton(assert(menu():getButtonById("translate_selection")))
        local child = answer("Courants marins")
        assert(child.translate_view and child ~= viewer)
        capture("translation", layout(child))
        closeTo(viewer)
        local button = assert(menu():getButtonById("book_note"))
        -- The editor displays the date of the newly created annotation.
        local annotations = reader.annotation
        local previous, add = rawget(annotations, "addItem"), annotations.addItem
        local count = #annotations.annotations
        annotations.addItem = function(self, item)
            item.datetime = "2024-01-01 10:00:00"
            return add(self, item)
        end
        local opened, problem = pcall(tapButton, button)
        annotations.addItem = previous
        assert(opened, problem)
        assert(#annotations.annotations == count + 1)
        local editor = editorWidget()
        assert(editor ~= viewer and editor:getInputText():find(fragment, 1, true))
        capture("note", editor:getInputText())
        tapButton(editor.button_table:getButtonById("close"))
        assert(#annotations.annotations == count)
        closeTo(viewer)
    end
    local document = reader.document
    local languages = rawget(plugin, "getCombinedLanguages")
    plugin.getCombinedLanguages = function() return {"English", "Russian"} end
    local ok, err = xpcall(function()

        local function check(action, label, capture)
            request(action)
            local viewer = answer("The ocean currents carry warm water.")
            capture(layout(viewer))
            if viewer.translate_view then
                tapButton(viewer._titlebar.left_button)
                local menu = assert(viewer._actions_menu)
                assert(menu:getButtonById("toggle_quote").text == "Show Original")
                probe("assistant.popup/ai-translate-popup-and-settings", "translate-settings", layout(menu))
                tapButton(menu:getButtonById("more_settings"))
                local more = assert(viewer._actions_menu)
                assert(more:getButtonById("font_size") and more:getButtonById("alignment"))
                local reasoning = named(more, "Show Reasoning")
                assert(not reasoning.enabled and not viewer:hasReasoningContent())
                tapButton(reasoning)
                assert(top() == more)
                probe("assistant.popup/ai-translate-popup-and-settings", "translate-more", layout(more))
                UIManager:close(more)
                top()
                tapButton(menu:getButtonById("change_language"))
                local callback = assert(pending)
                pending = nil
                callback(false, nil, "Unavailable target")
                local failure = top()
                assert(failure.cancel_text == "Keep answer" and failure.text:find("Unavailable target", 1, true))
                probe("assistant.popup/ai-translate-popup-and-settings", "translate-error", failure.cancel_text)
                closeTo(viewer)
            end
            nested(viewer, function(kind, value)
                probe("assistant.popup/answer-selection-and-note-handoff", label .. "-" .. kind, value)
            end)
            closeTo(reader)
        end
        check(actions.special.quick_define, "define", function(value)
            probe("assistant.popup/quick-define-explain-and-ai-dictionary", "quick-define", value)
        end)
        check(actions.highlight.explain, "explain", function(value)
            probe("assistant.popup/quick-define-explain-and-ai-dictionary", "explain", value)
        end)
        check(actions.special.dictionary, "dictionary", function(value)
            probe("assistant.popup/quick-define-explain-and-ai-dictionary", "dictionary", value)
        end)
        check(actions.special.translate, "translate", function(value)
            probe("assistant.popup/ai-translate-popup-and-settings", "translate", value)
        end)

        -- The pinned release allowed an unowned late first answer. Test this
        -- separately from the identical closed-source behaviour on both ZIPs.
        request(actions.special.quick_define)
        local late = assert(pending)
        pending = nil
        local active = require("koassistant_chatgptviewer"):new{
            title = "Chat", text = "Current document", configuration = { features = {} },
        }
        UIManager:show(active)
        assert(top() == active)
        reader.document = setmetatable({}, { __index = document })
        late(true, "Old document")
        reader.document = document
        if os.getenv("KINDLE_ACCEPT_SIDE") == "base" then
            local stale = top()
            assert(stale ~= active and stale.text:find("Old document", 1, true))
            repair("late-first-reply", stale.text:match("Old document"))
            UIManager:close(stale)
        else
            repair("late-first-reply", top().text)
        end
        assert(top() == active and active.text == "Current document")
        probe("assistant.popup/quick-define-explain-and-ai-dictionary", "current-viewer", layout(active))
        UIManager:close(active)

        -- Complete a real request after its source viewer has gone away.
        request(actions.special.quick_define)
        local source = answer("The ocean currents carry warm water.")
        source:showTextSelectionPopup("currents")
        top()
        tapButton(source._text_selection_popup:getButtonById("translate_selection"))
        closeTo(reader)
        reader.document = setmetatable({}, { __index = document })
        assert(pending)(true, "Late translation")
        reader.document = document
        assert(top() == reader and not UIManager:isWidgetShown(source))
        probe("assistant.popup/answer-selection-and-note-handoff", "late-translation", tostring(top() == reader))
    end, debug.traceback)
    reader.document = document
    plugin.getCombinedLanguages = languages
    restore()
    assert(ok, err)
end

local function checkScroll(viewer, markdown, repair)
    local schedule, task = UIManager.scheduleIn
    function UIManager:scheduleIn(delay, callback, ...)
        if delay == 0.1 then
            assert(not task, "Duplicate delayed scroll")
            task = callback
        end
        return schedule(self, delay, callback, ...)
    end
    local ok, err = pcall(viewer.update, viewer, viewer.text, true)
    UIManager.scheduleIn = schedule
    if not ok then error(err, 0) end
    assert(task, "No delayed scroll")
    top()
    UIManager:close(viewer)
    local queued = UIManager:unschedule(task)
    -- Simulate a callback already dequeued at close and a replacement scroll widget.
    local calls = 0
    local function called() calls = calls + 1 end
    viewer.scroll_text_w = { scrollToRatio = called, scrollToBottom = called }
    task()
    repair("closed-scroll-" .. (markdown and "markdown" or "plain"),
        "queued=" .. tostring(queued) .. " calls=" .. calls)
end

local function viewerCases(reader, probe, repair)
    local Viewer = require("koassistant_chatgptviewer")
    local url = "https://example.org/ocean"
    local text = "A **current** and a [source](" .. url .. ")."
    local languages = require("koassistant_languages").getAllIds()
    local function show(body, markdown)
        local history = require("koassistant_message_history"):new()
        history:addUserMessage("What is a current?")
        history:addAssistantMessage(body)
        local viewer = Viewer:new{
            title = "Chat", text = body, original_history = history,
            original_highlighted_text = ("Currents carry heat across the ocean. "):rep(80),
            configuration = { features = { render_markdown = markdown,
                response_language = languages[#languages], enable_web_search = true,
                _compose_nearby_text = "Nearby water and wind." } },
            _plugin = { getCombinedLanguages = function() return languages end },
            onAskQuestion = function() end,
        }
        UIManager:show(viewer)
        assert(top() == viewer and viewer.text:find(body, 1, true))
        return viewer
    end
    local v = show("Short answer.", false)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "plain-short", layout(v))
    UIManager:close(v)
    v = show("مختصر مفيد — Mixed English, русский и مصدر 20٪.", true)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "mixed-rtl", layout(v))
    UIManager:close(v)
    v = show(text, true)
    local scroll = v.scroll_text_w
    assert(scroll.htmlbox_widget)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "markdown-link", layout(v))
    local link = assert(scroll.html_link_tapped_callback or scroll.htmlbox_widget.html_link_tapped_callback)
    link({uri = url})
    local dialog = top()
    assert(dialog.title:find(require("ui/bidi").url(url), 1, true), dialog.title .. " " .. layout(dialog))
    probe("assistant.viewer/links-and-choice-dialogs", "reader-link", layout(dialog))
    tapButton(named(dialog, "Copy"))
    assert(Device.input.getClipboardText() == url)
    closeTo(v)
    link({uri = url})
    tapButton(named(top(), "Cancel"))
    assert(top() == v)
    probe("assistant.viewer/links-and-choice-dialogs", "link-cancel", layout(v))
    UIManager:close(v)

    local body = (text .. "\n\n"):rep(60)
    for _, markdown in ipairs({false, true}) do
        checkScroll(show(body, markdown), markdown, repair)
    end
    v = show(body, false)
    assert(v.scroll_text_w.text_widget and v.scroll_text_w.v_scroll_bar.high < 1)
    v.scroll_text_w:scrollToBottom()
    top()
    assert(v.scroll_text_w.v_scroll_bar.high == 1)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "plain-long", layout(v))
    UIManager:close(v)
    v = show(body, true)
    assert(v.scroll_text_w.v_scroll_bar.high < 1)
    probe("assistant.viewer/full-chat-long-short-markdown-and-rtl", "markdown-long", layout(v))
    tapButton(v.button_table:getButtonById("chat_actions"))
    local menu = assert(v._actions_menu)
    probe("assistant.viewer/more-copy-view-settings-and-language", "more", layout(menu))
    tapButton(menu:getButtonById("view_settings"))
    local settings = assert(v._actions_menu)
    assert(settings.title == "View settings")
    probe("assistant.viewer/more-copy-view-settings-and-language", "view-settings", layout(settings))
    closeTo(v)
    tapButton(v.button_table:getButtonById("copy_chat"))
    assert(Device.input.getClipboardText() == body and top().text == "Copied")
    probe("assistant.viewer/more-copy-view-settings-and-language", "copy", top().text)
    closeTo(v)
    tapButton(v._titlebar.left_button)
    local picker = assert(v._actions_menu)
    probe("assistant.viewer/more-copy-view-settings-and-language", "languages", layout(picker))
    tapButton(picker:getButtonById("more_languages"))
    local all = assert(v._actions_menu)
    assert(all.cropping_widget and UIManager:isWidgetShown(picker))
    probe("assistant.viewer/more-copy-view-settings-and-language", "languages-all", layout(all))
    closeTo(v)
    v:showAttachedPassage()
    local quote = top()
    assert(quote.text:find("Currents carry heat", 1, true))
    probe("assistant.viewer/request-options-quote-and-source", "source", layout(quote))
    local bar = assert(quote.scroll_text_w.v_scroll_bar)
    assert(bar.high < 1)
    quote.scroll_text_w:scrollToRatio(1)
    top()
    assert(bar.high == 1)
    probe("assistant.viewer/request-options-quote-and-source", "source-bottom", layout(quote))
    closeTo(v)
    v:askAnotherQuestion()
    local reply = editorWidget()
    assert(reply._input_widget)
    reply:setInputText("Follow up", true)
    probe("assistant.composer/ask-reply-compose-rotate-and-restore", "reply", reply:getInputText())
    closeTo(reader)
end

local function reveal(dialog, button)
    local crop = dialog.cropping_widget
    local viewport = crop and crop.dimen or dialog.movable.dimen
    for _ = 1, #dialog.buttontable.buttons_layout do
        local box = button.dimen
        if box.y >= viewport.y and box.y + box.h <= viewport.y + viewport.h then
            return crop and crop:getScrolledOffset().y or 0
        end
        assert(crop, "Offscreen action without a scrolling viewport")
        local previous = crop:getScrolledOffset().y
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = "north", distance = math.floor(viewport.h * 0.8), time = time.now(),
            pos = Geom:new{ x = viewport.x + math.floor(viewport.w / 2), y = viewport.y + math.floor(viewport.h * 0.9) },
        }))
        UIManager:forceRePaint()
        assert(crop:getScrolledOffset().y > previous, "Cannot reach " .. button.text)
    end
    error("Action did not scroll into view: " .. button.text)
end

local function panels(reader, probe)
    local plugin = reader.koassistant
    plugin:onKOAssistantAISettings()
    local settings = top()
    assert(settings.title == "Quick Settings")
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-settings", layout(settings))
    tapButton(settings.buttontable:getButtonById("provider"))
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-provider", layout(settings._assistant_submenu))
    closeTo(reader)
    plugin:onKOAssistantQuickActions()
    local actions = top()
    assert(actions.title == "Quick Actions")
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-actions", layout(actions))
    local rows = actions.buttontable.buttons_layout
    local offset = reveal(actions, rows[#rows][1])
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-actions-last", tostring(offset))
    closeTo(reader)

    local grid = require("koassistant_ui.action_grid")
    local menu = require("koassistant_ui.action_menu")
    local ButtonDialog = require("ui/widget/buttondialog")
    local layoutModule, ownership = package.loaded.kindle_action_layout, package.loaded.kindle_dialog_ownership
    local ok, err = xpcall(function()
        package.loaded.kindle_action_layout, package.loaded.kindle_dialog_ownership = nil, nil
        local function minimum(text)
            return math.max(screen:scaleBySize(112), grid.labelWidth(text, false) + 2 * Size.margin.default)
        end
        local threshold = minimum("Short") + minimum("Detailed model name")
            + Size.line.medium + 2 * (Size.border.window + Size.padding.button)
        local owner = {}
        local function panel(width, columns, label)
            local specs, selected = {}, 0
            for i = 1, 32 do
                specs[i] = { text = i % 2 == 1 and "Short" or "Detailed model name",
                    id = tostring(i), callback = function() selected = i end }
            end
            local buttons, actual = grid.layout(specs, width, 8.5)
            assert(#buttons[1] == columns and #buttons == 32 / columns)
            local dialog = ButtonDialog:new{ buttons = buttons, width = actual }
            menu.show(owner, dialog)
            assert(top() == dialog and owner._assistant_submenu == dialog)
            local first = dialog.buttontable:getButtonById("1")
            tapButton(first)
            assert(selected == 1)
            probe("assistant.quick-panels/standalone-grid-and-menu-stub", label .. "-first", layout(dialog))
            local last = dialog.buttontable:getButtonById("32")
            reveal(dialog, last)
            tapButton(last)
            assert(selected == 32)
            probe("assistant.quick-panels/standalone-grid-and-menu-stub", label .. "-last", bounds(last.dimen))
            menu.close(owner)
            assert(not owner._assistant_submenu)
        end
        panel(threshold, 2, "paired")
        panel(threshold - 1, 1, "wrapped")
    end, debug.traceback)
    package.loaded.kindle_action_layout, package.loaded.kindle_dialog_ownership = layoutModule, ownership
    assert(ok, err)
end

local function streams(reader, probe, finish)
    -- The repaired stale viewer emits fewer partials. Start this independent
    -- stream sequence at the same point of the periodic reader refresh cycle.
    UIManager.refresh_count = 0
    local ffiutil = require("ffi/util")
    local body = ("A streamed line of the fixture.\n"):rep(140) .. "Last streamed line."
    local response = "data: " .. require("json").encode({
        choices = { { delta = { content = body } } },
    }) .. "\n\n"
    local function guarded(action)
        return function(...)
            local ok, err = xpcall(action, debug.traceback, ...)
            if not ok then finish(false, err) end
        end
    end
    local function step(index)
        local cases = {
            { "OpenAI", response, "Request cancelled by user.", body, "stopped" },
            { "OpenAI", 'data: {"error":{"message":"Rate limited"}}\n\n', "Rate limited", nil, "sse-error" },
            { "Ollama", '{"error":"Model unavailable"}', "Model unavailable", nil, "ndjson-error" },
            { "OpenAI", 'X-NON-200-STATUS:Connection error: disconnected', "Connection error: disconnected", nil, "transport-error" },
            { "OpenAI", 'data: {"choices":[{"delta":{"content":"Partial"}}]}\n\ndata: {"choices":1}\n\n',
                "Failed to parse the AI response", "Partial", "parse-error" },
        }
        local case = cases[index]
        if not case then finish(true) return end
        local manual = index == 1
        require("stream_handler"):new():showStreamDialog(function(_, fd)
            ffiutil.writeToFD(fd, case[2], true)
            if manual then ffiutil.usleep(8000000) end
        end, case[1], "Fixture", {
            poll_interval_ms = 25, display_interval_ms = 500, stream_auto_scroll = false,
            large_stream_dialog = false,
        }, guarded(function(ok, _, err, _, _, partial, stopped)
            assert(not ok and err == case[3] and partial == case[4] and (stopped == true) == manual, tostring(err))
            assert(not _G.KOAssistantStreaming and top() == reader)
            local viewer = require("koassistant_chatgptviewer"):new{
                title = "Chat", text = "Previous response.", onAskQuestion = function() end,
            }
            UIManager:show(viewer)
            viewer:showReplyFailure(err, partial, stopped)
            local failure = top()
            assert(failure ~= viewer and (partial and failure.text or failure.title):find(partial or err, 1, true))
            probe("assistant.stream/waiting-streaming-stop-error", case[5], failure.title:gsub("%c", " ") .. "|" .. err)
            UIManager:close(viewer)
            assert(top() == reader)
            UIManager:nextTick(guarded(function() step(index + 1) end))
        end))
        if not manual then return end
        local dialog = top()
        local stop = dialog.button_table:getButtonById("close")
        assert(stop.text == "Stop" and _G.KOAssistantStreaming)
        probe("assistant.stream/waiting-streaming-stop-error", "waiting", layout(dialog))
        local poll, retries
        retries = 0
        poll = guarded(function()
            if not dialog:getInputText():find("Last streamed line.", 1, true) then
                retries = retries + 1
                assert(retries < 150, "Stream did not render")
                UIManager:scheduleIn(0.02, poll)
                return
            end
            local toggle = dialog.button_table:getButtonById("scroll_control")
            assert(toggle.text == "Jump to latest" and not toggle.did_truncation_tweaks)
            probe("assistant.stream/waiting-streaming-stop-error", "streaming", layout(dialog))
            tapButton(toggle)
            local widget = dialog._input_widget.text_widget
            local line = widget.text_widget.virtual_line_num
            assert(line > 1 and toggle.text == "Autoscroll ON")
            probe("assistant.stream/scroll-and-autoscroll", "latest", layout(dialog))
            local box = widget.dimen
            UIManager:sendEvent(Event:new("Gesture", {
                ges = "swipe", direction = "south", distance = math.floor(box.h / 2),
                pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 4) },
                time = time.now(),
            }))
            assert(widget.text_widget.virtual_line_num < line and toggle.text == "Jump to latest")
            probe("assistant.stream/scroll-and-autoscroll", "manual", layout(dialog))
            tapButton(stop)
        end)
        UIManager:scheduleIn(0.02, poll)
    end
    step(1)
end

local function composer(reader, probe, finish)
    local plugin = reader.koassistant
    local Dialogs = require("koassistant_dialogs")
    local draft = "Where does the water go?"
    local passage = "The current flows east."
    local config = {features = {
        _focused_composer = true, _compose_nearby_text = "A passage about water.",
        _compose_include_nearby = true,
    }}
    local input = Dialogs.showChatGPTDialog(reader, passage, { features = {} }, nil, plugin)
    input:setInputText(draft, true)
    input:onCloseKeyboard()
    top()
    tapButton(input.title_bar.left_button)
    local menu = assert(input._assistant_submenu)
    probe("assistant.composer/dialog-utilities-pickers-and-presets", "utilities", layout(menu))
    tapButton(named(menu, "Show More Actions…"))
    local expanded = assert(plugin.current_input_dialog)
    assert(expanded ~= input and expanded:getInputText() == draft)
    probe("assistant.composer/dialog-utilities-pickers-and-presets", "expanded", expanded:getInputText())
    UIManager:close(expanded)
    for i, port in ipairs{1234, 8080, 1337, 8000, 5001, 8080} do
        plugin:showLocalProviderPresets()
        local picker = top()
        if i == 1 then
            probe("assistant.composer/dialog-utilities-pickers-and-presets", "presets", layout(picker))
        end
        local button = picker.buttontable.buttons_layout[i][1]
        local name = button.text:match("^(.-)  %(")
        tapButton(button)
        local form
        for widget in UIManager:topdown_widgets_iter() do
            if widget.title == "Add: " .. name then form = widget break end
        end
        assert(form and form:getFields()[2] == "http://localhost:" .. port .. "/v1/chat/completions")
        probe("assistant.composer/dialog-utilities-pickers-and-presets", "provider-" .. i, form:getFields()[2])
        UIManager:close(form)
    end
    closeTo(reader)
    local rotation = screen:getRotationMode()
    local keyboard = G_reader_settings:readSetting("keyboard_layout")
    local dpad = Device.hasDPad
    local Button = require("ui/widget/button")
    local fontSize = Button.text_font_size
    local function run(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then
            Button.text_font_size = fontSize
            Device.hasDPad = dpad
            G_reader_settings:saveSetting("keyboard_layout", keyboard)
            finish(false, err)
        end
    end
    local function measure(dialog)
        top()
        assert(dialog:getInputText() == draft and dialog:isKeyboardVisible())
        return bounds(dialog.dialog_frame.dimen) .. "|" .. dialog._input_widget:getKeyboardDimen().h
    end
    run(function()
        local edit = Dialogs.showChatGPTDialog(reader, passage, config, nil, plugin)
        edit:setInputText(draft, true)
        local layouts = {}
        for lang in pairs(edit._input_widget.keyboard.lang_to_keyboard_layout) do
            layouts[#layouts + 1] = lang
        end
        table.sort(layouts)
        assert(#layouts > 3)
        for _, lang in ipairs(layouts) do
            edit._input_widget.keyboard:setKeyboardLayout(lang)
            local kb = edit._input_widget.keyboard
            assert(kb:getKeyboardLayout() == lang and #kb.layout > 0)
            probe("assistant.composer/ask-reply-compose-rotate-and-restore",
                "keyboard-" .. lang:lower():gsub("_", "-"), measure(edit))
        end
        edit._input_widget.keyboard:setKeyboardLayout("en")
        UIManager:close(edit)
        Device.hasDPad = function() return true end
        Button.text_font_size = fontSize + 2
        local pad = Dialogs.showChatGPTDialog(reader, passage, config, nil, plugin)
        pad:setInputText(draft, true)
        assert(Device:hasDPad() and pad._input_widget.key_events)
        probe("assistant.composer/ask-reply-compose-rotate-and-restore", "dpad-large-labels", measure(pad))
        UIManager:close(pad)
        Button.text_font_size = fontSize
        Device.hasDPad = dpad
        G_reader_settings:saveSetting("keyboard_layout", keyboard)
        local ask = Dialogs.showChatGPTDialog(reader, passage, config, nil, plugin)
        ask:setInputText(draft, true)
        ask._input_widget:moveCursorToCharPos(9)
        probe("assistant.composer/ask-reply-compose-rotate-and-restore", "ask", measure(ask))
        UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
        UIManager:scheduleIn(0.3, function()
            run(function()
                local rotated = assert(plugin.current_input_dialog)
                assert(rotated ~= ask and rotated._input_widget.charpos == 9)
                probe("assistant.composer/ask-reply-compose-rotate-and-restore", "rotated", measure(rotated))
                UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
                UIManager:scheduleIn(0.3, function()
                    run(function()
                        local restored = assert(plugin.current_input_dialog)
                        assert(restored ~= rotated and restored._input_widget.charpos == 9)
                        probe("assistant.composer/ask-reply-compose-rotate-and-restore", "restored", measure(restored))
                        UIManager:close(restored)
                        streams(reader, probe, finish)
                    end)
                end)
            end)
        end)
    end)
end
return function(reader, point, probe, finish, repair)
    panels(reader, probe)
    popupCases(reader, point, probe, repair)
    viewerCases(reader, probe, repair)
    composer(reader, probe, finish)
end
