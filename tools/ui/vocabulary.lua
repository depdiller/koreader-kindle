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
        SELECT vocabulary.word, title.name, vocabulary.note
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

local function selectDefinition(popup)
    local inner = assert(popup.stw_widget.text_widget)
    -- Character 5 of "A person who reads." is inside the word "person".
    local x, y = inner:_getXYForCharPos(5)
    local point = Geom:new{ x = inner.dimen.x + x, y = inner.dimen.y + y + 3 }
    popup:handleEvent(Event:new("Gesture", { ges = "hold", pos = point, time = time.now() }))
    popup:handleEvent(Event:new("Gesture", { ges = "hold_release", pos = point, time = time.now() }))
    local menu = UIManager:getTopmostVisibleWidget()
    assert(menu ~= popup and menu.buttons[1][3].icon == "hl.dict"
        and menu.buttons[1][4].icon == "hl.vocab", "Definition menu did not open")
    return menu
end

local function dismissNotification(text)
    local notification = UIManager:getTopmostVisibleWidget()
    assert(notification and notification.text == text, "Unexpected vocabulary notification")
    UIManager:close(notification)
end

return function(reader, point, output, finish)
    local mode = assert(os.getenv("KINDLE_VOCABULARY_MODE"))
    local function verify(popup)
        assert(popup.lookupword == "Reader" and popup.results[1].dict == "Test dictionary",
            "Unexpected dictionary result for " .. popup.lookupword .. ": " .. tostring(popup.results[1].dict))
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary.png")
        local button = popup.button_table.button_by_id.vocabulary
        if mode == "automatic" then
            assert(not button, "Manual button was visible with automatic vocabulary enabled")
            assert(vocabularyRow("Reader"), "Automatic lookup did not save its word")
            popup:onClose()
            finish(true)
            return
        end

        assert(button, "Missing Add to vocabulary builder")
        if mode == "definition" then
            assert(not vocabularyRow("Reader"), "Vocabulary fixture already had a stored word")
            local annotations = #reader.annotation.annotations
            local notes = assert(package.loaded.vocab_notes)
            local action = selectDefinition(popup).buttons[1][4].callback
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
            assert(row[2] == "Test book - Test author" and row[3] == "person")
            assert(#reader.annotation.annotations == annotations + 1, "Book note was not saved")
            popup:onClose()
            finish(true)
            return
        end

        button.callback()
        local row = assert(vocabularyRow("Reader"), "Manual dictionary action did not save")
        assert(row[2] == "Test book - Test author", "Dictionary action lost the book title or author")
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
            assert(UIManager:isWidgetShown(popup) and not UIManager:isWidgetShown(menu) and cleared == 0)
            child:onClose()
            assert(cleared == 1 and #DictQuickLookup.window_list == 1 and UIManager:isWidgetShown(popup))
            popup:onClose()
            assert(#DictQuickLookup.window_list == 0, "Closed dictionaries retained in window_list")
            finish(true)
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
