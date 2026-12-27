local NetworkMgr = require("ui/network/manager")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local showChatGPTDialog = Dialogs.showChatGPTDialog

return function(AskGPT, configuration)
  -- Event handlers for gesture-triggered actions
  function AskGPT:onKOAssistantChatHistory()
    -- Use the same implementation as the settings menu
    self:showChatHistory()
    return true
  end

  function AskGPT:onKOAssistantContinueLast()
    local ChatHistoryManager = require("koassistant_chat_history_manager")
    local ChatHistoryDialog = require("koassistant_chat_history_dialog")

    -- Get the most recently saved chat across all documents
    local most_recent_chat, document_path = ChatHistoryManager:getMostRecentChat()

    if not most_recent_chat then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = _("No saved chats found")
      })
      return true
    end

    logger.info("Continue last saved chat: found chat ID " .. (most_recent_chat.id or "nil") ..
                " for document: " .. (document_path or "nil"))

    -- Continue the most recent chat
    local chat_history_manager = ChatHistoryManager:new()
    ChatHistoryDialog:continueChat(self.ui, document_path, most_recent_chat, chat_history_manager, configuration)
    return true
  end

  function AskGPT:onKOAssistantContinueLastOpened()
    local ChatHistoryManager = require("koassistant_chat_history_manager")
    local ChatHistoryDialog = require("koassistant_chat_history_dialog")

    -- Get the last opened chat (regardless of when it was last saved)
    local chat_history_manager = ChatHistoryManager:new()
    local last_opened_chat, document_path = chat_history_manager:getLastOpenedChat()

    if not last_opened_chat then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = _("No previously opened chat found")
      })
      return true
    end

    logger.info("Continue last opened chat: found chat ID " .. (last_opened_chat.id or "nil") ..
                " for document: " .. (document_path or "nil"))

    -- Continue the last opened chat
    ChatHistoryDialog:continueChat(self.ui, document_path, last_opened_chat, chat_history_manager, configuration)
    return true
  end

  function AskGPT:onKOAssistantGeneralChat()
    if not configuration then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = _("Configuration not found. Please set up configuration.lua first.")
      })
      return true
    end

    -- Close any existing input dialog to prevent stacking
    if self.current_input_dialog then
      UIManager:close(self.current_input_dialog)
      self.current_input_dialog = nil
    end

    NetworkMgr:runWhenOnline(function()
      self:ensureInitialized()
      -- Make sure we're using the latest configuration
      self:updateConfigFromSettings()

      -- Set context flag on the original configuration (no copy needed)
      -- This ensures settings changes are immediately visible
      configuration.features = configuration.features or {}
      -- Clear other context flags and book metadata
      configuration.features.is_general_context = true
      configuration.features.is_book_context = nil
      configuration.features.is_multi_book_context = nil
      configuration.features.book_metadata = nil
      configuration.features.books_info = nil

      -- Show dialog with general context
      showChatGPTDialog(self.ui, nil, configuration, nil, self)
    end)
    return true
  end

  function AskGPT:onKOAssistantBookChat()
    -- Check if we have a document open
    if not self.ui or not self.ui.document then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = _("Please open a book first")
      })
      return true
    end

    -- Get book metadata from KOReader's merged props (includes user edits from Book Info dialog)
    local doc_props = self.ui.doc_props or {}
    local title = doc_props.display_title or doc_props.title or "Unknown"
    local authors = doc_props.authors or ""

    -- Call the existing function that handles file browser context properly
    self:showKOAssistantDialogForFile(self.ui.document.file, title, authors, doc_props)
    return true
  end
end
