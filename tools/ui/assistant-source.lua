local Device = require("device")
local dbg = require("dbg")
local Dialogs = require("koassistant_dialogs")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local translate = require("koassistant_gettext")

local Source = {}

local function close(widget)
    UIManager:close(widget)
    UIManager:forceRePaint()
end

local function openSource(owner, tap, label, above)
    UIManager:forceRePaint()
    local subtitle = assert(owner._titlebar.subtitle_widget)
    if label then
        assert(subtitle.text == translate(label) .. "  ›" and not subtitle:isTruncated(), subtitle.text)
    end
    local target = owner:getSentBookTextTouchArea()
    tap(target.x + math.floor(target.w / 2), target.y + math.floor(target.h / 2))
    local panel = assert(owner._actions_menu, "Tapping the title did not open the request source")
    assert(panel.title == translate("Book text sent"))
    local header = owner._titlebar.dimen
    local box = panel.frame.dimen
    if above then
        assert(box.y + box.h < header.y, "Moved answer's title was covered")
    else
        assert(box.y > header.y + header.h, "Answer's title was covered")
    end
    assert(box.y >= 0 and box.y + box.h <= Device.screen:getHeight())
    return panel
end

local assets = os.getenv("KINDLE_UI_DIR") or debug.getinfo(1, "S").source:match("^@(.+)/") or "."
local dir = assets .. "/assistant-source/"

local controls = {
    Device = Device,
    dbg = dbg,
    Dialogs = Dialogs,
    Event = Event,
    UIManager = UIManager,
    translate = translate,
    close = close,
    openSource = openSource,
}

local checkSavedRetry = assert(loadfile(dir .. "saved-retry.lua"))(controls)
local checkRequests = assert(loadfile(dir .. "requests.lua"))(controls)
local checkLifecycle = assert(loadfile(dir .. "lifecycle.lua"))(controls)

function Source.checkRequests(reader, output, replaceQuery, tap)
    return checkRequests(reader, output, replaceQuery, tap, checkSavedRetry)
end

Source.checkLifecycle = checkLifecycle

return Source
