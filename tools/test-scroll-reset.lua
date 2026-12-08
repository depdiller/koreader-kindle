-- Run from the repository root with luajit tools/test-scroll-reset.lua.
-- Pass --baseline or --baseline-wake to omit the corresponding add-on.
local core = "runtime/kindlehf-v2025.10/koreader/frontend/"
package.path = core .. "?.lua;" .. package.path

local function noop() end
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
local function seconds(value) return value end
local function preload(name, value)
    package.preload[name] = function() return value end
end

-- Keep the shipped methods under test while replacing the native device and document.
local function load_methods(file, class_name, object, names, env)
    local source_file = assert(io.open(core .. file))
    local source = source_file:read("*a")
    source_file:close()
    env[class_name] = object
    setmetatable(env, { __index = _G })
    for _, name in ipairs(names) do
        local first = assert(source:find("function " .. class_name .. ":" .. name .. "(", 1, true))
        local line_end = assert(source:find("\n", first, true))
        local declared_on_one_line = source:sub(first, line_end - 1):match(" end$")
        local last = declared_on_one_line and line_end - 1 or assert(source:find("\nend", first, true)) + 3
        setfenv(assert(loadstring(source:sub(first, last), name)), env)()
    end
end

local avoid_flashing = false
G_reader_settings = {
    readSetting = noop,
    isTrue = function(_, key) return key == "avoid_flashing_ui" and avoid_flashing end,
}
local last_mode
local Screen = {
    beforePaint = noop,
    afterPaint = noop,
    getWidth = function() return 1272 end,
    getHeight = function() return 1696 end,
}
for _, mode in ipairs({ "A2", "Fast", "UI", "Partial", "NoMergeUI", "NoMergePartial", "FlashUI", "FlashPartial", "Full" }) do
    Screen["refresh" .. mode] = function(_, x, y, w, h)
        assert(not last_mode and x == 0 and y == 0 and w == 1272 and h == 1696)
        last_mode = mode
    end
end
local Input = {
    input = {},
    main_finger_slot = 0,
    handleTouchEv = noop,
    voidEv = noop,
}
local logger = { dbg = noop, info = noop }
local UIManager
local ReaderUI = {
    onClose = function(self)
        self.saved_xpointer = self.rolling and self.rolling.xpointer
        self.saved_page_position = self.paging and self.paging.current_pos
        UIManager:close(self.dialog, "full")
    end,
}
local Device = { screen = Screen, input = Input, _UIManagerReady = noop }
preload("device", Device)
preload("dbg", { guard = noop, v = noop })
preload("logger", logger)
preload("ffi/util", {})
preload("util", {})
preload("optmath", {})
preload("ui/time", { now = function() return 0 end, s = seconds })
preload("gettext", function(text) return text end)
preload("apps/reader/readerui", ReaderUI)

UIManager = require("ui/uimanager")
require("apps/reader/readerui")
load_methods("device/input.lua", "Input", Input,
    { "newFrame", "clearTimeouts", "resetState", "inhibitInput" }, { logger = logger })
if arg[1] ~= "--baseline" then
    dofile("addons/patches/28-reset-scroll-on-input-reset.lua")
end

local function expect_refresh(label, expected)
    UIManager:_checkTasks()
    UIManager:forceRePaint()
    assert(last_mode == expected, label .. " should use " .. tostring(expected) .. ", got " .. tostring(last_mode))
    if arg[1] == "--trace" then print("refresh", avoid_flashing, label, tostring(last_mode)) end
    last_mode = nil
end

local scrolling = {
    SCROLL_METHOD_CLASSIC = 1,
    SCROLL_METHOD_ON_RELEASE = 2,
    cancelInertialScroll = function(self) self.inertia = false end,
    cancelledByTouch = noop,
    accountManualScroll = noop,
    startInertialScroll = noop,
}
local function pan(reader)
    reader:onPan(nil, { direction = "north", time = 1, relative = { y = -10 } })
    reader:onPan(nil, { direction = "north", time = 3, relative = { y = -20 } })
end

