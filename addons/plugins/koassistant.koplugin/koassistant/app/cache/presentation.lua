local _ = require("koassistant_gettext")

local formatRelativeTime = require("koassistant.app.cache.relative_time")
local Presentation = {}

-- Prefer the artifact's book when the browser points to a different file.
function Presentation.describe(name, data, opts, ui, cache_type)
  local book_title, book_author
  if opts then
    book_title = opts.book_title
    book_author = opts.book_author
  end
  if not book_title and ui then
    local props = ui.doc_props
    if props then
      book_title = props.display_title or props.title
      book_author = book_author or props.authors
    end
  end
  local progress_str
  if data.progress_decimal and data.progress_decimal < 1.0 then
    progress_str = math.floor(data.progress_decimal * 100 + 0.5) .. "%"
  end
  local title = name
  if progress_str then
    title = title .. " (" .. progress_str .. ")"
  end
  if book_title then
    title = title .. " - " .. book_title
  end
  local metadata = {
    cache_type = cache_type,
    book_title = book_title,
    book_author = book_author,
    progress_decimal = data.progress_decimal,
    model = data.model,
    timestamp = data.timestamp,
    used_annotations = data.used_annotations,
    used_book_text = data.used_book_text,
    scope_label = data.scope_label,
    scope_page_summary = data.scope_page_summary,
  }
  return title, metadata, progress_str
end

--- Format a date with optional relative time suffix
--- @param timestamp number Unix timestamp
--- @return string Formatted date string (e.g., "2026-02-10 (3d ago)")
local function formatDateWithRelative(timestamp)
  if not timestamp then return "" end
  local date_str = os.date("%Y-%m-%d", timestamp)
  local relative = formatRelativeTime(timestamp)
  if relative ~= "" then
    date_str = date_str .. " (" .. relative .. ")"
  end
  return date_str
end

--- Build info popup text for artifact viewer (labeled lines for Info button popup).
--- @param cached_entry table: Cache entry with progress_decimal, model, timestamp, etc.
--- @param progress_str string|nil: Pre-formatted progress string (e.g., "45%")
--- @return string: Multi-line info text for InfoMessage popup
local function buildInfoPopupText(cached_entry, progress_str)
  local info_lines = {}
  if progress_str then
    local progress_label = progress_str
    if cached_entry.previous_progress_decimal then
      progress_label = progress_label .. " (" .. _("updated from") .. " "
          .. math.floor(cached_entry.previous_progress_decimal * 100 + 0.5) .. "%)"
    end
    table.insert(info_lines, _("Progress:") .. " " .. progress_label)
  end
  table.insert(info_lines, _("Source:") .. " " .. require("koassistant_action_cache").describeBookSource(cached_entry))
  if cached_entry.model then
    table.insert(info_lines, _("Model:") .. " " .. cached_entry.model)
  end
  if cached_entry.timestamp then
    table.insert(info_lines, _("Date:") .. " " .. formatDateWithRelative(cached_entry.timestamp))
  end
  if cached_entry.language then
    table.insert(info_lines, _("Language:") .. " " .. cached_entry.language)
  end
  if cached_entry.used_reasoning then
    table.insert(info_lines, _("Reasoning:") .. " " .. _("Yes"))
  end
  if cached_entry.web_search_used then
    table.insert(info_lines, _("Web search:") .. " " .. _("Yes"))
  end
  return table.concat(info_lines, "\n")
end

--- Build inline indicator text for reasoning/web search usage (matching chat viewer style).
--- Respects show_reasoning_indicator and show_web_search_indicator settings.
--- @param cached_entry table: Cache entry with used_reasoning, web_search_used
--- @param config table|nil: Configuration with features settings
--- @return string|nil: Indicator text to prepend, or nil if no indicators
local function buildInlineIndicators(cached_entry, config)
  local indicators = {}
  local features = config and config.features
  -- Default to showing indicators (matching chat viewer defaults)
  local show_reasoning = not features or features.show_reasoning_indicator ~= false
  local show_web_search = not features or features.show_web_search_indicator ~= false
  if show_reasoning and cached_entry.used_reasoning then
    table.insert(indicators, "*[Reasoning/Thinking was used]*")
  end
  if show_web_search and cached_entry.web_search_used then
    table.insert(indicators, "*[Web search was used]*")
  end
  -- Show unavailable data notice (same format as chat viewer's MessageHistory)
  if cached_entry.unavailable_data_text then
    table.insert(indicators, "*Response generated without: " .. cached_entry.unavailable_data_text .. "*")
  end
  if #indicators > 0 then
    return table.concat(indicators, "\n") .. "\n\n"
  end
  return nil
end

function Presentation.detail(progress, timestamp)
  local parts = {}
  if progress and progress < 1.0 then
    table.insert(parts, math.floor(progress * 100 + 0.5) .. "%")
  end
  local relative = formatRelativeTime(timestamp)
  if relative ~= "" then table.insert(parts, relative) end
  if #parts == 0 then return "" end
  return " (" .. table.concat(parts, ", ") .. ")"
end

Presentation.date = formatDateWithRelative
Presentation.info = buildInfoPopupText
Presentation.indicators = buildInlineIndicators
return Presentation
