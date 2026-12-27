return function(Templates)
    -- Highlight context templates
    Templates.highlight = {
        explain = [[Explain this passage:

{highlighted_text}
{surrounding_context_section}

Be clear and precise. Match the text's tone - a philosophy text deserves rigor, a thriller just needs clarity. {conciseness_nudge}]],

        eli5 = [[Explain this like I'm 5 - make it genuinely simple:

{highlighted_text}

Use simple words and a concrete analogy/example. Stay accurate - simplify the explanation, not the truth. {conciseness_nudge}]],

        summarize = [[Summarize this passage:

{highlighted_text}

Capture the main point and key supporting details. A good summary is shorter than the original but loses nothing important. {conciseness_nudge}]],

        elaborate = [[Elaborate on this passage:

{highlighted_text}

Unpack key concepts, add helpful context, explore implications and connections. Go deeper, but stay grounded in what the text actually says. {conciseness_nudge}]],
    }

    -- Book context templates
    Templates.book = {
        book_info = [[Tell me about "{title}"{author_clause}.{doi_clause} Provide a comprehensive overview:

## About the Work
- What it's about — premise and central conflict (fiction) or thesis and scope (non-fiction)
- Historical and cultural context — when and why this work appeared, what it responded to

## Themes and Ideas
- Major themes, questions, or arguments the work explores
- What makes its perspective distinctive

## Significance
- Why this work matters — its influence, reception, or lasting contribution
- Where it fits in its genre or field

## The Reading Experience
- Style and structure — what to expect as a reader
- Accessibility — does it require background knowledge?
- Who tends to enjoy this work, and why

Avoid spoilers: do not reveal plot twists, endings, character deaths, or major surprises. Describe the premise and central tensions without spoiling their resolution.

Adapt depth and focus to the type of work — a literary novel deserves attention to craft, a popular science book to clarity of explanation, a classic to historical context.

Be substantive but not exhaustive. {hallucination_nudge}]],

        similar_books = [[Based on "{title}"{author_clause},{doi_clause} recommend 5-7 similar works.

For each recommendation, specify:
- WHY it's similar (themes? style? subject matter? reading experience?)
- Who would prefer the original vs the recommendation

Adapt to content type:
- Fiction: Similar narrative experience, themes, or style
- Non-fiction: Similar arguments, perspectives, or intellectual tradition
- Academic: Works that complement, extend, or debate this one

{hallucination_nudge}]],

        explain_author = [[Tell me about the author of "{title}"{author_clause}.{doi_clause} Include:

- Brief biography and background
- Their major works and how their style evolved
- Writing style and recurring themes
- Historical/cultural context of their work
- Suggested reading order for their works (if they have multiple)

Be concise. For intellectual influences and lineage, the reader can use "Related Thinkers". {hallucination_nudge}]],

        historical_context = [[Provide historical context for "{title}"{author_clause}:{doi_clause}
- When was it written and what was happening at that time
- Historical events or movements that influenced the work
- How the work reflects or responds to its historical moment
- Its historical significance or impact

Adapt to the work's nature — a novel reflects its era differently than a manifesto, a religious text, or a research paper.

{hallucination_nudge}]],
    }

    -- Multi-book context templates
    Templates.multi_book = {
        compare_books = [[Compare these {count} books:

{books_list}

Focus on what makes each one distinct:
- Different perspectives, approaches, or conclusions
- Unique strengths — what each does better than the others
- Which readers would prefer which, and why

Don't just list similarities — find the meaningful contrasts. {hallucination_nudge}]],

        common_themes = [[What connects these {count} books?

{books_list}

Look for the shared DNA:
- Recurring themes, questions, or concerns
- Shared intellectual traditions or influences
- Why someone might have collected these together

Surface the patterns, not just surface-level genre labels. {hallucination_nudge}]],

        collection_summary = [[What does this collection of {count} books reveal about its reader?

{books_list}

Consider:
- What interests or questions drive this selection?
- What perspective or worldview emerges?
- What's notably absent that a complete picture might include?

Be specific about the reader you infer, not generic. {hallucination_nudge}]],

        quick_summaries = [[For each of these {count} books, give a 2-3 sentence summary:

{books_list}

Focus on premise and appeal — why would someone read this? {hallucination_nudge}]],

        reading_order = [[Suggest a reading order for these {count} books:

{books_list}

Consider:
- Conceptual dependencies (does one build on ideas from another?)
- Chronological or historical sequence
- Difficulty progression (easier → harder)
- Thematic arc (what order tells a coherent story?)

Explain your reasoning briefly. If order genuinely doesn't matter, say so. {hallucination_nudge}]],

        recommend_books = [[Based on these {count} books, recommend new books to read:

{books_list}

First, briefly identify the pattern — what do these books suggest about this reader's taste? Then recommend 5-8 books, prioritizing:
- Books that match the *intersection* of interests these books reveal, not just "similar to one of them"
- A mix: some that lean into the reader's clear preferences, some that stretch in a direction they'd likely appreciate
- Lesser-known works alongside well-known ones

For each recommendation:
- Why this reader specifically would enjoy it (connect to the pattern you identified)
- What it offers that none of the listed books do

Skip obvious picks the reader has almost certainly encountered. {hallucination_nudge}]],
    }

    -- Special templates (reserved for future use)
    -- Note: translate action now uses inline prompt with {translation_language} placeholder
    Templates.special = {
    }
end
