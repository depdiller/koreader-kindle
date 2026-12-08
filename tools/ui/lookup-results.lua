local Device = require("device")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local util = require("util")

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function gesture(name, x, y, direction)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = name, pos = Geom:new{ x = x, y = y }, time = time.now(), direction = direction,
    }))
end

local function tapCenter(button)
    local box = button.dimen
    gesture("tap", box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2))
end

local function selectWord(scroll, position)
    local inner = scroll.text_widget
    local x, y = inner:_getXYForCharPos(position)
    x, y = x + inner.dimen.x + 1, y + inner.dimen.y + 3
    gesture("hold", x, y)
    gesture("hold_release", x, y)
    UIManager:forceRePaint()
end

return function(reader, output, finish, pressIcon, pressAI, replaceQuery)
    local screen, dictionary, highlight = Device.screen, reader.dictionary, reader.highlight
    local old_translate, old_network = Trapper.dismissableRunInSubprocess, NetworkMgr.willRerunWhenOnline
    local old_online = NetworkMgr.runWhenOnline
    local old_lookup = rawget(dictionary, "stardictLookup")
    local native_lookup = dictionary.stardictLookup
    local lookup_word, request, request_selection, restore_query, thread
    local exercise_done = false
    local initial_windows = #DictQuickLookup.window_list
    local report = assert(io.open(output .. "/lookup-results.tsv", "w"))
    report:write("surface\tphase\taction\tx\ty\tw\th\thit_x\thit_y\tobserved\n")

    local function record(surface, phase, action, observed, box, hit_x, hit_y)
        report:write(("%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%s\n"):format(
            surface, phase, action, box and box.x or -1, box and box.y or -1, box and box.w or -1,
            box and box.h or -1, hit_x or -1, hit_y or -1, tostring(observed)))
        report:flush()
    end

    local function shot(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
    end

    local function finishExercise(ok, err)
        if exercise_done then return end
        exercise_done = true
        report:close()
        Trapper.dismissableRunInSubprocess, NetworkMgr.willRerunWhenOnline = old_translate, old_network
        NetworkMgr.runWhenOnline = old_online
        dictionary.stardictLookup = old_lookup
        if restore_query then restore_query() end
        finish(ok, err)
    end

    local function resumeExercise(...)
        local ok, err = coroutine.resume(thread, ...)
        if not ok then
            finishExercise(false, debug.traceback(thread, err))
        elseif coroutine.status(thread) == "dead" then
            finishExercise(true)
        end
    end

    local function await(predicate, seconds)
        local result = predicate()
        if result then return result end
        local deadline = time.now() + time.s(seconds)
        local function poll()
            local current = predicate()
            if current or time.now() >= deadline then
                resumeExercise(current)
            else
                UIManager:scheduleIn(0.02, poll)
            end
        end
        UIManager:nextTick(poll)
        return coroutine.yield()
    end

    local function awaitLookup(previous, word)
        local window = await(function()
            local current = dictionary.dict_window
            if current and current ~= previous and top() == current then return current end
        end, 8)
        assert(window and window.lookupword == word and not window.results[1].no_result,
            ("Expected a real StarDict result for %q, callback got %q; popup got %q"):format(
                word, tostring(lookup_word), tostring(window and window.lookupword)))
        UIManager:forceRePaint()
        return window
    end

    local function checkScroll(surface, scroll)
        local text = assert(scroll.text_widget, "Expected the plain-text scroller")
        local start, first_end = text:getVisibleHeightRatios()
        local box = text.dimen
        local x, y = box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
        gesture("swipe", x, y, "north")
        UIManager:forceRePaint()
        local advanced = text:getVisibleHeightRatios()
        gesture("swipe", x, y, "south")
        UIManager:forceRePaint()
        local returned_to_start = text:getVisibleHeightRatios()
        assert(advanced > 0 and returned_to_start == 0, "Swipe did not navigate the " .. surface .. " result")
        record(surface, "state", "swipe", "advances,returns")
        scroll:scrollToBottom()
        UIManager:forceRePaint()
        local bottom_start, bottom = text:getVisibleHeightRatios()
        scroll:scrollToTop()
        UIManager:forceRePaint()
        local returned = text:getVisibleHeightRatios()
        assert(start == 0 and first_end < 1 and bottom_start > 0 and bottom == 1 and returned == 0,
            "The " .. surface .. " result did not scroll through its entire contents")
        record(surface, "state", "scroll", ("%g,%g,%g"):format(start, bottom, returned))
    end

    local function checkReader(surface)
        local clean = await(function()
            return top() == reader and not highlight.highlight_dialog and not highlight.hold_pos
                and not highlight.selected_text and not highlight.clear_id and not next(reader.view.highlight.temp)
                and #DictQuickLookup.window_list == initial_windows
        end, 2)
        assert(clean, surface .. " did not restore the clean Reader")
        record(surface, "state", "clear", clean)
        shot("result-restored-" .. surface)
    end

    local function lookupFrom(surface, owner, scroll, position, getTable, edge)
        assert(top() == owner)
        selectWord(scroll, position)
        local table = getTable()
        local lookup = assert(table:getButtonById("lookup_selection"), surface .. " has no lookup action")
        local box = lookup.ges_events.TapSelectButton[1].range
        for row, buttons in ipairs(table.buttons_layout) do
            for column, button in ipairs(buttons) do
                local id = table.buttons[row][column].id or ("row-%d-%d"):format(row, column)
                local range = button.ges_events.TapSelectButton[1].range
                if button.enabled then
                    record(surface, edge, "rect-" .. id, "enabled", range)
                end
            end
        end

        local x, y = box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
        if edge == "left" then x = box.x end
        if edge == "right" then x = box.x + box.w - 1 end
        if edge == "top" then y = box.y end
        if edge == "bottom" then y = box.y + box.h - 1 end
        local previous = dictionary.dict_window
        lookup_word = nil
        gesture("tap", x, y)
        local child = awaitLookup(previous, "person")
        assert(lookup_word == "person" and child.definition:find("Offline nested definition.", 1, true))
        record(surface, edge, "lookup", lookup_word, box, x, y)
        assert(UIManager:isWidgetShown(owner), "The nested lookup removed its owner")
        if edge == "left" then shot("lookup-" .. surface .. "-child") end
        tapCenter(child.dict_title.right_button)
        UIManager:forceRePaint()
        assert(top() == owner and not UIManager:isWidgetShown(child), "Closing the nested result did not return focus")
        assert(await(function()
            return not scroll.text_widget.highlight_start_idx and not owner.selected_translation
        end, 2), surface .. " retained a result-text selection after closing Dictionary")
        record(surface, edge, "focus", "owner")
    end

    thread = coroutine.create(function()
        dictionary.stardictLookup = function(self, word, ...)
            lookup_word = word
            return native_lookup(self, word, ...)
        end
        NetworkMgr.willRerunWhenOnline = function() return false end
        NetworkMgr.runWhenOnline = function(_, run) return run() end
        Trapper.dismissableRunInSubprocess = function()
            local text = "person " .. ("walks through the translated passage and reads the navigation chart.\n\n"):rep(110)
            return true, { { { text, "Reader" } }, nil, "en" }
        end
        restore_query = replaceQuery(function(_, config, callback)
            request_selection = config.features.selection_data and config.features.selection_data.text
            request = callback
            return { _streaming = true }
        end)

        shot("result-before")
        local previous = dictionary.dict_window
        pressIcon("hl.dict")
        local result = awaitLookup(previous, "Reader")
        assert(lookup_word == "Reader" and #result.results == 2 and result.results[1].dict == "Lookup A")
        record("dictionary", "state", "source", lookup_word)
        record("dictionary", "state", "articles", #result.results)
        checkScroll("dictionary", result.stw_widget)
        shot("lookup-dictionary")
        for _, edge in ipairs({ "left", "right", "top", "bottom" }) do
            lookupFrom("dictionary", result, result.stw_widget, 5, function()
                return assert(result._definition_popup).buttontable
            end, edge)
        end
        tapCenter(result.dict_title.right_button)
        checkReader("dictionary")

        pressIcon("hl.translate")
        result = top()
        assert(result.context and result.context.original == "Reader")
        local original = result:showOriginal() or top()
        assert(top() == original and original ~= result and original.text == "Reader")
        record("translate", "state", "source", original.text)
        shot("lookup-translate-quote")
        original:onClose()
        assert(top() == result)
        UIManager:forceRePaint()
        checkScroll("translate", result.scroll_text_w)
        shot("lookup-translate")
        for _, edge in ipairs({ "left", "right", "top", "bottom" }) do
            lookupFrom("translate", result, result.scroll_text_w, 3, function()
                return result.button_table
            end, edge)
        end
        tapCenter(result.titlebar.right_button)
        checkReader("translate")

        pressAI("Explain")
        assert(request and request_selection == "Reader", "Explain did not receive the book selection")
        request(true, "person " .. ("reads the long local answer and follows the chart.\n\n"):rep(110))
        result = top()
        if result.render_markdown then result:toggleMarkdown() end
        UIManager:forceRePaint()
        local quote_area = result:getSentBookTextTouchArea()
        gesture("tap", quote_area.x + math.floor(quote_area.w / 2), quote_area.y + math.floor(quote_area.h / 2))
        local sent = top()
        assert(sent ~= result and sent.title == "Book text sent" and sent.text:find("Selected text\nReader", 1, true))
        record("assistant", "state", "source", request_selection)
        shot("lookup-assistant-quote")
        sent:onClose()
        assert(top() == result)
        checkScroll("assistant", result.scroll_text_w)
        shot("lookup-assistant")
        local answer = result.scroll_text_w.text_widget.text
        local first = assert(answer:find("person reads the long local answer", 1, true))
        local position = #util.splitToChars(answer:sub(1, first - 1)) + 3
        for _, edge in ipairs({ "left", "right", "top", "bottom" }) do
            lookupFrom("assistant", result, result.scroll_text_w, position, function()
                return assert(result._text_selection_popup).buttontable
            end, edge)
        end
        tapCenter(result._titlebar.right_button)
        checkReader("assistant")
        print("LOOKUP_RESULTS_STACKED_OK")
    end)
    resumeExercise()
end
