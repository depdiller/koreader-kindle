local Hooks = {}

function Hooks.prepareLayout(self)
    if self.simpleui and self.simpleui._orig_fm_setup then
        -- FileChooser is patched lazily by the outer setupLayout, before this call.
        local lazy = self.simpleui._kindle_chooser_hooks
        if lazy and self.simpleui._orig_fc_init then
            for _, slot in ipairs(lazy) do slot.installed = rawget(slot.class, slot.key) end
            self.simpleui._kindle_chooser_hooks = nil
        end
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
    { "ui/widget/filechooser", "init", "changeToPath", "_navbar_patched" },
    { "ui/uimanager", "show", "close" },
    { "ui/widget/menu", "new", "init", "updatePageInfo", "_simpleui_navpager_patched" },
    { "sui_patches", "_getNavbarTarget", "_subtitleEnabled", "_setPageSubtitle" },
    { "apps/filemanager/filemanagerutil", "genBookInformationButton", "_simpleui_bookinfo_nav_patched" },
}

local function snapshot()
    local slots = {}
    for _, fields in ipairs(simpleui_hooks) do
        local name = fields[1]
        local class = package.loaded[name]
        -- PathChooser may load during installAll, inheriting its constructor.
        if type(class) == "table" or name == "ui/widget/pathchooser" then
            for i = 2, #fields do
                local key = fields[i]
                local slot = { class = class, key = key, name = name }
                if class then
                    slot.raw = rawget(class, key)
                    slot.original = class[key]
                end
                slots[#slots + 1] = slot
            end
        end
    end
    return slots
end

local function restore(slots, ownedOnly)
    for i = #slots, 1, -1 do
        local slot = slots[i]
        local class = package.loaded[slot.name]
        if class and (class == slot.class or not slot.class) then
            if not ownedOnly or (slot.installed ~= slot.raw and rawget(class, slot.key) == slot.installed) then
                rawset(class, slot.key, slot.raw)
            end
        end
    end
end

-- A later plugin can wrap our method. Its delegate must become a pass-through
-- on close, even when the new wrapper prevents restoring the original slot.
local function delegate(owner, slot)
    return function(...)
        local instance = owner[1]
        local method = instance and instance._kindle_simpleui_methods[slot] or slot.original
        return method(...)
    end
end

local function bind(instance, slots)
    local owner = setmetatable({ instance }, { __mode = "v" })
    local methods, lazy = {}, {}
    instance._kindle_simpleui_methods = methods
    for _, slot in ipairs(slots) do
        local class = package.loaded[slot.name]
        if not slot.class and class then
            slot.class = class
            slot.original = instance._orig_pathchooser_new
        end
        if class and class == slot.class then
            local installed = rawget(class, slot.key)
            if installed ~= slot.raw and type(installed) == "function" and type(slot.original) == "function" then
                methods[slot] = installed
                installed = delegate(owner, slot)
                rawset(class, slot.key, installed)
            end
            slot.installed = installed
            if slot.name == "ui/widget/filechooser" and not class._navbar_patched then
                lazy[#lazy + 1] = slot
            end
        end
    end
    instance._kindle_chooser_hooks = lazy
    return { slots = slots, owner = owner }
end

local function retire(binding)
    local instance = binding.owner[1]
    if not instance then return end
    binding.owner[1] = nil
    instance._kindle_simpleui_methods = nil
    instance._kindle_chooser_hooks = nil
    instance._simpleui_suspended = true
    if instance._topbar_timer then
        package.loaded["ui/uimanager"]:unschedule(instance._topbar_timer)
        instance._topbar_timer = nil
    end
    -- sui_patches retains a keyboard-focus closure until the next FM layout.
    instance.ui = nil
end

local function attempt(FileManager, createPluginInstance, loader, plugin, attr)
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
    -- SimpleUI identifies FileManager by plugin.ui in the close hook. In a book
    -- this is ReaderUI itself, which suppresses its return-to-Homescreen path.
    -- Only this hook needs a live library reference. Keep all other plugin state.
    local inReader = attr and attr.ui and attr.ui.name == "ReaderUI"
    local patchClose = inReader and patches and patches.patchUIManagerClose
    if patchClose then
        patches.patchUIManagerClose = function(instance, ...)
            local function lookup(_, key)
                if key == "ui" then return FileManager.instance end
                return instance[key]
            end
            return patchClose(setmetatable({}, { __index = lookup, __newindex = instance }), ...)
        end
    end
    local called, ok, instance = pcall(createPluginInstance, loader, plugin, attr)
    if patchClose then patches.patchUIManagerClose = patchClose end
    if install then patches.installAll = install end
    return called, ok, instance, installing
end

-- KOReader clears the registry before sending CloseWidget through the UI tree.
-- The next constructor also handles replacement without an intervening close.
function Hooks.constructor(FileManager, createPluginInstance)
    local active
    return function(loader, plugin, attr)
        local previous = active and snapshot()
        if active then restore(active.slots, true) end
        local slots = snapshot()
        local called, ok, instance, installing = attempt(FileManager, createPluginInstance, loader, plugin, attr)
        if not called or not ok or installing then
            restore(previous or slots)
            if not called then error(ok, 0) end
            return ok, instance
        end
        if active then retire(active) end
        active = bind(instance, slots)
        local close = instance.onCloseWidget
        function instance:onCloseWidget(...)
            local closed, result = true
            if close then closed, result = pcall(close, self, ...) end
            if active and active.owner[1] == self then
                restore(active.slots, true)
                retire(active)
                active = nil
            end
            if not closed then error(result, 0) end
            return result
        end
        return ok, instance
    end
end

return Hooks
