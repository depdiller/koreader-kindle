return function(_, Constants, showMessage)
    -- Text Extraction settings (moved from Advanced)
    return {
        id = "text_extraction",
        type = "submenu",
        text_func = function(plugin)
            local f = plugin.settings:readSetting("features") or {}
            if f.enable_book_text_extraction then
                return _("Text Extraction (enabled)")
            else
                return _("Text Extraction (disabled)")
            end
        end,
        items = {
            {
                id = "enable_book_text_extraction",
                type = "toggle",
                text = _("Allow Text Extraction"),
                path = "features.enable_book_text_extraction",
                default = false,
                help_text = _("When enabled, actions can extract and send book text to the AI. Used by X-Ray, Recap, and actions with text placeholders.\n\nTip: Use Hidden Flows to exclude front matter, appendices, etc. You can also focus actions on a specific section to extract only a chapter or part."),
                on_change = function(new_value, plugin)
                    if new_value then
                        -- Unlock QS panel toggle after first manual enable
                        local f = plugin.settings:readSetting("features") or {}
                        if not f._text_extraction_acknowledged then
                            f._text_extraction_acknowledged = true
                            plugin.settings:saveSetting("features", f)
                            plugin.settings:flush()
                        end
                        showMessage(_("Text extraction sends actual book content to the AI. This uses tokens (increases API costs) and processing time. Features like X-Ray and Recap use this to analyze your reading progress.\n\nTip: Use Hidden Flows to exclude front matter, appendices, etc. You can also focus actions on a specific section to extract only a chapter or part."))
                    end
                end,
            },
            {
                id = "max_book_text_chars",
                type = "spinner",
                text = _("Max Text Characters"),
                path = "features.max_book_text_chars",
                default = Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS,
                min = 100000,
                max = 10000000,
                step = 100000,
                precision = "%d",
                help_text = _("Maximum characters to extract (100,000-10,000,000). Higher = more context but more tokens. Default: 4,000,000 (~1M tokens). The API will reject requests that exceed the model's context window.\n\nTip: Use Hidden Flows to exclude irrelevant content, or focus on a specific section instead of the full document."),
                depends_on = { id = "enable_book_text_extraction", value = true },
            },
            {
                id = "max_pdf_pages",
                type = "spinner",
                text = _("Max Pages (PDF, DJVU, CBZ…)"),
                path = "features.max_pdf_pages",
                default = Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES,
                min = 100,
                max = 5000,
                step = 100,
                precision = "%d",
                help_text = _("Maximum pages to extract from page-based formats like PDF, DJVU, and CBZ (100-5,000). Higher = more context but slower. Default: 2,000.\n\nTip: Use Hidden Flows to exclude irrelevant pages, or focus on a specific section instead of the full document."),
                depends_on = { id = "enable_book_text_extraction", value = true },
            },
            {
                id = "suppress_truncation_warning",
                type = "toggle",
                text = _("Don't warn about truncated extractions"),
                path = "features.suppress_truncation_warning",
                default = false,
                help_text = _("When unchecked, a blocking warning is shown before sending requests when extracted text was truncated to fit the character limit. Shows coverage percentage so you know how much of the book was included.\n\nCheck this if you don't need the reminder."),
                depends_on = { id = "enable_book_text_extraction", value = true },
            },
            {
                id = "suppress_large_extraction_warning",
                type = "toggle",
                text = _("Don't warn about large extractions"),
                path = "features.suppress_large_extraction_warning",
                default = false,
                help_text = _("When unchecked, a warning is shown before sending requests with large text extractions (over 500K characters / ~125K tokens). Most models have smaller context windows and will reject oversized requests.\n\nCheck this if you know your model's limits and don't need the reminder."),
                depends_on = { id = "enable_book_text_extraction", value = true },
            },
            {
                id = "clear_action_cache",
                type = "action",
                text = _("Clear Action Cache"),
                help_text = _("Clear cached X-Ray and Recap responses for the current book. Use to regenerate from scratch."),
                callback = "clearActionCache",
                depends_on = { id = "enable_book_text_extraction", value = true },
            },
        },
    }
end
