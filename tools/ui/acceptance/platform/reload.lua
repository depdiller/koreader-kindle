local FM = require("apps/filemanager/filemanager")
local loader = require("pluginloader")
local UI = require("ui/uimanager")

local function retryLayout(module, fm, repair)
    local patches = require("sui_patches")
    local initial, nextPatch = FM.setupLayout, patches.patchStartWithMenu
    local gestures, install = FM.initGesListener, patches.installAll
    local interrupted = false
    patches.patchStartWithMenu = function()
        interrupted = true
        error("platform fixture interrupted SimpleUI after patchFileManagerClass")
    end
    local called, ok, partial = pcall(loader.createPluginInstance, loader, module, {ui=fm})
    patches.patchStartWithMenu = nextPatch
    assert(called and ok and interrupted and partial._orig_fm_setup == initial)
    assert(patches.installAll == install)
    local failed, listener = FM.setupLayout, FM.initGesListener
    local success, retry = loader:createPluginInstance(module, {ui=fm})
    assert(success and retry._orig_fm_setup == initial and FM.setupLayout ~= failed
        and FM.setupLayout ~= initial, "Retry stacked a partial layout wrapper")
    assert(FM.initGesListener ~= gestures and FM.initGesListener ~= listener)
    local result = ("layout-retained=%s gesture-retained=%s retry-stacked=%s"):format(
        tostring(failed ~= initial), tostring(listener ~= gestures), tostring(retry._orig_initGesListener ~= gestures))
    if os.getenv("KINDLE_ACCEPT_SIDE") == "base" then
        assert(listener ~= gestures and retry._orig_initGesListener == listener and failed ~= initial, result)
    else
        assert(failed == initial and listener == gestures and retry._orig_initGesListener == gestures, result)
    end
    repair("simpleui-retry", result)
    patches.teardownAll(retry)
    assert(FM.setupLayout == initial and FM.initGesListener == listener)
end

-- Interrupt after the list and both global UIManager hooks have been replaced.
local function retryWidgets(module, fm, repair)
    local patches, books = require("sui_patches"), require("ui/widget/booklist")
    local show, close, new = UI.show, UI.close, books.new
    local install, nextPatch = patches.installAll, patches.patchMenuInitForPagination
    local interrupted = false
    patches.patchMenuInitForPagination = function()
        interrupted = UI.show ~= show and UI.close ~= close and books.new ~= new
        error("platform fixture interrupted SimpleUI after patchUIManagerClose")
    end
    local called, ok, partial = pcall(loader.createPluginInstance, loader, module, {ui=fm})
    patches.patchMenuInitForPagination = nextPatch
    assert(called and ok and interrupted and patches.installAll == install)
    local failedShow, failedClose, failedNew = UI.show, UI.close, books.new
    local success, retry = loader:createPluginInstance(module, {ui=fm})
    assert(success and retry._orig_uimanager_show == failedShow
        and retry._orig_uimanager_close == failedClose and retry._orig_booklist_new == failedNew)
    assert(UI.show ~= failedShow and UI.close ~= failedClose and books.new ~= failedNew)
    local stacked = retry._orig_uimanager_show ~= show and retry._orig_uimanager_close ~= close
        and retry._orig_booklist_new ~= new
    local result = ("show-retained=%s close-retained=%s booklist-retained=%s retry-stacked=%s"):format(
        tostring(failedShow ~= show), tostring(failedClose ~= close), tostring(failedNew ~= new), tostring(stacked))
    local base = os.getenv("KINDLE_ACCEPT_SIDE") == "base"
    assert((failedShow ~= show) == base and (failedClose ~= close) == base and (failedNew ~= new) == base, result)
    patches.teardownAll(retry)
    assert(UI.show == failedShow and UI.close == failedClose and books.new == failedNew)
    repair("simpleui-late", result)
    if base then patches.teardownAll(partial) end
    assert(UI.show == show and UI.close == close and books.new == new)
end

return retryLayout, retryWidgets
