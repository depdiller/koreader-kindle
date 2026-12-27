local Policy = {}

-- A changed selection invalidates the remembered copy. The digest additionally
-- distinguishes Dropbox credentials even when the displayed account is unchanged.
function Policy.changed(server, chosen)
    return server.type ~= chosen.type or server.url ~= chosen.url
        or server.address ~= chosen.address or server.username ~= chosen.username
        or (server.type == "dropbox" and server.name ~= chosen.name)
end

function Policy.targetFields(server, name)
    local fields = { server.type, server.address or "", server.url or "", server.username or "", name }
    if server.type == "dropbox" then fields[#fields + 1] = server.password or "" end
    return fields
end

-- Dropbox checks revision syntax when decoding metadata. WebDAV needs a strong ETag.
function Policy.validValidator(provider, validator)
    return type(validator) == "string"
        and (provider == "dropbox" or validator:match('^"[^"%z\1-\32\127]*"$') ~= nil)
end

function Policy.definitive(status)
    return status == 200 or status == 201 or status == 204
        or (type(status) == "number" and status >= 300 and status < 500)
end

function Policy.canRetry(status, scoped, attempts)
    return status == 412 and (not scoped or attempts < 3)
end

return Policy
