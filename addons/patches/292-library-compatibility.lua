local PluginLoader = require("pluginloader")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local function isProjectTitle(path)
    return path:match("/projecttitle%.koplugin$") ~= nil
end

local function activeProjectTitle(plugins)
    for _, plugin in ipairs(plugins) do
        if isProjectTitle(plugin.path) and type(plugin.setupFileManagerDisplayMode) == "function" then
            return true
        end
    end
    return false
end

local load = PluginLoader._load
function PluginLoader:_load(discovered)
    local candidates, simpleui = {}, {}
    local title_enabled = false
    for _, entry in ipairs(discovered) do
        if entry.name == "simpleui.koplugin" and not entry.disabled then
            simpleui[#simpleui + 1] = entry
        else
            candidates[#candidates + 1] = entry
            if isProjectTitle(entry.path) and not entry.disabled then
                title_enabled = true
            end
        end
    end
    if not title_enabled or #simpleui == 0 then
        return load(self, discovered)
    end

    load(self, candidates)
    if not activeProjectTitle(self.enabled_plugins) then
        return load(self, simpleui)
    end

    -- The plugins both replace core browser methods. Keep the saved choices
    -- intact and expose SimpleUI's metadata in the Plugin Manager.
    local hint = _("Simple UI is inactive because Project: Title controls the library. Disable Project: Title in Plugin management and restart to use Simple UI.")
    local previous_count = #self.disabled_plugins
    for i, entry in ipairs(simpleui) do
        simpleui[i] = { main = entry.meta, meta = entry.meta, path = entry.path, disabled = true }
    end
    load(self, simpleui)
    for i = previous_count + 1, #self.disabled_plugins do
        self.disabled_plugins[i].description = hint
    end
    if G_reader_settings:nilOrTrue("simpleui_enabled") then
        UIManager:nextTick(function()
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{ text = hint, timeout = 8 })
        end)
    end
end

local genPluginManagerSubItem = PluginLoader.genPluginManagerSubItem
function PluginLoader:genPluginManagerSubItem(...)
    local enabled_plugins, disabled_plugins = self:loadPlugins()
    local names = {}
    for _, plugins in ipairs({ enabled_plugins, disabled_plugins }) do
        for _, plugin in ipairs(plugins) do
            if isProjectTitle(plugin.path) then
                -- Runtime callbacks look up "coverbrowser". The Plugin Manager
                -- must write "projecttitle", the key checked during discovery.
                names[plugin] = plugin.name
                plugin.name = "projecttitle"
            end
        end
    end
    local ok, items = pcall(genPluginManagerSubItem, self, ...)
    for plugin, name in pairs(names) do
        plugin.name = name
    end
    if not ok then error(items, 0) end
    return items
end
