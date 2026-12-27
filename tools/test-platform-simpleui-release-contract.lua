local fixture = dofile("tools/test-platform-simpleui-fixture.lua")()
local UI, pending, noop = fixture.UI, fixture.pending, fixture.noop
local deps, loader, finalize = fixture.deps, fixture.loader, fixture.finalize
local open, windows, wrappers = fixture.open, fixture.windows, fixture.wrappers
local originalShow, originalClose = fixture.originalShow, fixture.originalClose
local setup, execute, dispatcher = fixture.setup, fixture.execute, deps.dispatcher
local fm = deps["apps/filemanager/filemanager"]
local menu, paths = deps["ui/widget/menu"], deps["ui/widget/pathchooser"]
local chooser = deps["ui/widget/filechooser"]
local nilOrTrue = fixture.settings.nilOrTrue

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function collect()
    collectgarbage("collect")
    collectgarbage("collect")
end
local function cycle()
    local ui = open()
    loader:finalize()
    assert(not loader:getPluginInstance("simpleui"))
    UI:close(ui)
    assert(loader.finalize == finalize, "The common loader must retain its lifecycle")
end
-- Isolate hooks from independent timer ownership for the GC measurement.
fixture.settings.nilOrTrue = function(_, key) return key ~= "navbar_topbar_enabled" end
for _ = 1, 6 do cycle() end
collect()
assert(not next(windows) and not next(wrappers),
    ("after six closes: windows=%d, show wrappers=%d"):format(count(windows), count(wrappers)))

local function restored(show)
    assert(UI.show == show and UI.close == originalClose and fm.setupLayout == setup)
    assert(fm.initGesListener == noop and fm.updateTitleBarPath == noop)
    assert(menu.new == noop and menu.init == noop and menu.updatePageInfo == noop)
    assert(not menu._simpleui_navpager_patched and not rawget(paths, "new"))
    assert(deps.readcollection.renameCollection == noop and deps.readcollection.removeItem == noop)
    assert(dispatcher.execute == execute and execute ~= noop)
end
restored(originalShow)

-- Registry-only destruction without CloseWidget must not build a chain either.
for _ = 1, 6 do
    local ui = open()
    assert(ui.simpleui._orig_uimanager_show == originalShow)
    loader:finalize()
end
collect()
assert(not next(windows) and count(wrappers) <= 1, "finalize-only retained previous instances")
fixture.settings.nilOrTrue = nilOrTrue

local function layout()
    local ui = open()
    local instance = ui.simpleui
    instance._registerTouchZones = noop
    fm.setupLayout(ui)
    assert(chooser.init ~= noop and chooser.changeToPath ~= noop and chooser._navbar_patched)
    local timer = assert(instance._topbar_timer)
    assert(pending[timer])
    loader:finalize()
    UI:close(ui)
    assert(not pending[timer] and not instance._topbar_timer)
    assert(chooser.init == noop and chooser.changeToPath == noop and not chooser._navbar_patched)
end
layout()
collect()
assert(not next(windows), "FileManager retained by the navbar focus handler")
restored(originalShow)

-- A later third-party wrapper must remain installed but release its old delegate.
local function externalHook()
    local previous = UI.show
    return function(...) return previous(...) end
end
local function replace()
    local first = open()
    local foreign = externalHook()
    UI.show = foreign
    local nextUI = open()
    assert(nextUI.simpleui._orig_uimanager_show == foreign)
    local current = UI.show
    UI:close(first)
    assert(UI.show == current and pending[nextUI.simpleui._topbar_timer])
    loader:finalize()
    UI:close(nextUI)
    restored(foreign)
    local item, trailing = UI:show({}, 42)
    assert(type(item) == "table" and trailing == 42)
end
replace()
collect()
assert(not next(windows), "A third-party hook retained an old window")
print("SimpleUI released six windows, survived replacement and preserved external hooks")
