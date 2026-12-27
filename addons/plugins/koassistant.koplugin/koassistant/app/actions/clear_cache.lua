local _ = require("koassistant_gettext")

return function(AskGPT)
  --- Clear action cache for the current book
  -- Called from Settings → Advanced → Book Text Extraction → Clear Action Cache
  function AskGPT:clearActionCache()
    local InfoMessage = require("ui/widget/infomessage")
    local UIManager = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local ActionCache = require("koassistant_action_cache")

    -- Check if we're in reader mode with an open book
    local ui = self.ui
    if not ui or not ui.document or not ui.document.file then
      UIManager:show(InfoMessage:new{
        text = _("No book is currently open.\n\nOpen a book first, then use this option to clear its cached action responses."),
        timeout = 5,
      })
      return
    end

    local document_path = ui.document.file
    if not ActionCache.hasCacheFile(document_path) then
      UIManager:show(InfoMessage:new{
        text = _("No action cache found for this book.\n\nRun an artifact action (X-Ray, Recap, Summarize, etc.) to create a cache."),
        timeout = 3,
      })
      return
    end

    -- Confirm before clearing
    local dialog
    dialog = ButtonDialog:new{
      title = _("Clear Action Cache"),
      text = _("Clear all cached action responses for this book?\n\nThis removes X-Ray, Recap, Summarize, Analyze, and X-Ray (Simple) caches. Next time you run these actions, they will regenerate from scratch."),
      buttons = {
        {
          {
            text = _("Cancel"),
            callback = function()
              UIManager:close(dialog)
            end,
          },
          {
            text = _("Clear Cache"),
            callback = function()
              UIManager:close(dialog)
              local success = ActionCache.clearAll(document_path)
              -- Invalidate file browser row cache
              self._file_dialog_row_cache = { file = nil, rows = nil }
              if success then
                UIManager:show(InfoMessage:new{
                  text = _("Action cache cleared successfully."),
                  timeout = 2,
                })
              else
                UIManager:show(InfoMessage:new{
                  text = _("Failed to clear action cache."),
                  timeout = 3,
                })
              end
            end,
          },
        },
      },
    }
    UIManager:show(dialog)
  end
end
