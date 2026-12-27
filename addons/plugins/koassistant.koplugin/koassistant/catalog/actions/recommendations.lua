return function(book, _)
    -- Reading Guide: Spoiler-free guide for upcoming content
    book.reading_guide = {
        id = "reading_guide",
        text = _("Reading Guide"),
        description = _("A spoiler-free guide to what's ahead — themes developing, questions worth holding, patterns to notice. Uses your reading position to stay safe. Source selection: full document text, document summary, or AI knowledge. Can target a specific section."),
        context = "book",
        behavior_variant = "reader_assistant",
        skip_domain = true,
        use_book_text = true,
        use_summary_cache = true,
        use_reading_progress = true,
        source_selection = true,  -- Unified scope/source popup
        use_response_caching = true,
        prompt = [[Create a spoiler-free reading guide for what lies ahead in "{title}"{author_clause}.{doi_clause}

I'm at {reading_progress}.

{document_context_section}

Based on what I've read so far, help me read more attentively going forward:

## Threads in Motion
What questions, tensions, or ideas are actively developing at this point? What should I be holding in mind as I continue?

## Patterns Worth Noticing
Are there recurring elements — images, phrases, structural choices, argumentative moves — that are worth paying attention to? Don't reveal where they lead, just point them out.

## Context That Helps
Is there background knowledge — historical, cultural, scientific, philosophical — that would deepen my understanding of what's coming? Things the author may assume the reader knows.

## How to Read This
Any guidance on how to approach the rest — pacing, what to linger on, what benefits rereading, sections that reward close attention?

Adapt to the work's nature:
- Fiction: narrative threads, character dynamics, motifs, tonal shifts
- Non-fiction: argument structure, evidence patterns, conceptual building blocks
- Religious/philosophical: interpretive traditions, key concepts, layers of meaning
- Academic: methodology to watch unfold, theoretical framework being built, prerequisite concepts, how evidence accumulates toward conclusions

CRITICAL: No spoilers beyond {reading_progress}. Guide attention without revealing outcomes.

{conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
            max_tokens = 4096,
        },
        builtin = true,
    }
    -- Web-enhanced book actions (force web search on)
    book.book_reviews = {
        id = "book_reviews",
        reasoning_config = "off",  -- Review aggregation doesn't benefit from reasoning
        enable_web_search = true,  -- Force web search even if global setting is off
        text = _("Reviews"),
        description = _("Searches the web for critical and reader reviews, awards, and any controversy about the work."),
        context = "book",
        skip_domain = true,  -- Reviews format is standardized
        prompt = [[Find reviews and reception for "{title}"{author_clause}.{doi_clause}

Search for critical and reader responses, then summarize:

**Critical Reception:** What do professional reviewers and critics say? Key praise and criticism.

**Reader Response:** How do general readers respond? Common likes and dislikes.

**Awards & Recognition:** Notable awards, shortlists, or cultural impact.

**Controversy:** Any notable debates or divisive reactions (if applicable).

Attribute opinions to their sources where possible. Distinguish between critical consensus and minority views.

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.5,
            max_tokens = 4096,
        },
        builtin = true,
    }
end
