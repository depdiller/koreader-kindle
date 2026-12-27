local dbg = require("dbg")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")

return function(words, output)
    local screen = Device.screen
    local frame = words[1][1].dimen
    local region = Geom:new{ x = 0, y = 0, w = 8, h = 8 }
    assert(frame.x >= region.w and frame.y >= region.h, "The probe extends into the Vocabulary frame")
    local function pixels()
        local patch = {}
        for y = 0, region.h - 1 do
            for x = 0, region.w - 1 do
                patch[#patch + 1] = string.char(screen.bb:getPixel(x, y):getColor8().a)
            end
        end
        return table.concat(patch)
    end
    local before = pixels()
    local color = before:byte() > 127 and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
    local overlay = Widget:new{
        paintTo = function(_, bb, x, y)
            bb:paintRect(x, y, region.w, region.h, color)
        end,
    }

    screen:shot(output .. "/vocabulary-backdrop-before.png")
    UIManager:show(overlay, "ui", region)
    UIManager:forceRePaint()
    assert(pixels() ~= before, "The probe did not paint the exposed background")
    screen:shot(output .. "/vocabulary-backdrop-overlay.png")

    local updates = {}
    local original_log = dbg.v
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then updates[#updates + 1] = update end
        return original_log(self, message, update, ...)
    end
    local ok, err = pcall(function()
        UIManager:close(overlay, "ui", region)
        UIManager:forceRePaint()
    end)
    dbg.v = original_log
    assert(ok, err)
    screen:shot(output .. "/vocabulary-backdrop-after.png")
    local geometry = assert(io.open(output .. "/vocabulary-backdrop-refresh.tsv", "w"))
    geometry:write("mode\tx\ty\tw\th\n")
    for _, update in ipairs(updates) do
        local box = update.region
        geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", update.mode, box.x, box.y, box.w, box.h))
    end
    geometry:close()
    assert(pixels() == before, "Closing an overlay left stale pixels outside the Vocabulary frame")
    assert(#updates == 1 and updates[1].mode == "ui" and updates[1].region == region,
        "Restoring the exposed background refreshed more than the covered area")
end
