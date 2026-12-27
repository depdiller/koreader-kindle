local root = "addons/modules/kindlehf/vocabulary/"
local Card = dofile(root .. "card.lua")
local SQLite = dofile(root .. "sqlite.lua")
local Definition = dofile(root .. "storage/definition.lua")
local Policy = dofile(root .. "storage/sync-policy.lua")
local exchange = dofile(root .. "storage/exchange.lua")

local function definitions()
    local expected = { id = "b", word = "word", note = "old", source = "book", due_time = 1 }
    local current = { id = "b", word = "word", note = "old", source = "book", due_time = 2 }
    local entry = { id = "b", word = "word", note = "new" }
    local function readSource(value) return value == "book" end
    local function complete(row) return row.note and readSource(row.source) end
    local function plan()
        local valid, reason = Definition.validate(Card, entry, expected)
        if not valid then return valid, reason end
        return Definition.plan(Card, entry, expected, current, readSource, complete)
    end
    local function rejected(outcome, reason)
        local result, detail = plan()
        assert(result == outcome and detail == reason)
    end

    assert(plan() == "edit")
    entry.source = "book"
    assert(plan() == "replace")
    current.source = "other"
    rejected(false, "changed_card")
    current = false
    rejected(nil, "missing_card")
    entry.id = "a"
    rejected(false, "changed_card")
    entry.id = nil
    rejected(nil, "missing_card")
    expected = nil
    assert(plan() == "insert")
    entry.source = "invalid"
    rejected(nil, "missing_source")
    entry.note = "  "
    rejected(nil, "missing_definition")
end

