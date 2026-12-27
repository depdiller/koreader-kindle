local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local Pages = require("koassistant.app.scope.document_pages")

local Sections = {}

--- Build section scope metadata from a TOC entry.
--- Extracts XPointers for font-size-independent storage (EPUB only), computes page summary.
--- @param entry table TOC entry { start_page, end_page }
--- @param label string Display label
--- @param cache_label string Sanitized label (no colons)
--- @param prefix string Section prefix (e.g., ActionCache.SECTION_XRAY_PREFIX)
--- @return table scope { label, cache_label, start_page, end_page, start_xpointer, end_xpointer, page_summary, cache_key }
function Sections.build(self, entry, label, cache_label, prefix)
  local vis_start = entry.start_page
  local vis_end = entry.end_page
  if self.ui.document.getPageNumberInFlow then
    vis_start = self.ui.document:getPageNumberInFlow(entry.start_page)
    vis_end = self.ui.document:getPageNumberInFlow(entry.end_page)
  end
  local page_summary = T(_("pp %1–%2"), vis_start, vis_end)

  local start_xp, end_xp = Pages.anchors(self.ui.document, entry)

  return {
    label = label,
    cache_label = cache_label,
    start_page = entry.start_page,
    end_page = entry.end_page,
    start_xpointer = start_xp,
    end_xpointer = end_xp,
    page_summary = page_summary,
    cache_key = prefix .. cache_label,
  }
end

--- Generate a Section X-Ray for the given entry.
--- @param action table: The base xray action definition
--- @param entry table: TOC entry { title, start_page, end_page }
--- @param label string: Display label for the section
--- @param cache_label string: Sanitized label for cache key
function Sections.generateXray(self, action, entry, label, cache_label)
  local Actions = require("prompts/actions")
  local ActionCache = require("koassistant_action_cache")

  local scope = self:_buildSectionScope(entry, label, cache_label, ActionCache.SECTION_XRAY_PREFIX)

  -- Clone the xray action and override for section behavior
  local section_action = {}
  for k, v in pairs(action) do section_action[k] = v end

  section_action.id = "section_xray"
  section_action.prompt = Actions.buildSectionXrayPrompt(label, scope.page_summary)
  section_action.doi_prompt = Actions.buildSectionXrayPrompt(label, scope.page_summary, true)
  section_action.complete_prompt = nil
  section_action.doi_complete_prompt = nil
  section_action.update_prompt = nil
  section_action.doi_update_prompt = nil
  section_action.use_reading_progress = false
  section_action.use_response_caching = false
  section_action.cache_as_xray = false
  section_action._section_scope = scope

  self:_executeBookLevelActionDirect(section_action, "section_xray", { section_xray = scope })
end

--- Execute a generic section action (non-X-Ray).
--- Builds scope metadata, clones the action for section behavior, and executes.
--- @param action table The action definition
--- @param action_id string The action ID (e.g., "key_arguments")
--- @param entry table TOC entry { title, start_page, end_page }
--- @param label string Display label for the section
--- @param opts table|nil { source_mode = string } for source_selection actions
function Sections.execute(self, action, action_id, entry, label, opts)
  local ActionCache = require("koassistant_action_cache")

  local cache_label = label:gsub(":", "-")
  local prefix = ActionCache.getSectionPrefix(action_id)
  if not prefix then return end

  local scope = self:_buildSectionScope(entry, label, cache_label, prefix)

  -- Clone the action and override for section behavior
  local section_action = {}
  for k, v in pairs(action) do section_action[k] = v end

  section_action.update_prompt = nil
  section_action.use_reading_progress = false
  section_action.use_response_caching = false
  -- Document cache actions: disable document-level cache writes (section saves via _section_scope)
  section_action.cache_as_summary = false
  section_action.cache_as_analyze = false
  section_action._section_scope = scope

  -- Inject section scope context into the prompt
  if section_action.prompt then
    local scope_line = string.format(
        'This is a section of "{title}"{author_clause}.\nSection: "%s" (%s)\nFocus your analysis on this section only.\n\n',
        label, scope.page_summary)
    section_action.prompt = scope_line .. section_action.prompt
  end

  local exec_opts = { section_scope = scope }
  if opts and opts.source_mode then
    exec_opts.source_mode = opts.source_mode
  elseif action.source_selection then
    -- Section actions for source_selection actions default to full_text
    -- so {document_context_section} resolves with the extracted section text
    exec_opts.source_mode = "full_text"
  end

  self:_executeBookLevelActionDirect(section_action, action_id, exec_opts)
end

return Sections
