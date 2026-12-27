return function()
    local Templates = {}

    -- Conciseness nudge - standard instruction to reduce verbosity
    -- Available as {conciseness_nudge} placeholder in all contexts
    Templates.CONCISENESS_NUDGE = "Keep your response short. Aim for the minimum needed to answer. No preamble, no recap, no filler."

    -- Hallucination nudge - standard instruction to admit uncertainty
    -- Available as {hallucination_nudge} placeholder in all contexts
    -- MessageBuilder selects the web-aware variant when web search is active for the request
    Templates.HALLUCINATION_NUDGE = "If you don't recognize this or the content seems unclear, say so rather than guessing."
    Templates.HALLUCINATION_NUDGE_WEB = "If you don't recognize this or the content seems unclear, search the web to verify. If you still can't confirm, say so rather than guessing."

    -- Text fallback nudge - appears only when document text extraction is empty
    -- Available as {text_fallback_nudge} conditional placeholder
    -- The {title} placeholder inside will be substituted by MessageBuilder
    Templates.TEXT_FALLBACK_NUDGE = 'Note: No document text was provided. Use your knowledge of "{title}" to provide the best response you can. If you don\'t recognize this work, say so honestly rather than fabricating details.'

    -- Research nudge - added to system prompt when DOI detected and web search active
    -- Guides AI on academic-appropriate use of web search
    -- Injected by system_prompts.lua buildUnifiedSystem(), not a user prompt placeholder
    Templates.RESEARCH_NUDGE = [[This is an academic/research paper. Ground your analysis primarily in the provided text. If web search is available, use it to verify technical claims, understand the paper's position within its field, look up referenced works or foundational concepts, and search for the DOI directly for citation context and related work. Use relevant academic sources as you see fit — adapt to the discipline and field.]]

    -- Highlight analysis nudge - appears only when highlights are provided
    -- Available as {highlight_analysis_nudge} conditional placeholder in X-Ray prompts
    Templates.HIGHLIGHT_ANALYSIS_NUDGE = [[If highlights are provided, add a "reader_engagement" section to the JSON:

For fiction: {"reader_engagement":{"patterns":"What the reader's highlights reveal about their interests or reading focus.","notable_highlights":[{"passage":"Brief quote or reference","why_notable":"Why this highlight is interesting in context"}],"connections":"How highlighted passages connect to each other or to major themes."}}

For non-fiction: {"reader_engagement":{"patterns":"What the reader's highlights reveal about their interests or focus areas.","notable_highlights":[{"passage":"Brief quote or reference","why_notable":"Why this highlight is interesting in context"}],"connections":"How highlighted passages connect to each other or to the author's main arguments."}}

Include 3-5 notable highlights maximum. Focus on what makes each highlight interesting given the reader's apparent interests. Omit reader_engagement entirely if no highlights are provided.]]
    return Templates
end
