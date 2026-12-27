local Languages = require("koassistant_languages")
local Notification = require("ui/widget/notification")
local Screen = require("device").screen
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local addHtmlBidiAttributes = require("koassistant.viewer.html_direction")
local fixIPABidi = require("koassistant.viewer.direction").fixIPA
local getViewerCSS = require("koassistant.viewer.style")
local handleLinkTap = require("koassistant.viewer.links")
local logger = require("logger")
local renderMarkdown = require("koassistant.viewer.markdown")
local stripMarkdown = require("koassistant.viewer.plain")
local util = require("util")

return function(ChatGPTViewer)
  function ChatGPTViewer:toggleMarkdown()
    local bar = self.scroll_text_w and self.scroll_text_w.v_scroll_bar
    local scroll_ratio = 0
    if bar and bar.low > 0 then
      scroll_ratio = bar.high == 1 and 1 or (bar.low + bar.high) / 2
    end
    self.render_markdown = not self.render_markdown

    -- A display change belongs to this viewer and its recreation.
    self._display_override = self.render_markdown

    -- Rebuild the scroll widget with new rendering mode
    local textw_height = self.textw:getSize().h

    -- Check if RTL dictionary popup for IPA fix
    local dict_lang = self.configuration and self.configuration.features
        and self.configuration.features.dictionary_language
    local needs_rtl_fix = (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang)

    if self.render_markdown then
      -- Convert to markdown
      -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
      local source_text = self.text
      -- Fix IPA BiDi issues before HTML conversion when RTL dictionary language
      if needs_rtl_fix then
        source_text = fixIPABidi(source_text)
      end
      local html_body, err = renderMarkdown(source_text)
      if err then
        logger.warn("ChatGPTViewer: could not generate HTML", err)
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
      -- Convert to plain text with optional markdown stripping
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

    -- Update the frame container
    self.textw:clear()
    self.textw[1] = self.scroll_text_w
    self:bindAnswerNavigation()

    -- Update button text (force re-init to handle truncation avoidance)
    local button = self.button_table:getButtonById("toggle_markdown")
    if button then
      button.did_truncation_tweaks = true  -- Force full re-init with truncation check
      button:setText(self.render_markdown and "MD ON" or "TXT ON", button.width)
    end

    self:restoreScrollPosition(scroll_ratio)
    UIManager:setDirty(self, function()
      return "ui", self.frame.dimen
    end)
  end

  -- Reset viewer settings to defaults
  function ChatGPTViewer:resetViewerSettings()
    self.markdown_font_size = 20
    self.text_align = "justify"

    -- Save to configuration and persist
    if self.configuration.features then
      self.configuration.features.markdown_font_size = 20
      self.configuration.features.text_align = "justify"
    end
    if self.settings_callback then
      self.settings_callback("features.markdown_font_size", 20)
      self.settings_callback("features.text_align", "justify")
    end

    -- Refresh display
    self:refreshMarkdownDisplay()

    UIManager:show(Notification:new{
      text = _("Settings reset to defaults"),
      timeout = 2,
    })
  end

  -- Refresh the markdown display after settings change
  function ChatGPTViewer:refreshMarkdownDisplay()
    if not self.render_markdown then
      return
    end

    -- Re-convert markdown with new settings and update display
    -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
    local html_body, err = renderMarkdown(self.text)
    if err then
      logger.warn("ChatGPTViewer: could not generate HTML", err)
      html_body = "<pre>" .. util.htmlEscape(self.text or "Missing text.") .. "</pre>"
    end
    -- For dictionary popup with RTL language, use "starts with RTL" detection
    local dict_lang = self.configuration and self.configuration.features
        and self.configuration.features.dictionary_language
    local bidi_opts = { use_starts_with_rtl = (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang) }
    html_body = addHtmlBidiAttributes(html_body, bidi_opts)

    -- Calculate current height
    local textw_height = self.textw:getSize().h

    -- Create new scroll widget with updated settings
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

    -- Update the frame container
    self.textw:clear()
    self.textw[1] = self.scroll_text_w

    -- Refresh display
    UIManager:setDirty(self, function()
      return "ui", self.frame.dimen
    end)
  end
end
