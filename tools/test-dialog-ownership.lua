local tools = arg[0]:match("^(.*[/])") or "./"
local root = tools .. "../"
local packaged = arg[2]
if arg[1] == "--packaged" then assert(packaged, "Expected --packaged KOREADER_DIRECTORY") end
local core = (packaged or root .. "runtime/kindlehf-v2025.10/koreader") .. "/frontend/"
local addons = packaged or root .. "addons"

local function loadMethod(file, class, method, env)
    local stream = assert(io.open(file))
    local source = stream:read("*a")
    stream:close()
    local first = assert(source:find("function " .. class .. ":" .. method .. "(", 1, true))
    local last = assert(source:find("\nend", first, true)) + 3
    setfenv(assert(loadstring(source:sub(first, last), method)), setmetatable(env, { __index = _G }))()
end

local function noop() end
local function identity(value) return value end
local logger = { dbg = noop, info = noop, warn = noop }
local Event = { new = function(_, name) return { handler = "on" .. name } end }
local UIManager = { _window_stack = {}, _dirty = {}, setDirty = noop, _refresh = noop }
loadMethod(core .. "ui/uimanager.lua", "UIManager", "close",
    { UIManager = UIManager, logger = logger, Event = Event, Input = {} })
loadMethod(core .. "ui/uimanager.lua", "UIManager", "isWidgetShown", { UIManager = UIManager })
loadMethod(core .. "ui/uimanager.lua", "UIManager", "getTopmostVisibleWidget", { UIManager = UIManager })

loadMethod(core .. "ui/uimanager.lua", "UIManager", "show",
    { UIManager = UIManager, logger = logger, Event = Event, Input = {} })

local function widget(opts)
    opts = opts or {}
    function opts:handleEvent(event)
        local handler = self[event.handler]
        if handler then handler(self) end
    end
    return opts
end

