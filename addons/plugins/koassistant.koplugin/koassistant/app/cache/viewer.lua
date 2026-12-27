local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")

local Presentation = require("koassistant.app.cache.presentation")
local Regenerate = require("koassistant.app.cache.regenerate")
local deleteCallback = require("koassistant.app.cache.delete")
local showXray = require("koassistant.app.cache.xray")

local function show(self, configuration, ChatGPTViewer, entry, view)
  local file, metadata = view.file, view.metadata
  local inline_prefix = Presentation.indicators(entry, configuration)
  local viewer = ChatGPTViewer:new{
    title = view.title,
    text = inline_prefix and (inline_prefix .. entry.result) or entry.result,
    _cache_content = entry.result,
    sent_book_sources = entry.sent_book_sources,
    simple_view = true,
    configuration = configuration,
    cache_metadata = metadata,
    cache_type_name = view.name,
    on_delete = view.on_delete,
    on_regenerate = view.on_regenerate,
    regenerate_label = view.regenerate_label,
    _plugin = self,
    _ui = self.ui,
    _info_text = view.info_text,
    _artifact_file = file,
    _artifact_key = view.key,
    _artifact_book_title = metadata.book_title,
    _artifact_book_author = metadata.book_author,
    _book_open = (self.ui and self.ui.document ~= nil),
    on_launch_chat = self:_buildLaunchChatCallback(file, metadata.book_title, metadata.book_author, entry.result, view.name),
  }
  UIManager:show(viewer)
end

local function documentType(ActionCache, key)
  local types = {
    _xray_cache = "xray",
    _summary_cache = "summary",
    _analyze_cache = "analyze",
  }
  if type(key) == "string" and key:sub(1, #ActionCache.SECTION_XRAY_PREFIX) == ActionCache.SECTION_XRAY_PREFIX then
    return "section_xray"
  end
  return types[key] or "cache"
end

local function documentInfo(action, data, opts)
  local name, key
  local section = opts and opts.section_label
  if action.cache_as_xray then
    name = section and T(_("Section X-Ray: %1"), section) or "X-Ray"
    key = "_xray_cache"
  elseif action.cache_as_analyze then
    name = section and T(_("Section Analysis: %1"), section) or _("Analysis")
    key = "_analyze_cache"
  elseif action.cache_as_summary then
    name = section and T(_("Section Summary: %1"), section) or _("Summary")
    key = "_summary_cache"
  else
    return
  end
  if section then key = opts.section_key end
  local info = { name = name, key = key, data = data }
  if opts then
    info.file = opts.file
    info.book_title = opts.book_title
    info.book_author = opts.book_author
    if action.cache_as_xray and opts.skip_stale_popup then info.skip_stale_popup = true end
  end
  return info
end

return function(AskGPT, configuration, buildBookMetadata, getRawDocProps)
  local regenerateAction = Regenerate.forAction(configuration, buildBookMetadata, getRawDocProps)

  function AskGPT:showCacheViewer(cache_info)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local ActionCache = require("koassistant_action_cache")
    local kind = documentType(ActionCache, cache_info.key)
    local title, metadata, progress = Presentation.describe(cache_info.name, cache_info.data, cache_info, self.ui, kind)
    local view = {
      title = title,
      metadata = metadata,
      info_text = Presentation.info(cache_info.data, progress),
      file = cache_info.file or (self.ui and self.ui.document and self.ui.document.file),
      key = cache_info.key,
      name = cache_info.name,
    }
    if view.file then
      view.on_delete = deleteCallback(self, ActionCache, view.file, view.key, view.name, true)
      view.on_regenerate = Regenerate.document(self, view.key)
    end

    if kind == "xray" or kind == "section_xray" then
      if showXray(self, configuration, cache_info, metadata, view.info_text, view.on_delete, ActionCache) then return end
    end
    show(self, configuration, ChatGPTViewer, cache_info.data, view)
  end

  function AskGPT:viewCachedAction(action, action_id, cached_entry, opts)
    local document = documentInfo(action, cached_entry, opts)
    if document then
      self:showCacheViewer(document)
      return
    end

    -- Look up full action definition if we got a minimal stub (e.g., from artifact browser)
    if action_id and not action.id and self.action_service then
      local full_action = self.action_service:getAction("book", action_id)
      if full_action then
        action = full_action
      end
    end

    -- Generic viewer for per-action caches (e.g., Recap)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local action_name = action.text or action_id
    local section = opts and opts.section_label
    local name = section and T(_("Section %1: %2"), action_name, section) or action_name
    local title, metadata, progress = Presentation.describe(name, cached_entry, opts, self.ui, action_id)
    local view = {
      title = title,
      metadata = metadata,
      info_text = Presentation.info(cached_entry, progress),
      file = (opts and opts.file) or (self.ui and self.ui.document and self.ui.document.file),
      key = action_id,
      name = action_name,
    }
    if view.file then
      local ActionCache = require("koassistant_action_cache")
      local key = (opts and opts.section_key) or action_id
      view.on_delete = deleteCallback(self, ActionCache, view.file, key, section and title or action_name, false)
    end
    view.on_regenerate, view.regenerate_label =
        regenerateAction(self, action, action_id, cached_entry, view.file, metadata, opts)
    show(self, configuration, ChatGPTViewer, cached_entry, view)
  end
end
