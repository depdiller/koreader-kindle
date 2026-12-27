local Languages = require("koassistant_languages")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local function quickChoices(self, buttons, selected_index)
  local quick_choices = buttons
  if #buttons > 5 then
    quick_choices = { buttons[1], buttons[2], buttons[3], buttons[4] }
    if selected_index and selected_index > 4 then quick_choices[4] = buttons[selected_index] end
    local more_choices = {}
    local shown = {}
    for _, button in ipairs(quick_choices) do shown[button] = true end
    for _, button in ipairs(buttons) do
      if not shown[button] then more_choices[#more_choices + 1] = button end
    end
    quick_choices[5] = {
      id = "more_languages",
      text = _("More languages…"),
      opens_submenu = true,
      callback = function(anchor, parent)
        self:showAdaptiveSubmenu(anchor, _("More languages"), more_choices, parent, 3)
      end,
    }
  end
  return quick_choices
end

return function(ChatGPTViewer)
  function ChatGPTViewer:getResponseLanguage()
    local features = self.configuration.features or {}
    if self:isDefinitionView() then return features.dictionary_language end
    return features.response_language
  end

  function ChatGPTViewer:getResponseLanguageLabel()
    local language = self:getResponseLanguage()
    if language and language ~= "" then return Languages.getDisplay(language) end
    return self:isDefinitionView() and _("Follow lookup") or _("Follow input")
  end

  local function confirm(self, config, action, regenerate, definition, features, language, label)
    local question
    if language then
      question = T(regenerate and _("Regenerate in %1?") or _("Use %1 for the next reply?"), label)
    elseif regenerate then
      question = definition and _("Regenerate in the language of the lookup?")
          or _("Regenerate in the language of the question or selection?")
    else
      question = _("Follow the language of your question or selection?")
    end
    local ConfirmBox = require("ui/widget/confirmbox")
    self:showOwnedMenu(ConfirmBox:new{
      text = question,
      ok_text = regenerate and _("Regenerate") or _("Use"),
      ok_callback = function()
        if not regenerate then
          config.features = features
          features.response_language = language
          if not self._show_sent_book_text then
            self._titlebar:setSubTitle(self:getResponseLanguageLabel())
          end
          return
        end
        local key = definition and "dictionary_language" or "response_language"
        self:rerunAction(action, function(request) request[key] = language end)
      end,
    })
  end

  function ChatGPTViewer:showResponseLanguage()
    if self._reply_pending then return end
    local config = self.configuration
    local action = config._rerun_action
    local regenerate = action and self.title ~= _("Chat")
    local definition = self:isDefinitionView()
    local plugin = config._rerun_plugin or self._plugin
    local features = config.features or {}
    local langs = plugin and plugin.getCombinedLanguages and plugin:getCombinedLanguages()
        or features.interaction_languages or {}
    if #langs == 0 then
      local SystemPrompts = require("prompts/system_prompts")
      local primary = SystemPrompts.parseUserLanguages(features.interaction_languages or features.user_languages,
        features.primary_language)
      langs = { primary }
    end
    local current = self:getResponseLanguage()
    if current == "" then current = nil end
    local buttons, seen = {}, {}
    local selected_index

    local function addLanguage(id, label, language)
      local selected = current == language
      if selected then selected_index = #buttons + 1 end
      buttons[#buttons + 1] = {
        id = id,
        text = (selected and "✓  " or "") .. label,
        callback = function()
          if selected then return end
          confirm(self, config, action, regenerate, definition, features, language, label)
        end,
      }
    end

    addLanguage("language_auto", definition and _("Follow lookup language") or _("Follow question or selection"))
    local function addExplicitLanguage(language)
      if not seen[language] then
        addLanguage("language_" .. language, Languages.getDisplay(language), language)
        seen[language] = true
      end
    end
    for _, language in ipairs(langs) do addExplicitLanguage(language) end
    if current then addExplicitLanguage(current) end

    local title = regenerate and _("Answer language") or _("Language for next reply")
    local quick_choices = quickChoices(self, buttons, selected_index)
    self:showShortMenu(self._titlebar.left_button.dimen, title, quick_choices, true)
  end
end
