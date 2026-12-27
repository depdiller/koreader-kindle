local NetworkMgr = require("ui/network/manager")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local showChatGPTDialog = Dialogs.showChatGPTDialog

return function(AskGPT, configuration, buildBookMetadata, getRawDocProps)
  -- Helper function to count table entries
  local function table_count(t)
      local count = 0
      if t then
          for _ in pairs(t) do
              count = count + 1
          end
      end
      return count
  end


  function AskGPT:showKOAssistantDialogForFile(file, title, authors, book_props)
    -- Normalize multi-author strings (KOReader stores as newline-separated)
    if authors and authors:find("\n") then
      authors = authors:gsub("\n", ", ")
    end
    -- Create book context string (period-separated for clean single-line display)
    local book_context = string.format("Title: %s.", title)
    if authors and authors ~= "" then
      book_context = book_context .. string.format(" Author: %s.", authors)
    end
    if book_props then
      if book_props.series then
        book_context = book_context .. string.format(" Series: %s.", book_props.series)
      end
      if book_props.language then
        book_context = book_context .. string.format(" Language: %s.", book_props.language)
      end
      if book_props.year then
        book_context = book_context .. string.format(" Year: %s.", book_props.year)
      end
    end

    -- Ensure features exists
    configuration.features = configuration.features or {}

    -- Get book context configuration
    local book_context_config = configuration.features.book_context or {
      prompts = {}
    }

    logger.info("Book context has " ..
      (book_context_config.prompts and tostring(table_count(book_context_config.prompts)) or "0") ..
      " prompts defined")

    -- Set context flags on original configuration (no copy needed)
    -- This ensures settings changes are immediately visible
    -- Clear other context flags first
    configuration.features.is_general_context = nil
    configuration.features.is_book_context = true
    configuration.features.is_multi_book_context = nil

    -- Store book metadata for use in prompts
    if book_context and book_context ~= "" then
      configuration.features.book_context = book_context
    end

    -- Store the book metadata for template substitution
    -- Use raw doc_props (from DocSettings) for DOI extraction — includes identifiers field
    local raw_doc_props = getRawDocProps(file) or book_props
    configuration.features.book_metadata = buildBookMetadata(title, authors, file, raw_doc_props,
        self.ui and self.ui.document, self.ui and self.ui.doc_settings)

    NetworkMgr:runWhenOnline(function()
      self:ensureInitialized()
      -- Make sure we're using the latest configuration
      self:updateConfigFromSettings()
      -- Show dialog with book context instead of highlighted text
      -- Pass book_metadata so action input popup can access file path for artifact viewers
      local book_metadata = configuration.features.book_metadata
      showChatGPTDialog(self.ui, book_context, configuration, nil, self, book_metadata)
    end)
  end

  function AskGPT:isDocumentFile(file)
    -- Check if the file is a supported document type
    local DocumentRegistry = require("document/documentregistry")
    return DocumentRegistry:hasProvider(file)
  end
end
