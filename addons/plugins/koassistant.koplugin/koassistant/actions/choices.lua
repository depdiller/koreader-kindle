-- Ordered action IDs in a menu are independent of their enabled state.
local Choices = {}

function Choices.defaults(actions, context, flag)
    local candidates = {}
    local function collect(group)
        if not group then return end
        for _, action in pairs(group) do
            if action[flag] then
                table.insert(candidates, { id = action.id, order = action[flag] })
            end
        end
    end
    if actions then
        collect(actions[context])
        if context == "highlight" then collect(actions.special) end
    end
    table.sort(candidates, function(a, b) return a.order < b.order end)
    local ids = {}
    for _, action in ipairs(candidates) do table.insert(ids, action.id) end
    return ids
end

function Choices.restore(saved, dismissed, resolve, defaults, flag)
    local result, skip = {}, {}
    for _, id in ipairs(dismissed) do skip[id] = true end
    for _, id in ipairs(saved) do
        if resolve(id) then
            table.insert(result, id)
            skip[id] = true
        end
    end
    for _, id in ipairs(defaults()) do
        if not skip[id] then
            local action = resolve(id)
            local pos = action and action[flag] or (#result + 1)
            table.insert(result, math.min(pos, #result + 1), id)
            skip[id] = true
        end
    end
    return result
end

-- Keep the existing public field names used by each sorting manager.
function Choices.rows(actions, ids, member, position, fold_case)
    local positions, result = {}, {}
    for i, id in ipairs(ids) do positions[id] = i end
    for _, action in ipairs(actions) do
        local index = positions[action.id]
        table.insert(result, {
            action = action,
            [member] = index ~= nil,
            [position] = index,
        })
    end
    table.sort(result, function(a, b)
        local left, right = a[position], b[position]
        if left and right then return left < right end
        if left then return true end
        if right then return false end
        local x, y = a.action.text or "", b.action.text or ""
        if fold_case then return x:lower() < y:lower() end
        return x < y
    end)
    return result
end

return Choices
