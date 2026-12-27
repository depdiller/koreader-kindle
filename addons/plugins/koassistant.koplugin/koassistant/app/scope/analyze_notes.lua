local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local Progress = require("koassistant.app.scope.progress")
local actionDialog = require("koassistant.app.scope.action_dialog")

--- Show Analyze Notes scope popup: choose between "to %" (spoiler guardrails) or "complete" (no restrictions).
--- Analyze Notes is highlights-based (pseudo-update): all highlights are sent regardless of position,
--- but the prompt instructs "do not spoil beyond X%." Complete mode sets progress to 100%.
--- @param action table: The action definition
--- @param action_id string: The action ID
--- @param on_update function: Callback to execute normal (to reading position) action
--- @param cached_entry table|nil: Existing cached entry, or nil if no cache
return function(self, action, action_id, on_update, cached_entry)
  local action_name = action.text or action_id
  local progress = Progress.current(self.ui)
  local partial = progress and progress.decimal < 0.995
  local add, show = actionDialog()
  local title = action_name

  local function complete()
    self:_executeBookLevelActionDirect(action, action_id, { complete_analysis = true })
  end

  if not cached_entry or not cached_entry.result then
    if self:_checkRequirements(action) then return end
    if partial then
      add(T(_("Generate %1 (to %2)"), action_name, progress.formatted), on_update)
    end
    add(T(_("Generate %1 (complete)"), action_name), complete)
  else
    title = action_name .. Progress.cached(cached_entry)
    add(T(_("View %1"), title), function()
      self:viewCachedAction(action, action_id, cached_entry, { skip_stale_popup = true })
    end)
    if partial then
      add(Progress.updateLabel(action_name, cached_entry, progress), function()
        if self:_checkRequirements(action) then return end
        on_update()
      end)
    end
    add(T(_("Redo %1 (complete)"), action_name), function()
      if self:_checkRequirements(action) then return end
      complete()
    end)
  end
  add(_("Cancel"))
  show(title)
end
