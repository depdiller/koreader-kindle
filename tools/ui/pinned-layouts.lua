-- Extra scenario after the normal highlight cycle. Run with check_pinned_layouts.py.
local ReaderUI = require("apps/reader/readerui")
local UI = require("ui/uimanager")
local screen = require("device").screen
local time = require("ui/time")
local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/"
local scenario = directory .. "pinned-layouts/"

local function top()
    return UI:getTopmostVisibleWidget()
end

-- Keep KOReader's event loop available while sdcv is running or a dialog is closing.
local function await(label, predicate)
    local deadline = time.now() + time.s(10)
    repeat
        UI:forceRePaint()
        local result = predicate()
        if result then return result end
        coroutine.yield()
    until time.now() >= deadline
    local widget = top() or {}
    error("Timed out waiting for " .. label .. ", top = "
        .. tostring(widget.lookupword or widget.title or widget.text or widget.name))
end

local function pdf(test)
    local filename = assert(os.getenv("KINDLE_SELECTION_PDF"))
    test.reader:onClose()
    ReaderUI:doShowReader(filename)
    local reader = await("fixture PDF", function()
        local owner = ReaderUI.instance
        if owner and owner.paging and owner.document.file == filename and top() == owner then return owner end
    end)
    test.reader = reader
    reader.view:onSetScrollMode(false)
    UI:forceRePaint()
    test.tracePDF()
    test.shot("pdf-reader")
    local controls = dofile(scenario .. "controls.lua")(test)
    local word = controls.word("Anchorage")
    local view = controls.lookup("Anchorage")
    controls.tap(controls.header(view, "Pin"), "Pin PDF")
    assert(test.pin.current(reader).view == view)
    controls.tapText("begins")
    local entry = await("second PDF word", function()
        local panel = test.pin.current(reader)
        if panel and panel.view == top() and panel.text == "begins" then return panel.view end
    end)
    local mark = reader.highlight.selected_text
    assert(mark.text == "begins" and mark.pboxes and reader.view.highlight.temp[1])
    assert(#entry.results == 2, "Both dictionaries must be reachable")
    test.shot("pdf")
    local first = entry.dict_index
    controls.swipe(entry[1].body_area, "west")
    assert(entry.dict_index ~= first and reader.highlight.selected_text == mark)
    test.shot("other")
    controls.tap(controls.header(entry, "Close pinned"), "Close PDF")
    controls.reader()
    local after = controls.word("Anchorage")
    assert(after.x == word.x and after.y == word.y)
    test.shot("pdf-return")
end

return function(current, _, output, finish)
    local mark, stop, log
    local last = "startup"

    local function record(...)
        log:write(table.concat({...}, "\t"), "\n")
        log:flush()
    end

    local function shot(name)
        last = name
        UI:forceRePaint()
        mark(name)
        screen:shot(output .. "/pin-" .. name .. ".png")
    end

    local function exercise()
        local filename = assert(os.getenv("KINDLE_SELECTION_EPUB"))
        current:onClose()
        ReaderUI:doShowReader(filename)
        local reader = await("fixture EPUB", function()
            local owner = ReaderUI.instance
            if owner and owner.document and owner.document.file == filename and top() == owner then
                return owner
            end
        end)
        assert(reader.rolling and reader.dictionary.data_dir == os.getenv("STARDICT_DATA_DIR"))
        assert(reader.dictionary.data_dir, "Missing test dictionaries")
        assert(package.loaded.kindle_pin_reading, "Missing pinned reading patch")
        log = assert(io.open(output .. "/pinned-layouts.tsv", "w"))
        mark, stop = dofile(directory .. "display-trace.lua")(output)

        local test = {
            reader = reader, top = top, await = await, record = record, shot = shot,
            pin = assert(package.loaded.kindle_pin, "Missing Pin controller"),
            layouts = assert(package.loaded.kindle_button_layouts, "Missing layout settings"),
        }
        function test.tracePDF()
            local folder = output .. "/pdf"
            assert(require("libs/libkoreader-lfs").mkdir(folder))
            mark, stop = dofile(directory .. "display-trace.lua")(folder)
        end
        local original = rawget(reader.dictionary, "stardictLookup")
        local lookup = reader.dictionary.stardictLookup
        test.requests = {}
        -- The preceding highlight cycle forces even single words into its menu.
        -- Restore KOReader's direct dictionary gesture for this EPUB only.
        local single = "highlight_action_on_single_word"
        local before = G_reader_settings:readSetting(single)
        assert(before == true, "Expected the desktop highlight fixture")
        local dimen = rawget(reader.document, "setViewDimen")
        local function run()
            reader.document.setViewDimen = function()
                error("Dictionary actions must not reflow the document")
            end
            G_reader_settings:delSetting(single)
            reader.dictionary.stardictLookup = function(self, word, ...)
                table.insert(test.requests, word)
                record("lookup", word)
                return lookup(self, word, ...)
            end
            test.controls = dofile(scenario .. "controls.lua")(test)
            test.configure = dofile(scenario .. "settings.lua")(test)
            test.transitions = dofile(scenario .. "transitions.lua")
            dofile(scenario .. "journey.lua")(test)
        end
        local ok, err = xpcall(run, debug.traceback)
        reader.document.setViewDimen = dimen
        reader.dictionary.stardictLookup = original
        if ok then
            -- Trace each book from its first rendered page, excluding the
            -- native full refresh when ReaderUI switches documents.
            stop()
            stop = nil
            ok, err = xpcall(function() pdf(test) end, debug.traceback)
        end
        G_reader_settings:saveSetting(single, before)
        if not ok then error(err, 0) end
    end

    local thread = coroutine.create(exercise)
    local function advance()
        local ok, err = coroutine.resume(thread)
        if ok and coroutine.status(thread) ~= "dead" then
            UI:scheduleIn(0.03, advance)
            return
        end
        if stop then
            local stopped, problem = pcall(stop)
            if ok and not stopped then ok, err = false, problem end
        end
        if log then log:close() end
        if not ok then
            pcall(screen.shot, screen, output .. "/pin-failure.png")
            err = "Pinned layouts after " .. last .. ": " .. debug.traceback(thread, tostring(err))
        end
        finish(ok, err)
    end
    UI:nextTick(advance)
end
