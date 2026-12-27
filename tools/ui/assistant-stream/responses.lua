local body = 'data: {"choices":[{"delta":{"content":"fixture"}}]}'
local ndjson_body = '{"message":{"content":"fixture"}}'
local reasoning_only = 'data: {"choices":[{"delta":{"reasoning_content":"working"}}]}'
local sse_error = 'data: {"error":{"message":"provider failed"}}'
local ndjson_error = '{"error":"provider failed"}'
local connection_error = 'Connection error: disconnected'
local transport_status = 'X-NON-200-STATUS:' .. connection_error
local function contentEvent(text)
    return "data: " .. require("json").encode({ choices = { { delta = { content = text } } } }) .. "\n\n"
end
local long_text = ("A streamed line of the fixture.\n"):rep(140) .. "Last streamed line."
local long_response = "data: " .. require("json").encode({
    choices = { { delta = { content = long_text } } },
}) .. "\n\n"
local cases = {
    { response = body .. '\n\ndata: [DONE]\n\n', content = "fixture" },
    { response = contentEvent("<th") .. contentEvent("ink>reason</Th")
        .. contentEvent("ink>fixture") .. "data: [DONE]\n\n", content = "fixture", reasoning = "reason" },
    { response = contentEvent("<3") .. "data: [DONE]\n\n", content = "<3" },
    { response = contentEvent("<") .. "data: [DONE]\n\n", content = "<" },
    { response = body .. '\n\ndata: {"choices":1}\n\n',
        error = "Failed to parse the AI response", partial = "fixture" },
    { response = body, content = "fixture" },
    { response = ndjson_body, content = "fixture" },
    { response = '{"done":true,"message":{"content":"fixture"}}', content = "fixture" },
    { response = ndjson_body .. '\n' .. ndjson_error, error = "provider failed", partial = "fixture" },
    { response = body .. '\n\n' .. sse_error .. '\n\n', error = "provider failed", partial = "fixture" },
    { response = body .. '\r\n\r\n' .. transport_status, error = connection_error, partial = "fixture" },
    { response = transport_status, error = connection_error },
    { response = reasoning_only .. '\n\n' .. sse_error, error = "provider failed" },
    { response = body, cancel = "waiting", error = "Request cancelled by user." },
    { response = body .. "\n\n", cancel = "content", partial = "fixture", error = "Request cancelled by user." },
    { response = long_response, cancel = "content", manual_scroll = true, partial = long_text, error = "Request cancelled by user." },
    { response = body .. "\n\n", cancel = "content", rotate = true, partial = "fixture", error = "Request cancelled by user." },
    { response = body .. "\n\n", cancel = "content", close_dialog = true, partial = "fixture", error = "Request cancelled by user." },
}

return cases
