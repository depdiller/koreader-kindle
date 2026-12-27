local ButtonDialog = require("ui/widget/buttondialog")
local Layout = require("kindle_action_layout")
local Screen = require("device").screen
local Size = require("ui/size")
local UI = require("ui/uimanager")

local fixture = ...
local gesture = fixture.gesture
local inside = fixture.inside
local languages = fixture.languages
local press = fixture.press
local top = fixture.top

local function grid(lang)
    local short, long = unpack(languages[lang])
    long = long:rep(12)
    local rows, calls, metrics = {}, {}, {}
    local function cell(id, label, size)
        return { id = id, text = label, font_size = size, avoid_text_truncation = false,
            callback = function() calls[#calls + 1] = "tap-" .. id end,
            hold_callback = function() calls[#calls + 1] = "hold-" .. id end }
    end
    local fonts = { 14, 16, 18, 20, 24 }
    for i, size in ipairs(fonts) do
        rows[i] = { cell("long" .. i, long, size), cell("short" .. i, short, size) }
    end
    local disabled = cell("disabled", short, 16)
    disabled.enabled = false
    rows[#rows + 1] = { disabled }
    local wrapped = cell("wrapped", long, 18)
    local width = math.floor(Screen:getWidth() * 0.88)
    local labels = Layout.selectionRows({}, { wrapped }, width, nil, true)
    rows[#rows + 1] = labels[1]
    local dialog = ButtonDialog:new{ buttons = rows, width = width }
    Layout.installWrappedLabels(dialog)
    UI:show(dialog)
    assert(top() == dialog and not dialog.cropping_widget)
    local function check(button, kind, x)
        local before = #calls
        press(button.dimen, x, kind)
        assert(top() == dialog and #calls == before + 1)
    end
    for i, size in ipairs(fonts) do
        local first, second = dialog:getButtonById("long" .. i), dialog:getButtonById("short" .. i)
        local a, b = first.dimen, second.dimen
        assert(first.label_widget.face.orig_size == size and first.label_widget:isTruncated())
        assert(second.label_widget.face.orig_size == size and not second.label_widget:isTruncated())
        assert(a.y == b.y and (a.x > b.x) == (lang == "ar"))
        local left, right = a, b
        if a.x > b.x then left, right = b, a end
        assert(right.x - left.x - left.w == Size.line.medium)
        metrics[#metrics + 1] = size .. "=" .. inside(a) .. "/" .. inside(b)
        for _, edge in ipairs({ 0, 1 }) do
            check(first, "tap", edge * (a.w - 1))
            assert(calls[#calls] == "tap-long" .. i)
            check(second, "hold", edge * (b.w - 1))
            assert(calls[#calls] == "hold-short" .. i)
        end
        local n = #calls
        press(left, left.w)
        -- GestureDetector gives taps zero area. Geom:contains includes the trailing edge.
        assert(#calls == n + 1 and calls[#calls] == (a.x < b.x and "tap-long" or "tap-short") .. i)
        if Size.line.medium > 1 then
            press(left, left.w + 1)
            assert(#calls == n + 1)
        end
        assert(top() == dialog)
    end
    local inactive = dialog:getButtonById("disabled")
    local before = #calls
    press(inactive.dimen)
    press(inactive.dimen, 0, "hold")
    assert(#calls == before)
    local button = dialog:getButtonById("wrapped")
    local label = button.label_widget
    assert(label.text == long and label.line_with_ellipsis and label:getVisLineCount() == 3)
    check(button, "tap", 0)
    assert(calls[#calls] == "tap-wrapped")
    return dialog, table.concat(metrics, ";") .. ";" .. inside(button.dimen) .. ";" .. #calls
end

local function project(reader, point, lang, probe)
    local highlight = reader.highlight
    local factories = highlight._highlight_buttons
    local saved = {}
    for id, factory in pairs(factories) do
        if id == "koassistant_dialog" or id:match("^90_%d+_koassistant_") then
            saved[id], factories[id] = factory, nil
        end
    end
    local id, other = "90_101_koassistant_long_label", "90_999_koassistant_label_spacer"
    local title, calls = languages[lang][2]:rep(32), 0
    factories[id] = function()
        return { id = id, text = title, callback = function() calls = calls + 1 end }
    end
    factories[other] = function() return { text = languages[lang][1], callback = function() end } end
    local ok, err = pcall(function()
        gesture("hold", point)
        gesture("hold_release", point)
        local root = assert(highlight.highlight_dialog)
        press(root:getButtonById("highlight_ai").dimen)
        local menu = top()
        local action = assert(menu:getButtonById(id))
        local label = action.label_widget
        assert(label.line_with_ellipsis and label.text == title and label.face.orig_size == 18)
        assert(label.alignment == (lang == "ar" and "right" or "left"))
        assert(label:getSize().h <= action.dimen.h and calls == 0)
        probe("native.button-controls/button-and-button-table-with-overlay", "project-ellipsis-" .. lang,
            inside(action.dimen) .. "/" .. label:getAllLineCount())
        press(action.dimen)
        local full = top()
        assert(full ~= menu and full.text == title and calls == 0)
        local text = full.scroll_text_w.text_widget
        assert(text:getAllLineCount() > text:getVisLineCount())
        full.scroll_text_w:scrollToBottom()
        assert(select(2, text:getVisibleHeightRatios()) == 1)
        probe("native.button-controls/button-and-button-table-with-overlay", "project-full-" .. lang,
            tostring(text.virtual_line_num))
        press(full.button_table:getButtonById("close_full_action").dimen)
        assert(top() == menu and calls == 0)
        highlight:onClose()
        assert(top() == reader and not UI:isWidgetShown(menu))
    end)
    factories[id], factories[other] = nil, nil
    for key, factory in pairs(saved) do factories[key] = factory end
    assert(ok, err)
end

return grid, project
