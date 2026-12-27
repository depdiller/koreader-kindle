local newDialogClass = require("koassistant.app.quick.dialog")
local showSettings = require("koassistant.app.quick.settings")
local showActions = require("koassistant.app.quick.actions")

return function(AskGPT)
  -- A fresh dialog prototype belongs to this plugin load, never to the module cache.
  local Dialog = newDialogClass()

  function AskGPT:onKOAssistantAISettings(on_close_callback, scroll_offset)
    return showSettings(self, Dialog, on_close_callback, scroll_offset)
  end

  function AskGPT:onKOAssistantQuickActions()
    return showActions(self, Dialog)
  end
end
