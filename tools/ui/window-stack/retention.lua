local function collect()
    -- A compiled LuaJIT trace can root a widget even after every Lua owner
    -- detached it. Keep real owners (including queued tasks) intact.
    require("jit").flush()
    collectgarbage("collect")
    collectgarbage("collect")
end

local function retainedResults(windows, names)
    collect()
    local retained = {}
    for i in pairs(windows) do retained[#retained + 1] = names[i] end
    table.sort(retained)
    return #retained, table.concat(retained, ",")
end

local function referencePath(root, target)
    if not target then return end
    local UIManager = require("ui/uimanager")
    local next_node = 1
    local nodes, seen = {}, { [UIManager] = true, [_G] = true, [package.loaded] = true }
    local function add(value, path)
        if (type(value) == "table" or type(value) == "function") and not seen[value] then
            seen[value] = true
            nodes[#nodes + 1] = { value, path }
        end
    end
    add(root, "root")
    while next_node <= #nodes do
        local value, path = unpack(nodes[next_node])
        if value == target then return path end
        if type(value) == "table" then
            local mode = (getmetatable(value) or {}).__mode
            if not (mode and mode:find("v", 1, true)) then
                for key, entry in pairs(value) do
                    add(entry, path .. "." .. tostring(key))
                end
            end
        else
            local i = 1
            while true do
                local key, entry = debug.getupvalue(value, i)
                if not key then break end
                add(entry, path .. "." .. key)
                i = i + 1
            end
        end
        next_node = next_node + 1
    end
end

local function readerTasks(reader, excluded)
    if not reader then return "" end
    local found = {}
    for _, task in ipairs(require("ui/uimanager")._task_queue) do
        if task.action ~= excluded then
            local path = referencePath(task.action, reader)
            if path then
                local source = debug.getinfo(task.action, "S")
                found[#found + 1] = source.source:match("([^/]+)$") .. ":" .. source.linedefined .. ":" .. path
            end
        end
    end
    table.sort(found)
    return table.concat(found, ",")
end

local function taskQueued(action)
    if action then
        for _, task in ipairs(require("ui/uimanager")._task_queue) do
            if task.action == action then return true end
        end
    end
    return false
end

return collect, retainedResults, referencePath, readerTasks, taskQueued
