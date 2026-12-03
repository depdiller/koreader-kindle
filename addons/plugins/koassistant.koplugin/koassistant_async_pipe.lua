local ffi = require("ffi")
local bit = require("bit")
local ffiutil = require("ffi/util")
local UIManager = require("ui/uimanager")

local AsyncPipe = {}

-- Start a child with a pipe for a complete response. On success, return a cancellation
-- function. A startup failure returns nil, the failure stage and the system error.
-- The result callback receives (true, response) or (false, stage, system_error).
function AsyncPipe.start(work, on_result, timeout)
    local fork_ok, pid, fd = pcall(ffiutil.runInSubProcess, work, true)
    if not fork_ok or not pid then
        return nil, "start", fork_ok and fd or pid
    end

    local poll, watchdog
    local closed = false
    local function close(terminate)
        if closed then return end
        closed = true
        if poll then UIManager:unschedule(poll) end
        if watchdog then UIManager:unschedule(watchdog) end
        ffi.C.close(fd)

        local function reap()
            -- Kill can race with the child's setpgid(), so retry until it exits.
            if terminate then ffiutil.terminateSubProcess(pid) end
            if not ffiutil.isSubProcessDone(pid) then
                UIManager:scheduleIn(0.1, reap)
            end
        end
        reap()
    end

    local nonblocking = ffi.os == "OSX" and 4 or ffi.C.O_NONBLOCK
    local would_block = ffi.os == "OSX" and 35 or ffi.C.EAGAIN
    local flags = ffi.C.fcntl(fd, 3) -- F_GETFL
    if flags < 0 or ffi.C.fcntl(fd, 4, ffi.cast("int", bit.bor(flags, nonblocking))) < 0 then -- F_SETFL
        local err = ffi.errno()
        close(true)
        return nil, "read", err
    end

    local response = {}
    local chunk_size = 64 * 1024
    local buffer = ffi.new("char[?]", chunk_size)
    poll = function()
        if closed then return end
        -- Bound work per tick even while the child can keep writing.
        for _ = 1, 4 do
            local size = tonumber(ffi.C.read(fd, buffer, chunk_size))
            if size > 0 then
                response[#response + 1] = ffi.string(buffer, size)
            elseif size == 0 then
                close(false)
                on_result(true, table.concat(response))
                return
            else
                local err = ffi.errno()
                if err == would_block then break end
                if err ~= ffi.C.EINTR then
                    close(true)
                    on_result(false, "read", err)
                    return
                end
            end
        end
        UIManager:scheduleIn(0.1, poll)
    end
    if timeout then
        watchdog = function()
            if closed then return end
            close(true)
            on_result(false, "timeout")
        end
        UIManager:scheduleIn(timeout, watchdog)
    end
    UIManager:scheduleIn(0.05, poll)
    return function() close(true) end
end

return AsyncPipe
