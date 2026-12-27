local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local Request = require("koassistant_request")

return function(AskGPT, configuration)
  -- Highlight Bypass: immediately trigger an action when text is selected
  function AskGPT:syncHighlightBypass()
    if not self.ui or not self.ui.highlight then
      logger.info("KOAssistant: Cannot sync highlight bypass - highlight not available")
      return
    end

    local highlight = self.ui.highlight
    local self_ref = self

    -- Store original if not already stored
    if not highlight._koassistant_original_onShowHighlightMenu then
      highlight._koassistant_original_onShowHighlightMenu = highlight.onShowHighlightMenu
    end

    -- Replace with our interceptor
    highlight.onShowHighlightMenu = function(hl_self, ...)
      local features = self_ref.settings:readSetting("features", {})

      -- Check if bypass is enabled
      if features.highlight_bypass_enabled then
        local action_id = features.highlight_bypass_action or "translate"
        -- Use action_service which handles built-in and custom actions
        local action = self_ref.action_service:getAction("highlight", action_id)
        -- Also check special actions (translate, dictionary)
        if not action then
          local Actions = require("prompts/actions")
          action = Actions.special and Actions.special[action_id]
        end

        if action and hl_self.selected_text and hl_self.selected_text.text then
          -- Check cache requirements before executing
          if action.requires_xray_cache then
            local ActionCache = require("koassistant_action_cache")
            local file = self_ref.ui and self_ref.ui.document and self_ref.ui.document.file
            if not file or not ActionCache.hasAnyXray(file) then
              logger.info("KOAssistant: Highlight bypass - action requires X-Ray cache, falling through to menu")
              return highlight._koassistant_original_onShowHighlightMenu(hl_self, ...)
            end
          end
          logger.info("KOAssistant: Highlight bypass active, executing action: " .. action_id)
          -- Direct highlight actions also consume the reader's action-specific fields.
          local selection = Request.selectionData(hl_self.selected_text, true)
          -- Release the book selection before the action can fail or open a window.
          local nearby, mode
          if Request.nearbyDefaultKey(action) then
            mode = Request.extractionMode(features.dictionary_context_mode)
            nearby = Dialogs.extractSurroundingContext(self_ref.ui, selection.text, mode, features.dictionary_context_chars)
          end
          hl_self:onClose()
          self_ref:executeHighlightBypassAction(action, selection.text, selection, nearby, mode)
          return true
        else
          logger.warn("KOAssistant: Highlight bypass - action not found or no text selected")
        end
      end

      -- Bypass not enabled or action not found - show normal menu
      return highlight._koassistant_original_onShowHighlightMenu(hl_self, ...)
    end

    logger.info("KOAssistant: Highlight bypass synced")
  end

  function AskGPT:executeHighlightBypassAction(action, selected_text, selection, nearby, mode)
    local config_copy = Request.highlightBypass(configuration, selection, nearby, mode)

    -- Block actions when declared requirements are unmet
    if self:_checkRequirements(action) then
      return
    end

    -- Execute the action
    Dialogs.executeDirectAction(
      self.ui,
      action,
      selected_text,
      config_copy,
      self
    )
  end
end
