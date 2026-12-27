return function(AskGPT)
  --- Check if document has saved chats
  --- @param file_path string The document file path
  --- @return boolean has_chats Whether the document has saved chats
  function AskGPT:documentHasChats(file_path)
    local index = G_reader_settings:readSetting("koassistant_chat_index", {})
    return index[file_path] and index[file_path].count and index[file_path].count > 0
  end

  --- Show chat history filtered to a specific book
  --- @param file_path string The document file path
  function AskGPT:showChatHistoryForFile(file_path)
    local ChatHistoryDialog = require("koassistant_chat_history_dialog")
    local ChatHistoryManager = require("koassistant_chat_history_manager")

    local chat_history_manager = ChatHistoryManager:new()
    ChatHistoryDialog:showChatHistoryBrowser(self.ui, file_path, chat_history_manager, self.CONFIG)
  end
end
