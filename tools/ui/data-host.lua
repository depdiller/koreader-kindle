local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local util = require("ffi/util")
local settings = require("docsettings")
local UIManager = require("ui/uimanager")

local function read(path)
    local f = assert(io.open(path, "rb"))
    local bytes = f:read("*a")
    f:close()
    return bytes
end

local function write(path, bytes)
    local f = assert(io.open(path, "wb"))
    assert(f:write(bytes))
    assert(f:close())
end

local function fds()
    local ids = {}
    for entry in lfs.dir("/proc/self/fd") do
        if tonumber(entry) then ids[#ids+1] = entry end
    end
    table.sort(ids)
    return table.concat(ids, ",")
end

local function processes(record, assets)
    local check = assert(loadfile(assets .. "/../test-ffi-subprocess.lua"))
    setfenv(check, setmetatable({ arg = {"ffi/util.lua", "frontend/util.lua"} }, { __index = _G }))()
    -- Observe the real wait status. The public API returns only whether the child is done.
    local status
    local system = setmetatable({ waitpid = function(pid, ptr, flags)
        local result = ffi.C.waitpid(pid, ptr, flags)
        if result == pid then status = tonumber(ptr[0]) end
        return result
    end }, { __index = ffi.C })
    local loader = assert(loadfile("ffi/util.lua"))
    local observer = setmetatable({ C = system, cdef = function() end }, { __index = ffi })
    local api = setfenv(loader, setmetatable({ require = function(name)
        return name == "ffi" and observer or require(name)
    end }, { __index = _G }))()
    local children = "/proc/self/task/" .. ffi.C.getpid() .. "/children"
    assert(read(children) == "")
    for _, mode in ipairs({"success", "failure", "cancel", "repeat"}) do
        local descriptors, tasks = fds(), {}
        for i, t in ipairs(UIManager._task_queue) do tasks[i] = t end
        status = nil
        local pid, fd = api.runInSubProcess(function(_, pipe)
            if mode == "failure" then os.exit(37) end
            if mode == "cancel" then
                assert(api.writeToFD(pipe, "R", false))
                ffi.C.usleep(5000000)
            end
            assert(api.writeToFD(pipe, mode .. "-reply", true))
        end, true)
        assert(pid and fd)
        local running = false
        if mode == "cancel" then
            local ready = ffi.new("char[1]")
            assert(ffi.C.read(fd, ready, 1) == 1 and ffi.string(ready, 1) == "R")
            running = not api.isSubProcessDone(pid)
            assert(running)
            api.terminateSubProcess(pid)
        end
        local body = api.readAllFromFD(fd)
        local done = api.isSubProcessDone(pid, true)
        local reaped = api.isSubProcessDone(pid)
        assert(#tasks == #UIManager._task_queue)
        for i, t in ipairs(tasks) do assert(t == UIManager._task_queue[i]) end
        record("process", mode, status, running, body, done, reaped, descriptors, fds(), read(children), #tasks, #UIManager._task_queue)
    end
end

local function sidecars(reader, output, record)
    local book = read(reader.document.file)
    local names = {"metadata.txt.lua", "custom_metadata.lua", "cover.png", "local.user", "koassistant_notebook.md"}
    local index = "koassistant_notebook_index"
    local screen = require("device").screen
    screen.bb:paintRect(0, 0, 80, 80, require("ffi/blitbuffer").COLOR_BLACK)
    screen:shot(output .. "/other.png")
    for _, mode in ipairs({"copy", "move", "write", "rename", "stock", "delete"}) do
        local work = output .. "/" .. mode
        assert(lfs.mkdir(work))
        local function seed(label, value)
            local path = work .. "/" .. label .. ".txt"
            write(path, label == "from" and book or "previous")
            local doc = settings:open(path)
            doc:saveSetting("annotations", {{text = value .. "-annotation"}})
            doc:saveSetting("font_size", label == "from" and 30 or 20)
            local folder = assert(doc:flush())
            write(folder .. "/custom_metadata.lua", 'return {title="' .. value .. '"}\n')
            write(folder .. "/cover.png", read(output .. (label == "from" and "/highlight.png" or "/other.png")))
            write(folder .. "/local.user", label)
            if label == "from" then
                if mode ~= "delete" then write(folder .. "/koassistant_notebook.md", "# First notebook\n") end
                G_reader_settings:saveSetting(index, {[path] = {title="Notebook"}})
            end
            return path
        end
        local source, target = seed("from", "first"), seed("to", "second")
        local function snapshot(phase, file)
            local folder = settings:getSidecarDir(file)
            local label = file:match("([^/]+)%.txt$")
            local metadata = folder .. "/" .. names[1]
            local present = lfs.attributes(metadata) ~= nil
            local data = present and settings:open(file).data
            local out = work .. "/" .. phase .. "-" .. label
            assert(lfs.mkdir(out))
            for _, name in ipairs(names) do
                local path = folder .. "/" .. name
                if lfs.attributes(path) then write(out .. "/" .. name, read(path)) end
            end
            if lfs.attributes(file) then write(out .. "/book.txt", read(file)) end
            for name in lfs.dir(folder) do assert(not name:match("%-tmp$")) end
            record("sidecar", mode, phase, label, present, data and data.font_size,
                data and data.annotations[1].text, data and data.doc_path == file, G_reader_settings:readSetting(index)[file] ~= nil)
        end
        snapshot("before", source)
        snapshot("before", target)
        local copy = mode == "copy" or mode == "stock"
        if mode == "delete" then
            assert(os.remove(source))
        elseif copy then
            assert(not util.copyFile(source, target))
        else
            assert(os.rename(source, target))
        end
        local open, rename, count = io.open, os.rename, 0
        local staged = settings:getSidecarDir(target) .. "/cover.png.copy-tmp"
        io.open = function(path, flags)
            local f, err = open(path, flags)
            if mode == "write" and path == staged and flags == "wb" and f then
                return { write = function(_, bytes)
                    count = count + 1
                    assert(f:write(bytes:sub(1, 8)))
                    return nil, "injected short write"
                end, close = function() return f:close() end }
            end
            return f, err
        end
        os.rename = function(from, to)
            if mode == "rename" and from == staged then
                count = count + 1
                return nil, "injected rename"
            end
            return rename(from, to)
        end
        local ok, err = xpcall(function()
            if mode == "stock" then
                settings._original_updateLocation(source, target, true)
            elseif mode == "delete" then
                settings.updateLocation(source)
            else
                settings.updateLocation(source, target, copy)
            end
        end, tostring)
        io.open, os.rename = open, rename
        if not ok then
            assert(mode == "delete" and err:match("koassistant%.koplugin/main%.lua:%d+: table index is nil$"), err)
            print("DELETE_FAILURE", err)
        end
        record("sidecar", mode, "faults", count, ok)
        snapshot("after", source)
        snapshot("after", target)
    end
end

return function(reader, output, record, assets)
    local scope = os.getenv("KINDLE_DATA_SCOPE")
    if scope ~= "runtime.data-repairs" then processes(record, assets) end
    if scope ~= "runtime.data-overrides" then sidecars(reader, output, record) end
end
