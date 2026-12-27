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
local Layout = require("kindle_action_layout")
local FLOAT_MARGIN = Screen:scaleBySize(16)
local touchTarget = Layout.target

local installPanel = dofile(require("datastorage"):getDataDir() .. "/patches/kindlehf/vocabulary/panel.lua")

local function buildTitle(vbw, inner_w)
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
    return title_panel
end

local function buildFooter(vbw, inner_w, inner_h)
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
    return float_dimen, footer
end

local function mountFrame(vbw, title_panel, float_dimen, footer, frame_w, frame_h)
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
        bordersize = Size.border.window,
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

    local title_panel = buildTitle(vbw, inner_w)
    if vbw.key_events.Close then
        -- Keep the original key event table intact until initialization succeeds.
        local events = {}
        for key, value in pairs(vbw.key_events) do events[key] = value end
        events.Back = events.Close
        events.Close = nil
        vbw.key_events = events
    end

    local float_dimen, footer = buildFooter(vbw, inner_w, inner_h)
    vbw.main_content = VerticalGroup:new{}
    installPanel(vbw, Strip)
    bind(vbw)
    vbw:_populateItems()
    mountFrame(vbw, title_panel, float_dimen, footer, frame_w, frame_h)
end
