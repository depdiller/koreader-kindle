local base = require("datastorage"):getDataDir() .. "/patches/kindlehf/layout-editor/"
local View = dofile(base .. "preview.lua")
local Pages = { preview = View.preview }
local channels = { both = "Dictionary + Translate", dict = "Dictionary only", trans = "Translate only" }

local function line(page, id, text, action)
    local button = page:button(id, text, action)
    button.menu_style = true
    page:add(button)
    return button
end

function Pages.error(page, draft, message)
    page.title = message or "Could not apply changes."
    page:add(page:button("back", "Back", "overview"))
end

local function buttons(page, draft, selected)
    local label = draft:groupName("m")
    local trigger = page:button("more", label, "overflow")
    local rows, menu = View.project(page, draft, draft.current.layout, trigger)
    local inMenu
    for _, item in ipairs(menu) do
        if item.selected then inMenu = true end
    end
    local auto = inMenu and draft:location(selected) ~= "m"
    if page.name == "overflow" or inMenu and draft.owner == "trans" then
        page:section(label, auto and "Moved here to fit" or page.position or "Tap to edit")
        for _, item in ipairs(menu) do
            item.menu_style = true
            item.height = trigger.height
            page:add(item)
        end
        return
    end
    View.bars(page, draft, rows, not auto and (page.position or "Tap to edit · Hold for name"))
    if #menu == 0 then return end
    if draft.owner == "trans" then
        trigger.sample = "appbar.menu"
        trigger.text = "Title menu (" .. #menu .. ")  ›"
        trigger.menu_style = true
        page.titleMenu = trigger
    else
        page:section(label, auto and "Moved here to fit" or inMenu and page.position or nil)
        View.append(page, menu)
    end
end

function Pages.overflow(page, draft)
    page.title = page.session.title
    buttons(page, draft)
    page:add(page:button("back", "Back", "overview"))
end

function Pages.overview(page, draft)
    local current, dirty = draft.current, draft:dirty()
    local layout = current.layout
    page.title = page.session.title .. (dirty and "  ·  Unsaved" or "")
    buttons(page, draft)
    if draft.pinned then
        local state = current.showPin and channels[current.channels] or "Off"
        if page.titleMenu then
            page:section("Header")
            page:add(page.titleMenu)
        end
        page:section("Shared settings", "Dictionary and Translate")
        line(page, "pinned", "Pinned panel  ·  " .. state .. "  ›", "pinned")
    end
    page:section("Layout tools")
    local tools = {}
    if #draft:additions() > 0 then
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
    for _, item in ipairs(draft:additions()) do
        local id = item.id
        local row = line(page, "add_" .. id, item.text, function()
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
            local place = draft:groupName(target)
            local label = "Move to " .. (place == "More" and place or place:lower())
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
    page.title = draft:label(id, layout)
    local fixed = id == "lookup" or id == "translation"
    page.position = (fixed and "Always visible  ·  " or "") .. i .. " of " .. count
    buttons(page, draft, id)
    if not fixed or count > 1 then page:section("Position") end
    local function step(delta)
        draft:step(id, delta)
        page:show("detail", id)
    end
    if count > 1 then
        local vertical = group == "m" and draft.owner == "trans"
        page:add(page:button("earlier", vertical and "Move up" or "Move earlier", function() step(-1) end, i > 1),
            page:button("later", vertical and "Move down" or "Move later", function() step(1) end, i < count))
    end
    placement(page, draft, id)
    local options = {}
    if not draft.selection and group ~= "m" and draft.commands[id].icon then
        local icon = draft:icon(id, layout, group)
        local function choice(label, checked)
            local button = page:button(checked and "current_style" or "appearance", label, function()
                if not checked then draft:toggleIcon(id); page:show("detail", id) end
            end)
            button.mark, button.radio, button.checked = true, true, checked
            return button
        end
        options = { choice("Icon", icon ~= nil), choice("Text", icon == nil) }
    end
    if id == "word" then
        local hold = layout.definition and "Copy word" or "Copy definition"
        page.title = "Tap: " .. page.title .. "  ·  Hold: " .. hold
        page:add(page:button("gestures", "Swap tap and hold", function()
            draft:change(function(_, value) value.definition = not value.definition end)
            page:show("detail", id)
        end))
    end
    if #options > 0 then page:section("Appearance"); page:add(unpack(options)) end
    local done = page:button("done", "Done", "overview")
    if not draft:canMove(id, nil) then return page:add(done) end
    page:add(page:button("remove", "Remove button", function()
        draft:move(id)
        page:show("overview")
    end), done)
end

function Pages.pinned(page, draft)
    local value = draft.current
    page.title = "Pinned panel"
    local function option(key, text, choice, enabled)
        local checked, radio = value[key] == choice, type(choice) == "string"
        local button = page:button(radio and choice or key, text, function()
            if draft:option(key, choice) then page:show("pinned") end
        end, enabled)
        button.mark, button.radio, button.checked = true, radio, checked
        button.menu_style = key ~= "switchStyle"
        return button
    end
    page:add(option("showPin", "Show pin button", true))
    page:section("Available in", not value.showPin and "Pin is hidden" or nil)
    for _, mode in ipairs({ "both", "dict", "trans" }) do
        page:add(option("channels", channels[mode], mode, value.showPin))
    end
    local both = value.showPin and value.channels == "both"
    page:section("Switch button", not both and "Requires both modes" or nil)
    local icon = option("switchStyle", "Icon", "icon", both)
    icon.examples = true
    page:add(icon, option("switchStyle", "Text", "text", both))
    if page.session.pinOnly then
        page:add(page:button("cancel", "Cancel", function() page:back() end),
            page:button("apply", "Apply", function() page:apply() end, draft:dirty()))
    else
        page:add(page:button("done", "Back to layout", "overview"))
    end
end

return Pages
