return function(Actions, _)
    -- Built-in actions for multi-book context
    Actions.multi_book = {
        compare_books = {
            id = "compare_books",
            text = _("Compare"),
            description = _("Compares the selected works, focusing on meaningful contrasts: different approaches, unique strengths, and which readers would prefer which."),
            context = "multi_book",
            template = "compare_books",
            api_params = {
                temperature = 0.6,
                max_tokens = 4096,  -- Comparisons can be lengthy
            },
            builtin = true,
        },
        common_themes = {
            id = "common_themes",
            text = _("Find Common Themes"),
            description = _("Identifies shared themes, intellectual traditions, and deeper patterns across the selected works — beyond surface-level genre labels."),
            context = "multi_book",
            template = "common_themes",
            api_params = {
                temperature = 0.7,
                max_tokens = 4096,
            },
            builtin = true,
        },
        collection_summary = {
            id = "collection_summary",
            text = _("Analyze Collection"),
            description = _("Analyzes what the collection reveals about the reader's interests, perspective, and what might be missing for a more complete picture."),
            context = "multi_book",
            template = "collection_summary",
            api_params = {
                temperature = 0.7,
                max_tokens = 4096,
            },
            builtin = true,
        },
        quick_summaries = {
            id = "quick_summaries",
            reasoning_config = "off",  -- Brief summaries don't benefit from reasoning
            text = _("Quick Summaries"),
            description = _("A brief 2-3 sentence summary of each selected work, focusing on premise and appeal."),
            context = "multi_book",
            template = "quick_summaries",
            api_params = {
                temperature = 0.5,
                max_tokens = 4096,  -- Multiple summaries need space
            },
            builtin = true,
        },
        reading_order = {
            id = "reading_order",
            text = _("Reading Order"),
            description = _("Suggests an optimal reading order based on conceptual dependencies, difficulty progression, and thematic arc."),
            context = "multi_book",
            template = "reading_order",
            api_params = {
                temperature = 0.6,
                max_tokens = 4096,
            },
            builtin = true,
        },
        recommend_books = {
            id = "recommend_books",
            text = _("Recommend"),
            description = _("Recommends 5-8 new works based on the patterns across your selected works — matching the intersection of your interests, not just similarity to one title."),
            context = "multi_book",
            template = "recommend_books",
            api_params = {
                temperature = 0.8,  -- Higher creativity for discovery
                max_tokens = 4096,
            },
            builtin = true,
        },
    }

    -- Built-in actions for general context
    Actions.general = {
        news_update = {
            id = "news_update",
            reasoning_config = "off",  -- News fetching doesn't benefit from reasoning
            text = _("News Update"),
            description = _("Fetches today's top global news stories from Al Jazeera with headlines, summaries, and links. Uses web search."),
            context = "general",
            prompt = [[Get me a brief news update from Al Jazeera's most important stories today.

For each story provide:
- Headline
- 1-2 sentence summary
- Why it matters
- Link to the story on aljazeera.com

Focus on the top 3-5 most significant global news stories. Keep it concise and factual.]],
            enable_web_search = true,  -- Force web search even if global setting is off
            skip_domain = true,  -- News doesn't need domain context
            api_params = {
                temperature = 0.3,  -- Low temp for factual reporting
                max_tokens = 4096,
            },
            builtin = true,
            in_gesture_menu = true,  -- Available in gesture menu by default
        },
    }
end
