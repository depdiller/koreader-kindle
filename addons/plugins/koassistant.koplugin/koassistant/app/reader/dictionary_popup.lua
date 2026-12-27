local NetworkMgr = require("ui/network/manager")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local Request = require("koassistant_request")
local ActionService = require("action_service")

return function(AskGPT, configuration)
  local dictionaryRequest = require("koassistant.app.reader.dictionary_request")

  local function capturePopup(self_ref, word, features, dict_popup, book_selection)
    local capture = dict_popup.vocabulary_lookup_context
    local vocabulary_entry = capture and capture.entry
    local highlight = dict_popup.highlight
    local st = highlight and highlight.selected_text
    local selection_data
    if book_selection and st == book_selection then
      selection_data = Request.selectionData(st)
    end

    -- CRITICAL: Extract context BEFORE closing the popup
    -- The highlight/selection is cleared when the popup closes
    -- Extract context only for reader-originated lookups.
    -- Non-reader lookups (ChatGPT viewer, nested dictionary) have no meaningful
    -- book context to extract — the word came from AI-generated or dictionary text.
    local context = ""
    local context_mode = features.dictionary_context_mode or "none"
    local context_chars = features.dictionary_context_chars or 100
    local extraction_mode = Request.extractionMode(context_mode)

    if selection_data then
      if self_ref.ui and self_ref.ui.highlight and self_ref.ui.highlight.getSelectedWordContext then
        context = Dialogs.extractSurroundingContext(
          self_ref.ui,
          word,
          extraction_mode,
          context_chars
        )
      end

      if context ~= "" then
        logger.info("KOAssistant DICT: Got context (" .. #context .. " chars)")
      else
        logger.info("KOAssistant DICT: No context available (word tap, not selection)")
      end
    end
    return vocabulary_entry, selection_data, context, selection_data and context_mode
  end

  local function run(self_ref, action, features, word, dict_popup, book_selection, reader, document)
    local vocabulary_entry, selection_data, context, mode =
        capturePopup(self_ref, word, features, dict_popup, book_selection)
    if action.local_handler then
      self_ref:updateConfigFromSettings()
      Dialogs.executeDirectAction(self_ref.ui, action, word, configuration, self_ref, nil, vocabulary_entry, dict_popup)
      return
    end
    NetworkMgr:runWhenOnline(function()
      if document then
        local ReaderUI = require("apps/reader/readerui")
        if self_ref.ui ~= reader or ReaderUI.instance ~= reader or reader.document ~= document then return end
      end
      self_ref:updateConfigFromSettings()
      local config = dictionaryRequest(configuration, action, features, selection_data, context, mode)
      Dialogs.executeDirectAction(self_ref.ui, action, word, config, self_ref, nil, vocabulary_entry, dict_popup)
    end)
  end

  -- Add KOAssistant actions to KOReader's native dictionary popup.
  -- This event is fired by KOReader when the dictionary popup is about to display
  function AskGPT:onDictButtonsReady(dict_popup, dict_buttons)
    -- Check if the hook is enabled
    local features = self.settings:readSetting("features") or {}
    if features.enable_dictionary_hook == false then
      return
    end

    -- Skip Wikipedia popups - only show AI buttons in dictionary
    if dict_popup and dict_popup.is_wiki then
      return
    end

    local self_ref = self

    -- Extract the word from the dictionary popup
    local word = dict_popup and dict_popup.word
    if not word or word == "" then
      return
    end

    -- Only lookups from a book selection carry a ReaderHighlight.
    local book_selection = dict_popup.highlight and dict_popup.highlight.selected_text

    -- Get configured actions for dictionary popup
    -- Filter out actions requiring open book if no book is open (should always be true for dictionary)
    local reader = self.ui
    local document = reader and reader.document
    local has_open_book = document ~= nil
    local document_path = document and document.file
    local popup_actions = self.action_service:getDictionaryPopupActionObjects(has_open_book, document_path)
    if #popup_actions == 0 then
      return  -- No actions configured
    end

    -- Helper function to create a button for an action
    local function createActionButton(action)
      local label = ActionService.getActionDisplayText(action, features)
      return {
        id = "koa_dictionary_" .. action.id,
        text = label .. " (KOA)",
        compact_label = label,
        font_bold = true,
        callback = function()
          run(self_ref, action, features, word, dict_popup, book_selection, reader, document)
        end,
      }
    end

    -- Create buttons arranged in rows of 3
    local plugin_rows = {}
    local current_row = {}

    for _i, action in ipairs(popup_actions) do
      table.insert(current_row, createActionButton(action))
      if #current_row == 3 then
        table.insert(plugin_rows, current_row)
        current_row = {}
      end
    end
    -- Add any remaining buttons in a partial row
    if #current_row > 0 then
      table.insert(plugin_rows, current_row)
    end

    -- Insert all rows at position 2 (after the first row of standard buttons)
    -- Insert in reverse order so they appear in correct order
    for i = #plugin_rows, 1, -1 do
      table.insert(dict_buttons, 2, plugin_rows[i])
    end
  end
end
