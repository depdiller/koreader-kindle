local Device = require("device")
local FileManager = require("apps/filemanager/filemanager")
local JIT = require("jit")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

local assets = os.getenv("KINDLE_UI_DIR") or debug.getinfo(1, "S").source:match("^@(.+)/") or "."
local dispatch = assert(loadfile(assets .. "/assistant-startup/dispatch.lua"))
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local trace = assert(io.open(output .. "/assistant-startup.tsv", "w"))
local original_schedule = UIManager.scheduleIn
local deadlines = { [0.5] = true, [2] = true, [5] = true }
local stage = "direct"
local jobs = {}

local function record(...)
    local fields = {}
    for i = 1, select("#", ...) do fields[i] = tostring(select(i, ...)) end
    trace:write(table.concat(fields, "\t"), "\n")
    trace:flush()
end

local function registration(delay, callback, ...)
    local source = debug.getinfo(callback, "S").source
    if not source:find("koassistant.koplugin/", 1, true) then return false end
    -- The reviewed ZIP scheduled three anonymous callbacks without arguments.
    -- Current registrations pass their own deadline and share one callback.
    if select("#", ...) == 0 then return source:match("/main%.lua$") ~= nil end
    return select("#", ...) == 1 and (...) == delay
end

function UIManager:scheduleIn(delay, callback, ...)
    if deadlines[delay] and registration(delay, callback, ...) then
        jobs[stage] = jobs[stage] or {}
        local stage_jobs = jobs[stage]
        assert(not stage_jobs[delay], "Test witnessed duplicate registration deadline")
        stage_jobs[delay] = setmetatable({ callback }, { __mode = "v" })
        record("schedule", stage, delay)
    end
    return original_schedule(self, delay, callback, ...)
end

local function queued(name)
    local result = {}
    local stage_jobs = assert(jobs[name], "No startup callbacks observed for " .. name)
    for _, task in ipairs(UIManager._task_queue) do
        for delay, reference in pairs(stage_jobs) do
            if task.action == reference[1] and (task.args[1] == nil or task.args[1] == delay) then
                result[#result + 1] = delay
            end
        end
    end
    table.sort(result)
    return table.concat(result, ",")
end

local finished = false
local function finish(ok, err)
    if finished then return end
    finished = true
    UIManager.scheduleIn = original_schedule
    trace:close()
    if ok then
        print("KINDLE_UI_TEST_OK")
    else
        io.stderr:write(err .. "\n")
    end
    UIManager:quit(ok and 0 or 1)
end

local function guarded(task)
    local ok, err = xpcall(task, debug.traceback)
    if not ok then finish(false, err) end
end

local function later(delay, task)
    UIManager:scheduleIn(delay, guarded, task)
end

local function observeAttempts(instance, name, on_attempt)
    local plugin = assert(instance.koassistant)
    local scheduled = assert(jobs[name], "No file registrations for " .. name)
    if plugin._file_dialog_registration then
        for delay in pairs(deadlines) do
            assert(scheduled[delay] and scheduled[delay][1] == plugin._file_dialog_registration,
                "Unexpected file registration callback at " .. delay)
        end
    end
    local original = plugin.addFileDialogButtons
    local count = 0
    function plugin:addFileDialogButtons()
        count = count + 1
        local active = ReaderUI.instance == self.ui or FileManager.instance == self.ui
        local registered = self.file_dialog_buttons_added == true
        local result = original(self)
        record("attempt", name, count, active, registered, result == true)
        if on_attempt then on_attempt(count) end
        return result
    end
end

local function weak(instance)
    return setmetatable({ reader = instance, plugin = instance.koassistant }, { __mode = "v" })
end

local function collect(name, checkpoint, references)
    -- Cached LuaJIT traces can hold objects after the application releases them.
    -- Observe reference ownership with the same GC boundary on both archives.
    JIT.flush()
    collectgarbage("collect")
    collectgarbage("collect")
    record("collect", name, checkpoint, references.reader ~= nil, references.plugin ~= nil, queued(name))
end

local checkHistory, checkManager = dispatch(UIManager, record, later)

local function closeReader(name, reader, next_stage)
    local references = weak(reader)
    record("before-close", name, queued(name))
    stage = next_stage
    assert(reader:onHome())
    local manager = assert(FileManager.instance)
    assert(ReaderUI.instance == nil and reader.document == nil and not UIManager:isWidgetShown(reader))
    record("after-close", name, queued(name), ReaderUI.instance == nil, UIManager:isWidgetShown(manager) == true)
    return references
end

local function onReader(name, continuation, tries)
    local reader = ReaderUI.instance
    if reader and UIManager:isWidgetShown(reader) then
        record("reader", name, FileManager.instance == nil)
        continuation(reader)
    else
        assert(tries > 0, "Startup test did not reach the Reader")
        later(0.02, function() onReader(name, continuation, tries - 1) end)
    end
end

local function captureStartup()
    Device.screen:shot(output .. "/highlight.png")
    local memory = assert(io.open(output .. "/memory.tsv", "w"))
    memory:write("cycle\tlua_kib\n1\t", collectgarbage("count"), "\n")
    memory:close()
end

local function onOrdinaryReader(reader)
    observeAttempts(reader, "ordinary")
    assert(queued("ordinary") == "0.5,2,5", "Ordinary Reader did not reach early close before its first deadline")
    local references = closeReader("ordinary", reader, "manager-after-ordinary")
    observeAttempts(assert(FileManager.instance), "manager-after-ordinary")
    later(0.2, function() collect("ordinary", "early", references) end)
    later(5.2, function()
        collect("ordinary", "late", references)
        finish(true)
    end)
end

local function onDirectReader(reader)
    assert(queued("direct") == "0.5,2,5", "Direct Reader missed its registration deadlines")
    UIManager:forceRePaint()
    captureStartup()
    local file = reader.document.file
    observeAttempts(reader, "direct", function(count)
        if count ~= 2 then return end
        later(0, function()
            local active = assert(ReaderUI.instance)
            checkHistory(active, "direct")
            local references = closeReader("direct", active, "manager")
            later(0.2, function() collect("direct", "early", references) end)
            later(3.2, function() collect("direct", "late", references) end)
            observeAttempts(assert(FileManager.instance), "manager", function(manager_count)
                if manager_count ~= 3 then return end
                later(0, function()
                    local manager = assert(FileManager.instance)
                    checkManager(manager, file, references, function()
                        stage = "ordinary"
                        assert(FileManager.instance):openFile(file)
                        onReader("ordinary", onOrdinaryReader, 100)
                    end)
                end)
            end)
        end)
    end)
end

UIManager:nextTick(guarded, function()
    onReader("direct", onDirectReader, 100)
end)
