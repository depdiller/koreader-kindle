local _ = require("koassistant_gettext")
local formatRelativeTime = require("koassistant.app.cache.relative_time")

local function cachedLabel(label, timestamp)
  local age = timestamp and formatRelativeTime(timestamp) or ""
  if age ~= "" then return label .. "  (" .. age .. ")" end
  return label
end

local function unavailable(label, reason)
  return label .. "  (" .. reason .. ")"
end

local function generate(label)
  return label .. " (" .. _("one-time, reusable by other actions") .. ")"
end

local function summaryRows(add, state, action, options, summary)
  if options.required then
    add("summary", unavailable(_("Use summary"), _("this action requires text extraction")), false)
  elseif action.use_summary_cache ~= true then
    add("summary", unavailable(_("Use summary"), _("not available for this action")), false)
  elseif state.scope == "section" and state.section_entry then
    if summary.section then
      add("summary", cachedLabel(_("Use section summary"), summary.timestamp), true)
      return
    end
    if summary.full_document then
      add("summary", cachedLabel(_("Use document summary"), summary.full_timestamp), true)
    end
    if options.extract then
      add("section_summary", generate(_("Generate section summary")), true)
    elseif not summary.full_document then
      add("summary", unavailable(_("Use summary"), _("enable text extraction first")), false)
    end
  elseif summary.available then
    add("summary", cachedLabel(_("Use existing summary"), summary.timestamp), true)
  elseif options.extract then
    add("summary", generate(_("Generate summary")), true)
  else
    add("summary", unavailable(_("Use summary"), _("enable text extraction first")), false)
  end
end

return function(state, action, options, summary)
  local rows = {}
  local function add(provider, text, enabled)
    -- If extraction is required, the disabled extraction row still reflects the selection.
    local checked = state.source == provider and (provider ~= "summary" or enabled)
    table.insert(rows, {{
      text = text,
      provider = provider,
      checked = checked,
      enabled = enabled,
    }})
  end

  local extract = _("Extract text")
  if not options.extract then extract = unavailable(extract, _("enable in Settings → Privacy")) end
  add("full_text", extract, options.extract)
  summaryRows(add, state, action, options, summary)
  local knowledge = _("AI knowledge only")
  if options.required then knowledge = unavailable(knowledge, _("this action requires text extraction")) end
  add("ai_knowledge", knowledge, not options.required)
  return rows
end