local function assertStack(...)
    assert(#UIManager._window_stack == select("#", ...), "unexpected number of windows")
    for i, current in ipairs(UIManager._window_stack) do
        assert(current.widget == select(i, ...), "unexpected contents of window stack")
    end
end

package.loaded["ui/uimanager"] = UIManager
dofile(addons .. "/patches/2-dialog-ownership.lua")
local Windows = require("kindle_dialog_ownership")

local function testLifecycle()
    local repaired = true
    for _, event in ipairs({ "onFlushSettings", "onCloseWidget" }) do
        local unrelated, owner, sibling, faulty = widget(), widget(), widget(), widget()
        local original_error = {}
        local fail = true
        faulty[event] = function()
            if fail then error(original_error) end
        end
        local owner_closes = 0
        function owner:onCloseWidget() owner_closes = owner_closes + 1 end
        UIManager:show(unrelated)
        UIManager:show(owner)
        Windows.show(owner, sibling, "sibling")
        Windows.show(owner, faulty, "faulty")

        local ok, err = pcall(UIManager.close, UIManager, owner)
        assert(not ok and err == original_error, "close must propagate the original error")
        local keeps_owner = owner.faulty == faulty and faulty._kindle_dialog_owner == owner
        local closes_sibling = owner.sibling == nil and sibling._kindle_dialog_owner == nil
        local clears_flags = not Windows.isClosing(owner) and not Windows.isClosing(faulty)
        assert(owner_closes == 0, "owner tore down while a child is still open")
        assert(UIManager._window_stack[1].widget == unrelated and UIManager:isWidgetShown(faulty),
            "First attempt changed the unrelated window or removed the failed one")

        fail = false
        UIManager:close(owner)
        Windows.close(owner)
        UIManager:close(owner)
        local retry_closes = #UIManager._window_stack == 1 and UIManager._window_stack[1].widget == unrelated
            and not owner.faulty and not Windows.lastChild(owner) and not faulty._kindle_dialog_owner
            and owner_closes == 1
        print(("window_close	%s	%s	%s	%s	%s"):format(event, tostring(keeps_owner),
            tostring(closes_sibling), tostring(clears_flags), tostring(retry_closes)))
        if keeps_owner and closes_sibling and clears_flags and retry_closes then
            UIManager:show(owner)
            UIManager:close(owner)
            assert(owner_closes == 2, "reopened owner did not handle close")
        else
            repaired = false
            UIManager:close(faulty)
            UIManager:close(sibling)
        end
        UIManager:close(unrelated)
        assertStack()
    end
    assert(repaired, "WINDOW_CLOSE_RETRY_ORPHANS")

    local parent, owner, replacement = widget(), widget(), widget()
    local fail = true
    function owner:onCloseWidget()
        if fail then error("owner close failed") end
    end
    UIManager:show(parent)
    Windows.show(parent, owner, "active")
    Windows.show(parent, replacement, "reserved")
    assert(not pcall(Windows.track, parent, replacement, "active"))
    assert(parent.active == owner and not Windows.isClosing(owner), "failed owner lost its slot")
    assert(parent.reserved == replacement and replacement._kindle_dialog_owner == parent,
        "failed replacement lost its former owner")
    fail = false
    Windows.track(parent, replacement, "active")
    assert(parent.active == replacement and not parent.reserved)
    assertStack(parent, replacement)
    UIManager:close(parent)
    assertStack()
    print("Dialog ownership close and retry passed")
end

local function testShow()
    local parent, nested = widget(), widget()
    Windows.track(parent, nested, "active")
    assert(not pcall(Windows.track, nested, parent))
    assert(not pcall(Windows.track, parent, parent))
    assert(parent.active == nested and not Windows.lastChild(nested))
    Windows.detach(nested)
    for _, stage in ipairs({ "before", "after", "close-error", "transfer" }) do
        local owner, other, child = widget(), widget(), widget()
        local original_error, fail, closes = {}, true, 0
        setmetatable(child, { __index = function(_, key)
            -- UIManager checks modal before inserting the widget.
            if fail and stage == "before" and key == "modal" then error(original_error) end
        end })
        function child:onShow()
            if not fail then return end
            if stage == "transfer" then Windows.track(other, self, "active") end
            error(original_error)
        end
        function child:onCloseWidget()
            closes = closes + 1
            if fail and stage == "close-error" then error("cleanup failed") end
        end
        UIManager:show(owner)
        UIManager:show(other)
        local ok, err = pcall(Windows.show, owner, child, "active")
        assert(not ok and err == original_error, "lost original show error")
        fail = false
        if stage == "close-error" or stage == "transfer" then
            local current = stage == "transfer" and other or owner
            assertStack(owner, other, child)
            assert(current.active == child and Windows.lastChild(current) == child)
            assert(child._kindle_dialog_owner == current and not Windows.isClosing(child))
            assert(closes == (stage == "transfer" and 0 or 1))
            Windows.show(current, child, "active")
            assertStack(owner, other, child)
            Windows.close(child)
        else
            assert(closes == (stage == "before" and 0 or 1))
        end
        assertStack(owner, other)
        assert(not owner.active and not other.active and not Windows.lastChild(owner) and not Windows.lastChild(other))
        assert(not child._kindle_dialog_owner and not child._kindle_dialog_slot)
        Windows.show(owner, child, "active")
        Windows.show(owner, child, "active")
        assertStack(owner, other, child)
        assert(#owner._kindle_dialog_children == 1 and owner.active == child)
        UIManager:close(owner)
        assertStack(other)
        UIManager:close(other)
        assertStack()
    end
    local owner, first, next_dialog = widget(), widget(), widget()
    local calls = 0
    local function accept() calls = calls + 1 end
    first.ok_callback, next_dialog.ok_callback = accept, accept
    UIManager:show(owner)
    Windows.confirm(owner, first, "confirm")
    Windows.confirm(owner, next_dialog, "confirm")
    first.ok_callback()
    assert(calls == 0 and owner.confirm == next_dialog)
    next_dialog.ok_callback()
    UIManager:close(owner)
    next_dialog.ok_callback()
    assert(calls == 1)
    assertStack()
    print("Dialog ownership show and retry passed")
end

if arg[1] ~= "--notes" then
    testLifecycle()
    testShow()
end
if arg[1] ~= "--lifecycle" then
    local testNotes = assert(loadfile(tools .. "test-dialog-ownership/notes.lua")){
        source = not packaged, addons = addons, assertStack = assertStack, core = core, Event = Event,
        identity = identity, loadMethod = loadMethod, logger = logger, noop = noop,
        assistant = dofile(tools .. "test-assistant-fixture.lua"), UIManager = UIManager, widget = widget,
    }
    testNotes()
end
