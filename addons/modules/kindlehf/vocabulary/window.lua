local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local _ = require("gettext")
local Layout = require("kindle_action_layout")
local empty_sub_face = Font:getFace("xx_smallinfofont")
local FLOAT_MARGIN = Screen:scaleBySize(16)
local touchTarget = Layout.target

-- Build native chrome before binding feature methods. The first render needs
-- the measured title/footer and the complete set of handlers.
return function(vbw, Strip, bind)
    -- Floating window dimensions
    local border_w = Size.border.window
    local frame_w = Screen:getWidth() - FLOAT_MARGIN * 2
    local frame_h = Screen:getHeight() - FLOAT_MARGIN * 2
    -- Content area inside inner_frame (border_w on each side)
    local inner_w = frame_w - border_w * 2
    local inner_h = frame_h - border_w * 2
    vbw._float_w = inner_w
    vbw._float_h = inner_h
    vbw.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }

    local padding = Size.padding.large
    vbw.item_width = inner_w - 2 * padding

    -- Rebuild title bar with new width
    vbw.title_bar = TitleBar:new{
        width = inner_w,
        align = "left",
        title_face = Font:getFace("x_smalltfont"),
        bottom_v_padding = 0,
        left_icon = "appbar.menu",
        left_icon_tap_callback = function()
            if vbw._view_mode == "list" then vbw:onShowMenu() else vbw:_backToWords() end
        end,
        title = vbw.title,
        close_callback = function() vbw:onClose() end,
        show_parent = vbw,
    }

    local target = touchTarget()
    local hit_height = 0
    for _, button in ipairs({ vbw.title_bar.left_button, vbw.title_bar.right_button }) do
        local extra_height = target - button:getSize().h
        if extra_height > 0 then
            button.padding_bottom = button.padding_bottom + extra_height
            button:update()
        end
        hit_height = math.max(hit_height, button:getSize().h)
    end
    local title_gap = math.max(0, hit_height - vbw.title_bar:getHeight())
    local title_panel = VerticalGroup:new{
        vbw.title_bar,
        VerticalSpan:new{ width = title_gap },
        LineWidget:new{
            dimen = Geom:new{ w = vbw.item_width, h = Size.line.thick },
            background = Blitbuffer.COLOR_LIGHT_GRAY,
        },
        VerticalSpan:new{ width = Size.padding.default },
    }
    vbw._title_height = title_panel:getSize().h
    if vbw.key_events.Close then
        -- Keep the original key event table intact until initialization succeeds.
        local events = {}
        for key, value in pairs(vbw.key_events) do events[key] = value end
        events.Back = events.Close
        events.Close = nil
        vbw.key_events = events
    end

    -- Rebuild footer (temporarily set dimen to float size for width calculations)
    vbw.page_info = HorizontalGroup:new{}
    vbw.footer_left = nil
    local saved_dimen = vbw.dimen
    vbw.dimen = Geom:new{ w = inner_w, h = inner_h }
    vbw:refreshFooter()
    vbw.dimen = saved_dimen

    local bottom_line = LineWidget:new{
        dimen = Geom:new{ w = vbw.item_width, h = Size.line.thick },
        background = Blitbuffer.COLOR_LIGHT_GRAY,
    }
    local vertical_footer = VerticalGroup:new{
        bottom_line,
        vbw.page_info,
    }
    vbw.footer_height = vertical_footer:getSize().h

    local float_dimen = Geom:new{ w = inner_w, h = inner_h }
    local footer = BottomContainer:new{
        dimen = float_dimen:copy(),
        vertical_footer,
    }
    vbw._overlay_footer = footer
    vbw._overlay_footer_paintTo = footer.paintTo

    vbw.main_content = VerticalGroup:new{}

    function vbw:_showOverlayFooter(visible)
        if not self._overlay_footer then return end
        if visible then
            self._overlay_footer.paintTo = self._overlay_footer_paintTo
        else
            self._overlay_footer.paintTo = function() end
        end
    end

    function vbw:_appendButtons(specs, height, rule_below)
        local group, buttons = Strip.row(self.item_width, height, specs)
        local rule = Strip.rule(self.item_width)
        local panel = VerticalGroup:new{ align = "center" }
        if not rule_below then table.insert(panel, rule) end
        table.insert(panel, group)
        if rule_below then table.insert(panel, rule) end
        table.insert(self.layout, buttons)
        table.insert(self.main_content, CenterContainer:new{
            dimen = Geom:new{ w = self._float_w, h = panel:getSize().h }, panel,
        })
    end

    function vbw:_showState(title, text, buttons)
        self.review_quote_widget = nil
        self.review_answer_widget = nil
        self.main_content:clear()
        if self._main_group then self._main_group:resetLayout() end
        self.layout = {}
        self:_showOverlayFooter(false)
        self.title_bar:setTitle(title, true)
        local usable_h = self._float_h - self._title_height - touchTarget() - Strip.rule_height
            - 2 * Size.padding.default
        local body = text and text ~= "" and ScrollTextWidget:new{
            text = text, face = empty_sub_face, auto_para_direction = true, dialog = self,
            width = self.item_width, height = usable_h,
        } or VerticalSpan:new{ width = usable_h }
        table.insert(self.main_content, CenterContainer:new{
            dimen = Geom:new{ w = self._float_w, h = usable_h },
            body,
        })
        table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
        if #buttons == 1 then buttons[1][3] = true end
        self:_appendButtons(buttons, touchTarget())
        table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
        UIManager:setDirty(self, function() return "ui", self.dimen end)
    end

    bind(vbw)
    -- Build floating window frame
    vbw:_populateItems()

    local main_group = VerticalGroup:new{
        title_panel,
        vbw.main_content,
    }
    vbw._main_group = main_group
    local content_with_footer = OverlapGroup:new{
        dimen = float_dimen:copy(),
        main_group,
        footer,
    }

    local inner_frame = FrameContainer:new{
        width = frame_w,
        height = frame_h,
        padding = 0,
        bordersize = border_w,
        radius = 0,
        background = Blitbuffer.COLOR_WHITE,
        content_with_footer,
    }
    vbw._vocab_frame = inner_frame

    local screen_dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }

    vbw[1] = CenterContainer:new{
        dimen = screen_dimen,
        inner_frame,
    }

    vbw.covers_fullscreen = false -- The margins show the underlying window.
end
