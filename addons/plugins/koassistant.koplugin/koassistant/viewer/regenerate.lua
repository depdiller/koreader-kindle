local Notification = require("ui/widget/notification")
local Screen = require("device").screen
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(ChatGPTViewer)
  function ChatGPTViewer:showRegenerateFreshDialog()
    -- Show confirmation dialog for clearing cache and regenerating from scratch
    local history = self._message_history or self.original_history
    if not history or not history.cache_action_id then
      UIManager:show(Notification:new{
        text = _("No cached action to clear"),
        timeout = 2,
      })
      return
    end

    local document_path = self.configuration and self.configuration.document_path
    if not document_path or document_path == "__GENERAL_CHATS__" or document_path == "__MULTI_BOOK_CHATS__" then
      UIManager:show(Notification:new{
        text = _("Cache only applies to book actions"),
        timeout = 2,
      })
      return
    end

    local action_id = history.cache_action_id
    local cached_progress = history.cached_progress or "?"

    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    dialog = ButtonDialog:new{
      title = _("Regenerate Fresh"),
      text = T(_("This response was updated from a cached analysis at %1.\n\nClearing the cache will extract and send all book text again on next run, which uses more tokens.\n\nClear cache for this action?"), cached_progress),
      buttons = {
        {
          {
            text = _("Cancel"),
            callback = function()
              UIManager:close(dialog)
            end,
          },
          {
            text = _("Clear & Close"),
            callback = function()
              UIManager:close(dialog)
              -- Clear the cache for this action
              local ok, ActionCache = pcall(require, "koassistant_action_cache")
              if ok and ActionCache then
                local success = ActionCache.clear(document_path, action_id)
                if success then
                  UIManager:show(Notification:new{
                    text = _("Cache cleared. Run the action again for fresh analysis."),
                    timeout = 3,
                  })
                  -- Close the viewer
                  self:onClose()
                else
                  UIManager:show(Notification:new{
                    text = _("Failed to clear cache"),
                    timeout = 2,
                  })
                end
              else
                UIManager:show(Notification:new{
                  text = _("Cache module not available"),
                  timeout = 2,
                })
              end
            end,
          },
        },
      },
    }
    UIManager:show(dialog)
  end

  -- Show pin/star dialog popup
  function ChatGPTViewer:showPinStarDialog(anchor, parent)
    -- Check current state
    local is_pinned = false
    if self.get_pin_state then
        is_pinned = self.get_pin_state()
    end
    local is_starred = false
    if self.get_star_state then
        is_starred = self.get_star_state()
    end

    local pin_text = is_pinned and _("Unpin Artifact") or _("Pin as Artifact")
    local star_text = is_starred
        and ("\u{2605} " .. _("Unstar Conversation"))
        or ("\u{2606} " .. _("Star Conversation"))

    self:showActionsMenu(anchor, {
      {{ id = "pin", text = pin_text, callback = function() self.pin_callback(self) end,
          enabled = self.pin_callback ~= nil }},
      {{ id = "star", text = star_text, callback = function() self.star_callback(self) end,
          enabled = self.star_callback ~= nil }},
    }, Screen:scaleBySize(256), nil, false, parent)
  end
end
