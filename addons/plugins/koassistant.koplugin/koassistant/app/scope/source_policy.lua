-- Policy is evaluated once per popup. Availability of cached summaries is dynamic.
local Source = {}

local function contains(values, expected)
  for _, value in ipairs(values or {}) do
    if value == expected then return true end
  end
  return false
end

function Source.options(action, features, for_highlight, section_prefix, toc_available)
  local extract = features.enable_book_text_extraction == true
      or contains(features.trusted_providers, features.provider or "")
  return {
    extract = extract,
    required = contains(action.requires, "book_text"),
    show_scope = toc_available and (section_prefix or for_highlight or action.source_selection),
    -- nil would let the radio button default to enabled.
    sections_enabled = section_prefix ~= nil or for_highlight == true,
  }
end

function Source.initial(options)
  return {
    scope = "full",
    source = (options.required or options.extract) and "full_text" or "ai_knowledge",
  }
end

-- Keep an existing preference when changing scope only if the new scope supports it.
function Source.reselect(state, action, options, summary)
  local fallback = options.extract and "full_text" or "ai_knowledge"
  if state.source == "section_summary" then
    if state.scope == "section" then
      if summary.section then state.source = "summary" end
    elseif action.use_summary_cache == true and (summary.available or options.extract) then
      state.source = "summary"
    else
      state.source = fallback
    end
  elseif state.source == "summary" and not summary.available then
    state.source = fallback
  end
end

return Source
