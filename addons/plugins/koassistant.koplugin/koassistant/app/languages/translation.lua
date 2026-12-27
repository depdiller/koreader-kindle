local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local Languages = require("koassistant_languages")

return function(AskGPT)
  local function enterCustomLanguage(self_ref)
    local InputDialog = require("ui/widget/inputdialog")
    local f = self_ref.settings:readSetting("features") or {}
    local input_dialog
    input_dialog = InputDialog:new{
      title = _("Custom Translation Language"),
      input = f.translation_language or "",
      input_hint = _("e.g., Spanish, Japanese, French"),
      description = _("Enter the target language for translations."),
      buttons = {
        {
          {
            text = _("Cancel"),
            id = "close",
            callback = function()
              UIManager:close(input_dialog)
            end,
          },
          {
            text = _("Save"),
            is_enter_default = true,
            callback = function()
              local new_lang = input_dialog:getInputText()
              if new_lang and new_lang ~= "" then
                f.translation_language = new_lang
                self_ref.settings:saveSetting("features", f)
                self_ref.settings:flush()
              end
              UIManager:close(input_dialog)
            end,
          },
        },
      },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
  end


  -- Build translation language picker menu
  function AskGPT:buildTranslationLanguageMenu()
    local self_ref = self
    local effective_primary = self:getEffectivePrimaryLanguage() or "English"

    local menu_items = {}

    -- Add "Use Primary" option at top
    table.insert(menu_items, {
      text = T(_("Follow Primary (%1)"), Languages.getDisplay(effective_primary)),
      checked_func = function()
        local f = self_ref.settings:readSetting("features") or {}
        -- Primary is selected when: toggle is on, OR translation_language is sentinel/nil
        -- Prioritize the toggle as the source of truth
        if f.translation_use_primary == true then
          return true
        end
        if f.translation_use_primary == false then
          return false
        end
        -- If toggle never set (nil), check translation_language
        local trans = f.translation_language
        return trans == nil or trans == "" or trans == "__PRIMARY__"
      end,
      radio = true,
      callback = function()
        local f = self_ref.settings:readSetting("features") or {}
        -- Sync BOTH mechanisms
        f.translation_use_primary = true
        f.translation_language = "__PRIMARY__"
        self_ref.settings:saveSetting("features", f)
        self_ref.settings:flush()
        -- Show toast confirmation
        local prim = self_ref:getEffectivePrimaryLanguage() or "English"
        UIManager:show(Notification:new{
          text = T(_("Translate: %1"), Languages.getDisplay(prim)),
          timeout = 1.5,
        })
      end,
    })

    -- Get combined languages (interaction + additional)
    local languages = self:getCombinedLanguages()

    -- Add each language as an option
    for _i, lang in ipairs(languages) do
      local lang_copy = lang  -- Capture for closure
      table.insert(menu_items, {
        text = Languages.getDisplay(lang),
        checked_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          -- Only checked if toggle is OFF and this language is selected
          if f.translation_use_primary == true then
            return false
          end
          return f.translation_language == lang_copy
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          -- Sync BOTH mechanisms
          f.translation_use_primary = false
          f.translation_language = lang_copy
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          -- Show toast confirmation
          UIManager:show(Notification:new{
            text = T(_("Translate: %1"), Languages.getDisplay(lang_copy)),
            timeout = 1.5,
          })
        end,
      })
    end

    -- Add separator before Custom
    if #menu_items > 0 then
      menu_items[#menu_items].separator = true
    end

    -- Add "Custom..." option for entering any language
    table.insert(menu_items, {
      text = _("Custom..."),
      callback = function()
        enterCustomLanguage(self_ref)
      end,
    })

    -- If no languages set, show a helpful message
    if #languages == 0 then
      table.insert(menu_items, 1, {
        text = _("(Set your languages for quick selection)"),
        enabled = false,
      })
    end

    return menu_items
  end
end
