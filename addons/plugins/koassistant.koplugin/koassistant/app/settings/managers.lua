local PromptsManager = require("koassistant_ui.prompts_manager")

return function(AskGPT)
  function AskGPT:showPromptsManager()
    local prompts_manager = PromptsManager:new(self)
    prompts_manager:show()
  end

  function AskGPT:showHighlightMenuManager()
    local prompts_manager = PromptsManager:new(self)
    prompts_manager:showHighlightMenuManager()
  end

  function AskGPT:showDictionaryPopupManager()
    local prompts_manager = PromptsManager:new(self)
    prompts_manager:showDictionaryPopupManager()
  end

  function AskGPT:showQuickActionsManager()
    local prompts_manager = PromptsManager:new(self)
    prompts_manager:showQuickActionsManager()
  end

  function AskGPT:showQaUtilitiesManager()
    local prompts_manager = PromptsManager:new(self)
    prompts_manager:showQaUtilitiesManager()
  end

  function AskGPT:showQsItemsManager()
    local prompts_manager = PromptsManager:new(self)
    prompts_manager:showQsItemsManager()
  end

  function AskGPT:showFileBrowserActionsManager()
    local prompts_manager = PromptsManager:new(self)
    prompts_manager:showFileBrowserActionsManager()
  end
end
