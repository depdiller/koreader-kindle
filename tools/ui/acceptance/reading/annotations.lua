local UI = require("ui/uimanager")

return function(controls)
    local top, tap, trace, toolbar = controls.top, controls.tap, controls.trace, controls.toolbar

    local function editor(h, index)
        h:showHighlightDialog(index)
        local dialog = top()
        assert(dialog.name == "edit_highlight_dialog")
        return dialog, dialog.buttontable.buttons_layout[1]
    end

    local function styles(reader, index, mode, probe)
        local h, item = reader.highlight, reader.annotation.annotations[index]
        for n, style in ipairs({"invert", "strikeout", "underscore", "lighten"}) do
            local _, row = editor(h, index)
            local picker = tap(row[2])
            local option = picker.buttontable.buttons_layout[5-n][1]
            assert(option.text and option.enabled)
            probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-choose-" .. style, trace(picker))
            tap(option, true)
            assert(item.drawer == style and not UI:isWidgetShown(picker), style)
            local dialog, controls = editor(h, index)
            assert((controls[3].enabled ~= false) == (style ~= "invert"))
            assert(#controls == 6 and controls[6].text == "…")
            probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-style-" .. style,
                item.drawer .. ":" .. trace(dialog))
            local more = tap(controls[6], true)
            assert(more == h.highlight_dialog and more:getButtonById("extend_book_selection").enabled)
            toolbar(more)
            assert(not more:getButtonById("save_book_highlight").enabled)
            probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-more-" .. style, trace(more))
            h:onClose()
            top()
        end
        local _, row = editor(h, index)
        local palette = tap(row[3])
        local group = palette.widget_frame[1]
        local table_widget = group[2][1][1]
        local apply = group[3][1].buttons_layout[1][2]
        local colors = {"red", "orange", "yellow", "green", "olive", "cyan", "blue", "purple", "gray"}
        assert(#table_widget.radio_buttons_layout == #colors)
        for i, color in ipairs(colors) do
            local choice = table_widget.radio_buttons_layout[i][1]
            assert(choice.provider == color)
            tap(choice, i % 2 == 0)
            assert(table_widget.checked_button == choice, color)
            tap(apply)
            assert(item.color == color and top() == palette, color)
            probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-color-" .. color,
                item.drawer .. ":" .. item.color .. ":" .. palette.row)
        end
        palette:onClose()
        top()
    end

    local function overlap(reader, source, probe)
        local h, list = reader.highlight, reader.annotation.annotations
        assert(#list == 0)
        local indices = {}
        for i = 1, 24 do
            local selection = require("util").tableDeepCopy(source)
            selection.text = string.format("Reader %02d — shared passage", i)
            if i % 2 == 0 then selection.note = "Annotation number " .. i end
            h.selected_text = selection
            assert(h:saveHighlightFormatted(false, "lighten"))
            indices[i] = i
        end
        h:clear()
        top()
        assert(#list == #indices)
        for i, item in ipairs(list) do
            h:showChooseHighlightDialog(indices)
            local chooser = top()
            local crop = assert(chooser.cropping_widget, "Mixed list should scroll")
            crop:scrollToRatio(nil, (i - 0.5) / #list)
            top()
            local button = chooser.buttontable.buttons_layout[i][1]
            local kind = item.note and "note" or "highlight"
            local expected = reader.bookmark.display_prefix[kind] .. item.text
            assert(button.text == expected and button.enabled, expected)
            local box, frame = button.dimen, chooser:getContentSize()
            assert(box.y >= frame.y and box.y + box.h <= frame.y + frame.h, "Clipped row " .. i)
            probe("reader.saved-highlight/overlap-chooser", "mixed-row-" .. i,
                table.concat({button.text, box.x, box.y, box.w, box.h}, ":"))
            local result = tap(button, i % 4 < 2)
            assert(not UI:isWidgetShown(chooser))
            if item.note then
                assert(result.annotation_item == item and result.text == item.note)
                probe("reader.saved-highlight/overlap-chooser", "mixed-note-" .. i, result.text)
                result:onClose()
            else
                assert(result.name == "edit_highlight_dialog")
                local menu = tap(result.buttontable.buttons_layout[1][6])
                assert(h.selected_text.text == item.text and h.highlight_dialog == menu)
                probe("reader.saved-highlight/overlap-chooser", "mixed-highlight-" .. i,
                    h.selected_text.text .. ":" .. trace(menu))
                h:onClose()
            end
            top()
        end
        for i = #list, 1, -1 do h:deleteHighlight(i) end
        assert(#list == 0)
    end

    return styles, overlap
end
