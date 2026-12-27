local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local actionDialog = require("koassistant.app.scope.action_dialog")
local Progress = require("koassistant.app.scope.progress")

local function matchingSections(cache, file, doc, add, view)
  if not file or not doc then return end
  for _idx, sec in ipairs(cache.findMatchingSections(file, doc)) do
    local page = cache.reconvertPageSummary(sec.data, doc)
    local detail = Progress.section(page, sec.data)
    add(T(_("View \"%1\""), sec.label) .. detail, function()
      view(sec)
    end)
  end
end

local function sectionCommands(plugin, cache, file, add, action, opts)
  if not file then return end
  local count = cache.getSectionXrayCount(file)
  if count > 0 then
    add(T(_("View Section X-Rays (%1)"), count), function()
      plugin:_showSectionXrayList(opts)
    end)
  end
  local ui = plugin.ui
  if ui and ui.toc and ui.toc.toc and #ui.toc.toc > 0 then
    add(_("Generate Section X-Ray…"), function()
      plugin:_showSectionPicker(action)
    end)
  end
end

--- Show X-Ray scope popup: choose between partial (to reading position) or full-document X-Ray.
--- Handles two cases: no cache (generate options), cached (view/update/redo/sections).
--- @param action table: The action definition
--- @param action_id string: The action ID
--- @param on_update function: Callback to execute partial (to reading position) action
--- @param cached_entry table|nil: Existing cached entry, or nil if no cache
return function(self, action, action_id, on_update, cached_entry, opts)
  local action_name = action.text or action_id
  local current_progress = Progress.current(self.ui)
  local add, show = actionDialog()
  local title = action_name
  local update_text
  if not cached_entry or not cached_entry.result then
    if self:_checkRequirements(action) then return end
    local generate_partial_label
    if current_progress then
      generate_partial_label = T(_("Generate %1 (to %2)"), action_name, current_progress.formatted)
    else
      generate_partial_label = T(_("Generate %1"), action_name)
    end
    add(generate_partial_label, on_update)
    add(T(_("Generate Complete %1"), action_name), function()
      self:_executeBookLevelActionDirect(action, action_id, { full_document = true })
    end)
  else
    title = action_name .. Progress.cached(cached_entry)
    update_text = Progress.updateLabel(action_name, cached_entry, current_progress)
    add(T(_("View %1"), title), function()
      self:viewCachedAction(action, action_id, cached_entry, { skip_stale_popup = true })
    end)
  end

  local cache = require("koassistant_action_cache")
  local doc = self.ui and self.ui.document
  local file = (doc and doc.file) or (opts and opts.file)
  matchingSections(cache, file, doc, add, function(sec)
    self:viewCachedAction(action, action_id, sec.data, {
      skip_stale_popup = true,
      section_key = sec.key,
      section_label = sec.label,
    })
  end)

  if update_text then
    add(update_text, function()
      if self:_checkRequirements(action) then return end
      on_update()
    end)
    -- Avoid a duplicate full update when the current position already rounds to 100%.
    if not current_progress or current_progress.decimal < 0.995 then
      add(T(_("Update %1 (to %2)"), action_name, "100%"), function()
        if self:_checkRequirements(action) then return end
        self:_executeBookLevelActionDirect(action, action_id, { update_to_full = true })
      end)
    end
  end
  sectionCommands(self, cache, file, add, action, opts)
  add(_("Cancel"))
  show(title)
end
