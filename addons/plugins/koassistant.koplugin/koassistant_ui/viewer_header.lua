local Device = require("device")
local Screen = Device.screen
local TitleBar = require("ui/widget/titlebar")
local ActionGrid = require("koassistant_ui.action_grid")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local util = require("util")

local function fitButtons(titlebar, language_control, sent_text_touch, status_padding, directory)
  if language_control or sent_text_touch then
    local button = titlebar.left_button
    if language_control then
      button.image:free()
      button.image.file = directory .. "resources/globe.svg"
    end
    local spare = math.max(0, titlebar:getHeight() - button.height)
    button.padding_top = math.floor(spare / 2)
    button.padding_bottom = spare - button.padding_top
    if sent_text_touch then
      button.padding_right = math.max(status_padding, ActionGrid.target() - button.width - button.padding_left)
      button.horizontal_group:resetLayout()
    end
    button:update()
    button.button:resetLayout()

    local close = titlebar.right_button
    local extra_height = ActionGrid.target() - close:getSize().h
    if sent_text_touch then
      close.padding_left = math.max(status_padding, ActionGrid.target() - close.width - close.padding_right)
      close.horizontal_group:resetLayout()
    end
    if extra_height > 0 or sent_text_touch then
      close.padding_bottom = close.padding_bottom + math.max(0, extra_height)
      close:update()
      close.button:resetLayout()
    end
  end
end

local function sourceStatus(self)
  local history = self._message_history or self.original_history
  local sources = history and history:getBookSourceKinds() or {}
  for _, source in ipairs(self.sent_book_sources or {}) do sources[source.kind] = true end
  self._show_sent_book_text = next(sources) ~= nil
  if self._show_sent_book_text and Device:hasKeys() and not Device:isTouchDevice() then
    self.key_events.ShowSentBookText = { { "Menu" } }
  end
  local subtitle = self._language_control and self:getResponseLanguageLabel()
  if self._show_sent_book_text then
    if sources.book or sources.summary or sources.highlights or sources.annotations then
      subtitle = _("Book text sent")
    elseif sources.page then
      subtitle = _("Sent: page text")
    elseif sources.selection then
      subtitle = sources.nearby and _("Sent: selected and nearby text") or _("Sent: selected text only")
    else
      subtitle = _("Sent: nearby text")
    end
    if Device:isTouchDevice() then subtitle = subtitle .. "  ›" end
  end
  if self.sent_book_sources and not self._show_sent_book_text then
    subtitle = _("No book text sent")
  end
  return subtitle
end

return function(self, reading_result, selection, directory)
  local display_title = self.title
  if reading_result and selection and selection ~= "" then
    display_title = T(_("%1 · %2"), self.title, util.trim(selection:gsub("%s+", " ")))
  end
  local subtitle = sourceStatus(self)
  local sent_text_touch = self._show_sent_book_text and Device:isTouchDevice()
  local status_padding
  if sent_text_touch then
    -- Give the three header actions separate touch targets without shifting the icons.
    local icon_width = Screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE") * TitleBar.left_icon_size_ratio)
    status_padding = math.max(TitleBar.title_h_padding, ActionGrid.target() - icon_width - TitleBar.button_padding)
  end
  local titlebar = TitleBar:new {
    width = self.width,
    title_h_padding = status_padding,
    align = "left",
    with_bottom_line = true,
    title = display_title,
    title_face = self.title_face,
    title_multilines = not reading_result and self.title_multilines,
    title_shrink_font_to_fit = not reading_result and self.title_shrink_font_to_fit,
    close_callback = function() self:onClose() end,
    show_parent = self,
    subtitle = subtitle or nil,
    left_icon = "appbar.settings",
    left_icon_tap_callback = function()
      if self._language_control then
        self:showResponseLanguage()
      else
        self:showViewerSettings()
      end
    end,
  }
  fitButtons(titlebar, self._language_control, sent_text_touch, status_padding, directory)
  return titlebar
end
