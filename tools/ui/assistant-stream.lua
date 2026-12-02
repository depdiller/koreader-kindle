local ffi = require("ffi")
local ffiutil = require("ffi/util")
local UIManager = require("ui/uimanager")

local function writeResponse(fd, text)
    ffiutil.writeToFD(fd, text, true)
end

return function(reader, _, _, finish)
    local StreamHandler = require("stream_handler")
    local body = 'data: {"choices":[{"delta":{"content":"fixture"}}]}'
    local cases = {
        { response = body .. '\n\ndata: [DONE]\n\n', content = "fixture" },
        { response = body, content = "fixture" },
        { response = '{"message":{"content":"fixture"}}', content = "fixture" },
        { response = body .. '\n\n{"error":"provider failed"}', error = "provider failed" },
        { response = body .. '\n\ndata: {"error":{"message":"provider failed"}}\n\n', error = "provider failed" },
        { response = body, cancel = true, error = "Request cancelled by user." },
    }
    local function step(index)
        local case = cases[index]
        if not case then
            finish(true)
            return
        end
        local completed = false
        StreamHandler:new():showStreamDialog(function(_, fd)
            if case.cancel then ffiutil.usleep(250000) end
            writeResponse(fd, case.response)
        end, "Fixture", "Fixture", { poll_interval_ms = 25 }, function(ok, text, err)
            local success, problem = xpcall(function()
                assert(not completed, "Stream callback ran twice")
                completed = true
                assert(ok == (case.content ~= nil) and text == case.content and err == case.error,
                    ("Stream case %d got %s, %q, %q"):format(index, tostring(ok), text or "", err or ""))
                assert(not _G.KOAssistantStreaming, "Stream still marked active")
                assert(UIManager:getTopmostVisibleWidget() == reader, "Stream dialog still open")
                local pid = tostring(ffi.C.getpid())
                UIManager:scheduleIn(0.25, function()
                    local children = assert(io.open("/proc/self/task/" .. pid .. "/children"))
                    local remaining = children:read("*a")
                    children:close()
                    if remaining ~= "" then
                        finish(false, "Stream subprocess was not reaped")
                    else
                        step(index + 1)
                    end
                end)
            end, debug.traceback)
            if not success then finish(false, problem) end
        end)
        if case.cancel then
            UIManager:scheduleIn(0.05, function()
                UIManager:getTopmostVisibleWidget().button_table:getButtonById("close").callback()
            end)
        end
    end
    step(1)
end
