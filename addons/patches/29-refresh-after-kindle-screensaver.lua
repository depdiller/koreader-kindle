local Device = require("device")

if Device.model ~= "KindlePaperWhite6" or not Device:supportsScreensaver() then
    return
end

local UIManager = require("ui/uimanager")
local intoScreenSaver = Device.intoScreenSaver
local outofScreenSaver = Device.outofScreenSaver
local exitingScreenSaver = Device.exitingScreenSaver
local awaiting_exit = false

-- OutOfSS requests dismissal. Only ExitingSS confirms native dismissal.
-- A delayed or gesture-driven cover still owns its own full refresh.
local function transition(pending, event, cover_visible)
    if event == "IntoSS" then return false end
    if event == "OutOfSS" and cover_visible then return true end
    if event == "ExitingSS" then return false, pending and not cover_visible end
    return pending
end

function Device:intoScreenSaver(...)
    awaiting_exit = transition(awaiting_exit, "IntoSS")
    return intoScreenSaver(self, ...)
end

function Device:outofScreenSaver(...)
    awaiting_exit = transition(awaiting_exit, "OutOfSS", self.screen_saver_mode)
    return outofScreenSaver(self, ...)
end

function Device:exitingScreenSaver(...)
    exitingScreenSaver(self, ...)
    local refresh
    awaiting_exit, refresh = transition(awaiting_exit, "ExitingSS", self.screen_saver_mode)
    if refresh then
        UIManager:setDirty("all", "full")
    end
end
