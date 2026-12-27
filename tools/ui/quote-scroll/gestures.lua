local Detector = require("device/gesturedetector")
local Device = require("device")
local Event = require("ui/event")
local Math = require("optmath")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

local function send(gesture)
    UIManager:sendEvent(Event:new("Gesture", gesture))
    UIManager:forceRePaint()
end

local function drag(area, points, duration)
    local detector = Detector:new{
        input = { main_finger_slot = 0, setTimeout = function() end, clearTimeout = function() end },
        screen = Device.screen, clock_id = 1, active_contacts = {}, previous_tap = {}, contact_count = 0,
    }
    local tev = { slot = 0, id = 1 }
    local start_time = time.now()
    local events = {}
    for i, point in ipairs(points) do
        tev.x, tev.y = area.x + point[1], area.y + point[2]
        tev.timev = start_time + time.ms(Math.round(duration * (i - 1) / (#points - 1)))
        if i == #points then tev.id = -1 end
        for _, gesture in ipairs(detector:feedEvent{ tev }) do
            send(gesture)
            events[gesture.ges] = true
            if point.after then point.after() end
        end
    end
    assert(detector.contact_count == 0)
    return events
end

return send, drag
