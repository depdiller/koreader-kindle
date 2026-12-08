-- Exercise the installed touch zones and the real repaint queue in a visible CRE book.
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local dbg = require("dbg")
local time = require("ui/time")
local screen = Device.screen
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local deadline = time.now() + time.s(20)

local function verify()
    local reader = ReaderUI.instance
    if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
        assert(time.now() < deadline, "Reader did not become visible")
        UIManager:scheduleIn(0.05, verify)
        return
    end
    local log = assert(io.open(output .. "/scroll.tsv", "w"))
    local verbose = dbg.v
    local ok, err = xpcall(function()
        for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
        local rolling = assert(reader.rolling)
        reader:handleEvent(Event:new("SetViewMode", "scroll"))
        UIManager:forceRePaint()
        assert(reader.view.view_mode == "scroll")
        local stage, tick = "highlight", time.now()
        local x, y = math.floor(screen:getWidth()/2), math.floor(screen:getHeight()/2)
        local function gesture(ges, distance)
            tick = tick + time.ms(400)
            UIManager:sendEvent(Event:new("Gesture", {ges=ges, time=tick, direction="north",
                pos=Geom:new{x=x, y=y-distance}, relative=Geom:new{x=0, y=-distance}, distance=distance}))
        end
        dbg.v = function(self, msg, request, ...)
            if msg == "triggering refresh" then
                local r = request.region
                log:write(stage, "\trefresh\t", request.mode, "\t", r.x, "\t", r.y, "\t", r.w, "\t", r.h, "\n")
            end
            return verbose(self, msg, request, ...)
        end
        local function frame()
            UIManager:forceRePaint()
            assert(UIManager:getTopmostVisibleWidget() == reader)
            log:write(stage, "\tframe\t", rolling.current_pos, "\t", tostring(UIManager.currently_scrolling),
                "\t", tostring(rolling._pan_started == true), "\t", reader.document:getXPointer(), "\n")
            screen:shot(output .. "/" .. stage .. ".png")
        end
        local function pan(name, distance)
            stage = name
            gesture("pan", 8)
            gesture("pan", distance)
            frame()
        end
        frame()
        pan("interrupted", 72)
        stage = "reset"
        Device.input:inhibitInput(true)
        Device.input:inhibitInput(false)
        frame()
        assert(rolling.xpointer == reader.document:getXPointer())
        pan("next", 48)
        stage = "released"
        gesture("pan_release", 48)
        frame()
        pan("closing", 96)
        stage = "closed"
        local file = reader.document.file
        reader:onClose()
        assert(not ReaderUI.instance and not UIManager.currently_scrolling and not rolling._pan_started)
        local saved = assert(require("docsettings"):open(file):readSetting("last_xpointer"))
        log:write("closed\tsaved\t", saved, "\n")
        local memory = assert(io.open(output .. "/memory.tsv", "w"))
        memory:write("stage\tlua_kib\nclosed\t", collectgarbage("count"), "\n")
        memory:close()
    end, debug.traceback)
    dbg.v = verbose
    log:close()
    if not ok then print(err) else print("KINDLE_UI_TEST_OK") end
    UIManager:quit(ok and 0 or 1)
end
UIManager:tickAfterNext(verify)
