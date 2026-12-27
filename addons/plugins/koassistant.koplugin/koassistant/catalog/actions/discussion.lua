return function(book, _)
    -- Related Thinkers: Intellectual landscape and influences
    book.related_thinkers = {
        id = "related_thinkers",
        text = _("Related Thinkers"),
        description = _("Maps the intellectual landscape: who influenced the author, who the author influenced, and contemporary thinkers working on similar problems. For fiction, focuses on literary influences and movements."),
        context = "book",
        -- No behavior_variant - uses user's global behavior
        -- No skip_domain - domain expertise helps here
        prompt = [[For "{title}"{author_clause},{doi_clause} map the intellectual landscape:

## Influences (Who shaped this author's thinking)
- Direct mentors or acknowledged influences
- Intellectual traditions they draw from
- Contemporary debates they're responding to

## Influenced (Who this author has shaped)
- Notable followers or critics
- Movements or fields impacted
- How the ideas spread or evolved

## Contemporaries (Working on similar problems)
- Other thinkers in the same space
- Key areas of agreement and disagreement
- Complementary perspectives worth exploring

If this is fiction, focus on literary influences, movements, and stylistic descendants instead.

Aim for the most significant connections, not an exhaustive list. {conciseness_nudge} {hallucination_nudge}]],
        api_params = {
            temperature = 0.7,
            max_tokens = 4096,
        },
        builtin = true,
    }
    -- Key Arguments: Thesis and argument analysis
    book.key_arguments = {
        id = "key_arguments",
        enable_web_search = false,
        doi_web_override = true,
        text = _("Key Arguments"),
        description = _("Breaks down the work's thesis, supporting arguments, evidence, assumptions, and potential counterarguments. For fiction, analyzes themes and the author's worldview instead. Source selection: full document text, document summary, or AI knowledge. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate for text extraction
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,
        -- No behavior_variant - uses user's global behavior
        -- No skip_domain - domain expertise shapes analysis approach
        prompt = [[Analyze the main arguments in "{title}"{author_clause}.{doi_clause}
{document_context_section}

## Core Thesis
What is the central claim or argument?

## Supporting Arguments
What are the key sub-claims that support the thesis?

## Evidence & Methodology
What types of evidence does the author use?
What's their approach to building the argument?

## Assumptions
What does the author take for granted?
What premises underlie the argument?

## Counterarguments
What would critics say?
What are the strongest objections to this position?

## Intellectual Context
What debates is this work participating in?
What's the "so what" — why does this argument matter?

Adapt to the work's nature:
- Fiction: Analyze themes, messages, and the author's apparent worldview instead of formal arguments
- Academic: Emphasize research methodology, limitations, field positioning, and the gap being addressed. "Counterarguments" should focus on methodological critiques and competing interpretations in the literature

This is an overview, not an essay. {conciseness_nudge} {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,
            max_tokens = 4096,
        },
        builtin = true,
        in_quick_actions = 7,
    }
    -- Discussion Questions: Book club and classroom prompts
    book.discussion_questions = {
        id = "discussion_questions",
        enable_web_search = false,
        text = _("Discussion Questions"),
        description = _("Generates 8-10 discussion questions spanning comprehension, analysis, interpretation, and personal connection. Good for book clubs or classroom use. Source selection: full document text, document summary, or AI knowledge. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate for text extraction
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,
        in_quick_actions = 8,     -- Appears in Quick Actions menu
        -- User can mention reading progress in follow-up if needed
        prompt = [[Generate thoughtful discussion questions for "{title}"{author_clause}.{doi_clause}
{document_context_section}

Create 8-10 questions that could spark good conversation:

## Comprehension Questions (2-3)
Questions that check understanding of key points/events

## Analytical Questions (3-4)
Questions about how and why — motivations, techniques, implications

## Interpretive Questions (2-3)
Questions with multiple valid answers that invite debate

## Personal Connection / Broader Implications (1-2)
Questions that connect the work to the reader's experience, field, or broader questions in the discipline

Adapt to content type:
- For fiction: Focus on character decisions, themes, craft choices
- For non-fiction: Focus on arguments, evidence, real-world applications
- For academic: Focus on methodology, research design, validity of findings, implications for the field, and connections to other research

Use key terms and proper nouns in the work's original language where applicable. {conciseness_nudge}

Note: These are general questions for the complete work. If the reader is mid-book, they can ask for spoiler-free questions in the follow-up. {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.7,
            max_tokens = 4096,
        },
        builtin = true,
    }
    -- Generate Quiz: Create comprehension questions
    book.generate_quiz = {
        id = "generate_quiz",
        enable_web_search = false,
        text = _("Generate Quiz"),
        description = _("Creates a comprehension quiz with multiple choice, short answer, and essay questions with model answers. Source selection: full document text, document summary, or AI knowledge. Can target a specific section. Result is saved as an artifact."),
        context = "book",
        use_book_text = true,  -- Permission gate for text extraction
        use_summary_cache = true,
        source_selection = true,  -- Show source selection popup
        use_response_caching = true,
        in_quick_actions = 9,     -- Appears in Quick Actions menu
        prompt = [[Create a comprehension quiz for "{title}"{author_clause}.{doi_clause}

{document_context_section}

Generate 8-10 questions to test understanding. Present ALL questions first, then ALL answers in a separate Answer Key at the end.

## Questions

### Multiple Choice (3-4 questions)
Test recall of key facts, concepts, or findings.
Format: Numbered question, options A-D in a bullet list. Do NOT indicate which option is correct.

### Short Answer (3-4 questions)
Test understanding of themes, arguments, methods, or motivations.
Format: Numbered question only (no hints or answer).

### Discussion/Essay (2 questions)
Open-ended questions requiring synthesis or analysis.
Format: Numbered question only.

Adapt to content type:
- Fiction: Focus on plot, characters, themes, narrative choices
- Non-fiction: Focus on arguments, evidence, key concepts, implications
- Academic: Focus on methodology, research design, evidence evaluation, theoretical contributions, and limitations

## Answer Key
After all questions, provide a consolidated answer key:
- Multiple choice: Correct letter with brief explanation
- Short answer: Model answer (2-3 sentences)
- Discussion/Essay: Key points a good answer should cover

Use key terms and proper nouns in the work's original language where applicable. {conciseness_nudge}

Note: These are general questions for the complete work. If the reader is mid-book, they can ask for spoiler-free questions in the follow-up. {hallucination_nudge}

{text_fallback_nudge}]],
        api_params = {
            temperature = 0.6,  -- Balanced variety
            max_tokens = 4096,
        },
        builtin = true,
    }
end
