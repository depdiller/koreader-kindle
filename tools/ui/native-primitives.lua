-- Disposable SDL driver. Stock and installed runs construct the same native widgets.
local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Event = require("ui/event")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputDialog = require("ui/widget/inputdialog")
local ReaderUI = require("apps/reader/readerui")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local screen = require("device").screen
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local mode = assert(os.getenv("KINDLE_MENU_DESIGN"))
local deadline = time.now() + time.s(20)
local log = assert(io.open(output .. "/native.tsv", "w"))
local function record(...)
    local row = {}
    for i = 1, select("#", ...) do row[i] = tostring(select(i, ...)) end
    log:write(table.concat(row, "\t"), "\n")
    log:flush()
end
local function rect(name, box)
    record("box", name, box.x, box.y, box.w, box.h)
end
local function shot(name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end
local function gesture(kind, id, box)
    local x = box.x + math.floor(box.w / 2)
    local y = box.y + math.floor(box.h / 2)
    record(kind, id, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind, pos = Geom:new{ x = x, y = y }, time = time.now() }))
end
local function action(kind, id)
    return function() record("seen", kind, id) end
end
local function button(id, text)
    return { id = id, text = text, callback = action("tap", id), hold_callback = action("hold", id) }
end

-- Some text widgets have no retained outer rectangle. Observe their actual paint coordinates.
local function capture(name, entries)
    local rendered, restore = {}, {}
    for _, entry in ipairs(entries) do
        local id, widget = unpack(entry)
        local paint, own = widget.paintTo, rawget(widget, "paintTo")
        widget.paintTo = function(self, bb, x, y)
            local size = self:getSize()
            rendered[id] = { x = x, y = y, w = size.w, h = size.h }
            return paint(self, bb, x, y)
        end
        restore[#restore + 1] = function() widget.paintTo = own end
    end
    local ok, err = xpcall(function() shot(name) end, debug.traceback)
    for _, reset in ipairs(restore) do reset() end
    assert(ok, err)
    for _, entry in ipairs(entries) do rect(entry[1], assert(rendered[entry[1]], entry[1])) end
end

local function run(reader)
    for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
    assert((reader.koassistant ~= nil) == (mode == "project"), "Unexpected patch environment")
    record("environment", mode, reader.koassistant ~= nil)
    G_reader_settings:saveSetting("keyboard_layout", "en")
    local width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.8)
    local bar = TitleBar:new{
        title = "Reader", subtitle = "Заголовок", width = width,
        right_icon = "close", right_icon_tap_callback = action("tap", "icon"),
        right_icon_hold_callback = action("hold", "icon"),
    }
    local line = TextWidget:new{ text = "Écho — Привет", face = Font:getFace("cfont", 20) }
    local block = TextBoxWidget:new{
        text = "First line\nВторая строка", width = width, face = Font:getFace("cfont", 18),
    }
    local scene = FrameContainer:new{
        padding = 0, margin = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, covers_fullscreen = true,
        CenterContainer:new{
            dimen = Geom:new{ w = screen:getWidth(), h = screen:getHeight() },
            VerticalGroup:new{ align = "center", bar, line, block },
        },
    }
    UIManager:show(scene)
    capture("text", { {"title", bar.title_widget}, {"subtitle", bar.subtitle_widget}, {"line", line}, {"block", block} })
    rect("bar", bar.dimen)
    rect("icon", bar.right_button.dimen)
    record("lines", block:getAllLineCount())
    gesture("tap", "icon", bar.right_button.dimen)
    gesture("hold", "icon", bar.right_button.dimen)

    local dialog = ButtonDialog:new{
        title = "Choose", buttons = { { button("one", "First"), button("two", "Вторая") } },
    }
    UIManager:show(dialog)
    local one, two = dialog:getButtonById("one"), dialog:getButtonById("two")
    capture("buttons", { {"first", one.label_widget}, {"second", two.label_widget} })
    rect("dialog", dialog.dimen)
    rect("one", one.dimen)
    rect("two", two.dimen)
    gesture("tap", "one", one.dimen)
    gesture("hold", "two", two.dimen)
    UIManager:close(dialog)

    local input = InputDialog:new{
        title = "Type", input = "Draft", buttons = { { button("cancel", "Cancel"), button("save", "Save") } },
    }
    UIManager:show(input)
    input:onShowKeyboard()
    assert(input:isKeyboardVisible())
    local keyboard = input._input_widget.keyboard
    local save = input.button_table:getButtonById("save")
    capture("input", { {"heading", input.title_bar.title_widget}, {"save-text", save.label_widget} })
    rect("input", input.dialog_frame.dimen)
    rect("field", input._input_widget.dimen)
    rect("save", save.dimen)
    rect("keyboard", keyboard.dimen)
    local key
    for _, row in ipairs(keyboard.layout) do
        for _, item in ipairs(row) do
            if item.key == "q" then key = item end
        end
    end
    rect("q", assert(key, "No q key").dimen)
    record("keyboard", keyboard:getKeyboardLayout(), input:getInputText())
    gesture("tap", "q", key.dimen)
    shot("typed")
    record("typed", input:getInputText())
    gesture("tap", "save", save.dimen)
    gesture("hold", "save", save.dimen)
    UIManager:close(input)
    UIManager:close(scene)
    shot(mode == "stock" and "highlight" or "assistant-settings")
    log:close()
    reader:onClose(false)
end

local function verify()
    local reader = ReaderUI.instance
    if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
        assert(time.now() < deadline, "Reader did not become visible")
        UIManager:scheduleIn(0.05, verify)
        return
    end
    local ok, err = xpcall(function() run(reader) end, debug.traceback)
    if not ok then print(err) else print("KINDLE_UI_TEST_OK") end
    UIManager:quit(ok and 0 or 1)
end
UIManager:tickAfterNext(verify)
