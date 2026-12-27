return function(book, _)
    -- Recap: Story summary for re-immersion
    book.recap = {
        id = "recap",
        enable_web_search = false,
        text = _("Recap"),
        description = _("A 'Previously on...' refresher to help you get back into reading after time away. Covers recent events, active threads, and where you left off. Adapts to fiction or non-fiction. When highlights are shared, weaves in what you found notable. Source selection: extracted text (with incremental updates) or AI knowledge. Use KOReader's hidden flows to limit scope to specific chapters."),
        context = "book",
        behavior_variant = "reader_assistant",
        -- Context extraction flags
        use_book_text = true,
        use_highlights = true,
        use_reading_progress = true,
        use_reading_stats = true,
        prompt = [[Help me get back into "{title}"{author_clause}.{doi_clause}

I'm at {reading_progress} and last read {time_since_last_read}.

{book_text_section}

{highlights_section}

{text_fallback_nudge}

Write a quick recap to help me re-immerse. Adapt your approach based on content type:

**For FICTION** - Use a "Previously on..." narrative style:
1. **Sets the scene** - The story's situation at this point
2. **Recent events** - What happened recently (prioritize recent over early)
3. **Active threads** - Conflicts, mysteries, or goals in play
4. **Where I stopped** - The specific moment or scene where I paused

**For NON-FICTION** - Use a "Where we left off..." refresher style:
1. **Main thesis** - The author's central argument (briefly)
2. **Recent ground covered** - Key points from recent chapters
3. **Current focus** - What the author is currently examining
4. **Building toward** - What questions or arguments are being developed

**For ACADEMIC papers** - Use a "Research progress so far..." refresher style:
1. **Research question** - What the paper is investigating (briefly)
2. **Methods & approach** - Research design described so far
3. **Findings so far** - Results or arguments presented up to this point
4. **Building toward** - What the paper appears to be establishing or testing

Style guidance:
- Match the work's tone (suspenseful for thrillers, rigorous for academic, accessible for popular non-fiction)
- Use **bold** for key names, terms, and concepts
- Use *italics* for important revelations or claims
- Keep it concise - this is a refresher, not a full summary
- If the reader has highlighted passages, note what they found notable
- No spoilers beyond {reading_progress}

If you don't recognize this work or the title/content seems unclear, tell me honestly rather than guessing. I can provide more context if needed.]],
        skip_language_instruction = false,
        skip_domain = true,
        -- Inherits global reasoning setting (user choice)
        api_params = {
            temperature = 0.5,  -- Factual recall, lower variance
            max_tokens = 8192,
        },
        builtin = true,
        in_reading_features = 2,  -- Appears in Reading Features menu + default gesture
        in_quick_actions = 2,     -- Appears in Quick Actions menu
        -- Response caching: enables incremental updates as reading progresses
        storage_key = "__SKIP__",       -- Cache, not chat history
        use_response_caching = true,
        source_selection = true,  -- Unified scope/source popup (scope grayed: no sections; summary grayed: not chronological)
        update_prompt = [[Update this Recap for "{title}"{author_clause}.{doi_clause}

Previous recap (at {cached_progress}):
{cached_result}

New content since then (now at {reading_progress}):
{incremental_book_text_section}

{highlights_section}

Update the recap to reflect where the story/argument now stands.

Guidelines:
- Build on the previous recap, don't repeat it entirely
- Focus on what's NEW since {cached_progress}
- Update the "Where I stopped" or "Current focus" section for the new position
- Keep the same tone and style as the original recap
- Maintain the appropriate structure (fiction vs non-fiction)
- Keep total length concise - summarize earlier content more briefly as you go
- If the reader has highlighted passages, note what they found notable

CRITICAL: No spoilers beyond {reading_progress}.]],
    }
    -- Analyze My Notes: Insights from user's annotations and notebook
    book.analyze_highlights = {
        id = "analyze_highlights",
        enable_web_search = false,
        doi_web_override = true,
        text = _("Analyze Notes"),
        description = _("Analyzes your note-taking and highlighting patterns to reveal what catches your attention, emerging themes, and connections between your notes. This is about understanding you as a reader, not summarizing the work. Requires highlights or annotations sharing."),
        context = "book",
        behavior_variant = "reader_assistant",
        requires = {"highlights"},      -- Block if no highlight-type data can reach the prompt
        use_response_caching = true,    -- View/Update popup + per-action cache (pseudo-update)
        -- Context extraction flags
        use_highlights = true,
        use_annotations = true,
        use_reading_progress = true,
        use_notebook = true,
        use_summary_cache = true,       -- Optional enrichment: helps AI understand what reader is engaging with
        prompt = [[Reflect on my reading of "{title}"{author_clause}{doi_clause} through my highlights and notes.

I'm at {reading_progress}. Do not reference or spoil any events, reveals, or developments beyond this point.

Here's what I've marked:

{annotations_section}

{notebook_section}

{summary_cache_section}

Analyze MY READING PATTERNS, not just the content:

## What Catches My Attention
What types of passages do I tend to highlight? (ideas, arguments, evidence, methodology, definitions, dialogue, descriptions, emotions?)
What does this suggest about what I find valuable in this work?

## Emerging Threads
Looking at my highlights as a collection, what themes or ideas am I tracking?
Are there connections between highlights I might not have noticed?

## My Notes Tell a Story
What do my notes reveal about my thinking? How is my understanding or reaction evolving?

## Questions I Seem to Be Asking
Based on what I highlight, what larger questions might I be exploring?
What am I curious about or paying attention to?

## Suggestions
Based on my highlighting patterns:
- Parts I might want to revisit
- Themes to watch for going forward
- Connections to other ideas or works

This is about understanding ME as a reader through my highlights and notes, not summarizing the work.

If you don't recognize this work or the highlights seem insufficient for meaningful analysis, let me know honestly rather than guessing.]],
        skip_language_instruction = false,
        skip_domain = true,
        -- Inherits global reasoning setting (user choice)
        api_params = {
            temperature = 0.5,
            max_tokens = 4096,
        },
        builtin = true,
        in_reading_features = 3,  -- Appears in Reading Features menu + default gesture
        in_quick_actions = 5,
    }
end
