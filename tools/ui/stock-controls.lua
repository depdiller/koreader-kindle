local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/stock-controls/"
local Bidi = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local gettext = require("gettext")
local time = require("ui/time")

local Control = {}
local screen = Device.screen

local function gesture(kind, box, x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = kind, pos = Geom:new{ x = box.x + x, y = box.y + (y or math.floor(box.h / 2)) }, time = time.now(),
    }))
end

local function saveRect(log, kind, id, box)
    log:write(("%s\t%s\t%d\t%d\t%d\t%d\n"):format(kind, id, box.x, box.y, box.w, box.h))
end

local function shot(output, name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function nativeFixture(calls, captions)
    local function spec(id, text, enabled)
        return {
            id = id, text = text, enabled = enabled ~= false,
            callback = function() calls[#calls + 1] = "tap:" .. id end,
            hold_callback = function() calls[#calls + 1] = "hold:" .. id end,
        }
    end
    local width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.8)
    local short = spec("start", captions and captions.short or "Start aligned")
    short.align, short.width = captions and "center" or "left", math.floor(width / 2)
    local button = Button:new(short)
    local long = captions and captions.long or "A reasonably long native button label"
    local wrapped = spec("wrap", long)
    wrapped.width = math.floor(width / 3)
    local grid = ButtonTable:new{
        width = width, zero_sep = true,
        sep_width = captions and 3 or nil,
        buttons = {
            { spec("disabled", captions and captions.next or "Disabled", false),
                spec("enabled", captions and captions.short or "Enabled") },
            { wrapped, spec("neighbor", captions and captions.next or "Next") },
        },
    }
    local content = VerticalGroup:new{ align = "center", button }
    local buttons = { { id = "start", widget = button } }
    if captions then
        local direct = spec("direct-wrap", long)
        direct.width = wrapped.width
        local multiline = Button:new(direct)
        content[#content + 1] = VerticalSpan:new{ width = Size.span.vertical_default }
        content[#content + 1] = multiline
        buttons[#buttons + 1] = { id = "direct-wrap", widget = multiline }
    end
    content[#content + 1] = grid
    local scene = FrameContainer:new{
        padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, covers_fullscreen = true,
        CenterContainer:new{
            dimen = Geom:new{ w = screen:getWidth(), h = screen:getHeight() },
            content,
        },
    }
    UIManager:show(scene)
    for _, id in ipairs({ "disabled", "enabled", "wrap", "neighbor" }) do
        buttons[#buttons + 1] = { id = id, widget = assert(grid:getButtonById(id)) }
    end
    local label = grid:getButtonById("wrap").label_widget
    assert(label.getAllLineCount and label:getAllLineCount() > 1, "Native wrapping fixture is no longer multiline")
    return scene, buttons
end

local function native(output, name, mutation, captions)
    local calls = {}
    local scene, buttons = nativeFixture(calls, captions)
    local log = assert(io.open(output .. "/" .. name .. ".tsv", "w"))
    local renders, restore = {}, {}
    for _, entry in ipairs(buttons) do
        local label = entry.widget.label_widget
        local paint, own_paint = label.paintTo, rawget(label, "paintTo")
        label.paintTo = function(self, bb, x, y)
            if mutation and entry.id == "start" then x = x + 2 end
            local size = self:getSize()
            renders[entry.id] = { x = x, y = y, w = size.w, h = size.h }
            return paint(self, bb, x, y)
        end
        restore[#restore + 1] = function() label.paintTo = own_paint end
    end
    local ok, err = xpcall(function()
        shot(output, name)
        for _, entry in ipairs(buttons) do
            local button = entry.widget
            saveRect(log, "cell", entry.id, button.dimen)
            saveRect(log, "paint", entry.id, assert(renders[entry.id], entry.id))
            if captions then
                local label = button.label_widget
                local lines = label.getAllLineCount and label:getAllLineCount() or 1
                local visible = label.getVisLineCount and label:getVisLineCount() or 1
                local height = label.getLineHeight and label:getLineHeight() or renders[entry.id].h
                log:write(("lines\t%s\t%d\t%d\t%d\n"):format(entry.id, lines, visible, height))
            end
        end
    end, debug.traceback)
    for _, reset in ipairs(restore) do reset() end
    log:close()
    assert(ok, err)

    local input = assert(io.open(output .. "/" .. name .. "-input.tsv", "w"))
    for _, entry in ipairs(buttons) do
        local box = entry.widget.dimen
        local cx, cy = math.floor(box.w / 2), math.floor(box.h / 2)
        for _, kind in ipairs({ "tap", "hold" }) do
            local points = captions and { { cx, cy }, { 0, cy }, { box.w - 1, cy }, { cx, 0 }, { cx, box.h - 1 } }
                or { { kind == "tap" and box.w - 1 or 0, cy } }
            for _, point in ipairs(points) do
                local x, y = unpack(point)
                local before = #calls
                gesture(kind, box, x, y)
                local seen = table.concat(calls, ",", before + 1)
                local expected = entry.id ~= "disabled" and kind .. ":" .. entry.id or ""
                input:write(("%s\t%s\t%d\t%d\t%s\n"):format(kind, entry.id, box.x + x, box.y + y, seen))
                assert(seen == expected, "Native button input mismatch: " .. kind .. " " .. entry.id .. " → " .. seen)
            end
        end
    end
    input:close()
    UIManager:close(scene)
end

function Control.native(output, mutation)
    native(output, "native-controls" .. (mutation and "-shift" or ""), mutation)
end

function Control.captions(output)
    local language = gettext.current_lang
    local ok, err = xpcall(function()
        Bidi.setup("en")
        assert(not Bidi.mirroredUILayout() and not Bidi.rtlUIText())
        native(output, "native-captions-ltr", false, {
            short = "Open", next = "Return", long = "A reasonably long button label",
        })
        Bidi.setup("ar")
        assert(Bidi.mirroredUILayout() and Bidi.rtlUIText())
        native(output, "native-captions-rtl", false, {
            short = "فتح", next = "رجوع", long = "تعديل تعريف الكلمة في قاموس القراءة",
        })
    end, debug.traceback)
    Bidi.setup(language)
    assert(ok, err)
end


function Control.dividers(output)
    local log = assert(io.open(output .. "/native-dividers.tsv", "w"))
    for _, variant in ipairs({ "full", "hidden-with-gap", "no-gap" }) do
        local grid = ButtonTable:new{
            width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.8),
            sep_width = variant == "no-gap" and 0 or Size.line.medium,
            buttons = { {
                { id = "left", text = "Previous", no_vertical_sep = variant == "hidden-with-gap" },
                { id = "right", text = "Next" },
            } },
        }
        local scene = FrameContainer:new{
            padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, covers_fullscreen = true,
            CenterContainer:new{
                dimen = Geom:new{ w = screen:getWidth(), h = screen:getHeight() },
                grid,
            },
        }
        UIManager:show(scene)
        shot(output, "native-divider-" .. variant)
        for _, name in ipairs({ "left", "right" }) do
            saveRect(log, variant, name, grid:getButtonById(name).dimen)
        end
        UIManager:close(scene)
    end
    log:close()
end

Control.wikipedia = assert(loadfile(scenarioDir .. "wikipedia.lua")){
    gesture = gesture, saveRect = saveRect, screen = screen,
}
Control.standalone = assert(loadfile(scenarioDir .. "assistant.lua")){
    gesture = gesture, screen = screen, shot = shot,
}
return Control
