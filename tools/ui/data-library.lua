local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local screen = require("device").screen
local settings = require("docsettings")
local util = require("ffi/util")
local time = require("ui/time")

local function covers(reader, output, record)
    local book = reader.document.file
    local source = "screenshot.png"
    local lfs = require("libs/libkoreader-lfs")
    local fixed = 1759844279
    local function open(path)
        assert(reader.screenshot:onScreenshot(path))
        UIManager:forceRePaint()
        local dialog = UIManager:getTopmostVisibleWidget()
        local button = dialog.buttontable.buttons_layout[1][2]
        assert(button.text == "Set as book cover")
        return dialog, button.dimen
    end
    local dialog, box = open(source)
    screen:shot(output .. "/dialog.png")
    assert(settings:flushCustomCover(book, output .. "/dialog.png"))
    local cover = assert(settings:findCustomCoverFile(book))
    assert(lfs.touch(cover, fixed, fixed))
    local function tap(stage, file, fail)
        assert(not util.copyFile(file, output .. "/" .. stage .. "-input.png"))
        local flush, broadcast, rename = settings.flushCustomCover, UIManager.broadcastEvent, os.rename
        -- Simulate one-second timestamp granularity at installation, before cache invalidation.
        os.rename = function(from, to)
            if to == cover then assert(lfs.touch(from, fixed, fixed)) end
            return rename(from, to)
        end
        local events = {}
        settings.flushCustomCover = function(self, path, image)
            assert(path == book and file == image)
            events[#events+1] = "flush"
            if fail then return false end
            return flush(self, path, image)
        end
        UIManager.broadcastEvent = function(self, event, ...)
            if event.handler == "onInvalidateMetadataCache" then
                assert(event.args[1] == book)
                events[#events+1] = "invalidate"
            elseif event.handler == "onBookMetadataChanged" then
                events[#events+1] = "changed"
            end
            return broadcast(self, event, ...)
        end
        local ok, err = xpcall(function()
            local center = Geom:new{x=math.floor(box.x + box.w/2), y=math.floor(box.y + box.h/2)}
            UIManager:sendEvent(Event:new("Gesture", {ges="tap", pos=center, time=time.now()}))
            UIManager:forceRePaint()
        end, debug.traceback)
        settings.flushCustomCover, UIManager.broadcastEvent, os.rename = flush, broadcast, rename
        assert(ok, err)
        local visible = UIManager:getTopmostVisibleWidget()
        assert(visible == (fail and dialog or reader))
        local exists = io.open(file, "rb")
        if exists then
            exists:close()
            assert(not util.copyFile(file, output .. "/" .. stage .. "-retained.png"))
        end
        assert(not util.copyFile(cover, output .. "/" .. stage .. "-disk.png"))
        local image, path = reader.bookinfo:getCoverImage(nil, book)
        assert(image and path == cover)
        image:writePNG(output .. "/" .. stage .. "-loaded.png")
        image:free()
        record("cover", stage, tostring(file == cover), tostring(exists ~= nil), visible == dialog,
            table.concat(events, ","), box.x, box.y, box.w, box.h, lfs.attributes(cover, "modification"))
    end
    local function view(stage)
        reader.bookinfo:show(book)
        UIManager:forceRePaint()
        local page = UIManager:getTopmostVisibleWidget()
        local item
        for _, row in ipairs(page.layout) do
            if row[1].value == "Tap to display" and row[1].key:find("Cover image:", 1, true) then
                item = row[1]
                break
            end
        end
        local d = assert(item, "Custom cover row not visible").dimen
        screen:shot(output .. "/" .. stage .. "-bookinfo.png")
        local center = Geom:new{x=math.floor(d.x + d.w/2), y=math.floor(d.y + d.h/2)}
        UIManager:sendEvent(Event:new("Gesture", {ges="tap", pos=center, time=time.now()}))
        UIManager:forceRePaint()
        local viewer = UIManager:getTopmostVisibleWidget()
        assert(viewer.fullscreen and viewer._image_wg and not viewer.buttons_visible)
        screen:shot(output .. "/" .. stage .. "-visible.png")
        record("cover-view", stage, d.x, d.y, d.w, d.h, center.x, center.y)
        viewer:onClose()
        assert(UIManager:getTopmostVisibleWidget() == page)
        page:onClose()
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == reader)
    end
    tap("failure", source, true)
    tap("retry", source, false)
    view("retry")
    dialog, box = open(cover)
    assert(lfs.touch(cover, fixed, fixed))
    tap("same", cover, false)
    -- Same path, unchanged timestamp, different aspect ratio. The dimensions cache
    -- and the first rendered tile must both follow the replacement.
    local crop = screen.bb:viewport(0, 0, screen:getWidth(), math.floor(screen:getHeight() / 2))
    crop:writePNG(output .. "/resize-input.png")
    assert(settings:flushCustomCover(book, output .. "/resize-input.png"))
    assert(lfs.touch(cover, fixed, fixed))
    assert(not util.copyFile(cover, output .. "/resize-disk.png"))
    local resized, path = reader.bookinfo:getCoverImage(nil, book)
    assert(resized and path == cover)
    resized:writePNG(output .. "/resize-loaded.png")
    resized:free()
    view("resize")
end

local function clock(reader, output, record)
    local FM = require("apps/filemanager/filemanager")
    local dbg = require("dbg")
    local now, date, verbose = os.time, os.date, dbg.v
    local instant = now{year=2025, month=10, day=7, hour=13, min=37, sec=59}
    os.time = function(t) return t and now(t) or instant end
    os.date = function(fmt, t) return date(fmt, t or instant) end
    local ok, err = xpcall(function()
        G_reader_settings:saveSetting("navbar_homescreen_module_order", {"clock", "__page_break__"})
        G_reader_settings:saveSetting("navbar_homescreen_clock_enabled", true)
        reader:onHome()
        local fm = assert(FM.instance)
        local plugin = assert(fm._simpleui_plugin)
        local HS = require("sui_homescreen")
        HS.show()
        local hs = assert(HS._instance)
        UIManager:forceRePaint()
        local function timer()
            local tick
            for _, task in ipairs(UIManager._task_queue) do
                if debug.getinfo(task.action, "S").source:match("module_clock%.lua$") then
                    assert(not tick)
                    tick = task.action
                end
            end
            return tick
        end
        local function showTime(root)
            if type(root.text) == "string" and root.text:match("%d%d:%d%d") then return root.text end
            for _, child in ipairs(root) do
                if type(child) == "table" then
                    local text = showTime(child)
                    if text then return text end
                end
            end
        end
        local function capture(stage)
            local w = hs._clock_body_ref[assert(hs._clock_body_idx)]
            if hs._clock_is_wrapped then w = w[1] end
            local bar = assert(hs._navbar_topbar)
            for _, pair in ipairs({{"top",bar}, {"module",w}}) do
                local d = pair[2].dimen
                record("clock", stage, pair[1], showTime(pair[2]), d.x, d.y, d.w, d.h)
            end
            screen:shot(output .. "/" .. stage .. ".png")
        end
        local stage = "minute"
        dbg.v = function(self, msg, request, ...)
            if msg == "triggering refresh" then
                local r = request.region
                record("clock", stage, request.mode, r.x, r.y, r.w, r.h)
            end
            return verbose(self, msg, request, ...)
        end
        capture("before")
        local tick = assert(timer(), "No SimpleUI timer")
        UIManager:unschedule(tick)
        instant = instant + 2
        tick()
        UIManager:forceRePaint()
        capture("after")
        assert(timer() == tick and plugin._topbar_timer)
        dbg.v = verbose
        UIManager:close(hs)
        UIManager:forceRePaint()
        stage = "closed"
        assert(not HS._instance and not timer())
        screen:shot(output .. "/closed.png")
        dbg.v = function(self, msg, ...)
            assert(msg ~= "triggering refresh", "Closed clock repainted")
            return verbose(self, msg, ...)
        end
        instant = instant + 60
        tick()
        UIManager:forceRePaint()
        record("clock", stage, HS._instance == nil, timer() == nil)
        screen:shot(output .. "/stale.png")
    end, debug.traceback)
    os.time, os.date, dbg.v = now, date, verbose
    assert(ok, err)
end

return function(reader, output, record)
    local scope = os.getenv("KINDLE_DATA_SCOPE")
    if scope ~= "runtime.data-overrides" then covers(reader, output, record) end
    if scope ~= "runtime.data-repairs" then clock(reader, output, record) end
end
