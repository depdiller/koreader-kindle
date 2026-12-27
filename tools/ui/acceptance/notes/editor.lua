local UI = require("ui/uimanager")
local Event = require("ui/event")

return function(controls)
    local top, rect, tap, key, row = controls.top, controls.rect, controls.tap, controls.key, controls.row
    local editor, keyboard, save = controls.editor, controls.keyboard, controls.save

    local function newNote(reader, point)
        local h = reader.highlight
        h:onHold(nil, {pos = point})
        assert(h.selected_text.text == "Reader")
        h:onHoldRelease()
        UI:forceRePaint()
        local menu = h.highlight_dialog
        for i, buttons in ipairs(menu.buttons) do
            for j, spec in ipairs(buttons) do
                if spec.icon == "hl.note" or spec.text == "Add note…" then
                    -- The annotation timestamp is displayed in the editor header.
                    local source = reader.annotation
                    local previous, add = rawget(source, "addItem"), source.addItem
                    source.addItem = function(self, item)
                        item.datetime = "2024-01-01 10:00:00"
                        return add(self, item)
                    end
                    local ok, trace = pcall(tap, menu.buttontable.buttons_layout[i][j])
                    source.addItem = previous
                    if not ok then error(trace, 0) end
                    return editor(), trace
                end
            end
        end
        error("Missing Add note")
    end

    local function editNotes(reader, point, probe)
        local items = reader.annotation.annotations
        assert(#items == 0)
        for _, action in ipairs({"cancel", "hide-cancel", "empty-save"}) do
            local draft = newNote(reader, point)
            local kb = draft._input_widget.keyboard
            assert(UI:isWidgetShown(kb))
            if action == "hide-cancel" then
                draft:onCloseKeyboard()
                assert(not draft:isKeyboardVisible())
            end
            local tap_box = action == "empty-save" and save(draft) or tap(key(draft, "close"))
            assert(#items == 0 and not UI:isWidgetShown(draft) and not UI:isWidgetShown(kb)
                and top() == reader, "Dismissed draft retained an annotation or a window")
            probe("notes.editor/new-edit-and-keyboard", "draft-" .. action, tap_box)
        end
        local edit, trace = newNote(reader, point)
        assert(edit:getInputText() == "")
        probe("notes.editor/new-edit-and-keyboard", "note-empty", trace .. "/" .. keyboard(edit))
        local languages = {}
        for lang in pairs(edit._input_widget.keyboard.lang_to_keyboard_layout) do
            languages[#languages+1] = lang
        end
        table.sort(languages)
        for _, lang in ipairs(languages) do
            edit._input_widget.keyboard:setKeyboardLayout(lang)
            local kb = edit._input_widget.keyboard
            assert(kb:getKeyboardLayout() == lang and #kb.layout > 0 and edit:getInputText() == "")
            probe("notes.editor/new-edit-and-keyboard", "note-layout-" .. lang:lower():gsub("_","-"),
                lang .. "/" .. #kb.layout .. "/" .. keyboard(edit))
        end
        edit._input_widget.keyboard:setKeyboardLayout("en")
        for _, mode in ipairs({"Shift", "Sym", "Shift", "ABC"}) do
            local kb = edit._input_widget.keyboard
            local layer = kb.keyboard_layer
            kb:setLayer(mode)
            assert(layer ~= kb.keyboard_layer)
            probe("notes.editor/new-edit-and-keyboard", "note-layer-" .. kb.keyboard_layer,
                mode .. "/" .. keyboard(edit))
        end
        edit.fullscreen = true
        edit:reinit()
        assert(edit.covers_fullscreen and edit.dialog_frame)
        probe("notes.editor/new-edit-and-keyboard", "note-fullscreen", keyboard(edit))
        trace = save(edit)
        assert(#items == 0 and not UI:isWidgetShown(edit) and top() == reader)
        probe("notes.editor/new-edit-and-keyboard", "note-empty-save", trace .. "/" .. #items)
        edit = newNote(reader, point)
        trace = tap(edit.button_table.buttons_layout[1][2])
        assert(edit:getInputText() == items[1].text)
        probe("notes.editor/new-edit-and-keyboard", "note-paste", trace .. "/" .. keyboard(edit))
        local body = ("A long note with a final line.\n"):rep(60) .. "Last line."
        edit:setInputText(body, true)
        trace = tap(key(edit,"book_passage"))
        local passage = top()
        assert(passage.text == items[1].text and not edit:isKeyboardVisible())
        probe("notes.editor/preview-and-save-failure", "note-draft-passage", trace .. "/" .. #passage.text)
        passage:onClose()
        assert(edit:getInputText() == body)
        probe("notes.editor/new-edit-and-keyboard", "note-draft-return", #body .. "/" .. keyboard(edit))
        trace = save(edit)
        assert(#items == 1 and items[1].note == body and items[1].drawer == "none")
        probe("notes.editor/new-edit-and-keyboard", "note-marker", trace .. "/" .. items[1].drawer)
        edit = newNote(reader, point)
        UI:sendEvent(Event:new("TextInput", "B"))
        assert(edit:getInputText() == "B")
        save(edit)
        assert(#items == 2)
        for i,item in ipairs(items) do
            item.datetime = "2024-01-01 10:00:0" .. i
            item.datetime_updated = nil
        end
        if items[1].note ~= body then items[1],items[2] = items[2],items[1] end
        items[1].text = ("The full original text. "):rep(80)
        reader.highlight:showChooseHighlightDialog({1,2})
        local nav = top()
        assert(nav.text == body and nav.passage_button_table)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-long", tostring(#nav.text))
        trace = tap(nav.passage_button_table:getButtonById("full_book_passage"))
        assert(top().text == items[1].text and UI:isWidgetShown(nav))
        probe("notes.view-and-bookmarks/note-full-passage-and-source-menu", "note-full-source", trace .. "/" .. #top().text)
        top():onClose()
        assert(top() == nav)
        trace = tap(key(nav,"next_note"))
        nav = top()
        assert(nav.text == "B")
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-next", trace .. "/" .. nav.text)
        trace = tap(key(nav,"previous_note"))
        nav = top()
        assert(nav.text == body)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-previous", trace .. "/" .. #nav.text)
        trace = tap(key(nav,"edit_book_note"))
        edit = editor()
        assert(edit:getInputText() == body)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-edit", trace .. "/" .. keyboard(edit))
        trace = tap(key(edit,"close"))
        assert(top() == nav and not edit:isKeyboardVisible())
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-cancel", trace)
        trace = tap(nav.titlebar.left_button)
        assert(top():getButtonById("remove_book_note"))
        probe("notes.view-and-bookmarks/note-full-passage-and-source-menu", "note-menu", trace)
        trace = tap(top():getButtonById("remove_book_note"))
        assert(top().text == "Remove this note?")
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-confirm", trace .. "/" .. top().text)
        UI:close(top())
        nav:onClose()
        reader.bookmark:showBookmarkDetails(1)
        local details = top()
        UI:forceRePaint()
        assert(details.note_context)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-details", rect(details.frame.dimen))
        trace = tap(key(details,"full_book_passage"))
        assert(top().text == items[1].text)
        probe("notes.view-and-bookmarks/note-full-passage-and-source-menu", "bookmark-full", trace)
        top():onClose()
        trace = tap(row(details,1,3))
        details = top()
        assert(details.buttons_table[1][2].enabled and not details.buttons_table[1][3].enabled)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-next", trace)
        trace = tap(row(details,3,2))
        edit = editor()
        assert(edit:getInputText() == "B")
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-edit", trace .. "/" .. keyboard(edit))
        tap(key(edit,"close"))
        assert(top() == details)
        trace = tap(row(details,1,2))
        assert(top() ~= details and not top().buttons_table[1][2].enabled)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-previous", trace)
        trace = tap(row(top(),1,4))
        assert(top().text == "B")
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-last", trace)
        trace = tap(row(top(),2,2))
        edit = editor()
        assert(edit:getInputText() == "Reader")
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-text", trace .. "/" .. keyboard(edit))
        edit:setInputText("Changed",true)
        local layout = edit.button_table.buttons_layout
        trace = tap(layout[#layout][2])
        assert(items[2].text_edited and items[2].text == "Changed" and top().note_context)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-save", trace .. "/" .. items[2].text)
        trace = tap(row(top(),2,1))
        assert(not items[2].text_edited and items[2].text == "Reader")
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-reset", trace .. "/" .. items[2].text)
        trace = tap(row(top(),1,1))
        assert(top().text == body)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-first", trace)
        trace = tap(row(top(),4,1))
        assert(top() == reader)
        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-go", trace)
        assert(reader.rolling.mark_func)
    end

    return editNotes
end
