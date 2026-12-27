return function(highlight, _)
    highlight.explain = {
        id = "explain",
        text = _("Explain"),
        description = _("Explains the selected passage clearly, matching the tone of the source material."),
        context = "highlight",
        template = "explain",
        in_highlight_menu = 3,  -- Default in highlight menu
        -- Uses global behavior variant (full/minimal)
        api_params = {
            temperature = 0.5,  -- More focused for explanations
            max_tokens = 2048,
        },
        include_book_context = true,
        builtin = true,
    }
    highlight.eli5 = {
        id = "eli5",
        enable_web_search = false,
        reasoning_config = "off",  -- Simplification doesn't benefit from reasoning
        text = _("ELI5"),
        description = _("Simplifies the passage into everyday language using analogies and concrete examples, without sacrificing accuracy."),
        context = "highlight",
        template = "eli5",
        -- Uses global behavior variant
        api_params = {
            temperature = 0.6,
            max_tokens = 2048,
        },
        include_book_context = true,
        builtin = true,
        in_highlight_menu = 4,    -- Appears in Highlight menu
    }
    highlight.summarize = {
        id = "summarize",
        enable_web_search = false,
        doi_web_override = true,
        reasoning_config = "off",  -- Condensation doesn't benefit from reasoning
        text = _("Summarize"),
        description = _("Condenses the selected passage to its essential points, keeping what matters and trimming the rest."),
        context = "highlight",
        template = "summarize",
        -- Uses global behavior variant
        api_params = {
            temperature = 0.4,  -- More deterministic for summaries
            max_tokens = 2048,
        },
        include_book_context = true,
        in_highlight_menu = 6,
        builtin = true,
    }
    highlight.elaborate = {
        id = "elaborate",
        enable_web_search = false,
        text = _("Elaborate"),
        description = _("Expands on the passage by unpacking concepts, adding context, and exploring implications."),
        context = "highlight",
        template = "elaborate",
        -- Uses global behavior variant
        api_params = {
            temperature = 0.7,  -- Balanced for expansive but coherent elaboration
            max_tokens = 2048,
        },
        include_book_context = true,
        in_highlight_menu = 5,
        builtin = true,
    }
    highlight.connect = {
        id = "connect",
        text = _("Connect"),
        description = _("Finds connections between the passage and broader themes, other works, thinkers, and intellectual traditions."),
        context = "highlight",
        prompt = [[Draw connections from this passage:

{highlighted_text}

Explore how it relates to:
- Other themes or ideas in this work
- Other books, thinkers, or intellectual traditions
- Broader historical or cultural context

Surface connections that enrich understanding, not tangential trivia. {conciseness_nudge} {hallucination_nudge}]],
        include_book_context = true,
        api_params = {
            temperature = 0.7,
            max_tokens = 2048,
        },
        in_highlight_menu = 7,
        builtin = true,
    }
    highlight.connect_with_notes = {
        id = "connect_with_notes",
        enable_web_search = false,
        text = _("Connect (With Notes)"),
        description = _("Connects the passage to your own highlights and notebook entries, revealing patterns and echoes in your reading. Requires annotations and notebook sharing to be enabled."),
        context = "highlight",
        behavior_variant = "reader_assistant",
        include_book_context = true,
        requires = {"highlights"},      -- Block if no highlight-type data can reach the prompt
        -- Context extraction flags
        use_highlights = true,
        use_annotations = true,
        use_notebook = true,
        prompt = [[I just highlighted this passage:

"{highlighted_text}"

{annotations_section}

{notebook_section}

Connect this to my prior highlights, annotations, and notebook entries. Note echoes, patterns, and anything new this passage adds. If I have no prior notes, briefly reflect on what's worth noting.

{conciseness_nudge}]],
        skip_domain = true,
        api_params = {
            temperature = 0.6,
            max_tokens = 4096,
        },
        builtin = true,
    }
end
