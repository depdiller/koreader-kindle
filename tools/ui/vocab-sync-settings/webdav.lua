local endpoint, server, output, requests = ...

return function(spec)
    assert(type(spec) == "table" and spec.url:sub(1, #endpoint) == endpoint)
    assert(spec.user == "fixture-user" and spec.password == "fixture-password")
    local path = spec.url:sub(#endpoint + 1)
    local code
    if spec.method == "PROPFIND" then
        local dirs = path == "/" and {"/first/", "/second/"} or {path}
        local xml = {'<d:multistatus xmlns:d="DAV:">'}
        for _, dir in ipairs(dirs) do
            xml[#xml + 1] = '<d:response><d:href>' .. dir .. '</d:href><d:resourcetype><d:collection/></d:resourcetype></d:response>'
        end
        xml[#xml + 1] = '</d:multistatus>'
        spec.sink(table.concat(xml))
        spec.sink(nil)
        code = 207
    elseif spec.method == "GET" then
        spec.sink(nil)
        code = server.offline and 503 or 404
    elseif spec.method == "PUT" then
        local file = assert(io.open(output .. "/uploaded.sqlite3", "wb"))
        while true do
            local chunk, err = spec.source()
            assert(not err, err)
            if not chunk then break end
            assert(file:write(chunk))
        end
        assert(file:close())
        code = 204
    else
        error("Unexpected WebDAV method: " .. tostring(spec.method))
    end
    requests[#requests + 1] = {spec.method, path, code}
    return 1, code, {}, tostring(code)
end
