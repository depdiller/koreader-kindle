local _ = require("koassistant_gettext")
local Languages = require("koassistant_languages")

return function(AskGPT)
  -- Change Dictionary Language gesture handler
  function AskGPT:onKOAssistantChangeDictionaryLanguage()
    local menu_items = self:buildDictionaryLanguageMenu()
    self:showQuickSettingsPopup(_("AI lookup language"), menu_items)
    return true
  end

  -- Build dictionary language menu (for gesture action and AI Quick Settings)
  -- Shows available languages for dictionary response language
  function AskGPT:buildDictionaryLanguageMenu()
    local self_ref = self
    local items = {}

    table.insert(items, {
      text = _("Follow Input"),
      checked_func = function()
        local f = self_ref.settings:readSetting("features") or {}
        return f.dictionary_language == nil or f.dictionary_language == ""
      end,
      radio = true,
      callback = function()
        local f = self_ref.settings:readSetting("features") or {}
        f.dictionary_language = nil
        self_ref.settings:saveSetting("features", f)
        self_ref.settings:flush()
        self_ref:updateConfigFromSettings()
      end,
    })

    -- Option to follow translation language
    table.insert(items, {
      text = _("Follow Translation Language"),
      checked_func = function()
        local f = self_ref.settings:readSetting("features") or {}
        return f.dictionary_language == "__FOLLOW_TRANSLATION__"
      end,
      radio = true,
      callback = function()
        local f = self_ref.settings:readSetting("features") or {}
        f.dictionary_language = "__FOLLOW_TRANSLATION__"
        self_ref.settings:saveSetting("features", f)
        self_ref.settings:flush()
        self_ref:updateConfigFromSettings()
      end,
    })

    -- Option to follow primary language directly
    table.insert(items, {
      text = _("Follow Primary Language"),
      checked_func = function()
        local f = self_ref.settings:readSetting("features") or {}
        return f.dictionary_language == "__FOLLOW_PRIMARY__"
      end,
      radio = true,
      callback = function()
        local f = self_ref.settings:readSetting("features") or {}
        f.dictionary_language = "__FOLLOW_PRIMARY__"
        self_ref.settings:saveSetting("features", f)
        self_ref.settings:flush()
        self_ref:updateConfigFromSettings()
      end,
      separator = true,
    })

    -- Get combined languages (interaction + additional)
    local languages = self:getCombinedLanguages()

    if #languages == 0 then
      languages = {"English", "Spanish", "French", "German", "Chinese", "Japanese", "Korean"}
    end
    -- Add each language as an option
    for _i, lang in ipairs(languages) do
      local lang_copy = lang
      table.insert(items, {
        text = Languages.getDisplay(lang_copy),
        checked_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          return f.dictionary_language == lang_copy
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          f.dictionary_language = lang_copy
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          self_ref:updateConfigFromSettings()
        end,
      })
    end

    return items
  end
end
