local dir = require("datastorage"):getDataDir() .. "/patches/kindlehf/layout-actions/"
local arrange = dofile(dir .. "rows.lua")
local more = dofile(dir .. "menu.lua")
local protect, snapshot = dofile(dir .. "binding.lua")
local Actions = {}

function Actions.custom(owner)
    local settings = package.loaded.kindle_button_layouts
    return settings and settings.custom(owner)
end

function Actions.rows(owner, rows, parent, width)
    if not Actions.custom(owner) then return rows end
    return arrange(owner, rows, parent, package.loaded.kindle_button_layouts, more, width)
end

function Actions.protect(view, spec)
    local settings = package.loaded.kindle_button_layouts
    if spec and settings and settings.get().showPin then protect(view, spec) end
end

-- Selection menus measure icons and text separately. Flip whole blocks
-- after measurement so wrapping never reverses the order within a block.
function Actions.flip(rows, count)
    local split = 0
    while count > 0 and rows[split + 1] do
        split = split + 1
        count = count - #rows[split]
    end
    local result = {}
    for i = split + 1, #rows do result[#result + 1] = rows[i] end
    for i = 1, split do result[#result + 1] = rows[i] end
    return result
end

dofile(dir .. "dictionary.lua")(Actions, protect, snapshot)
dofile(dir .. "translation.lua")(Actions)
package.loaded.kindle_layout_actions = Actions
