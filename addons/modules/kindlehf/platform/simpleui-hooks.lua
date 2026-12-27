local Hooks = {}

function Hooks.prepareLayout(self)
    if self.simpleui and self.simpleui._orig_fm_setup then
        -- Simple UI wraps the chooser and instance event handlers after each build.
        self._navbar_inner = nil
        local handlers = self._kindle_simpleui_layout_handlers
        if handlers then
            self.onShow = handlers.onShow
            self.onCloseAllMenus = handlers.onCloseAllMenus
        else
            self._kindle_simpleui_layout_handlers = {
                onShow = rawget(self, "onShow"),
                onCloseAllMenus = rawget(self, "onCloseAllMenus"),
            }
        end
    end
end

-- installAll changes shared classes in stages. teardownAll would also remove
-- hooks owned by a previous instance (including the session-wide Dispatcher).
-- Restore only the slots installed by this version of sui_patches. Keep raw
-- values so inherited constructors do not get pinned to a stale parent method.
local simpleui_hooks = {
    { "apps/filemanager/filemanager", "setupLayout", "initGesListener", "handleEvent",
        "_simpleui_gesture_priority_applied", "_simpleui_ges_patched", "updateTitleBarPath" },
    { "apps/filemanager/filemanagermenu", "getStartWithMenuTable",
        "_simpleui_startwith_patched", "_simpleui_startwith_orig" },
    { "ui/widget/booklist", "new" },
    { "apps/filemanager/filemanagercollection", "onShowCollList", "updateCollListItemTable", "getCollectionTitle" },
    { "readcollection", "removeCollection", "renameCollection", "addItem",
        "addItemsMultiple", "addRemoveItemMultiple", "removeItem" },
    { "ui/widget/sortwidget", "new" },
    { "ui/widget/pathchooser", "new" },
    { "ui/uimanager", "show", "close" },
    { "ui/widget/menu", "new", "init", "updatePageInfo", "_simpleui_navpager_patched" },
    { "sui_patches", "_getNavbarTarget", "_subtitleEnabled", "_setPageSubtitle" },
    { "apps/filemanager/filemanagerutil", "genBookInformationButton", "_simpleui_bookinfo_nav_patched" },
}

local function saveSimpleUIHooks()
    local saved = {}
    for i, fields in ipairs(simpleui_hooks) do
        local class = package.loaded[fields[1]]
        local values = { class }
        if type(class) == "table" then
            for j = 2, #fields do values[j] = rawget(class, fields[j]) end
        end
        saved[i] = values
    end
    return function()
        for i = #simpleui_hooks, 1, -1 do
            local fields = simpleui_hooks[i]
            -- FileManager loads the classes above except PathChooser, which
            -- can first load during installation and inherits its constructor.
            local class = package.loaded[fields[1]]
            local previous = saved[i][1]
            if type(class) == "table" and (class == previous or (not previous and fields[1] == "ui/widget/pathchooser")) then
                for j = #fields, 2, -1 do rawset(class, fields[j], saved[i][j]) end
            end
        end
    end
end

local function attempt(createPluginInstance, loader, plugin, attr)
    -- SimpleUI:init catches errors from installAll internally. Track completion
    -- across that catch as well as constructor failures reported by PluginLoader.
    local patches = package.loaded.sui_patches
    local install = patches and patches.installAll
    local installing = false
    if install then
        patches.installAll = function(...)
            installing = true
            install(...)
            installing = false
        end
    end
    local called, ok, instance = pcall(createPluginInstance, loader, plugin, attr)
    if install then patches.installAll = install end
    return called, ok, instance, installing
end

-- Moving between Reader and FileManager creates fresh instances. Remove only
-- wrappers still owned by the previous instance before the next constructor.
function Hooks.constructor(FileManager, createPluginInstance)
    local wrapped_setup, original_setup
    local wrapped_listener, original_listener
    return function(loader, plugin, attr)
        if FileManager.setupLayout == wrapped_setup then
            FileManager.setupLayout = original_setup
        end
        if FileManager.initGesListener == wrapped_listener then
            FileManager.initGesListener = original_listener
        end
        local setup, listener = FileManager.setupLayout, FileManager.initGesListener
        local restore = saveSimpleUIHooks()
        local called, ok, instance, installing = attempt(createPluginInstance, loader, plugin, attr)
        if not called or not ok or installing then
            restore()
            if not called then error(ok, 0) end
            return ok, instance
        end
        if instance._orig_fm_setup == setup and FileManager.setupLayout ~= setup then
            original_setup, wrapped_setup = setup, FileManager.setupLayout
        end
        if instance._orig_initGesListener == listener and FileManager.initGesListener ~= listener then
            original_listener, wrapped_listener = listener, FileManager.initGesListener
        end
        return ok, instance
    end
end

return Hooks
