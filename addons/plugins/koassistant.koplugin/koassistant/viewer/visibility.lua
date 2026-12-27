local Languages = require("koassistant_languages")
local Notification = require("ui/widget/notification")
local Screen = require("device").screen
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local addHtmlBidiAttributes = require("koassistant.viewer.html_direction")
local getViewerCSS = require("koassistant.viewer.style")
local handleLinkTap = require("koassistant.viewer.links")
local logger = require("logger")
local renderMarkdown = require("koassistant.viewer.markdown")
local stripMarkdown = require("koassistant.viewer.plain")
local util = require("util")

return function(ChatGPTViewer)
  function ChatGPTViewer:toggleTranslateQuoteVisibility()
    -- Toggle visibility of original text in translate view
    self.translate_hide_quote = not self.translate_hide_quote

    -- Update configuration
    if self.configuration.features then
      self.configuration.features.translate_hide_quote = self.translate_hide_quote
    end

    -- Rebuild the text using translate view formatting
    if self.original_history then
      self.text = self.original_history:createTranslateViewText(
        self.original_highlighted_text,
        self.translate_hide_quote
      )
    end

    -- Rebuild the scroll widget
    if self.render_markdown then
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
      self.scroll_text_w = ScrollHtmlWidget:new {
        html_body = html_body,
        css = getViewerCSS(self.text_align),
        default_font_size = Screen:scaleBySize(self.markdown_font_size),
        width = self.scroll_text_w.width,
        height = self.scroll_text_w.height,
        dialog = self,
        highlight_text_selection = true,
        html_link_tapped_callback = handleLinkTap,
      }
    else
      -- Plain text mode with optional markdown stripping
      local display_text = self._display_override == nil and self.strip_markdown_in_text_mode
          and stripMarkdown(self.text, self.para_direction_rtl) or self.text
      self.scroll_text_w = ScrollTextWidget:new {
        text = display_text,
        face = self.text_face,
        fgcolor = self.fgcolor,
        width = self.scroll_text_w.width,
        height = self.scroll_text_w.height,
        dialog = self,
        alignment = self.alignment,
        justified = self.justified,
        lang = self.lang,
        para_direction_rtl = self.para_direction_rtl,
        auto_para_direction = self.auto_para_direction,
        alignment_strict = self.alignment_strict,
        highlight_text_selection = true,
      }
    end

    -- Update the frame container
    self.textw:clear()
    self.textw[1] = self.scroll_text_w

    -- Refresh display
    UIManager:setDirty(self, function()
      return "ui", self.frame.dimen
    end)
  end

  function ChatGPTViewer:toggleDebugMode()
    -- Toggle debug display (not console logging - that's controlled separately in settings)
    self.show_debug_in_chat = not self.show_debug_in_chat

    -- Update configuration
    if self.configuration.features then
      self.configuration.features.show_debug_in_chat = self.show_debug_in_chat
    end

    -- Save display preference to settings
    if self.settings_callback then
      self.settings_callback("features.show_debug_in_chat", self.show_debug_in_chat)
    end

    -- If debug display was toggled and we have update_debug_callback, call it
    if self.update_debug_callback then
      self.update_debug_callback(self.show_debug_in_chat)
    end

    -- Rebuild the display with debug info shown/hidden
    if self.original_history then
      -- Create a temporary config with updated display setting
      local temp_config = {
        features = {
          show_debug_in_chat = self.show_debug_in_chat,
          debug_display_level = self.configuration.features and self.configuration.features.debug_display_level,
          hide_highlighted_text = self.configuration.features and self.configuration.features.hide_highlighted_text,
          hide_long_highlights = self.configuration.features and self.configuration.features.hide_long_highlights,
          long_highlight_threshold = self.configuration.features and self.configuration.features.long_highlight_threshold,
          is_file_browser_context = self.configuration.features and self.configuration.features.is_file_browser_context,
          is_book_context = self.configuration.features and self.configuration.features.is_book_context,
          is_multi_book_context = self.configuration.features and self.configuration.features.is_multi_book_context,
          selected_behavior = self.configuration.features and self.configuration.features.selected_behavior,
          selected_domain = self.configuration.features and self.configuration.features.selected_domain,
          show_reasoning_indicator = self.configuration.features and self.configuration.features.show_reasoning_indicator,
        },
        model = self.configuration.model,
        additional_parameters = self.configuration.additional_parameters,
        api_params = self.configuration.api_params,
        system = self.configuration.system,
      }

      -- Recreate the text with new display setting
      local new_text = self.original_history:createResultText(self.original_highlighted_text or "", temp_config)
      self:update(new_text, false)  -- false = don't scroll to bottom
    end

    -- Show notification
    UIManager:show(Notification:new{
      text = self.show_debug_in_chat and _("Showing debug info") or _("Debug info hidden"),
      timeout = 2,
    })

    -- Refresh display
    UIManager:setDirty(self, function()
      return "ui", self.frame.dimen
    end)
  end

  -- Toggle highlighted text visibility (session-only, does not persist)
  function ChatGPTViewer:toggleHighlightVisibility()
    self.hide_highlighted_text = not self.hide_highlighted_text

    -- Rebuild display with updated visibility
    if self.original_history then
      -- Create a temporary config with updated display setting
      local temp_config = {
        features = {
          show_debug_in_chat = self.show_debug_in_chat,
          debug_display_level = self.configuration.features and self.configuration.features.debug_display_level,
          hide_highlighted_text = self.hide_highlighted_text,  -- Use toggled value
          hide_long_highlights = false,  -- Disable auto-hide when manually toggling
          long_highlight_threshold = self.configuration.features and self.configuration.features.long_highlight_threshold,
          is_file_browser_context = self.configuration.features and self.configuration.features.is_file_browser_context,
          is_book_context = self.configuration.features and self.configuration.features.is_book_context,
          is_multi_book_context = self.configuration.features and self.configuration.features.is_multi_book_context,
          selected_behavior = self.configuration.features and self.configuration.features.selected_behavior,
          selected_domain = self.configuration.features and self.configuration.features.selected_domain,
          show_reasoning_indicator = self.configuration.features and self.configuration.features.show_reasoning_indicator,
        },
        model = self.configuration.model,
        additional_parameters = self.configuration.additional_parameters,
        api_params = self.configuration.api_params,
        system = self.configuration.system,
      }

      -- Recreate the text with new display setting
      local new_text = self.original_history:createResultText(self.original_highlighted_text or "", temp_config)
      self:update(new_text, false)  -- false = don't scroll to bottom
    end

    -- Show notification
    UIManager:show(Notification:new{
      text = self.hide_highlighted_text and _("Quote hidden") or _("Quote shown"),
      timeout = 2,
    })

    -- Refresh display
    UIManager:setDirty(self, function()
      return "ui", self.frame.dimen
    end)
  end
end
