local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

return function(reader, output, controls)
    local gesture, center, tapButton = controls.gesture, controls.center, controls.tapButton
    local gotoPage = controls.gotoPage
    local highlight = reader.highlight
    gotoPage(reader, 1)
    reader.paging:onToggleReflow()
    UIManager:forceRePaint()
    assert(reader.document.configurable.text_wrap == 1)
    local kopt = require("document/koptinterface")
    local lines = assert(kopt:getReflowedTextBoxesFromScratch(reader.document, 1))
    local first_line = assert(lines[1])
    local first_word = assert(first_line[1])
    local rect = reader.view:pageToScreenTransform(1, Geom:new{
        x = first_word.x0, y = first_line.y0, w = first_word.x1 - first_word.x0,
        h = first_line.y1 - first_line.y0,
    })
    local point = center(assert(rect, "Reflowed PDF word is outside the viewport"))
    gesture("hold", point)
    local selection = assert(highlight.selected_text)
    local word = assert(selection.text:match("^%a+"), "No reflowed PDF word was selected")
    local expected = assert(reader.view:pageToScreenTransform(1, selection.sboxes[1]))
    local native = selection.pboxes[1]
    local misplaced = reader.view:pageToScreenTransform(1, native)
    assert(not misplaced or misplaced.x ~= expected.x or misplaced.y ~= expected.y,
        "Expected different PDF coordinates after reflow")
    gesture("hold_release", point)
    Device.screen:shot(output .. "/pdf-reflow-selection.png")

    local lookup = reader.dictionary.onLookupWord
    local function verify(box, index)
        local lookup_count = 0
        reader.dictionary.onLookupWord = function(_, text, _, boxes, source)
            lookup_count = lookup_count + 1
            assert(source == highlight and text == word)
            local actual = assert(boxes[1], "Reflowed PDF word has no dictionary anchor")
            assert(actual.x == box.x and actual.y == box.y and actual.w == box.w and actual.h == box.h,
                ("Wrong reflowed PDF anchor: %s vs %s"):format(tostring(actual), tostring(box)))
        end
        tapButton(assert(highlight.highlight_dialog), "lookup_book_selection")
        reader.dictionary.onLookupWord = lookup
        assert(lookup_count == 1)
        highlight:clear()
        if index then assert(highlight:getHighlightVisibleBoxes(index)) end
    end
    verify(expected)

    gesture("hold", point)
    gesture("hold_release", point)
    tapButton(highlight.highlight_dialog, "save_book_highlight")
    local index = #reader.annotation.annotations
    local visible = assert(highlight:getHighlightVisibleBoxes(index))
    local saved_box = assert(reader.view:pageToScreenTransform(1, visible[1]))
    gesture("tap", center(saved_box))
    local editor = UIManager:getTopmostVisibleWidget()
    assert(editor ~= reader and editor.buttons[1][6].text == "…")
    gesture("tap", center(editor.buttontable.buttons_layout[1][6].dimen))
    verify(saved_box, index)
end
