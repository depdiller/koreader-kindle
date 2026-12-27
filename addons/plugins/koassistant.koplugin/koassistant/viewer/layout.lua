local Commands = require("koassistant_ui.viewer_commands")
local Header = require("koassistant_ui.viewer_header")
local Toolbar = require("koassistant_ui.viewer_toolbar")
local ViewerActions = require("koassistant_ui.viewer_actions")
local _ = require("koassistant_gettext")
local buildFrame = require("koassistant.viewer.frame")
local dictionaryButtons = require("koassistant.viewer.dictionary")
local displayOptions = require("koassistant.viewer.display")
local prepare = require("koassistant.viewer.geometry")
local showContentPicker = require("koassistant.viewer.picker").content
local simpleButtons = require("koassistant.viewer.simple")

return function(ChatGPTViewer, plugin_dir)
  function ChatGPTViewer:init()
    prepare(self)
    local action = self.configuration._rerun_action
    local features = self.configuration.features or {}
    self._language_control = (action or self.title == _("Chat"))
        and not (self.translate_view or features.translate_view or self.simple_view)
    local explain = self:isExplainResult()
    local definition_result = action and action.id == "quick_define"
        and (self:isDefinitionView() or features.minimal_buttons)
    local reading_result = explain or definition_result
    local selection = self.original_highlighted_text
    local titlebar = Header(self, reading_result, selection, self._language_control and plugin_dir or "")
    self._titlebar = titlebar

    -- Scroll buttons stay always enabled - simpler and more reliable than
    -- tracking state across widget recreation (MD/Text mode toggle).
    -- No-op callback kept for compatibility with ScrollTextWidget.
    self._buttons_scroll_callback = function() end

    local chat_toolbar, chat_actions = ViewerActions.chat(self, showContentPicker)
    local navigation = Commands.chat(self, chat_toolbar, chat_actions, selection, explain)
    displayOptions(self)
    local dictionary_actions, dictionary_buttons = dictionaryButtons(self)
    local simple_view_buttons = simpleButtons(self, ChatGPTViewer)
    local more = Commands.dictionary(self, chat_toolbar, dictionary_actions, dictionary_buttons, definition_result)
    Toolbar(self, chat_toolbar, dictionary_buttons, simple_view_buttons, more, navigation, explain)

    local current = self.configuration and self.configuration.features
    if ViewerActions.autosaves(current) then
      local save_button = self.button_table:getButtonById("save_chat")
      if save_button then
        save_button:disable()
      end
    end
    buildFrame(self, titlebar, explain, current, navigation)
  end
end
