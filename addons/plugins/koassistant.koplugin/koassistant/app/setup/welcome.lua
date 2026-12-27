local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local LuaSettings = require("luasettings")
local DataStorage = require("datastorage")
local T = require("ffi/util").template
local Languages = require("koassistant_languages")

return function(AskGPT)
  -- Check if a gesture slot is empty (nil or empty table)
  local function _isGestureSlotEmpty(gesture_entry)
    if gesture_entry == nil then
      return true
    end
    if type(gesture_entry) == "table" and next(gesture_entry) == nil then
      return true
    end
    return false
  end

  -- Orchestrate the setup wizard steps
  function AskGPT:showSetupWizard()
    -- Pre-load gesture data for step 3
    local gestures_path = DataStorage:getSettingsDir() .. "/gestures.lua"
    local gestures_settings = LuaSettings:open(gestures_path)
    local gestures_data = gestures_settings.data

    -- Determine gesture slot availability
    local gestures_available = gestures_data and next(gestures_data) ~= nil
    local both_free = false
    if gestures_available then
      local reader_gestures = gestures_data.gesture_reader or {}
      local fm_gestures = gestures_data.gesture_fm or {}
      both_free = _isGestureSlotEmpty(reader_gestures.tap_right_bottom_corner)
        and _isGestureSlotEmpty(fm_gestures.tap_right_bottom_corner)
    end

    -- Chain: Step 1 → Step 2 → Step 3 → Step 4 → Step 5
    self:showSetupStep1Welcome(function()
      self:showSetupStep2Language(function()
        self:showSetupStep3EmojiTest(function()
          self:showSetupStep4Gestures(gestures_settings, gestures_available, both_free, function(gestures_applied)
            self:showSetupStep5Tips(gestures_applied)
          end)
        end)
      end)
    end)
  end

  -- Step 1: Welcome
  function AskGPT:showSetupStep1Welcome(next_step)
    local text = _("Welcome to KOAssistant!") .. "\n\n" ..
      _("Your AI reading assistant is ready. Let's set up a few things. Tap the screen to continue.")

    UIManager:show(InfoMessage:new{
      text = text,
      dismiss_callback = next_step,
    })
  end

  -- Step 2: Language selection
  function AskGPT:showSetupStep2Language(next_step)
    -- Skip if languages already configured (e.g., re-running wizard)
    do
      local f = self.settings:readSetting("features") or {}
      if (f.interaction_languages and #f.interaction_languages > 0)
          or (f.user_languages and f.user_languages ~= "") then
        next_step()
        return
      end
    end

    local ConfirmBox = require("ui/widget/confirmbox")

    -- Auto-detect from KOReader UI language
    local detected = Languages.detectFromKOReader()
    local detected_display = detected and Languages.getDisplay(detected) or nil

    local function saveLanguageAndAdvance(lang_id)
      local features = self.settings:readSetting("features") or {}
      features.interaction_languages = { lang_id }
      features.user_languages = lang_id  -- backward compat
      self.settings:saveSetting("features", features)
      self.settings:flush()
      self:updateConfigFromSettings()
      next_step()
    end

    if detected and detected ~= "English" then
      -- Non-English detected: confirm or let them choose differently
      local text = _("LANGUAGE SETUP") .. "\n\n" ..
        T(_("Your KOReader language is %1."), detected_display) .. "\n" ..
        T(_("Use %1 as your AI language?"), detected_display) .. "\n\n" ..
        _("You can add more languages later in Settings.")

      local wizard_advancing = false
      UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = T(_("Use %1"), detected_display),
        cancel_text = _("Choose different"),
        ok_callback = function()
          wizard_advancing = true
          saveLanguageAndAdvance(detected)
        end,
        cancel_callback = function()
          if not wizard_advancing then
            wizard_advancing = true
            self:showWizardLanguagePicker(next_step)
          end
        end,
      })
    else
      -- English detected or detection failed: confirm or choose different
      local text = _("LANGUAGE SETUP") .. "\n\n" ..
        _("KOAssistant will respond in English by default.") .. "\n" ..
        _("If you prefer a different language, tap \"Choose Language\".") .. "\n\n" ..
        _("You can add more languages later in Settings.")

      local wizard_advancing = false
      UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = _("Keep English"),
        cancel_text = _("Choose language"),
        ok_callback = function()
          wizard_advancing = true
          saveLanguageAndAdvance("English")
        end,
        cancel_callback = function()
          if not wizard_advancing then
            wizard_advancing = true
            self:showWizardLanguagePicker(next_step)
          end
        end,
      })
    end
  end

  -- Helper: Show language picker for wizard
  function AskGPT:showWizardLanguagePicker(next_step)
    -- Build button rows (2 columns) from REGULAR languages
    local buttons = {}
    local row = {}
    local picker_dialog
    for _i, lang in ipairs(Languages.REGULAR) do
      local lang_id = lang.id
      local lang_display = Languages.getDisplay(lang.id)
      table.insert(row, {
        text = lang_display,
        callback = function()
          UIManager:close(picker_dialog)
          -- Save selected language
          local features = self.settings:readSetting("features") or {}
          features.interaction_languages = { lang_id }
          features.user_languages = lang_id  -- backward compat
          self.settings:saveSetting("features", features)
          self.settings:flush()
          self:updateConfigFromSettings()
          next_step()
        end,
      })
      if #row == 2 then
        table.insert(buttons, row)
        row = {}
      end
    end
    if #row > 0 then
      table.insert(buttons, row)
    end

    picker_dialog = ButtonDialog:new{
      title = _("Choose your AI language"),
      buttons = buttons,
    }
    UIManager:show(picker_dialog)
  end
end
