-- Button identity is independent of the current selection, labels and callbacks.
local Model = {}

local function layout(primary, secondary, menu, icons)
    return {
        a = primary, b = secondary or {}, m = menu or {}, icons = icons or {},
        flip = false, definition = false,
    }
end

local defaults = {
    showPin = false,
    channels = "both",
    clearTap = true,
    switchStyle = "icon",
    layouts = {
        dict = layout({ "vocab" }),
        book = layout({ "find", "highlight", "note", "copy", "translate", "lookup" }),
        article = layout({ "lookup", "note", "copy" }, { "save" }),
        trans = layout({ "translation" }, nil, { "note", "original", "both", "details" }),
        clip = layout({ "lookup", "note", "copy", "save" }, nil, nil, { "lookup", "note", "copy" }),
    },
}

local function command(id, text, icon)
    return { id = id, text = text, icon = icon }
end

local catalogs = {
    dict = {
        command("vocab", "Add to Vocabulary", "hl.vocab"),
        command("word", "Copy word", "hl.copy"),
        command("find", "Search", "hl.search"),
        command("highlight", "Highlight", "hl.lighten"),
    },
    book = {
        command("find", "Find in book", "hl.search"),
        command("highlight", "Highlight", "hl.lighten"),
        command("note", "Add note…", "hl.note"),
        command("copy", "Copy", "hl.copy"),
        command("translate", "Translate", "hl.translate"),
        command("lookup", "Dictionary", "hl.dict"),
    },
    article = {
        command("lookup", "Dictionary", "hl.dict"),
        command("note", "Add to book note…", "hl.note"),
        command("copy", "Copy selection", "hl.copy"),
        command("save", "Save as definition"),
    },
    trans = {
        command("translation", "Copy translation"),
        command("note", "Add note…", "hl.note"),
        command("original", "Copy original"),
        command("both", "Copy original and translation"),
        command("details", "Copy all with details"),
    },
    clip = {
        command("lookup", "Look up", "hl.dict"),
        command("note", "Add to book note…", "hl.note"),
        command("copy", "Copy selection", "hl.copy"),
        command("save", "Save as definition"),
    },
}

-- Only copy a known template or a fully validated settings tree.
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end

function Model.catalog(owner)
    return copy(catalogs[owner] or {})
end

function Model.defaults()
    return copy(defaults)
end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function matches(value, template)
    if not plain(value) then return false end
    for key in pairs(value) do
        if template[key] == nil then return false end
    end
    for key, field in pairs(template) do
        if type(value[key]) ~= type(field) then return false end
    end
    return true
end

-- Don't rely on # or ipairs to detect sparse or mixed tables from settings.
local function collect(list, available, seen, limit)
    if not plain(list) then return false end
    local count = 0
    for key in pairs(list) do
        count = count + 1
        if count > limit or type(key) ~= "number" or key < 1 or key > limit or key % 1 ~= 0 then
            return false
        end
    end
    for i = 1, count do
        local id = list[i]
        if type(id) ~= "string" or not available[id] or seen[id] then return false end
        seen[id] = true
    end
    return true
end

local rows = { "a", "b", "m" }

local function validLayout(owner, value)
    local stock = defaults.layouts[owner]
    if not matches(value, stock) then return false end
    local available, seen, icons = {}, {}, {}
    local catalog = catalogs[owner]
    for _, action in ipairs(catalog) do available[action.id] = action end
    for _, row in ipairs(rows) do
        if not collect(value[row], available, seen, #catalog) then return false end
    end
    for _, row in ipairs(rows) do
        for _, id in ipairs(stock[row]) do
            if not seen[id] then return false end
        end
    end
    if not collect(value.icons, seen, icons, #catalog) then return false end
    for id in pairs(icons) do
        if not available[id].icon then return false end
    end

    local primary = {}
    for _, id in ipairs(value.a) do primary[id] = true end
    if owner == "dict" then return #value.a > 0 or #value.m > 0 end
    if owner == "trans" then return #value.b == 0 and primary.translation end
    if owner == "clip" then return #value.b == 0 and primary.lookup end
    -- Book and article have an icon-only primary row with a fixed lookup action.
    for id in pairs(primary) do
        if not available[id].icon then return false end
    end
    return primary.lookup
end

function Model.snapshot(value)
    if not matches(value, defaults) or not matches(value.layouts, defaults.layouts) then return end
    if value.channels ~= "both" and value.channels ~= "dict" and value.channels ~= "trans" then return end
    if value.switchStyle ~= "icon" and value.switchStyle ~= "text" then return end
    for owner, item in pairs(value.layouts) do
        if not validLayout(owner, item) then return end
    end
    return copy(value)
end

-- Compare snapshots of the same schema. The command order within each row matters.
local function equal(left, right, field)
    if type(left) ~= "table" then return left == right end
    if type(right) ~= "table" or #left ~= #right then return false end
    if field == "icons" then
        -- Icon choices are a set. Retoggling one must not change the native path.
        local enabled = {}
        for _, id in ipairs(right) do enabled[id] = true end
        for _, id in ipairs(left) do
            if not enabled[id] then return false end
        end
        return true
    end
    for key, item in pairs(left) do
        if not equal(item, right[key], key) then return false end
    end
    return true
end

Model.equal = equal

function Model.custom(config, owner)
    local stock = defaults.layouts[owner]
    return stock ~= nil and not equal(stock, config.layouts[owner])
end

return Model
