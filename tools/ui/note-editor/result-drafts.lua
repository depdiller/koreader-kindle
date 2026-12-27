local Geom = require("ui/geometry")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")

return function(controls, record)
    local top, gesture, tap, button = controls.top, controls.gesture, controls.tap, controls.button
    local hold, selectWord, chooseAction = controls.hold, controls.selectWord, controls.chooseAction
    local sameStack, observeEditor, finishEditor = controls.sameStack, controls.observeEditor, controls.finishEditor

    local function selectResultWord(widget)
        local x, y = widget:_getXYForCharPos(4)
        local point = Geom:new{x = widget.dimen.x + x + 1, y = widget.dimen.y + y + math.floor(widget.line_height_px / 2)}
        gesture("hold", point)
        gesture("hold_release", point)
    end

    local function checkResult(reader, point, route, page_stack, position)
        local word, answer = "Gateway", "Sample"
        local result
        if route == "dictionary" then
            local menu = selectWord(reader, point, word)
            local dictionary = reader.dictionary
            local original = rawget(dictionary, "startSdcv")
            local enabled = dictionary.enabled_dict_names
            dictionary.enabled_dict_names = {"Fixture"}
            dictionary.startSdcv = function() return {{dict = "Fixture", word = word, definition = answer}} end
            local ok, err = pcall(tap, chooseAction(menu, "lookup_book_selection", "Dictionary", "hl.dict"))
            dictionary.startSdcv = original
            dictionary.enabled_dict_names = enabled
            if not ok then error(err, 0) end
            result = top()
            assert(result.lookupword == word)
            selectResultWord(result.stw_widget.text_widget)
            tap(button(assert(result._definition_popup), "book_note"))
        elseif route == "translate" then
            selectWord(reader, point, word)
            local query = Trapper.dismissableRunInSubprocess
            Trapper.dismissableRunInSubprocess = function() return true, {{{answer, word}}, nil, "en"} end
            local ok, err = pcall(Translator._showTranslation, Translator, word, true, "en", "en", true)
            Trapper.dismissableRunInSubprocess = query
            if not ok then error(err, 0) end
            UIManager:forceRePaint()
            result = top()
            assert(result.context.original == word)
            tap(result.titlebar.left_button)
            tap(button(assert(result.child), "book_note"))
        else
            local selection = hold(reader, point, word)
            reader.highlight:clear()
            local Viewer = require("koassistant_chatgptviewer")
            result = Viewer:new{
                title = "Explain", text = answer, original_highlighted_text = word,
                selection_data = selection, render_markdown = false, _ui = reader,
                configuration = {document_path = reader.document.file, features = {}},
            }
            UIManager:show(result)
            UIManager:forceRePaint()
            selectResultWord(result.scroll_text_w.text_widget)
            tap(button(assert(result._text_selection_popup), "book_note"))
        end
        local dialog, keyboard = observeEditor(route, answer, "!", "editor-" .. route)
        local draft_index
        for index, item in ipairs(reader.annotation.annotations) do
            if item.text == word then
                assert(not draft_index and item.drawer == "none")
                draft_index = index
                record(route .. "-draft", index, item.text, item.note, item.drawer, item.pos0, item.pos1)
            end
        end
        assert(draft_index, "No draft annotation for " .. route)
        local previous = {result}
        for _, widget in ipairs(page_stack) do previous[#previous + 1] = widget end
        finishEditor(reader, route, "cancel", dialog, keyboard, previous, result, position)
        result:onClose()
        UIManager:forceRePaint()
        assert(top() == reader and sameStack(page_stack) and not reader.highlight.selected_text,
            "Closing " .. route .. " left an unexpected surface or selection")
    end

    return checkResult
end
