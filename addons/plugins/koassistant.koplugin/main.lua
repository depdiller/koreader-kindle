local plugin_dir = debug.getinfo(1, "S").source:sub(2):match("(.*/)")
local configuration = require("koassistant.app.bootstrap")(plugin_dir)
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ActionService = require("action_service")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local activeFileDialogPlugin = require("koassistant.app.library.active_plugin")
local attachReader = require("koassistant.app.reader.attach")
local scheduleUpdates = require("koassistant.app.updates")
local metadata = require("koassistant.app.library.metadata")

local AskGPT = WidgetContainer:extend{
  name = "koassistant",
  is_doc_only = false,
}

local function scheduleFileDialogButtons(self)
  -- Keep the late registration order without making the task queue own a UI.
  local owner = setmetatable({ plugin = self }, { __mode = "v" })
  local function registerFileDialogButtons(delay)
    local plugin = owner.plugin
    if plugin and plugin == activeFileDialogPlugin() then
      logger.info("KOAssistant: File dialog button registration after", delay, "seconds")
      plugin:addFileDialogButtons()
    end
    if plugin and delay == 5 then plugin._file_dialog_registration = nil end
  end
  self._file_dialog_registration = registerFileDialogButtons
  for _, delay in ipairs{ 0.5, 2, 5 } do
    UIManager:scheduleIn(delay, registerFileDialogButtons, delay)
  end
end

function AskGPT:init()
  logger.info("KOAssistant plugin: init() called")
  self.configuration = configuration
  self:initSettings()

  self.action_service = ActionService:new(self.settings)
  self.action_service:initialize()
  self:onDispatcherRegisterActions()
  self:patchDocSettingsForChatIndex()

  scheduleUpdates(self)
  attachReader(self, configuration)
  scheduleFileDialogButtons(self)
  self:patchFileManagerForMultiSelect()
end

require("koassistant.app.library.rows")(AskGPT)
require("koassistant.app.library.register")(AskGPT)
require("koassistant.app.library.visibility")(AskGPT)
require("koassistant.app.library.open")(AskGPT, configuration, metadata.build, metadata.rawProps)
require("koassistant.app.library.compare")(AskGPT, configuration, metadata.build)
require("koassistant.app.library.multiselect")(AskGPT)
require("koassistant.app.dispatcher")(AskGPT)
require("koassistant.app.lifecycle")(AskGPT)

-- Preferences, model providers and readers of the settings schema.
require("koassistant.app.settings.initialize")(AskGPT, configuration)
require("koassistant.app.settings.apply")(AskGPT, configuration)
require("koassistant.app.models.custom")(AskGPT)
require("koassistant.app.providers.custom")(AskGPT)
require("koassistant.app.models.defaults")(AskGPT)
require("koassistant.app.providers.menu")(AskGPT)
require("koassistant.app.providers.presets")(AskGPT)
require("koassistant.app.providers.editor")(AskGPT)
require("koassistant.app.providers.manage")(AskGPT)
require("koassistant.app.models.menu")(AskGPT)
require("koassistant.app.models.manage")(AskGPT)
require("koassistant.app.providers.api_keys")(AskGPT)
require("koassistant.app.languages.preferences")(AskGPT)
require("koassistant.app.languages.picker")(AskGPT)
require("koassistant.app.languages.primary")(AskGPT)
require("koassistant.app.languages.translation")(AskGPT)
require("koassistant.app.settings.behavior")(AskGPT)
require("koassistant.app.settings.main_menu")(AskGPT)

-- Reader and FileManager actions. Bind the configuration of this class only.
require("koassistant.app.reader.dictionary_popup")(AskGPT, configuration)
require("koassistant.app.chat.commands")(AskGPT, configuration)
require("koassistant.app.cache.install")(AskGPT, configuration, metadata.build, metadata.rawProps)
require("koassistant.app.scope.install")(AskGPT, configuration, metadata.build, metadata.rawProps)
require("koassistant.app.reader.recap")(AskGPT)
require("koassistant.app.actions.book")(AskGPT)
require("koassistant.app.actions.execute")(AskGPT, configuration, metadata.build, metadata.rawProps)
require("koassistant.app.library.action")(AskGPT, configuration, metadata.build, metadata.rawProps)
require("koassistant.app.actions.route")(AskGPT, configuration)

-- Keep the stock quick-settings installer before panel construction.
require("koassistant.app.settings.navigate")(AskGPT)
require("koassistant_ui.quick_settings")(AskGPT)
require("koassistant.app.settings.behavior_menu")(AskGPT)
require("koassistant.app.quick.install")(AskGPT)
require("koassistant.app.providers.connection")(AskGPT, configuration)
require("koassistant.app.actions.clear_cache")(AskGPT)
require("koassistant.app.settings.commands")(AskGPT)
require("koassistant.app.notebook.commands")(AskGPT)
require("koassistant.app.library.browse")(AskGPT)

-- Reader menus, gesture overrides and library hooks.
require("koassistant.app.reader.translate")(AskGPT, configuration)
require("koassistant.app.languages.dictionary")(AskGPT)
require("koassistant.app.settings.managers")(AskGPT)
require("koassistant.app.settings.paths")(AskGPT)
require("koassistant.app.reader.highlight")(AskGPT)
require("koassistant.app.reader.dictionary_bypass")(AskGPT, configuration)
require("koassistant.app.reader.highlight_bypass")(AskGPT, configuration)
require("koassistant.app.reader.bypass_menus")(AskGPT)
require("koassistant.app.chat.utilities")(AskGPT, configuration)
require("koassistant.app.library.ready")(AskGPT)

-- Reset, backup and first-run flows.
require("koassistant.app.reset.actions")(AskGPT)
require("koassistant.app.reset.menus")(AskGPT)
require("koassistant.app.reset.preferences")(AskGPT)
require("koassistant.app.privacy.presets")(AskGPT)
require("koassistant.app.privacy.trusted")(AskGPT)
require("koassistant.app.reset.dialog")(AskGPT)
require("koassistant.app.reset.apply")(AskGPT)
require("koassistant.app.backup.create")(AskGPT)
require("koassistant.app.backup.save")(AskGPT)
require("koassistant.app.backup.preview")(AskGPT)
require("koassistant.app.backup.options")(AskGPT)
require("koassistant.app.backup.restore")(AskGPT)
require("koassistant.app.backup.manage")(AskGPT)
require("koassistant.app.chat.migration_dialog")(AskGPT)
require("koassistant.app.setup.first_use")(AskGPT)
require("koassistant.app.setup.welcome")(AskGPT)
require("koassistant.app.setup.gestures")(AskGPT)

-- Move sidecars and expose notebook and history commands.
require("koassistant.app.library.move")(AskGPT)
require("koassistant.app.notebook.index")(AskGPT)
require("koassistant.app.chat.library")(AskGPT)
require("koassistant.app.notebook.open")(AskGPT)
require("koassistant.app.notebook.viewer")(AskGPT)
require("koassistant.app.notebook.editor")(AskGPT)

return AskGPT
