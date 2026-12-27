-- Exercise the public entry point twice, retaining the module cache just as PluginLoader does.
local tools = arg[0]:match("^(.*[/])") or "./"
local fixture = dofile(tools .. "test-assistant-fixture.lua")
local modules = {}
local function noop() end
local function identity(v) return v end
local function spec(_, v) return v end

local dependencies = [[
    device koassistant_ui.action_grid koassistant_ui.action_menu koassistant_dialogs koassistant_request
    koassistant_settings_schema koassistant_ui.settings_manager koassistant_ui.prompts_manager
    koassistant_ui.constants koassistant_model_lists koassistant_constants doi_resolver
]]
for name in dependencies:gmatch("%S+") do modules[name] = {} end

local fileManager = {}
local service = { initialize = noop }
local tasks, dialog = {}, nil
local ui = {}
function ui:scheduleIn(delay, callback, arg)
    assert(delay == arg)
    tasks[#tasks + 1] = { delay = delay, callback = callback }
end
function ui:unschedule(callback)
    for i = #tasks, 1, -1 do
        if tasks[i].callback == callback then table.remove(tasks, i) end
    end
end
function ui:show(widget)
    assert(dialog == nil)
    dialog = widget
end
function ui:close(widget)
    assert(widget == dialog)
    dialog = nil
end

local settings
modules["ui/widget/container/widgetcontainer"] = { extend = spec }
modules["ui/widget/focusmanager"] = { extend = spec }
modules["ui/widget/buttondialog"] = { new = spec }
modules["ui/uimanager"] = ui
modules["apps/filemanager/filemanager"] = fileManager
modules["ffi/util"] = { template = function(s, a) return (s:gsub("%%1", a)) end }
modules.koassistant_gettext = identity
modules.koassistant_notebook = { init = function(value) assert(value == settings) end }
modules.datastorage = { getSettingsDir = function() return "settings" end }
modules.luasettings = { open = function() return settings end }
modules.logger = { info = noop, warn = noop }
modules.action_service = { new = function() return service end }
modules.koassistant_languages = {
    REGULAR = { { id = "French" }, { id = "English" } }, CLASSICAL = { "Latin" },
    getAllIds = noop, getDisplay = identity,
}

local env = fixture(modules)
local function loadPlugin(provider)
    local features = {
        provider = provider, auto_check_updates = false, user_languages = " French, Custom ",
        ai_behavior_variant = "minimal", translate_to = "French", compact_view = true,
    }
    settings = { features = features, writes = 0, flush = noop }
    function settings:has(key) return self[key] ~= nil end
    function settings:readSetting(key) return self[key] end
    function settings:saveSetting(key, value)
        self.writes = self.writes + 1
        self[key] = value
    end
    env.configuration_loaded = false
    local class = env.loadMain()
    assert(env.configuration_loaded)
    assert(class.name == "koassistant" and class.is_doc_only == false)
    assert(type(class.showQuickSettingsPopup) == "function" and type(class.showQuickModelPicker) == "function")
    local plugin = setmetatable({ ui = { document = { file = "book" } } }, { __index = class })
    for _, name in ipairs({
        "onDispatcherRegisterActions", "patchDocSettingsForChatIndex", "registerToMainMenu",
        "patchFileManagerForMultiSelect", "syncDictionaryBypass", "_checkRequirements",
    }) do
        assert(type(plugin[name]) == "function")
        plugin[name] = noop
    end
    plugin:init()
    assert(plugin.configuration.provider == provider)
    assert(features.translation_language == "French" and features.translate_to == nil)
    assert(not features.compact_view and features.selected_behavior == "minimal")
    assert(features.ui_language == "en" and features.languages_migrated)
    assert(table.concat(features.interaction_languages, ",") == "French,Custom")
    settings.writes = 0
    settings.model = "current"
    plugin:initSettings()
    assert(settings.writes == 0, "settings migrated twice")
    return plugin
end

local old = loadPlugin("first")
local current = loadPlugin("second")
assert(old.configuration ~= current.configuration and old.configuration.features ~= current.configuration.features)
current.settings.features.provider = "updated"
current:updateConfigFromSettings()
assert(current.configuration.provider == "updated" and old.configuration.provider == "first")

local registered = 0
function old:addFileDialogButtons() error("stale registration") end
function current:addFileDialogButtons() registered = registered + 1 end
fileManager.instance = { koassistant = current }
assert(#tasks == 6)
tasks[1].callback(tasks[1].delay)
old:onCloseDocument()
assert(not old._file_dialog_registration and #tasks == 3)
for index, delay in ipairs({ 0.5, 2, 5 }) do
    assert(tasks[index].delay == delay and tasks[index].callback == current._file_dialog_registration)
    tasks[index].callback(delay)
end
assert(registered == 3 and not current._file_dialog_registration)

local features = current.settings.features
features.additional_languages = { "Custom", "Latin" }
local additional = current:buildAdditionalLanguagesSubmenu()
assert(#additional == 5 and additional[3].text == "English")
assert(additional[4].text == "Custom" and additional[4].separator and additional[4].checked_func())
additional[4].callback()
assert(not additional[4].checked_func() and additional[5].checked_func())
local primary = current:buildInteractionLanguagesSubmenu()
assert(primary[4].text == "French" and primary[4].checked_func())
primary[4].callback()
assert(not primary[4].checked_func() and features.user_languages == "Custom")

local cached, viewed, source
local section = { label = "Chapter", key = "sec", data = {} }
local action = { text = "Summary", use_response_caching = true, source_selection = true, cache_as_summary = true }
function service:getAction(context, id)
    assert(context == "book" and id == "summary")
    return action
end
local count = 1
modules.koassistant_action_cache = {
    get = noop, getSummaryCache = function() return cached end,
    getSectionPrefix = function() return "prefix" end,
    getSectionCount = function() return count end,
    findMatchingSections = function() return { section } end,
    reconvertPageSummary = noop, getSectionGroupName = noop,
}
function current:viewCachedAction(actual, id, data, options)
    assert(not dialog and actual == action and id == "summary" and options.skip_stale_popup)
    assert(data == section.data and options.section_key == section.key)
    viewed = options
end
function current:_showUnifiedActionPopup(actual, id, options)
    assert(not dialog and actual == action and id == "summary")
    options.on_execute({ source = "document" })
end
function current:_executeBookLevelActionDirect(actual, id, options)
    assert(actual == action and id == "summary")
    source = options.source_mode
end
current:executeBookLevelAction("summary")
assert(#dialog.buttons == 4)
dialog.buttons[1][1].callback()
assert(viewed.file == "book")
cached = { result = "saved" }
current:executeBookLevelAction("summary")
assert(#dialog.buttons == 5 and dialog.buttons[1][1].text == "View Summary")
dialog.buttons[2][1].callback()
assert(viewed.file == nil)
cached, count = nil, 0
current:executeBookLevelAction("summary")
assert(source == "document" and not dialog)
local applied
function current:_performBackup(manager, options)
    assert(not dialog and manager == "manager")
    applied = options
end
local include = { include_settings = true, include_api_keys = false, include_content = true }
current:_showBackupOptionsDialog("manager", "note", include)
assert(#dialog.buttons == 6 and dialog.buttons[1][1].enabled == false)
dialog.buttons[2][1].callback()
dialog.buttons[6][1].callback()
assert(applied.include_api_keys and applied.include_content and applied.notes == "note")
assert(include.include_api_keys == false and applied.include_configs == nil)

function current:_performRestore(manager, backup, options)
    assert(not dialog and manager == "manager" and backup == "backup")
    applied = options
end
local manifest = { contents = { settings = true, api_keys = false, domains = true } }
current:_showRestoreOptionsDialog("manager", "backup", manifest)
assert(#dialog.buttons == 7 and dialog.buttons[2][1].enabled == false)
dialog.buttons[1][1].callback()
dialog.buttons[6][1].callback()
dialog.buttons[7][1].callback()
assert(applied.restore_settings == false and applied.merge_mode and applied.restore_content)
assert(manifest.contents.settings and applied.restore_chats == false)
print("KOAssistant reload, settings, registration, languages, book actions and backup choices passed")
