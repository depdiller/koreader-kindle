local Device = require("device")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local artifactButtons = require("koassistant.viewer.artifacts")
local simpleActions = require("koassistant.viewer.simple_actions")

return function(self, ChatGPTViewer)
    -- Simple view buttons - read-only viewer for cached analyses
    -- Row 1: Copy, [Artifacts], Export, ⇱ (top), ⇲ (bottom)
    -- Row 2: MD/Text, Info, [Update/Regenerate/Open Doc], [Delete], Close
    -- Notebook mode replaces Row 2 middle with: Open in Reader, Edit
    local simple_view_row1 = {
      {
        text = _("Copy"),
        id = "copy_cache",
        callback = function()
          local copy_text
          if self.cache_metadata then
            -- Include metadata header like file export
            -- Use _cache_content (original text without info header) to avoid duplicating metadata
            local Export = require("koassistant_export")
            copy_text = Export.formatCacheContent(self._cache_content or self.text, self.cache_metadata, "markdown")
          else
            copy_text = self.text
          end
          Device.input.setClipboardText(copy_text)
          UIManager:show(Notification:new{
            text = _("Copied to clipboard"),
            timeout = 2,
          })
        end,
        hold_callback = self.default_hold_callback,
      },
    }
    artifactButtons(self, simple_view_row1, ChatGPTViewer)
    -- Export button (if cache_metadata or on_export callback is provided)
    if self.cache_metadata or self.on_export then
      table.insert(simple_view_row1, {
        text = _("Export"),
        id = "export_cache",
        callback = function()
          if self.on_export then
            self.on_export()
          else
            self:exportCacheContent()
          end
        end,
        hold_callback = self.default_hold_callback,
      })
    end

    -- Navigation buttons
    table.insert(simple_view_row1, {
      text = "⇱",
      id = "top",
      callback = function()
        if self.render_markdown then
          local htmlbox = self.scroll_text_w.htmlbox_widget
          if htmlbox then
            if htmlbox.page_number == 1 then
              return
            end
            self.scroll_text_w:scrollToRatio(0)
          end
        else
          self.scroll_text_w:scrollToTop()
        end
      end,
      hold_callback = self.default_hold_callback,
    })
    table.insert(simple_view_row1, {
      text = "⇲",
      id = "bottom",
      callback = function()
        if self.render_markdown then
          self.scroll_text_w:scrollToRatio(1)
        else
          self.scroll_text_w:scrollToBottom()
        end
      end,
      hold_callback = self.default_hold_callback,
    })
    return { simple_view_row1, simpleActions(self) }
end
