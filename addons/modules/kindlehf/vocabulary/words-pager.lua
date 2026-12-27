local BD = require("ui/bidi")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local _ = require("gettext")
local T = require("ffi/util").template

return function(self, strip)
    local content_w, center_w = self.item_width, self._float_w
    local nav_btn_w, nav_btn_h = self._nav_button_w, self._nav_row_h
    local nav_page_btn = Button:new{
        text = T(_("Page %1 of %2"), self._list_page, self._list_pages),
        bordersize = 0, radius = 0, margin = 0,
        width = content_w - 4 * nav_btn_w,
        height = nav_btn_h, padding_v = 0,
        text_font_face = "pgfont",
        text_font_bold = false,
        close_on_tap = true, -- Keep the native input button's no-flash tap.
        callback = function() self:_showPageInput() end,
        hold_callback = function() self:_showPageInput(true) end,
    }
    local chevron_left = "chevron.left"
    local chevron_right = "chevron.right"
    local chevron_first = "chevron.first"
    local chevron_last = "chevron.last"
    if BD.mirroredUILayout() then
        chevron_left, chevron_right = chevron_right, chevron_left
        chevron_first, chevron_last = chevron_last, chevron_first
    end
    local function arrow(icon, callback, enabled)
        return Button:new{
            icon = icon, width = nav_btn_w, height = nav_btn_h,
            padding_v = 0, bordersize = 0, radius = 0,
            enabled = enabled, callback = callback,
        }
    end
    local nav_first = arrow(chevron_first, function() self:goToPage(1) end, self._list_page > 1)
    local nav_prev = arrow(chevron_left, function() self:prevPage() end)
    local nav_next = arrow(chevron_right, function() self:nextPage() end)
    local nav_last = arrow(chevron_last, function() self:goToPage(self._list_pages) end, self._list_page < self._list_pages)
    table.insert(self.main_content, CenterContainer:new{
        dimen = Geom:new{ w = center_w, h = Size.padding.default },
        strip.rule(content_w),
    })
    table.insert(self.main_content, CenterContainer:new{
        dimen = Geom:new{ w = center_w, h = self._nav_row_h },
        HorizontalGroup:new{ nav_first, nav_prev, nav_page_btn, nav_next, nav_last },
    })
end
