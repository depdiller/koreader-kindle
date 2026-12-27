local UIManager = require("ui/uimanager")
local _ = require("gettext")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Layout = require("kindle_action_layout")
local T = require("ffi/util").template

local layouts = {
    { key = "simpleui", label = _("Simple UI") },
    { key = "standard", label = _("Standard KOReader") },
}

local function confirmRestart(filemanager, service, label, key)
    local dialog
    local function dismiss()
        if filemanager._library_restart ~= dialog or not UIManager:isWidgetShown(dialog) then return end
        UIManager:close(dialog)
        if filemanager._library_restart ~= dialog then return end
        filemanager._library_restart = nil
        return true
    end
    local height = Layout.buttonHeight()
    dialog = ButtonDialog:new{
        title = T(_("%1 will be active after restart."), label),
        width_factor = 0.8,
        modal = true,
        buttons = {{
            {
                text = _("Later"),
                id = "later",
                height = height,
                font_bold = false,
                callback = dismiss,
            },
            {
                text = _("Restart KOReader"),
                id = "restart",
                height = height,
                callback = function()
                    if dismiss() and service.selected() == key then UIManager:restartKOReader() end
                end,
            },
        }},
    }
    UIManager:show(dialog)
    filemanager._library_restart = dialog
end

local function layoutItem(filemanager, service, active, layout)
    local key = layout.key
    return {
        text_func = function()
            local status = service.status(active, key)
            if status == "active" then return T(_("%1 · Active now"), layout.label) end
            if status == "pending" then return T(_("%1 · After restart"), layout.label) end
            return layout.label
        end,
        radio = true,
        checked_func = function() return active == key end,
        callback = function(menu)
            local restart = service.choose(active, key, function()
                if menu then menu:updateItems() end
            end)
            if restart and Device:canRestart() then
                confirmRestart(filemanager, service, layout.label, key)
            end
        end,
    }
end

local function addViewItems(items, browser, service)
    local manager = require("bookinfomanager")
    items[#items].separator = true
    for _, mode in ipairs({ { _("List"), "list_image_meta" }, { _("Grid"), "mosaic_image" } }) do
        local function isActive()
            return service.sameView(manager:getSetting("filemanager_display_mode"), mode[2])
        end
        items[#items + 1] = {
            text = mode[1],
            radio = true,
            checked_func = isActive,
            callback = function(menu)
                if isActive() then return end
                browser:setDisplayMode(mode[2])
                if menu then menu:updateItems() end
            end,
        }
    end
end

return function(filemanager, service, browser)
    local active = filemanager._simpleui_plugin and "simpleui" or "standard"
    local items = {}
    for _, layout in ipairs(layouts) do
        if service.available(layout.key) then
            items[#items + 1] = layoutItem(filemanager, service, active, layout)
        end
    end
    if browser and type(browser.setDisplayMode) == "function" then
        addViewItems(items, browser, service)
    end
    return { text = _("Library layout"), sub_item_table = items }
end
