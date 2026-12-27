local Records = {}

function Records.nextId(custom)
    local max_num = 0
    for _, record in ipairs(custom) do
        local num = tonumber(record.id:match("custom_(%d+)"))
        if num and num > max_num then
            max_num = num
        end
    end
    return "custom_" .. (max_num + 1)
end

function Records.update(custom, id, name, field, value)
    for _, record in ipairs(custom) do
        if record.id == id then
            record.name = name
            record[field] = value
            return true
        end
    end
    return false
end

function Records.remove(custom, id)
    for index, record in ipairs(custom) do
        if record.id == id then
            table.remove(custom, index)
            return true
        end
    end
    return false
end

return Records
