local Actions = {}

local EXCLUDED_BUTTONS = {
    ["05_wikipedia"] = true,
    ["09_view_html"] = true,
    ["12_generate_qr_code"] = true,
}

local function getAssistantRole(id)
    if id == "koassistant_dialog" then return "ask" end
    if id:match("^90_%d+_koassistant_quick_define$") then return "definition" end
    if id:match("^90_%d+_koassistant_explain$") then return "explain" end
    if id:match("^90_%d+_koassistant_") then return "extra" end
end

local ICON_ACTIONS = {
    { "06_search", "search_selection" },
    { "02_highlight", "save_book_highlight" },
    { "04_note", "book_note" },
    { "80_copy", "copy_selection" },
    { "03_translate", "translate_selection" },
    { "05_dict", "lookup_selection" },
}

-- Snapshot keys before running plugin factories. Excluded factories must never run.
function Actions.candidates(registry, saved)
    local ids = {}
    for id in pairs(registry) do
        if type(id) == "string" and not EXCLUDED_BUTTONS[id] and (saved or id ~= "01_select") then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    return ids
end

-- The layout and callback wrappers mutate their inputs. A plugin may reuse its spec.
local function copyButton(spec)
    local button = { callback = spec.callback, hold_callback = spec.hold_callback }
    for key, value in pairs(spec) do button[key] = value end
    return button
end

-- Copy each visible result before the next factory can reuse its scratch table.
-- Disabled assistant actions disappear, disabled book commands retain their place.
local function classify(ids, visible, labels)
    local controls, roles, extras = {}, {}, {}
    for _, id in ipairs(ids) do
        local spec = visible(id)
        if spec then
            local role = getAssistantRole(id)
            if not role then
                controls[id] = copyButton(spec)
            elseif spec.enabled ~= false then
                local button = copyButton(spec)
                if role == "extra" then
                    button.text = button.text and button.text:gsub(" %(KOA%)$", "")
                    extras[#extras + 1] = button
                else
                    button.text = labels[role]
                    roles[role] = button
                end
            end
        end
    end
    return controls, roles, extras
end

-- Keep plugin order within each group, except for the fixed book toolbar
-- and the three AI roles.
function Actions.group(ids, visible, labels)
    local controls, roles, extras = classify(ids, visible, labels)
    local icons, tools, ai = {}, {}, {}
    for _, action in ipairs(ICON_ACTIONS) do
        local id, role = unpack(action)
        if controls[id] then
            icons[#icons + 1] = { role = role, button = controls[id] }
            controls[id] = nil
        end
    end
    for _, id in ipairs(ids) do
        local button = controls[id]
        if button then
            if id == "01_select" then button.id = "extend_book_selection" end
            tools[#tools + 1] = button
        end
    end
    for _, role in ipairs({ "definition", "explain", "ask" }) do
        if roles[role] then ai[#ai + 1] = roles[role] end
    end
    for _, button in ipairs(extras) do ai[#ai + 1] = button end
    return icons, tools, ai
end

return Actions
