local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/window-stack/"
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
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

local translation, dictionary, assistant = assert(loadfile(scenarioDir .. "routes.lua")){
    answer = answer, click = click, clickLabel = clickLabel, gesture = gesture,
    pendingPageRequest = pendingPageRequest, replaceDuring = replaceDuring, tap = tap,
    top = top,
}
local collect, retainedResults, referencePath, readerTasks, taskQueued = dofile(scenarioDir .. "retention.lua")
local openXRay, closeXRay, observeStartupCallback = assert(loadfile(scenarioDir .. "xray.lua")){
    answer = answer, readerTasks = readerTasks, referencePath = referencePath,
    replaceDuring = replaceDuring, tap = tap, taskQueued = taskQueued, top = top,
    trackedStack = trackedStack, watchClose = watchClose,
}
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
