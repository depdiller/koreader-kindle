local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Presentation = require("koassistant.app.cache.presentation")
local checkStaleness = require("koassistant.app.cache.staleness")

local function lastVisiblePage(doc)
  local total = doc.info.number_of_pages or 0
  if doc.hasHiddenFlows and doc:hasHiddenFlows() then
    for page = total, 1, -1 do
      if doc:getPageFlow(page) == 0 then return page end
    end
  else
    return total
  end
end

-- Page numbers may have changed since generation after a font size change.
local function sectionScope(cache_info, doc)
  local scope_start = cache_info.data.scope_start_page
  local scope_end = cache_info.data.scope_end_page
  local scope_summary = cache_info.data.scope_page_summary
  local start_xp = cache_info.data.scope_start_xpointer
  if doc and doc.getPageFromXPointer and start_xp then
    local end_xp = cache_info.data.scope_end_xpointer
    scope_start = doc:getPageFromXPointer(start_xp) or scope_start
    if end_xp then
      local new_end = doc:getPageFromXPointer(end_xp)
      if new_end then scope_end = new_end - 1 end
    else
      scope_end = lastVisiblePage(doc) or scope_end
    end
    -- Convert to visible page numbers for display
    local vis_start = doc.getPageNumberInFlow and doc:getPageNumberInFlow(scope_start) or scope_start
    local vis_end = doc.getPageNumberInFlow and doc:getPageNumberInFlow(scope_end) or scope_end
    scope_summary = T(_("pp %1–%2"), vis_start, vis_end)
  end
  return {
    label = cache_info.data.scope_label,
    start_page = scope_start,
    end_page = scope_end,
    page_summary = scope_summary,
    cache_key = cache_info.key,
  }
end

local function metadata(self, configuration, cache_info, cache_metadata, info_popup_text, ActionCache)
  local features = configuration and configuration.features or {}
  local browser_metadata = {
    title = cache_metadata.book_title,
    book_author = cache_metadata.book_author,
    progress = cache_info.data.full_document and "Complete"
        or (cache_info.data.progress_decimal and
        (math.floor(cache_info.data.progress_decimal * 100 + 0.5) .. "%")),
    model = cache_info.data.model,
    timestamp = cache_info.data.timestamp,
    book_file = cache_info.file or (self.ui and self.ui.document and self.ui.document.file),
    enable_emoji = features.enable_emoji_icons == true,
    cache_metadata = cache_metadata,
    configuration = configuration,
    plugin = self,
    -- Pre-computed display strings for Full View and Info dialog
    source_label = ActionCache.describeBookSource(cache_info.data),
    sent_book_sources = cache_info.data.sent_book_sources,
    formatted_date = cache_info.data.timestamp and Presentation.date(cache_info.data.timestamp),
    previous_progress = cache_info.data.previous_progress_decimal and
        (math.floor(cache_info.data.previous_progress_decimal * 100 + 0.5) .. "%"),
    progress_decimal = cache_info.data.progress_decimal,
    full_document = cache_info.data.full_document,
    used_reasoning = cache_info.data.used_reasoning,
    web_search_used = cache_info.data.web_search_used,
    info_popup_text = info_popup_text,
  }
  if cache_metadata.cache_type == "section_xray" and cache_info.data.scope_label then
    browser_metadata.scope = sectionScope(cache_info, self.ui and self.ui.document)
    browser_metadata.progress = "Complete"
    browser_metadata.full_document = true
  end
  return browser_metadata
end

return function(self, configuration, cache_info, cache_metadata, info_popup_text, on_delete, ActionCache)
  local XrayParser = require("koassistant_xray_parser")
  if not XrayParser.isJSON(cache_info.data.result) then return false end
  local parsed = XrayParser.parse(cache_info.data.result)
  if not parsed then return false end

  local XrayBrowser = require("koassistant_xray_browser")
  local browser_metadata = metadata(self, configuration, cache_info, cache_metadata, info_popup_text, ActionCache)
  -- Pass ui only when the open book matches the artifact's book
  -- Cross-book viewing (artifact browser) must not use the open book's document
  local browser_ui = self.ui
  if browser_ui and browser_ui.document then
    local open_file = browser_ui.document.file
    local artifact_file = browser_metadata.book_file
    if open_file and artifact_file and open_file ~= artifact_file then
      browser_ui = nil
    end
  end
  XrayBrowser:show(parsed, browser_metadata, browser_ui, on_delete, cache_info.navigate_to)
  checkStaleness(self, XrayBrowser, browser_ui, cache_info)
  return true
end
