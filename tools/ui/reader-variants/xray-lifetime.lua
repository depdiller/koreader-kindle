local UIManager = require("ui/uimanager")

return function(trace, reader, details, shown_count, start_pos, done, write)
    collectgarbage("collect")
    collectgarbage("collect")
    local remaining = 0
    for _ in pairs(details) do remaining = remaining + 1 end
    write(trace, "xray-closed", shown_count, remaining, start_pos, reader.rolling.xpointer,
        UIManager:getTopmostVisibleWidget() == reader)
    done(true)
end
