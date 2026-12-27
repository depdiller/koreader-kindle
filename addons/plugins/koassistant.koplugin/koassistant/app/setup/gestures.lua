local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")

return function(AskGPT)
  -- Step 3: Emoji display test
  function AskGPT:showSetupStep3EmojiTest(next_step)
    local ConfirmBox = require("ui/widget/confirmbox")
    local text = _("EMOJI DISPLAY TEST") .. "\n\n" ..
      _("Do these icons display correctly on your device?") .. "\n\n" ..
      "📄 Document  📝 Notes  📓 Notebook\n" ..
      "🔍 Search  🌐 Web  🎭 Behavior\n" ..
      "📜 History  🔖 Bookmark  📖 Book" .. "\n\n" ..
      _("See the README for instructions on how to enable emojis in the KOReader UI.") .. "\n\n" ..
      _("If you see blank boxes or question marks, choose \"No\".")

    local wizard_advancing = false
    UIManager:show(ConfirmBox:new{
      icon = "notice-info",
      text = text,
      ok_text = _("Yes, enable"),
      cancel_text = _("No, skip"),
      ok_callback = function()
        -- Enable all three emoji settings
        local features = self.settings:readSetting("features") or {}
        features.enable_emoji_icons = true
        features.enable_emoji_panel_icons = true
        features.enable_data_access_indicators = true
        self.settings:saveSetting("features", features)
        self.settings:flush()
        self:updateConfigFromSettings()
        wizard_advancing = true
        next_step()
      end,
      cancel_callback = function()
        -- ConfirmBox calls cancel_callback on both "No" tap and dismiss.
        -- Guard against advancing twice.
        if not wizard_advancing then
          wizard_advancing = true
          next_step()
        end
      end,
    })
  end

  -- Step 4: Gesture setup
  function AskGPT:showSetupStep4Gestures(gestures_settings, gestures_available, both_free, next_step)
    local ConfirmBox = require("ui/widget/confirmbox")

    if gestures_available and both_free then
      -- Offer to auto-assign both gestures
      local text = _("GESTURE SETUP") .. "\n\n" ..
        _("KOAssistant has two quick-access panels:") .. "\n\n" ..
        _("Quick Actions — book actions, artifacts, and utilities (reader mode)") .. "\n" ..
        _("Quick Settings — change provider, model, behavior, and more (file browser)") .. "\n\n" ..
        _("Assign both to \"tap bottom right corner\"?") .. "\n\n" ..
        _("You can change these anytime in KOReader Settings (Gear icon) → Taps and Gestures.") .. "\n\n" ..
        _("Requires KOReader restart to take effect.")

      local wizard_advancing = false
      UIManager:show(ConfirmBox:new{
        text = text,
        ok_text = _("Set up"),
        cancel_text = _("No thanks"),
        ok_callback = function()
          self:applyGestureSetup(gestures_settings)
          wizard_advancing = true
          next_step(true) -- true = gestures were set up
        end,
        cancel_callback = function()
          if not wizard_advancing then
            wizard_advancing = true
            next_step()
          end
        end,
      })
    else
      -- Info-only: gesture slots already occupied or gestures.lua not ready
      local text = _("GESTURE TIP") .. "\n\n" ..
        _("KOAssistant has two quick-access panels you can assign to gestures:") .. "\n\n" ..
        _("Quick Actions — book actions, artifacts, and utilities (assign in reader mode)") .. "\n" ..
        _("Quick Settings — change provider, model, behavior, and more (assign in file browser mode)") .. "\n\n" ..
        _("Set them up in KOReader Settings (Gear icon) → Taps and Gestures.")

      UIManager:show(InfoMessage:new{
        text = text,
        dismiss_callback = next_step,
      })
    end
  end

  -- Step 5: Getting started tips
  function AskGPT:showSetupStep5Tips(gestures_applied)
    local text = _("GETTING STARTED") .. "\n\n" ..
      _("Privacy & Data") .. "\n" ..
      _("Some features need document text access. Enable in: Settings → Privacy & Data") .. "\n\n" ..
      _("Actions & Prompts") .. "\n" ..
      _("Create or edit prompts: Settings → Actions & Prompts → Manage Actions (or from Quick Settings panel)")

    if gestures_applied then
      text = text .. "\n\n" ..
        _("Gestures assigned. Please restart KOReader for changes to take effect.")
    end

    text = text .. "\n\n" .. _("Enjoy your reading!")

    UIManager:show(InfoMessage:new{
      text = text,
    })

    -- Mark wizard as completed
    self.settings:saveSetting("setup_wizard_completed", true)
    self.settings:flush()
  end

  -- Apply gesture assignments to gestures.lua
  function AskGPT:applyGestureSetup(gestures_settings)
    -- Ensure sections exist
    if not gestures_settings.data.gesture_reader then
      gestures_settings.data.gesture_reader = {}
    end
    if not gestures_settings.data.gesture_fm then
      gestures_settings.data.gesture_fm = {}
    end

    -- Assign QA to tap bottom right in reader mode
    gestures_settings.data.gesture_reader.tap_right_bottom_corner = {
      koassistant_quick_actions = true,
    }

    -- Assign QS to tap bottom right in file browser mode
    gestures_settings.data.gesture_fm.tap_right_bottom_corner = {
      koassistant_ai_settings = true,
    }

    -- Persist to gestures.lua
    gestures_settings:flush()
  end
end
