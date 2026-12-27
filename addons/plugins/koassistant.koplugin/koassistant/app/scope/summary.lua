local Dialogs = require("koassistant_dialogs")
local NetworkMgr = require("ui/network/manager")

local Summary = {}

local function available(entry)
  return entry and entry.result and entry.result ~= ""
end

-- Check section and document caches independently so a full summary can be a fallback.
function Summary.read(ui, cache, state)
  local doc = ui and ui.document
  local file = doc and doc.file
  if not file then return {} end

  local section = state.scope == "section" and state.section_entry
  local match
  if section then
    match = cache.findBestSectionForScope(
        file, doc, cache.SECTION_PREFIXES.summary, section.start_page, section.end_page)
  end
  local full = cache.getSummaryCache(file)
  local data = match and match.data
  local result = {}
  if available(full) then
    result.available = true
    result.timestamp = full.timestamp
    result.full_document = true
    result.full_timestamp = full.timestamp
  end
  if available(data) then
    result.available = true
    result.timestamp = data.timestamp
    result.section = true
  end
  return result
end

--- Generate document or section summary cache, then call on_done() on success.
--- Builds book config and delegates to Dialogs.generateSummaryCache.
--- @param on_done function: Called when summary generation succeeds
--- @param section_scope table|nil: Section scope from _buildSectionScope() for section summaries
function Summary.generate(self, configuration, buildBookMetadata, getRawDocProps, on_done, section_scope)
  self:updateConfigFromSettings()
  local config_copy = {}
  for k, v in pairs(configuration or {}) do
    config_copy[k] = v
  end
  config_copy.features = {}
  for k, v in pairs((configuration or {}).features or {}) do
    config_copy.features[k] = v
  end
  config_copy.features.is_book_context = true

  -- Section scope: propagate to config for text extraction scoping and cache saving
  if section_scope then
    config_copy.features._section_scope = section_scope
    config_copy.features._full_document_xray = true  -- Triggers full extraction for section range
  end

  local doc_props = self.ui.doc_props or {}
  local title = doc_props.display_title or doc_props.title or "Unknown"
  local authors = doc_props.authors or ""
  if authors:find("\n") then
    authors = authors:gsub("\n", ", ")
  end
  local doc_file = self.ui and self.ui.document and self.ui.document.file
  local raw_doc_props = getRawDocProps(doc_file) or doc_props
  config_copy.features.book_metadata = buildBookMetadata(title, authors, doc_file, raw_doc_props,
      self.ui and self.ui.document, self.ui and self.ui.doc_settings)

  NetworkMgr:runWhenOnline(function()
    Dialogs.generateSummaryCache(self.ui, config_copy, self, config_copy.features.book_metadata, function(success)
      if success and on_done then
        on_done()
      end
    end, section_scope)
  end)
end

return Summary
