local UIConstants = require("koassistant_ui.constants")
local Library = require("koassistant.editors.prompts.library")
local Commands = require("koassistant.editors.prompts.commands")
local BuiltinSettings = require("koassistant.editors.prompts.builtin_settings")
local ContextRules = require("koassistant.editors.prompts.context_rules")
local Contexts = require("koassistant.editors.prompts.contexts")
local ActionMenu = require("koassistant.editors.prompts.action_menu")
local MenuOptions = require("koassistant.editors.prompts.menu_options")
local Gestures = require("koassistant.editors.prompts.gestures")
local Details = require("koassistant.editors.prompts.details")
local Identity = require("koassistant.editors.wizard.identity")
local Behavior = require("koassistant.editors.wizard.behavior")
local Prompt = require("koassistant.editors.wizard.prompt")
local Advanced = require("koassistant.editors.wizard.advanced")
local Placeholders = require("koassistant.editors.wizard.placeholders")
local ViewMode = require("koassistant.editors.prompts.view_mode")
local WebSearch = require("koassistant.editors.prompts.web_search")
local Summary = require("koassistant.editors.reasoning.summary")
local Thinking = require("koassistant.editors.reasoning.thinking")
local Anthropic = require("koassistant.editors.reasoning.anthropic")
local Openai = require("koassistant.editors.reasoning.openai")
local Gemini = require("koassistant.editors.reasoning.gemini")
local Models = require("koassistant.editors.wizard.models")
local Dialogs = require("koassistant.editors.quick.dialogs")
local Providers = require("koassistant.editors.reasoning.providers")
local BuiltinBehavior = require("koassistant.editors.quick.builtin_behavior")
local BuiltinModels = require("koassistant.editors.quick.builtin_models")
local CustomBehavior = require("koassistant.editors.quick.custom_behavior")
local CustomTemperature = require("koassistant.editors.quick.custom_temperature")
local CustomModels = require("koassistant.editors.quick.custom_models")
local Utilities = require("koassistant.editors.sorting.utilities")
local QuickSettings = require("koassistant.editors.sorting.quick_settings")
local Navigation = require("koassistant.editors.sorting.navigation")
local Highlight = require("koassistant.editors.sorting.highlight")
local QuickActions = require("koassistant.editors.sorting.quick_actions")
local FileBrowser = require("koassistant.editors.sorting.file_browser")
local DictionaryPopup = require("koassistant.editors.sorting.dictionary_popup")
local InputActions = require("koassistant.editors.sorting.input_actions")

