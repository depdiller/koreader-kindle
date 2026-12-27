return function()
    local Actions = {}

    -- Open Book Flags - Centralized Definition
    -- ============================================================
    -- Actions that use these flags require an open book (reading mode)
    -- and won't appear in file browser context

    -- List of flags that indicate an action needs reading mode data
    Actions.OPEN_BOOK_FLAGS = {
        "use_book_text",
        "use_reading_progress",
        "use_highlights",
        "use_annotations",
        "use_reading_stats",
        "use_notebook",
    }

    -- Mapping from placeholders to the flags they require
    -- Used for automatic flag inference from prompt text
    Actions.PLACEHOLDER_TO_FLAG = {
        -- Reading progress placeholders
        ["{reading_progress}"] = "use_reading_progress",
        ["{progress_decimal}"] = "use_reading_progress",
        ["{time_since_last_read}"] = "use_reading_progress",

        -- Highlights placeholders (just highlighted text, no notes)
        ["{highlights}"] = "use_highlights",
        ["{highlights_section}"] = "use_highlights",

        -- Annotations placeholders (highlights + user notes; degrades to highlights-only)
        ["{annotations}"] = "use_annotations",
        ["{annotations_section}"] = "use_annotations",

        -- Book text placeholders
        ["{book_text}"] = "use_book_text",
        ["{book_text_section}"] = "use_book_text",

        -- Reading stats placeholders
        ["{chapter_title}"] = "use_reading_stats",
        ["{chapters_read}"] = "use_reading_stats",

        -- Notebook placeholders
        ["{notebook}"] = "use_notebook",
        ["{notebook_section}"] = "use_notebook",

        -- Full document placeholders (same gate as book_text)
        ["{full_document}"] = "use_book_text",
        ["{full_document_section}"] = "use_book_text",

        -- Cached content placeholders (double-gated: require use_book_text since content derives from book text)
        ["{xray_cache}"] = "use_xray_cache",
        ["{xray_cache_section}"] = "use_xray_cache",
        ["{analyze_cache}"] = "use_analyze_cache",
        ["{analyze_cache_section}"] = "use_analyze_cache",
        ["{summary_cache}"] = "use_summary_cache",
        ["{summary_cache_section}"] = "use_summary_cache",

        -- Surrounding context placeholder (for highlight actions)
        ["{surrounding_context}"] = "use_surrounding_context",
        ["{surrounding_context_section}"] = "use_surrounding_context",
    }

    -- Flags that require use_book_text to be set (cascading requirement)
    -- These flags derive from book text, so accessing them needs text extraction permission
    Actions.REQUIRES_BOOK_TEXT = {
        "use_xray_cache",
        "use_analyze_cache",
        "use_summary_cache",
    }

    -- Flags that require use_highlights to be set (cascading requirement)
    -- X-Ray cache includes highlight data, so accessing it needs highlight permission
    Actions.REQUIRES_HIGHLIGHTS = {
        "use_xray_cache",  -- X-Ray uses {highlights_section}
    }

    -- Flags that are double-gated (require global consent + explicit per-action checkbox)
    -- These must NEVER be auto-inferred from placeholders - user must tick checkbox
    -- Security model: prevents accidental data exposure when user adds a placeholder
    Actions.DOUBLE_GATED_FLAGS = {
        "use_book_text",      -- gate: enable_book_text_extraction
        "use_highlights",     -- gate: enable_highlights_sharing
        "use_annotations",    -- gate: enable_annotations_sharing (degrades to highlights)
        "use_notebook",       -- gate: enable_notebook_sharing
        -- Document cache flags inherit from use_book_text
        "use_xray_cache",
        "use_analyze_cache",
        "use_summary_cache",
    }

    return Actions
end
