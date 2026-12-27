local logger = require("logger")

return function(prompt, config, message_data, ui, context)
    -- Context extraction: auto-extract lightweight data when a document is open
    -- Lightweight data (progress, highlights, annotations, stats) is always available
    -- Book text extraction requires use_book_text flag (slow/expensive)
    if ui and ui.document then
        local extraction_success, ContextExtractor = pcall(require, "koassistant_context_extractor")
        if extraction_success and ContextExtractor then
            local extractor = ContextExtractor:new(ui, {
                -- Extraction limits
                enable_book_text_extraction = config.features and config.features.enable_book_text_extraction,
                max_book_text_chars = prompt and prompt.max_book_text_chars or (config.features and config.features.max_book_text_chars),
                max_pdf_pages = config.features and config.features.max_pdf_pages,
                -- Privacy settings
                provider = config.features and config.features.provider,
                trusted_providers = config.features and config.features.trusted_providers,
                enable_highlights_sharing = config.features and config.features.enable_highlights_sharing,
                enable_annotations_sharing = config.features and config.features.enable_annotations_sharing,
                enable_progress_sharing = config.features and config.features.enable_progress_sharing,
                enable_stats_sharing = config.features and config.features.enable_stats_sharing,
                enable_notebook_sharing = config.features and config.features.enable_notebook_sharing,
            })
            logger.info("KOAssistant: Extractor settings - enable_book_text_extraction=",
                       config.features and config.features.enable_book_text_extraction and "true" or "false/nil")
            if extractor:isAvailable() then
                logger.info("KOAssistant: Context extraction starting for action:", prompt and prompt.id or "unknown")
                logger.info("KOAssistant: use_book_text=", prompt and prompt.use_book_text and "true" or "false")
                local extracted = extractor:extractForAction(prompt or {})
                -- Merge extracted data into message_data
                for key, value in pairs(extracted) do
                    message_data[key] = value
                    logger.info("KOAssistant: Extracted data key=", key, "value_len=", type(value) == "string" and #value or "non-string")
                end
                logger.info("KOAssistant: Context extraction complete")

                -- Compute flow fingerprint for cache staleness detection
                message_data.flow_visible_pages = ContextExtractor.getFlowFingerprint(ui.document)

                -- Truncation metadata (book_text_truncated, full_document_truncated, coverage_*)
                -- is stored in message_data via extraction merge above.
                -- Warning dialog fires later in the pre-send check chain.
            end
        else
            logger.warn("KOAssistant: Failed to load context extractor:", ContextExtractor)
        end
    end
    -- Note: Notebook extraction is now handled by ContextExtractor:extractForAction()

    -- Full-document or update-to-100%: override progress to 100% so cache is stored at 1.0
    -- and extraction covers the entire document
    if config.features and (config.features._full_document_xray or config.features._update_to_full_progress or config.features._complete_analysis)
            and ui and ui.document then
        message_data.progress_decimal = "1.0"
        message_data.reading_progress = "100%"
        message_data.progress_page = ui.document.info and ui.document.info.number_of_pages
    end
end
