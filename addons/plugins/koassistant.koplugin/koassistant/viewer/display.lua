local Languages = require("koassistant_languages")
local getLatestResponse = require("koassistant.viewer.direction").latest
local hasDominantRTL = require("koassistant.viewer.direction").dominant

return function(self)
    -- Use configuration setting if present, otherwise use instance setting
    if self._display_override ~= nil then
      self.render_markdown = self._display_override
    elseif self.configuration.features and self.configuration.features.render_markdown ~= nil then
      self.render_markdown = self.configuration.features.render_markdown
    end
    if self.configuration.features and self.configuration.features.strip_markdown_in_text_mode ~= nil then
      self.strip_markdown_in_text_mode = self.configuration.features.strip_markdown_in_text_mode
    end
    if self.configuration.features and self.configuration.features.markdown_font_size then
      self.markdown_font_size = self.configuration.features.markdown_font_size
    end
    if self.configuration.features and self.configuration.features.text_align then
      self.text_align = self.configuration.features.text_align
    end
    if self.configuration.features and self.configuration.features.show_debug_in_chat ~= nil then
      self.show_debug_in_chat = self.configuration.features.show_debug_in_chat
    end

    -- Initialize hide_highlighted_text based on settings and text length
    -- This determines initial button state (Show Quote vs Hide Quote)
    -- Must happen BEFORE button table creation so text_func sees correct value
    -- Simple view has its own info header that should always be visible (no quote toggle)
    if self.configuration.features then
      if self.hide_highlighted_text == nil and not self.simple_view then
        local highlight_text = self.original_highlighted_text or ""
        local threshold = self.configuration.features.long_highlight_threshold or 280
        self.hide_highlighted_text = self.configuration.features.hide_highlighted_text or
          (self.configuration.features.hide_long_highlights and string.len(highlight_text) > threshold)
      end
      if self.configuration.features.minimal_buttons then
        self.minimal_buttons = true
      end
      if self.configuration.features.translate_view then
        self.translate_view = true
      end
      if self.configuration.features.translate_hide_quote then
        self.translate_hide_quote = true
      end
      -- Dictionary view: text mode and RTL settings (applies to both compact and full dictionary)
      if self.compact_view or self.dictionary_view then
        -- Check if text mode is forced for all dictionary lookups
        if self.configuration.features.dictionary_text_mode then
          self.render_markdown = false
        end
        -- Set RTL paragraph direction when dictionary language is RTL
        local dict_lang = self.configuration.features.dictionary_language
        if Languages.isRTL(dict_lang) then
          self.para_direction_rtl = true
          self.auto_para_direction = false  -- Override auto-detection with explicit RTL
          -- Default to text mode for RTL dictionary if setting enabled (and not already forced)
          if not self.configuration.features.dictionary_text_mode and
             self.configuration.features.rtl_dictionary_text_mode ~= false then
            self.render_markdown = false
          end
        end
      end
      -- Translate view: RTL text mode setting
      if self.translate_view then
        local trans_lang = self.configuration.features.translation_language
        if Languages.isRTL(trans_lang) then
          self.para_direction_rtl = true
          self.auto_para_direction = false  -- Override auto-detection with explicit RTL
          -- Default to text mode for RTL translation if setting enabled
          if self.configuration.features.rtl_translate_text_mode ~= false then
            self.render_markdown = false
          end
        end
      end
      -- Standard chat view: auto-detect RTL in AI response if setting enabled
      -- (compact_view and translate_view have their own RTL handling via language settings)
      if not self.compact_view and not self.dictionary_view and not self.translate_view and not self.simple_view then
        if self.configuration.features.rtl_chat_text_mode ~= false then
          local latest_response = getLatestResponse(self._message_history or self.original_history)
          if hasDominantRTL(latest_response) then
            self.para_direction_rtl = true
            self.auto_para_direction = false
            self.render_markdown = false
          end
        end
      end
      -- Simple view (caches/summaries): auto-detect RTL in content
      -- Uses sampling (first 10KB) for performance on large cached content
      if self.simple_view and self.text then
        if self.configuration.features.rtl_chat_text_mode ~= false then
          if hasDominantRTL(self.text, 10000) then
            self.para_direction_rtl = true
            self.auto_para_direction = false
            self.render_markdown = false
          end
        end
      end
    end
end
