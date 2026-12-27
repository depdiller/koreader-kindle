-- Shared across independent handlers and a reload of the public plugin module.
-- KOAssistantStreaming is the existing KOReader-facing busy flag.
local Activity = {}
local count = 0

function Activity.start()
    count = count + 1
    _G.KOAssistantStreaming = true
end

function Activity.finish()
    count = count - 1
    _G.KOAssistantStreaming = count > 0 and true or nil
    return count == 0
end

function Activity.isActive()
    return count > 0 or _G.KOAssistantStreaming
end

return Activity
