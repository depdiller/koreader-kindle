-- Run the real picker, bootstrap and event loop. Install the driver only once
-- KOReader has initialized the screen, bidi and in-memory settings.
local picker, choices, target, case, output = unpack(arg)
local function drive(mark)
    local UI = require("ui/uimanager")
    local Event = require("ui/event")
    local Geom = require("ui/geometry")
    local time = require("ui/time")
    local screen = require("device").screen
    local min = math.ceil(tonumber(os.getenv("EMULATE_READER_DPI")) * 9.6 / 25.4)
    local function top() return UI:getTopmostVisibleWidget() end
    local function tap(x, y)
        UI:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{x=x, y=y}, time = time.now() }))
    end
    local function press(id)
        local d = assert(top():getButtonById(id), id).dimen
        tap(d.x + math.floor(d.w/2), d.y + math.floor(d.h/2))
    end
    local function capture(name)
        UI:forceRePaint()
        local dialog = top()
        assert(#UI._window_stack == 2 and dialog.modal and not dialog.cropping_widget)
        local bounds = dialog.movable.dimen
        assert(bounds.x >= 0 and bounds.y >= 0 and bounds.x + bounds.w <= screen:getWidth()
            and bounds.y + bounds.h <= screen:getHeight())
        assert(not io.open(target), "selection published before shutdown")
        for _, row in ipairs(dialog.buttons) do
            for _, entry in ipairs(row) do
                local b = dialog:getButtonById(entry.id)
                local d = b.dimen
                print(name, entry.id, d.x, d.y, d.w, d.h)
                assert(d.w >= min and d.h >= min and not b.label_widget:isTruncated(), entry.id)
                assert(d.x >= bounds.x and d.x+d.w <= bounds.x+bounds.w)
                assert(d.y >= bounds.y and d.y+d.h <= bounds.y+bounds.h)
            end
        end
        screen:shot(output .. "/" .. name .. ".png")
        mark(name)
    end
    assert(not package.loaded["apps/filemanager/filemanager"] and not package.loaded["apps/reader/readerui"])
    assert(not G_reader_settings.file and not package.loaded["pluginloader"])
    capture("first")
    if case == "choose" then
        assert(top().title:find("№39") and top():getButtonById("38").text == "№38 + Sync")
        local page = top()
        local a, b = page:getButtonById("38").dimen, page:getButtonById("37").dimen
        assert(a.y + a.h < b.y)
        tap(a.x + 2, math.floor((a.y + a.h + b.y) / 2))
        assert(top() == page, "separator selected a release")
        tap(a.x + 1, a.y + a.h - 1)
        assert(top().title:find("на №38 + Sync?", 1, true))
        press("cancel")
        tap(b.x + b.w - 1, b.y + 1)
        assert(top().title:find("на №37 + Sync?", 1, true))
        press("cancel")
        press("next")
        capture("middle")
        press("previous")
        assert(top():getButtonById("38"))
        press("next")
        press("next")
        capture("last")
        press("30")
        capture("confirm")
        assert(top().title:find("с №39 на №30 + Sync?", 1, true))
        assert(top().buttons[1][1].id == "cancel")
        UI:sendEvent(Event:new("Close"))
        capture("back")
        press("30")
        tap(1, 1)
        capture("outside")
        press("30")
        press("cancel")
        capture("cancel")
        press("30")
        local prompt = top()
        local left, right = prompt:getButtonById("cancel").dimen, prompt:getButtonById("confirm").dimen
        assert(left.x + left.w < right.x)
        -- KOReader includes the trailing edge in gesture hit tests. In the
        -- one-pixel gap the safe outcomes are dismissal or no command.
        tap(right.x - 1, right.y + 1)
        if top() ~= prompt then press("30") end
        tap(right.x, right.y + 1)
    elseif case == "sync" then
        press("38")
        capture("sync")
        assert(top().title:find("с №39 на №38 + Sync?", 1, true))
        assert(top().title:find("Данные и настройки синхронизации сохранятся.", 1, true))
        press("confirm")
    elseif case == "official" then
        assert(top():getButtonById("40").text == "№40")
        press("40")
        capture("official")
        assert(top():getButtonById("confirm").text == "Откатить")
        press("confirm")
    elseif case == "empty" then
        assert(top().title:find("Нет доступных версий для отката", 1, true))
        assert(#top().buttons == 1 and top():getButtonById("cancel").text == "Закрыть")
        press("cancel")
    elseif case == "outside" then tap(1, 1)
    elseif case == "cancel" then press("cancel")
    elseif case == "back" then UI:sendEvent(Event:new("Close"))
    elseif case == "quit" then UI:quit()
    elseif case == "failure" or case == "shutdown" then
        press("39")
        press("confirm")
        if case == "failure" then error("injected loop error") end
    else error(case) end
    assert(not top() and not io.open(target))
end

-- Limit the startup hook to the entry point, leaving KOReader's dofile intact.
local function instrument(path)
    local choose = dofile(path)
    local Device = require("device")
    local exit = Device.exit
    function Device:exit()
        self.exit = exit
        assert(not io.open(target), "selection published before device exit")
        exit(self)
        print("PICKER_DEVICE_CLOSED")
        if case == "shutdown" then error("injected shutdown error") end
    end
    local trace = assert(arg[0]:match("^(.+)/[^/]+$")) .. "/ui/display-trace.lua"
    local mark, finish = dofile(trace)(output)
    return function(current, releases)
        require("ui/uimanager"):nextTick(function() drive(mark) end)
        local ok, result = xpcall(function() return choose(current, releases) end, debug.traceback)
        finish()
        assert(ok, result)
        return result
    end
end

local env = { dofile = instrument, arg = { [0] = picker, choices, target } }
setfenv(assert(loadfile(picker)), setmetatable(env, { __index = _G, __newindex = _G }))()
