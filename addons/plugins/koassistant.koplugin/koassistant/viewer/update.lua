local Languages = require("koassistant_languages")
local Screen = require("device").screen
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local UIManager = require("ui/uimanager")
local addHtmlBidiAttributes = require("koassistant.viewer.html_direction")
local fixIPABidi = require("koassistant.viewer.direction").fixIPA
local getViewerCSS = require("koassistant.viewer.style")
local handleLinkTap = require("koassistant.viewer.links")
local logger = require("logger")
local renderMarkdown = require("koassistant.viewer.markdown")
local stripMarkdown = require("koassistant.viewer.plain")
local util = require("util")

return function(ChatGPTViewer)
  function ChatGPTViewer:update(new_text, scroll_to_bottom)
    self:_cancelPendingScroll()
    self.text = new_text

    -- Default to true for backward compatibility
    if scroll_to_bottom == nil then
      scroll_to_bottom = true
    end

    if self.render_markdown then
      -- Convert Markdown to HTML and update the ScrollHtmlWidget
      -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
      local html_body, err = renderMarkdown(new_text)
      if err then
        logger.warn("ChatGPTViewer: could not generate HTML", err)
        html_body = "<pre>" .. util.htmlEscape(new_text or "Missing text.") .. "</pre>"
      end
      -- For dictionary popup with RTL language, use "starts with RTL" detection
      local dict_lang = self.configuration and self.configuration.features
          and self.configuration.features.dictionary_language
      local bidi_opts = { use_starts_with_rtl = (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang) }
      html_body = addHtmlBidiAttributes(html_body, bidi_opts)

      -- Recreate the ScrollHtmlWidget with new content
      self.scroll_text_w = ScrollHtmlWidget:new {
        html_body = html_body,
        css = getViewerCSS(self.text_align),
        default_font_size = Screen:scaleBySize(self.markdown_font_size),
        width = self.width - 2 * self.text_padding - 2 * self.text_margin,
        height = self.textw:getSize().h - 2 * self.text_padding - 2 * self.text_margin,
        dialog = self,
        highlight_text_selection = true,
        html_link_tapped_callback = handleLinkTap,
      }

      -- Update the frame container with the new scroll widget
      self.textw:clear()
      self.textw[1] = self.scroll_text_w
    else
      -- For plain text, optionally strip markdown and recreate widget
      local display_text = self._display_override == nil and self.strip_markdown_in_text_mode
          and stripMarkdown(new_text, self.para_direction_rtl) or new_text
      -- Fix BiDi issues for RTL dictionary compact view
      if (self.compact_view or self.dictionary_view) and self.para_direction_rtl then
        display_text = fixIPABidi(display_text)
      end
      self.scroll_text_w = ScrollTextWidget:new {
        text = display_text,
        face = self.text_face,
        fgcolor = self.fgcolor,
        line_height = 0.2,  -- Denser than default 0.3 to match markdown view
        width = self.width - 2 * self.text_padding - 2 * self.text_margin,
        height = self.textw:getSize().h - 2 * self.text_padding - 2 * self.text_margin,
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

      -- Update the frame container with the new scroll widget
      self.textw:clear()
      self.textw[1] = self.scroll_text_w
    end

    if scroll_to_bottom then self:_scheduleScroll(false) end
    UIManager:setDirty(self, function()
      return "ui", self.frame.dimen
    end)
  end

  -- Add method to update the title
  function ChatGPTViewer:setTitle(new_title)
    self.title = new_title
    -- Update the titlebar title - need to find it first
    if self.movable and self.movable.vertical_group then
      local vg = self.movable.vertical_group
      for _idx, widget in ipairs(vg) do
        if widget.title_bar and widget.title_bar.setTitle then
          widget.title_bar:setTitle(new_title)
          UIManager:setDirty(self, function()
            return "ui", widget.title_bar.dimen
          end)
          break
        end
      end
    end
    -- Call update_title_callback if provided
    if self.update_title_callback then
      self.update_title_callback(self)
    end
  end

  function ChatGPTViewer:resetLayout()
    -- Implementation of resetLayout method
  end
end
