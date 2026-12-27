local _ = require("koassistant_gettext")
local Dialogs = require("koassistant_dialogs")

local viewCache = require("koassistant.app.cache.picker")
local showCacheActionPopup = require("koassistant.app.cache.popup")
local checkRequirements = require("koassistant.app.cache.requirements")
local installViewer = require("koassistant.app.cache.viewer")

-- Bind configuration to the class being installed. A later plugin load
-- can reuse these modules without redirecting outstanding chat callbacks.
return function(AskGPT, configuration, buildBookMetadata, getRawDocProps)
  AskGPT.viewCache = viewCache
  AskGPT.showCacheActionPopup = showCacheActionPopup
  AskGPT._checkRequirements = checkRequirements
  installViewer(AskGPT, configuration, buildBookMetadata, getRawDocProps)

  --- Build a callback for launching a new book chat from an artifact viewer.
  --- Opens the input dialog in book context so the user can ask about the artifact.
  --- @param artifact_file string The book file path
  --- @param artifact_book_title string The book title
  --- @param artifact_book_author string The book author
  --- @return function|nil The callback, or nil if no file
  function AskGPT:_buildLaunchChatCallback(artifact_file, artifact_book_title, artifact_book_author, artifact_content, artifact_type_name)
    if not artifact_file then return nil end
    local self_ref = self
    return function(user_question)
      self_ref:updateConfigFromSettings()

      -- Build a fresh config copy for the chat (book context)
      local config_copy = {}
      for k, v in pairs(configuration) do config_copy[k] = v end
      config_copy.features = {}
      for k, v in pairs(configuration.features or {}) do config_copy.features[k] = v end
      config_copy.features.is_general_context = nil
      config_copy.features.is_book_context = true
      config_copy.features.is_multi_book_context = nil

      local book_metadata = {
        title = artifact_book_title or "Unknown",
        author = artifact_book_author or "",
        file = artifact_file,
      }
      config_copy.features.book_metadata = book_metadata

      Dialogs.launchArtifactChat(user_question, artifact_content or "", artifact_type_name or _("Artifact"), self_ref.ui, config_copy, self_ref, book_metadata)
    end
  end
end
