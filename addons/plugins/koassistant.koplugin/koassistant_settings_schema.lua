local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local ModelConstraints = require("model_constraints")
local Constants = require("koassistant_constants")

-- Helper: Build model list string from capabilities
local function getModelList(provider, capability)
    local caps = ModelConstraints.capabilities[provider]
    if not caps or not caps[capability] then return "" end

    local models = {}
    for _idx, model in ipairs(caps[capability]) do
        -- Shorten model names for display (remove date suffixes)
        local short = model:gsub("%-20%d%d%d%d%d%d$", "-*")
        table.insert(models, "- " .. short)
    end
    return table.concat(models, "\n")
end

-- Keep KOReader dependencies lazy. The schema can be read before any UI is open.
local function showMessage(text)
    local InfoMessage = require("ui/widget/infomessage")
    local UIManager = require("ui/uimanager")
    UIManager:show(InfoMessage:new{ text = text })
end

local function dataDir()
    return require("datastorage"):getDataDir()
end

local function getLanguages()
    return require("koassistant_languages")
end

local function refreshDictionary(plugin)
    if plugin.syncDictionaryBypass then
        local UIManager = require("ui/uimanager")
        UIManager:nextTick(function() plugin:syncDictionaryBypass() end)
    end
end

local function bypassLabel(action_id)
    local Actions = require("prompts/actions")
    local action = Actions.getById(action_id)
    if not action and Actions.special then action = Actions.special[action_id] end
    if action then return T(_("Bypass Action: %1"), action.text) end
    return T(_("Bypass Action: %1"), action_id)
end

local function behaviorName(selected, custom_behaviors)
    local SystemPrompts = require("prompts/system_prompts")
    local behavior = SystemPrompts.getBehaviorById(selected, custom_behaviors)
    return behavior and behavior.display_name or selected
end

-- Construct a new translated tree for every load. Order is the main menu order.
local items = require("koassistant.catalog.settings.shortcuts")(_, T)
local menus = {
    require("koassistant.catalog.settings.display")(_, showMessage),
    require("koassistant.catalog.settings.chat")(_, T, dataDir),
    require("koassistant.catalog.settings.languages")(_, T, getLanguages),
    require("koassistant.catalog.settings.dictionary")(_, T, refreshDictionary, bypassLabel),
    require("koassistant.catalog.settings.translation")(_, T),
    require("koassistant.catalog.settings.highlight")(_, bypassLabel),
    require("koassistant.catalog.settings.actions")(_, T, behaviorName),
    require("koassistant.catalog.settings.notebooks")(_, T, dataDir),
    require("koassistant.catalog.settings.privacy")(_, T, Constants, showMessage),
    require("koassistant.catalog.settings.integration")(_, showMessage),
    require("koassistant.catalog.settings.backup")(_),
    require("koassistant.catalog.settings.advanced")(_, T, getModelList),
    -- About
    {
        id = "about",
        type = "action",
        text = _("About KOAssistant"),
        callback = "showAbout",
    },
    {
        id = "auto_check_updates",
        type = "toggle",
        text = _("Auto-check for updates on startup"),
        path = "features.auto_check_updates",
        default = true,
    },
    {
        id = "check_updates",
        type = "action",
        text = _("Check for Updates"),
        callback = "checkForUpdates",
    },
}
for _, item in ipairs(menus) do table.insert(items, item) end

return require("koassistant.catalog.settings.schema")(items)
