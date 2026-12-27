return function(AskGPT)
  --- Browse all notebooks gesture handler
  function AskGPT:onKOAssistantBrowseNotebooks()
    local NotebookManager = require("koassistant_notebook_manager")
    local features = self.settings:readSetting("features") or {}
    NotebookManager:showNotebookBrowser({ enable_emoji = features.enable_emoji_icons == true })
    return true
  end

  function AskGPT:onKOAssistantViewCaches()
    self:viewCache()
    return true
  end

  --- Browse notebooks (settings menu callback)
  function AskGPT:showNotebookBrowser()
    local NotebookManager = require("koassistant_notebook_manager")
    local features = self.settings:readSetting("features") or {}
    NotebookManager:showNotebookBrowser({ enable_emoji = features.enable_emoji_icons == true })
  end

  --- Browse artifacts gesture handler
  function AskGPT:onKOAssistantBrowseArtifacts()
    self:showArtifactBrowser()
    return true
  end

  --- Browse artifacts (settings menu callback)
  function AskGPT:showArtifactBrowser()
    local ArtifactBrowser = require("koassistant_artifact_browser")
    local features = self.settings:readSetting("features") or {}
    ArtifactBrowser:showArtifactBrowser({ enable_emoji = features.enable_emoji_icons == true })
  end

  --- Multi-book actions gesture handler
  function AskGPT:onKOAssistantMultiBookActions()
    self:showMultiBookPicker()
    return true
  end

  --- Multi-book actions launcher (settings menu + QS callback)
  function AskGPT:showMultiBookPicker()
    local BookPicker = require("koassistant_book_picker")
    local self_ref = self
    BookPicker:show({
      on_confirm = function(selected_files)
        self_ref:compareSelectedBooks(selected_files)
      end,
    })
  end
end
