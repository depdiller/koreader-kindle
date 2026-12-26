local dbg = require("dbg")
local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local _ = require("gettext")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Pic = require("ffi/pic")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Size = require("ui/size")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local Widget = require("ui/widget/widget")

local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
local dictionary_source_caption = baseline and "Dictionary" or "Definition source: Dictionary"
local target = require("kindle_action_layout").target
local action_geometry
if not baseline then
    local directory = assert(os.getenv("KINDLE_VOCABULARY_SCENARIO"):match("^(.+)/[^/]+$"))
    action_geometry = dofile(directory .. "/action-geometry.lua")
end

local function pendingPageRequest(view)
    return view.requests and view.requests.pending or view.page_request
end

local function reviewState(widget)
    -- Base and candidate use the same test and keep the same observable session state.
    return widget._review or {
        queue = widget.review_queue, index = widget.review_index, revealed = widget.review_revealed,
        item = widget.review_item, stats = widget.review_stats, status = widget._review_status,
    }
end

local function vocabularyRow(word)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local query = db:prepare([[
        SELECT vocabulary.word, title.name, vocabulary.note,
            vocabulary.prev_context, vocabulary.next_context, vocabulary.highlight,
            vocabulary.source, vocabulary.due_time, vocabulary.review_count,
            vocabulary.id, vocabulary.definition_kind, vocabulary.definition_word
        FROM vocabulary LEFT JOIN title ON vocabulary.title_id = title.id
        WHERE vocabulary.word = ?
    ]])
    query:bind(word)
    local row = query:step()
    query:close()
    db:close()
    return row
end

local function waitForLookup(reader, previous, on_ready, finish)
    local deadline = time.now() + time.s(5)
    local function step()
        local popup = reader.dictionary.dict_window
        if popup and popup ~= previous and UIManager:isWidgetShown(popup) then
            local ok, err = xpcall(on_ready, debug.traceback, popup)
            if not ok then finish(false, err) end
        elseif time.now() >= deadline then
            finish(false, "Dictionary lookup did not open")
        else
            UIManager:scheduleIn(0.05, step)
        end
    end
    step()
end

local function assertOnScreen(box)
    assert(box.x >= 0 and box.y >= 0 and box.w > 0 and box.h > 0
        and box.x + box.w <= Device.screen:getWidth() and box.y + box.h <= Device.screen:getHeight(),
        "Dictionary action extends off screen")
end

local function checkMenuFrame(box, frame)
    local gap = require("kindle_action_layout").frameClearance()
    assert(box.x >= frame.x + gap and box.x + box.w <= frame.x + frame.w - gap,
        "Menu frame merges with the Dictionary's side border")
    local inside = box.y >= frame.y + gap and box.y + box.h <= frame.y + frame.h - gap
    assert(inside or box.y + box.h <= frame.y - gap or box.y >= frame.y + frame.h + gap,
        "Menu crosses the Dictionary's top or bottom border")
end

local function selectDefinition(popup)
    local inner = assert(popup.stw_widget.text_widget)
    -- Character 5 of "A person who reads." is inside the word "person".
    local x, y = inner:_getXYForCharPos(5)
    local point = Geom:new{ x = inner.dimen.x + x, y = inner.dimen.y + y + 3 }
    popup:handleEvent(Event:new("Gesture", { ges = "hold", pos = point, time = time.now() }))
    popup:handleEvent(Event:new("Gesture", { ges = "hold_release", pos = point, time = time.now() }))
    local menu = UIManager:getTopmostVisibleWidget()
    assert(menu ~= popup and menu.getButtonById and menu:getButtonById("lookup_selection")
        and menu:getButtonById("save_definition"), "Definition menu did not open")
    UIManager:forceRePaint()
    local box = menu.movable.dimen
    assertOnScreen(box)
    checkMenuFrame(box, popup.dict_frame.dimen)
    local layout = require("kindle_action_layout")
    for id, icon in pairs({ lookup_selection = "hl.dict", copy_selection = "hl.copy", book_note = "hl.note" }) do
        local button = menu:getButtonById(id)
        if id ~= "book_note" and (id ~= "copy_selection" or Device:hasClipboard()) then assert(button) end
        if button then
            assert(button.icon == icon and button.hold_callback and not button.text)
            assert(button.dimen.w >= layout.target() and button.dimen.h >= layout.target())
        end
    end
    assert(menu:getButtonById("save_definition").text_font_bold)
    local selection = layout.textSelection(inner)
    assert(#selection > 0 and layout.overlapArea(box.x, box.y, box, selection) == 0,
        "Definition menu covers the selected words despite available space")
    return menu
end

local function dismissNotification(text)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.toast and widget.text == text then
            UIManager:close(widget)
            return
        end
    end
    error("Expected Vocabulary notification: " .. text)
end

local function tapBox(box)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{
            x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2),
        }, time = time.now(),
    }))
end

local function openDictionaryCard(popup)
    local button = assert(popup.button_table:getButtonById("vocabulary"))
    if button.text == _("View card") then return button.callback() end
    if not popup._vocabulary_status_hit then UIManager:forceRePaint() end
    tapBox(assert(popup._vocabulary_status_hit))
end

local function checkAiDictionary(reader, output, finish, original_selection, on_ready)
    local Viewer = require("koassistant_chatgptviewer")
    local response = "A short definition for the offline fixture."
    local history = require("koassistant_message_history"):new()
    history:addAssistantMessage(response)
    local viewer = Viewer:new{
        title = "Quick Define",
        text = response,
        original_history = history,
        original_highlighted_text = "AI fixture",
        configuration = { features = {
            dictionary_view = true,
            minimal_buttons = true,
            vocab_word_auto_added = true, -- A response may have been stored with an old configuration.
        } },
        _ui = reader,
    }
    local screen = Device.screen
    local function shot(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/ai-dictionary" .. name .. ".png")
    end
    UIManager:show(viewer)
    shot("")
    assert(not vocabularyRow("AI fixture"), "AI dictionary lookup saved a word automatically")
    local toolbar = viewer.button_table
    local copy = assert(toolbar:getButtonById("copy_chat"))
    local button = assert(toolbar:getButtonById("vocab_add"), "AI dictionary manual action disappeared")
    local more = assert(toolbar:getButtonById("dictionary_actions"))
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local geometry = assert(io.open(output .. "/ai-dictionary-buttons.tsv", "w"))
    geometry:write("id\tx\ty\tw\th\n")
    for _, row in ipairs(toolbar.buttons) do
        for _, spec in ipairs(row) do
            if spec.id then
                local box = toolbar:getButtonById(spec.id).dimen
                assertOnScreen(box)
                assert(box.w >= minimum and box.h >= minimum, "AI dictionary touch target is too small: " .. spec.id)
                geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", spec.id, box.x, box.y, box.w, box.h))
            end
        end
    end
    geometry:close()

    local updates = {}
    local original_log = dbg.v
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then updates[#updates + 1] = update end
        return original_log(self, message, update, ...)
    end
    local ok, err = pcall(function()
        tapBox(more.dimen)
        shot("-more")
        local menu = assert(viewer._actions_menu)
        local box = menu.movable.dimen
        assertOnScreen(box)
        assert(box.w < viewer.frame.dimen.w and box.y + box.h <= more.dimen.y,
            "AI actions menu covers its trigger or spills past the frame")
        assert(not menu:getButtonById("save_to_note"), "AI actions expose unavailable note saving")
        local shown = #updates
        tapBox(Geom:new{ x = viewer.frame.dimen.x + 1, y = viewer.frame.dimen.y + 1, w = 1, h = 1 })
        UIManager:forceRePaint()
        assert(not viewer._actions_menu and UIManager:isWidgetShown(viewer),
            "Dismissing AI actions did not return to the response")
        assert(shown > 0 and #updates > shown, "Missing AI menu refresh")
        local refresh = assert(io.open(output .. "/ai-dictionary-refresh.tsv", "w"))
        refresh:write("phase\tmode\tx\ty\tw\th\n")
        for i, update in ipairs(updates) do
            local r = update.region
            assert(r and r.w * r.h < screen:getWidth() * screen:getHeight(),
                "AI actions refreshed the entire screen")
            refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n",
                i <= shown and "open" or "dismiss", update.mode, r.x, r.y, r.w, r.h))
        end
        refresh:close()
    end)
    dbg.v = original_log
    assert(ok, err)

    tapBox(more.dimen)
    UIManager:forceRePaint()
    local markdown = viewer.render_markdown
    local format = assert(viewer._actions_menu:getButtonById("toggle_markdown"))
    tapBox(format.dimen)
    assert(viewer.render_markdown ~= markdown and not viewer._actions_menu,
        "Format switch did not stay in the response")
    viewer.selection_data = {}
    viewer.configuration.document_path = "/offline/original-book.epub"
    viewer:saveToNote()
    dismissNotification("The original book is no longer open")
    viewer.selection_data = nil
    viewer.configuration.document_path = nil

    viewer.original_history = nil
    tapBox(copy.dimen)
    shot("-error")
    dismissNotification("No response to copy")
    viewer.original_history = history
    local live_selection = reader.highlight.selected_text
    reader.highlight.selected_text = original_selection
    viewer.configuration.document_path = "/offline/original-book.epub"
    viewer.selection_data = original_selection
    tapBox(button.dimen)
    reader.highlight.selected_text = live_selection
    assert(not vocabularyRow("AI fixture"), "An old AI response borrowed the live book's source")
    dismissNotification("Select text in a book to save its source.")
    reader:handleEvent(Event:new("WordLookedUp", "AI verified source", "Fixture", true, {
        document_path = reader.document.file, selection = original_selection,
    }))
    assert(not vocabularyRow("AI verified source"), "A manual lookup created a word without a definition")
    local notes = assert(package.loaded.vocab_notes)
    viewer._vocabulary_entry = notes.capture("AI fixture", nil, reader, original_selection)
    tapBox(button.dimen)
    local anchored = assert(notes.getCard("AI fixture"))
    assert(anchored.note == response and notes.resolveSource(anchored, reader) == original_selection.pos0)
    UIManager:close(UIManager:getTopmostVisibleWidget())
    shot("-saved")
    assert(button.text == "Add to Vocabulary" and button.enabled, "Saving replaced the AI Add command")
    tapBox(more.dimen)
    local menu = assert(viewer._actions_menu)
    local view = assert(menu:getButtonById("vocab_view"), "Saved AI result does not offer View card")
    view.callback()
    local saved_card = UIManager:getTopmostVisibleWidget()
    assert(saved_card.title == "AI fixture" and saved_card.scroll_text_w.text_widget.definition_source.text:find("Dict AI", 1, true))
    saved_card:onClose()
    tapBox(more.dimen)
    menu = assert(viewer._actions_menu)
    UIManager:close(viewer)
    assert(not UIManager:isWidgetShown(menu), "AI dictionary left its actions menu open")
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

local function widgetAction(widget, text)
    for _, row in ipairs(widget.layout) do
        for _, button in ipairs(row) do
            if (button.action_label or button.text) == text and not button.hidden then
                UIManager:forceRePaint()
                assertOnScreen(button.dimen)
                return button
            end
        end
    end
    error("Missing Vocabulary action: " .. text)
end

local function viewerAction(widget, text)
    local source = widget.source_action
    if source and (source.action_label or source.text) == text then return source end
    for _, row in ipairs(widget.buttons_table or widget.buttons) do
        for _, button in ipairs(row) do
            if button.text == text then return button end
        end
    end
    error("Missing reader action: " .. text)
end

local function deleteCard(card)
    card:onShowMenu()
    local menu = UIManager:getTopmostVisibleWidget()
    viewerAction(menu, "Delete").callback()
end

local function tap(x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{ x = x, y = y }, time = time.now(),
    }))
end

local function vocabularyInputDialog(title)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title == title and widget.getInputText then return widget end
    end
    error("Missing Vocabulary input dialog: " .. title)
end

local function tapCenter(box)
    tap(box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2))
end

local function tapVocabularyMenuAction(output, phase, button, max_regions)
    UIManager:forceRePaint()
    local updates = {}
    local log, previous_count = dbg.v, UIManager.refresh_count
    UIManager.refresh_count = 0
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then updates[#updates + 1] = update end
        return log(self, message, update, ...)
    end
    local ok, err = pcall(function()
        tapCenter(button.dimen)
        UIManager:forceRePaint()
    end)
    dbg.v, UIManager.refresh_count = log, previous_count
    assert(ok, err)
    local metrics = assert(io.open(output .. "/vocabulary-actions-" .. phase .. ".tsv", "w"))
    metrics:write("mode\tx\ty\tw\th\n")
    local modes = {}
    for _, update in ipairs(updates) do
        local region = update.region
        metrics:write(("%s\t%d\t%d\t%d\t%d\n"):format(update.mode, region.x, region.y, region.w, region.h))
        modes[#modes + 1] = update.mode
    end
    metrics:close()
    local expected = phase .. " should repaint only the final state. Updates: " .. table.concat(modes, ", ")
    assert(#modes > 0 and #modes <= (max_regions or 1), expected)
    for _, mode in ipairs(modes) do assert(mode == "ui", expected) end
end

local function turnOffVocabularyContext(reader, output)
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    local words = UIManager:getTopmostVisibleWidget()
    UIManager:forceRePaint()
    local hamburger = words.title_bar.left_button
    for _, enabled in ipairs({ true, false }) do
        tap(hamburger.dimen.x + hamburger.padding_left + math.floor(hamburger.width / 2),
            hamburger.dimen.y + hamburger.padding_top + math.floor(hamburger.height / 2))
        local menu = UIManager:getTopmostVisibleWidget()
        local context = menu.buttontable.buttons_layout[1][1]
        assert(context.text == "Save context")
        assert(context.checked_func() == enabled, "Save context menu shows the wrong setting")
        if enabled then
            tapVocabularyMenuAction(output, "context-off", context)
            assert(UIManager:getTopmostVisibleWidget() == words and not words._actions_menu
                and G_reader_settings:readSetting("vocabulary_builder").with_context == false,
                "Tapping Save context did not turn off capture of surrounding text")
        else
            menu:onClose()
        end
    end
    UIManager:close(words)
end

local function checkLongCard(source_card, long_answer, expected_excerpt, artifact)
    local quoteScenario = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
    local definition = source_card.scroll_text_w
    local excerpt = source_card.source_quote[1]
    UIManager:forceRePaint()
    assertOnScreen(source_card.frame.dimen)
    assertOnScreen(definition.dimen)
    assertOnScreen(excerpt.dimen)
    local source = assert(definition.text_widget.definition_source)
    assert(source.text == dictionary_source_caption and source_card.item.note == long_answer
        and definition.text_widget.text == long_answer .. "\n\u{00A0}" and excerpt.text == expected_excerpt,
        "Both full texts must be available from the first card window")
    assert(definition.text_widget:getVisLineCount() >= 2
        and excerpt.text_widget:getVisLineCount() >= 2
        and definition.dimen.y + definition.dimen.h <= excerpt.dimen.y,
        "The definition and excerpt viewports must both be readable")
    Device.screen:shot(artifact .. ".png")
    quoteScenario.check(source_card, excerpt)
    assert(definition.text_widget.virtual_line_num == 1, "The quote drag moved the definition")
    local area = definition.dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "swipe", direction = "north", time = time.now(),
        pos = Geom:new{ x = area.x + math.floor(area.w / 2), y = area.y + math.floor(area.h / 2) },
    }))
    assert(definition.text_widget.virtual_line_num > 1 and excerpt.text_widget.virtual_line_num == 1,
        "A swipe in the definition did not scroll it independently")
    definition:scrollToBottom()
    excerpt:scrollToBottom()
    UIManager:forceRePaint()
    local definition_line, excerpt_line = definition.text_widget.virtual_line_num, excerpt.text_widget.virtual_line_num
    assert(definition_line + definition.text_widget:getVisLineCount() - 1
            == definition.text_widget:getAllLineCount()
        and excerpt_line + excerpt.text_widget:getVisLineCount() - 1
            == excerpt.text_widget:getAllLineCount(), "Both texts must scroll to their final line")
    local last_row = definition.text_widget:getVisLineCount() - 1
    assert(source.dimen.y >= definition.dimen.y + last_row * definition:getLineHeight(),
        "The source did not scroll into the last definition row")
    Device.screen:shot(artifact .. "-end.png")
    tapCenter(excerpt.dimen)
    local passage = assert(source_card._book_passage, "A long excerpt should open the book with a tap")
    passage:handleEvent(Event:new("Back"))
    assert(UIManager:getTopmostVisibleWidget() == source_card
        and definition.text_widget.virtual_line_num == definition_line
        and excerpt.text_widget.virtual_line_num == excerpt_line,
        "Returning from the book lost the open card or its scroll positions")
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    local saved_settings = settings[source_card.text_type]
    source_card.text_font_size = 30
    source_card:reinit()
    settings[source_card.text_type] = saved_settings
    UIManager:forceRePaint()
    assertOnScreen(source_card.frame.dimen)
    assert(source_card.scroll_text_w.text_widget:getVisLineCount() >= 2
        and source_card.source_quote[1].text_widget:getVisLineCount() >= 2,
        "The maximum definition font size hid either of the texts")
end

