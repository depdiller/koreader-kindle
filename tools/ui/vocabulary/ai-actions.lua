local dbg = require("dbg")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

local fixture = ...
local assertOnScreen = fixture.lookup.assertOnScreen
local tapBox = fixture.lookup.tapBox

return function(reader, output, Viewer, shot, screen, minimum, on_ready)
    local current_action = { id = "quick_define", text = "Quick Define" }
    local alternate_action = { id = "dictionary", text = "Dict AI" }
    local plugin = {
        getCombinedLanguages = function() return { "English", "Russian" } end,
        action_service = { getDictionaryPopupActionObjects = function()
            return { current_action, alternate_action, { id = "wiki", text = "AI Wiki" } }
        end },
    }
    local selected_viewer = Viewer:new{
        title = "Quick Define", text = "A second definition.", _ui = reader, _plugin = plugin,
        selection_data = {}, original_highlighted_text = "AI fixture",
        configuration = {
            features = { compact_view = true, minimal_buttons = true },
            _rerun_action = current_action, _rerun_ui = reader, _rerun_plugin = plugin,
        },
    }
    UIManager:show(selected_viewer)
    UIManager:forceRePaint()
    assert(selected_viewer.frame.dimen.h <= screen:getHeight() * 0.65,
        "AI dictionary lost compact height when opened from its configuration")
    local state = selected_viewer:captureState()
    assert(state.compact_view and state.original_highlighted_text == "AI fixture"
        and selected_viewer.button_table:getButtonById("vocab_add").text == "Add to Vocabulary",
        "AI dictionary did not retain the lookup or restore its saved state")

    tapBox(selected_viewer.button_table:getButtonById("dictionary_actions").dimen)
    shot("-compact-more")
    local all_actions = assert(selected_viewer._actions_menu)
    assertOnScreen(all_actions.movable.dimen)
    local rows = all_actions.buttontable.buttons_layout
    assert(#rows >= 2 and #rows[1] <= 2, "Quick Define actions did not fit into a multi-row menu")
    assert(not all_actions:getButtonById("change_language") and not all_actions:getButtonById("save_to_note"))
    assert(selected_viewer.button_table:getButtonById("open_in_chat"), "Quick Define cannot open Chat")
    for _, action in ipairs({ "toggle_markdown", "lookup_wikipedia", "regenerate", "switch_action", "expand_view" }) do
        local item = assert(all_actions:getButtonById(action))
        assertOnScreen(item.dimen)
        assert(item.align == "center" and not item.did_truncation_tweaks, "AI menu label: " .. action)
        assert(item.dimen.w >= minimum and item.dimen.h >= minimum)
    end
    assert(not all_actions:getButtonById("request_options")
        and all_actions:getButtonById("regenerate").text == "Regenerate",
        "Quick Define needs one direct retry when no nearby text is available")
    all_actions:onClose()
    UIManager:forceRePaint()

    tapBox(assert(selected_viewer._titlebar.left_button).dimen)
    local language = UIManager:getTopmostVisibleWidget()
    assert(language.title == "Answer language", "The header did not open the answer language picker")
    assert(language:getButtonById("language_auto") and language:getButtonById("language_English"))
    tapBox(assert(language:getButtonById("language_Russian")).dimen)
    local confirm = UIManager:getTopmostVisibleWidget()
    assert(confirm.text == "Regenerate in Russian?")
    confirm:onClose()
    assert(UIManager:getTopmostVisibleWidget() == selected_viewer)

    tapBox(selected_viewer.button_table:getButtonById("dictionary_actions").dimen)
    local action_parent = assert(selected_viewer._actions_menu)
    local switch = assert(action_parent:getButtonById("switch_action")).dimen:copy()
    tapBox(switch)
    local actions = UIManager:getTopmostVisibleWidget()
    assert(actions.title == "Switch action")
    local options = actions.buttontable.buttons_layout
    assert(options[1][1].text == "Dict AI" and options[2][1].text == "AI Wiki"
        and #options[1] == 1 and #options[2] == 1)
    local action_box = actions.movable.dimen
    local dx = math.max(switch.x - action_box.x - action_box.w, action_box.x - switch.x - switch.w)
    local dy = math.max(switch.y - action_box.y - action_box.h, action_box.y - switch.y - switch.h)
    local frame_gap = require("kindle_action_layout").frameClearance()
    local gap = Size.padding.small + Size.border.window + Size.padding.button + frame_gap
    assert(math.max(dx, dy) <= gap and math.min(dx, dy) < 0,
        ("Switch Action opened away from its trigger (%d, %d)"):format(dx, dy))
    local parent_box = action_parent:getContentSize()
    local separation = math.max(parent_box.x - action_box.x - action_box.w, action_box.x - parent_box.x - parent_box.w,
        parent_box.y - action_box.y - action_box.h, action_box.y - parent_box.y - parent_box.h)
    assert(separation >= frame_gap, "Switch Action merges with the parent menu's border")
    tapBox(switch)
    assert(not UIManager:isWidgetShown(actions) and UIManager:getTopmostVisibleWidget() == action_parent
        and UIManager:isWidgetShown(selected_viewer), "Closing Switch Action did not keep its parent panel")
    action_parent:onClose()

    local text_box = selected_viewer.scroll_text_w.dimen
    selected_viewer:showTextSelectionPopup("definition", Geom:new{
        x = text_box.x + 40, y = text_box.y + 20,
    })
    local selection = assert(selected_viewer._text_selection_popup)
    shot("-selection")
    for _, action in ipairs(selection.buttontable.buttons_layout[1]) do
        assertOnScreen(action.dimen)
        assert(action.dimen.h >= minimum and action.dimen.w >= minimum,
            "KOAssistant selection touch target is too small")
    end
    assert(not selection:getButtonById("book_note"),
        "KOAssistant offered to add a note without a valid book selection")
    selection:onClose()
    assert(not selected_viewer._text_selection_popup and UIManager:isWidgetShown(selected_viewer),
        "KOAssistant did not dismiss only the selection menu")
    selected_viewer:showTextSelectionPopup("definition", Geom:new{ x = text_box.x + 40, y = text_box.y + 20 })
    selection = assert(selected_viewer._text_selection_popup)
    UIManager:close(selected_viewer)
    assert(not UIManager:isWidgetShown(selection), "KOAssistant left its selection menu open")

    local compact = Viewer:new{
        title = "Quick Define", text = ("A third definition.\n\n"):rep(180),
        render_markdown = true, _ui = reader, _plugin = plugin,
        original_highlighted_text = "AI fixture",
        configuration = { features = { compact_view = true, minimal_buttons = true } },
    }
    local function expand(button, previous, action_id)
        local trigger = button.dimen:copy()
        local log, previous_count = dbg.v, UIManager.refresh_count
        local updates = {}
        dbg.v = function(self, message, update, ...)
            if message == "triggering refresh" then updates[#updates + 1] = update end
            return log(self, message, update, ...)
        end
        UIManager.refresh_count = math.max(0, UIManager.FULL_REFRESH_COUNT - 2)
        local ok, err = pcall(function()
            tapBox(trigger)
            UIManager:forceRePaint()
        end)
        dbg.v, UIManager.refresh_count = log, previous_count
        assert(ok, err)
        local metrics = assert(io.open(output .. "/ai-dictionary-" .. action_id .. "-refresh.tsv", "w"))
        metrics:write("mode\tx\ty\tw\th\n")
        for _, update in ipairs(updates) do
            local region = update.region
            metrics:write(("%s\t%d\t%d\t%d\t%d\n"):format(update.mode, region.x, region.y, region.w, region.h))
        end
        metrics:close()
        local next_view = UIManager:getTopmostVisibleWidget()
        assert(next_view == _G.ActiveChatViewer and next_view ~= previous
            and not UIManager:isWidgetShown(previous), "Expanding AI Dictionary exposed the book between viewers")
        local feedback = updates[1]
        if feedback and feedback.mode == "fast" and trigger:contains(feedback.region) then
            table.remove(updates, 1)
        end
        assert(#updates == 1 and updates[1].mode == "ui"
            and updates[1].region:contains(next_view.frame.dimen) and updates[1].region:contains(previous.frame.dimen),
            "Expanding AI Dictionary must refresh both window areas once without flashing")
        return next_view
    end
    UIManager:show(compact)
    UIManager:forceRePaint()
    compact.scroll_text_w:scrollToRatio(0.55)
    UIManager:forceRePaint()
    assert(compact.scroll_text_w.v_scroll_bar.low > 0, "The compact answer must be scrolled before expanding")
    tapBox(compact.button_table:getButtonById("dictionary_actions").dimen)
    UIManager:forceRePaint()
    local dictionary = expand(assert(compact._actions_menu:getButtonById("expand_view")), compact, "expand")
    assert(dictionary.dictionary_view and not dictionary.compact_view and dictionary._ui == reader
        and dictionary._plugin == plugin and dictionary.button_table:getButtonById("vocab_add").text == "Add to Vocabulary",
        "Expanding AI Dictionary lost its reader, plugin or saved word")
    local scroll = dictionary.scroll_text_w.v_scroll_bar
    assert(scroll.low > 0 and scroll.low <= 0.6 and scroll.high >= 0.5,
        "Expanding AI Dictionary lost the position in the answer")
    local chat = expand(dictionary.button_table:getButtonById("open_in_chat"), dictionary, "open-in-chat")
    assert(not chat.dictionary_view and not chat.minimal_buttons and chat._ui == reader
        and chat.button_table:getButtonById("chat_actions"), "AI Dictionary did not expand to the full chat")
    tapBox(chat.button_table:getButtonById("chat_actions").dimen)
    assert(chat._actions_menu and chat._actions_menu:getButtonById("export_chat"),
        "Full chat lost export after expanding from the AI Dictionary")
    chat._actions_menu:onClose()
    shot("-full-chat")
    chat:onClose()
    on_ready()
end
