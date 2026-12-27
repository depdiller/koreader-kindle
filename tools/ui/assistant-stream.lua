local ffi = require("ffi")
local ffiutil = require("ffi/util")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")

local function writeResponse(fd, text)
    ffiutil.writeToFD(fd, text, true)
end

local assets = os.getenv("KINDLE_UI_DIR") or debug.getinfo(1, "S").source:match("^@(.+)/") or "."
local dir = assets .. "/assistant-stream/"

local controls = {
    ffiutil = ffiutil,
    UIManager = UIManager,
    Device = Device,
    Event = Event,
    Geom = Geom,
    time = time,
    writeResponse = writeResponse,
}

local checkSelection = assert(loadfile(dir .. "answer-selection.lua"))(controls)
local checkScroll = assert(loadfile(dir .. "manual-scroll.lua"))(controls)
local stream = assert(loadfile(dir .. "streaming.lua"))(controls)
local nonStreaming = assert(loadfile(dir .. "non-streaming.lua"))(controls)

return function(reader, _, output, finish)
    local StreamHandler = require("stream_handler")
    checkSelection(reader, output)
    local cases = dofile(dir .. "responses.lua")

    local scheduleIn = UIManager.scheduleIn
    local queue = {}
    local updater_watchdog
    local shorten_update_timeout = false
    function UIManager:scheduleIn(seconds, action, ...)
        local source = debug.getinfo(action, "S").source
        local streaming = source:match("/stream_handler%.lua$")
            or source:match("/koassistant/transport/stream_[^/]+%.lua$")
        if streaming and seconds ~= 0.1 then
            -- The 0.1s child reaper is allowed to outlive the dialog.
            queue.tasks[action] = seconds
        elseif source:match("/koassistant_async_pipe%.lua$") and seconds == 15 then
            updater_watchdog = action
            if shorten_update_timeout then seconds = 0.1 end
        end
        return scheduleIn(self, seconds, action, ...)
    end
    local function done(ok, error)
        UIManager.scheduleIn = scheduleIn
        finish(ok, error)
    end
    local function assertReaped(callback)
        local pid = tostring(ffi.C.getpid())
        UIManager:scheduleIn(0.25, function()
            local children = assert(io.open("/proc/self/task/" .. pid .. "/children"))
            local remaining = children:read("*a")
            children:close()
            if remaining ~= "" then
                done(false, "AI subprocess was not reaped")
            else
                callback()
            end
        end)
    end

    local update_cases = {
        { text = "You are running the latest version", status = 200 },
        { text = "Please check your internet connection", status = 503 },
        { text = "Failed to check for updates (timed out)", timeout = true },
    }
    local function testUpdateCheck(index)
        local case = update_cases[index]
        if not case then
            done(true)
            return
        end
        local updater = require("koassistant_update_checker")
        local http = require("socket.http")
        local original_request = http.request
        local json = require("json")
        local response = json.encode({ 1, {
            tag_name = updater.getCurrentVersion(),
            body = ("A block of release notes."):rep(9000),
        } })
        http.request = function(request)
            if case.timeout then ffiutil.usleep(5000000) end
            for offset = 1, #response, 4096 do
                assert(request.sink(response:sub(offset, offset + 4095)))
            end
            assert(request.sink(nil))
            return 1, case.status, {}, "Release check"
        end
        shorten_update_timeout = case.timeout
        updater_watchdog = nil
        local ok, err = pcall(updater.checkForUpdates, false)
        http.request = original_request
        if not ok then
            done(false, err)
            return
        end
        local attempts = 0
        local function check()
            local result = UIManager:getTopmostVisibleWidget()
            local text = result.text or ""
            if text == "Checking for updates..." and attempts < 120 then
                attempts = attempts + 1
                UIManager:scheduleIn(0.02, check)
                return
            end
            if not text:find(case.text, 1, true) or not updater_watchdog then
                done(false, "Unexpected update check result: " .. text)
                return
            end
            for _, queued in ipairs(UIManager._task_queue) do
                if queued.action == updater_watchdog then
                    done(false, "Update check left the timeout queued")
                    return
                end
            end
            UIManager:close(result)
            assertReaped(function() testUpdateCheck(index + 1) end)
        end
        UIManager:scheduleIn(0.02, check)
    end

    local testNonStreaming = nonStreaming(reader, assertReaped, done, testUpdateCheck)
    stream({
        reader = reader,
        output = output,
        StreamHandler = StreamHandler,
        cases = cases,
        queue = queue,
        assertReaped = assertReaped,
        done = done,
        testNonStreaming = testNonStreaming,
        checkScroll = checkScroll,
    })
end
