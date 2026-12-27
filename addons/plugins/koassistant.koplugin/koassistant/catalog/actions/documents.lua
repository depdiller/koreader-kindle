return function(book, _)
    -- Analyze Full Document: Complete document analysis for short content
    book.analyze_full_document = {
        id = "analyze_full_document",
        enable_web_search = false,
        doi_web_override = true,
        text = _("Document Analysis"),
        description = _("Analyzes the document's thesis, structure, key insights, and audience. The result is saved as an Analyze artifact that other actions can reference. Can target a specific section. Requires text extraction."),
        context = "book",
        requires = {"book_text"},       -- Block if text extraction is off
        use_book_text = true,  -- Permission gate (UI: "Allow text extraction")
        cache_as_analyze = true,  -- Save for other actions via {analyze_cache_section}
        use_response_caching = true,  -- Per-action cache + viewer buttons
        source_selection = true,  -- Unified scope/source popup (source grayed: requires book_text)
        in_reading_features = 7,  -- After Document Summary (6)
        storage_key = "__SKIP__",  -- Result lives in document cache, not chat history
        prompt = [[Analyze this document: "{title}"{author_clause}.{doi_clause}

{full_document_section}

Provide analysis appropriate to this document's type and purpose. Address what's relevant:
- Core thesis, argument, or narrative
- Structure and organization of ideas
- Key insights, findings, or themes
- Intended audience and context
- Strengths and areas for improvement

{conciseness_nudge}]],
        -- No skip_domain, no skip_behavior - relies on user's configured settings
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
    }
    -- Summarize Full Document: Condense content without evaluation
    -- Used as "Document summary" source by source_selection actions
    book.summarize_full_document = {
        id = "summarize_full_document",
        enable_web_search = false,
        doi_web_override = true,
        text = _("Document Summary"),
        description = _("Creates a comprehensive summary preserving key details and structure. The result is saved as a Summary artifact, which other actions can use as their document source. Can target a specific section. Requires text extraction."),
        context = "book",
        requires = {"book_text"},       -- Block if text extraction is off
        use_book_text = true,  -- Permission gate (UI: "Allow text extraction")
        cache_as_summary = true,  -- Save for other actions via {summary_cache_section}
        use_response_caching = true,  -- Per-action cache + viewer buttons
        source_selection = true,  -- Unified scope/source popup (source grayed: requires book_text)
        in_reading_features = 6,  -- After About (5)
        in_quick_actions = 4,  -- After About (3)
        storage_key = "__SKIP__",  -- Result lives in document cache, not chat history
        prompt = [[Summarize: "{title}"{author_clause}.{doi_clause}

{full_document_section}

Provide a comprehensive summary capturing the essential content. Cover the entire work evenly from beginning to end — do not front-load detail on early sections at the expense of later ones. This summary will be used as a stand-in for the full text in future queries and analysis, so preserve key details, arguments, and structure while being as concise as the content's length and density allow.]],
        api_params = {
            temperature = 0.4,
        },
        builtin = true,
    }
    -- Extract Key Insights: Actionable takeaways worth remembering
    book.extract_insights = {
        id = "extract_insights",
        enable_web_search = false,
        doi_web_override = true,
        text = _("Extract Key Insights"),
        description = _("Distills the most important takeaways: ideas worth remembering, novel perspectives, actionable conclusions, and connections to broader concepts. Source selection: full document text, document summary, or AI knowledge. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate (UI: "Allow text extraction")
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,
        prompt = [[Extract the key insights from: "{title}"{author_clause}.{doi_clause}

{document_context_section}

Distill what's most worth taking away from this work. For each insight:
- State the idea clearly and specifically (not just "discusses X" — what is actually claimed or shown?)
- Why it matters — what makes this insight valuable, surprising, or useful?

Look for:
- Central ideas that define the work
- Perspectives that challenge conventional thinking
- Findings or conclusions with real-world application
- Connections to larger questions or other fields

Adapt to the work — a novel's insights look different from a research paper's or a religious text's. Focus on quality over quantity: fewer sharp insights beat many vague ones.

{conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.5,
        },
        builtin = true,
        in_quick_actions = 6,
    }
end
