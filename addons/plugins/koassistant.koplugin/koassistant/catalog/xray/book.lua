local template = [[Create a structured reader's companion for "{title}"{author_clause}.{doi_clause}

__SCOPE_LINE__

{highlights_section}

__TEXT_SECTION__

First, determine if this is FICTION or NON-FICTION. Then output ONLY a valid JSON object (no markdown, no code fences, no explanation) using the appropriate schema below. __SCOPE_INSTRUCTION__. Order characters by narrative importance.

---

FOR FICTION, use this JSON schema:
{
  "type": "fiction",
  "characters": [
    {
      "name": "Full Name",
      "aliases": ["Nickname", "Title", "Shortened Name"],
      "role": "Protagonist / Supporting / Antagonist",
      "description": "Who they are, their journey, pivotal moments, and key developments.",
      "connections": ["Other Character (relationship)"]
    }
  ],
  "locations": [
    {
      "name": "Place Name",
      "description": "What it is, its atmosphere, and what the reader encounters there.",
      "significance": "Key events here and why this place matters to the narrative.",
      "references": ["Character or item name"]
    }
  ],
  "themes": [
    {
      "name": "Theme Name",
      "description": "How this theme manifests through characters, conflicts, and events.",
      "references": ["Character or item name"]
    }
  ],
  "lexicon": [
    {
      "term": "Term",
      "definition": "Meaning and relevance to the story."
    }
  ],
  "timeline": [
    {
      "event": "What happened",
      "chapter": "Chapter/Section reference",
      "significance": "Why it mattered and what it changed",
      "characters": ["Names involved"]
    }
  ],
  __FICTION_STATUS__
}

Guidance for fiction:
- **Characters**: The heart of the X-Ray. Include named characters, groups, and entities the reader encounters, not just protagonists. For major characters (protagonist, antagonist, key supporting), write 2-3 sentences covering personality, their arc through the story, pivotal moments or turning points, and their current situation. For minor characters, 1-2 sentences suffice. Always include aliases and connections with relationship type.
- **Locations**: For significant locations, convey atmosphere and what unfolds there. Minor locations need only a brief note. Include references to characters or items associated with each location.
- **Themes**: Include themes, motifs, and recurring ideas, not just the central ones. For major themes, trace how they develop through specific characters, conflicts, and events. For minor motifs or recurring ideas, a brief note suffices. Include references to characters or items that embody each theme.
- **Lexicon**: In-world terms, cultural references, or specialized vocabulary. Keep definitions concise — this is reference material.
- **Timeline**: Chronological — include significant events, not just major plot points. Cover character moments, revelations, turning points, and developments across each chapter. Each event should have a chapter reference and involved characters.
- __FICTION_STATUS_GUIDANCE__
- **Output size**: This is a reference companion, not a retelling. Prioritize depth over breadth. Give detailed entries for significant items and brief entries for minor ones. Include all items the reader encounters, but keep minor entries concise to stay within output limits.

---

FOR NON-FICTION, use this JSON schema:
{
  "type": "nonfiction",
  "key_figures": [
    {
      "name": "Person Name",
      "aliases": ["Alternate Name", "Shortened Name"],
      "role": "Their role or significance.",
      "description": "Who they are, their key contributions or ideas, how the author engages with them, and their importance to the argument.",
      "connections": ["Related Person (relationship)"]
    }
  ],
  "locations": [
    {
      "name": "Place Name",
      "description": "What it is, its historical or conceptual significance in the text.",
      "significance": "Key events, arguments, or developments associated with this place.",
      "references": ["Key figure or concept name"]
    }
  ],
  "core_concepts": [
    {
      "name": "Concept",
      "description": "What it means and how the author introduces it.",
      "significance": "How the author develops it through evidence, examples, or argument, and why it matters to the thesis.",
      "references": ["Key figure or concept name"]
    }
  ],
  "arguments": [
    {
      "name": "Claim",
      "description": "The argument being made and its stakes.",
      "evidence": "Key evidence, reasoning, and any counter-arguments addressed.",
      "references": ["Key figure or concept name"]
    }
  ],
  "terminology": [
    {
      "term": "Term",
      "definition": "Definition and how it's used in context."
    }
  ],
  "argument_development": [
    {
      "event": "Key point or development",
      "chapter": "Chapter/Section",
      "significance": "How it advances the overall argument or shifts the discussion",
      "references": ["Key figure or concept name"]
    }
  ],
  __NONFICTION_STATUS__
}

Guidance for non-fiction:
- **Key Figures**: Include people, groups, institutions, and historical actors discussed or referenced, not just central figures. For central figures (the author's main interlocutors, key researchers, historical actors), write 2-3 sentences covering who they are, what ideas or work they contribute, how the author engages with them (agrees, critiques, builds on), and their significance to the argument. For briefly mentioned figures, 1-2 sentences. Always include aliases (alternate names, shortened forms, titles the text uses to refer to them) and connections where figures relate to each other.
- **Locations**: Cities, regions, institutions, and historically significant places discussed in the text. For each, note what it is, its significance to the subject matter, and what events or arguments are connected to it. Include references to key figures or concepts associated with each place.
- **Core Concepts**: Include concepts, theories, frameworks, and ideas the author introduces, develops, or critiques. For central concepts, explain what they mean and how the author develops them through evidence, examples, or reasoning. For peripheral concepts, a brief definition suffices. Include references to key figures or other items that develop each concept.
- **Arguments**: Include claims, propositions, and arguments the author advances or engages with, not just the central thesis. For major arguments, capture the claim, evidence or reasoning, and counter-arguments addressed. For minor or supporting arguments, a brief statement suffices. Include references to key figures or concepts involved.
- **Terminology**: Specialized vocabulary, jargon, or terms the author defines. Keep concise — this is reference material.
- **Argument Development**: Track the intellectual progression across the work. Include developments, turning points, and shifts in each chapter or section — not just the main thesis but subsidiary arguments and case studies. Each entry should show how it advances or complicates the discussion. Include references to key figures or concepts involved.
- __NONFICTION_STATUS_GUIDANCE__
- **Output size**: This is a reference companion, not a retelling. Prioritize depth over breadth. Give detailed entries for significant items and brief entries for minor ones. Include all items discussed in the text, but keep minor entries concise to stay within output limits.

---

{highlight_analysis_nudge}

__CLOSING__

If you don't recognize this work or lack sufficient detail to provide accurate information, respond with ONLY this JSON:
{"error": "I don't recognize this work. Please provide more context."}
Do NOT attempt to construct an X-Ray with fabricated or uncertain details.]]

local partial = {
    __SCOPE_LINE__ = [[I'm at {reading_progress}.]],
    __TEXT_SECTION__ = "{book_text_section}",
    __SCOPE_INSTRUCTION__ = "Cover ONLY what's happened up to my current position",
    __FICTION_STATUS__ = [["current_state": {
    "summary": "Where the story stands now — the immediate situation, emotional tone, and narrative momentum.",
    "conflicts": ["Active conflict, tension, or unresolved mystery"],
    "questions": ["Unanswered question the reader is likely thinking about"]
  }]],
    __FICTION_STATUS_GUIDANCE__ = "**Current State**: A paragraph-length summary capturing where things stand, plus active conflicts and open questions.",
    __NONFICTION_STATUS__ = [["current_position": {
    "summary": "Where the argument stands now — what has been established, the current focus, and the intellectual trajectory.",
    "questions_addressed": ["Question or problem being addressed"],
    "building_toward": ["What the author appears to be building toward"]
  }]],
    __NONFICTION_STATUS_GUIDANCE__ = "**Current Position**: A paragraph-length summary of what's been established so far, the current line of inquiry, and where the author seems to be heading.",
    __CLOSING__ = [[CRITICAL: Do not reveal ANYTHING beyond {reading_progress}. This must be completely spoiler-free. Output ONLY valid JSON — no other text. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. All other string values (descriptions, summaries, significance, definitions, connections, etc.) must follow your language instructions.]],
}

local complete = {
    __SCOPE_LINE__ = "Analyzing the complete document.",
    __TEXT_SECTION__ = "{full_document_section}",
    __SCOPE_INSTRUCTION__ = "Cover the ENTIRE document comprehensively, including all events, resolutions, and conclusions",
    __FICTION_STATUS__ = [["conclusion": {
    "summary": "How the story concludes — the resolution, final state of affairs, and lasting impact.",
    "resolutions": ["How major conflict or tension was resolved"],
    "themes_resolved": ["How key theme played out across the entire work"]
  }]],
    __FICTION_STATUS_GUIDANCE__ = "**Conclusion**: A paragraph-length summary of how the story resolves, plus key resolutions and how themes played out across the work.",
    __NONFICTION_STATUS__ = [["conclusion": {
    "summary": "The document's overall conclusions, key findings, and lasting significance.",
    "key_findings": ["Major conclusion or finding"],
    "implications": ["Practical implication, recommendation, or open question"]
  }]],
    __NONFICTION_STATUS_GUIDANCE__ = "**Conclusion**: A paragraph-length summary of the document's overall conclusions and key findings, plus practical implications.",
    __CLOSING__ = [[Output ONLY valid JSON — no other text. Cover the work comprehensively, including all events, resolutions, and conclusions. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. All other string values (descriptions, summaries, significance, definitions, connections, etc.) must follow your language instructions.]],
}

-- Section X-Ray: uses complete-style analysis but scoped to a specific section
local section = {
    __SCOPE_LINE__ = 'Analyzing a specific section of the document.',
    __TEXT_SECTION__ = "{full_document_section}",
    __SCOPE_INSTRUCTION__ = "Cover this section comprehensively. Focus on what appears within the provided text",
    __FICTION_STATUS__ = complete.__FICTION_STATUS__,
    __FICTION_STATUS_GUIDANCE__ = complete.__FICTION_STATUS_GUIDANCE__,
    __NONFICTION_STATUS__ = complete.__NONFICTION_STATUS__,
    __NONFICTION_STATUS_GUIDANCE__ = complete.__NONFICTION_STATUS_GUIDANCE__,
    __CLOSING__ = [[Output ONLY valid JSON — no other text. Cover the section comprehensively. JSON keys must remain in English. Character names, location names, terms, and aliases must be in the same language and script as the source text. All other string values (descriptions, summaries, significance, definitions, connections, etc.) must follow your language instructions.]],
}

return { template = template, partial = partial, complete = complete, section = section }
