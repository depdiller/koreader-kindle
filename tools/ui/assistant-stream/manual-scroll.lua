local controls = ...
local UIManager = controls.UIManager
local Event = controls.Event
local Geom = controls.Geom
local time = controls.time

return function(dialog, screen, tap, output)
    local toggle = dialog.button_table:getButtonById("scroll_control")
    screen:shot(output .. "/stream-actions-compact.png")
    assert(toggle.text == "Jump to latest" and not toggle.did_truncation_tweaks,
        "Auto-scroll label needed font reduction or wrapping")
    tap(toggle)
    assert(toggle.text == "Autoscroll ON")
    UIManager:forceRePaint()
    screen:shot(output .. "/stream-manual-latest.png")
    local dbg = require("dbg")
    local refresh_log = assert(io.open(output .. "/stream-manual-refresh.tsv", "w"))
    refresh_log:write("swipe\tmode\tx\ty\tw\th\n")
    local cycle_log
    local function swipe(number)
        -- Jump to latest can rebuild the inner scroll widget.
        local widget = dialog._input_widget.text_widget
        local box = widget.dimen
        local before = UIManager.refresh_count
        local avoid = G_reader_settings:isTrue("avoid_flashing_ui")
        if cycle_log then assert(not UIManager.refresh_counted, "Pending refresh before swipe") end
        local count = 0
        local old_verbose_log = dbg.v
        function dbg:v(message, update, ...)
            if message == "triggering refresh" then
                local region = update.region
                refresh_log:write(("%d\t%s\t%d\t%d\t%d\t%d\n"):format(
                    number, update.mode, region.x, region.y, region.w, region.h))
                count = count + 1
            end
            return old_verbose_log(self, message, update, ...)
        end
        local paint_ok, paint_err = pcall(function()
            local at_line = widget.text_widget.virtual_line_num
            UIManager:sendEvent(Event:new("Gesture", {
                ges = "swipe", direction = "south", distance = math.floor(box.h / 2),
                pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 4) },
                time = time.now(),
            }))
            assert(widget.text_widget.virtual_line_num < at_line
                and toggle.text == "Jump to latest", "Swipe " .. number .. " did not move up in manual mode")
            UIManager:forceRePaint()
        end)
        dbg.v = old_verbose_log
        refresh_log:flush()
        assert(paint_ok, paint_err)
        assert(count > 0, "Stream scroll did not refresh the screen")
        if cycle_log then
            assert(not UIManager.refresh_counted, "Swipe left a pending refresh")
            cycle_log:write(number, "\t", tostring(avoid), "\t", UIManager.FULL_REFRESH_COUNT,
                "\t", before, "\t", UIManager.refresh_count, "\n")
        end
    end
    local previous_count = UIManager.refresh_count
    local previous_avoid = G_reader_settings:readSetting("avoid_flashing_ui")
    local scroll_ok, scroll_err = pcall(function()
        if os.getenv("KINDLE_ORIGINAL_STREAM") then
            cycle_log = assert(io.open(output .. "/stream-manual-cycle.tsv", "w"))
            cycle_log:write("swipe\tavoid_flashing_ui\tlimit\tbefore\tafter\n")
        end
        -- Keep the original two swipes for the shared assistant fixture.
        UIManager.refresh_count = 0
        swipe(1)
        swipe(2)
        screen:shot(output .. "/stream-manual-scrolled.png")
        if cycle_log then
            -- Replay from the same last line, just before a regional partial
            -- refresh would be promoted to flashui by UIManager.
            for i, avoid in ipairs({ false, true }) do
                tap(toggle)
                assert(toggle.text == "Autoscroll ON")
                UIManager:forceRePaint()
                G_reader_settings:saveSetting("avoid_flashing_ui", avoid)
                UIManager.refresh_count = UIManager.FULL_REFRESH_COUNT - 2
                swipe(2 * i + 1)
                swipe(2 * i + 2)
                screen:shot(output .. (avoid and "/stream-avoid.png" or "/stream-threshold.png"))
            end
        end
    end)
    UIManager.refresh_count = previous_count
    if cycle_log then
        G_reader_settings:saveSetting("avoid_flashing_ui", previous_avoid)
        cycle_log:close()
    end
    refresh_log:close()
    assert(scroll_ok, scroll_err)
end
