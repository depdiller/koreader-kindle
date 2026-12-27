-- Native event routing, window stack, scheduler and ReaderView rotation without SDL.
local frontend = "runtime/kindlehf-v2025.10/koreader/frontend/"
local function noop() end
local function identity(value) return value end
local screen = { mode = 0, w = 1272, h = 1696 }
function screen:getRotationMode() return self.mode end
function screen:getWidth() return self.w end
function screen:getHeight() return self.h end
function screen:getSize() return { w = self.w, h = self.h } end
function screen:setRotationMode(mode)
    if mode % 2 ~= self.mode % 2 then self.w, self.h = self.h, self.w end
    self.mode = mode
end

local deps = {
    device = { screen = screen, input = {}, _UIManagerReady = noop },
    datastorage = { getDataDir = function() return "addons" end },
    dbg = { guard = noop }, logger = { dbg = noop }, gettext = identity,
    ["ffi/util"] = { template = identity }, ["ffi/blitbuffer"] = { gray = identity },
    ["ui/data/optionsutil"] = { getOptionText = noop },
    ["ui/widget/notification"] = { notify = noop },
    ["ui/hook_container"] = { new = noop },
    ["ui/time"] = { now = function() return 0 end, s = identity },
}
local env = setmetatable({
    require = function(name) return deps[name] or package.loaded[name] or {} end,
    G_reader_settings = { isTrue = noop, readSetting = noop },
    G_defaults = { readSetting = function() return 0 end },
    table = setmetatable({
        pack = function(...) return { n = select("#", ...), ... } end,
    }, { __index = table }),
}, { __index = _G })
local function run(path)
    return setfenv(assert(loadfile(path)), env)()
end
local function native(name)
    deps[name] = run(frontend .. name .. ".lua")
    return deps[name]
end
local Event = native("ui/event")
local UI = native("ui/uimanager")
native("ui/widget/eventlistener")
local Widget = native("ui/widget/widget")
local Container = native("ui/widget/container/widgetcontainer")
deps["ui/widget/overlapgroup"] = Container
deps["ui/widget/container/inputcontainer"] = Container
local ReaderView = native("apps/reader/modules/readerview")
local reader = Container:new{ document = {}, thumbnail = {}, onScreenResize = noop }
reader.view = ReaderView:extend{ ui = reader, dialog = reader, onSetDimensions = noop }
reader[1] = reader.view
deps["apps/reader/readerui"] = { instance = reader }

function env.dofile(path)
    path = path:gsub("addons/patches/kindlehf/", "addons/modules/kindlehf/")
    local module = run(path)
    if path:match("passage%-view.lua$") then
        -- Skip only the physical controls and text rasterization.
        function module:init()
            self.rotation = screen.mode
            self.dimen, self.page_area = screen:getSize(), screen:getSize()
        end
        module.loading = noop
    end
    return module
end
run("addons/patches/2-dialog-ownership.lua")
deps.kindle_action_layout = run("addons/modules/kindlehf/ui/action-placement.lua")
run("addons/patches/2-vocab-passage.lua")
local passage = require("kindle_vocab_passage")
local owner = Widget:new{}
local full, cancelled = 0, 0
function UI:setDirty(_, mode)
    if mode == "full" then
        assert(not owner._book_passage, "preview still covers the first reader refresh")
        full = full + 1
    end
end
function reader.thumbnail:getPageThumbnail(_, _, _, batch, ready)
    self.batch, self.ready = batch, ready
end
function reader.thumbnail:cancelPageThumbnailRequests(batch)
    assert(batch == self.batch)
    assert(owner._book_passage:viewportChanged(), "thumbnail cancelled before viewport changed")
    cancelled = cancelled + 1
end
UI:show(reader)
UI:show(owner)

local function rotate(target)
    local refreshes, cancellations = full, cancelled
    local mode = screen.mode
    local view = passage.show(owner, reader, 1, 5, function() return true end)
    local batch = assert(view.requests.pending)
    local function unchanged()
        UI:_checkTasks()
        assert(screen.mode == mode and full == refreshes)
        assert(owner._book_passage == view and UI:isWidgetShown(view), "preview closed without rotation")
        assert(view.requests.pending == batch and cancelled == cancellations)
    end
    -- A device event reaches the modal preview, but may never reach ReaderView.
    UI:sendEvent(Event:new("SetRotationMode", target))
    unchanged()
    UI:broadcastEvent(Event:new("SetRotationMode", mode))
    unchanged()
    UI:broadcastEvent(Event:new("SetRotationMode", nil))
    unchanged()
    UI:broadcastEvent(Event:new("SetRotationMode", target))
    assert(screen.mode == target and full == refreshes + 1 and not UI:isWidgetShown(view))
    UI:_checkTasks()
    assert(not owner._book_passage and not view.requests.pending and cancelled == cancellations + 1)
    assert(#UI._task_queue == 0 and UI:getTopmostVisibleWidget() == owner)
    reader.thumbnail.ready({}, batch, true)
end

rotate(1)
rotate(0)
rotate(2) -- Same dimensions, different orientation.
rotate(0)
screen.w, screen.h = 600, 800
rotate(3)
rotate(0)

-- A non-rotation resize still uses the deferred viewport guard.
local preview = passage.show(owner, reader, 1, 5, function() return true end)
UI:broadcastEvent(Event:new("ScreenResize"))
UI:_checkTasks()
assert(owner._book_passage == preview and preview.requests.pending)
screen.h = screen.h - 1
UI:broadcastEvent(Event:new("ScreenResize"))
UI:_checkTasks()
assert(not owner._book_passage and not preview.requests.pending and #UI._task_queue == 0)
print("Passage preserves blocked rotations and closes before the first rotated refresh")
