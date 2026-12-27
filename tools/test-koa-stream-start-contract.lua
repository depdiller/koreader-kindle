-- Exercise the public stream handler and its real pipe, cleanup and completion paths.
local fixture = dofile("tools/test-assistant-fixture.lua")
local ffi = require("ffi")
local function noop() end
local function count(items)
    local n = 0
    for _ in pairs(items) do n = n + 1 end
    return n
end

local visible, tasks, latest = {}, {}
local ui = {}
function ui:scheduleIn(delay, action)
    assert(not tasks[action])
    tasks[action] = delay
end
function ui:unschedule(action) tasks[action] = nil end
function ui:nextTick(action) self:scheduleIn(0, action) end
function ui:show(dialog)
    visible[dialog] = true
    latest = dialog
end
function ui:isWidgetShown(dialog) return visible[dialog] end
function ui:close(dialog)
    assert(visible[dialog])
    dialog:onCloseWidget()
    visible[dialog] = nil
end

local mode, started, released, idle = nil, 0, 0, 0
local child, descriptor
local payload = 'data: {"message":{"content":"retry"}}' .. "\n\ndata: [DONE]\n"
local process = {}
function process.runInSubProcess(work, with_pipe)
    assert(work == noop and with_pipe and visible[latest])
    started = started + 1
    if mode == "throw" then error("injected startup exception", 0) end
    if mode == "false" then return false, "fork failed" end
    assert(mode == "success" and not child and not descriptor)
    child, descriptor = 41, 12
    return child, descriptor
end
function process.getNonBlockingReadSize(fd)
    assert(descriptor and fd == descriptor)
    return #payload
end
function process.terminateSubProcess(pid) assert(child and child == pid) end
function process.isSubProcessDone(pid)
    assert(child and child == pid and not descriptor)
    child = nil
    released = released + 1
    return true
end
local syscalls = {}
function syscalls.read(fd, buffer, length)
    assert(fd == descriptor and length >= #payload)
    ffi.copy(buffer, payload)
    return #payload
end
function syscalls.close(fd)
    assert(descriptor and fd == descriptor)
    descriptor = nil
end

local env = fixture({
    ffi = { new = ffi.new, cast = ffi.cast, string = ffi.string, C = syscalls },
    ["ffi/util"] = process,
    ["ui/uimanager"] = ui,
    ["ui/font"] = { getFace = noop },
    ["ui/widget/inputdialog"] = { onCloseWidget = noop },
    device = { screen = {} },
    logger = { warn = noop },
    json = { decode = function(raw)
        assert(raw == '{"message":{"content":"retry"}}')
        return { message = { content = "retry" } }
    end },
    koassistant_gettext = function(s) return s end,
    koassistant_update_checker = { showPendingUpdate = function() idle = idle + 1 end },
    ["koassistant_ui.constants"] = {},
    ["koassistant_ui.action_grid"] = {},
    ["koassistant_ui.stream_window"] = {
        Text = {}, layout = noop, hookManualScroll = noop,
        Dialog = { new = function(_, dialog)
            dialog._input_widget = { setText = noop }
            return dialog
        end },
    },
})
local Stream = env.require("stream_handler")
local activity = env.require("koassistant.transport.stream_activity")

local function launch(handler, outcome)
    mode = outcome
    local before = started
    local request = { calls = 0 }
    local function done(...)
        request.calls = request.calls + 1
        request.result = { n = select("#", ...), ... }
        assert(not visible[request.dialog or latest], "callback before dialog close")
    end
    local ok, err = pcall(handler.showStreamDialog, handler, noop, "fixture", "model", {}, done)
    assert(ok, ("%s escaped: %s, windows=%d, timers=%d, active=%s, callbacks=%d"):format(
        outcome, tostring(err), count(visible), count(tasks), tostring(env.KOAssistantStreaming), request.calls))
    assert(started == before + 1)
    request.dialog = latest
    return request
end

local function checkIdle()
    assert(not next(visible) and not next(tasks), "orphan dialog or timer")
    assert(not activity.isActive() and env.KOAssistantStreaming == nil)
    assert(not child and not descriptor)
end

local function checkFailure(handler, outcome)
    local request = launch(handler, outcome)
    assert(not visible[request.dialog] and request.calls == 1)
    local result = request.result
    assert(result.n == 7 and result[1] == false and result[2] == nil)
    assert(result[3] == "Failed to start subprocess for request")
    assert(result[4] == nil and result[5] == nil and result[6] == nil and result[7] == false)
    request.dialog.buttons[1][1].callback()
    assert(request.calls == 1 and not handler.user_interrupted)
end

local function complete(request)
    assert(visible[request.dialog] and request.calls == 0)
    local poll
    for action, delay in pairs(tasks) do
        if delay == 0.125 then poll = action end
    end
    tasks[assert(poll)] = nil
    poll()
    assert(request.calls == 1 and request.result[1] == true and request.result[2] == "retry")
    poll()
    request.dialog.buttons[1][1].callback()
    assert(request.calls == 1)
    checkIdle()
end

local handler = Stream:new()
for _, outcome in ipairs({ "false", "throw" }) do
    local previousIdle, previousReleased = idle, released
    checkFailure(handler, outcome)
    checkIdle()
    assert(idle == previousIdle + 1 and released == previousReleased)
    complete(launch(handler, "success"))
    assert(idle == previousIdle + 2 and released == previousReleased + 1)
end

-- Failed starts must not stop another stream or release its pending update.
local running = launch(handler, "success")
local previousIdle, previousReleased = idle, released
local originalTasks = {}
for action, delay in pairs(tasks) do originalTasks[action] = delay end
assert(count(originalTasks) == 2)
for _, outcome in ipairs({ "throw", "false" }) do
    checkFailure(Stream:new(), outcome)
    assert(visible[running.dialog] and count(visible) == 1 and running.calls == 0)
    assert(activity.isActive() and env.KOAssistantStreaming == true)
    assert(idle == previousIdle and released == previousReleased and child and descriptor)
    assert(count(tasks) == count(originalTasks))
    for action, delay in pairs(originalTasks) do assert(tasks[action] == delay) end
end
complete(running)
assert(idle == previousIdle + 1 and released == previousReleased + 1)
print("KOAssistant stream startup errors, cleanup, retry and concurrent requests passed")
