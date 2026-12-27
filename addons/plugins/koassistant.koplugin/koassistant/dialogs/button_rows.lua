return function(top_row, action_buttons, artifact_button)
    local rows = { top_row }
    local current = {}
    local function add(button)
        if #current == 0 then rows[#rows + 1] = current end
        current[#current + 1] = button
        if #current == 2 then current = {} end
    end
    for _, button in ipairs(action_buttons) do add(button) end
    if artifact_button then add(artifact_button) end
    for _, row in ipairs(rows) do
        for _, button in ipairs(row) do button.font_bold = false end
    end
    return rows
end
