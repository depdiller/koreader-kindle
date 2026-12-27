local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local InfoMessage = require("ui/widget/infomessage")

-- The document and per-action stores use different deletion APIs.
return function(self, ActionCache, file, key, name, document)
  return function()
    local clear
    if document then
      clear = ActionCache.clearArtifact
    else
      clear = ActionCache.clear
    end
    if not clear(file, key) then
      UIManager:show(InfoMessage:new{ text = _("Failed to clear cache"), timeout = 2 })
      return false
    end
    -- Invalidate the row cache only after storage confirms deletion.
    self._file_dialog_row_cache = { file = nil, rows = nil }
    local message = document and Notification or require("ui/widget/notification")
    UIManager:show(message:new{
      text = T(_("%1 deleted"), name),
      timeout = 2,
    })
  end
end
