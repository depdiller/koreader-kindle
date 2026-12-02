local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function vocabularyRow(word)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local query = db:prepare([[
        SELECT vocabulary.word, title.name, vocabulary.note,
            vocabulary.prev_context, vocabulary.next_context, vocabulary.highlight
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

local function selectDefinition(popup)
    local inner = assert(popup.stw_widget.text_widget)
    -- Character 5 of "A person who reads." is inside the word "person".
    local x, y = inner:_getXYForCharPos(5)
    local point = Geom:new{ x = inner.dimen.x + x, y = inner.dimen.y + y + 3 }
    popup:handleEvent(Event:new("Gesture", { ges = "hold", pos = point, time = time.now() }))
    popup:handleEvent(Event:new("Gesture", { ges = "hold_release", pos = point, time = time.now() }))
    local menu = UIManager:getTopmostVisibleWidget()
    assert(menu ~= popup and menu.buttons and menu.buttons[1][3].icon == "hl.dict"
        and menu.buttons[1][4].icon == "hl.vocab", "Definition menu did not open")
    UIManager:forceRePaint()
    assertOnScreen(menu.movable.dimen)
    return menu
end

local function dismissNotification(text)
    local notification = UIManager:getTopmostVisibleWidget()
    assert(notification and notification.text == text, "Unexpected vocabulary notification")
    UIManager:close(notification)
end

local function checkAiDictionary(reader, output)
    local Viewer = require("koassistant_chatgptviewer")
    local viewer = Viewer:new{
        title = "Quick Define",
        text = "A short definition for the offline fixture.",
        original_highlighted_text = "AI fixture",
        configuration = { features = {
            dictionary_view = true,
            minimal_buttons = true,
            vocab_word_auto_added = true, -- A response may have been stored with an old configuration.
        } },
        _ui = reader,
    }
    UIManager:show(viewer)
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/ai-dictionary.png")
    assert(not vocabularyRow("AI fixture"), "AI dictionary lookup saved a word automatically")
    local button = assert(viewer.button_table:getButtonById("vocab_add"), "AI dictionary manual action disappeared")
    button.callback()
    assert(vocabularyRow("AI fixture") and viewer._vocab_word_added, "AI dictionary manual action did not save")
    UIManager:close(UIManager:getTopmostVisibleWidget()) -- the successful add notification
    UIManager:close(viewer)
end

local function checkVocabularyMenu(reader, output)
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    local widget = UIManager:getTopmostVisibleWidget()
    assert(widget._view_mode == "list", "Vocabulary did not open in List")
    widget:onShowMenu()
    UIManager:forceRePaint()
    local menu = UIManager:getTopmostVisibleWidget()
    local button = assert(menu.buttontable:getButtonById("cloud_sync"), "Vocabulary List has no Cloud sync action")
    assert(not menu.cropping_widget and button.dimen.y + button.dimen.h <= Device.screen:getHeight(),
        "Vocabulary List menu extends off screen")
    Device.screen:shot(output .. "/vocabulary-menu.png")
    button.callback()
    local cloud = UIManager:getTopmostVisibleWidget()
    assert(not UIManager:isWidgetShown(menu) and cloud.title == "Cloud sync settings", "Cloud sync settings did not open")
    cloud:onClose()
    widget._toggle_button.callback()
    assert(widget._view_mode == "card", "Vocabulary did not enter Review")
    widget:onShowMenu()
    UIManager:forceRePaint()
    local review_menu = UIManager:getTopmostVisibleWidget()
    local review_button = assert(review_menu.buttontable:getButtonById("cloud_sync"),
        "Vocabulary Review has no Cloud sync action")
    assert(not review_menu.cropping_widget, "Vocabulary Review menu extends off screen")
    G_reader_settings:readSetting("vocabulary_builder").server = {
        type = "webdav", name = "Fixture", address = "https://example.invalid", url = "/vocabulary/",
    }
    review_button.callback()
    local configured = UIManager:getTopmostVisibleWidget()
    assert(configured.title:find("Fixture", 1, true) and configured.buttons[1][3].text == "Synchronize now",
        "Configured WebDAV menu did not preserve the manual sync action")
    UIManager:close(configured)
    widget:onClose()
end

local function checkConfiguredActions(reader, output, finish)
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
        next.callback()
        assert(popup.dict_index == 2 and prev.enabled and not next.enabled)
        prev.callback()
        assert(popup.dict_index == 1)
        local ai = assert(toolbar:getButtonById("koa_dictionary_dictionary"))
        local more = assert(toolbar:getButtonById("koa_dictionary_more"))
        UIManager:forceRePaint()
        for _, button in ipairs({ prev, toolbar:getButtonById("vocabulary"), more, ai, next }) do
            assertOnScreen(button.dimen)
        end
        Device.screen:shot(output .. "/dictionary-navigation.png")
        more.callback()
        local menu = UIManager:getTopmostVisibleWidget()
        assert(not menu.cropping_widget and menu.title == "KOAssistant actions")
        for i, action in ipairs({ "wiki", "quick_define", "dictionary_deep" }) do
            assert(menu.buttons[i][1].id == "koa_dictionary_" .. action, "Action order changed")
        end
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary-ai-actions.png")
        local network = require("ui/network/manager")
        local run_online = network.runWhenOnline
        local attempts = 0
        network.runWhenOnline = function() attempts = attempts + 1 end
        local ok, err = pcall(function()
            menu.buttontable:getButtonById("koa_dictionary_quick_define").callback()
            assert(not UIManager:isWidgetShown(menu) and UIManager:isWidgetShown(popup))
            ai.callback()
        end)
        network.runWhenOnline = run_online
        assert(ok, err)
        assert(attempts == 2, "Both actions must invoke their original callbacks")
        popup:onClose()
        finish(true)
    end, finish)
end

return function(reader, point, output, finish)
    local mode = assert(os.getenv("KINDLE_VOCABULARY_MODE"))
    local function verify(popup)
        assert(popup.lookupword == "Reader" and popup.results[1].dict == "Test dictionary",
            "Unexpected dictionary result for " .. popup.lookupword .. ": " .. tostring(popup.results[1].dict))
        assert(not reader.highlight.highlight_dialog and reader.highlight.selected_text,
            "Dictionary must close the source menu and keep the book selection")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary.png")
        assert(not vocabularyRow("Reader"), "Dictionary lookup added a word without a manual action")
        local button = assert(popup.button_table:getButtonById("vocabulary"), "Missing Add to vocabulary builder")
        local toolbar = popup.button_table
        local ai = assert(toolbar:getButtonById("koa_dictionary_dictionary"))
        assert(#toolbar.buttons == 1 and #toolbar.buttons[1] == 2 and ai.text == "Dict AI",
            "A single result should only show the Vocabulary icon and Dict AI")
        assert(not ai.label_widget:isTruncated(), "Dict AI label is truncated")
        assert(button.icon == "hl.vocab", "Vocabulary does not reuse the highlight icon")
        assertOnScreen(button.dimen)
        assertOnScreen(ai.dimen)
        button.hold_callback()
        dismissNotification("Add to vocabulary builder")
        if mode == "manual-legacy" then
            local history = require("luadata"):open(DataStorage:getSettingsDir() .. "/lookup_history.lua", "LookupHistory")
            assert(history:readSetting("lookup_history")[1].word == "Historical", "Dictionary history was lost")
            assert(not vocabularyRow("Historical"), "Dictionary history was imported automatically")
            local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
            db:exec("BEGIN IMMEDIATE")
            local ok, err = pcall(button.callback)
            db:exec("ROLLBACK")
            db:close()
            assert(ok, err)
            dismissNotification("Error adding to vocabulary.")
            assert(not vocabularyRow("Reader") and button.icon == "hl.vocab",
                "A failed manual add left a row or changed the retry button")
        end
        if mode == "definition" then
            G_reader_settings:saveSetting("vocabulary_builder", {with_context = false})
            local annotations = #reader.annotation.annotations
            local notes = assert(package.loaded.vocab_notes)
            local menu = selectDefinition(popup)
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/dictionary-selection.png")
            local action = menu.buttons[1][4].callback
            local save_definition = notes.saveDefinition
            notes.saveDefinition = function() return nil, "injected definition write failure" end
            local ok, err = pcall(action)
            notes.saveDefinition = save_definition
            assert(ok, err)
            dismissNotification("Error adding to vocabulary.")
            assert(not vocabularyRow("Reader"), "Failed definition write created a vocabulary row")
            assert(#reader.annotation.annotations == annotations, "Failed definition write created a book note")

            action = selectDefinition(popup).buttons[1][4].callback
            local save_highlight = reader.highlight.saveHighlightFormatted
            reader.highlight.saveHighlightFormatted = function() return nil end
            ok, err = pcall(action)
            reader.highlight.saveHighlightFormatted = save_highlight
            assert(ok, err)
            dismissNotification("Saved to vocabulary builder, but the book note could not be saved.")
            local row = assert(vocabularyRow("Reader"), "First definition did not save")
            assert(#reader.annotation.annotations == annotations, "Failed book note created an annotation")

            selectDefinition(popup).buttons[1][4].callback()
            dismissNotification("Saved to vocabulary builder.")
            assert(row[2] == "Test book - Test author" and row[3] == "person")
            assert(row[4] == nil and row[5] == nil and row[6] == nil,
                "A selected definition retained context when Save context was off")
            assert(#reader.annotation.annotations == annotations + 1, "Book note was not saved")
            local source = reader.highlight.selected_text
            reader.highlight.selected_text = {text = "Unrelated"}
            local stale = selectDefinition(popup)
            assert(not stale.buttons[1][1].enabled, "Dictionary offered a note for an unrelated selection")
            stale.buttons[1][4].callback()
            dismissNotification("Saved to vocabulary builder.")
            assert(#reader.annotation.annotations == annotations + 1 and reader.highlight.selected_text.text == "Unrelated",
                "Vocabulary saved a note on a different selection")
            reader.highlight.selected_text = source
            popup:onClose()
            finish(true)
            return
        end

        button.callback()
        local row = assert(vocabularyRow("Reader"), "Manual dictionary action did not save")
        assert(row[2] == "Test book - Test author", "Dictionary action lost the book title or author")
        assert(button.icon == "check", "Saved word is missing its confirmation icon")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary-saved.png")
        button.hold_callback()
        dismissNotification("Remove from vocabulary builder")
        button.callback()
        local confirmation = UIManager:getTopmostVisibleWidget()
        assert(confirmation.text:find("Reader", 1, true) and vocabularyRow("Reader"),
            "Tap on the saved icon must ask before removing the word")
        confirmation:onClose()
        assert(vocabularyRow("Reader") and button.icon == "check")
        button.callback()
        confirmation = UIManager:getTopmostVisibleWidget()
        confirmation.ok_callback()
        UIManager:close(confirmation)
        assert(not vocabularyRow("Reader") and button.icon == "hl.vocab",
            "Confirmed removal did not restore the Add icon")
        button.callback()
        assert(vocabularyRow("Reader"), "Word could not be saved again after removal")
        local menu = selectDefinition(popup)
        local clear = popup.clearDictionaryHighlight
        local cleared = 0
        popup.clearDictionaryHighlight = function(self)
            cleared = cleared + 1
            return clear(self)
        end
        menu.buttons[1][3].callback()
        waitForLookup(reader, popup, function(child)
            assert(child.lookupword == "person")
            assert(not vocabularyRow("person"), "Nested lookup added a word without a manual action")
            assert(child.button_table:getButtonById("vocabulary"), "Nested dictionary has no Vocabulary button")
            assert(UIManager:isWidgetShown(popup) and not UIManager:isWidgetShown(menu) and cleared == 0)
            child:onClose()
            assert(cleared == 1 and #DictQuickLookup.window_list == 1 and UIManager:isWidgetShown(popup))
            popup:onClose()
            assert(#DictQuickLookup.window_list == 0, "Closed dictionaries retained in window_list")
            if mode == "manual-legacy" then
                checkAiDictionary(reader, output)
                checkVocabularyMenu(reader, output)
                checkConfiguredActions(reader, output, finish)
            else
                finish(true)
            end
        end, finish)
    end

    local ok, err = xpcall(function()
        reader.doc_props.title = "Test book"
        reader.doc_props.authors = "Test author"
        local highlight = reader.highlight
        highlight:onHold(nil, { pos = point })
        highlight:onHoldRelease()
        local dialog = assert(highlight.highlight_dialog)
        for _, button in ipairs(dialog.buttons[1]) do
            if button.icon == "hl.dict" then
                button.callback()
                return
            end
        end
        error("Highlight menu has no Dictionary action")
    end, debug.traceback)
    if not ok then finish(false, err); return end
    waitForLookup(reader, nil, verify, finish)
end
