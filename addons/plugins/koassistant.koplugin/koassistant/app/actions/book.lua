local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template

return function(AskGPT)
  local showArtifacts = require("koassistant.app.actions.artifact_popup")

  --- Helper function to execute book-level actions (X-Ray, Recap, Analyze My Notes)
  --- @param action_id string: The action ID from Actions.book
  function AskGPT:executeBookLevelAction(action_id)
    -- Check if we have a document open
    if not self.ui or not self.ui.document then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = _("Please open a book first")
      })
      return
    end

    -- Get the action from ActionService instance (includes user overrides)
    local action = self.action_service:getAction("book", action_id)
    if not action then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = T(_("Action '%1' not found"), action_id)
      })
      return
    end

    -- Block actions when declared requirements are unmet
    if self:_checkRequirements(action) then
      return
    end

    -- Cache actions with source_selection: View/Sections/New popup (or direct to unified popup)
    if action.use_response_caching and action.source_selection then
      local ActionCache = require("koassistant_action_cache")
      local file = self.ui and self.ui.document and self.ui.document.file
      local cached = file and ActionCache.get(file, action_id)
      -- Fallback: check document-level cache (migration from pre-per-action cache)
      if not cached or not cached.result then
        if action.cache_as_summary then
          cached = ActionCache.getSummaryCache(file)
        elseif action.cache_as_analyze then
          cached = ActionCache.getAnalyzeCache(file)
        end
      end
      showArtifacts(self, action, action_id, ActionCache, file, cached and cached.result and cached or nil)
      return
    end

    -- For other cache actions (without source_selection): show View/Update popup
    if action.use_response_caching then
      local self_ref = self
      self:showCacheActionPopup(action, action_id, function()
        self_ref:_executeBookLevelActionDirect(action, action_id)
      end)
      return
    end

    -- Unified popup for source_selection actions (scope + source in one dialog)
    if action.source_selection then
      local self_ref = self
      self:_showUnifiedActionPopup(action, action_id, {
        on_execute = function(popup_state)
          self_ref:_executeBookLevelActionDirect(action, action_id, { source_mode = popup_state.source })
        end,
      })
      return
    end

    self:_executeBookLevelActionDirect(action, action_id)
  end
end
