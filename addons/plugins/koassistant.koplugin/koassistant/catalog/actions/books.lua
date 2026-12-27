return function(book, _)
    book.book_info = {
        id = "book_info",
        reasoning_config = "off",  -- Straightforward recall doesn't benefit from reasoning
        doi_web_override = true,
        text = _("About"),
        description = _("Comprehensive overview: what the work is about, its themes, significance, and reading experience. Based on AI knowledge — no book data needed."),
        context = "book",
        template = "book_info",
        doi_prompt = [[Tell me about "{title}"{author_clause}.{doi_clause} Provide a comprehensive overview of this research:

## About the Paper
- Research question or problem addressed — what gap this work fills
- Thesis, hypothesis, or central argument
- Scope and boundaries of the study

## Key Contributions
- What's new — novel findings, methods, frameworks, or perspectives introduced
- How it advances the field beyond prior work

## Research Context
- Where this fits in the field — intellectual tradition, paradigm, or debate it belongs to
- Key related work it builds on, extends, or challenges
- The state of the field when this was published

## Methodology & Approach
- Research design, methods, and analytical approach (brief overview, not full detail)
- Why this approach was suitable for the research question

## Impact & Reception
- Influence on the field — citation impact, follow-up work it inspired
- How the findings have held up or been challenged since publication
- Cross-disciplinary relevance, if any

Adapt depth to the paper's nature — an empirical study deserves attention to methods and data, a theoretical paper to frameworks and argumentation, a review article to scope and synthesis.

If web search is available, consider searching for the DOI or title to find citation context, reception, and related work.

Be substantive but not exhaustive. {hallucination_nudge}]],
        use_response_caching = true,
        api_params = {
            temperature = 0.5,  -- Factual overview, lower variance
        },
        builtin = true,
        in_quick_actions = 3,     -- Appears in Quick Actions menu
        in_file_browser = 1,
        in_reading_features = 5,  -- After X-Ray Simple (4), AI-knowledge companion
    }
    book.similar_books = {
        id = "similar_books",
        doi_web_override = true,
        text = _("Find Similar"),
        description = _("Recommends 5-7 similar works, explaining what makes each one similar and who would prefer which."),
        context = "book",
        template = "similar_books",
        doi_prompt = [[Based on "{title}"{author_clause},{doi_clause} recommend 5-7 related academic works.

For each recommendation:
- **Why it's related** — same research question? competing methodology? extends findings? foundational work? contrasting theoretical framework?
- **Relationship** — does it build on, challenge, complement, or predate this paper?
- **Who should read it** — when would a reader choose this over the original, or vice versa?

Include a mix of:
- **Foundational works** this paper builds on
- **Competing approaches** to the same problem
- **Follow-up work** that extends or challenges the findings
- **Cross-disciplinary connections** if relevant

If web search is available, consider searching for the DOI or citation context to find the most relevant related work.

{hallucination_nudge}]],
        api_params = {
            temperature = 0.8,  -- More creative for recommendations
            max_tokens = 4096,
        },
        builtin = true,
    }
    book.explain_author = {
        id = "explain_author",
        reasoning_config = "off",  -- Biographical info doesn't benefit from reasoning
        text = _("About Author"),
        description = _("Biography, major works, writing style, and suggested reading order for the author."),
        context = "book",
        template = "explain_author",
        api_params = {
            temperature = 0.7,
            max_tokens = 4096,
        },
        builtin = true,
    }
    book.historical_context = {
        id = "historical_context",
        reasoning_config = "off",  -- Factual/contextual recall doesn't benefit from reasoning
        text = _("Historical Context"),
        description = _("Explores when the work was written, what was happening at the time, and how it reflects or responds to its era."),
        context = "book",
        template = "historical_context",
        api_params = {
            temperature = 0.6,
            max_tokens = 4096,
        },
        builtin = true,
    }
end
