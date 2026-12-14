local UIManager = require("ui/uimanager")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function click(buttons, id)
    assert(buttons:getButtonById(id), "Missing action " .. id).callback()
end

local function checkClosed(widget, label)
    assert(not UIManager:isWidgetShown(widget), label .. " stayed open after its owner closed")
end

local function measure()
    collectgarbage("collect")
    collectgarbage("collect")
    local status = assert(io.open("/proc/self/status"))
    local rss = assert(status:read("*a"):match("VmRSS:%s+(%d+)"))
    status:close()
    local fd = 0
    for name in lfs.dir("/proc/self/fd") do
        if tonumber(name) then fd = fd + 1 end
    end
    return rss, collectgarbage("count"), fd
end

return function(reader, point, output, finish)
    local highlight = reader.highlight
    local max_rounds = assert(tonumber(os.getenv("KINDLE_LIFECYCLE_CYCLES")))
    local passage = string.rep("The boat passed the lighthouse at dawn. ", 35)
    local translation = string.rep("Le bateau a passé le phare à l'aube. ", 25)
    local answer = "The lighthouse marks the entrance to the harbour.\n"
        .. "Sailors use it to find the channel after sunset."
    local windows = setmetatable({}, { __mode = "v" })
    local query = Trapper.dismissableRunInSubprocess
    local report = assert(io.open(output .. "/dialog-memory.tsv", "w"))
    report:write("round\trss_kib\tlua_kib\topen_fds\tretained_widgets\n")
    local round, expected_fds, note_index = 0
    local observed, first_in_round = 0, 1
    local vocabulary_entry
    local word_saved = false

    local function remember(widget)
        observed = observed + 1
        windows[observed] = widget
        return widget
    end

    local function selectText(widget, through_char)
        local function gesture(name, char)
            local x, y = widget:_getXYForCharPos(char)
            UIManager:sendEvent(Event:new("Gesture", {
                ges = name,
                pos = Geom:new{
                    x = widget.dimen.x + x + 1,
                    y = widget.dimen.y + y + math.floor(widget.line_height_px / 2),
                },
                time = time.now(),
            }))
        end
        gesture("hold", 6)
        if through_char then gesture("hold_pan", through_char) end
        gesture("hold_release", through_char or 6)
        UIManager:forceRePaint()
        assert(widget.highlight_rects, "Result selection did not highlight its text")
        if through_char then
            assert(#widget.highlight_rects > 1, "Expected a selection across multiple lines")
        end
    end

    local function openBookNote()
        highlight:showHighlightNoteOrDialog(note_index)
        local note = remember(top())
        assert(note.annotation_item == reader.annotation.annotations[note_index])
        UIManager:forceRePaint()
        return note
    end

    local function openTranslation(from_highlight)
        if from_highlight then highlight:onHold(nil, { pos = point }) end
        Trapper.dismissableRunInSubprocess = function()
            return true, { { { translation, passage } }, nil, "fr" }
        end
        local ok, err = pcall(Translator._showTranslation, Translator, passage, true, "fr", "en",
            from_highlight, not from_highlight and note_index or nil)
        Trapper.dismissableRunInSubprocess = query
        if not ok then error(err, 0) end
        local view = remember(top())
        assert(view.context.original == passage)
        UIManager:forceRePaint()
        return view
    end

    local function findEditor()
        for widget in UIManager:topdown_widgets_iter() do
            if widget.getInputText then return widget end
        end
    end

    local function bookNoteCycle()
        local note = openBookNote()
        local branch = (round - 1) % 5
        if branch == 0 then
            click(note.button_table, "edit_book_note")
        else
            note:onShowMenu()
            click(remember(top()).buttontable, "highlight_menu")
            local toolbar = remember(assert(note._highlight_menu))
            local button = ({ 2, 3, 4, 6 })[branch]
            toolbar.buttontable.buttons_layout[1][button].callback()
            checkClosed(toolbar, "Highlight toolbar")
        end
        local child = remember(findEditor() or top())
        assert(child ~= note and child ~= reader, "Highlight or note action opened no window")
        UIManager:forceRePaint()
        -- On alternate rounds, use the normal Back path and check that it returns to the same note.
        if round % 2 == 0 then
            if child.getInputText then child:onCloseDialog() else child:onClose() end
            assert(top() == note, "Closing the child did not restore the same Book note")
        end
        note:onClose()
        checkClosed(child, "Book-note action")
        assert(top() == reader and not highlight.highlight_dialog, "Book note left a dialog or keyboard open")
    end

    local function translationCycle()
        local view = openTranslation()
        local child, nested
        if round % 2 == 0 then
            view:showOriginal()
            child = remember(assert(view.child))
            UIManager:forceRePaint()
            if round % 4 == 0 then
                click(child.button_table, "find")
            else
                child:onShowMenu()
            end
            nested = remember(top())
            assert(nested ~= child, "The original viewer did not open a child")
        else
            view:addBookNote("Temporary edit")
            child = remember(assert(findEditor()))
            assert(child.getInputText, "Translate did not open the note editor")
        end
        UIManager:forceRePaint()
        view:onClose()
        checkClosed(child, "Translate child")
        if nested then checkClosed(nested, "Original-viewer child") end
        assert(top() == reader, "Translate left a dialog or keyboard open")
    end

    local function dictionaryCycle()
        reader.dictionary:showDict("Reader", {
            { dict = "Fixture", word = "Reader", definition = "One who reads." },
        }, nil, nil, nil, { entry = vocabulary_entry })
        local dictionary = remember(top())
        assert(dictionary.lookupword == "Reader")
        if not word_saved then
            click(dictionary.button_table, "vocabulary")
            word_saved = true
        end
        if dictionary.openVocabularyCards then
            UIManager:forceRePaint()
            local badge = assert(dictionary._vocabulary_status_hit)
            local point = Geom:new{ x = badge.x + math.floor(badge.w / 2), y = badge.y + math.floor(badge.h / 2) }
            UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = point, time = time.now() }))
        else
            click(dictionary.button_table, "vocabulary")
        end
        local card = remember(top())
        assert(card ~= dictionary and card.title == "Reader")
        UIManager:forceRePaint()
        if round % 2 == 0 then UIManager:close(dictionary) else dictionary:onClose() end
        checkClosed(card, "Vocabulary card")
        assert(top() == reader and #DictQuickLookup.window_list == 0 and not reader.dictionary.dict_window,
            "Dictionary retained the closed article")
    end

    local function resultSelectionCycle()
        reader.dictionary:showDict("Reader", {
            { dict = "Fixture", word = "Reader", definition = answer },
        })
        local dictionary = remember(top())
        UIManager:forceRePaint()
        local inner = dictionary.stw_widget.text_widget
        selectText(inner, round % 2 == 0 and 64 or nil)
        local menu = remember(assert(dictionary._definition_popup))
        assert(menu:getButtonById("save_definition"))
        menu:onClose()
        assert(not dictionary._definition_popup and inner.highlight_clear_and_redraw_action and top() == dictionary,
            "Dictionary did not schedule clearing the selection after closing its menu")
        dictionary:onClose()
        checkClosed(menu, "Dictionary selection menu")
        assert(not inner.highlight_clear_and_redraw_action,
            "Closing Dictionary left a delayed redraw of its definition")

        local Viewer = require("koassistant_chatgptviewer")
        local viewer = remember(Viewer:new{
            title = "Explain", text = answer, render_markdown = false,
            original_highlighted_text = "the lighthouse",
            _ui = reader, _plugin = reader.koassistant,
            configuration = { features = {} },
        })
        UIManager:show(viewer)
        UIManager:forceRePaint()
        inner = viewer.scroll_text_w.text_widget
        selectText(inner, round % 2 == 0 and 64 or nil)
        menu = remember(assert(viewer._text_selection_popup))
        assert(menu:getButtonById("save_definition"))
        if round % 2 == 1 then
            menu:onClose()
            assert(not viewer._text_selection_popup and not inner.highlight_rects and top() == viewer,
                "KOAssistant kept the selected text after closing its menu")
        end
        UIManager:close(viewer)
        checkClosed(menu, "KOAssistant selection menu")
        assert(not viewer._text_selection_popup and top() == reader,
            "KOAssistant retained the menu after closing its answer")
    end

    local function discardDraft()
        local annotation = reader.annotation.annotations
        local count = #annotation
        local view = openTranslation(true)
        view:addBookNote("Temporary new note")
        local child = assert(findEditor())
        assert(#annotation == count + 1 and child:getInputText() == "Temporary new note")
        view:onClose()
        checkClosed(child, "New book-note editor")
        assert(#annotation == count and top() == reader, "Closing Translate retained an unsaved annotation")
    end

    local function complete(ok, err)
        report:close()
        finish(ok, err)
    end

    local function reloadBook()
        discardDraft()
        local note = openBookNote()
        click(note.button_table, "view_note_page")
        local preview = assert(note._book_passage)
        assert(UIManager:isWidgetShown(preview))
        reader:reloadDocument(function()
            checkClosed(note, "Previous book note")
            checkClosed(preview, "Previous page preview")
            assert(not preview.image and not preview.page_request and not preview.page_timeout,
                "Page preview retained resources after closing its document")
        end, true, function()
            UIManager:nextTick(function()
                local ok, err = xpcall(function()
                    assert(ReaderUI.instance and ReaderUI.instance ~= reader and not reader.document)
                    checkClosed(note, "Previous book note")
                    checkClosed(preview, "Previous page preview")
                end, debug.traceback)
                complete(ok, err)
            end)
        end)
    end

    local function step()
        local finished = round == max_rounds
        local ok, err = xpcall(function()
            UIManager:forceRePaint()
            local rss, lua_kib, fd = measure()
            local retained = 0
            for index in pairs(windows) do
                retained = retained + 1
                assert(index >= first_in_round, "Closed widget retained from an earlier round")
            end
            report:write(("%d\t%s\t%.1f\t%d\t%d\n"):format(round, rss, lua_kib, fd, retained))
            report:flush()
            if round == 10 then expected_fds = fd end
            if expected_fds then assert(fd == expected_fds, "Open descriptor count changed after warm-up") end
            if finished then return reloadBook() end
            first_in_round = observed + 1
            round = round + 1
            bookNoteCycle()
            translationCycle()
            dictionaryCycle()
            resultSelectionCycle()
        end, debug.traceback)
        if not ok then
            complete(ok, err)
        elseif not finished then
            UIManager:tickAfterNext(step)
        end
    end

    local ok, err = xpcall(function()
        highlight:onHold(nil, { pos = point })
        if reader.dictionary then
            local notes = assert(package.loaded.vocab_notes)
            vocabulary_entry = notes.capture("Reader", nil, reader, assert(highlight.selected_text))
            assert(vocabulary_entry.source)
        end
        note_index = assert(highlight:saveHighlightFormatted(false))
        reader.annotation.annotations[note_index].note = "Fixture note kept on a normal highlight."
        highlight:onClose()
        UIManager:forceRePaint()
    end, debug.traceback)
    if ok then UIManager:tickAfterNext(step) else complete(ok, err) end
end