local function verify_reader(kind, class_name)
    local class = {}
    load_methods("apps/reader/modules/" .. class_name:lower() .. ".lua", class_name, class,
        { "onPan", "onPanRelease" }, { UIManager = UIManager })
    local reader = setmetatable({
        current_pos = 100,
        ui = { scrolling = scrolling },
        view = { view_mode = "scroll", page_scroll = true, page_states = {} },
        scroll_method = scrolling.SCROLL_METHOD_CLASSIC,
        scroll_activation_delay = 1,
        pan_interval = 1,
        _gotoPos = function(self, pos)
            self.current_pos = pos
            UIManager:setDirty(nil, "partial")
        end,
        onPanningRel = function(self, dist) self:_gotoPos(self.current_pos + dist) end,
    }, { __index = class })
    local dialog = { paintTo = noop, handleEvent = noop }
    local document = { getXPointer = function() return "position-" .. reader.current_pos end }
    reader.ui.document = document
    local window = setmetatable({ [kind] = reader, dialog = dialog, document = document, scrolling = scrolling },
        { __index = ReaderUI })
    ReaderUI.instance = window
    UIManager:show(dialog, "full")
    expect_refresh(kind .. " show reader", "Full")

    pan(reader)
    expect_refresh(kind .. " active pan", "Fast")
    reader:onPanRelease()
    expect_refresh(kind .. " normal release", "Partial")

    pan(reader)
    expect_refresh(kind .. " pan before input is blocked", "Fast")
    scrolling.inertia = true
    Input:inhibitInput(true)
    Input:inhibitInput(false)
    assert(not scrolling.inertia, "Input reset did not cancel inertia")
    expect_refresh(kind .. " final repaint from input reset", "Partial")
    if kind == "rolling" then
        assert(reader.xpointer == document:getXPointer(), "input reset left the old reading position")
    end
    UIManager.refresh_count = 0
    UIManager:setDirty(nil, "full")
    expect_refresh(kind .. " full refresh after input resumes", "Full")
    assert(not reader._pan_started and not reader._pan_has_scrolled and not reader._pan_page_states_to_restore)

    for turn = 1, 6 do
        UIManager:setDirty(nil, "partial")
        expect_refresh(kind .. " page " .. turn, turn == 5 and "Full" or "Partial")
    end
    UIManager:setDirty(nil, "flashui")
    expect_refresh(kind .. " flashing UI preference", avoid_flashing and "UI" or "FlashUI")

    local previous_pos = reader.current_pos
    pan(reader)
    assert(reader.current_pos == previous_pos + 20, kind .. " reused the interrupted gesture's distance")
    expect_refresh(kind .. " first new pan", "Fast")
    reader:onPanRelease()
    expect_refresh(kind .. " first new release", "Partial")

    reader.scroll_method = scrolling.SCROLL_METHOD_ON_RELEASE
    pan(reader)
    assert(reader._pan_has_scrolled and not UIManager.currently_scrolling)
    Input:resetState()
    previous_pos = reader.current_pos
    reader:onPanRelease()
    assert(reader.current_pos == previous_pos, kind .. " applied movement from a canceled gesture")
    expect_refresh(kind .. " canceled pan", nil)

    reader.scroll_method = scrolling.SCROLL_METHOD_CLASSIC
    pan(reader)
    expect_refresh(kind .. " pan before closing dialogs", "Fast")
    local popup = { paintTo = noop, handleEvent = noop }
    UIManager:show(popup)
    UIManager:close(popup, "full")
    expect_refresh(kind .. " dismiss overlay during live pan", "Fast")
    assert(UIManager.currently_scrolling and reader._pan_started)

    -- Closing a reader and cancelling its replacement leaves no subsequent input reset.
    scrolling.inertia = true
    window:onClose()
    assert(not scrolling.inertia, "Closing during a pan did not cancel inertia")
    if kind == "rolling" then
        assert(window.saved_xpointer == document:getXPointer(), "closing saved the old reading position")
    end
    expect_refresh(kind .. " close reader during live pan", "Full")
    assert(not UIManager.currently_scrolling and not reader._pan_started)
    ReaderUI.instance = nil
    UIManager:setDirty(nil, "full")
    expect_refresh(kind .. " full in file manager after cancellation", "Full")
    -- Reconstruct the controller with the persisted location, as on a new book open.
    local saved = kind == "rolling" and tonumber(window.saved_xpointer:match("^position%-(%d+)$")) or window.saved_page_position
    local next_reader = setmetatable({ current_pos = saved, ui = reader.ui, view = reader.view,
        scroll_method = scrolling.SCROLL_METHOD_CLASSIC, scroll_activation_delay = 1, pan_interval = 1,
        _gotoPos = reader._gotoPos, onPanningRel = reader.onPanningRel }, { __index = class })
    document.getXPointer = function() return "position-" .. next_reader.current_pos end
    ReaderUI.instance = setmetatable({ [kind] = next_reader, dialog = dialog, document = document, scrolling = scrolling },
        { __index = ReaderUI })
    UIManager:show(dialog, "full")
    expect_refresh(kind .. " reopen", "Full")
    pan(next_reader)
    assert(next_reader.current_pos == saved + 20)
    expect_refresh(kind .. " first reopened pan", "Fast")
    next_reader:onPanRelease()
    expect_refresh(kind .. " first reopened release", "Partial")
    ReaderUI.instance:onClose()
    expect_refresh(kind .. " close reopened reader", "Full")
    ReaderUI.instance = nil
    if arg[1] == "--trace" then
        print("position", avoid_flashing, kind, reader.current_pos, tostring(window.saved_xpointer), scrolling.inertia)
    end
end

for _, avoid in ipairs({ false, true }) do
    avoid_flashing = avoid
    UIManager.refresh_count = 0
    verify_reader("rolling", "ReaderRolling")
    UIManager.refresh_count = 0
    verify_reader("paging", "ReaderPaging")
end

package.loaded["apps/reader/readerui"] = nil
Input:resetState()
expect_refresh("input reset outside Reader", nil)
print("Scroll reset behavior verified with both avoid_flashing_ui settings")

