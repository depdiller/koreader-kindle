return {
    book = {
        settings_key = "input_book_actions",
        dismissed_key = "_dismissed_input_book_actions",
        action_context = "book",
        has_open_book = true,
        -- Curated defaults: conversational actions for asking about a book
        default_ids = {"book_info", "xray_simple", "similar_books", "key_arguments",
            "extract_insights", "discussion_questions", "explain_author", "book_reviews"},
    },
    book_filebrowser = {
        settings_key = "input_book_fb_actions",
        dismissed_key = "_dismissed_input_book_fb_actions",
        action_context = "book",
        has_open_book = false,  -- filters out requiresOpenBook actions
        -- Curated defaults: non-open-book actions suitable for file browser context
        default_ids = {"book_info", "similar_books", "related_thinkers", "explain_author", "historical_context", "book_reviews"},
    },
    highlight = {
        settings_key = "input_highlight_actions",
        dismissed_key = "_dismissed_input_highlight_actions",
        action_context = "highlight",
        has_open_book = true,
        -- Curated defaults: core highlight actions without heavy data requirements
        default_ids = {"translate", "explain", "eli5", "elaborate", "summarize",
            "connect", "fact_check", "explain_in_context"},
    },
    xray_chat = {
        settings_key = "input_xray_chat_actions",
        dismissed_key = "_dismissed_input_xray_chat_actions",
        action_context = "highlight",
        has_open_book = true,
        -- Curated defaults: core actions for discussing X-Ray items
        -- Excludes actions needing document text (explain_in_context, thematic_connection)
        -- since X-Ray chat may operate without an open book
        default_ids = {"explain", "elaborate", "eli5", "fact_check", "connect"},
    },
    multi_book = {
        settings_key = "input_multi_book_actions",
        dismissed_key = "_dismissed_input_multi_book_actions",
        action_context = "multi_book",
        has_open_book = false,
        -- All multi-book actions as defaults
        default_ids = {"compare_books", "common_themes", "collection_summary",
            "quick_summaries", "reading_order", "recommend_books"},
    },
}
