local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local Layout = require("kindle_action_layout")
local _ = require("gettext")
local Bidi = require("ui/bidi")
local base = require("datastorage"):getDataDir() .. "/patches/kindlehf/"
local arrange = dofile(base .. "layout-actions/rows.lua")
local equal = dofile(base .. "layouts/model.lua").equal

-- Samples are inert. There is deliberately no book range,
-- clipboard, save callback or live lookup widget in the preview.
local function explain(page, label)
    if not page:active() then return end
    UIManager:show(Notification:new{ text = page.name == "preview" and "Preview · " .. label or label })
end

local function sample(page, draft, layout, id)
    local label = draft:label(id, layout)
    local preview = page.name == "preview"
    local function onTap()
        if preview then return explain(page, label) end
        if page.arg ~= id then page:show("detail", id) end
    end
    local button = page:button((preview and "sample_" or "edit_") .. id, label, onTap)
    button.selected = page.arg == id
    button.layout_id = id
    if id == "translation" then button.label_padding = math.ceil(Layout.target() / 4) end
    button.font_bold = id == "save" or id == "vocab"
    if id == "highlight" then
        button.min_width = Layout.measure({ text = _("Unhighlight"), font_size = 18 }, Layout.target())
    end
    local hold = label
    if preview and id == "word" then hold = layout.definition and "Copy word" or "Copy definition" end
    button.hold_callback = function() explain(page, hold) end
    return button
end

-- Run the same order, appearance and overflow policy against a private
-- settings source. No temporary replacement of the reader's settings.
local function project(page, scope, layout, trigger)
    local owner = scope.owner
    local source = {
        get = function() return { layouts = { [owner] = layout } } end,
        catalog = scope.api.catalog,
    }
    local samples, menu = {}
    for _, item in ipairs(scope.items) do
        samples[#samples + 1] = sample(page, scope, layout, item.id)
    end
    local function more(_, _, entries)
        menu = entries
        return trigger
    end
    local width = page.width - Layout.menuFrameWidth()
    if owner == "dict" then
        local rtl = Bidi.mirroredUILayout()
        local function arrow(id, name)
            local button = page:button(id, nil, nil, false)
            button.icon = "chevron." .. name
            samples[#samples + 1] = button
        end
        arrow("prev_dict", rtl and "right" or "left")
        arrow("next_dict", rtl and "left" or "right")
    elseif owner == "clip" then
        -- The translation dock always reserves its last slot for dismissal.
        local label = _("Cancel selection")
        samples[#samples + 1] = page:button("cancel_selection", label,
            function() explain(page, label) end, page.name == "preview")
        -- Stock uses row wrapping only. Only a custom layout spills into More.
        if equal(layout, scope.defaults.layout) then width = nil end
    end
    local groups, flip = arrange(owner, { samples }, nil, source, more, width)
    if scope.selection then
        -- Keep the same icon grid and label pairs as the native selection popup.
        local primary = #groups[1]
        groups = Layout.selectionRows(groups[1], groups[2], page.selection_width, nil, owner == "article")
        if flip then
            local moved = {}
            while primary > 0 do
                local row = table.remove(groups, 1)
                primary = primary - #row
                moved[#moved + 1] = row
            end
            for _, row in ipairs(moved) do groups[#groups + 1] = row end
        end
    end
    return groups, menu
end

local function append(page, actions)
    if #actions == 0 then return end
    local width = page.width - Layout.menuFrameWidth()
    if actions[#actions].id == "cancel_selection" then
        -- Match translation-dock's separated row, with Cancel alone if necessary.
        if Layout.fit(actions, width, true) then return page:add(unpack(actions)) end
        local cancel = { table.remove(actions) }
        if #actions > 0 and Layout.fit(actions, width, true) and Layout.fit(cancel, width, true) then
            page:add(unpack(actions))
            return page:add(cancel[1])
        end
        actions[#actions + 1] = cancel[1]
        for _, action in ipairs(actions) do
            Layout.fit({ action }, width, true)
            page:add(action)
        end
        return
    end
    for _, row in ipairs(Layout.toolbarRows(actions, width)) do
        -- An all-icon row has no flexible cells. Centre every glyph in its share.
        local icons = true
        for _, spec in ipairs(row) do
            if not spec.icon then icons = false end
        end
        if icons then
            for i, spec in ipairs(row) do spec.width = Layout.equalColumnWidth(width, #row, i) end
        end
        table.insert(page.rows, row)
    end
end

local function bars(page, scope, rows, hint)
    local previous
    for i, row in ipairs(rows) do
        local group = scope.selection and (row[1].icon and "a" or "b")
            or (i == #rows and "a" or "b")
        if group ~= previous then
            local active = page.name == "detail" and scope:location(page.arg)
            page:section(scope:groupName(group), (active == group or not active and i == 1) and hint or nil)
        end
        append(page, row)
        previous = group
    end
end

local function preview(page, draft, state)
    state = state or { original = false }
    local value = state.original and draft.original or draft.current
    local scope = draft
    local layout, title = value.layout, page.session.title
    if state.other then
        scope = draft.new(draft.owner == "dict" and "trans" or "dict", draft.api, {})
        layout = scope.current.layout
        title = scope.owner == "dict" and "Dictionary" or "Translation"
    end
    local function change(original, other, menu)
        page:show("preview", { original = original, other = other, menu = menu })
    end
    local menu = scope:groupName("m")
    page.title = title .. "  ·  Preview"
    local function tab(key, text, original)
        local button = page:button(key, text, function()
            if state.original ~= original then change(original, false, false) end
        end)
        button.font_bold = state.original == original
        if button.font_bold then button.text = "✓  " .. text end
        return button
    end
    page:add(tab("original", "Original", true), tab("draft", "Draft", false))
    local trigger = page:button("more", menu, function() change(state.original, state.other, true) end)
    local rows, entries = project(page, scope, layout, trigger)
    if state.menu then
        page:section(menu)
        for _, entry in ipairs(entries) do
            local button = sample(page, scope, layout, entry.layout_id)
            button.align = "left"
            page:add(button)
        end
        page:add(page:button("back", "Back", function() change(state.original, state.other, false) end))
    else
        local dict = scope.owner == "dict"
        local pinned = scope.pinned and value.showPin and (value.channels == "both" or value.channels == scope.owner)
        local header = {}
        if scope.owner == "trans" and #entries > 0 then
            trigger.sample = "appbar.menu"
            header[1] = trigger
        end
        local target = dict and "Translate" or "Dictionary"
        if pinned and value.channels == "both" then
            local button = page:button("switch", target, function() change(state.original, not state.other) end)
            if value.switchStyle == "icon" then
                button.icon, button.text = dict and "hl.translate" or "hl.dict", nil
                button.hold_callback = function() explain(page, target) end
            end
            header[#header + 1] = button
        end
        if #header > 0 then
            page:section(pinned and "Pinned panel" or "Header", pinned and value.channels == "both"
                and "Switch to " .. target or nil)
            page:add(unpack(header))
        elseif pinned then
            page.title = title .. "  ·  Preview  ·  Pinned"
        end
        bars(page, scope, rows, dict and "Multiple results" or nil)
        page:add(page:button("edit", "Edit", "overview"),
            page:button("apply", "Apply", function() page:apply() end, draft:dirty() and not state.original))
    end
end

return { preview = preview, project = project, append = append, bars = bars }
