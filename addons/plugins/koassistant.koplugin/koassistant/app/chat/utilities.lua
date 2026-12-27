local NetworkMgr = require("ui/network/manager")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local Dialogs = require("koassistant_dialogs")
local Request = require("koassistant_request")
local showChatGPTDialog = Dialogs.showChatGPTDialog

return function(AskGPT, configuration)
  -- Execute a quick action directly without showing intermediate dialog
  -- @param action: The action to execute
  -- @param highlighted_text: The selected text
  -- @param context: Optional surrounding context (for dictionary actions)
  -- @param selection_data: Optional selection position data (for "Save to Note" feature)
  function AskGPT:executeQuickAction(action, highlighted_text, context, selection_data, nearby, nearby_mode)
    if self:_checkRequirements(action) then return end
    local request = Request.quick(configuration, selection_data, context, nearby, nearby_mode)
    Dialogs.executeDirectAction(self.ui, action, highlighted_text, request, self)
  end

  function AskGPT:restoreDefaultPrompts()
    -- Combined reset: custom actions + edits + all menus
    self:resetCustomActions(true)
    self:resetActionEdits(true)
    self:resetActionMenus(true)
    self:resetQaUtilities()
    self:resetQsItems()
    -- Legacy cleanup
    self.settings:delSetting("disabled_prompts")
    self.settings:flush()

    UIManager:show(Notification:new{
      text = _("All action settings restored to defaults"),
      timeout = 2,
    })
  end

  function AskGPT:startGeneralChat()
    -- Same logic as onKOAssistantGeneralChat
    if not configuration then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = _("Configuration not found. Please set up configuration.lua first.")
      })
      return
    end

    -- Close any existing input dialog to prevent stacking
    -- (e.g., when launched from AI Quick Settings while an action dialog is open)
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
  end

  function AskGPT:showChatHistory()
    -- Load the chat history manager
    local ChatHistoryManager = require("koassistant_chat_history_manager")
    local chat_history_manager = ChatHistoryManager:new()

    -- Get the current document path if a document is open
    local document_path = nil
    if self.ui and self.ui.document and self.ui.document.file then
        document_path = self.ui.document.file
    end

    -- Show the chat history browser
    local ChatHistoryDialog = require("koassistant_chat_history_dialog")
    ChatHistoryDialog:showChatHistoryBrowser(
        self.ui,
        document_path,
        chat_history_manager,
        configuration
    )
  end

  function AskGPT:checkForUpdates()
    NetworkMgr:runWhenOnline(function()
      local UpdateChecker = require("koassistant_update_checker")
      UpdateChecker.checkForUpdates(false) -- auto = false (manual check with UI feedback)
    end)
  end

  function AskGPT:showAbout()
    local UpdateChecker = require("koassistant_update_checker")
    UIManager:show(InfoMessage:new{
      text = _("KOAssistant Plugin\nVersion: ") ..
            (UpdateChecker.getCurrentVersion() or "Unknown") ..
            "\nProvides AI assistant capabilities via various API providers." ..
            "\n\nGesture Support:\nAssign gestures in Settings → Gesture Manager",
    })
  end
end
