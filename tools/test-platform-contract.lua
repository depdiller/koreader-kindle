-- Run from the repository root with luajit tools/test-platform-contract.lua.
local module = "addons/modules/kindlehf/platform/library.lua"
local Library = dofile(module)
assert(not Library.choose("simpleui", "invalid"))
assert(Library.selected(nil, nil, nil) == "standard")
assert(Library.selected(true, nil, nil) == "simpleui")
assert(Library.selected(true, false, true) == "simpleui")
assert(Library.selected(true, true, true) == "standard")
assert(Library.selected(true, nil, false) == "standard")
assert(Library.selected(true, nil, "true") == "standard")
assert(not Library.choose("standard", "standard"))
assert(not Library.choose("simpleui", "simpleui"))

-- Exercise the installed menu callback with KOReader's in-memory settings methods.
local function noop() end
local function identity(value) return value end
local settings_class = setfenv(assert(loadfile(
    "runtime/kindlehf-v2025.10/koreader/frontend/luasettings.lua"
)), setmetatable({ require = noop }, { __index = _G }))()
local settings = settings_class:extend{ data = {
    kindle_library_stock_coverbrowser_disabled = true,
    plugins_disabled = { other = true },
} }
local writes, updates, restarts = 0, 0, 0
function settings:flush() writes = writes + 1 end

local loader = { getPluginInstance = noop }
local function discover() return { { name = "simpleui.koplugin" } } end
local menu = { menu_items = {}, ui = {}, setUpdateItemTable = noop }
function menu:updateItems() updates = updates + 1 end
local prompt
local ui = {}
function ui:isWidgetShown(dialog) return dialog == prompt end
function ui:show(dialog) assert(not prompt); prompt = dialog end
function ui:close(dialog) assert(prompt == dialog); prompt = nil end
function ui:restartKOReader() restarts = restarts + 1 end

local dependencies = {
    datastorage = { getDataDir = function() return "koreader" end },
    pluginloader = loader,
    ["ui/uimanager"] = ui,
    ["ffi/sha2"] = {},
    gettext = identity,
    ["apps/filemanager/filemanager"] = {},
    ["apps/filemanager/filemanagermenu"] = menu,
    ["ui/widget/buttondialog"] = { new = function(_, dialog) return dialog end },
    device = { canRestart = function() return true end },
    kindle_action_layout = { buttonHeight = noop },
    ["ffi/util"] = { template = function(s, label) return (s:gsub("%%1", label)) end },
    ["ui/elements/filemanager_menu_order"] = { filemanager_settings = {} },
}
local env
env = setmetatable({
    G_reader_settings = settings,
    require = function(name) return assert(dependencies[name], name) end,
    dofile = function(path)
        local name = assert(path:match("^koreader/patches/kindlehf/platform/([%w%-]+%.lua)$"), path)
        return setfenv(assert(loadfile("addons/modules/kindlehf/platform/" .. name)), env)()
    end,
}, { __index = _G })
local function start(simple)
    -- Reset patched classes and keep the settings between simulated starts.
    loader._discover, loader.createPluginInstance = discover, noop
    menu.setUpdateItemTable = noop
    dependencies["apps/filemanager/filemanager"] = {}
    dependencies["ui/elements/filemanager_menu_order"].filemanager_settings = {}
    setfenv(assert(loadfile("addons/patches/292-library-compatibility.lua")), env)()
    loader:_discover()
    menu.ui = { _simpleui_plugin = simple }
    menu:setUpdateItemTable()
    local items = menu.menu_items.kindle_library_layout.sub_item_table
    return items[1], items[2]
end
local function tap(id)
    for _, button in ipairs(prompt.buttons[1]) do
        if button.id == id then return button.callback() end
    end
    error(id)
end
local simple, standard = start(true)
local flags = settings:readSetting("plugins_disabled")
assert(writes == 1 and flags.coverbrowser and flags.projecttitle and flags.other)
assert(not settings:has("kindle_library_stock_coverbrowser_disabled"))

loader.all_plugins = {}
standard.callback(menu)
assert(simple.checked_func() and standard.text_func() == "Standard KOReader · After restart")
assert(flags.simpleui and not settings:has("simpleui_enabled") and not loader.all_plugins)
local stale = prompt.buttons[1][2].callback
tap("later")
assert(not prompt and restarts == 0)
loader.all_plugins = {}
standard.callback(menu)
assert(writes == 2 and updates == 1 and loader.all_plugins)
stale()
assert(prompt and restarts == 0)
tap("restart")
assert(restarts == 1 and not prompt)

simple, standard = start(false)
standard.callback(menu)
assert(standard.checked_func() and not prompt and writes == 2)
settings:saveSetting("simpleui_enabled", false)
simple.callback(menu)
assert(not flags.simpleui and settings:isTrue("simpleui_enabled"))
assert(standard.checked_func() and simple.text_func() == "Simple UI · After restart")
tap("restart")
simple, standard = start(true)
simple.callback(menu)
assert(simple.checked_func() and not prompt and restarts == 2)
assert(writes == 3 and updates == 2 and flags.coverbrowser and flags.other)
print("Platform library selection and repeated restart requests verified")
