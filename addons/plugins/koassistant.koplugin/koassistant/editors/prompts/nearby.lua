local Nearby = {}

function Nearby.read(settings, key)
    local overrides = settings:readSetting("reading_request_nearby") or {}
    return key and overrides[key]
end

function Nearby.write(settings, key, value)
    local overrides = settings:readSetting("reading_request_nearby") or {}
    overrides[key] = value
    settings:saveSetting("reading_request_nearby", overrides)
end

return Nearby
