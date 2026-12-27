local ChatGPTViewer = require("koassistant_chatgptviewer")
local extractSurroundingContext = require("koassistant.dialogs.surrounding")
local logger = require("logger")

return function(message_data, config, prompt, context, ui, highlightedText, book_metadata, prompt_type_or_action)
    -- Add book info for highlight context when:
    -- 1. include_book_context is enabled for the prompt, OR
    -- 2. The prompt uses template variables that require book info
    -- Try to get from ui.document first, then fall back to passed book_metadata
    if context == "highlight" then
        local should_include_book = prompt.include_book_context

        -- Also include if prompt uses book-related placeholders
        local prompt_text = prompt.prompt
        if not should_include_book and prompt_text then
            should_include_book = prompt_text:find("{title}") or
                                  prompt_text:find("{author}") or
                                  prompt_text:find("{author_clause}")
        end

        if should_include_book then
            -- Try KOReader's merged props first (includes user edits from Book Info dialog)
            if ui and ui.doc_props then
                message_data.book_title = ui.doc_props.display_title or ui.doc_props.title
                local raw_author = ui.doc_props.authors
                if raw_author and raw_author:find("\n") then
                    raw_author = raw_author:gsub("\n", ", ")
                end
                message_data.book_author = raw_author
            end
            -- Fall back to passed book_metadata if not available
            if not message_data.book_title and book_metadata then
                message_data.book_title = book_metadata.title
                message_data.book_author = book_metadata.author
            end
            -- Pass DOI clause from book metadata (for {doi_clause} placeholder)
            if book_metadata and book_metadata.doi_clause then
                message_data.doi_clause = book_metadata.doi_clause
            end
        end

        -- Extract surrounding context for dictionary action if not already provided
        -- Check both string ID and action object ID
        local action_id = type(prompt_type_or_action) == "table" and prompt_type_or_action.id or prompt_type_or_action
        if action_id == "dictionary" and not config.features._no_context_available
                and message_data.dictionary_context_mode ~= "none"
                and (not message_data.context or message_data.context == "") then
            local context_mode = config.features.dictionary_context_mode or "sentence"
            local context_chars = config.features.dictionary_context_chars or 100
            message_data.context = extractSurroundingContext(ui, highlightedText, context_mode, context_chars)
        end

        if action_id == "explain" then
            -- Send the captured excerpt only when it adds text beyond the selection.
            if message_data.dictionary_context_mode ~= "none"
                    and ChatGPTViewer.hasNearbyText(highlightedText, message_data.context) then
                message_data.surrounding_context = message_data.context
            end
        elseif prompt.use_surrounding_context and not config.features._no_context_available then
            if config.features._forced_surrounding_context then
                message_data.surrounding_context = config.features._forced_surrounding_context
            else
                local context_mode = prompt.context_mode or config.features.dictionary_context_mode or "sentence"
                local context_chars = prompt.context_chars or config.features.dictionary_context_chars or 100
                message_data.surrounding_context = extractSurroundingContext(ui, highlightedText, context_mode, context_chars)
            end
        end
    end

    -- For book context, ensure book_metadata is populated
    -- This provides a fallback when config.features.book_metadata isn't set
    if context == "book" or context == "file_browser" then
        if not message_data.book_metadata and ui and ui.doc_props then
            local props = ui.doc_props
            local title = props.display_title or props.title or "Unknown"
            local authors = props.authors or ""
            if authors:find("\n") then
                authors = authors:gsub("\n", ", ")
            end
            message_data.book_metadata = {
                title = title,
                author = authors,
                author_clause = (authors ~= "") and (" by " .. authors) or "",
            }
            logger.info("KOAssistant: book_metadata populated from ui.doc_props for book context")
        end
    end
end
