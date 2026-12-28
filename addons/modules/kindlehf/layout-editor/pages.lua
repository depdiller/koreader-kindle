local base = require("datastorage"):getDataDir() .. "/patches/kindlehf/layout-editor/"
local View = dofile(base .. "preview.lua")
local Pages = { preview = View.preview }
local channels = { both = "Dictionary + Translate", dict = "Dictionary only", trans = "Translate only" }

local function groupName(draft, group)
    if group == "m" then return draft.owner == "trans" and "Title menu" or "More" end
    if draft.selection then return group == "a" and "Icons" or "Text buttons" end
    return group == "a" and "Bottom bar" or "Upper row"
end

-- Both editing screens use the preview's width budget and actual overflow.
local function buttons(page, draft, selected)
    local label = groupName(draft, "m")
    local trigger = page:button("more", label, "overflow")
    local rows, menu = View.project(page, draft, draft.current.layout, trigger)
    local inMenu = false
    for _, item in ipairs(menu) do
        if item.selected then inMenu = true end
    end
    if page.name == "overflow" or inMenu then
        for _, item in ipairs(menu) do
            item.menu_style = true
            item.height = trigger.height
            page:add(item)
        end
        return inMenu and draft:location(selected) ~= "m"
    end
    if draft.owner == "trans" and #menu > 0 then
        trigger.text = "Title menu (" .. #menu .. ")"
        trigger.sample = "appbar.menu"
        page:add(trigger)
    end
    for _, row in ipairs(rows) do View.append(page, row) end
end

function Pages.overflow(page, draft)
    page.title = groupName(draft, "m") .. "  ·  Tap a button to edit it"
    buttons(page, draft)
    page:add(page:button("back", "Back", "overview"))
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
    local title = page.session.title
    if draft.owner == "dict" then title = title .. "  ·  Bottom buttons" end
    page.title = title .. (dirty and "  ·  Unsaved" or "")
    page.title = page.title .. "\nTap to edit a button. Hold to see its name."
    buttons(page, draft)
    if draft.pinned then
        local state = current.showPin and channels[current.channels] or "Off"
        page:line("pinned", "Pinned panel   ·   " .. state, "pinned")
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

local function placement(page, draft, id)
    local moves = {}
    for _, target in ipairs({ "a", "b", "m" }) do
        if draft:canMove(id, target) then
            local label = target == "b" and not draft.selection and "Move to upper row"
                or "Move to " .. groupName(draft, target)
            moves[#moves + 1] = page:button("move_" .. target, label, function()
                draft:move(id, target)
                page:show("detail", id)
            end)
        end
    end
    if #moves > 0 then page:add(unpack(moves)) end
end

function Pages.detail(page, draft, id)
    local layout = draft.current.layout
    local group, i = draft:location(id)
    local count = #layout[group]
    local auto = buttons(page, draft, id)
    local place = groupName(draft, group) .. "  ·  " .. i .. " of " .. count
    if auto then place = place .. "  ·  In More at this width" end
    if id == "lookup" or id == "translation" then place = place .. "  ·  Always visible" end
    page.title = draft:label(id, layout) .. "\n" .. place
    local function step(delta)
        draft:step(id, delta)
        page:show("detail", id)
    end
    if count > 1 then
        local vertical = group == "m"
        page:add(page:button("earlier", vertical and "Move up" or "Move earlier", function() step(-1) end, i > 1),
            page:button("later", vertical and "Move down" or "Move later", function() step(1) end, i < count))
    end
    placement(page, draft, id)
    local options = {}
    if not draft.selection and group ~= "m" and draft.commands[id].icon then
        local label = draft:icon(id, layout, group) and "Show as text" or "Show as icon"
        options[1] = page:button("appearance", label, function()
            draft:toggleIcon(id)
            page:show("detail", id)
        end)
        options[1].sample = draft.commands[id].icon
    end
    if id == "word" then
        local hold = layout.definition and "Copy word" or "Copy definition"
        page.title = "Tap: " .. draft:label(id, layout) .. "   ·   Hold: " .. hold .. "\n" .. place
        options[#options + 1] = page:button("gestures", "Swap tap and hold", function()
            draft:change(function(_, value) value.definition = not value.definition end)
            page:show("detail", id)
        end)
    end
    if #options > 0 then page:add(unpack(options)) end
    local done = page:button("done", "Done", "overview")
    if not draft:canMove(id, nil) then return page:add(done) end
    page:add(page:button("remove", "Remove button", function()
        draft:move(id)
        page:show("overview")
    end), done)
end

function Pages.pinned(page, draft)
    local value = draft.current
    page.title = "Pinned panel  ·  Dictionary and Translation\n"
        .. "Tap a word. Swipe the title up or down."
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
    local both = value.showPin and value.channels == "both"
    local icon = option("switchStyle", "Switch button as icon", "icon", both)
    if both then icon.examples = { "hl.translate", "hl.dict" } end
    option("switchStyle", "Switch button as text", "text", both)
    if page.session.pinOnly then
        page:add(page:button("cancel", "Cancel", function() page:back() end),
            page:button("apply", "Apply", function() page:apply() end, draft:dirty()))
    else
        page:add(page:button("done", "Done", "overview"))
    end
end

return Pages
