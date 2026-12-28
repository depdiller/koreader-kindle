local Pages = {}
local channels = { both = "Dictionary + Translate", dict = "Dictionary only", trans = "Translate only" }

local function groupName(draft, group)
    if group == "m" then return draft.owner == "trans" and "Menu" or "More" end
    if draft.selection then return group == "a" and "Icons" or "Text buttons" end
    if draft.owner == "dict" then return group == "a" and "Toolbar" or "Extra row" end
    return "Buttons"
end

local function command(page, draft, group, index, id)
    local layout = draft.current.layout
    local text = groupName(draft, group) .. " " .. index .. "   ·   " .. draft:label(id, layout)
    local row = page:line("edit_" .. id, text, function() page:show("detail", id) end)
    row.sample = draft:icon(id, layout, group)
end

local function additions(draft)
    local result = {}
    for _, item in ipairs(draft.items) do
        if not draft:location(item.id) then table.insert(result, item) end
    end
    return result
end

function Pages.overview(page, draft)
    local current = draft.current
    local layout = current.layout
    local dirty = draft:dirty()
    page.title = page.session.title .. (dirty and "  ·  Unsaved" or "")
    if draft.pinned then
        local state = current.showPin and channels[current.channels] or "Off"
        page:line("pinned", "Pinned panel   ·   " .. state, "pinned")
    end
    local reverse = draft.owner == "dict" or draft.selection and layout.flip
    local groups = reverse and { "b", "a", "m" } or { "a", "b", "m" }
    for _, group in ipairs(groups) do
        for i, id in ipairs(layout[group]) do command(page, draft, group, i, id) end
    end
    local tools = {}
    if #additions(draft) > 0 then
        tools[1] = page:button("add", "Add button", "add")
    elseif draft.selection and #layout.b > 0 then
        local label = layout.flip and "Show icons first" or "Show text first"
        tools[1] = page:button("flip", label, function()
            draft:change(function(_, value) value.flip = not value.flip end)
            page:show("overview")
        end)
    end
    local prior = draft:previousApply()
    local undo = #draft.history == 0 and prior and not dirty
    tools[#tools + 1] = page:button("undo", undo and "Undo apply" or "Undo", function()
        if undo then draft:restore(prior) else draft:undo() end
        page:show("overview")
    end, undo or #draft.history > 0)
    tools[#tools + 1] = page:button("reset", "Reset", "reset", draft:canReset())
    page:add(unpack(tools))
    local apply = page:button("apply", "Apply", function() page:apply() end, dirty)
    apply.font_bold = true
    page:add(page:button("cancel", "Cancel", function() page:back() end),
        page:button("preview", "Preview", "preview"), apply)
end

function Pages.add(page, draft)
    page.title = "Add button"
    for _, item in ipairs(additions(draft)) do
        local id = item.id
        local row = page:line("add_" .. id, item.text, function()
            draft:move(id, "a")
            page:show("detail", id)
        end)
        row.sample = item.icon
    end
    page:add(page:button("back", "Back", "overview"))
end

local function moveOption(page, draft, id, group)
    if not draft:canMove(id, group) then return end
    page:line("move_" .. group, "Move to " .. groupName(draft, group), function()
        draft:move(id, group)
        page:show("detail", id)
    end)
end

function Pages.detail(page, draft, id)
    local layout = draft.current.layout
    local group, i = draft:location(id)
    local count = #layout[group]
    local place = groupName(draft, group) .. " " .. i .. " of " .. count
    page.title = draft:label(id, layout) .. "  ·  " .. place
    if id == "lookup" or id == "translation" then
        page.title = page.title .. "\nThis button stays visible."
    end
    local function step(delta)
        draft:step(id, delta)
        page:show("detail", id)
    end
    if count > 1 then
        page:add(page:button("earlier", "Earlier", function() step(-1) end, i > 1),
            page:button("later", "Later", function() step(1) end, i < count))
    end
    for _, destination in ipairs({ "a", "b", "m" }) do moveOption(page, draft, id, destination) end
    if not draft.selection and group ~= "m" and draft.commands[id].icon then
        local label = draft:icon(id, layout, group) and "Show as text" or "Show as icon"
        local row = page:line("appearance", label, function()
            draft:toggleIcon(id)
            page:show("detail", id)
        end)
        row.sample = draft.commands[id].icon
    end
    if id == "word" then
        local hold = layout.definition and "Copy word" or "Copy definition"
        page.title = "Tap: " .. draft:label(id, layout) .. "   ·   Hold: " .. hold .. "\n" .. place
        page:line("gestures", "Swap tap and hold", function()
            draft:change(function(_, value) value.definition = not value.definition end)
            page:show("detail", id)
        end)
    end
    if draft:canMove(id, nil) then
        page:add(page:button("remove", "Remove button", function()
            draft:move(id)
            page:show("overview")
        end))
    end
    page:add(page:button("done", "Done", "overview"))
end

function Pages.pinned(page, draft)
    local value = draft.current
    page.title = "Pinned panel  ·  Dictionary and Translation"
    local function option(key, text, choice, enabled)
        local checked = value[key] == choice
        local radio = type(choice) == "string"
        local button = page:line(radio and choice or key, text, function()
            if radio and checked then return end
            draft:change(function(nextValue)
                if radio then nextValue[key] = choice else nextValue[key] = not checked end
            end)
            page:show("pinned")
        end, enabled)
        button.mark, button.radio, button.checked = true, radio, checked
        return button
    end
    option("showPin", "Show pin button", true)
    for _, mode in ipairs({ "both", "dict", "trans" }) do
        option("channels", channels[mode], mode, value.showPin)
    end
    if value.showPin and value.channels == "both" then
        local icon = option("switchStyle", "Switch button as icon", "icon")
        icon.examples = { "hl.translate", "hl.dict" }
        option("switchStyle", "Switch button as text", "text")
    end
    option("clearTap", "Tap text to clear", true, value.showPin)
    page:add(page:button("done", "Done", "overview"))
end

function Pages.reset(page, draft)
    page.title = draft.pinned and "Reset buttons and shared pin settings?" or "Reset this layout?"
    page:add(page:button("back", "Cancel", "overview"), page:button("confirm", "Reset", function()
        draft:restore(draft.defaults)
        page:show("overview")
    end))
end

function Pages.discard(page)
    page.title = "Discard unsaved changes?"
    page:add(page:button("back", "Keep editing", "overview"),
        page:button("discard", "Discard", function() page:close() end))
end

function Pages.error(page, draft, message)
    page.title = message or "Could not apply changes."
    page:add(page:button("back", "Back to layout", "overview"))
end

return Pages
