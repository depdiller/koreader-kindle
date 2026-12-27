local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local EventListener = require("ui/widget/eventlistener")
local OverlapGroup = require("ui/widget/overlapgroup")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local Screen = Device.screen
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")

local XrayDetailViewer = TextViewer:extend{}

function XrayDetailViewer:init(reinit)
    -- TextViewer creates its title before measuring the body, including when rebuilding it
    -- after a settings change. Scope the title customization to this construction.
    local previous_new, new = rawget(TitleBar, "new"), TitleBar.new
    TitleBar.new = function(class, options)
        local title = new(class, options)
        if options.show_parent == self and Device:isTouchDevice() then
            local min_height = ActionGrid.target() + Size.border.window
            for _, button in ipairs{ title.right_button, title.left_button } do
                local extra = min_height - button.dimen.h
                if extra > 0 then
                    button.padding_bottom = button.padding_bottom + extra
                    button:update()
                    title.titlebar_height = math.max(title.titlebar_height, button.dimen.h)
                end
            end
            title.dimen.h = title.titlebar_height
            OverlapGroup.init(title)
        end
        return title
    end
    local ok, err = pcall(TextViewer.init, self, reinit)
    TitleBar.new = previous_new
    if not ok then error(err, 0) end

    local scroll = self.scroll_text_w
    scroll.text_widget.highlight_text_selection = true
    local drag = self.ges_events and self.ges_events.HoldPanText
    if drag then
        drag[1].ges = "hold_pan"
        drag[1].rate = Screen.low_pan_rate and 5.0 or 30.0
    end
    -- The native scroll handler returns nil at a text boundary.
    for event, navigate in pairs(self.boundary_navigation) do
        local scroll_text = scroll[event]
        scroll[event] = function(widget)
            if scroll_text(widget) then return true end
            navigate()
            return true
        end
    end
end

function XrayDetailViewer:paintTo(bb, x, y)
    -- The fullscreen viewer owns the corners outside the rounded TextViewer frame.
    bb:paintRect(x, y, self.region.w, self.region.h, Blitbuffer.COLOR_WHITE)
    TextViewer.paintTo(self, bb, x, y)
end

function XrayDetailViewer:dismissContextMenus()
    ActionMenu.close(self)
    local Viewer = require("koassistant_chatgptviewer")
    if Viewer.closeTextSelectionPopup then Viewer.closeTextSelectionPopup(self) end
end

function XrayDetailViewer:resize(width, height)
    local inner = self.scroll_text_w.text_widget
    local top_line = inner.vertical_string_list[inner.virtual_line_num]
    local offset = top_line and top_line.offset or 1
    local low, high = inner:getVisibleHeightRatios()
    self:free()
    self.width, self.height = width, height
    self:init(true)

    local scroll = self.scroll_text_w
    inner = scroll.text_widget
    if low > 0 and high == 1 then
        inner:scrollToBottom()
    else
        -- A line number changes with wrapping. Keep the same character visible.
        local last_top_line = math.max(1, #inner.vertical_string_list - inner.lines_per_page + 1)
        local line = 1
        while line < last_top_line and inner.vertical_string_list[line + 1].offset <= offset do
            line = line + 1
        end
        inner:scrollLines(line - 1)
    end
    scroll:updateScrollBar(true)
    UIManager:setDirty("all", "partial")
end

function XrayDetailViewer:onCloseWidget()
    self:dismissContextMenus()
    return TextViewer.onCloseWidget(self)
end

local function resizeCategoryMenu(menu, width, height)
    local first_item = (menu.page - 1) * menu.perpage + 1
    local paths = menu.paths
    menu.title = menu.title_bar.title
    menu:free()
    menu.width, menu.height = width, height
    menu:init()
    menu.paths = paths
    menu:onGotoPage(menu:getPageNumber(first_item))
end

local function watchViewport(self, widget)
    local rotation = Screen:getRotationMode()
    local function relayout()
        if not UIManager:isWidgetShown(widget) then return end
        local width, height = Screen:getWidth(), Screen:getHeight()
        local resized = widget.width ~= width or widget.height ~= height
        local mode = Screen:getRotationMode()
        local viewport_changed = resized or rotation ~= mode
        if widget.dismissContextMenus and viewport_changed then
            widget:dismissContextMenus()
        end
        rotation = mode
        if resized then
            if widget == self.menu then
                resizeCategoryMenu(widget, width, height)
            else
                widget:resize(width, height)
            end
        end
        if widget == self.menu and viewport_changed and self._source_viewer then
            self._source_viewer._assistant_reopen()
        end
    end
    local function schedule()
        UIManager:unschedule(relayout)
        UIManager:nextTick(relayout)
    end
    local function rotate(_, mode)
        if mode == nil then return end
        if mode ~= Screen:getRotationMode() then
            -- A modal receives sensor rotation before the underlying reader or file manager.
            local ui = self.ui or require("apps/reader/readerui").instance
                or require("apps/filemanager/filemanager").instance
            if ui then
                local view = ui.view or ui
                view:onSetRotationMode(mode)
            else
                Screen:setRotationMode(mode)
            end
        end
        schedule()
        -- sendEvent does not deliver arbitrary events to covered widgets, while a
        -- broadcast will call both handlers. The scheduled callbacks are coalesced.
        if self.menu and self.menu ~= widget then self.menu:onScreenResize() end
        if self._detail_viewer and self._detail_viewer ~= widget
                and UIManager:isWidgetShown(self._detail_viewer) then
            self._detail_viewer:onScreenResize()
        end
        return true
    end
    widget.onSetRotationMode = rotate
    widget.onScreenResize = schedule
    widget.active_widgets = { EventListener:new{ onSetRotationMode = rotate } }
end

return { Viewer = XrayDetailViewer, watch = watchViewport }
