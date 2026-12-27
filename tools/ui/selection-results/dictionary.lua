local DictQuickLookup = require("ui/widget/dictquicklookup")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

return function(session, original_stardict)
    local reader, point, output, screen = session.reader, session.point, session.output, session.screen
    local highlight, dictionary, top, gesture = session.highlight, session.dictionary, session.top, session.gesture
    local selectWord, pressIcon, assertCleared = session.selectWord, session.pressIcon, session.assertCleared
    local closeResult = session.closeResult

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
end
