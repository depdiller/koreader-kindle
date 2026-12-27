-- Dropbox conditional requests use revision metadata rather than HTTP ETags.
local ERROR_BODY_LIMIT = 65536

return function(JSON)
    local function decodeObject(body)
        if type(body) ~= "string" then return end
        local ok, result = pcall(JSON.decode, body)
        if ok and type(result) == "table" then return result end
    end

    local function tag(value)
        return type(value) == "table" and value[".tag"] or value
    end

    local function pathError(body)
        local result = decodeObject(body)
        local err = result and result.error
        if type(err) == "table" and tag(err) == "path" then return err.path end
    end

    local function encodeArguments(url, arguments)
        local data = JSON.encode(arguments)
        -- Dropbox-API-Arg only accepts ASCII. The arg query parameter accepts UTF-8.
        if data:find("[\127-\255]") then
            return url .. "?arg=" .. require("socket.url").escape(data)
        end
        return url, data
    end

    local function downloaded(code, headers, local_path)
        if code == 200 then
            local metadata = decodeObject((headers or {})["dropbox-api-result"])
            local rev = metadata and metadata.rev
            if type(rev) == "string" and #rev >= 9 and rev:match("^[0-9a-f]+$") then
                return code, rev
            end
        elseif code == 409 then
            local response = io.open(local_path, "rb")
            if response then
                local body = response:read(ERROR_BODY_LIMIT + 1)
                response:close()
                local missing = body and #body <= ERROR_BODY_LIMIT and tag(pathError(body)) == "not_found"
                return code, nil, missing
            end
        end
        return code
    end

    local function upload(url, path, condition, response)
        -- Scoped sync uses the absolute path and revision of the downloaded bytes.
        local mode = condition.create_only and "add" or { [".tag"] = "update", update = assert(condition.revision) }
        local target, data = encodeArguments(url, { path = path, mode = mode, autorename = false, strict_conflict = true })
        local size = 0
        local function sink(chunk)
            if chunk then
                size = size + #chunk
                if size <= ERROR_BODY_LIMIT then response[#response + 1] = chunk end
            end
            return 1
        end
        return target, data, sink
    end

    local function conflict(response)
        local err = pathError(table.concat(response))
        return type(err) == "table" and tag(err) == "conflict" and tag(err.conflict) == "file"
    end

    return {
        encode = encodeArguments,
        downloaded = downloaded,
        upload = upload,
        conflict = conflict,
    }
end