local function checkDictionaryEditing(popup, output, released_probe)
    local mirrored = released_probe and BD.mirroredUILayout()
    local artifact = output .. "/dictionary-pencil" .. (mirrored and "-rtl" or "")
    local header = popup.dict_frame[1][3][1]
    local pencil = header[2]
    local counter = assert(popup.displaynb_text, "The editing fixture must have a result count")
    local count
    local paint, own_paint = counter.paintTo, rawget(counter, "paintTo")
    counter.paintTo = function(self, bb, x, y)
        local size = self:getSize()
        count = Geom:new{ x = x, y = y, w = size.w, h = size.h }
        return paint(self, bb, x, y)
    end
    local ok, err = pcall(function()
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
    end)
    counter.paintTo = own_paint
    assert(ok, err)
    assert(count, "The result count was not painted")
    local rect = pencil.ges_events.TapIconButton[1].range
    local glyph = pencil.image.dimen
    local metrics = assert(io.open(artifact .. ".tsv", "w"))
    metrics:write("part\tx\ty\tw\th\n")
    for _, part in ipairs({ { "pencil", rect }, { "glyph", glyph }, { "count", count } }) do
        local box = part[2]
        assertOnScreen(box)
        metrics:write(("%s\t%d\t%d\t%d\t%d\n"):format(part[1], box.x, box.y, box.w, box.h))
    end
    metrics:close()
    local glyph_size = Device.screen:scaleBySize(32)
    assert(glyph.w == glyph_size and glyph.h == glyph_size, "Dictionary pencil icon size changed")
    local screenshot = artifact .. ".png"
    Device.screen:shot(screenshot)
    local image = Pic.openPNGDocument(screenshot)
    local crop = image.image_bb:viewport(glyph.x, glyph.y, glyph.w, glyph.h)
    crop:writePNG(artifact .. "-glyph.png")
    local ink = 0
    for y = 0, glyph.h - 1 do
        for x = 0, glyph.w - 1 do
            if crop:getPixel(x, y):getColor8().a < 255 then ink = ink + 1 end
        end
    end
    crop:free()
    image:close()
    assert(ink > 0 and ink < glyph.w * glyph.h, "Dictionary pencil icon is absent from the screenshot")
    assert(rect.w >= target() and rect.h >= target(),
        ("PENCIL_HITBOX_BELOW_PROFILE_TARGET: %d×%d, target %d"):format(rect.w, rect.h, target()))
    assert(rect:contains(glyph) and not rect:intersectWith(count), "Pencil overlaps its neighboring result count")
    if released_probe then
        local target_gap = mirrored and count.x - (rect.x + rect.w) or rect.x - (count.x + count.w)
        assert(target_gap == 1, "The result count must leave one pixel outside the inclusive pencil target")
        local glyph_gap = mirrored and count.x - (glyph.x + glyph.w) or glyph.x - (count.x + count.w)
        local frame = popup.dict_frame
        local outer_gap = mirrored and glyph.x - frame.dimen.x - frame.bordersize
            or frame.dimen.x + frame.dimen.w - frame.bordersize - (glyph.x + glyph.w)
        assert(math.abs(outer_gap - glyph_gap - (Size.padding.default - 1)) <= 1,
            "The pencil glyph is not balanced between the result count and the frame edge")
        assert(frame.dimen:contains(rect), "The pencil target extends past the dictionary frame")
    end
    local close = popup.dict_title.right_button.ges_events.TapIconButton[1].range
    assert(rect.y > close.y + close.h, "TitleBar Close overlaps the pencil's top edge")
    local inputs = {}
    local function openAndClose(edge, x, y)
        tap(x, y)
        local editor = assert(popup.input_dialog)
        assert(UIManager:isWidgetShown(editor) and editor:getInputText() == popup.word,
            ("Dictionary pencil did not open its editor at %d,%d"):format(x, y))
        editor:onCloseDialog()
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == popup, "Closing the pencil editor did not return to Dictionary")
        inputs[#inputs + 1] = ("%s\t%d\t%d\tedit"):format(edge, x, y)
    end
    local x, y = rect.x + math.floor(rect.w / 2), rect.y + math.floor(rect.h / 2)
    openAndClose("left", rect.x, y)
    openAndClose("right", rect.x + rect.w - 1, y)
    openAndClose("top", x, rect.y)
    openAndClose("bottom", x, rect.y + rect.h - 1)
    local editor, index = popup.input_dialog, popup.dict_index
    local count_x, count_y = count.x + math.floor(count.w / 2), count.y + math.floor(count.h / 2)
    if released_probe then
        tap(count_x, count_y)
        assert(popup.input_dialog == editor and popup.dict_index == index and UIManager:getTopmostVisibleWidget() == popup)
        inputs[#inputs + 1] = ("count\t%d\t%d\tunchanged"):format(count_x, count_y)
        count_x = mirrored and count.x or count.x + count.w - 1
    end
    tap(count_x, count_y)
    assert(popup.input_dialog == editor and popup.dict_index == index and UIManager:getTopmostVisibleWidget() == popup,
        "Tapping the result count invoked the adjacent pencil")
    local sample = released_probe and "count-near-pencil" or "count"
    inputs[#inputs + 1] = ("%s\t%d\t%d\tunchanged"):format(sample, count_x, count_y)
    local input_log = assert(io.open(artifact .. "-input.tsv", "w"))
    input_log:write("sample\tx\ty\tresult\n", table.concat(inputs, "\n"), "\n")
    input_log:close()
end

local function failWordsRead(callback)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    db:exec("ALTER TABLE vocabulary RENAME TO unavailable_vocabulary")
    local ok, err = pcall(callback)
    db:exec("ALTER TABLE unavailable_vocabulary RENAME TO vocabulary")
    db:close()
    assert(ok, err)
end

local function checkFilterRecovery(words, output)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local source_id = assert(tonumber(db:rowexec("SELECT title_id FROM vocabulary WHERE word = 'Reader'")))
    local shared_prefix = ("A very long shared book title "):rep(12)
    local first_title = shared_prefix .. "one"
    local second_title = shared_prefix .. "two"
    local stmt = db:prepare("UPDATE title SET name = ? WHERE id = ?")
    stmt:bind(first_title, source_id):step()
    stmt:close()
    stmt = db:prepare("INSERT INTO title (name) VALUES (?)")
    stmt:bind(second_title):step()
    stmt:close()
    local second_id = assert(tonumber(db:rowexec("SELECT last_insert_rowid()")))
    db:exec("UPDATE vocabulary SET title_id = " .. second_id .. " WHERE word = 'Next Review fixture'")
    words:reloadItems()
    local function traceLabel(widget)
        if not widget then return end
        local box = widget:getSize():copy()
        local paint = widget.paintTo
        widget.paintTo = function(self, bb, x, y)
            box.x, box.y = x, y
            self.paintTo = paint
            return paint(self, bb, x, y)
        end
        return box
    end
    local labels = {}
    for index, item in ipairs(words._list_items) do
        local row = words.main_content[2 * index][1][1]
        local text = row[2][1][1]
        local word, details = text[1], text[3]
        local book, due = details[1], details[3]
        labels[index] = {
            book = book, due = due, word_box = traceLabel(word),
            book_box = traceLabel(book), due_box = traceLabel(due),
        }
    end
    UIManager:setDirty(words, "ui")
    UIManager:forceRePaint()
    local due_edge
    for index, item in ipairs(words._list_items) do
        local label = labels[index]
        local word, book, due = label.word_box, label.book_box, label.due_box
        local expected_title = item.word == "Next Review fixture" and second_title or first_title
        local fitted, clipped = label.book:getFittedText()
        assert(label.book.text == expected_title and fitted ~= expected_title and clipped
            and book.x == word.x and book.y > word.y,
            "Words did not fit the source title below the word")
        if item.due_time <= os.time() then
            local edge = due.x + due.w
            assert(label.due.text == _("Due") and label.due.fgcolor == Blitbuffer.COLOR_GRAY_3
                and due.x > book.x + book.w
                and math.abs(due.y - book.y) <= 1 and (not due_edge or edge == due_edge),
                "Due did not align in its own column")
            due_edge = edge
        else
            assert(not due, "Words marked a future card as due")
        end
    end
    assert(due_edge, "Fixture has no due cards")
    Device.screen:shot(output .. "/vocabulary-list-book-due.png")

    local function openFilter()
        widgetAction(words, "Filter books").callback()
        local books = UIManager:getTopmostVisibleWidget()
        assert(books.title == "Filter words from books")
        UIManager:forceRePaint()
        return books
    end
    local function findBook(books, title)
        for _, row in ipairs(books.main_content) do
            if row.item and row.item.text == title then return row end
        end
        error("Missing Vocabulary book: " .. title)
    end
    local function filters()
        return db:rowexec("SELECT SUM(filter) FROM title WHERE id IN (" .. source_id .. "," .. second_id .. ")")
    end
    local books = openFilter()
    local first = findBook(books, first_title)
    local second = findBook(books, second_title)
    Device.screen:shot(output .. "/vocabulary-book-filter.png")
    tapCenter(first[1].dimen)
    UIManager:forceRePaint()
    tapCenter(findBook(books, second_title)[1].dimen)
    UIManager:forceRePaint()
    assert(not first.item.checked_func() and not second.item.checked_func())
    local cancel_filter = assert(books.title_bar.right_button)
    tapCenter(cancel_filter.dimen)
    assert(not UIManager:isWidgetShown(books) and tonumber(filters()) == 2,
        "Closing the book filter applied draft changes")

    books = openFilter()
    first = findBook(books, first_title)
    second = findBook(books, second_title)
    tapCenter(first[1].dimen)
    UIManager:forceRePaint()
    tapCenter(findBook(books, second_title)[1].dimen)
    UIManager:forceRePaint()
    db:execsql(([=[
        CREATE TRIGGER reject_filter BEFORE UPDATE OF filter ON title
        WHEN (SELECT SUM(filter) FROM title WHERE id IN (%d, %d)) = 1
        BEGIN SELECT RAISE(FAIL, 'test rejection after the first filter write'); END;
    ]=]):format(source_id, second_id))
    assert(tonumber(db:rowexec("SELECT COUNT(*) FROM sqlite_master WHERE name = 'reject_filter'")) == 1)
    local ok, err = pcall(tapCenter, books.footer_ok.dimen)
    db:exec("DROP TRIGGER reject_filter")
    assert(ok, "Applying the book filter raised its SQLite error: " .. tostring(err))
    dismissNotification("Unable to update the book filter.")
    assert(UIManager:isWidgetShown(books) and not first.item.checked_func() and not second.item.checked_func()
        and tonumber(filters()) == 2 and #words._list_items == 4,
        "A failed book filter changed stored filters, active results or the draft")
    tapCenter(books.footer_ok.dimen)
    assert(not UIManager:isWidgetShown(books) and tonumber(filters()) == 0 and #words._list_items == 0,
        "Retrying the filter did not apply the displayed checks")

    books = openFilter()
    first = findBook(books, first_title)
    tapCenter(first[1].dimen)
    UIManager:forceRePaint()
    tapCenter(findBook(books, second_title)[1].dimen)
    UIManager:forceRePaint()
    tapCenter(books.footer_ok.dimen)
    assert(tonumber(filters()) == 2 and #words._list_items == 4, "Clearing the filter did not restore Words")

    books = openFilter()
    first = findBook(books, first_title)
    local row = first[1].dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "hold", pos = Geom:new{ x = row.x + math.floor(row.w / 2), y = row.y + math.floor(row.h / 2) },
        time = time.now(),
    }))
    local actions = UIManager:getTopmostVisibleWidget()
    local change_title = assert(actions:getButtonById("change_title"))
    UIManager:forceRePaint()
    tapCenter(change_title.dimen)
    local title = vocabularyInputDialog("Change book title to:")
    assert(title:getInputText() == first_title, "Book actions lost the identity of a truncated title")
    title:setInputText(second_title)
    title.buttons[1][2].callback()
    dismissNotification("Book title already in use.")
    assert(UIManager:isWidgetShown(title) and title:isKeyboardVisible() and title:getInputText() == second_title,
        "A duplicate title lost the rename draft or its keyboard")
    local new_title = "Renamed source"
    title:setInputText(new_title)
    title.buttons[1][2].callback()
    assert(not UIManager:isWidgetShown(title) and not title:isKeyboardVisible(), "Renaming left the input visible")
    assert(findBook(books, new_title) and findBook(books, second_title))
    UIManager:forceRePaint()
    tapCenter(books.title_bar.right_button.dimen)
    assert(not UIManager:isWidgetShown(books) and #words._list_items == 4)
    for _, item in ipairs(words._list_items) do
        local expected_title = item.word == "Next Review fixture" and second_title or new_title
        assert(item.book_title == expected_title, "Words did not reflect the renamed source")
    end
    db:exec("UPDATE vocabulary SET title_id = " .. source_id .. " WHERE word = 'Next Review fixture'")
    assert(db:rowexec("SELECT name FROM title WHERE id = " .. second_id) == second_title,
        "Renaming changed the wrong long title")
    db:close()
end

local function checkVocabularyBackdrop(words, output)
    local screen = Device.screen
    local frame = words[1][1].dimen
    local region = Geom:new{ x = 0, y = 0, w = 8, h = 8 }
    assert(frame.x >= region.w and frame.y >= region.h, "The probe extends into the Vocabulary frame")
    local function pixels()
        local patch = {}
        for y = 0, region.h - 1 do
            for x = 0, region.w - 1 do
                patch[#patch + 1] = string.char(screen.bb:getPixel(x, y):getColor8().a)
            end
        end
        return table.concat(patch)
    end
    local before = pixels()
    local color = before:byte() > 127 and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
    local overlay = Widget:new{
        paintTo = function(_, bb, x, y)
            bb:paintRect(x, y, region.w, region.h, color)
        end,
    }

    screen:shot(output .. "/vocabulary-backdrop-before.png")
    UIManager:show(overlay, "ui", region)
    UIManager:forceRePaint()
    assert(pixels() ~= before, "The probe did not paint the exposed background")
    screen:shot(output .. "/vocabulary-backdrop-overlay.png")

    local updates = {}
    local original_log = dbg.v
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then updates[#updates + 1] = update end
        return original_log(self, message, update, ...)
    end
    local ok, err = pcall(function()
        UIManager:close(overlay, "ui", region)
        UIManager:forceRePaint()
    end)
    dbg.v = original_log
    assert(ok, err)
    screen:shot(output .. "/vocabulary-backdrop-after.png")
    local geometry = assert(io.open(output .. "/vocabulary-backdrop-refresh.tsv", "w"))
    geometry:write("mode\tx\ty\tw\th\n")
    for _, update in ipairs(updates) do
        local box = update.region
        geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", update.mode, box.x, box.y, box.w, box.h))
    end
    geometry:close()
    assert(pixels() == before, "Closing an overlay left stale pixels outside the Vocabulary frame")
    assert(#updates == 1 and updates[1].mode == "ui" and updates[1].region == region,
        "Restoring the exposed background refreshed more than the covered area")
end

local function withUnavailableSource(reader, action, replace)
    local file = reader.document.file
    local backup = file .. ".passage-test"
    assert(os.rename(file, backup))
    local ok, err = xpcall(function()
        if replace then
            local replacement = assert(io.open(file, "wb"))
            replacement:write("A different book at the saved path.")
            replacement:close()
        end
        action()
    end, debug.traceback)
    assert(os.rename(backup, file))
    assert(ok, err)
end

local function waitForPassage(view, on_ready, finish)
    local deadline = time.now() + time.s(12)
    local function step()
        if view.image and not pendingPageRequest(view) then
            local ok, err = xpcall(on_ready, debug.traceback)
            if not ok then finish(false, err) end
        elseif not pendingPageRequest(view) or time.now() >= deadline then
            finish(false, "The book passage did not render")
        else
            UIManager:scheduleIn(0.05, step)
        end
    end
    step()
end

local function previewHasHighlight(preview, box)
    local image = preview.image
    local screen = Device.screen
    local header = preview.document:getHeaderHeight()
    local scale_x = image:getWidth() / (preview.split_spread and screen:getWidth() / 2 or screen:getWidth())
    local scale_y = image:getHeight() / (screen:getHeight() - header)
    local left = math.ceil((box.x + 2) * scale_x)
    local right = math.floor((box.x + box.w - 2) * scale_x)
    local top = math.ceil((box.y - header + 2) * scale_y)
    local bottom = math.floor((box.y - header + box.h - 2) * scale_y)
    assert(left >= 0 and top >= 0 and right < image:getWidth() and bottom < image:getHeight())
    -- Ignore dark glyphs. A highlight shades most of the otherwise white pixels in the box.
    local gray, white = 0, 0
    for y = top, bottom do
        for x = left, right do
            local color = image:getPixel(x, y):getColor8().a
            if color >= 140 and color <= 210 then gray = gray + 1 end
            if color >= 245 then white = white + 1 end
        end
    end
    return gray > white
end

local function checkPreviewRanges(reader, source, quote_box, other_box, other, finish)
    local notes = require("vocab_notes")
    local JSON = require("json")
    local previews = require("kindle_vocab_passage")
    local function open()
        local start, available, range = notes.resolveSource({ source = JSON.encode(source) }, reader)
        assert(start and range)
        local page, count = previews.pageFor(reader, start)
        return previews.show(reader, reader, page, count, available, { range = range })
    end
    source[7] = nil -- legacy cards stored only the start and exact quote
    local legacy = open()
    waitForPassage(legacy, function()
        assert(previewHasHighlight(legacy, quote_box) and not previewHasHighlight(legacy, other_box),
            "Legacy card did not recover its exact source")
        legacy:onClose()
        source[3], source[4], source[7] = other.pos0, other.text, { other.pos0, other.pos1 }
        local alternate = open()
        waitForPassage(alternate, function()
            assert(not previewHasHighlight(alternate, quote_box) and previewHasHighlight(alternate, other_box),
                "A different source on the same book page hit the first card's thumbnail")
            alternate:onClose()
            finish(true)
        end, finish)
    end, finish)
end

local function checkReviewLookupOwner(reader, output, finish)
    local function openReviewLookup(on_ready)
        local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
        db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 7200))
        db:exec("UPDATE vocabulary SET due_time = -1 WHERE word = 'person'")
        db:exec("UPDATE vocabulary SET due_time = 0 WHERE word = 'Reader'")
        db:close()
        assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
        local words = UIManager:getTopmostVisibleWidget()
        assert(words._view_mode == "list")
        widgetAction(words, "Start review").callback()
        assert(reviewState(words).item.word == "person")
        widgetAction(words, "Show answer").callback()
        local grade = words.layout[#words.layout][2]
        assert(grade.text:find("^Remembered"))
        grade.callback()
        assert(reviewState(words).item.word == "Reader" and reviewState(words).stats.total == 1)
        widgetAction(words, "Show answer").callback()
        local previous = reader.dictionary.dict_window
        reader.dictionary:onLookupWord("Reader", true)
        waitForLookup(reader, previous, function(lookup)
            assert(lookup.lookupword == "Reader" and lookup._vocabulary_saved)
            openDictionaryCard(lookup)
            local card = UIManager:getTopmostVisibleWidget()
            assert(card.title == "Reader" and UIManager:isWidgetShown(words))
            on_ready(words, lookup, card)
        end, finish)
    end
    openReviewLookup(function(words, lookup, card)
        card:handleEvent(Event:new("Close"))
        assert(UIManager:getTopmostVisibleWidget() == lookup)
        selectDefinition(lookup):getButtonById("lookup_selection").callback()
        waitForLookup(reader, lookup, function(child)
            assert(child.lookupword == "person" and child._vocabulary_saved)
            openDictionaryCard(child)
            local nested_card = UIManager:getTopmostVisibleWidget()
            local notes = require("vocab_notes")
            local source_data = notes.decodeSource(notes.getCard("person"))
            local document = reader.document
            local pos0 = source_data[3]
            local pos1 = source_data[7] and source_data[7][2] or document:getNextVisibleWordEnd(pos0)
            local other_start = document:getNextVisibleWordStart(pos0)
            local other_end = document:getNextVisibleWordEnd(other_start)
            local quote_box = assert(document:getScreenBoxesFromPositions(pos0, pos1, true)[1])
            local other_box = assert(document:getScreenBoxesFromPositions(other_start, other_end, true)[1])
            assert(quote_box.x + quote_box.w <= other_box.x, "Fixture must have separate highlights")
            local unrelated = { page = other_start, pos0 = other_start, pos1 = other_end,
                text = document:getTextFromXPointers(other_start, other_end, false), drawer = "lighten" }
            local annotation_index = reader.annotation:addItem(unrelated)
            reader.view.highlight.page_boxes = {}
            reader.thumbnail:resetCache()
            local position = reader.rolling.xpointer
            local history = #reader.link.location_stack
            local queue, index = reviewState(words).queue, reviewState(words).index
            local opening_updates = {}
            local original_log = dbg.v
            dbg.v = function(self, message, update, ...)
                if message == "triggering refresh" then opening_updates[#opening_updates + 1] = update end
                return original_log(self, message, update, ...)
            end
            viewerAction(nested_card, "View in book").callback()
            UIManager:forceRePaint()
            dbg.v = original_log
            local passage = assert(nested_card._book_passage)
            assert(#opening_updates == 1 and opening_updates[1].region == passage.dimen,
                "The first frame must refresh over every pixel of the previously visible screen")
            assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(nested_card)
                and UIManager:isWidgetShown(child) and UIManager:isWidgetShown(lookup)
                and UIManager:isWidgetShown(words), "Preview lost its owners")
            waitForPassage(passage, function()
                UIManager:forceRePaint()
                local area = passage.page_area
                assert(passage.image:getWidth() <= area.w and passage.image:getHeight() <= area.h
                    and passage.dimen.w - (area.x + area.w) == area.x
                    and passage.pager_top - (area.y + area.h) == area.y,
                    "The rendered page must fit inside equal viewport margins")
                local previous, following = passage.previous_button, passage.next_button
                local target = require("kindle_action_layout").target()
                assert(previous.dimen.h >= target and following.dimen.h >= target
                    and previous.dimen.w >= target and following.dimen.w >= target
                    and following.dimen.y >= area.y + area.h + Size.padding.default
                    and following.dimen.y + following.dimen.h + Size.padding.default <= passage.dimen.h,
                    "Page controls need a full touch target and clearance from the image and screen edge")
                Device.screen:shot(output .. "/vocabulary-book-passage.png")
                if not baseline then
                    assert(previewHasHighlight(passage, quote_box), "The saved source is missing its highlight")
                    assert(not previewHasHighlight(passage, other_box), "Preview drew an unrelated book highlight")
                end
                assert(reader.annotation.annotations[annotation_index] == unrelated,
                    "Preview changed a saved highlight in the live reader")
                table.remove(reader.annotation.annotations, annotation_index)
                reader.view.highlight.page_boxes = {}
                local close = passage.close_button.dimen
                local initial_page = passage.page
                local next_page = reader.document:getNextPage(initial_page)
                local nav_right = math.max(previous.dimen.x + previous.dimen.w, following.dimen.x + following.dimen.w)
                assert(close.w >= target and close.h >= target and close.y == following.dimen.y
                    and close.x >= nav_right and close.x + close.w + Size.padding.default <= passage.dimen.w,
                    "The close button should sit beside the pager without overlapping its touch targets")
                local geometry = assert(io.open(output .. "/vocabulary-passage-geometry.tsv", "w"))
                geometry:write("screen_w\tscreen_h\tpage_w\tpage_h\tfooter_top\tbutton_w\tbutton_h\n")
                geometry:write(("%d\t%d\t%d\t%d\t%d\t%d\t%d\n"):format(passage.dimen.w, passage.dimen.h,
                    passage.image:getWidth(), passage.image:getHeight(), passage.pager_top, close.w, close.h))
                geometry:close()
                tapCenter(passage.tap_backward)
                local previous_page = reader.document:getPrevPage(initial_page)
                assert(passage.page == (previous_page == 0 and initial_page or previous_page),
                    "The preview did not respect the start of the book")
                if previous_page > 0 then
                    tapCenter(passage.tap_forward)
                end
                assert(passage.page_label.text == "Page " .. initial_page)
                local tap_setting = G_reader_settings:readSetting("page_turns_disable_tap")
                local swipe_setting = G_reader_settings:readSetting("page_turns_disable_swipe")
                G_reader_settings:saveSetting("page_turns_disable_tap", true)
                G_reader_settings:saveSetting("page_turns_disable_swipe", true)
                tapCenter(following.dimen)
                G_reader_settings:saveSetting("page_turns_disable_tap", tap_setting)
                G_reader_settings:saveSetting("page_turns_disable_swipe", swipe_setting)
                assert(passage.page == next_page, "The next button must work with reading gestures disabled")
                tapCenter(previous.dimen)
                assert(passage.page == initial_page, "The previous arrow must work before the new page has painted")
                tapCenter(following.dimen)
                assert(passage.page == next_page)
                waitForPassage(passage, function()
                    UIManager:forceRePaint()
                    Device.screen:shot(output .. "/vocabulary-book-passage-next.png")
                    assert(passage.page_label.text == "Page " .. next_page)
                    tapCenter(previous.dimen)
                    assert(passage.page == initial_page, "The previous button did not turn back")
                    tapCenter(passage.tap_forward)
                    assert(passage.page == next_page, "The forward tap zone did not turn the page")
                    tapCenter(passage.tap_backward)
                    assert(passage.page == initial_page, "The backward tap zone did not turn back")
                    local function swipe(direction)
                        UIManager:sendEvent(Event:new("Gesture", {
                            ges = "swipe", direction = direction, time = time.now(),
                            pos = Geom:new{ x = math.floor(passage.dimen.w / 2), y = passage.pager_top + 1 },
                        }))
                    end
                    G_reader_settings:saveSetting("page_turns_disable_swipe", true)
                    swipe("west")
                    assert(passage.page == next_page, "Swiping left must turn the preview even over the footer")
                    swipe("east")
                    G_reader_settings:saveSetting("page_turns_disable_swipe", swipe_setting)
                    assert(passage.page == initial_page, "Swiping right did not turn back")
                    for page = initial_page + 1, reader.document:getPageCount() do
                        tapCenter(passage.tap_forward)
                        assert(passage.page == page, "The preview skipped a page before the end of the book")
                    end
                    tapCenter(passage.tap_forward)
                    assert(passage.page == reader.document:getPageCount(), "The preview went past the end of the book")
                    tapCenter(close)
                    assert(UIManager:getTopmostVisibleWidget() == nested_card
                        and not UIManager:isWidgetShown(passage), "Return did not reveal the original card")
                    assert(reader.rolling.xpointer == position and #reader.link.location_stack == history,
                        "Preview moved the original reading position or changed history")
                    assert(reviewState(words).queue == queue and reviewState(words).index == index
                        and reviewState(words).revealed and reviewState(words).stats.total == 1,
                        "Preview changed Review progress")
                    nested_card:onClose()
                    child:onHoldClose()
                    assert(UIManager:getTopmostVisibleWidget() == words)
                    UIManager:forceRePaint()
                    tapCenter(widgetAction(words, "View in book").dimen)
                    local review_passage = assert(words._book_passage)
                    assert(review_passage.close_button)
                    waitForPassage(review_passage, function()
                        UIManager:forceRePaint()
                        Device.screen:shot(output .. "/vocabulary-review-book-passage.png")
                        withUnavailableSource(reader, function()
                            tapCenter(review_passage.next_button.dimen)
                            assert(not review_passage.image and not pendingPageRequest(review_passage)
                                and review_passage.status.text == "This passage is no longer available.",
                                "The open preview kept browsing the replaced book")
                        end, true)
                        tapCenter(review_passage.close_button.dimen)
                        assert(UIManager:getTopmostVisibleWidget() == words and reviewState(words).queue == queue
                            and reviewState(words).index == index and reviewState(words).revealed
                            and reviewState(words).stats.total == 1 and reader.rolling.xpointer == position,
                            "Return did not restore the revealed review card")
                        assert(not pcall(widgetAction, words, "View in book"),
                            "Review kept the source action after a replacement was detected")
                        UIManager:forceRePaint()
                        Device.screen:shot(output .. "/vocabulary-review-after-passage.png")
                        words:onClose()

                        openReviewLookup(function(review, current_lookup, current_card)
                            deleteCard(current_card)
                            local confirmation = UIManager:getTopmostVisibleWidget()
                            assert(confirmation.text == "Delete this Vocabulary card?")
                            confirmation.ok_callback()
                            assert(not vocabularyRow("Reader") and not UIManager:isWidgetShown(confirmation)
                                and UIManager:getTopmostVisibleWidget() == current_lookup
                                and current_lookup.button_table:getButtonById("vocabulary").text == "Add to Vocabulary"
                                and not current_lookup._vocabulary_saved,
                                "Deleting a card did not update the lookup it was opened from")
                            assert(reviewState(review).stats.total == 1 and reviewState(review).stats.correct == 1,
                                "Deleting the current card reset the review session")
                            current_lookup:onClose()
                            review:onClose()
                            if baseline then
                                finish(true)
                            else
                                checkPreviewRanges(reader, source_data, quote_box, other_box, unrelated, finish)
                            end
                        end)
                    end, finish)
                end, finish)
            end, finish)
        end, finish)
    end)
end

local function checkAmbiguousBookAliases(reader, notes)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    db:exec([[
        INSERT INTO title (name) VALUES ('Second matching group fixture');
        INSERT INTO vocabulary (word, title_id, create_time, due_time, source)
            SELECT 'Second source fixture', t.id, v.create_time, v.due_time, v.source
            FROM vocabulary v JOIN title t ON t.name = 'Second matching group fixture'
            WHERE v.word = 'person';
    ]])
    local canonical = notes.getBookTitle(reader)
    local add = assert(notes.getCard("person"))
    add.id, add.word, add.book_title = nil, "Ambiguous source fixture", canonical
    assert(notes.addWord(add))
    assert(vocabularyRow(add.word)[2] == canonical and vocabularyRow("person")[2] == "Renamed source",
        "Adding a card preferred an arbitrary group among matching sources")
    db:exec([[DELETE FROM vocabulary WHERE word IN ('Ambiguous source fixture', 'Second source fixture');
        DELETE FROM title WHERE id NOT IN (SELECT title_id FROM vocabulary WHERE title_id IS NOT NULL);]])
    db:close()
end

local function checkSecondBookTitle(reader, finish, saved_definition, output)
    local path = reader.document.file .. "-same-title.txt"
    local file = assert(io.open(path, "w"))
    file:write("Reader and Choice appear by and large in this different book.\n")
    file:close()
    local title, authors = reader.doc_props.title, reader.doc_props.authors
    reader:switchDocument(path, true, function(second)
        local ok, err = xpcall(function()
            second.doc_props.title, second.doc_props.authors = title, authors
            local canonical = title .. " - " .. authors
            local document = second.document
            local start = document:getXPointer()
            local last = document:getNextVisibleWordEnd(start)
            local function lookupInBook(word)
                second.highlight.selected_text = { text = word, pos0 = start, pos1 = last }
                second.dictionary:onLookupWord(word, true, nil, second.highlight)
            end
            if saved_definition then
                second.doc_props.title = "Another book"
                second.dictionary:onLookupWord("reader", true)
                waitForLookup(second, nil, function(popup)
                    for index, result in ipairs(popup.results) do
                        if result.word == "reader" then
                            popup:changeDictionary(index)
                            break
                        end
                    end
                    assert(popup.lookupword == "reader", "The dictionary fixture did not return the lowercase headword")
                    local action = assert(popup.button_table:getButtonById("vocabulary"))
                    assert(action.text == "Add to Vocabulary" and popup._vocabulary_saved,
                        "Another book and a lowercase headword hid the existing card")
                    openDictionaryCard(popup)
                    local card = UIManager:getTopmostVisibleWidget()
                    assert(card.title == "Reader" and card.text:find(saved_definition, 1, true)
                        and not vocabularyRow("reader"), "Opening another spelling did not reuse the original card")
                    local notes = assert(package.loaded.vocab_notes)
                    local selection = { text = "Reader", pos0 = start, pos1 = last }
                    local unicode = notes.capture("Слово", "Unicode definition", second, selection)
                    assert(notes.addWord(unicode) and notes.hasWord("СЛОВО"))
                    assert(notes.addWord(notes.capture("СЛОВО", "Another definition", second, selection)))
                    assert(notes.getCard("СЛОВО").note == "Another definition"
                        and notes.getCard("Слово").note == unicode.note)
                    UIManager:forceRePaint()
                    deleteCard(card)
                    local confirmation = UIManager:getTopmostVisibleWidget()
                    confirmation.ok_callback()
                    assert(not vocabularyRow("Reader") and action.text == "Add to Vocabulary",
                        "Deleting via a different spelling did not remove the original card")
                    popup:onClose()
                    local expression = "by and large"
                    lookupInBook(expression)
                    waitForLookup(second, popup, function(found)
                        assert(found.lookupword == expression and found.results[found.dict_index].is_html)
                        local vocabulary = assert(found.button_table:getButtonById("vocabulary"))
                        assert(vocabulary.text == "Add to Vocabulary")
                        vocabulary.callback()
                        local saved = assert(notes.getCard("BY AND LARGE"))
                        assert(saved.word == expression and saved.note == "Mostly & generally.\nOn the whole."
                            and not notes.hasWord("by"), "Dictionary did not save the whole HTML expression as readable text")
                        openDictionaryCard(found)
                        local expression_card = UIManager:getTopmostVisibleWidget()
                        assert(expression_card.title == expression)
                        UIManager:forceRePaint()
                        Device.screen:shot(output .. "/dictionary-expression-card.png")
                        UIManager:close(expression_card)
                        found:onClose()
                        local unmatched = "Qzxvjkq"
                        second.dictionary:onLookupWord(unmatched, true)
                        waitForLookup(second, found, function(missing)
                            assert(missing.results[missing.dict_index].no_result)
                            local button = assert(missing.button_table:getButtonById("vocabulary"))
                            button.callback()
                            assert(not notes.hasWord(unmatched), "Dictionary saved a placeholder as an article")
                            missing:onClose()
                            if baseline then finish(true); return end
                            second.dictionary:onLookupWord("Choice", true)
                            waitForLookup(second, missing, function(multiple)
                                assert(#multiple.results == 2, "The editing fixture must have two results")
                                checkDictionaryEditing(multiple, output)
                                multiple:onClose()
                                finish(true)
                            end, finish)
                        end, finish)
                    end, finish)
                end, finish)
                return
            end
            local function addWord(word, expected_title, done)
                local previous = second.dictionary.dict_window
                lookupInBook(word)
                waitForLookup(second, previous, function(popup)
                    local action = assert(popup.button_table:getButtonById("vocabulary"))
                    assert(popup.lookupword == word and action.text == "Add to Vocabulary")
                    action.callback()
                    local saved = assert(vocabularyRow(word))
                    assert(saved[2] == expected_title and saved[7], "Unexpected source group: " .. tostring(saved[2]))
                    popup:onClose()
                    done()
                end, finish)
            end
            addWord("Reader", canonical, function()
                assert(vocabularyRow("person")[2] == "Renamed source", "Same metadata merged different books into one renamed group")
                local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
                db:exec([[UPDATE title SET name = 'Legacy source fixture'
                    WHERE id = (SELECT title_id FROM vocabulary WHERE word = 'Reader');]])
                db:close()
                addWord("Choice", "Legacy source fixture", function()
                    assert(vocabularyRow("Reader")[2] == "Legacy source fixture"
                        and vocabularyRow("Choice")[2] == "Legacy source fixture",
                        "Adding a word did not reuse the verified book group")
                    finish(true)
                end)
            end)
        end, debug.traceback)
        if not ok then finish(false, err) end
    end)
end

local function checkVocabularyBootstrap(widget, output)
    local class = getmetatable(widget)
    local plugin = widget.vocabbuilder
    widget:onClose()
    local probe = class:new{ title = widget.title, vocabbuilder = plugin, ui = widget.ui }
    plugin.widget = probe
    local function showProbe()
        if plugin.showVocabularyWidget then
            plugin:showVocabularyWidget(probe)
        else
            UIManager:show(probe) -- legacy distribution
        end
    end
    local original = {}
    for key, value in pairs(probe) do original[key] = value end
    local gestures, swipe = probe.ges_events, probe.ges_events.Swipe
    local key_events = probe.key_events
    local close, back = key_events.Close, key_events.Back
    local footer = probe.refreshFooter
    local calls = 0
    probe.refreshFooter = function(self)
        calls = calls + 1
        footer(self)
        error("WORD_FOOTER_INJECTED_FAILURE")
    end
    showProbe()
    local restored = not probe._anki_patched and probe.key_events == key_events
        and key_events.Close == close and key_events.Back == back
    for _, key in ipairs({1, "dimen", "title_bar", "page_info", "main_content", "footer_left",
        "width_widget", "item_width", "covers_fullscreen"}) do
        restored = restored and probe[key] == original[key]
    end
    local metrics = assert(io.open(output .. "/vocabulary-bootstrap.tsv", "w"))
    metrics:write("stage\tfooter_calls\trestored\tvisible\n")
    metrics:write(("failure\t%d\t%s\t%s\n"):format(calls, tostring(restored),
        tostring(UIManager:getTopmostVisibleWidget() == probe)))
    metrics:close()
    assert(calls == 1 and restored and UIManager:getTopmostVisibleWidget() == probe,
        "WORD_WINDOW_LEFT_PARTIALLY_PATCHED")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-bootstrap-native.png")
    UIManager:close(probe)
    probe.refreshFooter = function(self)
        calls = calls + 1
        return footer(self)
    end
    showProbe()
    assert(calls == 2 and probe._anki_patched and probe._view_mode == "list"
        and UIManager:getTopmostVisibleWidget() == probe, "Vocabulary did not patch the same window on retry")
    assert(probe.ges_events ~= gestures and gestures.Swipe == swipe and probe.ges_events.Swipe ~= swipe,
        "Binding Vocabulary mutated the original swipe map")
    probe.refreshFooter = original.refreshFooter
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-bootstrap-retry.png")
    metrics = assert(io.open(output .. "/vocabulary-bootstrap.tsv", "a"))
    metrics:write(("retry\t%d\t%s\t%s\n"):format(calls, tostring(probe._anki_patched),
        tostring(UIManager:getTopmostVisibleWidget() == probe)))
    metrics:close()
    return probe
end

local function checkVocabularyMenu(reader, output, exact_boundary)
    local db_path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
    local db = SQ3.open(db_path)
    db:exec([[
        UPDATE vocabulary SET due_time = 0 WHERE word = 'Reader';
        INSERT INTO title (name) VALUES ('Incomplete book');
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
            SELECT 'Incomplete definition', title_id, 10, 0, '   ', source FROM vocabulary WHERE word = 'Reader';
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
            SELECT 'Incomplete source', id, 11, 0, 'Has a definition', NULL
            FROM title WHERE name = 'Incomplete book';
    ]])
    local source_without_position = require("json").decode(assert(vocabularyRow("Reader")[7]))
    source_without_position[3] = 0
    local encoded = require("json").encode(source_without_position)
    local insert = db:prepare([[
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
        SELECT 'Invalid source position', id, 12, 0, 'Has a definition', ?
        FROM title WHERE name = 'Incomplete book'
    ]])
    insert:bind(encoded):step()
    insert:close()
    db:close()
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    local widget = UIManager:getTopmostVisibleWidget()
    assert(widget._view_mode == "list" and widget._list_pages == 1, "Expected a one-page Vocabulary List")
    local function listFooter()
        UIManager:forceRePaint()
        local actions = widget.layout[#widget.layout]
        if widget._list_pages == 1 then return actions end
        local content = widget.main_content
        local divider = content[#content - 2]
        local nav = content[#content - 1][1]
        local size = require("ui/size")
        assert(divider.dimen.h == size.padding.default and divider[1].dimen.h == size.line.medium
            and divider[1].dimen.w == widget.item_width,
            "Words should separate its action dock from pagination within the existing gap")
        assert(nav[1].dimen.y >= actions[1].dimen.y + actions[1].dimen.h + divider.dimen.h,
            "The Words divider should fit between actions and pagination")
        return nav
    end
    assert(widget.title_bar.title_widget.text == "Words (1)" and widget.title_bar.align == "left",
        "The title should show the list count with Dictionary alignment")
    local initial_footer = listFooter()
    Device.screen:shot(output .. "/vocabulary-list.png")
    local hamburger = widget.title_bar.left_button
    local trigger = hamburger.dimen
    local minimum = math.ceil(9.6 * (Device.display_dpi or Device.screen:getDPI()) / 25.4)
    assert(trigger.w >= minimum and trigger.h >= minimum, "Vocabulary menu trigger is smaller than 9.6 mm")
    local close = widget.title_bar.right_button.dimen
    assert(close.w >= minimum and close.h >= minimum, "Vocabulary close trigger is smaller than 9.6 mm")
    local function openMenu()
        tap(trigger.x + hamburger.padding_left + math.floor(hamburger.width / 2),
            trigger.y + hamburger.padding_top + math.floor(hamburger.height / 2))
        UIManager:forceRePaint()
        return assert(widget._actions_menu)
    end
    local menu = openMenu()
    local area = menu.movable.dimen
    local button = assert(menu.buttontable:getButtonById("cloud_sync"), "Vocabulary List has no Cloud sync action")
    assertOnScreen(area)
    local icon = hamburger.image.dimen
    assert(not menu.title and area.x == icon.x and area.y == icon.y + icon.h and area.w < widget._float_w / 2
        and not next(menu.movable.ges_events), "Vocabulary menu should remain attached to its titlebar button")
    for _, row in ipairs(menu.buttontable.buttons_layout) do
        assert(#row == 1 and row[1].align == "left" and row[1].dimen.h >= minimum
            and not row[1].did_truncation_tweaks, "Vocabulary menu items must fit at normal size")
    end
    local metrics = assert(io.open(output .. "/vocabulary-menu-anchor.tsv", "w"))
    metrics:write("box\tx\ty\tw\th\n")
    for _, item in ipairs({ { "trigger", trigger }, { "close", close }, { "menu", area } }) do
        local box = item[2]
        metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", item[1], box.x, box.y, box.w, box.h))
    end
    metrics:close()
    Device.screen:shot(output .. "/vocabulary-menu.png")
    tap(close.x + math.floor(close.w / 2), close.y + math.floor(close.h / 2))
    assert(not UIManager:isWidgetShown(menu) and UIManager:getTopmostVisibleWidget() == widget,
        "An outside tap passed through to the Vocabulary close button")
    menu = openMenu()
    button = assert(menu:getButtonById("cloud_sync"))
    tapVocabularyMenuAction(output, "cloud-settings", button)
    local cloud = UIManager:getTopmostVisibleWidget()
    assert(not UIManager:isWidgetShown(menu) and not widget._actions_menu and cloud.title == "Cloud sync settings",
        "Cloud sync settings did not replace the Vocabulary menu")
    local sync = require("apps/cloudstorage/syncservice")
    local base_sync = sync.sync
    sync.sync = function() error("Opening or cancelling cloud setup must not synchronize") end
    local ok, err = pcall(function()
        local before = assert(vocabularyRow("Reader"))
        assert(#cloud.item_table == 1 and cloud.item_table[1].text == "Add service")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/vocabulary-cloud-settings.png")
        tapCenter(cloud.item_group[1].dimen)
        local storage = UIManager:getTopmostVisibleWidget()
        assert(storage ~= cloud and storage.title == "Cloud storage")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/vocabulary-cloud-add-service.png")
        local providers = {
            { name = "Dropbox", title = "Dropbox cloud storage", module = "apps/cloudstorage/dropbox" },
            { name = "WebDAV", title = "Add WebDAV account", module = "apps/cloudstorage/webdav" },
        }
        for index, provider in ipairs(providers) do
            tapCenter(storage.title_bar.left_button.dimen)
            local picker = UIManager:getTopmostVisibleWidget()
            local rows = picker.buttontable.buttons_layout
            assert(picker.title == "Add new cloud storage" and #rows == #providers
                and #rows[index] == 1 and rows[index][1].text == provider.name,
                "Vocabulary sync offered an unsupported provider")
            UIManager:forceRePaint()
            if index == 1 then Device.screen:shot(output .. "/vocabulary-cloud-providers.png") end
            assertOnScreen(rows[index][1].dimen)
            tapCenter(rows[index][1].dimen)
            local account = assert(require(provider.module).settings_dialog)
            assert(account.title == provider.title and UIManager:isWidgetShown(account))
            UIManager:forceRePaint()
            if Device.screen:getWidth() > Device.screen:getHeight() then
                assert(not account:isKeyboardVisible(), "The keyboard hides account actions in landscape")
                tapCenter(account.input_fields[1].dimen)
                assert(account:isKeyboardVisible(), "Tapping a field must still open the keyboard")
                UIManager:forceRePaint()
                tapCenter(account.title_bar.dimen)
                assert(not account:isKeyboardVisible(), "Tapping the title should hide the keyboard")
                UIManager:forceRePaint()
            end
            local cancel = assert(account.button_table:getButtonById("close"))
            assertOnScreen(cancel.dimen)
            Device.screen:shot(output .. "/vocabulary-cloud-account-" .. index .. ".png")
            tapCenter(cancel.dimen)
            assert(UIManager:getTopmostVisibleWidget() == storage and #storage.item_table == 0,
                "Cancelling " .. provider.name .. " should leave cloud storage unconfigured")
            UIManager:forceRePaint()
        end
        tapCenter(storage.title_bar.right_button.dimen)
        assert(not UIManager:isWidgetShown(storage) and UIManager:getTopmostVisibleWidget() == cloud
            and #cloud.item_table == 1 and cloud.item_table[1].text == "Add service",
            "Leaving the service list should return to the same unconfigured Cloud sync settings")
        UIManager:forceRePaint()
        tapCenter(cloud.title_bar.right_button.dimen)
        assert(UIManager:getTopmostVisibleWidget() == widget
            and not G_reader_settings:readSetting("vocabulary_builder", {}).server
            and vocabularyRow("Reader")[9] == before[9],
            "Cancelling cloud setup changed the account or the saved card")
    end)
    sync.sync = base_sync
    assert(ok, err)
    UIManager:forceRePaint()
    local select_all = openMenu().buttontable.buttons_layout[3][1]
    assert(select_all.text == "Select all")
    tapVocabularyMenuAction(output, "select-all", select_all)
    assert(not widget._actions_menu and widget._list_selected[widget._list_items[1].id])
    tapCenter(widgetAction(widget, "Clear selection").dimen)

    local reset = openMenu().buttontable.buttons_layout[4][1]
    assert(reset.text == "Reset all progress")
    -- On a compact screen the menu and confirmation can occupy separate regions.
    tapVocabularyMenuAction(output, "reset-progress", reset, 2)
    local confirm = UIManager:getTopmostVisibleWidget()
    assert(not widget._actions_menu and confirm.text == "Reset progress of all words?")
    confirm:onClose()
    local start = widgetAction(widget, "Start review")
    assert(start.dimen.w == widget.item_width and start.dimen.h >= minimum
        and start.frame.bordersize == 0 and start.frame.background == Blitbuffer.COLOR_WHITE and start.text_font_bold
        and start.detail == "1 card due" and not start.did_truncation_tweaks,
        "Words must present a full-width review action with a separate due count")
    start.callback()
    assert(widget._view_mode == "card" and reviewState(widget).queue, "Vocabulary did not enter Review")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-front.png")
    local answer = widgetAction(widget, "Show answer")
    local quote = widget.review_quote_widget
    assert(quote[1].text:find("【Reader】", 1, true) and not quote[1].line_with_ellipsis,
        "A short source excerpt should be complete and highlight the captured selection")
    local source_button = widgetAction(widget, "View in book")
    assert(source_button.dimen.h >= minimum and source_button.frame.background == quote.background
        and source_button.dimen.x == quote.dimen.x + quote.dimen.w
        and source_button.dimen.y < quote.dimen.y + quote.dimen.h
        and source_button.dimen.y + source_button.dimen.h > quote.dimen.y
        and answer.frame.bordersize == 0
        and answer.dimen.y + answer.dimen.h + Size.padding.default == widget[1][1].dimen.y
            + widget[1][1].dimen.h - Size.border.window,
        "Review should put the source arrow next to the quote and anchor Show answer in the footer")
    withUnavailableSource(reader, function()
        local queue, item = reviewState(widget).queue, reviewState(widget).item
        tapCenter(quote.dimen)
        dismissNotification("This passage is no longer available.")
        assert(UIManager:getTopmostVisibleWidget() == widget and not widget._book_passage
            and not source_button.enabled and reviewState(widget).queue == queue and reviewState(widget).item == item)
    end)
    widget:handleEvent(Event:new("Back"))
    widgetAction(widget, "Start review").callback()
    assert(#reviewState(widget).queue == 1 and reviewState(widget).item.word == "Reader")
    widgetAction(widget, "Show answer").callback()
    assert(reviewState(widget).revealed and widgetAction(widget, "Again") and widgetAction(widget, "Remembered")
        and not pcall(widgetAction, widget, "Skip") and not pcall(widgetAction, widget, "Add definition"))
    UIManager:forceRePaint()
    quote = widget.review_quote_widget
    assert(quote[1].text:find("【Reader】", 1, true) and not quote[1].line_with_ellipsis
        and quote.dimen.y + quote.dimen.h <= widget.review_answer_widget.dimen.y,
        "The complete short quote should stay above the revealed definition")
    Device.screen:shot(output .. "/vocabulary-review-short-answer.png")
    widget:handleEvent(Event:new("Back"))
    local notes = require("vocab_notes")
    assert(vocabularyRow("Incomplete definition") and vocabularyRow("Incomplete source")
        and not notes.hasWord("Incomplete definition") and not notes.hasWord("Incomplete source"))
    assert(not require("vocab_card")("Incomplete source", widget, reader))
    local current = assert(notes.getCard("Reader"))
    local raw = assert(vocabularyRow("Incomplete definition"))
    assert(not notes.addWord({ word = "Incomplete definition", note = "Lost source" }))
    assert(not notes.addWord({ word = "New incomplete", note = "Definition", source = "{broken source" }))
    assert(not notes.addWord({ word = "New incomplete", note = "   ", source = current.source }))
    assert(not notes.hasWord("Invalid source position"))
    assert(not notes.addWord({ word = "New incomplete", note = "Definition", source = encoded }))
    assert(not vocabularyRow("New incomplete"))
    assert(notes.addWord({ word = "incomplete definition", note = "New complete definition",
        source = current.source, book_title = current.book_title }))
    local legacy = assert(vocabularyRow("Incomplete definition"))
    local added = assert(vocabularyRow("incomplete definition"))
    assert(added[3] == "New complete definition" and notes.getCardById(raw[10]) == false
        and legacy[8] == raw[8] and legacy[9] == raw[9],
        "Saving a complete definition changed the legacy row or its schedule")
    db = SQ3.open(db_path)
    db:exec("DELETE FROM vocabulary WHERE word IN ('Incomplete definition', 'incomplete definition')")
    db:close()
    widget:reloadItems()

    withUnavailableSource(reader, function()
        assert(require("vocab_card")("Reader", widget, reader))
        local card = UIManager:getTopmostVisibleWidget()
        assert(not card.source_action and card.quote:find("【Reader】", 1, true),
            "An absent book should retain its saved quote and omit View in book")
        card:onClose()
        widgetAction(widget, "Start review").callback()
        assert(#widget.layout == 1 and widget.review_quote_widget[1].text:find("【Reader】", 1, true),
            "Review offered navigation for a missing book")
        widget:handleEvent(Event:new("Back"))
    end)

    assert(require("vocab_card")("Reader", widget, reader))
    local card = UIManager:getTopmostVisibleWidget()
    local view = viewerAction(card, "View in book")
    UIManager:forceRePaint()
    card.movable:_moveBy(0, 20, true)
    UIManager:forceRePaint()
    local card_y = card.movable.dimen.y
    withUnavailableSource(reader, function()
        view.callback()
        dismissNotification("This passage is no longer available.")
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == card and not view.enabled and view.hidden
            and card.movable.dimen.y == card_y and card.quote:find("【Reader】", 1, true),
            "A replacement at the saved path should hide the action and leave the quote in place")
    end, true)
    card:onClose()

    widgetAction(widget, "Start review").callback()
    local original_location = reader.rolling.xpointer
    local reviewed = vocabularyRow("Reader")
    local queue = reviewState(widget).queue
    widgetAction(widget, "View in book")
    tapCenter(widget.review_quote_widget.dimen)
    local passage = assert(widget._book_passage)
    assert(UIManager:getTopmostVisibleWidget() == passage
        and UIManager:isWidgetShown(widget), "Preview closed Review")
    passage:handleEvent(Event:new("Back"))
    assert(UIManager:getTopmostVisibleWidget() == widget and reviewState(widget).queue == queue
        and reviewState(widget).index == 1 and not reviewState(widget).revealed and not widget._book_passage
        and reader.rolling.xpointer == original_location and vocabularyRow("Reader")[9] == reviewed[9],
        "Closing an unfinished preview changed the review or reading position")
    widget:handleEvent(Event:new("Back"))

    local search_button = widgetAction(widget, "Search words")
    local filter_button = widgetAction(widget, "Filter books")
    local search, filter = search_button.dimen, filter_button.dimen
    assert(search_button.bordersize == 0 and filter_button.bordersize == 0
        and filter.x - search.x - search.w == Size.line.medium
        and search.w >= minimum and search.h >= minimum and filter.w >= minimum and filter.h >= minimum
        and not search_button.did_truncation_tweaks and not filter_button.did_truncation_tweaks,
        "The word tools should share an aligned bar with separate touch targets")
    local controls = assert(io.open(output .. "/vocabulary-word-actions.tsv", "w"))
    controls:write("label\tx\ty\tw\th\n")
    for _, button in ipairs({ search_button, filter_button, start, answer }) do
        local box = button.dimen
        controls:write(("%s\t%d\t%d\t%d\t%d\n"):format(button.text, box.x, box.y, box.w, box.h))
    end
    controls:close()
    local heading = widget.title_bar
    for _, button in ipairs({ heading.left_button, heading.right_button }) do
        assert(button.dimen:notIntersectWith(search) and button.dimen:notIntersectWith(filter),
            "Title hit target overlaps Vocabulary toolbar")
    end
    tap(search.x + Size.padding.button, search.y + 1)
    local search_dialog = assert(vocabularyInputDialog("Search words"))
    assert(search_dialog:onCloseDialog(), "Could not close the Vocabulary search dialog")
    UIManager:forceRePaint()
    tap(filter.x + filter.w - Size.padding.button, filter.y + 1)
    local books = UIManager:getTopmostVisibleWidget()
    assert(books.title == "Filter words from books")
    UIManager:forceRePaint()
    local row = assert(books.main_content[2][1].dimen)
    local function openBookActions()
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "hold", pos = Geom:new{ x = row.x + math.floor(row.w / 2), y = row.y + math.floor(row.h / 2) },
            time = time.now(),
        }))
        UIManager:forceRePaint()
        return UIManager:getTopmostVisibleWidget()
    end
    local book_actions = openBookActions()
    assert(book_actions ~= books and not book_actions.covers_fullscreen and book_actions.getButtonById,
        "The book row opened a centered modal instead of an attached actions menu")
    local bounds = book_actions:getContentSize()
    assertOnScreen(bounds)
    assert(bounds.y >= row.y + row.h or bounds.y + bounds.h <= row.y,
        "Book actions hid their own row")
    assert(book_actions:getButtonById("select_only") and not book_actions:getButtonById("back"))
    local book_metrics = assert(io.open(output .. "/vocabulary-book-menu-anchor.tsv", "w"))
    book_metrics:write("box\tx\ty\tw\th\n")
    for _, item in ipairs({ { "book row", row }, { "popup", bounds } }) do
        local box = item[2]
        book_metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", item[1], box.x, box.y, box.w, box.h))
    end
    book_metrics:close()
    Device.screen:shot(output .. "/vocabulary-book-menu.png")
    tap(0, 0)
    assert(not UIManager:isWidgetShown(book_actions) and UIManager:getTopmostVisibleWidget() == books)
    local function tapBookAction(id, checked)
        local actions = openBookActions()
        local box = assert(actions:getButtonById(id)).dimen
        tap(box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2))
        assert(not UIManager:isWidgetShown(actions) and UIManager:getTopmostVisibleWidget() == books,
            "Book action did not return to the same book page")
        assert(books.main_content[2].item.checked_func() == checked, "Book action did not update its row")
    end
    tapBookAction("deselect_page", false)
    tapBookAction("select_only", true)
    tapBookAction("deselect_page", false)
    tapBookAction("select_page", true)
    book_actions = openBookActions()
    UIManager:close(widget)
    assert(not UIManager:isWidgetShown(books) and not UIManager:isWidgetShown(book_actions),
        "The book menu or book filter outlived Vocabulary")
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    widget = UIManager:getTopmostVisibleWidget()
    assert(widget._view_mode == "list")

    db = SQ3.open(db_path)
    local answer = ("A long complete definition.\n"):rep(150) .. "The final sentence."
    local update = db:prepare("UPDATE vocabulary SET note = ? WHERE word = 'Reader'")
    update:bind(answer):step()
    update:close()
    db:close()
    widget:reloadItems()
    assert(widget._list_items[1].note == nil and widget._list_items[1].source == nil,
        "Words loaded the full definition or source into its list rows")
    UIManager:forceRePaint()
    local first_row = widget.main_content[2][1][1]
    local check = first_row[1].dimen
    local row_text = first_row[2][1][1]
    assert(row_text[1].text == "Reader" and row_text[3][1].text == widget._list_items[1].book_title,
        "Words should show the book below its headword")
    local x = check.x + widget.item_width - Size.padding.default - 1
    local y = check.y + math.floor(check.h / 2)
    -- The SDL profile has a D-pad. Paperwhite only uses the touch actions.
    local has_dpad = Device.hasDPad
    Device.hasDPad = function() return false end
    local touch_ok, touch_err = xpcall(function()
        tap(x, y)
        local touch_card = UIManager:getTopmostVisibleWidget()
        assert(touch_card.title == "Reader" and touch_card.text:find(answer, 1, true))
        assert(touch_card.button_table.layout == nil)
        UIManager:forceRePaint()
        tapCenter(touch_card.source_quote.dimen)
        local passage = assert(touch_card._book_passage, "The quote should open the book directly on a touch device")
        assert(UIManager:getTopmostVisibleWidget() == passage)
        passage:handleEvent(Event:new("Back"))
        assert(UIManager:getTopmostVisibleWidget() == touch_card)
        UIManager:close(touch_card)
        assert(UIManager:getTopmostVisibleWidget() == widget)
    end, debug.traceback)
    Device.hasDPad = has_dpad
    assert(touch_ok, touch_err)

    UIManager:forceRePaint()
    tap(x, y)
    local card = UIManager:getTopmostVisibleWidget()
    assert(card.title == "Reader" and card.text:find(answer, 1, true),
        "The far edge of the Words row did not open the complete definition")
    if Device:hasDPad() then
        assert(card.button_table.layout[2][1] == card.source_action, "The quote lost its D-pad focus")
    end
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-card-details.png")
    local details_actions = {}
    for _, row in ipairs(card.button_table.buttons_layout) do
        for _, command in ipairs(row) do
            if command.text then details_actions[command.text] = command end
        end
    end
    assert(details_actions["Edit definition"].text_font_bold
        and card.source_action.frame.background ~= details_actions["Edit definition"].frame.background
        and not details_actions.Delete and not details_actions.Back)
    assert(card.schedule_widget.text == "Due now")
    assert(card.titlebar.labels[3] and card.schedule_widget == card.titlebar.labels[3][1]
        and card.titlebar.right_button.dimen.h >= minimum, "Card schedule or close control is hard to reach")
    local text_menu_trigger = card.titlebar.left_button
    local icon = text_menu_trigger.image.dimen
    local function openFormatMenu()
        UIManager:forceRePaint()
        local trigger = card.titlebar.left_button
        local box = trigger.dimen
        tap(box.x + trigger.padding_left + math.floor(trigger.width / 2),
            box.y + trigger.padding_top + math.floor(trigger.height / 2))
        UIManager:forceRePaint()
        return UIManager:getTopmostVisibleWidget()
    end
    local text_menu = openFormatMenu()
    assert(text_menu ~= card and not next(text_menu.movable.ges_events)
        and text_menu:getContentSize().y == icon.y + icon.h, "Text settings detached from the title-bar icon")
    for _, row in ipairs(text_menu.buttontable.buttons_layout) do
        local action = row[1]
        assert(action.dimen.h >= minimum and not action.text_font_bold and not action.did_truncation_tweaks,
            "Text settings menu has a small or truncated action")
    end
    Device.screen:shot(output .. "/vocabulary-card-format-menu.png")
    UIManager:close(card)
    assert(not UIManager:isWidgetShown(text_menu) and not widget._vocab_card,
        "Words kept the closed definition or its format menu")
    tap(x, y)
    card = UIManager:getTopmostVisibleWidget()
    text_menu = openFormatMenu()
    local font_box = assert(text_menu:getButtonById("font_size")).dimen
    tap(font_box.x + math.floor(font_box.w / 2), font_box.y + math.floor(font_box.h / 2))
    local font_editor = UIManager:getTopmostVisibleWidget()
    assert(getmetatable(font_editor) == require("ui/widget/spinwidget") and not UIManager:isWidgetShown(text_menu),
        "Font size did not replace the format menu with its editor")
    UIManager:close(card)
    assert(not UIManager:isWidgetShown(font_editor), "Font size editor outlived its text viewer")
    tap(x, y)
    card = UIManager:getTopmostVisibleWidget()
    viewerAction(card, "View in book").callback()
    local passage = assert(card._book_passage)
    UIManager:close(widget)
    assert(not UIManager:isWidgetShown(card) and not UIManager:isWidgetShown(passage),
        "Vocabulary closed while its card or book preview stayed open")
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    widget = UIManager:getTopmostVisibleWidget()
    assert(widget._view_mode == "list")

    db = SQ3.open(db_path)
    local seed_count = widget._list_items_per_page + 1 - #widget._list_items
    local seed = db:prepare([[
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
            SELECT ?, title_id, ?, ?, 'Pagination definition', source FROM vocabulary WHERE word = 'Reader'
    ]])
    local now = os.time()
    db:exec("UPDATE vocabulary SET due_time = " .. (now + 3600) .. " WHERE word = 'Reader'")
    for i = 1, seed_count do
        seed:bind("Pagination fixture " .. i, now + i, now + 3600):step()
        seed:clearbind():reset()
    end
    seed:close()
    db:close()
    widget:reloadItems()
    assert(widget._list_pages == 2 and widget._list_page == 1, "Expected two fixture pages")
    local first = listFooter()
    Device.screen:shot(output .. "/vocabulary-list-first.png")

    local function swipe(direction)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = direction, time = time.now(),
            pos = Geom:new{ x = widget.dimen.x + 10, y = widget.dimen.y + 10 },
        }))
    end
    swipe("east")
    assert(widget._list_page == 2, "Previous-page swipe did not wrap to the last page")
    local last = listFooter()
    Device.screen:shot(output .. "/vocabulary-list-last.png")
    local geometry = assert(io.open(output .. "/vocabulary-pagination.tsv", "w"))
    geometry:write("state\tbutton\tx\ty\tw\th\tenabled\trow_height\titems_per_page\n")
    local ppi = Device.screen:getDPI()
    local adequate_target_sizes = true
    for _, state in ipairs({ { "first", first }, { "last", last } }) do
        for index, control in ipairs(state[2]) do
            local box = control.dimen
            assertOnScreen(box)
            geometry:write(("%s\t%d\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n")
                :format(state[1], index, box.x, box.y, box.w, box.h, tostring(control.enabled),
                    widget._list_row_height, widget._list_items_per_page))
            if control.enabled then
                adequate_target_sizes = adequate_target_sizes and math.min(box.w, box.h) * 25.4 / ppi >= 9.6
            end
        end
    end
    geometry:close()
    local function tapNavEdge(button, x_offset)
        local box = button.dimen
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "tap", time = time.now(),
            pos = Geom:new{ x = box.x + x_offset, y = box.y + 1 },
        }))
    end
    tapNavEdge(last[4], last[4].dimen.w - 2)
    assert(widget._list_page == 1, "Next-page button did not wrap to the first page")
    tapNavEdge(listFooter()[5], 1)
    assert(widget._list_page == 2, "Last-page button did not respond near its edge")
    tapNavEdge(listFooter()[1], 1)
    assert(widget._list_page == 1, "First-page button did not respond near its edge")
    swipe("west")
    assert(widget._list_page == 2, "Next-page swipe did not reach the last page")

    local word = widget._list_items[#widget._list_items].word
    local samples = assert(io.open(output .. "/vocabulary-list-input.tsv", "w"))
    samples:write("gesture\tzone\tx\ty\tresult\n")
    local function rowInput(kind, zone, expected)
        UIManager:forceRePaint()
        local content = widget.main_content[2][1][1]
        local check, text = content[1].dimen, content[2].dimen
        assert(check.x + check.w == text.x and check.y == text.y and check.h == text.h,
            "The Words row has a gap or overlapping touch zones")
        local x = zone == "checkbox" and text.x - 1 or text.x + (exact_boundary and 0 or 1)
        local y = text.y + math.floor(text.h / 2)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = kind, pos = Geom:new{ x = x, y = y }, time = time.now(),
        }))
        local active = UIManager:getTopmostVisibleWidget()
        local result = active == widget and (widget._list_selected[widget._list_items[#widget._list_items].id or word] and "selected" or "unselected")
            or active.title == word and "card" or "unexpected window"
        samples:write(("%s\t%s\t%d\t%d\t%s\n"):format(kind, zone, x, y, result))
        samples:flush()
        if exact_boundary and kind == "tap" and zone == "text" and result == "selected" then
            error("WORDS_BOUNDARY_TAP_SELECTED_CHECKBOX")
        end
        assert(result == expected, ("Wrong action at the Words row boundary: %s %s produced %s")
            :format(kind, zone, result))
        if result == "card" then
            UIManager:close(active)
            assert(UIManager:getTopmostVisibleWidget() == widget and not next(widget._list_selected))
        end
    end
    rowInput("tap", "text", "card")
    rowInput("hold", "checkbox", "selected")
    rowInput("hold", "text", "unselected")
    rowInput("tap", "checkbox", "selected")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-list-selected.png")
    listFooter()
    local actions = widget.layout[#widget.layout]
    local clear = widgetAction(widget, "Clear selection")
    local delete = widgetAction(widget, "Delete")
    assert(#actions == 2 and clear.detail == "1 selected" and clear.dimen.y == delete.dimen.y
        and delete.dimen.h >= minimum and clear.dimen.h >= minimum)
    tapCenter(clear.dimen)
    assert(not next(widget._list_selected) and widgetAction(widget, "Start review"))
    rowInput("tap", "checkbox", "selected")
    samples:close()
    tapCenter(widgetAction(widget, "Delete").dimen)
    local confirmation = UIManager:getTopmostVisibleWidget()
    confirmation.ok_callback()
    UIManager:close(confirmation)
    dismissNotification("1 card deleted.")
    local final_footer = listFooter()
    Device.screen:shot(output .. "/vocabulary-list-after-delete.png")
    assert(not vocabularyRow(word) and widget._list_pages == 1 and widget._list_page == 1,
        "Deleting the last item did not return to the last valid page")
    assert(initial_footer[1].detail == "1 card due" and final_footer[1].detail == "0 cards due"
        and final_footer[1] == widgetAction(widget, "Start review"),
        "A one-page List has separate pagination or count")
    assert(not first[1].enabled and first[2].enabled and first[4].enabled and first[5].enabled,
        "First page disabled wraparound or offered a jump to itself")
    assert(last[1].enabled and last[2].enabled and last[4].enabled and not last[5].enabled,
        "Last page disabled wraparound or offered a jump to itself")
    assert(adequate_target_sizes, "An active Vocabulary navigation control is smaller than 9.6 mm")
    widget:onShowMenu()
    local open_menu = UIManager:getTopmostVisibleWidget()
    assert(open_menu ~= widget and open_menu:getButtonById("cloud_sync"))
    widget:onClose()
    assert(not UIManager:isWidgetShown(widget) and not UIManager:isWidgetShown(open_menu) and not widget._actions_menu,
        "Vocabulary menu remained open after programmatic close of its owner")
end

local function checkDictionaryToolbar(popup, output, scene, saved)
    local toolbar = popup.button_table
    local vocab = assert(toolbar:getButtonById("vocabulary"))
    local more = toolbar:getButtonById("koa_dictionary_more")
    local ai = more or assert(toolbar:getButtonById("koa_dictionary_dictionary"))
    local minimum = math.ceil(9.6 * (Device.display_dpi or Device.screen:getDPI()) / 25.4)
    local metrics = assert(io.open(output .. "/dictionary-toolbar-" .. scene .. ".tsv", "w"))
    metrics:write("button\tx\ty\tw\th\tlabel-width\tlabel\n")
    for _, id in ipairs({ "prev_dict", "vocabulary", more and "koa_dictionary_more" or "koa_dictionary_dictionary", "next_dict" }) do
        local item = toolbar:getButtonById(id)
        if item then
            local box = item.dimen
            metrics:write(string.format("%s\t%d\t%d\t%d\t%d\t%d\t%s\n",
                id, box.x, box.y, box.w, box.h, item.label_widget:getSize().w, item.icon or item.text))
            assertOnScreen(box)
            assert(box.w >= minimum and box.h >= minimum, "Dictionary tap target smaller than 9.6 mm")
        end
    end
    metrics:close()
    assert(ai.text == _(more and "AI…" or "Dict AI") and not ai.did_truncation_tweaks)
    local vocab_label, ai_label = vocab.label_widget, ai.label_widget
    assert(vocab_label.face.size == ai_label.face.size and vocab_label.bold and not ai_label.bold
        and not ai_label:isTruncated(), "Dictionary Vocabulary and AI must share a size, with only Vocabulary bold")
    local navigable = toolbar:getButtonById("prev_dict") ~= nil
    if not baseline then
        local group = toolbar.container[#toolbar.container - 1]
        local row = toolbar.buttons_layout[#toolbar.buttons_layout]
        assert(group:getSize().w == toolbar.width, "Dictionary actions must fill the toolbar")
        for i = 2, #group, 2 do
            local line = group[i]
            local left, right = row[i / 2], row[i / 2 + 1]
            assert(right.dimen.x == left.dimen.x + left.dimen.w + toolbar.sep_width,
                "The visible divider must be the shared edge of the buttons")
            assert(line:getSize().w == toolbar.sep_width and line.background == Blitbuffer.COLOR_GRAY,
                "Neighboring Dictionary actions need a thin visible divider")
        end
    end
    assert(ai.align == "center" and vocab.align == "center", "Dictionary labels must use centered alignment")
    if not (more or navigable) then
        local row = toolbar.buttons[#toolbar.buttons]
        assert(#row == 2 and math.abs(vocab.dimen.w - ai.dimen.w) <= 1,
            "The two Dictionary actions should have equal cells")
        assert(ai.dimen.w - ai_label:getSize().w >= 2 * Size.padding.large,
            "The direct AI action needs space on either side of its label")
    end
    assert(vocab.text == _("Add to Vocabulary") and not vocab.did_truncation_tweaks)
    assert(vocab.label_container.dimen.w >= vocab.label_widget:getSize().w and not vocab.label_widget:isTruncated(),
        "The Vocabulary label lacks horizontal space")
    local center = vocab.dimen.x + vocab.frame._padding_left + vocab.label_container.dimen.w / 2
    assert(math.abs(center - (vocab.dimen.x + vocab.dimen.w / 2)) <= 1,
        "Vocabulary label is off the center of its button")
    assert(not not popup._vocabulary_badge_visible == not not saved, "In Vocabulary visibility is incorrect")
    if action_geometry then
        local row_index = #toolbar.buttons
        local ids = {}
        for i, spec in ipairs(toolbar.buttons[row_index]) do ids[i] = assert(spec.id) end
        action_geometry.check(output, "dictionary-" .. scene, toolbar.container[#toolbar.container - 1],
            ids, 0, scene == "single" and 1 or nil)
        if row_index > 1 then
            action_geometry.check(output, "dictionary-" .. scene .. "-upper",
                toolbar.container[#toolbar.container - 5], { "vocabulary" }, 0)
        end
    end
    return vocab, ai
end

local function checkReviewGeometry(words, output, scene, probe)
    if not action_geometry then return end
    local grades = words.layout[#words.layout]
    local panel = words.main_content[#words.main_content - 1][1]
    local row = panel[2]
    assert(row[1] == grades[1] and row[3] == grades[2], "Review geometry probe did not find the rating row")
    action_geometry.check(output, scene, row, { "again", "remembered" }, Size.padding.small, probe)
end

local function checkActionsMenu(popup, trigger, expected_ids, placement)
    local screen = Device.screen
    local box = popup.dict_frame.dimen
    tap(trigger.x + math.floor(trigger.w / 2), trigger.y + math.floor(trigger.h / 2))
    local menu = UIManager:getTopmostVisibleWidget()
    assert(menu ~= popup and popup.menu_opened[menu] and not menu.cropping_widget)
    UIManager:forceRePaint()
    local area = menu.movable.dimen
    assertOnScreen(area)
    checkMenuFrame(area, box)
    local gap = Size.padding.small
    local expected_x = trigger.x + math.floor((trigger.w - area.w) / 2)
    local frame_gap = require("kindle_action_layout").frameClearance()
    expected_x = math.max(box.x + frame_gap, math.min(expected_x, box.x + box.w - frame_gap - area.w))
    assert(area.x == expected_x, "AI actions must center on the actual trigger where space permits")
    local below = math.max(box.y + box.h + frame_gap, trigger.y + trigger.h + gap)
    placement = placement or (below + area.h <= screen:getHeight() - gap and "below" or "above")
    local distance = placement == "below" and area.y - trigger.y - trigger.h or trigger.y - area.y - area.h
    local max_gap = gap + frame_gap + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    assert(distance >= 0 and distance <= max_gap,
        ("AI actions did not open %s the trigger within %d px (gap %d px)"):format(placement, max_gap, distance))
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local i = 0
    for row_index, row in ipairs(menu.buttons) do
        assert(#row >= 1 and #row <= 2, "AI actions did not pack into one or two columns")
        for column_index, spec in ipairs(row) do
            i = i + 1
            assert(spec.id == "koa_dictionary_" .. expected_ids[i], "Action order changed")
            local button = menu:getButtonById(spec.id)
            if expected_ids[i] == "dictionary" then assert(button.text == _("Dict AI")) end
            if expected_ids[i] == "quick_define" then assert(button.text == _("Quick Define")) end
            assert(button.align == "center" and not button.did_truncation_tweaks
                and not button.label_widget:isTruncated(),
                ("AI action label in row %d, column %d lost centered alignment, size or visibility")
                    :format(row_index, column_index))
            assertOnScreen(button.dimen)
            assert(button.dimen.w >= minimum and button.dimen.h >= minimum)
        end
    end
    assert(i == #expected_ids, "Unexpected AI actions")
    return menu
end

local function checkLocalizedToolbar(reader, output, finish, selection)
    local previous_lang = _.current_lang
    assert(_.changeLang("ru"), "Missing Russian catalogue")
    -- These project-specific labels are absent from the upstream catalogue.
    _.translation["Add to Vocabulary"] = "Добавить это новое слово в Словарь изучения"
    _.translation["View card"] = "Посмотреть карточку"
    _.translation["In Vocabulary"] = "В словаре"
    _.translation["AI…"] = "ИИ…"
    local function restore(ok, err)
        _.changeLang(previous_lang)
        finish(ok, err)
    end
    reader.highlight.selected_text = { text = "Choice", pos0 = selection.pos0, pos1 = selection.pos1 }
    reader.dictionary:onLookupWord("Choice", true, nil, reader.highlight)
    waitForLookup(reader, nil, function(popup)
        assert(#popup.results == 2)
        popup:changeDictionary(2)
        UIManager:forceRePaint()
        local vocab, ai = checkDictionaryToolbar(popup, output, "multiple-ru")
        local toolbar = popup.button_table
        if #toolbar.buttons > 1 then
            assert(vocab.dimen.w == toolbar.width and vocab.dimen.y < ai.dimen.y,
                "A longer localized action did not get a dedicated row")
            local prev = toolbar:getButtonById("prev_dict").dimen
            local next = toolbar:getButtonById("next_dict").dimen
            assert(prev.y == ai.dimen.y and next.y == ai.dimen.y,
                "The extra row split the Dictionary navigation")
            assert(prev.x == vocab.dimen.x and next.x + next.w == vocab.dimen.x + vocab.dimen.w
                and math.abs(2 * (ai.dimen.x - vocab.dimen.x) + ai.dimen.w - vocab.dimen.w) <= 1,
                "Dictionary arrows should stay at the dock edges and AI should stay centered")
        end
        Device.screen:shot(output .. "/dictionary-navigation-ru.png")
        local original = vocab.dimen:copy()
        local active_definition = popup.results[popup.dict_index].definition
        vocab.callback()
        local saved = assert(vocabularyRow("Choice"), "The selected word was not saved")
        assert(saved[3] == active_definition, "Add to Vocabulary did not use the active Dictionary article")
        UIManager:forceRePaint()
        checkDictionaryToolbar(popup, output, "saved-ru", true)
        assert(popup._vocabulary_status.text == _("In Vocabulary") and vocab.dimen == original,
            "A localized saved label moved its Vocabulary button or failed to update the badge")
        Device.screen:shot(output .. "/dictionary-saved-ru.png")
        local heading = popup.lookup_word_text
        local paint_heading = heading.paintTo
        local heading_left, heading_y, word_right
        heading.paintTo = function(self, bb, x, y)
            heading_left, heading_y = x, y
            word_right = x + self:getSize().w
            return paint_heading(self, bb, x, y)
        end
        local long_word = ("Сверхдлинноеслово"):rep(15)
        local status = popup._vocabulary_status
        local paint_status = status.paintTo
        local status_left, status_right, status_y
        status.paintTo = function(self, bb, x, y)
            status_left = x
            status_right = x + self:getSize().w
            status_y = y
            return paint_status(self, bb, x, y)
        end
        heading:setText(long_word)
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
        local fitted, ellipsis = heading:getFittedText()
        local heading_right = assert(heading_left) + popup._vocabulary_word_width
        Device.screen:shot(output .. "/dictionary-long-saved-ru.png")
        local metrics = assert(io.open(output .. "/dictionary-long-saved-ru.tsv", "w"))
        local gap = assert(status_left) - word_right
        local chevron = popup._vocabulary_chevron
        local badge_right = chevron.dimen.x + chevron.dimen.w
        metrics:write("text_intact\tvisible_bytes\tellipsis\tbadge_right\theading_right\tgap\n")
        metrics:write(string.format("%s\t%d\t%s\t%d\t%d\t%d\n", tostring(heading.text == long_word), #fitted,
            tostring(ellipsis), badge_right, heading_right, gap))
        metrics:close()
        assert(heading.text == long_word and ellipsis and badge_right <= heading_right,
            "Long Russian heading hides the saved badge or overruns the dictionary controls")
        assert(gap == Device.screen:scaleByDPI(11), "Saved badge has the wrong gap before the label")
        local baseline = heading_y + heading:getBaseline()
        assert(status_y + status:getBaseline() == baseline, "The badge and lookup word need the same baseline")
        assert(chevron.dimen.x == status_right + Size.padding.small, "The badge needs a gap before its chevron")
        local chevron_bottom
        for y = chevron.dimen.y, chevron.dimen.y + chevron.dimen.h - 1 do
            for x = chevron.dimen.x, chevron.dimen.x + chevron.dimen.w - 1 do
                if Device.screen.bb:getPixel(x, y):getColor8().a < 185 then
                    chevron_bottom = y + 1
                    break
                end
            end
        end
        assert(chevron_bottom and math.abs(chevron_bottom - baseline) <= 1,
            "The bottom of the drawn chevron should align with the common baseline")
        popup:onClose()
        restore(true)
    end, restore)
end

local function checkDictionaryXrayRelease(reader, nextStep, finish)
    local browser = require("koassistant_xray_browser")
    local cache = require("koassistant_action_cache")
    local file = reader.document.file
    local xray = require("json").encode{
        type = "fiction",
        characters = { { name = "Reader", description = "A reader from the fixture." } },
    }
    assert(cache.setXrayCache(file, xray, 1, { full_document = true }))
    local settings = reader.koassistant.settings
    local previous_actions = settings:readSetting("dictionary_popup_actions")
    settings:saveSetting("dictionary_popup_actions", { "dictionary", "xray_lookup" })

    local windows = setmetatable({}, { __mode = "v" })
    local function lookup(word, found)
        reader.dictionary:showDict(word, {
            { dict = "Fixture", word = word, definition = "First definition." },
            { dict = "Other fixture", word = word, definition = "Second definition." },
        })
        local dictionary = assert(reader.dictionary.dict_window)
        windows[word] = dictionary
        UIManager:forceRePaint()
        local trigger = assert(dictionary.button_table:getButtonById("koa_dictionary_more"))
        tapCenter(trigger.dimen)
        local menu = assert(dictionary._assistant_actions_menu)
        UIManager:forceRePaint()
        tapCenter(assert(menu:getButtonById("koa_dictionary_xray_lookup")).dimen)
        assert(not UIManager:isWidgetShown(menu))
        local result = UIManager:getTopmostVisibleWidget()
        if found then
            assert(result == browser._detail_viewer and browser.menu and browser._cleanup_widgets[1] == dictionary,
                "X-Ray lost its Dictionary source for book search")
            windows.detail = result
            local document = reader.document
            local last_page = document.info.number_of_pages
            local pointer = document:getXPointer()
            local text = browser:_getChapterText{ start_page = 1, end_page = last_page }
            assert(text:find("Harbour marks the end of the passage.", 1, true),
                "X-Ray missed text on the last page")
            assert(document:getXPointer() == pointer, "X-Ray extraction moved the reading position")
        else
            assert(result.text and result.text:find(word, 1, true) and not browser.menu,
                "A missing X-Ray entry did not show the no-results notice")
            UIManager:close(result)
        end
        -- This lookup has no book selection. Avoid the upstream unhighlight timer
        -- holding the Dictionary until after the immediate weak-reference check.
        dictionary:onClose(true)
        assert(not UIManager:isWidgetShown(dictionary) and not reader.dictionary.dict_window)
    end

    local function afterRelease(key, step)
        -- Visibility must change synchronously. Check Lua reachability after
        -- gesture dispatch, repaint and input-loop temporaries have unwound.
        -- LuaJIT can keep a constant from a compiled trace alive. Drop traces
        -- before testing reachability from the live window graph.
        local jit = require("jit")
        local deadline = time.now() + time.s(1)
        local function check()
            local ok, err = xpcall(function()
                UIManager:forceRePaint()
                jit.flush()
                collectgarbage("collect")
                collectgarbage("collect")
                if not windows[key] then
                    step()
                elseif time.now() < deadline then
                    UIManager:scheduleIn(0.05, check)
                else
                    error("X-Ray retained closed widget: " .. key)
                end
            end, debug.traceback)
            if not ok then finish(false, err) end
        end
        UIManager:tickAfterNext(check)
    end

    lookup("Missing", false)
    afterRelease("Missing", function()
        lookup("Reader", true)
        afterRelease("Reader", function()
            UIManager:close(browser._detail_viewer)
            UIManager:close(browser.menu)
            assert(not browser._detail_viewer and not browser.menu, "Closed X-Ray is still registered")
            afterRelease("detail", function()
                if previous_actions then
                    settings:saveSetting("dictionary_popup_actions", previous_actions)
                else
                    settings:delSetting("dictionary_popup_actions")
                end
                assert(cache.clearXrayCache(file))
                nextStep()
            end)
        end)
    end)
end

local function checkConfiguredActions(reader, output, finish, selection)
    local koassistant = assert(reader.koassistant)
    koassistant.settings:saveSetting("dictionary_popup_actions", {
        "dictionary", "wiki", "quick_define", "dictionary_deep",
    })
    reader.dictionary:onLookupWord("Choice", true)
    waitForLookup(reader, nil, function(popup)
        assert(#popup.results == 2, "Expected two definitions from the fixture dictionaries")
        local toolbar = popup.button_table
        local prev = assert(toolbar:getButtonById("prev_dict"))
        local next = assert(toolbar:getButtonById("next_dict"))
        assert(#toolbar.buttons == 1 and not prev.enabled and next.enabled)
        assert(prev.icon == "chevron.left" and next.icon == "chevron.right",
            "Dictionary does not use native navigation icons")
        UIManager:forceRePaint()
        tap(next.dimen.x + 1, next.dimen.y + math.floor(next.dimen.h / 2))
        assert(popup.dict_index == 2 and prev.enabled and not next.enabled)
        tap(prev.dimen.x + prev.dimen.w - 2, prev.dimen.y + math.floor(prev.dimen.h / 2))
        assert(popup.dict_index == 1)
        local more = assert(toolbar:getButtonById("koa_dictionary_more"))
        UIManager:forceRePaint()
        for _, button in ipairs({ prev, toolbar:getButtonById("vocabulary"), more, next }) do
            assertOnScreen(button.dimen)
        end
        Device.screen:shot(output .. "/dictionary-navigation.png")
        if not baseline then checkDictionaryEditing(popup, output) end
        tapCenter(popup.dict_title.left_button.dimen)
        local results = UIManager:getTopmostVisibleWidget()
        assert(results ~= popup and #results.buttons == 2)
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary-results.png")
        local row = results.buttontable.buttons_layout[2]
        assert(#row == 2 and row[1].text == popup.results[2].word and row[2].text == popup.results[2].dict)
        tapCenter(row[2].dimen)
        assert(popup.dict_index == 2 and not UIManager:isWidgetShown(results))
        popup:changeDictionary(1)
        UIManager:forceRePaint()

        assert(select(2, checkDictionaryToolbar(popup, output, "multiple")) == more)
        local left, right = prev.dimen.x, next.dimen.x + next.dimen.w
        assert(right - left == toolbar.width, "Navigation arrows no longer anchor the toolbar edges")
        local selection_menu = selectDefinition(popup)
        local inner = popup.stw_widget.text_widget
        assert(inner.highlight_rects, "Fixture has no dictionary selection to clear")
        popup:changeDictionary(2)
        assert(not UIManager:isWidgetShown(selection_menu) and not popup._definition_popup
            and not inner.highlight_rects and not inner.hold_start_pos,
            "The next definition retained the old result's selection")
        popup:changeDictionary(1)
        UIManager:forceRePaint()
        local updates = {}
        local original_log = dbg.v
        dbg.v = function(self, message, update, ...)
            if message == "triggering refresh" then
                updates[#updates + 1] = update
            end
            return original_log(self, message, update, ...)
        end
        local actions = { "dictionary", "wiki", "quick_define", "dictionary_deep" }
        local ok, err = pcall(function()
            local menu = checkActionsMenu(popup, more.dimen, actions)
            local area = menu.movable.dimen
            local metrics = assert(io.open(output .. "/dictionary-ai-layout.tsv", "w"))
            metrics:write("box\tx\ty\tw\th\n")
            for _, item in ipairs{
                { "dictionary", popup.dict_frame.dimen }, { "trigger", more.dimen }, { "menu", area },
            } do
                local r = item[2]
                metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", item[1], r.x, r.y, r.w, r.h))
            end
            metrics:close()
            Device.screen:shot(output .. "/dictionary-ai-actions.png")
            local updates_on_show = #updates
            tap(0, 0)
            UIManager:forceRePaint()
            assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu]
                and UIManager:isWidgetShown(popup), "Outside tap did not dismiss only the AI menu")
            local refresh = assert(io.open(output .. "/dictionary-ai-refresh.tsv", "w"))
            refresh:write("phase\tmode\tx\ty\tw\th\n")
            for i, update in ipairs(updates) do
                local r = update.region
                refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n",
                    i <= updates_on_show and "open" or "dismiss", update.mode, r.x, r.y, r.w, r.h))
            end
            refresh:close()
            assert(updates_on_show > 0 and #updates > updates_on_show, "Missing menu refresh")
            menu = checkActionsMenu(popup, more.dimen, actions)
            UIManager:close(menu)
            assert(not popup.menu_opened[menu] and UIManager:isWidgetShown(popup),
                "Programmatic dismissal retained the AI menu in its dictionary")
            menu = checkActionsMenu(popup, more.dimen, actions)
            popup:changeDictionary(2)
            assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu]
                and UIManager:isWidgetShown(popup), "AI menu survived a dictionary result change")
            popup:changeDictionary(1)
            UIManager:forceRePaint()
        end)
        dbg.v = original_log
        assert(ok, err)

        -- Give the menu room below, then force it to use the space above.
        local old_offset = popup.movable:getMovedOffset()
        local box = popup.dict_frame.dimen
        popup.movable:setMovedOffset(Geom:new{ x = old_offset.x, y = old_offset.y - box.y })
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
        local menu_below = checkActionsMenu(popup, more.dimen, actions, "below")
        Device.screen:shot(output .. "/dictionary-ai-actions-below.png")
        UIManager:close(menu_below)

        local offset = popup.movable:getMovedOffset()
        popup.movable:setMovedOffset(Geom:new{
            x = offset.x, y = offset.y + Device.screen:getHeight() - box.y - box.h,
        })
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
        local menu = checkActionsMenu(popup, more.dimen, actions, "above")
        Device.screen:shot(output .. "/dictionary-ai-actions-above.png")
        local network = require("ui/network/manager")
        local run_online = network.runWhenOnline
        local attempts = 0
        network.runWhenOnline = function() attempts = attempts + 1 end
        ok, err = pcall(function()
            local action = menu:getButtonById("koa_dictionary_quick_define").dimen
            tap(action.x + math.floor(action.w / 2), action.y + math.floor(action.h / 2))
            assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu]
                and UIManager:isWidgetShown(popup))
        end)
        network.runWhenOnline = run_online
        assert(ok, err)
        assert(attempts == 1, "The AI action must invoke its original callback once")

        menu = checkActionsMenu(popup, more.dimen, actions, "above")
        UIManager:close(popup)
        assert(not UIManager:isWidgetShown(menu) and not popup.menu_opened[menu],
            "AI menu outlived its dictionary")

        for _, action in ipairs({ "dictionary", "wiki", "dictionary_deep" }) do
            koassistant.action_service:removeFromDictionaryPopup(action)
        end
        reader.dictionary:onLookupWord("Reader", true)
        waitForLookup(reader, popup, function(single)
            assert(#single.results == 1)
            assert(not single.button_table:getButtonById("koa_dictionary_dictionary"))
            UIManager:forceRePaint()
            assert(not single.button_table:getButtonById("koa_dictionary_more"))
            local direct = assert(single.button_table:getButtonById("koa_dictionary_quick_define"))
            assert(direct.text == _("Quick Define") and not direct.did_truncation_tweaks
                and not direct.label_widget:isTruncated() and direct.dimen.h >= require("kindle_action_layout").target())
            local vocab = assert(single.button_table:getButtonById("vocabulary"))
            assert(math.abs(vocab.dimen.w - direct.dimen.w) <= 1
                and direct.dimen.w - direct.label_widget:getSize().w >= 2 * Size.padding.large,
                "The configured direct action should share the toolbar with Vocabulary")
            local run = network.runWhenOnline
            local calls = 0
            network.runWhenOnline = function() calls = calls + 1 end
            tapBox(direct.dimen)
            network.runWhenOnline = run
            assert(calls == 1 and UIManager:getTopmostVisibleWidget() == single,
                "Single dictionary action did not run directly")
            Device.screen:shot(output .. "/dictionary-ai-actions-only.png")
            single:onClose()
            koassistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
            reader.dictionary:onLookupWord("Choice", true)
            waitForLookup(reader, single, function(multiple)
                assert(#multiple.results == 2 and not multiple.button_table:getButtonById("koa_dictionary_more"))
                UIManager:forceRePaint()
                Device.screen:shot(output .. "/dictionary-navigation-direct-ai.png")
                local direct_ai = select(2, checkDictionaryToolbar(multiple, output, "multiple-direct"))
                local run_online = network.runWhenOnline
                local calls = 0
                network.runWhenOnline = function() calls = calls + 1 end
                local box = direct_ai.dimen
                tap(box.x + 1, box.y + math.floor(box.h / 2))
                network.runWhenOnline = run_online
                assert(calls == 1 and UIManager:getTopmostVisibleWidget() == multiple,
                    "Dict AI did not run directly from a navigable Dictionary")
                multiple:onClose()
                koassistant.settings:saveSetting("dictionary_popup_actions", {
                    "dictionary", "wiki", "quick_define", "dictionary_deep",
                })
                checkLocalizedToolbar(reader, output, finish, selection)
            end, finish)
        end, finish)
    end, finish)
end

return function(reader, point, output, finish)
    local mode = assert(os.getenv("KINDLE_VOCABULARY_MODE"))
    if mode == "pencil" then
        reader.dictionary:onLookupWord("Choice", true)
        waitForLookup(reader, nil, function(popup)
            assert(#popup.results == 2, "Expected two definitions from the fixture dictionaries")
            checkDictionaryEditing(popup, output, true)
            popup:onClose()

            BD.invert()
            reader.dictionary:onLookupWord("Choice", true)
            waitForLookup(reader, nil, function(mirrored)
                checkDictionaryEditing(mirrored, output, true)
                mirrored:onClose()
                BD.resetInvert()
                finish(true)
            end, finish)
        end, finish)
        return
    end
    local exact_boundary = mode == "words-boundary"
    if exact_boundary then mode = "manual-legacy" end
    if mode == "bootstrap" then
        local ok, err = xpcall(function()
            reader:handleEvent(Event:new("ShowVocabBuilder"))
            local widget = assert(reader.vocabbuilder.widget)
            local probe = checkVocabularyBootstrap(widget, output)
            probe:onClose()
            assert(UIManager:getTopmostVisibleWidget() == reader, "Closing Vocabulary lost its reader")
        end, debug.traceback)
        finish(ok, err)
        return
    end
    local function verify(popup)
        assert(popup.lookupword == "Reader" and popup.results[1].dict == "Test dictionary",
            "Unexpected dictionary result for " .. popup.lookupword .. ": " .. tostring(popup.results[1].dict))
        assert(not reader.highlight.highlight_dialog and reader.highlight.selected_text,
            "Dictionary must close the source menu and keep the book selection")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary.png")
        assert(not vocabularyRow("Reader"), "Dictionary lookup added a word without a manual action")
        local original_selection = reader.highlight.selected_text
        local button, ai = checkDictionaryToolbar(popup, output, "single")
        local vocab_width, ai_x = button.dimen.w, ai.dimen.x
        if mode == "manual-legacy" then
            reader:handleEvent(Event:new("ShowVocabBuilder"))
            local empty = UIManager:getTopmostVisibleWidget()
            local return_action = widgetAction(empty, "Return")
            assert(empty.title_bar.title_widget.text == "No saved words yet")
            Device.screen:shot(output .. "/vocabulary-empty.png")
            return_action.callback()
            local history = require("luadata"):open(DataStorage:getSettingsDir() .. "/lookup_history.lua", "LookupHistory")
            assert(history:readSetting("lookup_history")[1].word == "Historical", "Dictionary history was lost")
            assert(not vocabularyRow("Historical"), "Dictionary history was imported automatically")
            local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
            db:exec("BEGIN IMMEDIATE")
            local ok, err = pcall(button.callback)
            db:exec("ROLLBACK")
            db:close()
            assert(ok, err)
            dismissNotification("Unable to add to Vocabulary.")
            assert(not vocabularyRow("Reader") and button.text == "Add to Vocabulary",
                "A failed manual add left a row or changed the retry button")
        end
        if mode == "definition" then
            local annotations = #reader.annotation.annotations
            local notes = assert(package.loaded.vocab_notes)
            local menu = selectDefinition(popup)
            Device.screen:shot(output .. "/dictionary-selection.png")
            local note = assert(menu:getButtonById("book_note"))
            tapBox(note.dimen)
            local editor
            for widget in UIManager:topdown_widgets_iter() do
                if widget._input_widget then editor = widget; break end
            end
            assert(editor and #reader.annotation.annotations == annotations + 1
                and editor:getInputText() == "person", "Dictionary selection did not open a populated book note")
            local close
            for _, row in ipairs(editor.button_table.buttons_layout) do
                for _, button in ipairs(row) do
                    if button.text == "Cancel" then close = button end
                end
            end
            assert(close, "Dictionary note editor has no Cancel").callback()
            assert(#reader.annotation.annotations == annotations, "Cancelling a Dictionary note kept a blank annotation")
            menu = selectDefinition(popup)
            local save = assert(menu:getButtonById("save_definition"))
            local save_definition = notes.saveDefinition
            notes.saveDefinition = function() return nil, "injected definition write failure" end
            local ok, err = pcall(save.callback)
            notes.saveDefinition = save_definition
            assert(ok, err)
            dismissNotification("Unable to save the definition.")
            assert(not vocabularyRow("Reader") and UIManager:isWidgetShown(menu))
            save.callback()
            dismissNotification("Definition saved to Vocabulary.")
            local row = assert(vocabularyRow("Reader"), "First definition did not save")
            assert(row[2] == "Test book - Test author" and row[3] == "person")
            assert(row[4] == nil and row[5] == nil and row[6] == nil and row[7],
                "A definition lost its source or stored surrounding context with Save context off")
            assert(#reader.annotation.annotations == annotations, "Vocabulary created a book note")
            assert(button.text == "Add to Vocabulary" and popup._vocabulary_saved
                and row[11] == "dictionary" and row[12] == "Reader")
            UIManager:forceRePaint()
            checkDictionaryToolbar(popup, output, "saved", true)
            assert(button.dimen.w == vocab_width and ai.dimen.x == ai_x, "Definition save moved Dictionary actions")

            selectDefinition(popup):getButtonById("save_definition").callback()
            local comparison = UIManager:getTopmostVisibleWidget()
            if comparison.comparison then comparison.button_table:getButtonById("add_new_card").callback() end
            dismissNotification("Definition saved to Vocabulary.")
            local twins = assert(notes.getCards("Reader"))
            assert(#twins == 2 and twins[1].id ~= twins[2].id and twins[1].note == twins[2].note
                and twins[1].source == twins[2].source, "Separate saves of the same fragment should create two cards")
            local second = twins[1].id == row[10] and twins[2] or twins[1]
            local duplicate_db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
            local remove_twin = duplicate_db:prepare("DELETE FROM vocabulary WHERE id = ?")
            remove_twin:bind(second.id):step()
            remove_twin:close()
            duplicate_db:close()
            popup:refreshVocabularyAction()
            local original = reader.highlight.selected_text
            reader.highlight.selected_text = {text = "Unrelated"}
            local stale = selectDefinition(popup)
            assert(not stale:getButtonById("book_note"), "Dictionary offered a note for an unrelated selection")
            stale:onClose()
            reader.highlight.selected_text = original

            openDictionaryCard(popup)
            local card_to_edit = UIManager:getTopmostVisibleWidget()
            viewerAction(card_to_edit, "Edit definition").callback()
            local initial_editor = vocabularyInputDialog("Definition")
            assert(initial_editor:getInputText() == "person", "The source label became part of the editable text")
            initial_editor:setInputText("Replacement")
            initial_editor.button_table:getButtonById("save_definition").callback()
            dismissNotification("Definition saved to Vocabulary.")
            local updated = assert(vocabularyRow("Reader"))
            assert(updated[3] == "Replacement" and updated[7] == row[7] and updated[8] == row[8]
                and updated[9] == row[9] and updated[10] == row[10] and updated[11] == row[11]
                and updated[12] == row[12], "Editing changed the saved identity, source or schedule")
            local updated_card = UIManager:getTopmostVisibleWidget()
            assert(updated_card ~= popup and updated_card.scroll_text_w.text_widget.definition_source.text == dictionary_source_caption
                and updated_card.item.note == "Replacement")
            updated_card:onClose()

            local gap = math.ceil(2.5 * (Device.display_dpi or Device.screen:getDPI()) / 25.4)
            local function checkDictionaryCardFrame(card)
                local outer, inner = popup.dict_frame.dimen, card.frame.dimen
                local min_gap = baseline and Size.padding.large or gap
                assert(inner.x >= outer.x + min_gap and inner.x + inner.w <= outer.x + outer.w - min_gap,
                    "The Dictionary and card frames crowd each other")
            end
            UIManager:forceRePaint()
            openDictionaryCard(popup)
            local card = UIManager:getTopmostVisibleWidget()
            assert(card.title == "Reader" and card.text:find("Replacement", 1, true))
            UIManager:forceRePaint()
            checkDictionaryCardFrame(card)
            local dictionary_card_frame = card.frame.dimen:copy()
            Device.screen:shot(output .. "/vocabulary-dictionary-card.png")
            assert(not card.quote and not card.source_quote and not card.source_action,
                "The card must omit its quote with Save context off")
            tapCenter(card.titlebar.left_button.dimen)
            local card_menu = UIManager:getTopmostVisibleWidget()
            UIManager:forceRePaint()
            tapCenter(assert(card_menu:getButtonById("view_in_book")).dimen)
            local passage = assert(card._book_passage, "The card menu should open the saved book position")
            assert(UIManager:getTopmostVisibleWidget() == passage)
            passage:handleEvent(Event:new("Back"))
            assert(UIManager:getTopmostVisibleWidget() == card)
            assert(reader:handleEvent(Event:new("OpenVocabularyCard", "Reader", popup)))
            local reopened_card = UIManager:getTopmostVisibleWidget()
            assert(reopened_card ~= card and reopened_card.title == "Reader"
                and not UIManager:isWidgetShown(card),
                "Opening the card again left the previous card on screen")

            viewerAction(reopened_card, "Edit definition").callback()
            local editor
            for widget in UIManager:topdown_widgets_iter() do
                if widget.title == "Definition" and widget.getInputText then
                    editor = widget
                    break
                end
            end
            assert(editor and editor:isKeyboardVisible() and editor:getInputText() == "Replacement")
            local save = editor.button_table:getButtonById("save_definition")
            assert(save.frame.background == Blitbuffer.COLOR_WHITE and save.text_font_bold
                and (not save.label_widget.bgcolor or save.label_widget.bgcolor == save.frame.background),
                "Save definition must be bold with a uniform white background")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-definition-editor.png")
            editor:setInputText("Unsaved definition")
            UIManager:close(reopened_card)
            assert(not UIManager:isWidgetShown(editor) and not editor:isKeyboardVisible()
                and vocabularyRow("Reader")[3] == "Replacement", "Closing a card left its editor, keyboard, or draft")

            assert(reader:handleEvent(Event:new("OpenVocabularyCard", "Reader", popup)))
            reopened_card = UIManager:getTopmostVisibleWidget()
            deleteCard(reopened_card)
            local confirmation = UIManager:getTopmostVisibleWidget()
            assert(confirmation.text == "Delete this Vocabulary card?")
            UIManager:close(reopened_card)
            assert(not UIManager:isWidgetShown(confirmation) and vocabularyRow("Reader"),
                "Closing a card left its confirmation or deleted the card")
            assert(UIManager:getTopmostVisibleWidget() == popup)
            local db_path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
            local db = SQ3.open(db_path)
            db:exec("UPDATE vocabulary SET due_time=0 WHERE word='Reader'")
            db:close()
            assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
            local contextless_review = UIManager:getTopmostVisibleWidget()
            widgetAction(contextless_review, "Start review").callback()
            assert(reviewState(contextless_review).item.word == "Reader"
                and not contextless_review.review_quote_widget and #contextless_review.layout == 1,
                "Review should show only the word and Show answer when there is no quote")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-review-no-context-front.png")
            widgetAction(contextless_review, "Show answer").callback()
            assert(not contextless_review.review_quote_widget and #contextless_review.layout == 1
                and contextless_review.review_answer_widget.text_widget.definition_source.text == dictionary_source_caption
                and reviewState(contextless_review).item.note == "Replacement",
                "Revealing the answer must show the definition without a quote")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-review-no-context-answer.png")
            contextless_review:onClose()
            assert(UIManager:getTopmostVisibleWidget() == popup)

            db = SQ3.open(db_path)
            local stmt = db:prepare("UPDATE vocabulary SET due_time=0, note=?, prev_context=?, next_context=? WHERE word='Reader'")
            local long_answer = ("Definition with extended notes.\n"):rep(60) .. "Definition end."
            local before = "Another Reader reads nearby. "
            local after = (" More context from the selected passage.\n"):rep(55) .. "Final line of the saved excerpt."
            stmt:bind(long_answer, before, after):step()
            stmt:close()
            db:close()
            if not baseline then
                UIManager:forceRePaint()
                openDictionaryCard(popup)
                local long_dictionary_card = UIManager:getTopmostVisibleWidget()
                assert(long_dictionary_card.title == "Reader", "View card did not open the long saved definition")
                UIManager:forceRePaint()
                checkDictionaryCardFrame(long_dictionary_card)
                assert(long_dictionary_card.frame.dimen == dictionary_card_frame,
                    "The definition and quote length changed the Dictionary preview frame")
                checkLongCard(long_dictionary_card, long_answer, before .. "【Reader】" .. after,
                    output .. "/vocabulary-dictionary-card-long")
                long_dictionary_card:onClose()
                assert(UIManager:getTopmostVisibleWidget() == popup, "Closing the long card did not return to Dictionary")
            end
            assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
            local words = UIManager:getTopmostVisibleWidget()
            assert(words._view_mode == "list" and words._list_items[1].word == "Reader")
            UIManager:forceRePaint()
            checkVocabularyBackdrop(words, output)
            widgetAction(words, "Search words")
            db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
            stmt = db:prepare([[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
                SELECT ?, title_id, create_time, ?, note, source FROM vocabulary WHERE word = 'Reader'
            ]])
            stmt:bind("Postponed Review fixture", 1):step()
            stmt:clearbind():reset()
            stmt:bind("Next Review fixture", 2):step()
            stmt:close()
            db:exec("UPDATE vocabulary SET prev_context='', next_context=char(32, 9, 10) WHERE word='Next Review fixture'")
            local long_word = ("Сверхдлинноеслово"):rep(15)
            stmt = db:prepare([[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
                SELECT ?, title_id, create_time + 2, ?, note, source FROM vocabulary WHERE word = 'Reader'
            ]])
            stmt:bind(long_word, os.time() + 7200):step()
            stmt:close()
            db:close()
            words:reloadItems()
            widgetAction(words, "Search words").callback()
            local search = vocabularyInputDialog("Search words")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-search-editor.png")
            tapCenter(assert(search.button_table:getButtonById("close")).dimen)
            assert(not UIManager:isWidgetShown(search))
            widgetAction(words, "Search words").callback()
            search = vocabularyInputDialog("Search words")
            search:setInputText(long_word)
            failWordsRead(search.buttons[1][2].callback)
            dismissNotification("Couldn’t load your cards")
            assert(UIManager:isWidgetShown(search) and search:isKeyboardVisible() and search:getInputText() == long_word
                and words._search_query == nil and #words._list_items == 4,
                "A failed search lost the draft, keyboard or active Words list")
            search.buttons[1][2].callback()
            assert(#words._list_items == 1 and words._list_items[1].word == long_word,
                "Words did not keep or match the complete Cyrillic search")
            UIManager:forceRePaint()
            local word_row = words.main_content[2][1][1][1].dimen
            tap(word_row.x + words.item_width - Size.padding.default - 1, word_row.y + math.floor(word_row.h / 2))
            local long_card = UIManager:getTopmostVisibleWidget()
            assert(long_card.title == (baseline and "Word details" or "Details"),
                "Missing long headword card, got " .. tostring(long_card.title))
            assert(long_card.text:find(long_word, 1, true), "Card hid the full headword")
            assert(long_card.schedule_widget.text:find("^Due in "), "Card hid the future review time")
            UIManager:forceRePaint()
            local dock = long_card.button_table.dimen
            local schedule = long_card.schedule_widget
            assert(schedule.dimen.y + schedule.dimen.h < dock.y and schedule.alignment == "right",
                "Review time should sit on the right, above the edit button")
            Device.screen:shot(output .. "/vocabulary-long-headword-card.png")
            long_card:onClose()
            local search_action = widgetAction(words, "Search active")
            assert(search_action.frame.background == Blitbuffer.COLOR_WHITE and search_action.text_font_bold,
                "Active search must be marked by its label and weight")
            assert(not search_action.did_truncation_tweaks, "Search reduced its action font for a long query")
            Device.screen:shot(output .. "/vocabulary-long-search.png")
            search_action.callback()
            search = vocabularyInputDialog("Search words")
            assert(search:getInputText() == long_word, "Search did not restore its full query")
            search:setInputText("Unapplied search draft")
            UIManager:forceRePaint()
            tap(0, 0)
            assert(UIManager:isWidgetShown(search) and not search:isKeyboardVisible(), "First outside tap did not dismiss only the keyboard")
            tap(0, 0)
            assert(not UIManager:isWidgetShown(search) and words._search_query == long_word and #words._list_items == 1,
                "Cancel did not restore the applied search")
            search_action.callback()
            search = vocabularyInputDialog("Search words")
            search:setInputText(long_word .. "!")
            search.buttons[1][2].callback()
            local feedback = UIManager:getTopmostVisibleWidget()
            assert(feedback.title == "No matching words" and words._search_query == long_word and #words._list_items == 1,
                "An unsuccessful search replaced the previous results")
            UIManager:forceRePaint()
            assert(feedback:getContentSize().h < Device.screen:getHeight() / 2)
            tap(0, 0)
            assert(not UIManager:isWidgetShown(feedback) and UIManager:getTopmostVisibleWidget() == words
                and words._search_query == long_word, "Outside tap lost the prior Words search")
            local search_again = widgetAction(words, "Search active")
            search_again.callback()
            search = vocabularyInputDialog("Search words")
            search:setInputText(long_word .. "!")
            search.buttons[1][2].callback()
            feedback = UIManager:getTopmostVisibleWidget()
            feedback:getButtonById("edit_search").callback()
            search = vocabularyInputDialog("Search words")
            assert(search:getInputText() == long_word .. "!", "Edit search lost the full failed query")
            search:setInputText("pigeon")
            search.buttons[1][2].callback()
            feedback = UIManager:getTopmostVisibleWidget()
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-no-matches.png")
            local clear = feedback:getButtonById("clear_search")
            failWordsRead(function() tapCenter(clear.dimen) end)
            dismissNotification("Couldn’t load your cards")
            assert(UIManager:isWidgetShown(feedback) and words._search_query == long_word and #words._list_items == 1,
                "A failed Clear search dismissed the retry action or discarded results")
            tapCenter(clear.dimen)
            assert(#words._list_items == 4 and words._list_page == 1 and words._search_query == nil,
                "Clearing a failed search did not restore Words")
            checkFilterRecovery(words, output)
            local start_review = widgetAction(words, "Start review")
            local open = SQ3.open
            local reads = 0
            SQ3.open = function(path, mode)
                if mode == "ro" then
                    reads = reads + 1
                    if reads == 2 then error("injected read failure for current Review card") end
                end
                return open(path, mode)
            end
            local started, start_err = pcall(start_review.callback)
            SQ3.open = open
            assert(started, start_err)
            local due_ids = { updated[10], vocabularyRow("Postponed Review fixture")[10],
                vocabularyRow("Next Review fixture")[10] }
            assert(table.concat(reviewState(words).queue, ",") == table.concat(due_ids, ","),
                "Review should queue due IDs in order without loading their payloads")
            assert(reviewState(words).index == 1 and not reviewState(words).item and reviewState(words).stats.total == 0)
            widgetAction(words, "Retry").callback()
            local current = assert(reviewState(words).item)
            assert(current.note == long_answer and current.source == updated[7])
            local quote = words.review_quote_widget[1]
            assert(quote.text == before .. "【Reader】" .. after and quote.text_widget:getAllLineCount() > 36,
                "The full excerpt should preserve paragraphs and mark the stored selection only")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-review-long-excerpt.png")
            local quote_area = quote.dimen
            local function swipeReviewArea(area, direction, revealed)
                UIManager:sendEvent(Event:new("Gesture", {
                    ges = "swipe", direction = direction,
                    pos = Geom:new{ x = area.x + math.floor(area.w / 2),
                        y = area.y + math.floor(area.h / 2) },
                    time = time.now(),
                }))
                assert(words._view_mode == "card" and reviewState(words).item == current
                    and reviewState(words).revealed == revealed and reviewState(words).stats.total == 0,
                    "A swipe changed the Review card, answer state or grade")
            end
            if not baseline then
                local quoteScenario = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
                quoteScenario.check(words, quote)
                assert(require("vocab_card")("Reader", words, reader))
                local source_card = UIManager:getTopmostVisibleWidget()
                UIManager:forceRePaint()
                local outer, inner = words._vocab_frame.dimen, source_card.frame.dimen
                assert(inner.x >= outer.x + gap and inner.x + inner.w <= outer.x + outer.w - gap
                    and inner.y >= outer.y + gap and inner.y + inner.h <= outer.y + outer.h - gap,
                    "The Vocabulary preview frame crowds the Words or Review frame")
                checkLongCard(source_card, long_answer, quote.text, output .. "/vocabulary-card-long-texts")
                source_card:onClose()
                assert(UIManager:getTopmostVisibleWidget() == words)
            end
            swipeReviewArea(quote_area, "south", false)
            UIManager:forceRePaint()
            local refreshes = {}
            local log = dbg.v
            dbg.v = function(self, message, update, ...)
                if message == "triggering refresh" then refreshes[#refreshes + 1] = update end
                return log(self, message, update, ...)
            end
            local scrolled, scroll_error = pcall(function()
                swipeReviewArea(quote_area, "north", false)
                UIManager:forceRePaint()
            end)
            dbg.v = log
            assert(scrolled, scroll_error)
            assert(#refreshes == 1 and refreshes[1].region == quote_area
                and (refreshes[1].mode == "partial" or refreshes[1].mode == "ui"),
                "Scrolling the quote refreshed pixels outside the quote text")
            local refresh_log = assert(io.open(output .. "/vocabulary-review-excerpt-refresh.tsv", "w"))
            refresh_log:write("mode\tx\ty\tw\th\n")
            refresh_log:write(("%s\t%d\t%d\t%d\t%d\n"):format(refreshes[1].mode,
                quote_area.x, quote_area.y, quote_area.w, quote_area.h))
            refresh_log:close()
            local excerpt_line = quote.text_widget.virtual_line_num
            assert(excerpt_line > 1, "The original excerpt did not scroll")
            quote:scrollToRatio(1, false)
            local _, end_ratio = quote.text_widget:getVisibleHeightRatios()
            assert(end_ratio == 1, "The final line of the original excerpt cannot be reached")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-review-excerpt-end.png")
            local position_before_reveal = quote.text_widget.virtual_line_num
            local quote_text = quote.text
            local quote_top = words.review_quote_widget.dimen.y
            widgetAction(words, "Show answer").callback()
            assert(reviewState(words).item == current, "Showing the answer discarded the current card")
            local review = words.review_answer_widget
            assert(review.text_widget.text == long_answer .. "\n\u{00A0}"
                and review.text_widget.definition_source.text == dictionary_source_caption,
                "The answer scroll area must keep the full definition and then its source")
            UIManager:forceRePaint()
            local revealed_panel = words.review_quote_widget
            local revealed_quote = revealed_panel[1]
            assert(revealed_panel.dimen.y == quote_top and revealed_quote.text == quote_text
                and revealed_quote.text_widget and revealed_quote.text_widget:getVisLineCount() > 1,
                "Revealing the answer should keep the full, multiline excerpt in place")
            assert(revealed_quote.text_widget.virtual_line_num == position_before_reveal,
                "Revealing the answer reset the excerpt scroll position")
            local start_line = review.text_widget.virtual_line_num
            swipeReviewArea(revealed_quote.dimen, "north", true)
            assert(revealed_quote.text_widget.virtual_line_num > position_before_reveal
                and review.text_widget.virtual_line_num == start_line,
                "Swiping the excerpt should scroll only the excerpt")
            revealed_quote:scrollToRatio(1, false)
            local _, revealed_end = revealed_quote.text_widget:getVisibleHeightRatios()
            assert(revealed_end == 1, "The end of the revealed excerpt must be reachable")
            revealed_quote:scrollToRatio(0, false)
            local first_quote_line = revealed_quote.text_widget.virtual_line_num
            for _, direction in ipairs({ "north", "west", "east" }) do
                swipeReviewArea(review.dimen, direction, true)
                assert(vocabularyRow("Reader")[9] == updated[9], "Swipe recorded a grade")
            end
            assert(review.text_widget.virtual_line_num > start_line
                and revealed_quote.text_widget.virtual_line_num == first_quote_line
                and vocabularyRow("Reader")[9] == updated[9],
                "The definition should scroll independently without recording a grade")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-review-scroll.png")
            review:scrollToRatio(0)
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-review-back.png")
            local source_button = widgetAction(words, "View in book")
            local grades = words.layout[#words.layout]
            assert(#words.layout == 2 and #grades == 2
                and source_button.dimen.x == revealed_panel.dimen.x + revealed_panel.dimen.w
                and source_button.dimen.y < revealed_panel.dimen.y + revealed_panel.dimen.h
                and revealed_panel.dimen.y + revealed_panel.dimen.h <= review.dimen.y
                and grades[1].dimen.y >= review.dimen.y + review.dimen.h,
                "The source arrow must stay beside the quote, with the definition above the grade buttons")
            tapCenter(revealed_quote.dimen)
            local review_passage = assert(words._book_passage, "The revealed quote should open the book")
            review_passage:onClose()
            assert(reviewState(words).item == current and reviewState(words).revealed and not words._book_passage,
                "Closing the book passage changed the revealed card")
            local metrics = assert(io.open(output .. "/vocabulary-review-controls.tsv", "w"))
            metrics:write("label\tx\ty\tw\th\n")
            for _, row in ipairs(words.layout) do
                for _, command in ipairs(row) do
                    local box = command.dimen
                    metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", (command.action_label or command.text), box.x, box.y, box.w, box.h))
                end
            end
            metrics:close()
            local minimum = math.ceil(9.6 * (Device:getDeviceScreenDPI() or Device.screen:getDPI()) / 25.4)
            local again, grade = grades[1], grades[2]
            assert(again.text == "Again" and again.detail and grade.text == "Remembered" and grade.detail
                and again.dimen.y == grade.dimen.y and again.dimen.h == grade.dimen.h
                and again.dimen.h >= minimum and math.abs(again.dimen.w - grade.dimen.w) <= 1
                and not again.did_truncation_tweaks and not grade.did_truncation_tweaks,
                "Both ratings need equal targets, visible intervals and readable labels")
            for _, button in ipairs(grades) do
                assert(button.frame.background == Blitbuffer.COLOR_WHITE and button.text_font_bold,
                    "Ratings must share the white action style")
                local labels = button.label_container[1]
                assert(not labels[2]:isTruncated() and labels:getSize().h <= button.dimen.h,
                    ("%s (%s) does not fit its %d×%d button (labels: %d×%d)"):format(
                        button.text, button.detail, button.dimen.w, button.dimen.h, labels:getSize().w, labels:getSize().h))
            end
            checkReviewGeometry(words, output, "review-ratings", 2)
            db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
            db:execsql([[
                CREATE TRIGGER reject_review BEFORE UPDATE OF review_count ON vocabulary
                BEGIN SELECT RAISE(FAIL, 'test rejection'); END;
            ]])
            grade.callback()
            dismissNotification("Unable to save review progress.")
            assert(vocabularyRow("Reader")[9] == updated[9] and reviewState(words).revealed
                and reviewState(words).stats.total == 0, "A failed review write advanced the card or changed its schedule")
            db:exec("DROP TRIGGER reject_review")
            db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 3600) .. " WHERE word = 'Postponed Review fixture'")
            local earliest_due = os.time() + 30 * 60
            UIManager:forceRePaint()
            tap(grade.dimen.x, grade.dimen.y + math.floor(grade.dimen.h / 2))
            assert(reviewState(words).stats.correct == 1, "The near edge of Remembered did not record the correct grade")
            grade.callback()
            local reviewed = assert(vocabularyRow("Reader"))
            assert(tonumber(reviewed[9]) == tonumber(updated[9]) + 1 and tonumber(reviewed[8]) >= earliest_due
                and tonumber(reviewed[8]) <= os.time() + 30 * 60 and reviewState(words).stats.total == 1,
                "Retry or repeat changed the native grading result")
            assert(reviewState(words).index == 3 and reviewState(words).item.word == "Next Review fixture" and not reviewState(words).revealed,
                "A card postponed during Review entered the session or the next card was revealed")
            assert(not words.review_quote_widget, "Whitespace-only context must not render a quote")
            widgetAction(words, "Show answer").callback()
            grade.callback()
            assert(reviewState(words).stats.total == 1, "The previous card's callback graded the next card")
            local next_grade = words.layout[#words.layout][2]
            db:exec("UPDATE vocabulary SET note = 'Updated elsewhere' WHERE word = 'Next Review fixture'")
            next_grade.callback()
            dismissNotification("This card changed. Show the answer again.")
            assert(reviewState(words).item.note == "Updated elsewhere" and not reviewState(words).revealed
                and tonumber(vocabularyRow("Next Review fixture")[9]) == 0 and reviewState(words).stats.total == 1,
                "A concurrent definition update was graded without revealing the new answer")
            widgetAction(words, "Show answer").callback()
            next_grade = words.layout[#words.layout][2]
            db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 3600) .. " WHERE word = 'Next Review fixture'")
            db:close()
            next_grade.callback()
            assert(tonumber(vocabularyRow("Next Review fixture")[9]) == 0 and reviewState(words).stats.total == 1
                and reviewState(words).status == "done", "A concurrently rescheduled card was graded again")
            widgetAction(words, "Back to Words").callback()
            -- Replay the empty queue at the grading instant already verified above.
            -- One second of rendering latency otherwise turns 30m into 29m.
            local start = widgetAction(words, "Start review").callback
            local clock, graded_at = os.time, tonumber(reviewed[8]) - 30 * 60
            os.time = function(date) if date then return clock(date) end return graded_at end
            local opened, problem = pcall(start)
            os.time = clock
            if not opened then error(problem, 0) end
            assert(reviewState(words).status == "empty" and words.title_bar.title_widget.text == "No cards due")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-no-due.png")
            widgetAction(words, "Back to Words").callback()
            db = SQ3.open(db_path)
            stmt = db:prepare("UPDATE vocabulary SET due_time=0 WHERE word=?")
            stmt:bind(long_word):step()
            stmt:close()
            db:close()
            words:reloadItems()
            widgetAction(words, "Start review").callback()
            assert(reviewState(words).item.word == long_word)
            widgetAction(words, "Show answer").callback()
            local answer = words.review_answer_widget
            assert(answer and answer.text:find("Definition with extended notes.", 1, true))
            if not baseline then
                local text = answer.text_widget or answer
                assert(text.text:find(long_word, 1, true) and text._ptf_char_is_bold[1],
                    "Review lost the visible heading for the full headword")
            end
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-review-long-word.png")
            checkReviewGeometry(words, output, "review-ratings-long")
            local long_grades = words.layout[#words.layout]
            local again_edge = long_grades[1].dimen
            local earliest_again = os.time() + 5 * 60
            tap(again_edge.x + again_edge.w - 1, again_edge.y + math.floor(again_edge.h / 2))
            local forgotten = assert(vocabularyRow(long_word))
            assert(tonumber(forgotten[9]) == 0 and tonumber(forgotten[8]) >= earliest_again
                and tonumber(forgotten[8]) <= os.time() + 5 * 60
                and reviewState(words).stats.total == 1 and reviewState(words).stats.correct == 0,
                "The near edge of Again did not record the expected grade exactly once")
            widgetAction(words, "Back to Words").callback()
            db = SQ3.open(db_path)
            db:exec("UPDATE title SET filter = 0")
            db:close()
            words:reloadItems()
            assert(#words._list_items == 0 and words.title_bar.title_widget.text == "No words in these books")
            widgetAction(words, "Filter books")
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/vocabulary-filter-empty.png")
            db = SQ3.open(db_path)
            db:exec("UPDATE title SET filter = 1")
            db:close()
            words:onClose()
            local nested = selectDefinition(popup)
            nested:getButtonById("lookup_selection").callback()
            waitForLookup(reader, popup, function(child)
                local child_button = assert(child.button_table:getButtonById("vocabulary"))
                assert(child.lookupword == "person" and child_button.text == "Add to Vocabulary")
                child_button.callback()
                local comparison = UIManager:getTopmostVisibleWidget()
                if comparison.comparison then comparison.button_table:getButtonById("add_new_card").callback() end
                local root_cards = assert(notes.getCards("Reader"))
                assert(#root_cards == 2 and not vocabularyRow("person"),
                    "Nested Dictionary didn't preserve the original selected word")
                local nested_card = root_cards[1].id == updated[10] and root_cards[2] or root_cards[1]
                assert(nested_card.definition_word == "person" and nested_card.source == updated[7])
                local nested_db = SQ3.open(db_path)
                local remove_nested = nested_db:prepare("DELETE FROM vocabulary WHERE id = ?")
                remove_nested:bind(nested_card.id):step()
                remove_nested:close()
                nested_db:close()
                local seeded = notes.capture("person", "A related definition", reader, original)
                assert(seeded.source)
                seeded.prev_context = "A "
                seeded.next_context = " opens a book to check how the highlight menu looks."
                assert(notes.addWord(seeded))
                local saved = assert(vocabularyRow("person"))
                assert(saved[2] == "Renamed source",
                    "Adding from the same book after renaming used source group " .. tostring(saved[2]))
                child:refreshVocabularyAction()
                openDictionaryCard(child)
                card = UIManager:getTopmostVisibleWidget()
                UIManager:forceRePaint()
                tapCenter(card.source_quote.dimen)
                local passage = assert(card._book_passage)
                assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(card))
                passage:handleEvent(Event:new("Back"))
                assert(UIManager:getTopmostVisibleWidget() == card and UIManager:isWidgetShown(child)
                    and UIManager:isWidgetShown(popup), "Preview lost the nested Dictionary chain")
                card:onClose()
                child:onHoldClose()
                checkAmbiguousBookAliases(reader, notes)
                checkReviewLookupOwner(reader, output, function(ok, err)
                    if not ok then finish(ok, err); return end
                    checkSecondBookTitle(reader, finish)
                end)
            end, finish)
            return
        end

        button.callback()
        local row = assert(vocabularyRow("Reader"), "Manual dictionary action did not save")
        assert(row[2] == "Test book - Test author", "Dictionary action lost the book title or author")
        assert(button.text == "Add to Vocabulary" and popup._vocabulary_saved, "Saved word is missing its confirmation")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary-saved.png")
        checkDictionaryToolbar(popup, output, "saved", true)
        assert(button.dimen.w == vocab_width and ai.dimen.x == ai_x, "Saving moved the Dictionary actions")
        if not baseline then
            local refresh = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
            refresh.checkWindow(function() openDictionaryCard(popup) end, popup, output .. "/dictionary-card-refresh")
        end
        openDictionaryCard(popup)
        local card = UIManager:getTopmostVisibleWidget()
        assert(card.title == "Reader" and vocabularyRow("Reader"), "View card should open the saved word")
        UIManager:forceRePaint()
        tapCenter(card.titlebar.right_button.dimen)
        assert(UIManager:getTopmostVisibleWidget() == popup, "Closing View card did not return to Dictionary")
        openDictionaryCard(popup)
        card = UIManager:getTopmostVisibleWidget()
        card:handleEvent(Event:new("Close"))
        assert(UIManager:getTopmostVisibleWidget() == popup, "Back from View card did not return to Dictionary")
        openDictionaryCard(popup)
        card = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary-card.png")
        card:onShowMenu()
        UIManager:forceRePaint()
        local card_menu = UIManager:getTopmostVisibleWidget()
        local area = card_menu:getContentSize()
        local glyph = card.titlebar.left_button.image.dimen
        Device.screen:shot(output .. "/dictionary-card-menu.png")
        assert(row[3] == "A person who reads.", "Add to Vocabulary lost the current Dictionary definition")
        assertOnScreen(area)
        if glyph.y + glyph.h + area.h <= Device.screen:getHeight() then
            assert(area.y == glyph.y + glyph.h, "Card format menu should open below its icon")
        elseif glyph.y >= area.h then
            assert(area.y + area.h == glyph.y, "Card format menu should attach above its icon")
        end
        viewerAction(card_menu, "Delete").callback()
        local confirmation = UIManager:getTopmostVisibleWidget()
        assert(confirmation.text == "Delete this Vocabulary card?")
        confirmation.ok_callback()
        assert(not UIManager:isWidgetShown(confirmation) and not UIManager:isWidgetShown(card),
            "Deleting the card left its confirmation open")
        assert(UIManager:getTopmostVisibleWidget() == popup, "Deleting the card did not return to Dictionary")
        assert(not vocabularyRow("Reader") and button.text == "Add to Vocabulary" and not popup._vocabulary_saved,
            "Dictionary retained the View card action after deleting that card")
        button.callback()
        assert(vocabularyRow("Reader"))
        local menu = selectDefinition(popup)
        local clear = popup.clearDictionaryHighlight
        local cleared = 0
        popup.clearDictionaryHighlight = function(self)
            cleared = cleared + 1
            return clear(self)
        end
        UIManager:close(menu)
        assert(cleared == 1 and UIManager:isWidgetShown(popup) and not popup._definition_popup,
            "Closing the definition menu directly retained the selection")
        cleared = 0
        menu = selectDefinition(popup)
        menu:getButtonById("lookup_selection").callback()
        waitForLookup(reader, popup, function(child)
            assert(child.lookupword == "person")
            assert(not vocabularyRow("person"), "Nested lookup added a word without a manual action")
            assert(child.button_table:getButtonById("vocabulary"), "Nested dictionary has no Vocabulary button")
            assert(UIManager:isWidgetShown(popup) and not UIManager:isWidgetShown(menu) and cleared == 0)
            child:onClose()
            assert(cleared == 1 and #DictQuickLookup.window_list == 1 and UIManager:isWidgetShown(popup))
            popup:onClose()
            assert(#DictQuickLookup.window_list == 0, "Closed dictionaries retained in window_list")
            checkDictionaryXrayRelease(reader, function()
                if mode == "manual-legacy" then
                    checkVocabularyMenu(reader, output, exact_boundary)
                    checkAiDictionary(reader, output, finish, original_selection, function()
                        checkConfiguredActions(reader, output, finish, original_selection)
                    end)
                else
                    checkSecondBookTitle(reader, finish, row[3], output)
                end
            end, finish)
        end, finish)
    end

    local ok, err = xpcall(function()
        reader.doc_props.title = "Test book"
        reader.doc_props.authors = "Test author"
        if mode == "definition" then turnOffVocabularyContext(reader, output) end
        local highlight = reader.highlight
        highlight:onHold(nil, { pos = point })
        highlight:onHoldRelease()
        local dialog = assert(highlight.highlight_dialog)
        for _, row in ipairs(dialog.buttons) do
            for _, button in ipairs(row) do
                if button.icon == "hl.dict" then button.callback() return end
            end
        end
        error("Highlight menu has no Dictionary action")
    end, debug.traceback)
    if not ok then finish(false, err); return end
    waitForLookup(reader, nil, verify, finish)
end
