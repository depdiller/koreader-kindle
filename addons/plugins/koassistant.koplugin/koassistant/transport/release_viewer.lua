local logger = require("logger")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local MovableContainer = require("ui/widget/container/movablecontainer")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local GestureRange = require("ui/gesturerange")
local MD = require("apps/filemanager/lib/md")
local Markdown = require("koassistant.transport.release_markdown")
local handleLinkTap = require("koassistant.transport.release_links")

-- Check if text has dominant RTL content (for auto-detection fallback)
local function hasDominantRTL(text)
    if not text or text == "" then return false end
    local rtl_count = 0
    for _ in text:gmatch("[\216-\219][\128-\191]") do
        rtl_count = rtl_count + 1
    end
    if rtl_count == 0 then return false end
    local latin_count = 0
    for _ in text:gmatch("[a-zA-Z]") do
        latin_count = latin_count + 1
    end
    return rtl_count > latin_count
end

-- Simple Markdown Viewer widget for release notes
local MarkdownViewer = InputContainer:extend{
    title = "Release Notes",
    markdown_text = "",
    width = nil,
    height = nil,
    buttons_table = nil,
    text_padding = Size.padding.default,
    text_margin = 0,
    is_rtl = false,  -- Use text mode with RTL direction when true
}

function MarkdownViewer:init()
    self.width = self.width or math.floor(Screen:getWidth() * 0.85)
    self.height = self.height or math.floor(Screen:getHeight() * 0.85)

    -- Auto-detect RTL if not already set by language check
    if not self.is_rtl and hasDominantRTL(self.markdown_text) then
        self.is_rtl = true
    end

    -- Auto-linkify plain URLs before markdown conversion
    local preprocessed_text = Markdown.autoLinkUrls(self.markdown_text)

    -- Convert markdown to HTML
    local html_body, err = MD(preprocessed_text, {})
    if err then
        logger.warn("MarkdownViewer: could not generate HTML", err)
        html_body = "<pre>" .. (self.markdown_text or "No content.") .. "</pre>"
    end

    -- Create title bar
    local titlebar = TitleBar:new{
        title = self.title,
        width = self.width,
        with_bottom_line = true,
        close_callback = function()
            UIManager:close(self)
        end,
    }

    -- Create button table
    local button_table = ButtonTable:new{
        width = self.width - 2 * Size.padding.default,
        buttons = self.buttons_table or {{
            { text = "Close", callback = function() UIManager:close(self) end }
        }},
        zero_sep = true,
        show_parent = self,
    }

    -- Calculate content height (minimal margins for more content space)
    local content_height = self.height - titlebar:getHeight() - button_table:getSize().h - 2 * self.text_padding

    -- Create scrollable widget - use text mode for RTL languages
    local scroll_widget
    if self.is_rtl then
        -- RTL mode: use plain text with RTL paragraph direction and markdown stripping
        scroll_widget = ScrollTextWidget:new{
            text = Markdown.stripMarkdown(self.markdown_text, true),
            face = Font:getFace("cfont", 20),
            width = self.width - 2 * self.text_padding,
            height = content_height,
            dialog = self,
            para_direction_rtl = true,
            auto_para_direction = false,
        }
    else
        -- Normal mode: use HTML widget with GitHub-like font size
        scroll_widget = ScrollHtmlWidget:new{
            html_body = html_body,
            css = Markdown.css,
            default_font_size = Screen:scaleBySize(16),
            width = self.width - 2 * self.text_padding,
            height = content_height,
            dialog = self,
            html_link_tapped_callback = handleLinkTap,
        }
    end

    local text_container = FrameContainer:new{
        padding = self.text_padding,
        margin = 0,
        bordersize = 0,
        scroll_widget,
    }

    -- Assemble the widget
    local frame_content = VerticalGroup:new{
        align = "left",
        titlebar,
        text_container,
        CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = button_table:getSize().h },
            button_table,
        },
    }

    self.movable = MovableContainer:new{
        FrameContainer:new{
            background = Blitbuffer.COLOR_WHITE,
            radius = Size.radius.window,
            padding = 0,
            margin = 0,
            frame_content,
        }
    }

    self[1] = CenterContainer:new{
        dimen = Screen:getSize(),
        self.movable,
    }

    -- Enable tap outside to close
    self.ges_events.TapClose = {
        GestureRange:new{
            ges = "tap",
            range = Geom:new{
                x = 0, y = 0,
                w = Screen:getWidth(),
                h = Screen:getHeight(),
            },
        },
    }
end

function MarkdownViewer:onTapClose(arg, ges)
    -- Only close if tap is outside the dialog
    if ges.pos:notIntersectWith(self.movable.dimen) then
        UIManager:close(self)
        return true
    end
    return false
end

function MarkdownViewer:onCloseWidget()
    UIManager:setDirty(nil, "partial")
end

return MarkdownViewer
