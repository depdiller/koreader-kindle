local ActionGrid = require("koassistant_ui.action_grid")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Viewport = require("koassistant_ui.xray_viewport")
local XrayDetailViewer = Viewport.Viewer
local formatDetail = require("koassistant.reading.browser.detail_text")
local controls = require("koassistant.reading.browser.detail_controls")
local Actions = require("koassistant.reading.browser.detail_actions")
local handleTextSelection = require("koassistant.reading.browser.selection")

local Details = {}

--- Show detail view for a single item (overlays as TextViewer)
--- @param item table The item data
--- @param category_key string The category key
--- @param title string Display title
--- @param source table|nil Back-navigation chain (from connection links)
--- @param nav_context table|nil Category navigation {items, index, category_key, category_label}
function Details:showItemDetail(item, category_key, title, source, nav_context)
    local detail_text = formatDetail(self, item, category_key)
    local captured_ui = self.ui
    local self_ref = self
    local viewer
    local function currentViewer() return viewer end
    local row, navigatePrev, navigateNext = controls(self, detail_text, source, nav_context, currentViewer)
    local button_height = ActionGrid.buttonHeight()
    local buttons_rows = {}
    Actions.search(self, buttons_rows, item, category_key, title, source, nav_context, currentViewer)
    Actions.references(self, buttons_rows, item, category_key, title, source, nav_context, currentViewer, button_height)

    -- Navigation bar (last row — arrows + chat)
    table.insert(buttons_rows, row)
    for _, buttons in ipairs(buttons_rows) do
        for _, button in ipairs(buttons) do
            button.height = button_height
            button.font_bold = button.font_bold == true
        end
    end

    -- Title: prepend position indicator when navigating within a category/list
    local display_title = title or _("Details")
    if nav_context then
        local nav_list = nav_context.entries or nav_context.items
        if nav_list then
            display_title = T("(%1/%2) %3", nav_context.index, #nav_list, display_title)
        end
    end

    viewer = XrayDetailViewer:new{
        title = display_title,
        text = detail_text,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        buttons_table = buttons_rows,
        boundary_navigation = { onScrollUp = navigatePrev, onScrollDown = navigateNext },
        text_selection_callback = function(text)
            handleTextSelection(text, { ui = captured_ui, plugin = self_ref.metadata.plugin, viewer = viewer })
        end,
    }
    -- Store reference so wiki generation can close and re-open with fresh button state
    self._detail_viewer = viewer
    local on_close = viewer.onCloseWidget
    viewer.onCloseWidget = function(widget)
        if self_ref._detail_viewer == widget then self_ref._detail_viewer = nil end
        return on_close(widget)
    end
    self:_watchViewport(viewer)
    UIManager:show(viewer)
end

return Details
