-- Replace only the UI test driver in the disposable SDL profile.
local UIManager = require("ui/uimanager")
local ReaderUI = require("apps/reader/readerui")
local time = require("ui/time")
local screen = require("device").screen
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local assets = assert(os.getenv("KINDLE_DATA_ASSETS"))
local host = os.getenv("KINDLE_DATA_PROFILE") == "host"
local deadline = time.now() + time.s(20)
local function record(trace, ...)
    local row = {}
    for i = 1, select("#", ...) do row[i] = tostring(select(i, ...)) end
    local f = assert(io.open(output .. "/" .. trace .. ".tsv", "a"))
    assert(f:write(table.concat(row, "\t"), "\n"))
    assert(f:close())
end

local function verify()
    local reader = ReaderUI.instance
    if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
        assert(time.now() < deadline, "Reader did not become visible")
        UIManager:scheduleIn(0.05, verify)
        return
    end
    local ok, err = xpcall(function()
        for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
        UIManager:forceRePaint()
        screen:shot(output .. "/highlight.png")
        local run = dofile(assets .. (host and "/data-host.lua" or "/data-library.lua"))
        run(reader, output, record, assets)
        local f = assert(io.open(output .. "/memory.tsv", "w"))
        f:write("stage\tlua_kib\nreader\t", collectgarbage("count"), "\n")
        f:close()
        if ReaderUI.instance then reader:onClose(false) end
    end, debug.traceback)
    if not ok then print(err) else print("KINDLE_UI_TEST_OK") end
    UIManager:quit(ok and 0 or 1)
end
UIManager:tickAfterNext(verify)
