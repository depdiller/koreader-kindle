-- Settings are written in menu order, then dismissal order, then flushed.
-- File browser rows keep their display text even before prompts are loaded.
local Preferences = {}

function Preferences.append(settings, spec, actions, id, row)
    table.insert(actions, row or id)
    settings:saveSetting(spec.settings_key, actions)
    local dismissed = settings:readSetting(spec.dismissed_key) or {}
    for i, entry in ipairs(dismissed) do
        if entry == id then
            table.remove(dismissed, i)
            settings:saveSetting(spec.dismissed_key, dismissed)
            break
        end
    end
    settings:flush()
end

local function find(actions, id, rows)
    for i, item in ipairs(actions) do
        local key = item
        if rows then key = item.id end
        if key == id then return i end
    end
end

function Preferences.remove(settings, spec, actions, id)
    local index = find(actions, id, spec.rows)
    if not index then return end
    table.remove(actions, index)
    settings:saveSetting(spec.settings_key, actions)
    local dismissed = settings:readSetting(spec.dismissed_key) or {}
    table.insert(dismissed, id)
    settings:saveSetting(spec.dismissed_key, dismissed)
    settings:flush()
end

function Preferences.move(settings, spec, actions, id, direction)
    local index = find(actions, id, spec.rows)
    if not index then return end
    local target = direction == "up" and index - 1 or index + 1
    if target < 1 or target > #actions then return end
    actions[index], actions[target] = actions[target], actions[index]
    settings:saveSetting(spec.settings_key, actions)
    settings:flush()
end

return Preferences
