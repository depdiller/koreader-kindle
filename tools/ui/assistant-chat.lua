local Device = require("device")
local dbg = require("dbg")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

return function(reader, _, output, finish)
    local ok, err = xpcall(function()
        local Viewer = require("koassistant_chatgptviewer")
        local language = os.getenv("KINDLE_ASSISTANT_CHAT_LANGUAGE")
        local translate = require("koassistant_gettext")
        local screen = Device.screen
        local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
        local submitted, saved, pinned
        local viewer = Viewer:new{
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

        UIManager:show(viewer)
        UIManager:forceRePaint()
        screen:shot(output .. "/chat.png")
        local toolbar = viewer.button_table
        assert(#toolbar.buttons == 1 and #toolbar.buttons[1] == 5, "Full chat toolbar is not compact")
        for _, spec in ipairs(toolbar.buttons[1]) do
            check(spec.id, toolbar:getButtonById(spec.id))
        end
        assert(toolbar:getButtonById("copy_chat").icon == "hl.copy")
        local reply = toolbar:getButtonById("ask_another_question")
        assert(reply.text == "Reply" and reply.text_font_bold)
        tapButton(toolbar:getButtonById("save_chat"))
        assert(saved and toolbar:getButtonById("save_chat").text == "Save")
        assert(toolbar:getButtonById("chat_actions").text == "More" and toolbar:getButtonById("close").text == "Close")
        tapButton(toolbar:getButtonById("copy_chat"))
        assert(UIManager:getTopmostVisibleWidget().text == translate("No chat to copy"))
        UIManager:close(UIManager:getTopmostVisibleWidget())
        UIManager:forceRePaint()

        local history = require("koassistant_message_history"):new()
        history:addUserMessage("Question for the clipboard fixture.")
        history:addAssistantMessage("Reply for the clipboard fixture.")
        viewer.original_history = history
        viewer.configuration.features.copy_content = "ask"
        tapButton(toolbar:getButtonById("copy_chat"))
        local picker = UIManager:getTopmostVisibleWidget()
        assert(picker.title == "Copy Content")
        screen:shot(output .. "/content-picker.png")
        local picker_rows = picker.buttontable.buttons_layout
        assert(#picker_rows == 3 and #picker_rows[1] == 2 and #picker_rows[2] == 2 and #picker_rows[3] == 1)
        for _, row in ipairs(picker_rows) do
            for _, button in ipairs(row) do
                assert(button.align == "center")
                check("picker-" .. button.text, button)
            end
        end
        tapButton(picker_rows[3][1])
        assert(UIManager:getTopmostVisibleWidget() == viewer)
        tapButton(toolbar:getButtonById("copy_chat"))
        tapButton(UIManager:getTopmostVisibleWidget().buttontable.buttons_layout[2][1])
        assert(UIManager:getTopmostVisibleWidget().text == "Copied")
        assert(Device.input.getClipboardText() == "Reply for the clipboard fixture.")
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
            { { "save_to_note", "Save to Note" }, { "save_to_notebook", "Notebook" } },
            { { "tag_chat", "Tags" }, { "pin_star", "Pin / Star" } },
            { { "export_chat", "Export" }, { "toggle_markdown", "Plain Text" } },
            { { "toggle_web_search", "Web Search · ON" }, { "toggle_highlight", "Hide Quote" } },
            { { "top", "Top" }, { "bottom", "Bottom" } },
        }
        local rows = more.buttontable.buttons_layout
        assert(#rows == #labels)
        for ri, row in ipairs(labels) do
            assert(#rows[ri] == 2 and rows[ri][1].dimen.w == rows[ri][2].dimen.w)
            for ci, spec in ipairs(row) do
                local button = more:getButtonById(spec[1])
                assert(button == rows[ri][ci] and button.text == spec[2] and button.align == "center")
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
        tapButton(more:getButtonById("pin_star"))
        local pin_menu = assert(viewer._actions_menu)
        assert(pin_menu ~= more and not UIManager:isWidgetShown(more))
        assert(pin_menu:getButtonById("pin").text == "Pin as Artifact")
        check("pin", pin_menu:getButtonById("pin"))
        check("star", pin_menu:getButtonById("star"))
        tapButton(pin_menu:getButtonById("pin"))
        assert(pinned and not viewer._actions_menu)

        more = showMore()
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
        assert(dialog.title == "Reply" and close.text == "Close" and send.text == "Send")
        check("reply-close", close)
        check("reply-send", send)
        assert(dialog.dialog_frame.dimen.y + dialog.dialog_frame.dimen.h <= keyboard.dimen.y,
            "Reply overlaps its keyboard")
        assert(close.dimen.y + close.dimen.h <= keyboard.dimen.y and send.dimen.y + send.dimen.h <= keyboard.dimen.y,
            "Reply commands overlap the keyboard")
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
        assert(submitted == draft and not viewer.reply_draft and not viewer._reply_dialog)

        viewer:markChatSaved(false)
        assert(toolbar:getButtonById("save_chat").text == "Saved")
        UIManager:forceRePaint()
        check("saved", toolbar:getButtonById("save_chat"))
        viewer:markChatSaved(true)
        assert(toolbar:getButtonById("save_chat").text == "Autosaved")
        UIManager:forceRePaint()
        check("saved-auto", toolbar:getButtonById("save_chat"))

        more = showMore()
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(more))

        local autosaved = Viewer:new{
            title = "Chat", text = "Saved reply.",
            configuration = { features = { auto_save_all_chats = true } },
        }
        UIManager:show(autosaved)
        UIManager:forceRePaint()
        local save_button = autosaved.button_table:getButtonById("save_chat")
        assert(save_button.text == "Autosaved")
        check("autosaved", save_button)
        UIManager:close(autosaved)
        local assistant = reader.koassistant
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
            local viewport = dialog.cropping_widget and dialog.cropping_widget.dimen or box
            for _, row in ipairs(dialog.buttontable.buttons_layout) do
                local first = row[1].dimen
                found_pair = found_pair or #row == 2
                for _, button in ipairs(row) do
                    assert(button.align == "center" and not button.did_truncation_tweaks,
                        "Unexpected button style: " .. button.text)
                    if first.y >= viewport.y and first.y + first.h <= viewport.y + viewport.h then
                        check(spec[2] .. "-" .. button.text, button, panel_height)
                    end
                end
            end
            assert(found_pair, "No two-column rows in " .. spec[1])
            geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", spec[2], box.x, box.y, box.w, box.h))
            screen:shot(output .. "/" .. spec[2] .. ".png")
            if dialog.cropping_widget then
                local crop = dialog.cropping_widget
                local original_y = crop:getScrolledOffset().y
                crop:_scrollBy(0, viewport.h, true)
                UIManager:forceRePaint()
                assert(crop:getScrolledOffset().y > original_y, "Cannot reach the bottom of " .. spec[1])
            end
            tap(0, 0)
            assert(not UIManager:isWidgetShown(dialog))
        end
        geometry:close()
    end, debug.traceback)
    finish(ok, err)
end
