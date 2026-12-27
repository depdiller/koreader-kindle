local controls = ...
local Device = controls.Device
local UIManager = controls.UIManager
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery
local top = controls.top
local layout = controls.layout
local named = controls.named
local editorWidget = controls.editorWidget
local closeTo = controls.closeTo

return function(reader, point, probe, repair)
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
