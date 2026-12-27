local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/lifecycle/"
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")

local function pendingPageRequest(view)
    return view.requests and view.requests.pending or view.page_request
end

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
    local budget = os.getenv("KINDLE_LIFECYCLE_BUDGET") == "1"
    local passage = string.rep("The boat passed the lighthouse at dawn. ", 35)
    local translation = string.rep("Le bateau a passé le phare à l'aube. ", 25)
    local answer = "The lighthouse marks the entrance to the harbour.\n"
        .. "Sailors use it to find the channel after sunset."
    local windows = setmetatable({}, { __mode = "v" })
    local query = Trapper.dismissableRunInSubprocess
    local report = assert(io.open(output .. "/dialog-memory.tsv", "w"))
    report:write("round\trss_kib\tlua_kib\topen_fds\tretained_widgets")
    if budget then report:write("\tchild_processes\tcycle_ms") end
    report:write("\n")
    local cycle_ms = 0

    local function childCount()
        local children = assert(io.open("/proc/thread-self/children"))
        local _, count = children:read("*a"):gsub("%d+", "")
        children:close()
        return count
    end
    local round, expected_fds, note_index = 0
    local observed, first_in_round = 0, 1
    local session = {}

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

    local bookNoteCycle, translationCycle, dictionaryCycle, resultSelectionCycle = assert(loadfile(scenarioDir .. "reader.lua")){
        answer = answer, checkClosed = checkClosed, click = click, findEditor = findEditor,
        highlight = highlight, openBookNote = openBookNote, openTranslation = openTranslation,
        reader = reader, remember = remember, selectText = selectText, session = session,
        top = top,
    }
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

    local aiNoteCycle, reloadBook = assert(loadfile(scenarioDir .. "assistant.lua")){
        answer = answer, checkClosed = checkClosed, click = click, complete = complete,
        discardDraft = discardDraft, findEditor = findEditor, openBookNote = openBookNote,
        output = output, pendingPageRequest = pendingPageRequest, point = point, reader = reader,
        selectText = selectText, top = top,
    }
    local checkPageBrowser, checkPreviewRequests = assert(loadfile(scenarioDir .. "previews.lua")){
        checkClosed = checkClosed, click = click, complete = complete, measure = measure,
        openBookNote = openBookNote, pendingPageRequest = pendingPageRequest, reader = reader,
        top = top,
    }
    local function finishBudget()
        UIManager:tickAfterNext(function()
            local ok, err = xpcall(function()
                UIManager:forceRePaint()
                local rss, lua_kib, fd = measure()
                local children = childCount()
                local retained = next(windows) and 1 or 0
                report:write(("final\t%s\t%.1f\t%d\t%d\t%d\t0\n"):format(
                    rss, lua_kib, fd, retained, children))
                assert(fd == expected_fds and retained == 0 and children == 0,
                    "Window lifecycle left a descriptor, widget or child process after final cleanup")
                print("Measured 10 warmup and 100 window lifecycle cycles")
            end, debug.traceback)
            complete(ok, err)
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
            report:write(("%d\t%s\t%.1f\t%d\t%d"):format(round, rss, lua_kib, fd, retained))
            if budget then report:write(("\t%d\t%.3f"):format(childCount(), cycle_ms)) end
            report:write("\n")
            report:flush()
            if round == 10 then expected_fds = fd end
            if expected_fds then assert(fd == expected_fds, "Open descriptor count changed after warm-up") end
            if finished then
                return checkPreviewRequests(function()
                    checkPageBrowser(budget and finishBudget or function() aiNoteCycle(reloadBook) end)
                end)
            end
            first_in_round = observed + 1
            round = round + 1
            session.round = round
            local started = budget and time.now()
            bookNoteCycle()
            translationCycle()
            dictionaryCycle()
            resultSelectionCycle()
            if started then
                UIManager:forceRePaint()
                cycle_ms = time.to_ms(time.now() - started)
            end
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
            session.vocabulary_entry = notes.capture("Reader", nil, reader, assert(highlight.selected_text))
            assert(session.vocabulary_entry.source)
        end
        note_index = assert(highlight:saveHighlightFormatted(false))
        reader.annotation.annotations[note_index].note = "Fixture note kept on a normal highlight."
        highlight:onClose()
        UIManager:forceRePaint()
    end, debug.traceback)
    if ok then UIManager:tickAfterNext(step) else complete(ok, err) end
end
