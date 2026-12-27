local json = require("json")
local logger = require("logger")
local AsyncPipe = require("koassistant_async_pipe")
local ffi = require("ffi")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local _ = require("koassistant_gettext")

local WARMUP_TIMEOUT = 0.5      -- Quick TCP warmup before fork (macOS fix)
local DOWNLOAD_TIMEOUT = 120    -- 2 minutes for ~1.4MB zip on slow WiFi
local IS_MACOS = ffi.os == "OSX"

local function warmUpConnection(url)
    -- Only needed on macOS, where subprocess HTTPS can hang without DNS warmup.
    if not IS_MACOS then return end
    local host = url:match("^https://([^/:]+)")
    if not host then return end
    pcall(function()
        local sock = require("socket").tcp()
        sock:settimeout(WARMUP_TIMEOUT)
        sock:connect(host, 443)
        sock:close()
    end)
end

local function fetchWithAbsoluteTimeout(url, timeout, callback)
    warmUpConnection(url)
    local error_marker = "\n__UPDATE_CHECK_ERROR__:"
    local function fetch(_, fd)
        local ok, result, code = pcall(function()
            local http = require("socket.http")
            local su_ok, socketutil = pcall(require, "socketutil")
            if su_ok and socketutil then
                socketutil:set_timeout(8, 15)
            else
                require("ssl.https").TIMEOUT = 8
            end
            return http.request{
                url = url,
                method = "GET",
                headers = {
                    ["Accept"] = "application/vnd.github.v3+json",
                    ["User-Agent"] = "KOReader-KOAssistant-Plugin",
                },
                sink = function(chunk)
                    if chunk and not ffiutil.writeToFD(fd, chunk) then
                        return nil, "Failed to write update response"
                    end
                    return 1
                end,
            }
        end)
        if not ok or not result or code ~= 200 then
            ffiutil.writeToFD(fd, error_marker .. tostring(ok and code or result))
        end
    end

    local cancel, stage, detail = AsyncPipe.start(fetch, function(ok, response, err)
        if not ok then
            callback(false, response == "timeout" and "Timeout" or tostring(err or response))
            return
        end
        local marker = response:find(error_marker, 1, true)
        if marker then
            callback(false, response:sub(marker + #error_marker))
        else
            callback(true, response)
        end
    end, timeout)
    if not cancel then callback(false, tostring(detail or stage)) end
end

-- The archive is written directly to disk. The pipe only carries the final status.
local function downloadFile(url, dest_path, callback)
    warmUpConnection(url)

    local function download(_, fd)
        local file, file_err = io.open(dest_path, "wb")
        if not file then
            ffiutil.writeToFD(fd, "ERROR:" .. tostring(file_err))
            return
        end
        local ok, result, code = pcall(function()
            local https = require("ssl.https")
            https.TIMEOUT = DOWNLOAD_TIMEOUT - 5
            return https.request{
                url = url,
                method = "GET",
                headers = {
                    ["User-Agent"] = "KOReader-KOAssistant-Plugin",
                },
                sink = function(chunk)
                    if chunk then return file:write(chunk) end
                    return 1
                end,
            }
        end)
        local closed, close_err = file:close()
        if not ok or not result or code ~= 200 then
            ffiutil.writeToFD(fd, "ERROR:" .. tostring(ok and code or result))
        elseif not closed then
            ffiutil.writeToFD(fd, "ERROR:" .. tostring(close_err))
        else
            ffiutil.writeToFD(fd, "OK")
        end
    end

    local function failed(message)
        os.remove(dest_path)
        callback(false, message)
    end

    local cancel, stage, detail = AsyncPipe.start(download, function(ok, status, err)
        if not ok then
            failed(status == "timeout" and _("Download timed out") or tostring(err or status))
        elseif status ~= "OK" then
            failed(status:match("^ERROR:(.+)") or _("Download failed"))
        else
            local attr = lfs.attributes(dest_path)
            if not attr or attr.size == 0 then
                failed(_("Downloaded file is empty"))
            else
                callback(true)
            end
        end
    end, DOWNLOAD_TIMEOUT)
    if not cancel then
        logger.warn("UpdateChecker: failed to start download:", stage, detail)
        failed(_("Failed to start download"))
    end
end

return { fetch = fetchWithAbsoluteTimeout, download = downloadFile }
