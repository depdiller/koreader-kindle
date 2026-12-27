local Decode = {}

local parse_value

local function parseObject(str, pos)
    local obj = {}
    pos = pos + 1

    -- Skip whitespace
    while pos <= #str and str:sub(pos, pos):match("%s") do
        pos = pos + 1
    end

    if str:sub(pos, pos) == "}" then
        return obj, pos + 1
    end

    while pos <= #str do
        -- Parse key
        local key
        key, pos = parse_value(str, pos)

        -- Skip whitespace and colon
        while pos <= #str and (str:sub(pos, pos):match("%s") or str:sub(pos, pos) == ":") do
            pos = pos + 1
        end

        -- Parse value
        local value
        value, pos = parse_value(str, pos)

        obj[key] = value

        -- Skip whitespace
        while pos <= #str and str:sub(pos, pos):match("%s") do
            pos = pos + 1
        end

        -- Check for comma or end
        if str:sub(pos, pos) == "," then
            pos = pos + 1
        elseif str:sub(pos, pos) == "}" then
            return obj, pos + 1
        else
            break
        end
    end

    return obj, pos
end

local function parseArray(str, pos)
    local arr = {}
    pos = pos + 1

    -- Skip whitespace
    while pos <= #str and str:sub(pos, pos):match("%s") do
        pos = pos + 1
    end

    if str:sub(pos, pos) == "]" then
        return arr, pos + 1
    end

    while pos <= #str do
        local value
        value, pos = parse_value(str, pos)
        table.insert(arr, value)

        -- Skip whitespace
        while pos <= #str and str:sub(pos, pos):match("%s") do
            pos = pos + 1
        end

        -- Check for comma or end
        if str:sub(pos, pos) == "," then
            pos = pos + 1
        elseif str:sub(pos, pos) == "]" then
            return arr, pos + 1
        else
            break
        end
    end

    return arr, pos
end

local function parseString(str, pos)
    pos = pos + 1
    local start_pos = pos
    local escaped = false

    while pos <= #str do
        local char = str:sub(pos, pos)
        if escaped then
            escaped = false
        elseif char == "\\" then
            escaped = true
        elseif char == '"' then
            local value = str:sub(start_pos, pos - 1)
            -- Unescape
            value = value:gsub('\\\\', '\\'):gsub('\\"', '"'):gsub('\\n', '\n'):gsub('\\r', '\r'):gsub('\\t', '\t')
            return value, pos + 1
        end
        pos = pos + 1
    end

    return str:sub(start_pos, pos - 1), pos
end

parse_value = function(str, pos)
    pos = pos or 1
    -- Skip whitespace
    while pos <= #str and str:sub(pos, pos):match("%s") do
        pos = pos + 1
    end

    if pos > #str then
        return nil, pos
    end

    local char = str:sub(pos, pos)
    if char == "{" then
        return parseObject(str, pos)
    elseif char == "[" then
        return parseArray(str, pos)
    elseif char == '"' then
        return parseString(str, pos)
    -- Number
    elseif char:match("[%d%-]") then
        local start_pos = pos
        while pos <= #str and str:sub(pos, pos):match("[%d%.eE%+%-]") do
            pos = pos + 1
        end
        local num_str = str:sub(start_pos, pos - 1)
        return tonumber(num_str), pos

    -- Boolean or null
    elseif str:sub(pos, pos + 3) == "true" then
        return true, pos + 4
    elseif str:sub(pos, pos + 4) == "false" then
        return false, pos + 5
    elseif str:sub(pos, pos + 3) == "null" then
        return nil, pos + 4
    end

    return nil, pos
end

function Decode:_decodeJSON(json_str)
    -- Remove whitespace
    json_str = json_str:gsub("^%s+", ""):gsub("%s+$", "")
    local value, _ = parse_value(json_str, 1)
    return value
end

return Decode
