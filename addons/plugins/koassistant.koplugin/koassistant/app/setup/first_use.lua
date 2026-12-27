local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local Languages = require("koassistant_languages")

return function(AskGPT)
  --[[
    Lazy Initialization
    Deferred initialization that runs on first user interaction (action or settings open).
    This avoids intrusive popups when KOReader starts.
--]]

  -- Ensure plugin is initialized before first use
  -- Call this from action entry points and settings menu
  function AskGPT:ensureInitialized()
    -- Only run once per session
    if self._initialized then
      return
    end
    self._initialized = true

    -- Check migration first (may show dialog if old chats exist)
    self:checkChatMigrationStatus()

    -- Setup wizard: welcome → language → emoji test → gesture setup → tips
    -- Shows once for new users (v2+ storage, not yet completed)
    self:checkSetupWizard()

    -- One-time language prompt for existing users who never configured languages
    self:checkLanguagePrompt()
  end

  -- Check if setup wizard should be shown
  function AskGPT:checkSetupWizard()
    -- Skip if already completed
    if self.settings:readSetting("setup_wizard_completed") then
      return
    end

    -- Only show for v2+ users (skips users mid-migration to avoid dialog collision)
    local storage_version = G_reader_settings:readSetting("chat_storage_version", 1)
    if storage_version < 2 then
      return
    end

    self:showSetupWizard()
  end

  -- One-time language prompt for existing users who completed wizard
  -- but never configured languages, and auto-detect finds non-English.
  function AskGPT:checkLanguagePrompt()
    -- Only show if wizard was completed (this is an existing user, not a new one)
    if not self.settings:readSetting("setup_wizard_completed") then
      return
    end

    local features = self.settings:readSetting("features") or {}

    -- Skip if already has languages configured (new or old format)
    if features.interaction_languages and #features.interaction_languages > 0 then
      return
    end
    if features.user_languages and features.user_languages ~= "" then
      return
    end

    -- Skip if already prompted
    if features._language_prompt_shown then
      return
    end

    -- Auto-detect from KOReader
    local detected = Languages.detectFromKOReader()

    -- Skip if English or unmappable (English users already get correct behavior)
    if not detected or detected == "English" then
      return
    end

    local ConfirmBox = require("ui/widget/confirmbox")
    local detected_display = Languages.getDisplay(detected)

    local text = T(_("KOAssistant detected your language as %1."), detected_display) .. "\n\n" ..
      T(_("Use %1 for AI responses, translations, and dictionary?"), detected_display) .. "\n\n" ..
      _("You can change this anytime in Settings → AI Language Settings.")

    local prompt_advancing = false
    UIManager:show(ConfirmBox:new{
      text = text,
      ok_text = T(_("Use %1"), detected_display),
      cancel_text = _("Keep English"),
      ok_callback = function()
        prompt_advancing = true
        features.interaction_languages = { detected }
        features.user_languages = detected  -- backward compat
        features._language_prompt_shown = true
        self.settings:saveSetting("features", features)
        self.settings:flush()
        self:updateConfigFromSettings()
      end,
      cancel_callback = function()
        if not prompt_advancing then
          prompt_advancing = true
          -- Save English explicitly so auto-detect doesn't override
          features.interaction_languages = { "English" }
          features.user_languages = "English"
          features._language_prompt_shown = true
          self.settings:saveSetting("features", features)
          self.settings:flush()
          self:updateConfigFromSettings()
        end
      end,
    })
  end
end
