local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local formatRelativeTime = require("koassistant.app.cache.relative_time")

local function detail(cached)
  local view_detail = ""
  if cached.progress_decimal or cached.timestamp then
    local parts = {}
    if cached.progress_decimal and cached.progress_decimal < 1.0 then
      table.insert(parts, math.floor(cached.progress_decimal * 100 + 0.5) .. "%")
    end
    local rel_time = formatRelativeTime(cached.timestamp)
    if rel_time ~= "" then
      table.insert(parts, rel_time)
    end
    if #parts > 0 then
      view_detail = " (" .. table.concat(parts, ", ") .. ")"
    end
  end
  return view_detail
end

local function progressLabel(self, cached, action_name)
  local cached_progress = cached.progress_decimal or 0
  local update_text
  if self.ui and self.ui.document then
    local ContextExtractor = require("koassistant_context_extractor")
    local extractor = ContextExtractor:new(self.ui)
    local progress = extractor:getReadingProgress()
    if progress.decimal > cached_progress + 0.01 then
      update_text = T(_("Update %1"), action_name .. " (" .. T(_("to %1"), progress.formatted) .. ")")
    else
      update_text = T(_("Redo %1"), action_name)
    end
  else
    update_text = T(_("Redo %1"), action_name)
  end
  return update_text
end

local function addSections(buttons, cache, file, doc, prefix, view)
  if not prefix or not file or not doc then return end
  for _index, section in ipairs(cache.findMatchingSections(file, doc, prefix)) do
    local page = cache.reconvertPageSummary(section.data, doc)
    local parts = {}
    if page and page ~= "" then table.insert(parts, page) end
    local age = formatRelativeTime(section.data.timestamp)
    if age ~= "" then table.insert(parts, age) end
    local suffix = #parts > 0 and " (" .. table.concat(parts, ", ") .. ")" or ""
    table.insert(buttons, {{
      text = T(_("View \"%1\""), section.label) .. suffix,
      callback = function() view(section) end,
    }})
  end
end

local function chooseSource(self, action, id)
  self:_showUnifiedActionPopup(action, id, {
    on_execute = function(state)
      self:_executeBookLevelActionDirect(action, id, { source_mode = state.source })
    end,
  })
end

local function sectionCount(cache, file, prefix)
  return prefix and file and cache.getSectionCount(file, prefix) or 0
end

return function(self, action, action_id, cache, file, cached)
  local prefix, count
  if not cached then
    prefix = cache.getSectionPrefix(action_id)
    count = sectionCount(cache, file, prefix)
    if count <= 0 then
      chooseSource(self, action, action_id)
      return
    end
  end

  local name = action.text or action_id
  local suffix = cached and detail(cached)
  local ButtonDialog = require("ui/widget/buttondialog")
  local dialog
  local buttons = {}
  local function add(label, callback)
    table.insert(buttons, {{
      text = label,
      callback = function()
        UIManager:close(dialog)
        if callback then callback() end
      end,
    }})
  end
  if cached then
    add(T(_("View %1"), name .. suffix), function()
      self:viewCachedAction(action, action_id, cached, { skip_stale_popup = true, file = file })
    end)
    prefix = cache.getSectionPrefix(action_id)
  end

  addSections(buttons, cache, file, self.ui and self.ui.document, prefix, function(section)
    UIManager:close(dialog)
    local options = {
      skip_stale_popup = true,
      section_key = section.key,
      section_label = section.label,
    }
    -- With a document artifact present the viewer resolves the current book itself.
    if not cached then options.file = file end
    self:viewCachedAction(action, action_id, section.data, options)
  end)

  if cached and action.use_reading_progress then
    add(progressLabel(self, cached, name), function()
      self:_executeBookLevelActionDirect(action, action_id, { source_mode = cached.source_mode })
    end)
  end
  count = count or sectionCount(cache, file, prefix)
  if count > 0 then
    add(string.format("%s (%d)", cache.getSectionGroupName(action_id) or _("Sections"), count), function()
      self:_showSectionList(action, action_id)
    end)
  end
  add(T(_("New %1…"), name), function()
    chooseSource(self, action, action_id)
  end)
  add(_("Cancel"))
  dialog = ButtonDialog:new{ title = name, buttons = buttons }
  UIManager:show(dialog)
end
