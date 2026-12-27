-- Run from the repository root with luajit tools/test-kh1-ui.lua.
local function pure(name)
    local source = assert(loadfile("addons/modules/kindlehf/ui/" .. name .. ".lua"))
    return setfenv(source, {
        assert = assert, math = math, type = type, ipairs = ipairs, setmetatable = setmetatable,
    })()
end

local function checkRows()
    local rows = pure("action-rows")
    local filled = rows.iconRows(5, 197, 50, 3, true, 2)
    assert(#filled == 2 and filled[1].height == 50 and filled[2].count == 2)
    assert(table.concat(filled[1].widths, ",") == "64,64,65")
    assert(table.concat(filled[2].widths, ",") == "97,98")
    local aligned = rows.iconRows(5, 197, 50, 3, false, 2)
    assert(table.concat(aligned[2].widths, ",") == "64,64")
    assert(#rows.iconRows(0, 197, 50, 0, true, 2) == 0)
    assert(not pcall(rows.iconRows, 1, 197, 50, 0, true, 2))
    assert(rows.editInset(61, 31, 4, 7) == 13 and rows.editInset(61, 62, 4, 7) == 0)

    local copy = { id = "copy_selection", text = "Copy" }
    local lookup = { id = "lookup_selection", text = "Look up" }
    local label = { id = "save_definition", text = "Save" }
    local actions = { copy, label, { icon = "other" }, lookup, copy }
    local icons, labels = rows.selectionActions(actions, { "lookup_selection", "copy_selection", "copy_selection" })
    assert(#icons == 2 and icons[1] == lookup and icons[2] == copy)
    assert(#labels == 2 and labels[1] == label and labels[2].icon == "other")
    assert(not copy.icon and copy.text == "Copy" and not label.font_bold)
    assert(rows.actionOrMenu({}, "menu") == nil)
    assert(rows.actionOrMenu({ copy }, "menu") == copy)
    assert(rows.actionOrMenu(actions, "menu") == "menu")
end

local function checkPositions()
    local anchors = pure("action-anchors")
    local viewport = { x = 0, y = 0, w = 300, h = 400 }
    local box = { w = 100, h = 40 }
    local trigger = { x = 125, y = 150, w = 50, h = 20 }
    local selection = { { x = 0, y = 0, w = 300, h = 235 } }
    local function place(keep)
        local opts = { selection = selection, keep_selection_visible = keep, prefer_down = false }
        return anchors.place(box, trigger, opts, viewport, 4, 12, 8)
    end
    local pos, blocked, attached, covered = place(false)
    assert(pos.x == 100 and pos.y == 106 and blocked == 0 and attached and covered == 4000)
    pos, blocked, attached, covered = place(true)
    assert(pos.x == 100 and pos.y == 235 and blocked == 0 and not attached and covered == 0)

    -- Even the least obstructed position intersects the top and left frame.
    local tight = { x = 0, y = 0, w = 100, h = 40 }
    local backdrop
    pos, blocked, attached, covered, backdrop = anchors.place(box, trigger, { frames = { viewport } }, tight, 4, 12, 8)
    assert(pos.x == 4 and pos.y == 4 and blocked == 560 and backdrop)
    assert(not attached and covered == 0)
end

local function checkRefresh()
    local refresh = pure("action-refresh")
    assert(refresh.pixelRows(2, 10.25) == nil)
    local top, height = refresh.pixelRows(2.5, 10.5)
    assert(top == 2 and height == 11)
    top, height = refresh.pixelRows(2.5, 10.75)
    assert(top == 2 and height == 12)
    top, height = refresh.pixelRows(-0.25, 4)
    assert(top == -1 and height == 5)
end

local function checkGestures()
    local Pan = pure("quote-pan")
    local offset, calls = 0, 0
    local function move(origin, dy)
        calls = calls + 1
        local target = math.max(0, origin - dy)
        if target == offset then return end
        offset = target
        return true
    end
    local function onText(pos) return pos.y >= 0 and pos.y < 100 end
    local function threshold() return 500 end
    local pan = Pan.new(120, function() return offset end, move)
    local function send(kind, y, direction, time, start, distance)
        return pan:handle({
            ges = kind, pos = { y = y }, direction = direction, time = time,
            start_pos = start and { y = start }, distance = distance,
        }, onText, threshold)
    end
    assert(not send("pan", 40, "north", 0, 100))
    assert(send("pan", 35, "east", 0, 40) and calls == 0)
    assert(send("pan", 45, "south", 0, 40) and calls == 1 and offset == 0)
    -- A clamped move must not start the throttle. A release bypasses it.
    assert(send("pan", 30, "north", 1, 40) and offset == 10)
    assert(send("pan", 20, "north", 120, 40) and calls == 2)
    assert(send("pan", 15, "north", 121, 40) and offset == 25)
    assert(send("pan_release", -10) and offset == 50)
    assert(not send("pan_release", -12) and offset == 50)
    assert(send("swipe", 20, "northwest", nil, nil, 499) and offset == 50)
    assert(send("pan", 10, "north", 130, 20) and offset == 60)
    local consumed, repaint = send("swipe", 20, "northwest", nil, nil, 500)
    assert(not consumed and repaint and offset == 50)
    assert(not send("pan_release", 30))
    assert(pan:handle({ ges = "swipe", pos = { y = 15 }, end_pos = { y = 35 },
        direction = "south" }, onText, threshold) and offset == 30)
    assert(send("pan", 15, "north", 200, 30) and offset == 45)
    assert(not send("touch", 60))
    assert(not send("multiswipe", 45) and offset == 45)
end

-- Run the real KOReader stack operations and event dispatch without a display.
local function windowStack()
    local core = "runtime/kindlehf-v2025.10/koreader/frontend/ui/"
    local stream = assert(io.open(core .. "uimanager.lua"))
    local source = stream:read("*a")
    stream:close()
    local function noop() end
    local ui = { _window_stack = {}, _dirty = {}, setDirty = noop, _refresh = noop }
    local env = setmetatable({
        UIManager = ui, logger = { dbg = noop }, Input = {},
        Event = { new = function(_, name) return { handler = "on" .. name, args = { n = 0 } } end },
        package = { loaded = {} },
        require = function(name) assert(name == "ui/uimanager") return ui end,
    }, { __index = _G })
    for _, name in ipairs({ "show", "close", "isWidgetShown" }) do
        local method = assert(source:match("function UIManager:" .. name .. "%(.-\nend"))
        setfenv(assert(loadstring(method, name)), env)()
    end
    setfenv(assert(loadfile("addons/patches/2-dialog-ownership.lua")), env)()
    return ui, env.package.loaded.kindle_dialog_ownership, dofile(core .. "widget/eventlistener.lua")
end

-- Vocabulary also opens _vocab_card with no owner. The slot then has no
-- backing field, even when onShow creates live and already closed children.
local function checkOwnerlessCard()
    local ui, windows, widget = windowStack()
    local other, card, live, closed = widget:new(), widget:new(), widget:new(), widget:new()
    local failure, closes = {}, {}
    local function count(self) closes[self] = (closes[self] or 0) + 1 end
    card.onCloseWidget, live.onCloseWidget, closed.onCloseWidget = count, count, count
    ui:show(other)
    function card:onShow()
        assert(ui:isWidgetShown(self) and not windows.ownerOf(self) and self._kindle_dialog_slot == nil)
        windows.show(self, live, "editor")
        windows.show(self, closed, "menu")
        windows.close(closed)
        error(failure)
    end
    local ok, err = pcall(windows.show, nil, card, "_vocab_card")
    assert(not ok and err == failure)
    assert(not ui:isWidgetShown(card), "failed ownerless card remained on the stack")
    assert(not ui:isWidgetShown(live) and not ui:isWidgetShown(closed))
    assert(closes[card] == 1 and closes[live] == 1 and closes[closed] == 1)
    assert(not card.editor and not card.menu and not windows.lastChild(card))
    assert(not windows.ownerOf(live) and not windows.ownerOf(closed))
    assert(#ui._window_stack == 1 and ui:isWidgetShown(other))

    card.onShow = nil
    windows.show(nil, card, "_vocab_card")
    windows.show(nil, card, "_vocab_card")
    assert(#ui._window_stack == 2 and windows.isActive(card))
    windows.close(card)
    assert(closes[card] == 2 and closes[live] == 1 and closes[closed] == 1)

    -- A new owner acquired during onShow is responsible for closing the card.
    function card:onShow()
        windows.track(other, self, "_vocab_card")
        error(failure)
    end
    ok, err = pcall(windows.show, nil, card, "_vocab_card")
    assert(not ok and err == failure and other._vocab_card == card)
    assert(windows.ownerOf(card) == other and windows.isActive(card) and closes[card] == 2)
    windows.close(other)
    assert(#ui._window_stack == 0 and closes[card] == 3)
end

local function checkFailedShow()
    local ui, windows, widget = windowStack()
    for _, closed in ipairs({ false, true }) do
        local card, failure, closes = widget:new(), {}, 0
        function card:onCloseWidget() closes = closes + 1 end
        function card:onShow()
            assert(ui:isWidgetShown(self))
            if closed then ui:close(self) end
            error(failure)
        end
        local ok, err = pcall(windows.show, nil, card, "_vocab_card")
        assert(not ok and err == failure)
        assert(closes == 1 and #ui._window_stack == 0, "ownerless card must close exactly once")
    end
end

checkRows()
checkPositions()
checkRefresh()
checkGestures()
checkFailedShow()
checkOwnerlessCard()
print("Shared UI rows, placement, refresh bounds, quote gestures and ownerless cards passed")
