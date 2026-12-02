-- Run from the repository root with luajit tools/test-scroll-reset.lua.
-- Pass --baseline to run the same assertions without the add-on.
local core = "runtime/kindlehf-v2025.10/koreader/frontend/"
package.path = core .. "?.lua;" .. package.path

local function noop() end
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
        local last = assert(source:find("\nend", first, true)) + 3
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
local ReaderUI = {}
preload("device", { screen = Screen, input = Input, _UIManagerReady = noop })
preload("dbg", { guard = noop, v = noop })
preload("logger", logger)
preload("ffi/util", {})
preload("util", {})
preload("optmath", {})
preload("ui/time", { now = function() return 0 end })
preload("gettext", function(text) return text end)
preload("apps/reader/readerui", ReaderUI)

local UIManager = require("ui/uimanager")
require("apps/reader/readerui")
load_methods("device/input.lua", "Input", Input,
    { "newFrame", "clearTimeouts", "resetState", "inhibitInput" }, { logger = logger })
if arg[1] ~= "--baseline" then
    dofile("addons/patches/28-reset-scroll-on-input-reset.lua")
end

local function expect_refresh(label, expected)
    UIManager:forceRePaint()
    assert(last_mode == expected, label .. " should use " .. tostring(expected) .. ", got " .. tostring(last_mode))
    last_mode = nil
end

local scrolling = {
    SCROLL_METHOD_CLASSIC = 1,
    SCROLL_METHOD_ON_RELEASE = 2,
    cancelInertialScroll = noop,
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
        ui = { scrolling = scrolling, document = { getXPointer = noop } },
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
    ReaderUI.instance = { [kind] = reader }

    pan(reader)
    expect_refresh(kind .. " active pan", "Fast")
    reader:onPanRelease()
    expect_refresh(kind .. " normal release", "Partial")

    pan(reader)
    expect_refresh(kind .. " pan before input is blocked", "Fast")
    Input:inhibitInput(true)
    Input:inhibitInput(false)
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
