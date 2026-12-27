local fixture = ...
local Device = fixture.Device
local expect_refresh = fixture.expect_refresh
local load_methods = fixture.load_methods
local logger = fixture.logger
local noop = fixture.noop
local preload = fixture.preload
local Screen = fixture.Screen
local UIManager = fixture.UIManager

return function()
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
            dofile(fixture.root .. "addons/patches/29-refresh-after-kindle-screensaver.lua")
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
end
