local showSourceSelection = require("koassistant.app.scope.source_selection")
local Summary = require("koassistant.app.scope.summary")
local Sections = require("koassistant.app.scope.section_actions")
local Names = require("koassistant.app.scope.section_names")
local Lists = require("koassistant.app.scope.section_lists")

-- Only configuration and metadata access are scoped to one plugin class.
return function(AskGPT, configuration, buildBookMetadata, getRawDocProps)
  AskGPT._showAnalyzeNotesScopePopup = require("koassistant.app.scope.analyze_notes")
  function AskGPT:_showUnifiedActionPopup(action, action_id, opts)
    showSourceSelection(self, configuration, action, action_id, opts)
  end

  function AskGPT:_generateSummaryAndContinue(on_done, section_scope)
    Summary.generate(self, configuration, buildBookMetadata, getRawDocProps, on_done, section_scope)
  end

  AskGPT._showXrayScopePopup = require("koassistant.app.scope.xray_popup")
  AskGPT._showSectionPicker = require("koassistant.app.scope.section_picker")
  AskGPT._showSectionXrayNameInput = Names.xray
  AskGPT._buildSectionScope = Sections.build
  AskGPT._generateSectionXray = Sections.generateXray
  AskGPT._executeSectionAction = Sections.execute
  AskGPT._showSectionNameInput = Names.section
  AskGPT._showSectionList = Lists.show
  AskGPT._showSectionXrayList = Lists.xrays
  AskGPT._showSectionXrayOptions = require("koassistant.app.scope.xray_options")
end
