return function(highlight, _)
    -- Web-enhanced highlight actions (force web search on)
    highlight.fact_check = {
        id = "fact_check",
        enable_web_search = true,  -- Force web search even if global setting is off
        text = _("Fact Check"),
        description = _("Searches the web to verify claims in the selected passage, rating accuracy and citing current sources as evidence."),
        context = "highlight",
        include_book_context = true,
        in_highlight_menu = 8,
        skip_domain = true,  -- Fact-checking format is standardized
        prompt = [[Fact-check this claim or statement:

"{highlighted_text}"

Search for current, reliable sources. For each claim give a verdict (Accurate / Partially accurate / Misleading / Inaccurate / Unverifiable), brief evidence, and important caveats. If it's opinion, assess the factual premises instead.

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.3,  -- Low temp for factual accuracy
            max_tokens = 2048,
        },
        builtin = true,
    }
    highlight.current_context = {
        id = "current_context",
        enable_web_search = true,  -- Force web search even if global setting is off
        text = _("Current Context"),
        description = _("Searches the web for the latest developments on the topic discussed in the selected passage — what has changed since it was written."),
        context = "highlight",
        include_book_context = true,
        skip_domain = true,  -- Current events format is standardized
        prompt = [[What is the current state of this topic?

"{highlighted_text}"

Search for the latest information. What has changed or developed since this was written? Key developments, current situation, and where things are heading. If still fully current, say so.

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.5,
            max_tokens = 2048,
        },
        builtin = true,
    }
    highlight.wiki = {
        id = "wiki",
        -- enable_web_search = nil: follows global setting (useful for current topics)
        text = _("AI Wiki"),
        description = _("Generates a Wikipedia-style encyclopedia entry about the selected text, using AI knowledge and optionally web search for current information."),
        context = "highlight",
        behavior_variant = "none",  -- Prompt controls tone entirely
        skip_domain = true,  -- Encyclopedic format is standardized
        include_book_context = true,
        use_surrounding_context = true,  -- For _forced_surrounding_context from X-Ray browser
        exclude_from_compact = true,  -- Not relevant in compact view action switcher
        in_highlight_menu = 9,    -- After Fact Check (8)
        prompt = [[Write a Wikipedia-style encyclopedia entry about:

"{highlighted_text}"

{surrounding_context_section}

Use surrounding text and book context (from "{title}"{author_clause}{doi_clause}) only to disambiguate the topic. Don't analyze the source text.

Open with a clear definition, then cover the most important facets (history, concepts, impact) as appropriate. Encyclopedic tone: factual, neutral. Accuracy over comprehensiveness.

{conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.3,  -- Low temp for factual accuracy
            max_tokens = 4096,
        },
        builtin = true,
    }
    highlight.grammar = {
        id = "grammar",
        enable_web_search = false,
        text = _("Grammar"),
        description = _("Breaks down sentence structure with constituency parse and word-by-word grammatical analysis."),
        context = "highlight",
        behavior_variant = "dictionary_detailed",
        in_highlight_menu = 10,
        prompt = [[Grammatical breakdown of:

"{highlighted_text}"

If this text is in a different language from your response language, open with a one-line translation.

PARSE — constituency parse on one line using parentheses and phrase labels (S, NP, VP, PP, AdjP, etc.). Example:
"She sat on the old bench" → ((Then)AdvP ((he)NP ((met) (Gladys Olding)NP)VP)S)

WORD LIST — one word per bullet:
-  word — POS, syntactic role, case/tense/mood if relevant. If response language differs from text language: brief gloss in quotes.

Keep bullets short — essential grammar only. No blank lines between bullets. No trailing notes. Do not use any markdown syntax. {conciseness_nudge} {hallucination_nudge}]],
        include_book_context = false,
        reasoning_config = "off",
        skip_domain = true,
        api_params = {
            temperature = 0.3,
            max_tokens = 2048,
        },
        builtin = true,
    }
    -- Local X-Ray lookup: search cached X-Ray data for selected text (no AI call)
    highlight.xray_lookup = {
        id = "xray_lookup",
        enable_web_search = false,
        text = _("Look up in X-Ray"),
        description = _("Search X-Ray cache for selected text. Local lookup — no AI call, works offline."),
        context = "highlight",
        local_handler = "xray_lookup",
        requires_open_book = true,
        requires_xray_cache = true,
        in_highlight_menu = 2,
        exclude_from_compact = true,
        no_duplicate = true,
        builtin = true,
    }
end
