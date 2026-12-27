local NetworkMgr = require("ui/network/manager")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local FileManager = require("apps/filemanager/filemanager")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local showChatGPTDialog = Dialogs.showChatGPTDialog

return function(AskGPT, configuration, buildBookMetadata)
  local selectedBooks = require("koassistant.app.library.selected")

  function AskGPT:compareSelectedBooks(selected_files)
    -- Check if we have selected files
    if not selected_files then
      logger.error("KOAssistant: compareSelectedBooks called with nil selected_files")
      UIManager:show(InfoMessage:new{
        text = _("No files selected for comparison"),
      })
      return
    end

    local books_info = selectedBooks(self, selected_files)
    -- Create comparison prompt
    if #books_info < 2 then
      UIManager:show(InfoMessage:new{
        text = _("Please select at least 2 books to compare"),
      })
      return
    end

    local books_list = {}
    for i, book in ipairs(books_info) do
      if book.authors ~= "" then
        table.insert(books_list, string.format('%d. "%s" by %s', i, book.title, book.authors))
      else
        table.insert(books_list, string.format('%d. "%s"', i, book.title))
      end
    end

    logger.info("KOAssistant: Books list for comparison:")
    for i, book_str in ipairs(books_list) do
      logger.info("  " .. book_str)
    end

    -- Build the book context that will be used by the multi_file_browser prompts
    local prompt_text = string.format("Selected %d books for comparison:\n\n%s",
                                      #books_info,
                                      table.concat(books_list, "\n"))

    logger.info("KOAssistant: Book context for comparison: " .. prompt_text)

    -- Ensure features exists
    configuration.features = configuration.features or {}

    -- Set context flags on original configuration (no copy needed)
    -- This ensures settings changes are immediately visible
    -- Clear other context flags first
    configuration.features.is_general_context = nil
    configuration.features.is_book_context = nil
    configuration.features.is_multi_book_context = true

    -- Store the books list as context
    configuration.features.book_context = prompt_text
    configuration.features.books_info = books_info  -- Store the parsed book info for template substitution

    -- Store metadata for template substitution (using first book's info)
    -- No DOI for multi-book context (no single document to identify)
    if #books_info > 0 then
      configuration.features.book_metadata = buildBookMetadata(
        books_info[1].title, books_info[1].authors)
    end

    NetworkMgr:runWhenOnline(function()
      self:ensureInitialized()
      -- Make sure we're using the latest configuration
      self:updateConfigFromSettings()
      -- Pass the prompt as book context with configuration
      -- Use FileManager.instance as the UI context
      local ui_context = self.ui or FileManager.instance
      showChatGPTDialog(ui_context, prompt_text, configuration, nil, self)
    end)
  end
end
