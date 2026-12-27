local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

local fixture = ...
local answer = fixture.answer
local readerTasks = fixture.readerTasks
local referencePath = fixture.referencePath
local replaceDuring = fixture.replaceDuring
local tap = fixture.tap
local taskQueued = fixture.taskQueued
local top = fixture.top
local trackedStack = fixture.trackedStack
local watchClose = fixture.watchClose

local function openXRay(reader)
    local browser = require("koassistant_xray_browser")
    browser:show({ type = "fiction", characters = { { name = "Reader", description = answer } } },
        { title = "Stack fixture", enable_emoji = false, plugin = reader.koassistant }, reader)
    local menu = assert(browser.menu)
    UIManager:forceRePaint()
    tap(menu.item_group[1])
    tap(menu.item_group[1])
    local viewer = assert(browser._detail_viewer)
    assert(top() == viewer)
    return browser, menu, viewer
end

local function closeXRay(reader, browser, menu, detail, record)
    local action
    local schedule = UIManager.scheduleIn
    replaceDuring(UIManager, "scheduleIn", function(manager, seconds, callback, ...)
        if seconds == 0.2 then
            assert(not action, "Expected one delayed X-Ray action")
            action = callback
        end
        return schedule(manager, seconds, callback, ...)
    end, function() browser:showMentions("all") end)
    local queued = taskQueued(action)
    assert(queued, "X-Ray never submitted its production delayed action")
    local references = setmetatable({ reader = reader, menu = menu, detail = detail, action = action }, { __mode = "v" })
    local widgets = { [reader] = "reader", [menu] = "xray", [detail] = "detail" }
    local opened = trackedStack(widgets)
    local closed = watchClose(widgets, function() reader:onHome() end)
    local file_manager = require("apps/filemanager/filemanager").instance
    assert(file_manager and reader.document == nil)
    record("xray-close", opened, closed, trackedStack(widgets), queued, taskQueued(action),
        browser.ui == nil and browser.metadata == nil and browser.menu == nil and browser._detail_viewer == nil,
        ReaderUI.instance == nil)
    record("xray-task-reader-path", referencePath(action, reader) or "", readerTasks(reader, action))
    return references
end

local function observeStartupCallback(plugin, record)
    local addButtons = plugin.addFileDialogButtons
    function plugin:addFileDialogButtons()
        local detached = self.ui.document == nil and ReaderUI.instance ~= self.ui
        local already_registered = self.file_dialog_buttons_added == true
        self.addFileDialogButtons = nil
        local result = addButtons(self)
        record("startup-callback", detached, already_registered, result == true)
        return result
    end
end

return openXRay, closeXRay, observeStartupCallback
