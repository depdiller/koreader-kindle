local UIManager = require("ui/uimanager")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local ReaderUI = require("apps/reader/readerui")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local lfs = require("libs/libkoreader-lfs")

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
    local windows = setmetatable({}, { __mode = "v" })
    local query = Trapper.dismissableRunInSubprocess
    local report = assert(io.open(output .. "/dialog-memory.tsv", "w"))
    report:write("round\trss_kib\tlua_kib\topen_fds\tretained_widgets\n")
    local round, expected_fds, note_index = 0
    local observed, first_in_round = 0, 1
    local word_saved = false

    local function remember(widget)
        observed = observed + 1
        windows[observed] = widget
        return widget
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
        })
        local dictionary = remember(top())
        assert(dictionary.lookupword == "Reader")
        if not word_saved then
            click(dictionary.button_table, "vocabulary")
            word_saved = true
        end
        click(dictionary.button_table, "vocabulary")
        local card = remember(top())
        assert(card ~= dictionary and card.title == "Reader")
        UIManager:forceRePaint()
        if round % 2 == 0 then UIManager:close(dictionary) else dictionary:onClose() end
        checkClosed(card, "Vocabulary card")
        assert(top() == reader and #DictQuickLookup.window_list == 0 and not reader.dictionary.dict_window,
            "Dictionary retained the closed article")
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
        end, debug.traceback)
        if not ok then
            complete(ok, err)
        elseif not finished then
            UIManager:tickAfterNext(step)
        end
    end

    local ok, err = xpcall(function()
        highlight:onHold(nil, { pos = point })
        note_index = assert(highlight:saveHighlightFormatted(false))
        reader.annotation.annotations[note_index].note = "Fixture note kept on a normal highlight."
        highlight:onClose()
        UIManager:forceRePaint()
    end, debug.traceback)
    if ok then UIManager:tickAfterNext(step) else complete(ok, err) end
end
