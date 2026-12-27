-- Only the versioned file is written. Its first sync may import the old file,
-- but the legacy validator must never be used for a write on the new path.
local function receive(remote, files, policy, logger)
    local status, validator, missing = remote.download(remote.path)
    if status ~= 200 and not missing then return end
    local attempt = {
        received = status == 200,
        base = files.cache,
        validator = validator,
        missing = missing,
    }
    if not files.publish then return attempt end
    if missing then
        attempt.validator = nil
        if files.legacy_name and not files.cache then
            local code, _, absent = remote.download(remote.pathFor(files.legacy_name))
            if code == 200 then
                attempt.received = true
                attempt.base = files.legacy_base
                return attempt
            end
            if not absent then return end
        end
        remote.clearDownload()
    elseif not policy.validValidator(remote.provider, validator) then
        logger.warn("sync service: remote file has no usable write validator")
        return
    end
    return attempt
end

local function publish(remote, files, policy, attempt)
    if not files.publish then return remote.upload(files.upload, attempt.validator) end
    return files.publish(function(path, revision)
        local sent, status = pcall(remote.upload, path, revision, attempt.missing)
        if sent and policy.definitive(status) then return status end
        -- A lost or asynchronous response can follow a committed upload.
        -- Confirm the exact bytes before committing the local merge.
        local ok, code, validator = pcall(remote.download, remote.path)
        if ok and code == 200 and policy.validValidator(remote.provider, validator)
                and remote.matchesDownload(path) then return 200 end
    end, files.upload, attempt.validator)
end

return function(remote, files, policy, logger)
    local status, attempts = 412, 0
    while policy.canRetry(status, files.publish, attempts) do
        attempts = attempts + 1
        local attempt = receive(remote, files, policy, logger)
        if not attempt then return end
        local ok, merged, result = pcall(files.merge, files.upload, attempt.base, files.income,
            files.publish and attempt.received)
        if not ok then return nil, false, merged end
        if not merged then return nil, files.publish and result == "conflict-reported" end
        status = publish(remote, files, policy, attempt)
    end
    remote.clearDownload()
    if type(status) == "number" and status >= 200 and status < 300 then return true end
end
