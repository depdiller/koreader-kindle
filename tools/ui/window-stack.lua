local Device = require("device")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local answer = "The lighthouse marks the entrance to the harbour. Sailors use it to find the channel after sunset."

local function tap(widget)
    local box = widget.dimen
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
        x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2),
    } }))
    UIManager:forceRePaint()
end

local function click(widget, id)
    assert(widget.button_table:getButtonById(id), "Missing action " .. id).callback()
end

local function clickLabel(widget, label)
    for _, row in ipairs(widget.buttons_table or widget.buttons) do
        for _, button in ipairs(row) do
            if button.text == label then return button.callback() end
        end
    end
    error("Missing action " .. label)
end

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function replaceDuring(object, key, substitute, action)
    local original = rawget(object, key)
    object[key] = substitute
    local ok, err = xpcall(action, debug.traceback)
    object[key] = original
    if not ok then error(err, 0) end
end

local function trackedStack(widgets)
    local names = {}
    for _, entry in ipairs(UIManager._window_stack) do
        if widgets[entry.widget] then names[#names + 1] = widgets[entry.widget] end
    end
    return table.concat(names, ",")
end

local function watchClose(widgets, action)
    local closed = {}
    local close = UIManager.close
    replaceDuring(UIManager, "close", function(manager, widget, ...)
        local label = widgets[widget]
        local shown = label and manager:isWidgetShown(widget)
        local result = close(manager, widget, ...)
        if shown and not manager:isWidgetShown(widget) then closed[#closed + 1] = label end
        return result
    end, action)
    return table.concat(closed, ",")
end

local function position(reader)
    return reader.document:getXPointer(), #reader.link.location_stack
end

local function pendingPageRequest(view)
    return view.requests and view.requests.pending or view.page_request
end

local function gesture(widget, name, char)
    local x, y = widget:_getXYForCharPos(char)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, time = time.now(), pos = Geom:new{
        x = widget.dimen.x + x + 1, y = widget.dimen.y + y + math.floor(widget.line_height_px / 2),
    } }))
end

local function translation()
    replaceDuring(Trapper, "dismissableRunInSubprocess", function()
        return true, { { { "Le phare indique l'entrée du port.", answer } }, nil, "fr" }
    end, function() Translator:_showTranslation(answer, true, "fr", "en") end)
    local result = top()
    assert(result.context.original == answer)
    result:showOriginal()
    local original = assert(result.child)
    UIManager:forceRePaint()
    original:onShowMenu()
    local menu = assert(original.text_menu)
    -- Add a second real child to the same owner to exercise sibling ordering.
    click(original, "find")
    local find
    for widget in UIManager:topdown_widgets_iter() do
        if widget.getInputText then find = widget; break end
    end
    assert(find, "Original text did not open Find")
    assert(menu ~= find and menu._kindle_dialog_owner == original and find._kindle_dialog_owner == original)
    return result, { [result] = "translation", [original] = "original", [find] = "find", [menu] = "menu" }
end

local function dictionary(reader, point)
    reader.highlight:onHold(nil, { pos = point })
    local selection = assert(reader.highlight.selected_text)
    assert(selection.text == "Reader", selection.text)
    local dictionary = reader.dictionary
    replaceDuring(dictionary, "stardictLookup", function(self, word, _, _, boxes, link, close, context)
        self:showDict(word, { { dict = "Fixture", word = word, definition = answer } }, boxes, link, close, context)
    end, function() dictionary:onLookupWord("Reader", true, nil, reader.highlight) end)
    local result = assert(dictionary.dict_window)
    assert(result._book_selection == selection)
    if not result._vocabulary_saved then click(result, "vocabulary") end
    assert(result._vocabulary_saved, "Dictionary did not save the selected word")
    local source, card
    if result.openVocabularyCards then
        -- Add stays a write action. The badge opens the saved cards for this word.
        UIManager:forceRePaint()
        tap{ dimen = assert(result._vocabulary_status_hit) }
        local count = assert(result._vocabulary_card_count)
        for index = 1, count do
            card = top()
            assert(card.title == "Reader" and card._kindle_dialog_owner == result and result._vocab_card == card)
            assert(card.navigation.count == count and card.navigation.index == index)
            if card.item.note == answer and card.item.definition_kind == "dictionary" then break end
            assert(index < count, "Saved dictionary definition missing from Reader cards")
            tap(assert(card.next_card))
            assert(not UIManager:isWidgetShown(card), "Previous card remained on the stack")
        end
        local action = assert(card.source_action, "Saved card has no passage")
        assert(action.action_label == "View in book")
        action.callback()
    else
        -- The historical single-card UI opens an intermediate source dialog.
        assert(result.button_table:getButtonById("vocabulary").text == "View card")
        click(result, "vocabulary")
        card = top()
        assert(card.title == "Reader" and card._kindle_dialog_owner == result)
        clickLabel(card, "Source details")
        source = top()
        assert(source.title == "Source details")
        clickLabel(source, "View in book")
        assert(not UIManager:isWidgetShown(source))
    end
    local passage = assert(card._book_passage)
    assert(top() == passage and passage._kindle_dialog_owner == card and pendingPageRequest(passage))
    local function inspect()
        return #DictQuickLookup.window_list, dictionary.dict_window == nil, card._book_passage == nil,
            not pendingPageRequest(passage) and not passage.page_timeout, passage.image == nil
    end
    return result, { [result] = "dictionary", [card] = "card", [passage] = "passage" }, inspect
