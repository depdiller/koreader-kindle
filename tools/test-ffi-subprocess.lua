-- Load the shipped ffi/util with POSIX failures injected before any child is created.
local source, frontend_util = arg[1], arg[2]
assert(source and frontend_util, "Usage: luajit tools/test-ffi-subprocess.lua FFI_UTIL FRONTEND_UTIL")
local errno, fork_result, wait_for_child
local closed = {}
local system = {
    EINTR = 4,
    WNOHANG = 1,
    pipe = function(fds)
        fds[0], fds[1] = 100, 101
        return 0
    end,
    fork = function()
        errno = 11
        return fork_result
    end,
    close = function(fd)
        closed[#closed + 1] = fd
        errno = 9
        return 0
    end,
    strerror = tostring,
    waitpid = function(...) return wait_for_child(...) end,
}
local fake_ffi = {
    C = system,
    os = "Linux",
    cdef = function() end,
    errno = function() return errno end,
    new = function() return {} end,
    string = tostring,
}
local rules = { ffi = fake_ffi, ["libs/libkoreader-lfs"] = {}, ["ffi/posix_h"] = {} }
local loader = assert(loadfile(source))
local util = setfenv(loader, setmetatable({
    require = function(name) return rules[name] or require(name) end,
}, { __index = _G }))()
local function child() error("Unexpected child process") end

fork_result = -1
local pid, err = util.runInSubProcess(child, true)
assert(not pid and err == "fork failed: 11")
assert(#closed == 2 and closed[1] == 100 and closed[2] == 101, "fork failure leaked pipe descriptors")

fork_result = 482
closed = {}
wait_for_child = function()
    errno = 10
    return -1
end
pid, err = util.runInSubProcess(child, true, true)
assert(not pid and err == "double fork failed: 10")
assert(#closed == 2 and closed[1] == 100 and closed[2] == 101)

closed = {}
local calls = 0
wait_for_child = function(child_pid)
    calls = calls + 1
    if calls == 1 then
        errno = system.EINTR
        return -1
    end
    return child_pid
end
local read_fd
pid, read_fd = util.runInSubProcess(child, true, true)
assert(calls == 2 and pid == 482 and read_fd == 100 and #closed == 1 and closed[1] == 101)
calls = 0
assert(not util.isSubProcessDone(pid), "Interrupted wait reported the worker as reaped")
assert(util.isSubProcessDone(pid))
calls = 0
assert(util.isSubProcessDone(pid, true) and calls == 2, "Blocking wait returned before the child exited")

local io_under_test = {}
getfenv(loader).io = io_under_test
local source_closed = false
io_under_test.open = function(path)
    if path == "source" then
        return { close = function() source_closed = true end }
    end
    return nil, "read-only destination"
end
assert(util.copyFile("source", "destination") == "read-only destination")
assert(source_closed, "Failed copy left the source descriptor open")

-- Native DocSettings relies on the util writer's result before cleaning old sidecars.
local files = { ["metadata.epub.lua"] = "previous" }
local fault
local native_writer = setfenv(assert(loadfile(frontend_util)), setmetatable({
    bit = require("bit"),
    require = function(name)
        if name == "lpeg" then return require(name) end
        return name == "ffi/util" and {
            fsyncOpenedFile = function() return true end,
            fsyncDirectory = function() return true end,
        } or {}
    end,
    io = { open = function(path, mode)
        assert(mode == "wb")
        files[path] = ""
        return {
            write = function(_, content)
                files[path] = content
                return true
            end,
            flush = function() return true end,
            close = function()
                if fault then return nil, "disk full" end
                return true
            end,
        }
    end },
    os = {
        remove = function(path) files[path] = nil end,
        rename = function(from, to)
            files[to], files[from] = files[from], nil
            return true
        end,
    },
}, { __index = _G }))()
fault = true
assert(not native_writer.writeToFile("replacement", "metadata.epub.lua", true))
assert(files["metadata.epub.lua"] == "previous" and not files["metadata.epub.lua.write-tmp"])
fault = false
assert(native_writer.writeToFile("replacement", "metadata.epub.lua", true))
assert(files["metadata.epub.lua"] == "replacement" and not files["metadata.epub.lua.write-tmp"])

print("Subprocess, file-copy descriptor and metadata write checks passed")
