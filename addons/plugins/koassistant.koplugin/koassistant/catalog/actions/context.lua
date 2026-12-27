return function(highlight, _)
    -- Context-aware highlight actions (use book text extraction)
    highlight.explain_in_context = {
        id = "explain_in_context",
        enable_web_search = false,
        text = _("Explain in Context"),
        description = _("Helps you understand what a passage means — its content, context, and the ideas it builds on. Comprehension-focused. Source selection: full document text, document summary, or AI knowledge. Works well for longer passages or particularly difficult ones that require document context."),
        context = "highlight",
        use_book_text = true,
        use_summary_cache = true,
        include_book_context = true,
        source_selection = true,  -- Show source selection popup
        prompt = [[Explain this passage in context:

"{highlighted_text}"

From "{title}"{author_clause}.{doi_clause}

{document_context_section}

What does this passage mean, what leads up to it, and what key concepts does it assume? Focus on comprehension. {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.5,
            max_tokens = 4096,
        },
        builtin = true,
    }
    highlight.analyze_in_context = {
        id = "analyze_in_context",
        enable_web_search = false,
        text = _("Analyze in Context"),
        description = _("Connects the passage to your own reading — your highlights, annotations, notebook entries, and the threads you've been tracking. Reader-focused. Source selection: full document text, document summary, or AI knowledge."),
        context = "highlight",
        use_book_text = true,
        use_summary_cache = true,
        use_highlights = true,           -- Annotations imply highlights
        use_annotations = true,
        use_notebook = true,
        include_book_context = true,
        source_selection = true,  -- Show source selection popup
        prompt = [[Analyze this passage through the lens of my reading:

"{highlighted_text}"

From "{title}"{author_clause}.{doi_clause}

{document_context_section}

{annotations_section}

{notebook_section}

Why does this passage matter at this point in my reading? Connect it to my highlights, annotations, and notebook entries. What threads does it advance or complicate, and what should I watch for going forward? {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
            max_tokens = 4096,
        },
        builtin = true,
    }
    -- Thematic Connection: Analyze how passage relates to larger themes
    highlight.thematic_connection = {
        id = "thematic_connection",
        enable_web_search = false,
        doi_web_override = true,
        text = _("Thematic Connection"),
        description = _("Examines the author's craft — how language, structure, and technique achieve the passage's effect, and how it fits into the work's thematic architecture. Source selection: full document text, document summary, or AI knowledge."),
        context = "highlight",
        use_book_text = true,
        use_summary_cache = true,
        include_book_context = true,
        source_selection = true,  -- Show source selection popup
        prompt = [[Analyze the craft and thematic work of this passage:

"{highlighted_text}"

From "{title}"{author_clause}.{doi_clause}

{document_context_section}

How does the author's language, structure, and technique achieve its effect here? What themes does it develop or complicate, and what patterns does it echo or subvert? Ground analysis in the specific passage. {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
            max_tokens = 4096,
        },
        builtin = true,
    }
end