end

local function assistant(reader)
    local Viewer = require("koassistant_chatgptviewer")
    local result = Viewer:new{
        title = "Explain", text = answer, render_markdown = false,
        original_highlighted_text = "the lighthouse",
        _ui = reader, _plugin = reader.koassistant, configuration = { features = {} },
    }
    UIManager:show(result)
    UIManager:forceRePaint()
    local inner = result.scroll_text_w.text_widget
    gesture(inner, "hold", 6)
    gesture(inner, "hold_release", 6)
    UIManager:forceRePaint()
    local popup = assert(result._text_selection_popup)
    assert(inner.highlight_rects and top() == popup and popup:getButtonById("save_definition"))
    local function inspect()
        return result._text_selection_popup == nil, _G.ActiveChatViewer == nil
    end
    return result, { [result] = "assistant", [popup] = "selection" }, inspect
end

local function collect()
    -- A compiled LuaJIT trace can root a widget even after every Lua owner
    -- detached it. Keep real owners (including queued tasks) intact.
    require("jit").flush()
    collectgarbage("collect")
    collectgarbage("collect")
end

local function retainedResults(windows, names)
    collect()
    local retained = {}
    for i in pairs(windows) do retained[#retained + 1] = names[i] end
    table.sort(retained)
    return #retained, table.concat(retained, ",")
end

local function referencePath(root, target)
    if not target then return end
    local next_node = 1
    local nodes, seen = {}, { [UIManager] = true, [_G] = true, [package.loaded] = true }
    local function add(value, path)
        if (type(value) == "table" or type(value) == "function") and not seen[value] then
            seen[value] = true
            nodes[#nodes + 1] = { value, path }
        end
    end
    add(root, "root")
    while next_node <= #nodes do
        local value, path = unpack(nodes[next_node])
        if value == target then return path end
        if type(value) == "table" then
            local mode = (getmetatable(value) or {}).__mode
            if not (mode and mode:find("v", 1, true)) then
                for key, entry in pairs(value) do
                    add(entry, path .. "." .. tostring(key))
                end
            end
        else
            local i = 1
            while true do
                local key, entry = debug.getupvalue(value, i)
                if not key then break end
                add(entry, path .. "." .. key)
                i = i + 1
            end
        end
        next_node = next_node + 1
    end
end

local function readerTasks(reader, excluded)
    if not reader then return "" end
    local found = {}
    for _, task in ipairs(UIManager._task_queue) do
        if task.action ~= excluded then
            local path = referencePath(task.action, reader)
            if path then
                local source = debug.getinfo(task.action, "S")
                found[#found + 1] = source.source:match("([^/]+)$") .. ":" .. source.linedefined .. ":" .. path
            end
        end
    end
    table.sort(found)
    return table.concat(found, ",")
end

local function taskQueued(action)
    if action then
        for _, task in ipairs(UIManager._task_queue) do
            if task.action == action then return true end
        end
    end
    return false
end

local function openXRay(reader)
    local browser = require("koassistant_xray_browser")
    browser:show({ type = "fiction", characters = { { name = "Reader", description = answer } } },
        { title = "Stack fixture", enable_emoji = false, plugin = reader.koassistant }, reader)
    local menu = assert(browser.menu)
    UIManager:forceRePaint()
    tap(menu.item_group[1])
    tap(menu.item_group[1])
    local viewer = assert(browser._detail_viewer)
    assert(top() == viewer)
    return browser, menu, viewer
end

local function closeXRay(reader, browser, menu, detail, record)
    local action
    local schedule = UIManager.scheduleIn
    replaceDuring(UIManager, "scheduleIn", function(manager, seconds, callback, ...)
        if seconds == 0.2 then
            assert(not action, "Expected one delayed X-Ray action")
            action = callback
        end
        return schedule(manager, seconds, callback, ...)
    end, function() browser:showMentions("all") end)
    local queued = taskQueued(action)
    assert(queued, "X-Ray never submitted its production delayed action")
    local references = setmetatable({ reader = reader, menu = menu, detail = detail, action = action }, { __mode = "v" })
    local widgets = { [reader] = "reader", [menu] = "xray", [detail] = "detail" }
    local opened = trackedStack(widgets)
    local closed = watchClose(widgets, function() reader:onHome() end)
    local file_manager = require("apps/filemanager/filemanager").instance
    assert(file_manager and reader.document == nil)
    record("xray-close", opened, closed, trackedStack(widgets), queued, taskQueued(action),
        browser.ui == nil and browser.metadata == nil and browser.menu == nil and browser._detail_viewer == nil,
        ReaderUI.instance == nil)
    record("xray-task-reader-path", referencePath(action, reader) or "", readerTasks(reader, action))
    return references
end

local function observeStartupCallback(plugin, record)
    local addButtons = plugin.addFileDialogButtons
    function plugin:addFileDialogButtons()
        local detached = self.ui.document == nil and ReaderUI.instance ~= self.ui
        local already_registered = self.file_dialog_buttons_added == true
        self.addFileDialogButtons = nil
        local result = addButtons(self)
        record("startup-callback", detached, already_registered, result == true)
        return result
    end
end

return function(reader, point, output, finish)
    local report = assert(io.open(output .. "/window-stack.tsv", "w"))
    local function record(...)
        local fields = {}
        for i = 1, select("#", ...) do fields[i] = tostring(select(i, ...)) end
        report:write(table.concat(fields, "\t"), "\n")
        report:flush()
    end
    local function guarded(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then
            report:close()
            finish(false, err)
        end
    end
    local function complete()
        report:close()
        finish(true)
    end
    local windows = setmetatable({}, { __mode = "v" })
    local observed = 0
    local names = {}
    local startup_probe = os.getenv("KINDLE_WINDOW_STACK_STARTUP_PROBE") == "1"
    local function closeRoute(name, opener)
        for i = 1, 3 do
            local before, history = position(reader)
            local owner, widgets, inspect = opener(reader, point)
            local opened = trackedStack(widgets)
            for widget in pairs(widgets) do
                observed = observed + 1
                windows[observed] = widget
                names[observed] = name .. "-" .. widgets[widget] .. "-" .. i
            end
            local route = i % 2 == 0 and "manager" or "owner"
            local closed = watchClose(widgets, function()
                if route == "owner" then owner:onClose() else UIManager:close(owner) end
            end)
            local after, final_history = position(reader)
            record("close", name, i, route, opened, closed, trackedStack(widgets), top() == reader,
                before, after, history, final_history)
            if inspect then record("cleanup", name, i, inspect()) end
        end
    end

    local function later(action)
        UIManager:tickAfterNext(guarded, action)
    end

    local function afterXRayDeadline(browser, references)
        collect()
        record("xray-after-deadline", taskQueued(references.action), references.reader ~= nil,
            references.menu ~= nil, references.detail ~= nil,
            browser.ui == nil and browser.menu == nil and browser._detail_viewer == nil)
        record("xray-reader-tasks", readerTasks(references.reader))
    end

    local function reopen(file)
        collect()
        record("retained-results-late", retainedResults(windows, names))
        ReaderUI:showReader(file)
        later(function()
            local reopened = assert(ReaderUI.instance)
            record("reopened", position(reopened))
            complete()
        end)
    end

    local function checkXRay()
        local active = assert(ReaderUI.instance)
        assert(active ~= reader)
        local file = active.document.file
        local initial_position = position(active)
        active.rolling:onGotoPage(3)
        UIManager:forceRePaint()
        local browser, menu, detail = openXRay(active)
        local start, history = position(active)
        assert(start ~= initial_position, "X-Ray fixture must advance the book before closing")
        local screen = Device.screen
        local mode, width, height = screen:getRotationMode(), screen:getWidth(), screen:getHeight()
        record("xray-position", start, history)

        local function closeWithPendingAction()
            UIManager:forceRePaint()
            local restored, restored_history = position(active)
            record("restored", screen:getWidth(), screen:getHeight(), restored, restored_history)
            if startup_probe then observeStartupCallback(active.koassistant, record) end
            local references = closeXRay(active, browser, menu, detail, record)
            UIManager:scheduleIn(0.6, guarded, function()
                afterXRayDeadline(browser, references)
                if not startup_probe then reopen(file) end
            end)
            if startup_probe then
                UIManager:scheduleIn(3.2, guarded, function()
                    collect()
                    record("startup-post-deadline", references.reader ~= nil, readerTasks(references.reader))
                    reopen(file)
                end)
            end
        end

        UIManager:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
        later(function()
            UIManager:forceRePaint()
            record("rotation", width, height, screen:getWidth(), screen:getHeight(), menu.dimen.w,
                menu.dimen.h, detail.width, detail.height, browser.menu == menu and browser._detail_viewer == detail,
                UIManager:isWidgetShown(menu) and top() == detail)
            UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
            later(closeWithPendingAction)
        end)
    end

    guarded(function()
        closeRoute("translate", translation)
        closeRoute("dictionary", dictionary)
        closeRoute("assistant", assistant)
        record("retained-results", retainedResults(windows, names))

        -- The generic highlight bootstrap keeps its first Reader for its own finish callback.
        -- Reload before measuring weak retention of a Reader we alone use.
        reader:reloadDocument(nil, true, function()
            -- The normal stack case isolates the X-Ray deadline after the 5s startup timer.
            -- The separate probe closes while that startup timer still holds the Reader.
            UIManager:scheduleIn(startup_probe and 2.2 or 5.2, guarded, checkXRay)
        end)
    end)
end
