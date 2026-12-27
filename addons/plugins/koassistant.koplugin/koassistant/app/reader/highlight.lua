local Device = require("device")
local NetworkMgr = require("ui/network/manager")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local Request = require("koassistant_request")
local ActionService = require("action_service")

return function(AskGPT)
  -- Register quick actions for highlight menu
  -- Called during init to add user-configured actions directly to the highlight popup
  function AskGPT:registerHighlightMenuActions()
    if not self.ui or not self.ui.highlight then return end

    -- Check if highlight quick actions are disabled
    local features = self.settings:readSetting("features") or {}
    if features.show_quick_actions_in_highlight == false then
      logger.info("KOAssistant: Highlight quick actions disabled")
      return
    end

    -- Filter out actions requiring open book if no book is open (should always be true in highlight menu)
    local has_open_book = self.ui and self.ui.document ~= nil
    local document_path = has_open_book and self.ui.document.file
    local quick_actions = self.action_service:getHighlightMenuActionObjects(has_open_book, document_path)
    if #quick_actions == 0 then
      logger.info("KOAssistant: No quick actions configured for highlight menu")
      return
    end

    logger.info("KOAssistant: Registering " .. #quick_actions .. " quick actions for highlight menu")

    for i, action in ipairs(quick_actions) do
      -- Use numeric prefix for ordering: KOReader's orderedPairs sorts keys alphabetically
      -- Format: "90_%02d_koassistant_%s" where 90_ comes after KOReader's built-in items (08_-11_)
      local dialog_id = string.format("90_%02d_koassistant_%s", i, action.id)
      local action_id = action.id  -- Capture ID for fresh lookup in callback

      self.ui.highlight:addToHighlightDialog(dialog_id, function(reader_highlight_instance)
        -- Re-fetch action to pick up mid-session override changes (flag toggles, etc.)
        local fresh_action = self.action_service:getAction("highlight", action_id)
        if not fresh_action or not fresh_action.enabled then return nil end
        local cur_features = self.settings:readSetting("features") or {}
        return {
          text = ActionService.getActionDisplayText(fresh_action, cur_features) .. " (KOA)",
          enabled = Device:hasClipboard(),
          callback = function()
            -- Keep the selection tied to its source while networking is pending.
            local ReaderUI = require("apps/reader/readerui")
            local reader = self.ui
            local document = reader and reader.document
            local selected = reader_highlight_instance.selected_text
            if not document or ReaderUI.instance ~= reader or not selected or not selected.text then return end
            local selected_text = selected.text
            local context_mode = cur_features.dictionary_context_mode or "none"
            local available_mode = Request.extractionMode(context_mode)
            local nearby = Dialogs.extractSurroundingContext(
              reader, selected_text, available_mode, cur_features.dictionary_context_chars
            )
            local context = context_mode ~= "none" and nearby or ""

            local selection_data = Request.selectionData(selected)
            -- Close highlight overlay to prevent darkening on saved highlights
            reader_highlight_instance:onClose()

            if fresh_action.local_handler then
              -- Local actions don't need network
              self:updateConfigFromSettings()
              self:executeQuickAction(fresh_action, selected_text, context, selection_data, nearby, available_mode)
            else
              NetworkMgr:runWhenOnline(function()
                if self.ui ~= reader or ReaderUI.instance ~= reader or reader.document ~= document then return end
                self:updateConfigFromSettings()
                -- Pass extracted context and selection data to executeQuickAction
                self:executeQuickAction(fresh_action, selected_text, context, selection_data, nearby, available_mode)
              end)
            end
          end,
        }
      end)
    end
  end
end
