local root = require("datastorage"):getDataDir() .. "/patches/kindlehf/layout-editor/"
local UIManager = require("ui/uimanager")
local Editor = {}
local windows = {
    { "dict", "Dictionary" },
    { "book", "Book selection" },
    { "article", "Dictionary selection" },
    { "trans", "Translation" },
    { "clip", "Translation selection" },
}
local present
local menu_id = "kindlehf_button_layouts"

local function available()
    local api = package.loaded.kindle_button_layouts
    return type(api) == "table" and api.get and api.apply and api.catalog and api.defaults
        and package.loaded.kindle_action_layout and package.loaded.kindle_dialog_ownership
end

function Editor.open(owner, parent)
    if not available() then return end
    for _, window in ipairs(windows) do
        if window[1] == owner then
            if not present then
                local Draft = dofile(root .. "draft.lua")
                local pages = dofile(root .. "pages.lua")
                pages.preview = dofile(root .. "preview.lua")
                present = dofile(root .. "dialog.lua")(Draft, pages)
            end
            return present(package.loaded.kindle_button_layouts, owner, window[2], parent)
        end
    end
end

local function entry(parent)
    local choices = {}
    for _, window in ipairs(windows) do
        local owner = window[1]
        table.insert(choices, {
            text = window[2],
            callback = function()
                if UIManager:isWidgetShown(parent) then Editor.open(owner, parent) end
            end,
        })
    end
    return { id = menu_id, text = "Button layouts", sub_item_table = choices }
end

-- Keep the native Settings tab and its pagination intact. Only extend the
-- merged gestures submenu if the user has left it in Settings.
local function insert(settings, parent)
    for _, item in ipairs(settings) do
        if item.id == "taps_and_gestures" and type(item.sub_item_table) == "table" then
            local gestures = item.sub_item_table
            for _, child in ipairs(gestures) do
                if child.id == menu_id then return end
            end
            table.insert(gestures, entry(parent))
            return
        end
    end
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
        if available() then
            for _, tab in ipairs(self.tab_item_table or {}) do
                if tab.id == "setting" then
                    insert(tab, self.ui)
                    break
                end
            end
        end
        return result
    end
    menu._kindle_button_editor = true
end

install(require("apps/reader/modules/readermenu"), "reader")
install(require("apps/filemanager/filemanagermenu"), "filemanager")
package.loaded.kindle_button_editor = Editor