local PromptsManager = {
    loadPrompts = Library.loadPrompts,
    setPromptEnabled = Library.setPromptEnabled,
    duplicateAction = Commands.duplicateAction,
    addPrompt = Commands.addPrompt,
    updatePrompt = Commands.updatePrompt,
    deletePrompt = Commands.deletePrompt,
    showBuiltinSettingsEditor = BuiltinSettings.showBuiltinSettingsEditor,
    saveBuiltinOverride = BuiltinSettings.saveBuiltinOverride,
    resetBuiltinOverride = BuiltinSettings.resetBuiltinOverride,
    isGestureCompatibleContext = ContextRules.isGestureCompatibleContext,
    contextIncludesHighlight = ContextRules.contextIncludesHighlight,
    contextIncludesBook = ContextRules.contextIncludesBook,
    canUsePerBookData = ContextRules.canUsePerBookData,
    getDefaultSystemPrompt = ContextRules.getDefaultSystemPrompt,
    canUseTextExtraction = Contexts.canUseTextExtraction,
    getContextInfo = Contexts.getContextInfo,
    showContextSelectorWizard = Contexts.showContextSelectorWizard,
    getContextDisplayName = Contexts.getContextDisplayName,
    _buildActionManagerItems = ActionMenu._buildActionManagerItems,
    _refreshActionManagerMenu = ActionMenu._refreshActionManagerMenu,
    showPromptsMenu = ActionMenu.showPromptsMenu,
    showMenuOptions = MenuOptions.showMenuOptions,
    showResetMenusDialog = MenuOptions.showResetMenusDialog,
    refreshMenu = MenuOptions.refreshMenu,
    isGestureEnabled = Gestures.isGestureEnabled,
    setGestureEnabled = Gestures.setGestureEnabled,
    showPromptDetails = Details.showPromptDetails,
    showPromptEditor = Identity.showPromptEditor,
    showStep1_NameAndContext = Identity.showStep1_NameAndContext,
    showStep2_Behavior = Behavior.showStep2_Behavior,
    showCustomBehaviorInput = Behavior.showCustomBehaviorInput,
    showStep3_ActionPrompt = Prompt.showStep3_ActionPrompt,
    showStep4_Advanced = Advanced.showStep4_Advanced,
    showTemperatureSelector = Advanced.showTemperatureSelector,
    getPlaceholdersForContext = Placeholders.getPlaceholdersForContext,
    showPlaceholderSelectorWizard = Placeholders.showPlaceholderSelectorWizard,
    getViewModeDisplayText = ViewMode.getViewModeDisplayText,
    showViewModeSelector = ViewMode.showViewModeSelector,
    showWebSearchSelector = WebSearch.showWebSearchSelector,
    getReasoningDisplayText = Summary.getReasoningDisplayText,
    getStateReasoningDisplayText = Summary.getStateReasoningDisplayText,
    showThinkingSelector = Thinking.showThinkingSelector,
    showThinkingBudgetSelector = Thinking.showThinkingBudgetSelector,
    showAnthropicReasoningConfig = Anthropic.showAnthropicReasoningConfig,
    showAnthropicBudgetSelector = Anthropic.showAnthropicBudgetSelector,
    showAnthropicEffortSelector = Anthropic.showAnthropicEffortSelector,
    showOpenAIReasoningConfig = Openai.showOpenAIReasoningConfig,
    showGeminiReasoningConfig = Gemini.showGeminiReasoningConfig,
    showProviderSelector = Models.showProviderSelector,
    showModelSelector = Models.showModelSelector,
    showCustomModelInput = Models.showCustomModelInput,
    showBuiltinSettingsDialog = Dialogs.showBuiltinSettingsDialog,
    showCustomQuickSettings = Dialogs.showCustomQuickSettings,
    showCustomQuickSettingsDialog = Dialogs.showCustomQuickSettingsDialog,
    showPerProviderReasoningMenu = Providers.showPerProviderReasoningMenu,
    showBuiltinBehaviorSelector = BuiltinBehavior.showBuiltinBehaviorSelector,
    showBuiltinCustomBehaviorInput = BuiltinBehavior.showBuiltinCustomBehaviorInput,
    showBuiltinTemperatureSelector = BuiltinBehavior.showBuiltinTemperatureSelector,
    showBuiltinProviderSelector = BuiltinModels.showBuiltinProviderSelector,
    showBuiltinModelSelector = BuiltinModels.showBuiltinModelSelector,
    showBuiltinCustomModelInput = BuiltinModels.showBuiltinCustomModelInput,
    showCustomNameEditor = CustomBehavior.showCustomNameEditor,
    showCustomBehaviorQuickSelector = CustomBehavior.showCustomBehaviorQuickSelector,
    showCustomBehaviorQuickInput = CustomBehavior.showCustomBehaviorQuickInput,
    showCustomTemperatureSelector = CustomTemperature.showCustomTemperatureSelector,
    showCustomProviderSelector = CustomModels.showCustomProviderSelector,
    showCustomModelSelector = CustomModels.showCustomModelSelector,
    showCustomModelQuickInput = CustomModels.showCustomModelQuickInput,
    _buildQaUtilitiesItems = Utilities._buildQaUtilitiesItems,
    _refreshQaUtilitiesMenu = Utilities._refreshQaUtilitiesMenu,
    showQaUtilitiesManager = Utilities.showQaUtilitiesManager,
    _buildQsMenuItems = QuickSettings._buildQsMenuItems,
    _refreshQsItemsMenu = QuickSettings._refreshQsItemsMenu,
    showQsItemsManager = QuickSettings.showQsItemsManager,
    _showAnchoredMenu = Navigation._showAnchoredMenu,
    _navigateToManager = Navigation._navigateToManager,
    _makeNavButton = Navigation._makeNavButton,
    _confirmAndReset = Navigation._confirmAndReset,
    showOrderItemOptions = Navigation.showOrderItemOptions,
    _buildHighlightMenuItems = Highlight._buildHighlightMenuItems,
    _refreshHighlightMenu = Highlight._refreshHighlightMenu,
    showHighlightMenuManager = Highlight.showHighlightMenuManager,
    showHighlightMenuActionOptions = Highlight.showHighlightMenuActionOptions,
    _buildQuickActionsItems = QuickActions._buildQuickActionsItems,
    _refreshQuickActionsMenu = QuickActions._refreshQuickActionsMenu,
    showQuickActionsManager = QuickActions.showQuickActionsManager,
    _buildFileBrowserItems = FileBrowser._buildFileBrowserItems,
    _refreshFileBrowserMenu = FileBrowser._refreshFileBrowserMenu,
    showFileBrowserActionsManager = FileBrowser.showFileBrowserActionsManager,
    _buildDictionaryPopupItems = DictionaryPopup._buildDictionaryPopupItems,
    _refreshDictionaryPopupMenu = DictionaryPopup._refreshDictionaryPopupMenu,
    showDictionaryPopupManager = DictionaryPopup.showDictionaryPopupManager,
    _buildInputActionsItems = InputActions._buildInputActionsItems,
    _refreshInputActionsMenu = InputActions._refreshInputActionsMenu,
    showInputActionsManager = InputActions.showInputActionsManager,
}

function PromptsManager:new(plugin)
    local o = {
        plugin = plugin,
        width = UIConstants.DIALOG_WIDTH(),
        height = UIConstants.DIALOG_HEIGHT(),
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

function PromptsManager:show()
    self:loadPrompts()
    self:showPromptsMenu()
end

return PromptsManager
