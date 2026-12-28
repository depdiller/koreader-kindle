local Layout = require("kindle_action_layout")
local Size = require("ui/size")

local names = {
    vocabulary = "vocab", search = "find", highlight = "highlight", copy_word = "word",
    search_selection = "find", save_book_highlight = "highlight", book_note = "note",
    copy_selection = "copy", translate_selection = "translate", lookup_selection = "lookup",
    lookup_book_selection = "lookup", save_definition = "save", copy_translation = "translation",
}

local function index(list)
    local map = {}
    for _, item in ipairs(list) do
        if type(item) == "string" then map[item] = true else map[item.id] = item end
    end
    return map
end

local function appearance(spec, entry, icon)
    local item = {}
    for key, value in pairs(spec) do item[key] = value end
    item.width, item.height, item.no_vertical_sep = nil, nil, nil
    item.text = item.text or item.layout_label or entry.text
    item.layout_label = item.text
    item.font_size = item.font_size or 18
    item.font_bold = item.font_bold == true
    if icon and (entry.icon or item.icon) then
        if not item.icon then Layout.selectionIcon(item, entry.id, { [entry.id] = entry.icon }) end
        item.text, item.min_width = nil, nil
    else
        item.icon = nil
    end
    return item
end

-- Keep navigation and provider actions in place. If controls spill, the
-- trigger itself must fit as well. A lone wide action can still wrap below.
local function constrain(main, extra, menu, fixed, tail, trigger, available, catalog)
    local measured, target = {}, Layout.target()
    local function width(items)
        local total = 0
        for _, item in ipairs(items) do
            measured[item] = measured[item] or Layout.measure(item, target)
            total = total + measured[item] + Size.line.medium
        end
        return total
    end
    local function move(items, i)
        local button = table.remove(items, i)
        local entry = catalog[button.layout_id]
        table.insert(menu, 1, appearance(button, entry, false))
    end
    local budget = available + Size.line.medium
    while #extra > 1 and width(extra) > budget do move(extra, #extra) end
    local function total()
        return width(main) + width(fixed) + width(tail) + (#menu > 0 and width({ trigger }) or 0)
    end
    while #main > 0 and total() > budget do
        local i = #main
        if main[i].layout_id == "vocab" then
            if i == 1 then
                table.insert(extra, 1, table.remove(main))
                while #extra > 1 and width(extra) > budget do move(extra, #extra) end
                break
            end
            i = i - 1
        end
        if main[i].layout_id == "lookup" then
            if i == 1 then break end
            i = i - 1
        end
        move(main, i)
    end
end

return function(owner, rows, parent, settings, more, available)
    local config = settings.get().layouts[owner]
    local catalog, icons = index(settings.catalog(owner)), index(config.icons)
    local selected = owner == "article" or owner == "book"
    local pool, fixed, tail = {}, {}, {}
    for _, row in ipairs(rows) do
        for _, spec in ipairs(row) do
            local key = spec.layout_id or names[spec.id] or spec.id
            if spec.id == "next_dict" or spec.id == "cancel_selection" then
                tail[#tail + 1] = spec
            elseif catalog[key] and not pool[key] then
                pool[key] = spec
            else
                fixed[#fixed + 1] = spec
            end
        end
    end
    local function group(name)
        local out = {}
        for _, id in ipairs(config[name]) do
            local spec = pool[id]
            if spec then
                local icon = name ~= "m" and (selected and name == "a" or not selected and icons[id])
                local item = appearance(spec, catalog[id], icon)
                item.layout_id = id
                out[#out + 1] = item
            end
        end
        return out
    end
    local a, b, m = group("a"), group("b"), group("m")
    local trigger = more(owner, parent, m)
    if available and (owner == "dict" or owner == "clip") then
        constrain(a, b, m, fixed, tail, trigger, available, catalog)
    end
    for _, spec in ipairs(fixed) do
        if spec.id == "prev_dict" or spec.id == "read_full_original" then
            table.insert(a, 1, spec)
        elseif selected then
            b[#b + 1] = spec
        else
            a[#a + 1] = spec
        end
    end
    if owner ~= "trans" and #m > 0 then a[#a + 1] = trigger end
    for _, spec in ipairs(tail) do a[#a + 1] = spec end
    if selected then return { a, b }, config.flip end
    if owner == "dict" and #b > 0 then
        if #a == 0 then return { b }, m end
        return { b, a }, m
    end
    return #a > 0 and { a } or {}, m
end
