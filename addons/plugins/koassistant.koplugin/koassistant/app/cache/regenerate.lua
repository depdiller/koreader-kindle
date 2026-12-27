local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local Dialogs = require("koassistant_dialogs")
local NetworkMgr = require("ui/network/manager")

local Regenerate = {}
local document_actions = {
  _summary_cache = "summarize_full_document",
  _analyze_cache = "analyze_full_document",
}

function Regenerate.document(self, key)
  local id = document_actions[key]
  if id and self.ui and self.ui.document then
    return function()
      local action = self.action_service:getAction("book", id)
      if action and not self:_checkRequirements(action) then
        self._file_dialog_row_cache = { file = nil, rows = nil }
        self:_executeBookLevelActionDirect(action, id)
      end
    end
  end
end

local function openBook(self, action, id)
  return function()
    if self:_checkRequirements(action) then return end
    self._file_dialog_row_cache = { file = nil, rows = nil }
    if action.source_selection then
      self:_showUnifiedActionPopup(action, id, {
        on_execute = function(popup_state)
          self:_executeBookLevelActionDirect(action, id, { source_mode = popup_state.source })
        end,
      })
    else
      self:_executeBookLevelActionDirect(action, id)
    end
  end
end

local function label(ui, action, cached_entry)
  if not action.use_reading_progress then return _("Regenerate") end
  local ContextExtractor = require("koassistant_context_extractor")
  local progress = ContextExtractor:new(ui):getReadingProgress()
  if progress.decimal > (cached_entry.progress_decimal or 0) + 0.01 then
    return T(_("Update to %1"), progress.formatted)
  end
  return _("Redo")
end

local function executeOnline(self, action, configuration)
  self:ensureInitialized()
  self:updateConfigFromSettings()
  local config_copy = {}
  for k, v in pairs(configuration or {}) do
    config_copy[k] = v
  end
  config_copy.features = {}
  for k, v in pairs((configuration or {}).features or {}) do
    config_copy.features[k] = v
  end
  Dialogs.executeDirectAction(self.ui, action,
      config_copy.features.book_context or "", config_copy, self)
end

local function closedBook(self, action, file, metadata, configuration, buildBookMetadata, getRawDocProps)
  local title, author = metadata.book_title, metadata.book_author
  return function()
    if self:_checkRequirements(action) then return end
    self._file_dialog_row_cache = { file = nil, rows = nil }
    -- Set up context flags (same as executeFileBrowserAction)
    -- Required for cache_file resolution in handlePredefinedPrompt
    local bt = title or "Unknown"
    local ba = author or ""
    configuration.features = configuration.features or {}
    configuration.features.is_general_context = nil
    configuration.features.is_book_context = true
    configuration.features.is_multi_book_context = nil
    configuration.features.book_metadata = buildBookMetadata(bt, ba, file, getRawDocProps(file))
    local book_ctx = string.format("Title: %s.", bt)
    if ba ~= "" then
      book_ctx = book_ctx .. string.format(" Author: %s.", ba)
    end
    configuration.features.book_context = book_ctx
    NetworkMgr:runWhenOnline(function()
      executeOnline(self, action, configuration)
    end)
  end
end

-- Resolve the file and callbacks when opening the viewer, not on a later tap.
function Regenerate.forAction(configuration, buildBookMetadata, getRawDocProps)
  return function(self, action, id, cached_entry, file, metadata, opts)
    if not action.use_response_caching or (opts and opts.section_key) then return end
    if self.ui and self.ui.document then
      return openBook(self, action, id), label(self.ui, action, cached_entry)
    elseif file then
      local Actions = require("prompts/actions")
      if not Actions.requiresOpenBook(action) then
        return closedBook(self, action, file, metadata, configuration, buildBookMetadata, getRawDocProps),
            _("Regenerate")
      end
    end
  end
end

return Regenerate
