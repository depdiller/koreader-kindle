local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local Device = require("device")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local ButtonDialog = require("ui/widget/buttondialog")
local Screen = Device.screen

local function keepHistoryExportOnResize(menu)
    if menu._export_resize_enabled then return end
    menu._export_resize_enabled = true
    local pending = false
    local function scheduleResize()
        if pending then return end
        pending = true
        UIManager:tickAfterNext(function()
            pending = false
            if not UIManager:isWidgetShown(menu)
                or (menu.width == Screen:getWidth() and menu.height == Screen:getHeight()) then return end

            local item = menu:getFirstVisibleItemIndex()
            local paths = menu.paths
            local reopen = ActionMenu.captureReopen(menu._assistant_submenu)
            if reopen then ActionMenu.close(menu) end
            menu.width, menu.height = Screen:getWidth(), Screen:getHeight()
            Menu.onScreenResize(menu, Screen:getSize())
            menu.paths = paths
            menu:onGotoPage(menu:getPageNumber(item))
            if #paths > 0 then
                menu.page_return_arrow:show()
                menu.page_return_arrow:enableDisable(true)
            end
            if reopen then reopen(menu) end
        end)
    end
    menu.onSetRotationMode = scheduleResize
    menu.onScreenResize = scheduleResize
end

return function(self_ref, owner)
    keepHistoryExportOnResize(owner)
    local function newStep(title, buttons)
        local height = ActionGrid.buttonHeight()
        for _, row in ipairs(buttons) do
            row[1].height = height
            row[1].font_bold = false
        end
        return ButtonDialog:new{ title = title, buttons = buttons }
    end
    local function showStep(dialog, reopen)
        local on_close = dialog.onCloseWidget
        function dialog:onCloseWidget()
            if self_ref.current_options_dialog == self then self_ref.current_options_dialog = nil end
            if on_close then on_close(self) end
        end
        dialog._assistant_reopen = reopen
        self_ref.current_options_dialog = dialog
        ActionMenu.show(owner, dialog)
    end
    return newStep, showStep
end
