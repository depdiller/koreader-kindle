local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local directory = assert(os.getenv("KINDLE_ACCEPT_DIR"))
local group = assert(os.getenv("KINDLE_ACCEPT_GROUP"))
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))

return function(reader, point, path, finish)
    if type(path) == "function" then finish, point = path, nil end -- standalone plugin
    local trace = assert(io.open(output .. "/observations.tsv", "w"))
    local mark, stop = dofile(directory .. "/../display-trace.lua")(output)
    local seen, closed = {}, false
    local function complete(ok, problem)
        assert(not closed, "Duplicate acceptance completion")
        closed = true
        stop()
        trace:close()
        finish(ok, problem)
    end
    local function probe(state, label, value)
        assert(type(state) == "string" and state:match("^[%w.-]+/[%w-]+$"), tostring(state))
        assert(label:match("^[a-z0-9-]+$") and not seen[label], label)
        assert(value ~= nil and not tostring(value):find("[\t\r\n]"), label)
        seen[label] = true
        UIManager:forceRePaint()
        mark(label)
        Screen:shot(output .. "/probe-" .. label .. ".png")
        trace:write(state, "\t", label, "\t", tostring(value), "\t",
            Screen:getWidth(), "\t", Screen:getHeight(), "\n")
        trace:flush()
    end
    local function repair(label, result)
        assert(label:match("^[a-z0-9-]+$") and not seen[label], label)
        seen[label] = true
        local prefix = output .. "/repair-" .. label
        UIManager:forceRePaint()
        mark("repair-" .. label)
        Screen:shot(prefix .. ".png")
        local outcome = assert(io.open(prefix .. ".txt", "w"))
        outcome:write(result, "\n")
        outcome:close()
    end
    local ok, err = xpcall(function()
        dofile(directory .. "/" .. group .. ".lua")(reader, point, probe, complete, repair)
    end, debug.traceback)
    if not ok then complete(false, err) end
end
