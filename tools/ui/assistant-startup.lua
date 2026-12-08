local Device = require("device")
local FileManager = require("apps/filemanager/filemanager")
local JIT = require("jit")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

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

function UIManager:scheduleIn(delay, callback, ...)
    if deadlines[delay] then
        local origin = debug.getinfo(callback, "S")
        if origin.source:match("koassistant%.koplugin/main%.lua$") and origin.linedefined < 370 then
            jobs[stage] = jobs[stage] or {}
            local stage_jobs = jobs[stage]
            assert(not stage_jobs[delay], "Test witnessed duplicate registration deadline")
            stage_jobs[delay] = setmetatable({ callback }, { __mode = "v" })
            record("schedule", stage, delay)
        end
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

local function press(dialog, label)
    UIManager:forceRePaint()
    assert(UIManager:isWidgetShown(dialog), "Expected visible dialog for " .. label)
    for _, row in ipairs(dialog.buttons) do
        for _, button in ipairs(row) do
            if button.text == label then
                assert(button.enabled ~= false)
                button.callback()
                return
            end
        end
    end
    error("Expected KOAssistant action " .. label)
end

local function checkChatAction(instance, file, action)
    local plugin = assert(instance.koassistant)
    local prototype = getmetatable(plugin).__index
    local original = prototype.showKOAssistantDialogForFile
    local receiver, received_file
    function prototype:showKOAssistantDialogForFile(target)
        receiver, received_file = self, target
    end
    local ok, err = xpcall(action, debug.traceback)
    prototype.showKOAssistantDialogForFile = original
    assert(ok, err)
    return receiver, received_file == file
end

local function checkHistory(reader, name)
    local file = reader.document.file
    local dispatched_here, file_matches = checkChatAction(reader, file, function()
        reader.history:onShowHist()
        local menu = assert(reader.history.booklist_menu)
        menu:onMenuHold({ file = file, text = "test-book.txt" })
        press(assert(menu.file_dialog), "Chat/Action (KOA)")
        if UIManager:isWidgetShown(menu.file_dialog) then UIManager:close(menu.file_dialog) end
        menu.close_callback()
    end)
    record("history", name, dispatched_here == reader.koassistant, file_matches)
end

local function checkManager(manager, file, retired, continuation)
    local plugin = assert(manager.koassistant)
    local function route(receiver)
        if receiver == plugin then return "active-manager" end
        if receiver and receiver == retired.plugin then return "closed-direct-reader" end
        return "unexpected"
    end
    local receiver, file_matches = checkChatAction(manager, file, function()
        manager.file_chooser:onFileHold({ path = file, is_file = true })
        local dialog = assert(manager.file_chooser.file_dialog)
        press(dialog, "Chat/Action (KOA)")
        if UIManager:isWidgetShown(dialog) then UIManager:close(dialog) end
    end)
    record("file-dialog", route(receiver), file_matches)

    local prototype = getmetatable(plugin).__index
    local original = prototype.compareSelectedBooks
    local expected = { [file] = true, [file .. ".other.txt"] = true }
    function prototype:compareSelectedBooks(files)
        prototype.compareSelectedBooks = original
        local count = 0
        for _ in pairs(files) do count = count + 1 end
        record("multi-select", route(self), count, files[file] == true and files[file .. ".other.txt"] == true)
        -- Let the real callback return before opening and closing another book.
        later(0, continuation)
    end
    local ok, err = xpcall(function()
        manager.selected_files = expected
        manager:onShowPlusMenu()
        press(assert(manager.plus_dialog), "Compare with KOAssistant")
        manager.selected_files = nil
    end, debug.traceback)
    if not ok then
        prototype.compareSelectedBooks = original
        error(err)
    end
end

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
