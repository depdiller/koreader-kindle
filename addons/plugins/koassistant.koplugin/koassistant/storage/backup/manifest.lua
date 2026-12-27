local logger = require("logger")

local Manifest = {}

-- Simple JSON encoder (basic implementation for our needs)
function Manifest:_encodeJSON(obj, indent)
    indent = indent or 0
    local indent_str = string.rep("  ", indent)
    local next_indent_str = string.rep("  ", indent + 1)

    if type(obj) == "table" then
        local is_array = true
        local count = 0
        for k, v in pairs(obj) do
            count = count + 1
            if type(k) ~= "number" or k ~= count then
                is_array = false
                break
            end
        end

        if is_array then
            -- Array
            local parts = {}
            for i, v in ipairs(obj) do
                table.insert(parts, next_indent_str .. self:_encodeJSON(v, indent + 1))
            end
            if #parts == 0 then
                return "[]"
            end
            return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent_str .. "]"
        else
            -- Object
            local parts = {}
            for k, v in pairs(obj) do
                local key = string.format('"%s"', tostring(k))
                table.insert(parts, next_indent_str .. key .. ": " .. self:_encodeJSON(v, indent + 1))
            end
            if #parts == 0 then
                return "{}"
            end
            return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent_str .. "}"
        end
    elseif type(obj) == "string" then
        -- Escape special characters
        local escaped = obj:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '\\r'):gsub('\t', '\\t')
        return '"' .. escaped .. '"'
    elseif type(obj) == "number" then
        return tostring(obj)
    elseif type(obj) == "boolean" then
        return obj and "true" or "false"
    elseif obj == nil then
        return "null"
    else
        return '""'
    end
end

-- Create manifest file
function Manifest:_createManifest(options, counts)
    -- Get plugin version from _meta.lua
    local plugin_version = "unknown"
    local success, meta = pcall(dofile, self.PLUGIN_DIR .. "/_meta.lua")
    if success and meta and meta.version then
        plugin_version = meta.version
    end

    local timestamp = os.time()
    local manifest = {
        version = self.BACKUP_VERSION,
        plugin_version = plugin_version,
        timestamp = timestamp,
        created_date = self:_getDateString(timestamp),
        contents = {
            settings = options.include_settings or false,
            api_keys = options.include_api_keys or false,
            config_files = options.include_configs or false,
            domains = options.include_content or false,
            behaviors = options.include_content or false,
            chats = options.include_chats or false,
        },
        counts = counts or {},
        settings_schema_version = "2",
        notes = options.notes or "",
    }

    return self:_encodeJSON(manifest)
end

-- Parse manifest file
function Manifest:_parseManifest(manifest_text)
    local success, manifest = pcall(function()
        return self:_decodeJSON(manifest_text)
    end)

    if not success or not manifest then
        logger.err("BackupManager: Failed to parse manifest")
        return nil, "Invalid or corrupted manifest file"
    end

    return manifest
end

return Manifest
