local controls = ...
local ffiutil = controls.ffiutil
local UIManager = controls.UIManager

return function(reader, assertReaped, done, testUpdateCheck)
    local nonstream_cases = {
        { body = '{"message":{"content":"X-NON-200-STATUS: is literal text"}}',
            content = "X-NON-200-STATUS: is literal text" },
        { body = "1", status = 400, error = "Error 400: Bad Request" },
        { body = '{"error":"provider rejected it"}', status = 400, error = "provider rejected it" },
        { body = '{"message":1}', error = "Failed to parse the AI response" },
        { disconnect = true, error = "Connection error: disconnected" },
        { cancel = true, error = "Request cancelled by user." },
    }
    local function testNonStreaming(index)
        local case = nonstream_cases[index]
        if not case then
            testUpdateCheck(1)
            return
        end

        local query = require("koassistant_gpt_query")
        local http = require("socket.http")
        local original_request = http.request
        -- The child inherits this HTTP fixture at fork. The real provider, query,
        -- pipe transport and dialog continue to run through their normal paths.
        http.request = function(request)
            if case.cancel then ffiutil.usleep(5000000) end
            if case.disconnect then return nil, "disconnected" end
            request.sink(case.body)
            request.sink(nil)
            return 1, case.status or 200, {}, case.status and "HTTP/1.1 400 Bad Request" or "HTTP/1.1 200 OK"
        end
        local completed = false
        local query_ok, result = pcall(query.query, { { role = "user", content = "fixture" } }, {
            provider = "ollama",
            features = { enable_streaming = false },
        }, function(ok, content, err)
            local success, problem = xpcall(function()
                assert(not completed, "Non-streaming query completed twice")
                completed = true
                assert(ok == (case.content ~= nil) and content == case.content and err == case.error,
                    ("Non-streaming case %d got %s, %q, %q"):format(index, tostring(ok), content or "", err or ""))
                assert(UIManager:getTopmostVisibleWidget() == reader, "Non-streaming dialog still open")
                assertReaped(function() testNonStreaming(index + 1) end)
            end, debug.traceback)
            if not success then done(false, problem) end
        end)
        http.request = original_request
        if not query_ok or not query.isStreamingInProgress(result) then
            done(false, "Could not start non-streaming query fixture: " .. tostring(result))
        elseif case.cancel then
            local dialog = UIManager:getTopmostVisibleWidget()
            UIManager:close(dialog)
        end
    end
    return testNonStreaming
end
