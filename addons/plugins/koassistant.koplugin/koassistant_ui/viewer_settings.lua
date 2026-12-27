local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local ActionGrid = require("koassistant_ui.action_grid")
local SpinWidget = require("ui/widget/spinwidget")

return function(ChatGPTViewer)
  -- Helper to get display name for text alignment
  local function getAlignmentDisplayName(align)
    if align == "justify" then return _("Justified")
    elseif align == "right" then return _("Right (RTL)")
    else return _("Left")
    end
  end

  local function changeAlignment(self, menu)
    local next_alignment = { left = "justify", justify = "right", right = "left" }
    local alignment = next_alignment[self.text_align or "justify"] or "justify"
    self.text_align = alignment
    if self.configuration and self.configuration.features then
      self.configuration.features.text_align = alignment
    end
    if self.settings_callback then
      self.settings_callback("features.text_align", alignment)
    end
    self:refreshMarkdownDisplay()
    UIManager:show(Notification:new{
      text = T(_("Alignment: %1"), getAlignmentDisplayName(alignment)),
      timeout = 2,
    })
    local button = menu:getButtonById("alignment")
    button:setText(_("Alignment") .. ": " .. getAlignmentDisplayName(alignment), button.width)
    UIManager:setDirty(menu, "ui", button.dimen)
  end

  local function translationActions(self, viewer_settings)
    local language = self:getTranslationLanguageAction()
    local translation_actions = language and { language } or {}
    if self.original_highlighted_text and self.original_highlighted_text ~= "" then
      translation_actions[#translation_actions + 1] = {
        text = self.translate_hide_quote and _("Show Original") or _("Hide Original"),
        id = "toggle_quote",
        callback = function() self:toggleTranslateQuoteVisibility() end,
      }
    end
    translation_actions[#translation_actions + 1] = {
      text = self.render_markdown and _("View as plain text") or _("View formatted"),
      id = "toggle_markdown",
      callback = function() self:toggleMarkdown() end,
    }
    translation_actions[#translation_actions + 1] = {
      text = _("Open in Chat"),
      id = "expand_view",
      callback = function() self:expandToFullView() end,
    }
    translation_actions[#translation_actions + 1] = {
      text = _("More settings…"),
      id = "more_settings",
      opens_submenu = true,
      callback = function(anchor, menu)
        self:showAdaptiveSubmenu(anchor, _("View settings"), viewer_settings, menu)
      end,
    }
    return translation_actions
  end

  -- Show viewer settings dialog (font size, text alignment)
  function ChatGPTViewer:showViewerSettings(anchor, parent)
    local trigger = anchor or self._titlebar.left_button.dimen
    local actions = {
      {
        text = _("Font Size") .. ": " .. self.markdown_font_size,
        id = "font_size",
        callback = function()
          self:showFontSizeSpinner()
        end,
      },
      {
        text = _("Alignment") .. ": " .. getAlignmentDisplayName(self.text_align),
        id = "alignment",
        keeps_menu_open = true,
        callback = function(anchor, menu) changeAlignment(self, menu) end,
      },
      {
        text = _("Reset to Defaults"),
        callback = function()
          self:resetViewerSettings()
        end,
      },
      {
        text = _("Show Reasoning"),
        enabled_func = function()
          return self:hasReasoningContent()
        end,
        callback = function()
          self:showReasoningViewer()
        end,
      },
      {
        text = self.show_debug_in_chat and _("Hide Debug") or _("Show Debug"),
        callback = function()
          self:toggleDebugMode()
        end,
      },
    }
    if self.translate_view then actions = translationActions(self, actions) end
    if self._show_sent_book_text and not Device:isTouchDevice() and not self._language_control then
      table.insert(actions, 1, self:getSentBookTextAction())
    end
    local title = _("View settings")
    if parent then
      self:showAdaptiveSubmenu(trigger, title, actions, parent)
      return
    end
    local max_width = math.min(self.frame.dimen.w - 2 * Size.margin.default, Screen:scaleBySize(440))
    local rows, width = ActionGrid.layout(actions, max_width)
    self:showActionsMenu(trigger, rows, width, title, not anchor, nil, nil, not anchor and self._titlebar)
  end

  -- Show font size spinner
  function ChatGPTViewer:showFontSizeSpinner(draft)
    local spin_widget = SpinWidget:new{
      title_text = _("Font Size"),
      value = self.markdown_font_size,
      value_min = 12,
      value_max = 32,
      value_step = 1,
      default_value = 20,
      ok_text = _("Set"),
      callback = function(spin)
        self.markdown_font_size = spin.value

        -- Save to configuration and persist
        if self.configuration.features then
          self.configuration.features.markdown_font_size = spin.value
        end
        if self.settings_callback then
          self.settings_callback("features.markdown_font_size", spin.value)
        end

        -- Refresh display
        self:refreshMarkdownDisplay()

        UIManager:show(Notification:new{
          text = T(_("Font size set to %1"), spin.value),
          timeout = 2,
        })
      end,
    }
    if draft and draft ~= self.markdown_font_size then spin_widget:update(draft) end
    spin_widget._assistant_reopen = function(owner)
      owner:showFontSizeSpinner(spin_widget.value_widget:getValue())
    end
    self:showOwnedMenu(spin_widget)
  end
end
