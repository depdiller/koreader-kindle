local ffiUtil = require("ffi/util")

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
end

local ICON_ACTIONS = {
    { "05_dict", "lookup_selection" },
    { "03_translate", "translate_selection" },
    { "02_highlight", "save_book_highlight" },
    { "04_note", "book_note" },
    { "06_search", "search_selection" },
    { "80_copy", "copy_selection" },
}

function Actions.collect(highlight, index, ai_labels, selectionIcon)
    local primary, tools, ai, extra_ai, controls = {}, {}, {}, {}, {}
    for id, factory in ffiUtil.orderedPairs(highlight._highlight_buttons) do
        if not EXCLUDED_BUTTONS[id] and (id ~= "01_select" or index) then
            local button = factory(highlight, index)
            if button and (not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func()) then
                if id == "01_select" then button.id = "extend_book_selection" end
                button.font_size = button.font_size or 18
                button.font_bold = false
                local role = getAssistantRole(id)
                if role then
                    if button.enabled ~= false then
                        button.text = ai_labels[role]
                        ai[role] = button
                    end
                elseif id:match("^90_%d+_koassistant_") then
                    if button.enabled ~= false then
                        button.text = button.text and button.text:gsub(" %(KOA%)$", "")
                        table.insert(extra_ai, button)
                    end
                else
                    controls[id] = button
                end
            end
        end
    end

    for _, action in ipairs(ICON_ACTIONS) do
        local id, role = unpack(action)
        local button = controls[id]
        if button then
            table.insert(primary, selectionIcon(button, role))
            controls[id] = nil
        end
    end
    for _, button in ffiUtil.orderedPairs(controls) do table.insert(tools, button) end
    return primary, tools, ai, extra_ai
end

return Actions
