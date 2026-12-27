local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")

local Presentation = require("koassistant.app.cache.presentation")
local Sections = require("koassistant.app.cache.sections")

local function updateLabel(ui, action, name, cached)
  if ui and ui.document then
    local ContextExtractor = require("koassistant_context_extractor")
    local progress = ContextExtractor:new(ui):getReadingProgress()
    if progress.decimal > (cached.progress_decimal or 0) + 0.01 then
      return T(_("Update %1"), name .. " (" .. T(_("to %1"), progress.formatted) .. ")")
    end
  end
  if action.use_reading_progress then
    return T(_("Redo %1"), name)
  end
  return T(_("Regenerate %1"), name)
end

local function addView(buttons, popup, detail, cached, opts)
  table.insert(buttons, {{
    text = T(_("View %1"), popup.name .. detail),
    callback = function()
      popup.close()
      popup.plugin:viewCachedAction(popup.action, popup.id, cached, {
        skip_stale_popup = true,
        file = popup.file,
        book_title = opts and opts.book_title,
        book_author = opts and opts.book_author,
      })
    end,
  }})
end

local function show(popup, cached, on_update, opts)
  local self = popup.plugin
  local buttons = {}
  local detail, command
  if cached then
    detail = Presentation.detail(cached.progress_decimal, cached.timestamp)
    command = updateLabel(self.ui, popup.action, popup.name, cached)
  else
    detail = ""
    command = T(_("Generate %1"), popup.name)
  end

  local ButtonDialog = require("ui/widget/buttondialog")
  local dialog
  popup.close = function() UIManager:close(dialog) end
  local update = {{
    text = command,
    callback = function()
      popup.close()
      if self:_checkRequirements(popup.action) then return end
      on_update()
    end,
  }}

  if cached then
    addView(buttons, popup, detail, cached, opts)
    popup.prefix = popup.cache.getSectionPrefix(popup.id)
  else
    table.insert(buttons, update)
  end
  Sections.matching(buttons, popup, self.ui and self.ui.document, not cached)
  if cached then table.insert(buttons, update) end
  if not cached or Sections.available(self.ui, popup.prefix) then
    Sections.choices(buttons, popup)
  end
  table.insert(buttons, {{ text = _("Cancel"), callback = popup.close }})

  dialog = ButtonDialog:new{
    title = cached and popup.name .. detail or popup.name,
    buttons = buttons,
  }
  UIManager:show(dialog)
end

--- Show a popup for incremental actions that have an existing cached result.
--- Offers "View" (opens cached result) or "Update" (re-runs the action incrementally).
--- Called from executeBookLevelAction(), book chat input, and file browser for actions with use_response_caching.
--- @param action table: The action definition
--- @param action_id string: The action ID
--- @param on_update function: Callback to execute the action (update/re-run)
--- @param opts table|nil: Optional {file, book_title, book_author} fallback for closed-book contexts
return function(self, action, action_id, on_update, opts)
  local file = self.ui and self.ui.document and self.ui.document.file
      or (opts and opts.file)
  if not file then
    on_update()
    return
  end

  local ActionCache = require("koassistant_action_cache")
  local cached = ActionCache.get(file, action_id)

  -- X-Ray actions: always route to scope popup (handles no-cache and cached scenarios)
  if action.cache_as_xray then
    self:_showXrayScopePopup(action, action_id, on_update, cached, opts)
    return
  end

  -- Analyze Notes: route to scope popup for "to %" / "complete" options
  if action_id == "analyze_highlights" then
    self:_showAnalyzeNotesScopePopup(action, action_id, on_update, cached)
    return
  end

  -- Fallback for dual-cached actions: check document cache for migration
  -- (existing users may have document-level cache but no per-action cache)
  if not cached or not cached.result then
    if action.cache_as_summary then
      cached = ActionCache.getSummaryCache(file)
    elseif action.cache_as_analyze then
      cached = ActionCache.getAnalyzeCache(file)
    end
  end
  local prefix
  if not cached or not cached.result then
    prefix = ActionCache.getSectionPrefix(action_id)
    if not Sections.available(self.ui, prefix) then
      if self:_checkRequirements(action) then return end
      on_update()
      return
    end
    cached = nil
  end

  show({
    plugin = self,
    action = action,
    id = action_id,
    name = action.text or action_id,
    file = file,
    cache = ActionCache,
    prefix = prefix,
  }, cached, on_update, opts)
end
