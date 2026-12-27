-- Adapt the two KOReader provider APIs to the same conditional download/upload port.
local function sameBytes(first, second)
    local staged = io.open(first, "rb")
    if not staged then return false end
    local received = io.open(second, "rb")
    if not received then
        staged:close()
        return false
    end
    local equal = false
    while true do
        local left, left_err = staged:read(64 * 1024)
        local right, right_err = received:read(64 * 1024)
        if left_err or right_err or left ~= right then break end
        if not left then
            equal = true
            break
        end
    end
    staged:close()
    received:close()
    return equal
end

return function(api, server, remote_name, income_file_path, publish)
    local is_dropbox = server.type == "dropbox"
    local token = server.password
    if is_dropbox and server.address and server.address ~= "" then
        token = api:getAccessToken(server.password, server.address)
    end
    local function pathFor(name)
        if is_dropbox then
            local url_base = server.url:sub(-1) == "/" and server.url or server.url.."/"
            return url_base .. name
        end
        return api:getJoinedPath(api:getJoinedPath(server.address, server.url), name)
    end
    local remote_path = pathFor(remote_name)

    local function upload(path, validator, create_only)
        if is_dropbox then
            if publish then
                local code, conflict = api:uploadFile(remote_path, token, path, nil, nil, {
                    revision = validator,
                    create_only = create_only,
                })
                return conflict and 412 or code
            end
            local url_base = server.url == "/" and "" or server.url
            return api:uploadFile(url_base, token, path, validator, true)
        end
        return api:uploadFile(remote_path, server.username, server.password, path, validator, create_only)
    end

    local function download(path)
        os.remove(income_file_path)
        local code, validator, missing
        if is_dropbox then
            code, validator, missing = api:downloadFile(path, token, income_file_path, nil, publish ~= nil)
            if not publish then missing = code == 404 or code == 409 end
        else
            code, validator = api:downloadFile(path, server.username, server.password, income_file_path)
            missing = code == 404
        end
        return code, validator, missing
    end

    return {
        provider = server.type,
        path = remote_path,
        pathFor = pathFor,
        download = download,
        upload = upload,
        matchesDownload = function(path) return sameBytes(path, income_file_path) end,
        clearDownload = function() os.remove(income_file_path) end,
    }
end
