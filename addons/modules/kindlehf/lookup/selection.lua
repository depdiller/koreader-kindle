local Selection = {}

-- The popup and dock share command priority. A missing handler disables that
-- command. Only the dock supplies cancel, since the popup dismisses on tap.
function Selection.plan(available)
    local icons, labels = {}, {}
    if available.lookup_selection then icons[#icons + 1] = "lookup_selection" end
    if available.book_note then icons[#icons + 1] = "book_note" end
    if available.copy_selection then icons[#icons + 1] = "copy_selection" end
    if available.save_definition and available.word and available.word ~= "" then
        labels[#labels + 1] = "save_definition"
    end
    if available.cancel_selection then labels[#labels + 1] = "cancel_selection" end
    return icons, labels
end

function Selection.buttons(handlers, Layout, _)
    local icons, labels = Selection.plan(handlers)
    local function action(id)
        local run = handlers[id]
        if not handlers.current then return run end
        return function(...)
            if handlers.current() then return run(...) end
        end
    end
    local titles = {
        lookup_selection = handlers.lookup_label,
        book_note = _("Add to book note…"),
        copy_selection = _("Copy selection"),
        save_definition = _("Save as definition"),
        cancel_selection = _("Cancel selection"),
    }
    for i, id in ipairs(icons) do
        icons[i] = Layout.selectionIcon({ id = id, text = titles[id], callback = action(id) })
    end
    for i, id in ipairs(labels) do
        labels[i] = { id = id, text = titles[id], callback = action(id), font_bold = id == "save_definition" }
    end
    return icons, labels
end

return Selection
