return function(_)
    return {
        translate = {
            id = "translate",
            enable_web_search = false,
            text = _("Translate"),
            description = _("Translates the selected text into your configured translation language. This action also controls the Translate Current Page function."),
            context = "highlight",  -- Only for highlighted text
            behavior_variant = "translator_direct",  -- Use built-in translation behavior
            in_highlight_menu = 1,  -- Default in highlight menu
            prompt = "Translate this to {translation_language}. Preserve the original capitalization exactly — do not uppercase or lowercase words that aren't that way in the source: {highlighted_text}",
            include_book_context = false,
            reasoning_config = "off",  -- Translations don't benefit from reasoning
            skip_language_instruction = true,  -- Target language already in prompt
            skip_format_instruction = true,  -- Preserve original text formatting
            skip_domain = true,  -- Domain context not relevant for translations
            translate_view = true,  -- Use special translate view
            api_params = {
                temperature = 0.3,  -- Very deterministic for translations
                max_tokens = 8192,  -- Long passages need room
            },
            builtin = true,
        },
        quick_define = {
            id = "quick_define",
            enable_web_search = false,
            text = _("Quick Define"),
            in_highlight_menu = 11,
            description = _("A brief, one-line dictionary definition of the selected word in your dictionary language."),
            context = "highlight",  -- Only for highlighted text
            behavior_variant = "dictionary_direct",  -- Use built-in dictionary behavior
            prompt = [[Define "{highlighted_text}"

Write in {dictionary_language}. Headword stays in original language. Use the structure below, translating labels, parts of speech and definitions into the response language:

**{highlighted_text}** (part of speech) — definition

{context_section}

One line only. No etymology, no synonyms, no headers, no extras.]],
            include_book_context = false,  -- Word definitions don't typically need book metadata
            reasoning_config = "off",  -- Dictionary lookups don't benefit from reasoning
            skip_language_instruction = true,  -- Target language already in prompt
            skip_domain = true,  -- Domain context not relevant for dictionary lookups
            compact_view = true,  -- Always use compact dictionary view
            minimal_buttons = true,  -- Use dictionary-specific buttons
            -- storage_key set dynamically based on dictionary_disable_auto_save setting
            api_params = {
                temperature = 0.3,  -- Deterministic for definitions
                max_tokens = 4096,
            },
            builtin = true,
        },
        dictionary = {
            id = "dictionary",
            enable_web_search = false,
            text = _("Dict AI"),
            description = _("Full dictionary entry with pronunciation, definitions, etymology, and synonyms."),
            context = "highlight",  -- Only for highlighted text
            behavior_variant = "dictionary_direct",  -- Use built-in dictionary behavior
            in_dictionary_popup = 1,  -- Default order in dictionary popup
            prompt = [[Dictionary entry for "{highlighted_text}"

Write in {dictionary_language}. Headword, lemma, and synonyms stay in original language. Use the structure below, translating labels, parts of speech and definitions into the response language:

**{highlighted_text}** /IPA/ (part of speech) of **lemma**
1. definition one
2. definition two (if applicable)
**Etymology:** brief origin
**Synonyms:** list

{context_section}

Follow this structure exactly every time. No headers, no extra commentary.]],
            include_book_context = false,  -- Word definitions don't typically need book metadata
            reasoning_config = "off",  -- Dictionary lookups don't benefit from reasoning
            skip_language_instruction = true,  -- Target language already in prompt
            skip_domain = true,  -- Domain context not relevant for dictionary lookups
            compact_view = true,  -- Always use compact dictionary view
            minimal_buttons = true,  -- Use dictionary-specific buttons
            -- storage_key set dynamically based on dictionary_disable_auto_save setting
            api_params = {
                temperature = 0.3,  -- Deterministic for definitions
                max_tokens = 4096,
            },
            builtin = true,
        },
        deep = {
            id = "dictionary_deep",
            text = _("Deep Analysis"),
            description = _("Deep linguistic analysis covering morphology, word family, etymology, cognates, and cross-language borrowings. Adapts to the word's language family (Semitic roots, Indo-European stems, etc.)."),
            context = "highlight",  -- Only for highlighted text
            behavior_variant = "dictionary_detailed",  -- Use built-in detailed dictionary behavior
            dictionary_view = true,  -- Full-size dictionary view (more room for detailed analysis)
            minimal_buttons = true,  -- Dictionary button set
            prompt = [[Deep analysis of "{highlighted_text}":

**{highlighted_text}** /IPA/ — _part of speech_ of **lemma**

**Morphology:** Use labeled bullet points:
- Root, pattern/wazn, verb form (Semitic) | stem, affixes, compounds (IE) | what's morphologically salient
- Plural forms, irregular inflection, notable morphophonological processes

**Word Family:** Bulleted list of key derived forms from the same root/stem — show form, gloss, and how derivation shifts meaning

**Etymology:** Origin → transmission path → semantic shifts. Then bullet cognates by language. Do not narrate — use concise chains and labeled points.

{context_section}

When context is provided, note how this specific form or sense fits the passage, but still analyze the lemma comprehensively. Flag homographs or polysemy when relevant.

Format: bold labels, bullet points and labeled fields within sections — not prose paragraphs. Dense and scannable. Non-Latin script: use complete words only, never isolated letters or characters mixed with operators (+, →, =) on the same line — use transliteration for structural breakdowns. Write in {dictionary_language}, including headings and labels. Headwords, lemmas, and cognates stay in original script. {hallucination_nudge}]],
            include_book_context = false,
            reasoning_config = "off",  -- Structured lookups don't benefit from reasoning
            skip_language_instruction = true,
            skip_domain = true,  -- Domain context not relevant for dictionary lookups
            -- storage_key set dynamically based on dictionary_disable_auto_save setting
            api_params = {
                temperature = 0.4,
                max_tokens = 4096,  -- Detailed analysis needs more space
            },
            builtin = true,
        },
    }
end
