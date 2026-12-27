local NetworkMgr = require("ui/network/manager")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local Request = require("koassistant_request")

return function(AskGPT, configuration)
  local dictionaryRequest = require("koassistant.app.reader.dictionary_request")

  local function findBypassAction(self_ref, features)
    -- Get the bypass action from settings (default: dictionary)
    local action_id = features.dictionary_bypass_action or "dictionary"
    local bypass_action = self_ref.action_service:getAction("highlight", action_id)

    -- Also check special actions if not found
    if not bypass_action then
      local Actions = require("prompts/actions")
      if Actions.special and Actions.special[action_id] then
        bypass_action = Actions.special[action_id]
      end
    end

    if not bypass_action then
      -- Fallback to original if action not found
      logger.warn("KOAssistant: Dictionary bypass action not found: " .. action_id .. ", using original dictionary")
      return nil
    end

    -- Check cache requirements before executing
    if bypass_action.requires_xray_cache then
      local ActionCache = require("koassistant_action_cache")
      local file = self_ref.ui and self_ref.ui.document and self_ref.ui.document.file
      if not file or not ActionCache.hasAnyXray(file) then
        logger.info("KOAssistant: Dictionary bypass - action requires X-Ray cache, falling through to dictionary")
        return nil
      end
    end
    return bypass_action
  end


  -- Sync dictionary bypass based on settings
  -- When enabled, word taps go directly to the default dictionary popup action
  -- This overrides ReaderDictionary:onLookupWord to intercept word taps
  function AskGPT:syncDictionaryBypass()
    local features = self.settings:readSetting("features") or {}
    local bypass_enabled = features.dictionary_bypass_enabled

    -- Check if we have access to the reader's dictionary module
    if not self.ui or not self.ui.dictionary then
      logger.warn("KOAssistant: Cannot sync dictionary bypass - reader dictionary not available")
      return
    end

    local dictionary = self.ui.dictionary

    if bypass_enabled then
      -- Store original method if not already stored
      if not dictionary._koassistant_original_onLookupWord then
        dictionary._koassistant_original_onLookupWord = dictionary.onLookupWord
        logger.info("KOAssistant: Storing original ReaderDictionary:onLookupWord")
      end

      local self_ref = self
      local lookup = dictionary._koassistant_original_onLookupWord
      dictionary.onLookupWord = function(dict_self, word, is_sane, boxes, highlight, link, dict_close_callback, lookup_context)
        -- On this KOReader version only book word gestures pass ReaderHighlight
        -- with unsanitized text. Explicit selections use the native method directly.
        if lookup_context or not highlight or highlight ~= self_ref.ui.highlight or is_sane then
          return lookup(dict_self, word, is_sane, boxes, highlight, link, dict_close_callback, lookup_context)
        end

        local bypass_action = findBypassAction(self_ref, features)
        if not bypass_action then
          return lookup(dict_self, word, is_sane, boxes, highlight, link, dict_close_callback, lookup_context)
        end

        -- IMPORTANT: Extract context BEFORE clearing highlight
        -- The highlight object contains the selection state needed for context extraction.
        -- Once cleared, getSelectedWordContext() will return nil.
        -- Always extract regardless of mode, so compact view toggle can enable context later.
        local context_mode = features.dictionary_context_mode or "none"
        local context_chars = features.dictionary_context_chars or 100
        -- Use "sentence" as extraction mode when setting is "none" (for toggle availability)
        local extraction_mode = Request.extractionMode(context_mode)
        local context = Dialogs.extractSurroundingContext(self_ref.ui, word, extraction_mode, context_chars)
        if context and context ~= "" then
          logger.info("KOAssistant BYPASS: Got context (" .. #context .. " chars)")
        else
          logger.info("KOAssistant BYPASS: No context available")
        end

        local selection_data = Request.selectionData(highlight.selected_text)
        local capture = dict_self.captureVocabularyLookup
          and dict_self:captureVocabularyLookup(dict_self:cleanSelection(word, is_sane), highlight)
        local vocabulary_entry = capture and capture.entry

        -- NOW clear the selection highlight (after context and selection_data extraction)
        -- KOReader uses highlight:clear() to remove the selection highlight
        highlight:clear()
        -- Also call the close callback if provided (for additional cleanup)
        if dict_close_callback then
          dict_close_callback()
        end

        -- Execute the default action directly (context already captured above)
        if bypass_action.local_handler then
          -- Local actions don't need network or dictionary-specific config
          self_ref:updateConfigFromSettings()
          Dialogs.executeDirectAction(self_ref.ui, bypass_action, word, configuration, self_ref)
        else
          NetworkMgr:runWhenOnline(function()
            -- Make sure we're using the latest configuration
            self_ref:updateConfigFromSettings()
            local dict_config = dictionaryRequest(configuration, bypass_action, features, selection_data, context, context_mode)
            -- Execute the action
            Dialogs.executeDirectAction(
              self_ref.ui,
              bypass_action,
              word,
              dict_config,
              self_ref, nil, vocabulary_entry
            )
          end)
        end
      end
      logger.info("KOAssistant: Dictionary bypass enabled")
    else
      -- Restore original method
      if dictionary._koassistant_original_onLookupWord then
        dictionary.onLookupWord = dictionary._koassistant_original_onLookupWord
        dictionary._koassistant_original_onLookupWord = nil
        logger.info("KOAssistant: Dictionary bypass disabled, restored original dictionary lookup")
      end
    end
  end
end
