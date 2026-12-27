local NetworkMgr = require("ui/network/manager")
local Dialogs = require("koassistant_dialogs")

return function(AskGPT, configuration, buildBookMetadata, getRawDocProps)
  --- Internal: Execute a book-level action directly (after popup, if any)
  --- @param action table: The action definition
  --- @param action_id string: The action ID
  --- @param opts table|nil: Optional { full_document = true, update_to_full = true }
  function AskGPT:_executeBookLevelActionDirect(action, action_id, opts)
    -- Make sure we're using the latest configuration
    self:updateConfigFromSettings()

    -- Build config with book context
    -- IMPORTANT: Create a proper shallow copy with a NEW features object
    -- to avoid polluting the global configuration.features
    local config_copy = {}
    for k, v in pairs(configuration or {}) do
      config_copy[k] = v
    end
    -- Create NEW features table (don't share reference with global configuration)
    config_copy.features = {}
    for k, v in pairs((configuration or {}).features or {}) do
      config_copy.features[k] = v
    end
    config_copy.features.is_book_context = true  -- Signal book context to getPromptContext()

    -- Full-document X-Ray: propagate transient flag to config for prompt transformation in dialogs
    if opts and opts.full_document then
      config_copy.features._full_document_xray = true
    end
    -- Update to 100%: override progress to 1.0 (same spoiler-free prompt, no schema change)
    if opts and opts.update_to_full then
      config_copy.features._update_to_full_progress = true
    end
    -- Complete analysis: override progress to 1.0 (no spoiler restrictions for Analyze Notes)
    if opts and opts.complete_analysis then
      config_copy.features._complete_analysis = true
    end
    -- Source mode: controls which data {document_context_section} resolves to
    if opts and opts.source_mode then
      config_copy.features._source_mode = opts.source_mode
    end
    -- Section X-Ray: propagate scope and trigger full extraction
    if opts and opts.section_xray then
      config_copy.features._section_xray = opts.section_xray
      config_copy.features._full_document_xray = true  -- Triggers full extraction + 100% progress
    end
    -- Generic section scope: propagate scope for any action type
    if opts and opts.section_scope then
      config_copy.features._section_scope = opts.section_scope
      config_copy.features._full_document_xray = true  -- Triggers full extraction + 100% progress
    end

    -- Get book metadata from KOReader's merged props (includes user edits from Book Info dialog)
    local doc_props = self.ui.doc_props or {}
    local title = doc_props.display_title or doc_props.title or "Unknown"
    local authors = doc_props.authors or ""
    -- Normalize multi-author strings (KOReader stores as newline-separated)
    if authors:find("\n") then
      authors = authors:gsub("\n", ", ")
    end
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    local raw_doc_props = getRawDocProps(doc_file) or doc_props
    config_copy.features.book_metadata = buildBookMetadata(title, authors, doc_file, raw_doc_props,
        self.ui and self.ui.document, self.ui and self.ui.doc_settings)

    -- Build book context string for display at top of chat viewer
    local book_context = string.format("Title: %s.", title)
    if authors ~= "" then
      book_context = book_context .. string.format(" Author: %s.", authors)
    end
    if doc_props.language then
      book_context = book_context .. string.format(" Language: %s.", doc_props.language)
    end
    config_copy.features.book_context = book_context
    -- Signal that highlighted_text is synthetic book metadata, not user-selected text
    -- (used by handlePredefinedPrompt to skip source_highlight for chat naming)
    config_copy.features._is_book_level_action = true

    -- Execute the action with book context as highlighted text
    NetworkMgr:runWhenOnline(function()
      Dialogs.executeDirectAction(
        self.ui,
        action,
        book_context,
        config_copy,
        self
      )
    end)
  end
end
