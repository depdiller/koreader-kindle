local Dispatcher = require("dispatcher")
local _ = require("koassistant_gettext")
local logger = require("logger")

return function(AskGPT)
  local function registerChatCommands()
    -- Register chat history action
    Dispatcher:registerAction("koassistant_chat_history", {
      category = "none",
      event = "KOAssistantChatHistory",
      title = _("KOAssistant: Chat History"),
      general = true
    })

    -- Register continue last saved chat action
    Dispatcher:registerAction("koassistant_continue_last", {
      category = "none",
      event = "KOAssistantContinueLast",
      title = _("KOAssistant: Continue Last Saved Chat"),
      general = true,
    })

    -- Register continue last opened chat action
    Dispatcher:registerAction("koassistant_continue_last_opened", {
      category = "none",
      event = "KOAssistantContinueLastOpened",
      title = _("KOAssistant: Continue Last Chat"),
      general = true,
      separator = true
    })

    -- Register KOAssistant settings action
    Dispatcher:registerAction("koassistant_settings", {
      category = "none",
      event = "KOAssistantSettings",
      title = _("KOAssistant: Settings"),
      general = true
    })

    -- Register general context chat action
    Dispatcher:registerAction("koassistant_general_chat", {
      category = "none",
      event = "KOAssistantGeneralChat",
      title = _("KOAssistant: General Chat/Action"),
      general = true
    })

    -- Register book context chat action (requires open book)
    Dispatcher:registerAction("koassistant_book_chat", {
      category = "none",
      event = "KOAssistantBookChat",
      title = _("KOAssistant: Book Chat/Action"),
      general = false,  -- Requires open book
      reader = true,
    })
  end

  local function registerQuickCommands()
    Dispatcher:registerAction("koassistant_ai_settings", {
      category = "none",
      event = "KOAssistantAISettings",
      title = _("KOAssistant: Quick Settings"),
      general = true,
    })

    Dispatcher:registerAction("koassistant_quick_actions", {
      category = "none",
      event = "KOAssistantQuickActions",
      title = _("KOAssistant: Quick Actions"),
      general = false,
      reader = true,
      separator = true
    })

    Dispatcher:registerAction("koassistant_multi_book_actions", {
      category = "none",
      event = "KOAssistantMultiBookActions",
      title = _("KOAssistant: Multi-Book Actions"),
      general = true,
    })

    Dispatcher:registerAction("koassistant_toggle_dictionary_bypass", {
      category = "none",
      event = "KOAssistantToggleDictionaryBypass",
      title = _("KOAssistant: Toggle AI word lookup"),
      general = true,
    })

    Dispatcher:registerAction("koassistant_toggle_highlight_bypass", {
      category = "none",
      event = "KOAssistantToggleHighlightBypass",
      title = _("KOAssistant: Toggle Highlight Bypass"),
      general = true,
      separator = true
    })

    Dispatcher:registerAction("koassistant_translate_page", {
      category = "none",
      event = "KOAssistantTranslatePage",
      title = _("KOAssistant: Translate Page"),
      general = false,
      reader = true,
      separator = true
    })
  end

  function AskGPT:onDispatcherRegisterActions()
    logger.info("KOAssistant: onDispatcherRegisterActions called")

    if not Dispatcher then
      logger.warn("KOAssistant: Dispatcher module not available!")
      return
    end

    registerChatCommands()
    registerQuickCommands()

    -- Register user-configured action gestures (gated by show_in_gesture_menu toggle)
    -- These are toggled per-action in Action Manager → hold action → "Add to Gesture Menu"
    -- Uses ActionService:getGestureActions() to inject defaults from in_gesture_menu flags
    local gesture_features = self.settings:readSetting("features") or {}
    if gesture_features.show_in_gesture_menu ~= false then
      local gesture_actions = {}
      if self.action_service then
        gesture_actions = self.action_service:getGestureActions() or {}
      end

      for action_key, _enabled in pairs(gesture_actions) do
        -- Parse "context:id" format
        local context, action_id = action_key:match("^([^:]+):(.+)$")
        if context and action_id and self.action_service then
          local action = self.action_service:getAction(context, action_id)
          if action then
            local gesture_id = "koassistant_action_" .. context .. "_" .. action_id
            local event_name = "KOAssistantAction_" .. context .. "_" .. action_id

            Dispatcher:registerAction(gesture_id, {
              category = "none",
              event = event_name,
              title = _("KOAssistant: ") .. (action.text or action_id),
              general = (context == "general" or context == "book+general"),
              reader = (context == "book" or context == "book+general"),
            })

            -- Dynamically create handler using closure
            AskGPT["on" .. event_name] = function(self_ref)
              self_ref:executeConfigurableAction(context, action_id)
              return true
            end
            logger.dbg("KOAssistant: Registered action gesture:", gesture_id)
          else
            logger.dbg("KOAssistant: Skipping gesture for missing action:", context, action_id)
          end
        end
      end
    end

    logger.info("KOAssistant: Dispatcher actions registered successfully")
  end
end
