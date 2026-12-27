local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local SectionMenu = require("koassistant.reading.browser.menus").section
local Overlay = require("koassistant.reading.browser.overlay")
local Windows = require("koassistant.reading.browser.chapter_windows")

local function openMenu(self)
    local items = self:buildCategoryItems()
    local title = self:buildMainTitle()
    self.current_title = title

    local self_ref, menu = self
    menu = SectionMenu:new{
        title = title,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            if not self_ref:_ownsMenu(menu) then return end
            self_ref:showOptions()
        end,
        onReturn = function()
            if self_ref.menu ~= menu then return end
            if not self_ref:_ownsMenu(menu) then return UIManager:close(menu) end
            self_ref:navigateBack()
        end,
        -- NOTE: Do NOT use close_callback here. KOReader's Menu:onMenuSelect()
        -- calls close_callback after every item tap, not just on widget close.
        -- Cleanup is done via onCloseWidget instead.
    }
    self.menu = menu
    self:_bindRows(items)
    -- Hook into onCloseWidget for cleanup (only fires when widget is actually removed)
    local orig_onCloseWidget = self.menu.onCloseWidget
    self.menu.onCloseWidget = function(menu_self)
        if self_ref.menu ~= menu_self then
            if orig_onCloseWidget then return orig_onCloseWidget(menu_self) end
            return
        end
        Windows.dismiss(self_ref)
        self_ref.menu = nil
        local source_viewer = self_ref._source_viewer
        self_ref._source_viewer = nil
        if source_viewer then UIManager:close(source_viewer) end
        self_ref.nav_stack = {}
        self_ref._dist_cache = nil
        self_ref._text_cache = nil
        self_ref.on_update = nil
        Overlay.dismiss(self_ref)
        if orig_onCloseWidget then
            return orig_onCloseWidget(menu_self)
        end
    end
    self:_watchViewport(self.menu)
    UIManager:show(self.menu)
end

return openMenu
