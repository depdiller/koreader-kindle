local Values = {}

function Values.get(data, path)
    if not path then return nil end
    for part in path:gmatch("[^%.]+") do
        if type(data) ~= "table" then return nil end
        data = data[part]
    end
    return data
end

function Values.set(data, path, value)
    local parts = {}
    for part in path:gmatch("[^%.]+") do
        table.insert(parts, part)
    end

    local current = data
    for i = 1, #parts - 1 do
        local part = parts[i]
        if type(current[part]) ~= "table" then
            current[part] = {}
        end
        current = current[part]
    end

    current[parts[#parts]] = value
end

-- A bare path tests for presence, including a stored false. Structured
-- conditions compare values and use the schema default only for missing keys.
function Values.matches(dependencies, schema, read)
    local function matches(dep)
        local value = read(schema:getItemPath(dep.id))
        if value == nil then
            local item = schema:getItemById(dep.id)
            if item then value = item.default end
        end
        return value == dep.value
    end

    if dependencies[1] then
        for _, dep in ipairs(dependencies) do
            if not matches(dep) then return false end
        end
        return true
    elseif dependencies.id then
        return matches(dependencies)
    end
    return read(dependencies) ~= nil
end

return Values
