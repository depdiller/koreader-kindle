local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local Menu = require("ui/widget/menu")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("koassistant_gettext")

local Browser = {}

-- Resolve the active plugin on every invocation, also after switching books.
function Browser.instance(label)
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager.instance and FileManager.instance.koassistant then
        return FileManager.instance.koassistant
    end

    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI.instance and ReaderUI.instance.koassistant then
        return ReaderUI.instance.koassistant
    end

    logger.warn("KOAssistant " .. label .. ": Could not get AskGPT instance")
    return nil
end

function Browser.show(self, title, menu_items, opts)
    -- Close existing menu if re-showing (e.g., after delete)
    if self.current_menu then
        UIManager:close(self.current_menu)
        self.current_menu = nil
    end

    local menu = Menu:new{
        title = title,
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self:showBrowserMenuOptions(opts)
        end,
        -- Override onMenuSelect to prevent close_callback from firing on item tap.
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }

    -- close_callback: only fires from onCloseAllMenus (back/X button),
    -- NOT from item tap (we override onMenuSelect above).
    menu.close_callback = function()
        if self.current_menu == menu then
            self.current_menu = nil
        end
    end

    self.current_menu = menu
    UIManager:show(menu)
end

-- Closing the list synchronously would also close the new window.
function Browser.navigate(self, child, title, open)
    local dialog

    local function switch(destination)
        return function()
            UIManager:close(dialog)
            if self[child] then
                UIManager:close(self[child])
                self[child] = nil
            end
            local menu = self.current_menu
            self.current_menu = nil
            UIManager:nextTick(function()
                if menu then UIManager:close(menu) end
                local plugin = self:getAskGPTInstance()
                if plugin then destination(plugin) end
            end)
        end
    end

    dialog = ButtonDialog:new{
        buttons = {
            {{ text = _("Chat History"), align = "left", callback = switch(function(plugin)
                plugin:showChatHistory()
            end) }},
            {{ text = title, align = "left", callback = switch(open) }},
        },
        shrink_unneeded_width = true,
    }
    ActionMenu.showTitleMenu(self.current_menu, dialog)
end

return Browser
