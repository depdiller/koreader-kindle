local Device = require("device")

if Device.model ~= "KindlePaperWhite6" or not Device:supportsScreensaver() then
    return
end

local UIManager = require("ui/uimanager")
local intoScreenSaver = Device.intoScreenSaver
local outofScreenSaver = Device.outofScreenSaver
local exitingScreenSaver = Device.exitingScreenSaver
local awaiting_exit = false

function Device:intoScreenSaver(...)
    awaiting_exit = false
    return intoScreenSaver(self, ...)
end

function Device:outofScreenSaver(...)
    if self.screen_saver_mode then
        awaiting_exit = true
    end
    return outofScreenSaver(self, ...)
end

function Device:exitingScreenSaver(...)
    exitingScreenSaver(self, ...)
    local refresh = awaiting_exit and not self.screen_saver_mode
    awaiting_exit = false
    if refresh then
        -- OutOfSS requests dismissal; ExitingSS confirms the native screensaver has closed.
        UIManager:setDirty("all", "full")
    end
end
