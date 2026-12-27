local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local Notification = require("ui/widget/notification")
local Device = require("device")
local ActionGrid = require("koassistant_ui.action_grid")
local Languages = require("koassistant_languages")
local T = require("ffi/util").template

return function(ChatGPTViewer, showContentPicker)
  function ChatGPTViewer:getTranslateToolbar()
    local buttons = { {
      icon = "hl.copy",
      id = "copy_chat",
      callback = function()
        local chat_history = self._message_history or self.original_history
        if not chat_history then
          UIManager:show(Notification:new{
            text = _("No translation to copy"),
            timeout = 2,
          })
          return
        end

        local features = self.configuration and self.configuration.features or {}
        local content = features.translate_copy_content or "response"
        if content == "global" then
          content = features.copy_content or "full"
        end
        local style = features.export_style or "markdown"

        local function doCopy(selected_content)
          local Export = require("koassistant_export")
          local book_metadata = features.book_metadata
          local books_info = features.is_multi_book_context and features.books_info or nil
          local data = Export.fromHistory(chat_history, self.original_highlighted_text, book_metadata, books_info)
          local text = Export.format(data, selected_content, style)

          Device.input.setClipboardText(text)
          UIManager:show(Notification:new{
            text = _("Copied"),
            timeout = 2,
          })
        end

        if content == "ask" then
          showContentPicker(self, "copy_chat", _("Copy Content"), true, doCopy)
        else
          doCopy(content)
        end
      end,
      hold_callback = function()
        UIManager:show(Notification:new{ text = _("Copy"), timeout = 2 })
      end,
    } }

    if self:hasBookNoteAnchor() then
      buttons[#buttons + 1] = {
        icon = "hl.note",
        id = "save_to_note",
        callback = function() self:saveToNote() end,
        hold_callback = function()
          UIManager:show(Notification:new{ text = _("Save to Note"), timeout = 2 })
        end,
      }
    end
    local vocabulary = self:getVocabularyAction()
    if vocabulary.enabled then
      buttons[#buttons + 1] = vocabulary
    end
    for _, button in ipairs(buttons) do
      button.height = ActionGrid.buttonHeight()
    end
    return buttons
  end

  function ChatGPTViewer:getTranslationLanguageAction()
    local config = self.configuration
    if not config._rerun_action then return end
    local plugin = config._rerun_plugin
    local languages = plugin and plugin.getCombinedLanguages and plugin:getCombinedLanguages() or {}
    local current = config.features.translation_language
    local choices, seen = {}, {}
    for _i, language in ipairs(languages) do
      if language ~= current and not seen[language] then
        seen[language] = true
        choices[#choices + 1] = {
          text = T(_("Translate to %1"), Languages.getDisplay(language)),
          callback = function()
            self:rerunAction(nil, function(request)
              request.translation_language = language
              request.translation_use_primary = false
            end)
          end,
        }
      end
    end
    local action = ActionGrid.actionOrMenu(choices, {
      text = _("Translate to…"),
      opens_submenu = true,
      callback = function(anchor, parent)
        self:showAdaptiveSubmenu(anchor, _("Translate to"), choices, parent, 3)
      end,
    })
    if action then action.id = "change_language" end
    return action
  end
end
