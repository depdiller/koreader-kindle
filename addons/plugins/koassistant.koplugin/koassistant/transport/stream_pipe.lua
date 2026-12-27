local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local ffi = require("ffi")
local ffiutil = require("ffi/util")
local collectChild = require("koassistant_child")

-- The descriptor, child and read buffer belong to a single request.
return function()
    local pid, parent_read_fd
    local chunksize = 1024 * 16
    local buffer = ffi.new('char[?]', chunksize, {0})
    local buffer_ptr = ffi.cast('void*', buffer)

    local function start(backgroundQueryFunc)
        pid, parent_read_fd = ffiutil.runInSubProcess(backgroundQueryFunc, true)
        return pid
    end

    local function close()
        if type(parent_read_fd) == "number" then
            ffi.C.close(parent_read_fd)
        end
        parent_read_fd = nil
        if pid then
            local child = pid
            pid = nil
            collectChild(ffiutil, UIManager, child, true)
        end
    end

    local function poll(consume, finishStream)
        local readsize = ffiutil.getNonBlockingReadSize(parent_read_fd)
        if readsize == 0 and pid and ffiutil.isSubProcessDone(pid) then
            pid = nil
            -- The child can write between the first size check and waitpid.
            readsize = ffiutil.getNonBlockingReadSize(parent_read_fd)
        end
        local eof = readsize == 0 and not pid
        if eof or (readsize and readsize > 0) then
            local bytes_read = eof and 0 or tonumber(ffi.C.read(parent_read_fd, buffer_ptr, chunksize))
            if bytes_read < 0 then
                local err = ffi.errno()
                logger.warn("readAllFromFD() error: " .. ffi.string(ffi.C.strerror(err)))
                finishStream(_("Failed to read the AI response"))
                return
            else
                eof = bytes_read == 0
                -- Parse the final line even when the response ended without a newline.
                local data_chunk = eof and "\n" or ffi.string(buffer, bytes_read)
                if consume(data_chunk) then return end
            end
        elseif readsize ~= 0 then
            -- Error reading
            local err = ffi.errno()
            logger.warn("Error reading from parent_read_fd:", err, ffi.string(ffi.C.strerror(err)))
            finishStream(_("Failed to read the AI response"))
            return
        end

        if eof then
            finishStream()
        end
    end

    return { start = start, poll = poll, close = close }
end
