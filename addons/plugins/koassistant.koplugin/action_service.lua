-- Public API. Service instances own settings, lazy prompt modules and caches.
local logger = require("logger")
local Catalog = require("koassistant.actions.catalog")
local Custom = require("koassistant.actions.custom")
local Duplicate = require("koassistant.actions.duplicate")
local Prompts = require("koassistant.actions.prompts")
local Order = require("koassistant.actions.order")
local Shortcuts = require("koassistant.actions.shortcuts")
local FileBrowser = require("koassistant.actions.file_browser")
local Input = require("koassistant.actions.input")
local Menus = require("koassistant.actions.menus")

local ActionService = {
    getAllActions = Catalog.getAllActions,
    getAction = Catalog.getAction,
    loadActions = Catalog.loadActions,
    copyAction = Catalog.copyAction,
    addCustomAction = Catalog.addCustomAction,
    expandContexts = Catalog.expandContexts,
    logLoadSummary = Catalog.logLoadSummary,

    migrateCustomActionsOpenBookFlags = Custom.migrateCustomActionsOpenBookFlags,
    setActionEnabled = Custom.setActionEnabled,
    _userActions = Custom._userActions,
    _saveUserActions = Custom._saveUserActions,
    addUserAction = Custom.addUserAction,
    updateUserAction = Custom.updateUserAction,
    deleteUserAction = Custom.deleteUserAction,
    resetUserActions = Custom.resetUserActions,

    generateUniqueDuplicateName = Duplicate.generateUniqueDuplicateName,
    createDuplicateAction = Duplicate.createDuplicateAction,

    getBehaviorVariant = Prompts.getBehaviorVariant,
    buildUserMessage = Prompts.buildUserMessage,
    buildAnthropicSystem = Prompts.buildAnthropicSystem,
    buildFlattenedSystem = Prompts.buildFlattenedSystem,
    getApiParams = Prompts.getApiParams,
    checkRequirements = Prompts.checkRequirements,
    getTemplateText = Prompts.getTemplateText,

    getQaUtilitiesOrder = Order.getQaUtilitiesOrder,
    moveQaUtility = Order.moveQaUtility,
    getQsItemsOrder = Order.getQsItemsOrder,
    moveQsItem = Order.moveQsItem,

    getReadingFeaturesActions = Shortcuts.getReadingFeaturesActions,
    getGestureActions = Shortcuts.getGestureActions,
    getActionDisplayText = Shortcuts.getActionDisplayText,

    getFileBrowserActions = FileBrowser.getFileBrowserActions,
    isInFileBrowser = FileBrowser.isInFileBrowser,
    addToFileBrowser = FileBrowser.addToFileBrowser,
    removeFromFileBrowser = FileBrowser.removeFromFileBrowser,
    toggleFileBrowserAction = FileBrowser.toggleFileBrowserAction,
    moveFileBrowserAction = FileBrowser.moveFileBrowserAction,
    getAllBookActionsWithFileBrowserState = FileBrowser.getAllBookActionsWithFileBrowserState,

    _getEligibleInputActionIds = Input._getEligibleInputActionIds,
    _buildInputDefaults = Input._buildInputDefaults,
    _processInputList = Input._processInputList,
    getInputActions = Input.getInputActions,
    getInputActionObjects = Input.getInputActionObjects,
    isInInput = Input.isInInput,
    addToInput = Input.addToInput,
    removeFromInput = Input.removeFromInput,
    toggleInputAction = Input.toggleInputAction,
    moveInputAction = Input.moveInputAction,
    getAllActionsWithInputState = Input.getAllActionsWithInputState,
    resetInputActions = Input.resetInputActions,
    getInputContextForAction = Input.getInputContextForAction,

    getHighlightMenuActions = Menus.highlight.list,
    isInHighlightMenu = Menus.highlight.contains,
    addToHighlightMenu = Menus.highlight.add,
    removeFromHighlightMenu = Menus.highlight.remove,
    moveHighlightMenuAction = Menus.highlight.move,
    getHighlightMenuActionObjects = Menus.highlight.objects,
    getAllHighlightActionsWithMenuState = Menus.highlight.rows,
    toggleHighlightMenuAction = Menus.highlight.toggle,

    getDictionaryPopupActions = Menus.dictionary.list,
    isInDictionaryPopup = Menus.dictionary.contains,
    addToDictionaryPopup = Menus.dictionary.add,
    removeFromDictionaryPopup = Menus.dictionary.remove,
    moveDictionaryPopupAction = Menus.dictionary.move,
    getDictionaryPopupActionObjects = Menus.dictionary.objects,
    getAllHighlightActionsWithPopupState = Menus.dictionary.rows,
    toggleDictionaryPopupAction = Menus.dictionary.toggle,

    getGeneralMenuActions = Menus.general.list,
    isInGeneralMenu = Menus.general.contains,
    addToGeneralMenu = Menus.general.add,
    removeFromGeneralMenu = Menus.general.remove,
    toggleGeneralMenuAction = Menus.general.toggle,
    getGeneralMenuActionObjects = Menus.general.objects,
    getAllGeneralActionsWithMenuState = Menus.general.rows,

    getQuickActions = Menus.quick.list,
    isInQuickActions = Menus.quick.contains,
    addToQuickActions = Menus.quick.add,
    removeFromQuickActions = Menus.quick.remove,
    toggleQuickAction = Menus.quick.toggle,
    moveQuickAction = Menus.quick.move,
    getAllBookActionsWithQuickActionsState = Menus.quick.rows,
}

