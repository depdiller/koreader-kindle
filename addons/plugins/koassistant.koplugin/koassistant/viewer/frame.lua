local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Languages = require("koassistant_languages")
local MovableContainer = require("ui/widget/container/movablecontainer")
local Passage = require("koassistant_ui.passage_preview")
local Screen = require("device").screen
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local addHtmlBidiAttributes = require("koassistant.viewer.html_direction")
local fixIPABidi = require("koassistant.viewer.direction").fixIPA
local getViewerCSS = require("koassistant.viewer.style")
local handleLinkTap = require("koassistant.viewer.links")
local logger = require("logger")
local markPassage = require("koassistant.viewer.direction").mark
local renderMarkdown = require("koassistant.viewer.markdown")
local stripMarkdown = require("koassistant.viewer.plain")
local util = require("util")

return function(self, titlebar, explain, features, navigation)
    local textw_height = self.height - titlebar:getHeight() - self.button_table:getSize().h
    local body = VerticalGroup:new{ titlebar }
    textw_height = Passage(self, body, textw_height, explain, features, markPassage)

    -- For dictionary popup with RTL language, detect early for IPA fix
    local dict_lang = self.configuration and self.configuration.features
        and self.configuration.features.dictionary_language
    local is_rtl_lang = Languages.isRTL(dict_lang)
    local needs_rtl_fix = (self.compact_view or self.dictionary_view) and is_rtl_lang

    if self.render_markdown then
      -- Convert Markdown to HTML and render in a ScrollHtmlWidget
      -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
      local source_text = self.text
      -- Fix IPA BiDi issues before HTML conversion when RTL dictionary language
      if needs_rtl_fix then
        source_text = fixIPABidi(source_text)
      end
      local html_body, err = renderMarkdown(source_text)
      if err then
        logger.warn("ChatGPTViewer: could not generate HTML", err)
        -- Fallback to plain text if HTML generation fails
        html_body = "<pre>" .. util.htmlEscape(self.text or "Missing text.") .. "</pre>"
      end
      -- For dictionary popup with RTL language, use "starts with RTL" detection
      local bidi_opts = { use_starts_with_rtl = needs_rtl_fix }
      html_body = addHtmlBidiAttributes(html_body, bidi_opts)
      self.scroll_text_w = ScrollHtmlWidget:new {
        html_body = html_body,
        css = getViewerCSS(self.text_align),
        default_font_size = Screen:scaleBySize(self.markdown_font_size),
        width = self.width - 2 * self.text_padding - 2 * self.text_margin,
        height = textw_height - 2 * self.text_padding - 2 * self.text_margin,
        dialog = self,
        highlight_text_selection = true,
        html_link_tapped_callback = handleLinkTap,
      }
    else
      -- If not rendering Markdown, optionally strip markdown syntax for cleaner display
      local display_text = self._display_override == nil and self.strip_markdown_in_text_mode
          and stripMarkdown(self.text, self.para_direction_rtl) or self.text
      -- Fix IPA BiDi issues when RTL dictionary language
      if needs_rtl_fix then
        display_text = fixIPABidi(display_text)
      end
      self.scroll_text_w = ScrollTextWidget:new {
        text = display_text,
        face = self.text_face,
        fgcolor = self.fgcolor,
        line_height = 0.2,  -- Denser than default 0.3 to match markdown view
        width = self.width - 2 * self.text_padding - 2 * self.text_margin,
        height = textw_height - 2 * self.text_padding - 2 * self.text_margin,
        dialog = self,
        alignment = self.alignment,
        justified = self.justified,
        lang = self.lang,
        para_direction_rtl = self.para_direction_rtl,
        auto_para_direction = self.auto_para_direction,
        alignment_strict = self.alignment_strict,
        scroll_callback = self._buttons_scroll_callback,
        highlight_text_selection = true,
      }
    end
    if navigation then self:bindAnswerNavigation() end

    self.textw = FrameContainer:new {
      padding = self.text_padding,
      margin = self.text_margin,
      bordersize = 0,
      self.scroll_text_w
    }

    body[#body + 1] = CenterContainer:new{
      dimen = Geom:new{ w = self.width, h = self.textw:getSize().h },
      self.textw,
    }
    body[#body + 1] = CenterContainer:new{
      dimen = Geom:new{ w = self.width, h = self.button_table:getSize().h },
      self.button_table,
    }
    self.frame = FrameContainer:new{
      radius = Size.radius.window,
      padding = 0,
      margin = 0,
      background = Blitbuffer.COLOR_WHITE,
      body,
    }
    self.movable = MovableContainer:new {
      -- We'll handle these events ourselves, and call appropriate
      -- MovableContainer's methods when we didn't process the event
      ignore_events = {
        -- These have effects over the text widget, and may
        -- or may not be processed by it
        "swipe", "hold", "hold_release", "hold_pan",
        -- These do not have direct effect over the text widget,
        -- but may happen while selecting text: we need to check
        -- a few things before forwarding them
        "touch", "pan", "pan_release",
      },
      self.frame,
    }
    self[1] = WidgetContainer:new {
      align = self.align,
      dimen = self.region,
      self.movable,
    }
end
