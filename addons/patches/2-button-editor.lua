local root = require("datastorage"):getDataDir() .. "/patches/kindlehf/layout-editor/"
local MenuSorter = require("ui/menusorter")
local UIManager = require("ui/uimanager")
local Editor = {}
local windows = {
    { "dict", "Dictionary", "Bottom buttons" },
    { "book", "Book selection", "Text in the book" },
    { "article", "Dictionary selection", "Text in an entry" },
    { "trans", "Translation", "Bottom buttons and menu" },
    { "clip", "Translation selection", "Translated text" },
    { "pin", "Pinned panel", "Dictionary and Translation" },
}
local present
local menu_id = "kindlehf_button_layouts"

local function available()
    local api = package.loaded.kindle_button_layouts
    return type(api) == "table" and api.get and api.readForEdit and api.apply and api.catalog and api.defaults
        and package.loaded.kindle_action_layout and package.loaded.kindle_dialog_ownership
end

function Editor.open(owner, parent)
    if not available() then return end
    for _, window in ipairs(windows) do
        if window[1] == owner then
            if not present then
                local Draft = dofile(root .. "draft.lua")
                local pages = dofile(root .. "pages.lua")
                present = dofile(root .. "dialog.lua")(Draft, pages)
            end
            return present(package.loaded.kindle_button_layouts, owner, window[2], parent)
        end
    end
end

local function entry(parent)
    local choices = {}
    for _, window in ipairs(windows) do
        local owner, title, context = unpack(window)
        table.insert(choices, {
            id = menu_id .. "_" .. owner,
            text = title,
            text_func = function() return title .. "  ·  " .. context end,
            separator = owner == "clip",
            callback = function()
                if UIManager:isWidgetShown(parent) then Editor.open(owner, parent) end
            end,
        })
    end
    return { id = menu_id, text = "Button layouts", sub_item_table = choices }
end

-- Follow the gestures submenu after KOReader has merged the user's order.
-- Leave all top-level tabs, hidden menus and existing entries untouched.
local function insert(tabs, parent)
    local group = MenuSorter:findById(tabs, "taps_and_gestures")
    local items = group and group.sub_item_table
    if type(items) ~= "table" then return end
    for _, child in ipairs(items) do
        if child.id == menu_id then return end
    end
    table.insert(items, entry(parent))
end

local function install(menu, name)
    if menu._kindle_button_editor then return end
    local build = menu.setUpdateItemTable
    function menu:setUpdateItemTable(...)
        local result = build(self, ...)
        local order = package.loaded["ui/elements/" .. name .. "_menu_order"]
        for _, disabled in ipairs(order and order["KOMenu:disabled"] or {}) do
            if disabled == menu_id then return result end
        end
        if available() and self.tab_item_table then insert(self.tab_item_table, self.ui) end
        return result
    end
    menu._kindle_button_editor = true
end

install(require("apps/reader/modules/readermenu"), "reader")
install(require("apps/filemanager/filemanagermenu"), "filemanager")
package.loaded.kindle_button_editor = Editor