function ActionService:new(settings)
    local o = {
        settings = settings,
        actions_cache = nil,
        -- Modules loaded lazily
        SystemPrompts = nil,
        Actions = nil,
        Templates = nil,
    }
    setmetatable(o, self)
    self.__index = self
    return o
end

function ActionService:init()
    -- Load modules
    local ok, SystemPrompts = pcall(require, "prompts.system_prompts")
    if ok then
        self.SystemPrompts = SystemPrompts
        logger.info("ActionService: Loaded system_prompts module")
    else
        logger.err("ActionService: Failed to load prompts/system_prompts.lua: " .. tostring(SystemPrompts))
    end

    local ok2, Actions = pcall(require, "prompts.actions")
    if ok2 then
        self.Actions = Actions
        logger.info("ActionService: Loaded actions module")
    else
        logger.err("ActionService: Failed to load prompts/actions.lua: " .. tostring(Actions))
    end

    local ok3, Templates = pcall(require, "prompts.templates")
    if ok3 then
        self.Templates = Templates
        logger.info("ActionService: Loaded templates module")
    else
        logger.err("ActionService: Failed to load prompts/templates.lua: " .. tostring(Templates))
    end
end

-- Path helpers
function ActionService:getPluginDir()
    local str = debug.getinfo(2, "S").source:sub(2)
    return str:match("(.*/)")
end

function ActionService:getCustomActionsPath()
    local plugin_dir = self:getPluginDir()
    local path = plugin_dir .. "custom_actions.lua"

    local f = io.open(path, "r")
    if f then
        f:close()
        return path
    end
    return nil
end

-- Initialize the service
function ActionService:initialize()
    self:init()
end

-- Adapter: getAllPrompts -> getAllActions (used by dialogs.lua, prompts_manager.lua)
-- @param has_open_book: Whether a book is currently open (for filtering requires_open_book actions)
function ActionService:getAllPrompts(context, include_disabled, has_open_book)
    return self:getAllActions(context, include_disabled, has_open_book)
end

-- Adapter: getPrompt -> getAction (used by dialogs.lua)
function ActionService:getPrompt(context, prompt_id)
    return self:getAction(context, prompt_id)
end

-- Legacy method for backwards compatibility - now just calls getQuickActions
function ActionService:getUserQuickActions()
    return self:getQuickActions()
end

return ActionService