local function connection()
    local events = {}
    local function record(name) events[#events + 1] = name end
    local function open(path, mode)
        assert(path == "db" and mode == "rw")
        return {
            exec = function(_, sql) record(sql) end,
            close = function() error("close", 0) end,
        }
    end
    local ok, detail = SQLite.withConnection(open, "db", "rw", function(conn)
        conn:exec("COMMIT")
        return true, "saved"
    end, record)
    assert(ok and detail == "saved" and table.concat(events, ",") == "COMMIT,close")
    events = {}
    ok, detail = SQLite.withConnection(open, "db", "rw", function() error("write", 0) end, record)
    assert(ok == nil and detail == "write" and table.concat(events, ",") == "ROLLBACK,close")
end

local function targets()
    local before = {type = "dropbox", name = "A", url = "/", password = "first"}
    local after = {type = "dropbox", name = "A", url = "/", password = "second"}
    assert(not Policy.changed(before, after))
    assert(Policy.targetFields(before, "file")[6] ~= Policy.targetFields(after, "file")[6])
    after.name = "B"
    assert(Policy.changed(before, after))
    before.type, after.type = "webdav", "webdav"
    assert(not Policy.changed(before, after) and #Policy.targetFields(before, "file") == 5)
    after.username = "other"
    assert(Policy.changed(before, after))
    assert(Policy.validValidator("webdav", '"value"'))
    for _, value in ipairs({ 'W/"weak"', "bare", '"bad space"', '"line\nbreak"', '"a"b"' }) do
        assert(not Policy.validValidator("webdav", value))
    end
    assert(Policy.canRetry(412, true, 2) and not Policy.canRetry(412, true, 3))
    assert(Policy.canRetry(412, nil, 3) and not Policy.canRetry(500, nil, 0))
end

local function lostResponse(equal)
    local calls = {}
    local function record(name) calls[#calls + 1] = name end
    local remote = {
        provider = "webdav", path = "v2",
        pathFor = function(name) return name end,
        download = function(path)
            record(path)
            if #calls == 1 then return 404, nil, true end
            return 200, '"tag"'
        end,
        upload = function(path, revision, create_only)
            assert(path == "staged" and revision == nil and create_only)
            record("create")
            error("lost reply")
        end,
        matchesDownload = function(path)
            assert(path == "staged")
            record("verify")
            return equal
        end,
        clearDownload = function() record("clear") end,
    }
    local files = {
        upload = "staged", income = "download", legacy_name = "v1", legacy_base = "old",
        merge = function(path, cache, income, received)
            assert(path == "staged" and cache == "old" and income == "download" and received)
            record("merge")
            return true
        end,
        publish = function(upload, path, validator) return upload(path, validator) end,
    }
    local ok = exchange(remote, files, Policy, {warn = error, err = error})
    assert((ok == true) == equal)
    assert(table.concat(calls, ",") == "v2,v1,merge,create,v2,verify,clear")
end

-- Run KOReader's key matching, event dispatch, focus lookup and row hold handlers
-- without constructing the screen. Only this filter should replace the Menu action.
local function bookFilter()
    local runtime = "runtime/kindlehf-v2025.10/koreader/frontend/"
    local touch, shown, rowClass
    local function no() return false end
    local device = {
        hasDPad = no, hasScreenKB = no, hasKeyboard = no,
        hasKeys = function() return not touch end,
        isTouchDevice = function() return touch end,
        input = { group = { Back = "Back", PgFwd = "PgFwd", PgBack = "PgBack" } },
    }
    local function extend(parent, child)
        return setmetatable(child, { __index = parent })
    end
    local deps = {
        device = device,
        gettext = setmetatable({}, { __call = function(_, text) return text end }),
        ["ui/font"] = { getFace = function() return {} end },
        ["ui/uimanager"] = { show = function(_, widget) shown = widget end },
        ["ui/widget/container/widgetcontainer"] = { extend = extend },
        ["ui/event"] = { new = function(_, name) return "on" .. name end },
    }
    local function loadModule(path)
        local chunk = assert(loadfile(path))
        return setfenv(chunk, setmetatable({
            require = function(name) return deps[name] or {} end,
        }, { __index = _G }))()
    end
    local Key = loadModule(runtime .. "device/key.lua")
    local input = loadModule(runtime .. "ui/widget/container/inputcontainer.lua")
    deps["ui/widget/container/inputcontainer"] = input
    deps["ui/widget/focusmanager"] = loadModule(runtime .. "ui/widget/focusmanager.lua")
    function input:extend(class)
        if self == input then rowClass = class end
        return extend(self, class)
    end
    local sort = loadModule(runtime .. "ui/widget/sortwidget.lua")
    deps["ui/widget/sortwidget"] = sort
    function sort:new(spec)
        local widget = extend(self, spec)
        widget.key_events = {}
        widget:registerKeyEvents()
        widget.layout = {}
        for i, item in ipairs(spec.item_table) do
            widget.layout[i] = { extend(rowClass, { item = item, show_parent = widget }) }
        end
        widget.layout[3] = { {} } -- footer button, not a book
        widget.selected = { x = 1, y = 2 }
        function widget:handleEvent(handler) return self[handler](self) end
        function widget:_populateItems() self.refreshed = true end
        return widget
    end

    local db = { selectBooks = function()
        return { {id = 10, name = "First", filter = false}, {id = 20, name = "Second", filter = true} }
    end }
    local calls = 0
    local function showMenu(owner, row, refresh)
        assert(owner == shown and row == shown.item_table[2] and row.id == 20)
        assert(row.checked_func() and not shown.item_table[1].checked_func())
        calls = calls + 1
        refresh()
    end
    local open = loadModule(root .. "storage/book-filter.lua")(db, error, showMenu)
    local original = sort.onShowWidgetMenu
    local menu = Key:new("Menu", {})
    touch = false
    open({})
    local bindings = 0
    for _, binding in pairs(shown.key_events) do
        for _, seq in ipairs(binding) do
            if menu:match(seq) then bindings = bindings + 1 end
        end
    end
    assert(bindings == 1, "The book filter has competing Menu bindings")
    assert(shown:onKeyPress(menu) and calls == 1 and shown.refreshed, "Menu missed the focused book")
    for _, y in ipairs({3, 4}) do
        shown.selected.y = y
        assert(shown:onKeyPress(menu) and calls == 1, "Menu acted on a footer or missing row")
    end

    touch = true
    open({})
    assert(sort.onShowWidgetMenu == original and shown.onShowWidgetMenu == original)
    assert(shown:getFocusItem():onHoldTouch() and calls == 2 and shown.refreshed)
end

definitions()
bookFilter()
connection()
targets()
lostResponse(false)
lostResponse(true)
print("Storage: definition decisions, cleanup, target identity, lost upload replies and book Menu passed")
