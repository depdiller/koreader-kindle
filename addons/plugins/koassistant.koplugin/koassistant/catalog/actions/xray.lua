return function(book, _, prompts)
    -- X-Ray: Structured book reference guide
    book.xray = {
        id = "xray",
        enable_web_search = false,
        doi_web_override = true,  -- When DOI: follow global setting instead of forcing off
        text = _("X-Ray"),
        description = _("Builds a structured reference guide — characters, themes, locations, timeline — up to your current reading position. Completely spoiler-free. When highlights are shared, adds a personal reader engagement section analyzing what catches your attention and patterns in your highlighting. Without highlights, focuses purely on the text content. Requires text extraction; updates incrementally as you read further. Can generate a complete whole-document X-Ray, or focus on a specific section from the table of contents."),
        context = "book",
        behavior_variant = "reader_assistant",
        requires = {"book_text"},       -- Block if text extraction is off
        blocked_hint = _("Or use X-Ray (Simple) for an overview based on AI knowledge."),
        -- Context extraction flags
        use_book_text = true,
        use_highlights = true,
        use_reading_progress = true,
        prompt = prompts.forBook("partial"),
        complete_prompt = prompts.forBook("complete"),
        -- Academic track (DOI-triggered): research-specific categories
        doi_prompt = prompts.forPaper("partial"),
        doi_complete_prompt = prompts.forPaper("complete"),
        doi_update_prompt = [[Update this research X-Ray for "{title}"{author_clause}.{doi_clause}

Previous analysis (at {cached_progress}):
{cached_result}

{entity_index}

New content since then (now at {reading_progress}):
{incremental_book_text_section}

{highlights_section}

Output ONLY the new or changed entries as a JSON object. Use exactly the same JSON keys and structure as shown in the previous analysis. Your output will be programmatically merged with the existing data, so:
- OMIT categories entirely if nothing changed in them — they will be preserved as-is
- When adding a new entry to a category, include ONLY the new entries in that category's array
- When modifying an existing entry, output the COMPLETE entry with all fields (it will replace the old version)
- To reference an existing entity, use the EXACT name from the entity list above
- You MUST always include "current_position" — this is always considered changed

If the previous analysis is in plain text rather than JSON, produce a fresh COMPLETE JSON analysis using the academic schema.

Guidelines:
- Add new concepts, foundations, methods, findings, referenced works, terms, or figures from the new content
- Update existing entries only when new content reveals significant new information
- Add new findings with their supporting evidence
- Track methodology details as they emerge
- If highlights are provided, consider what the reader found notable

{highlight_analysis_nudge}

CRITICAL: This must cover only content up to {reading_progress}. Output ONLY valid JSON — no other text. JSON keys must remain in English. Technical terms and concept names must match the paper's language. All other string values must follow your language instructions.]],
        skip_language_instruction = false,
        skip_domain = true,  -- X-Ray has specific structure
        -- Inherits global reasoning setting (user choice)
        api_params = {
            temperature = 0.5,
            max_tokens = 65536,  -- X-Ray JSON can be large; Sonnet 4.5 max is 64000
        },
        builtin = true,
        no_duplicate = true,  -- JSON output requires X-Ray browser; duplicates would produce unusable raw JSON in chat
        in_reading_features = 1,  -- Appears in Reading Features menu + default gesture
        in_quick_actions = 1,     -- Appears in Quick Actions menu
        -- Document cache: save result for other actions to reference via {xray_cache_section}
        cache_as_xray = true,
        storage_key = "__SKIP__",  -- Result lives in X-Ray cache, not chat history
        -- Response caching: enables incremental updates as reading progresses
        use_response_caching = true,
        update_prompt = [[Update this X-Ray for "{title}"{author_clause}.{doi_clause}

Previous analysis (at {cached_progress}):
{cached_result}

{entity_index}

New content since then (now at {reading_progress}):
{incremental_book_text_section}

{highlights_section}

Output ONLY the new or changed entries as a JSON object. Use exactly the same JSON keys and structure as shown in the previous analysis. Your output will be programmatically merged with the existing data, so:
- OMIT categories entirely if nothing changed in them — they will be preserved as-is
- When adding a new entry to a category, include ONLY the new entries in that category's array
- When modifying an existing entry, output the COMPLETE entry with all fields (it will replace the old version)
- To reference an existing entity, use the EXACT name from the entity list above
- You MUST always include "current_state" (fiction) or "current_position" (nonfiction) — these are always considered changed

If the previous analysis is in plain text rather than JSON, produce a fresh COMPLETE JSON analysis using the appropriate schema for the content type (fiction or nonfiction).

Guidelines:
- Add new characters, locations, themes, concepts, or key figures that appeared in the new content
- Add aliases and connections for new characters/key figures
- Update existing entries only when the new content reveals significant new information (arc developments, turning points, shifting relationships)
- Add new timeline/argument_development entries for events in the new content
- If highlights are provided, consider what the reader found notable

{highlight_analysis_nudge}

CRITICAL: This must remain spoiler-free up to {reading_progress}. Output ONLY valid JSON — no other text. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. All other string values must follow your language instructions.]],
    }
    -- X-Ray (Simple): Prose companion from AI knowledge (no text extraction)
    book.xray_simple = {
        id = "xray_simple",
        doi_web_override = true,
        text = _("X-Ray (Simple)"),
        description = _("A prose companion guide from AI knowledge — characters, themes, settings, key terms. No text extraction needed. Uses reading progress to avoid spoilers. Highlights add personal context when shared."),
        context = "book",
        behavior_variant = "reader_assistant",
        use_highlights = true,          -- Optional, gated by enable_highlights_sharing
        use_reading_progress = true,    -- For spoiler avoidance
        -- NO use_book_text — intentionally omitted
        doi_prompt = [[Create a research companion for "{title}"{author_clause}.{doi_clause}

I'm currently at {reading_progress}. Using your knowledge of this paper, provide a reference guide covering ONLY content up to approximately this point.

{highlights_section}

## Key Concepts & Frameworks
Central ideas, theoretical frameworks, and models introduced or used up to this point:
- **Concept** — What it means, how the paper uses it, and its significance to the argument

## Methodology
Research methods, experimental design, or analytical approaches described so far:
- **Method** — What it is, why it's used, and key parameters or design choices

## Findings & Arguments
Results, claims, and arguments presented up to this point:
- **Finding** — What was found or argued, supporting evidence, and why it matters

## Referenced Works
Key cited papers and foundational texts the paper actively engages with:
- **Author(s) (Year)** — What this work contributes and how the current paper builds on or challenges it

## Technical Terms
Domain-specific vocabulary and abbreviations:
- **Term** — Precise definition as used in this paper

## Where Things Stand
A paragraph capturing what has been established so far — the research context built up, methods described, any results presented, and what the paper appears to be building toward.

Adapt section depth to the paper's discipline and what's been covered by this point. Use **bold** for names and terms. If highlights are provided, note what caught the reader's attention and how it connects to the paper's argument.

If web search is available, consider searching for the DOI or key referenced works to enrich your descriptions.

CRITICAL: Do not reveal ANYTHING beyond {reading_progress}. No results, conclusions, or findings that appear later in the paper.

{conciseness_nudge}
{hallucination_nudge}]],
        prompt = [[Create a reader's companion for "{title}"{author_clause}.{doi_clause}

I'm currently at {reading_progress}. Using your knowledge of this work, provide a spoiler-free reference guide covering ONLY what happens up to approximately this point.

{highlights_section}

## Characters
For each significant character the reader has encountered by this point:
- **Name** — Role and who they are
- Key relationships and connections to other characters
- Their arc and motivations so far (3-5 sentences for major, 1-2 for minor)

## Themes
Major themes emerging up to this point:
- **Theme** — How it manifests through characters, events, or arguments
- How it's developing (not how it resolves)

## Setting
Significant places and world-building:
- **Place** — What it is, its atmosphere, significance, key events there

## Key Terms
Important terminology, in-world vocabulary, or specialized concepts:
- **Term** — Definition and relevance

## Where Things Stand
A paragraph capturing the current state of the narrative or argument — active tensions, open questions, the momentum carrying the reader forward.

Adapt section names for the work type (e.g., "Key Figures" and "Arguments" for non-fiction). Use **bold** for names and terms. If highlights are provided, note what caught the reader's attention and how it connects to the broader work.

CRITICAL: Do not reveal ANYTHING beyond {reading_progress}. No foreshadowing, no future developments, no hints about what comes next.

{conciseness_nudge}
{hallucination_nudge}]],
        skip_domain = true,
        api_params = {
            temperature = 0.5,
            max_tokens = 8192,
        },
        builtin = true,
        in_reading_features = 4,        -- After X-Ray(1), Recap(2), Analyze My Notes(3)
        storage_key = "__SKIP__",       -- Cache, not chat history
        use_response_caching = true,    -- Saves result to ActionCache for cache-first viewing
        -- NO update_prompt — every generation is fresh (regenerate, not incremental)
    }
end
