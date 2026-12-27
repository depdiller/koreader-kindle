-- ui_N is also stored outside this plugin (e.g. KOReader gesture bindings).
-- Keep its slot occupied, including on downgrade: older versions enumerate
-- custom_actions by position and expand a missing context into zero actions.
-- Empty text/prompt also let the backup validator round-trip a retired slot.
local function retiredSlot(i)
    return { ui_id = "ui_" .. i, text = "", prompt = "" }
end

local function slotNumber(id)
    return type(id) == "string" and tonumber(id:match("^ui_([1-9]%d*)$")) or nil
end

-- An older build could remove the final action without removing its pins.
-- Read stored references directly: menu getters prune missing actions.
local function reservedSlots(data, features)
    local used = {}
    local function remember(id)
        if type(id) ~= "string" then return end
        local slot = slotNumber(id:match("([^:]+)$"))
        if slot then used[slot] = true end
    end
    for key, items in pairs(data or {}) do
        if type(key) == "string" and key ~= "custom_actions" and type(items) == "table"
                and (key:match("_actions$") or key == "quick_actions_list") then
            for k, item in pairs(items) do
                remember(k) -- disabled_actions is keyed by context:id
                remember(type(item) == "table" and item.id or item)
            end
        end
    end
    remember(features.highlight_bypass_action)
    remember(features.dictionary_bypass_action)
    for id in pairs(features.gesture_actions or {}) do remember(id) end
    return used
end

-- Legacy records have no ui_id. Preserve their original position, and restore
-- explicit IDs if an imported list was reordered. Never let a duplicate
-- displace the record already in its own slot or reuse a retired slot.
local function restore(actions, data, features, copy)
    local slots, pending, last, count = {}, {}, 0, 0
    local migrated = false
    for i, action in pairs(actions) do
        if type(i) == "number" and i > 0 and i == math.floor(i) and type(action) == "table" then
            last = math.max(last, i)
            count = count + 1
            if action.ui_id == "ui_" .. i then
                slots[i] = action
            elseif not slotNumber(action.ui_id) then
                -- Old builds address this row by position, even for an
                -- imported non-string ID. Keep that identity before collisions.
                slots[i] = copy(action)
                slots[i].ui_id = "ui_" .. i
                migrated = true
            else
                table.insert(pending, i)
            end
        end
    end
    if not migrated and #pending == 0 and count == last then return actions end

    -- A valid backup includes retired slots. Never expand to an arbitrary
    -- imported ui_id, and bound gaps left by validation of damaged backups.
    if last > count + 1024 then error("Invalid sparse custom action list") end
    table.sort(pending)
    local displaced, reserved = {}, reservedSlots(data, features)
    for _, i in ipairs(pending) do
        local action = actions[i]
        local slot = slotNumber(action.ui_id)
        if slot and slot <= last and not slots[slot] then
            slots[slot] = action
        else
            table.insert(displaced, i)
        end
    end
    for _, i in ipairs(displaced) do
        local action = copy(actions[i])
        repeat last = last + 1 until not reserved[last]
        action.ui_id = "ui_" .. last
        slots[last] = action
    end
    for i = 1, last do
        if not slots[i] then slots[i] = retiredSlot(i) end
    end
    return slots
end

local function append(actions, action, data, features)
    local reserved = reservedSlots(data, features)
    while reserved[#actions + 1] do table.insert(actions, retiredSlot(#actions + 1)) end
    action.ui_id = "ui_" .. (#actions + 1)
    table.insert(actions, action)
end

return {
    number = slotNumber,
    retire = retiredSlot,
    restore = restore,
    append = append,
}