local cover = {
    paintTo = noop,
    handleEvent = function(_, event)
        if event.handler == "onCloseWidget" then
            UIManager:setDirty(nil, "full")
            Device.screen_saver_mode = false
        end
    end,
}
local screensaver = {
    setup = noop,
    show = function(self)
        self.screensaver_widget = cover
        Device.screen_saver_mode = true
        UIManager:show(cover, "full")
    end,
    close_widget = function(self)
        UIManager:close(self.screensaver_widget)
        self.screensaver_widget = nil
    end,
    cleanup = function()
        Device.screen_saver_mode = false
    end,
}
preload("ui/screensaver", screensaver)
local settings_delay = "disable"
G_reader_settings.readSetting = function(_, key)
    if key == "screensaver_delay" then
        return settings_delay
    end
end
local function run_wake_sequence(target_model, supports_screensaver)
    local class = {}
    local device = setmetatable({
        model = target_model,
        screen = Screen,
        input = { fake_event_args = {} },
        powerd = { beforeSuspend = noop, afterResume = noop },
        supportsScreensaver = supports_screensaver,
    }, { __index = class })
    Device = device
    package.loaded.device = device
    load_methods("device/kindle/device.lua", "Kindle", class,
        { "intoScreenSaver", "outofScreenSaver", "exitingScreenSaver", "setEventHandlers" },
        { UIManager = UIManager, logger = logger, POWERD_EVENT_SOURCES = {} })
    load_methods("ui/screensaver.lua", "Screensaver", screensaver, { "close" },
        { UIManager = UIManager, logger = logger })
    if arg[1] ~= "--baseline-wake" then
        dofile("addons/patches/29-refresh-after-kindle-screensaver.lua")
    end
    device:setEventHandlers(UIManager)
    local function send(name, argument)
        if argument then
            table.insert(device.input.fake_event_args[name], argument)
        end
        UIManager.event_handlers[name](name)
    end
    return send
end

local book = { paintTo = noop, handleEvent = noop }
UIManager:show(book, "full")
expect_refresh("show book before sleep", "Full")
local send = run_wake_sequence("KindlePaperWhite6", function() return true end)

local function verify_wake(label, output)
    send("IntoSS", 2)
    expect_refresh(label .. " opens cover", "Full")
    send("OutOfSS", 1)
    expect_refresh(label .. " retains normal wake refresh", "Full")
    send("ExitingSS")
    expect_refresh(label .. " after native dismissal", output)
end

send("ExitingSS")
expect_refresh("unpaired native dismissal", nil)
verify_wake("Paperwhite 12", "Full")
send("ExitingSS")
expect_refresh("repeated native dismissal", nil)

for _, delay in ipairs({ "3", "tap", "gesture" }) do
    settings_delay = delay
    send("IntoSS", 2)
    expect_refresh(delay .. " opens cover", "Full")
    send("OutOfSS", 1)
    send("ExitingSS")
    expect_refresh(delay .. " preserves visible cover", nil)
    assert(Device.screen_saver_mode)
    UIManager:unschedule(screensaver.close_widget)
    screensaver:close_widget()
    expect_refresh(delay .. " still dismisses the cover normally", "Full")
end

settings_delay = "disable"
send("IntoSS", 2)
expect_refresh("cover before early ExitingSS", "Full")
send("ExitingSS")
expect_refresh("early ExitingSS preserves the cover", nil)
send("OutOfSS", 1)
expect_refresh("OutOfSS still refreshes after early ExitingSS", "Full")

send("IntoSS", 2)
expect_refresh("cover before batched wake", "Full")
send("OutOfSS", 1)
send("ExitingSS")
expect_refresh("batched wake coalesces the full requests", "Full")

send("IntoSS", 2)
expect_refresh("cover before a new pan", "Full")
send("OutOfSS", 1)
expect_refresh("wake before a new pan", "Full")
UIManager.currently_scrolling = true
send("ExitingSS")
expect_refresh("late ExitingSS respects a live pan", "Fast")
assert(UIManager.currently_scrolling)
UIManager.currently_scrolling = false

send("IntoSS", 2)
expect_refresh("cover before missing ExitingSS", "Full")
send("OutOfSS", 1)
expect_refresh("native dismissal can be absent", "Full")
send("IntoSS", 2)
expect_refresh("next sleep after missing ExitingSS", "Full")
send("ExitingSS")
expect_refresh("old ExitingSS while asleep", nil)
send("OutOfSS", 1)
expect_refresh("next wake after missing ExitingSS", "Full")
send("ExitingSS")
expect_refresh("next paired ExitingSS", "Full")

send = run_wake_sequence("KindlePaperWhite5", function() return true end)
verify_wake("Paperwhite 11", nil)
send = run_wake_sequence("KindlePaperWhite6", function() return false end)
send("IntoSS", 2)
expect_refresh("ad-supported native cover", nil)
send("OutOfSS", 1)
send("ExitingSS")
expect_refresh("ad-supported keeps the original delayed repaint", nil)
print("Kindle wake refresh verified across native event sequences")
