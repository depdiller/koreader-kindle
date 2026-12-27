local BD = require("ui/bidi")
local Device = require("device")
local Geom = require("ui/geometry")
local Pic = require("ffi/pic")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

local fixture = ...
local tap = fixture.controls.tap
local assertOnScreen = fixture.lookup.assertOnScreen
local target = fixture.target

return function(popup, output, released_probe)
    local mirrored = released_probe and BD.mirroredUILayout()
    local artifact = output .. "/dictionary-pencil" .. (mirrored and "-rtl" or "")
    local header = popup.dict_frame[1][3][1]
    local pencil = header[2]
    local counter = assert(popup.displaynb_text, "The editing fixture must have a result count")
    local count
    local paint, own_paint = counter.paintTo, rawget(counter, "paintTo")
    counter.paintTo = function(self, bb, x, y)
        local size = self:getSize()
        count = Geom:new{ x = x, y = y, w = size.w, h = size.h }
        return paint(self, bb, x, y)
    end
    local ok, err = pcall(function()
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
    end)
    counter.paintTo = own_paint
    assert(ok, err)
    assert(count, "The result count was not painted")
    local rect = pencil.ges_events.TapIconButton[1].range
    local glyph = pencil.image.dimen
    local metrics = assert(io.open(artifact .. ".tsv", "w"))
    metrics:write("part\tx\ty\tw\th\n")
    for _, part in ipairs({ { "pencil", rect }, { "glyph", glyph }, { "count", count } }) do
        local box = part[2]
        assertOnScreen(box)
        metrics:write(("%s\t%d\t%d\t%d\t%d\n"):format(part[1], box.x, box.y, box.w, box.h))
    end
    metrics:close()
    local glyph_size = Device.screen:scaleBySize(32)
    assert(glyph.w == glyph_size and glyph.h == glyph_size, "Dictionary pencil icon size changed")
    local screenshot = artifact .. ".png"
    Device.screen:shot(screenshot)
    local image = Pic.openPNGDocument(screenshot)
    local crop = image.image_bb:viewport(glyph.x, glyph.y, glyph.w, glyph.h)
    crop:writePNG(artifact .. "-glyph.png")
    local ink = 0
    for y = 0, glyph.h - 1 do
        for x = 0, glyph.w - 1 do
            if crop:getPixel(x, y):getColor8().a < 255 then ink = ink + 1 end
        end
    end
    crop:free()
    image:close()
    assert(ink > 0 and ink < glyph.w * glyph.h, "Dictionary pencil icon is absent from the screenshot")
    assert(rect.w >= target() and rect.h >= target(),
        ("PENCIL_HITBOX_BELOW_PROFILE_TARGET: %d×%d, target %d"):format(rect.w, rect.h, target()))
    assert(rect:contains(glyph) and not rect:intersectWith(count), "Pencil overlaps its neighboring result count")
    if released_probe then
        local target_gap = mirrored and count.x - (rect.x + rect.w) or rect.x - (count.x + count.w)
        assert(target_gap == 1, "The result count must leave one pixel outside the inclusive pencil target")
        local glyph_gap = mirrored and count.x - (glyph.x + glyph.w) or glyph.x - (count.x + count.w)
        local frame = popup.dict_frame
        local outer_gap = mirrored and glyph.x - frame.dimen.x - frame.bordersize
            or frame.dimen.x + frame.dimen.w - frame.bordersize - (glyph.x + glyph.w)
        assert(math.abs(outer_gap - glyph_gap - (Size.padding.default - 1)) <= 1,
            "The pencil glyph is not balanced between the result count and the frame edge")
        assert(frame.dimen:contains(rect), "The pencil target extends past the dictionary frame")
    end
    local close = popup.dict_title.right_button.ges_events.TapIconButton[1].range
    assert(rect.y > close.y + close.h, "TitleBar Close overlaps the pencil's top edge")
    local inputs = {}
    local function openAndClose(edge, x, y)
        tap(x, y)
        local editor = assert(popup.input_dialog)
        assert(UIManager:isWidgetShown(editor) and editor:getInputText() == popup.word,
            ("Dictionary pencil did not open its editor at %d,%d"):format(x, y))
        editor:onCloseDialog()
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == popup, "Closing the pencil editor did not return to Dictionary")
        inputs[#inputs + 1] = ("%s\t%d\t%d\tedit"):format(edge, x, y)
    end
    local x, y = rect.x + math.floor(rect.w / 2), rect.y + math.floor(rect.h / 2)
    openAndClose("left", rect.x, y)
    openAndClose("right", rect.x + rect.w - 1, y)
    openAndClose("top", x, rect.y)
    openAndClose("bottom", x, rect.y + rect.h - 1)
    local editor, index = popup.input_dialog, popup.dict_index
    local count_x, count_y = count.x + math.floor(count.w / 2), count.y + math.floor(count.h / 2)
    if released_probe then
        tap(count_x, count_y)
        assert(popup.input_dialog == editor and popup.dict_index == index and UIManager:getTopmostVisibleWidget() == popup)
        inputs[#inputs + 1] = ("count\t%d\t%d\tunchanged"):format(count_x, count_y)
        count_x = mirrored and count.x or count.x + count.w - 1
    end
    tap(count_x, count_y)
    assert(popup.input_dialog == editor and popup.dict_index == index and UIManager:getTopmostVisibleWidget() == popup,
        "Tapping the result count invoked the adjacent pencil")
    local sample = released_probe and "count-near-pencil" or "count"
    inputs[#inputs + 1] = ("%s\t%d\t%d\tunchanged"):format(sample, count_x, count_y)
    local input_log = assert(io.open(artifact .. "-input.tsv", "w"))
    input_log:write("sample\tx\ty\tresult\n", table.concat(inputs, "\n"), "\n")
    input_log:close()
end
