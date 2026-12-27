local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

return function(Quote, baseline, minimum, screen)
    local function checkDock(viewer)
        local source = viewer.original_preview or viewer.frame[1][2]
        local preview = source.dimen
        local body = viewer.textw.dimen
        local dock = viewer.button_table.dimen
        if not baseline then
            local group = viewer.original_truncated and source[1][1] or source[1]
            local heading, quote = group[1], group[3]
            assert((heading.face.is_real_bold or heading.bold)
                and (not quote or not (quote.face.is_real_bold or quote.bold)),
                "Only the heading of the original text should be bold")
        end
        local copy = viewer.button_table:getButtonById("copy_translation")
        local selected_copy = viewer.button_table:getButtonById("copy_selection")
        assert(selected_copy and selected_copy.icon == "hl.copy" or copy and copy.text == "Copy translation",
            "The copy action did not match its context")
        local note = viewer.button_table:getButtonById("book_note")
        assert(not note or (viewer.selected_translation and note.icon == "hl.note"))
        local lookup = viewer.button_table:getButtonById("lookup_selection")
        assert(not lookup or lookup.icon == "hl.dict")
        if not baseline then
            local title = viewer.titlebar.dimen
            assert(viewer.frame[1][2] == source and source.background == Quote.background
                and title.y + title.h <= preview.y and preview.y + preview.h <= body.y,
                "Original text should sit below the title and above the translation")
        end
        if not viewer.selected_translation then
            assert(#viewer.button_table.buttons == 1 and #viewer.button_table.buttons[1] == 1)
            assert(copy.dimen.w - copy.label_widget:getSize().w >= 2 * math.ceil(minimum / 4))
        end
        assert(preview.y >= 0 and dock.y + dock.h <= screen:getHeight())
        assert(dock:notIntersectWith(body) and dock:notIntersectWith(preview) and body:notIntersectWith(preview),
            "Original, translation and actions overlap")
        for _, button in ipairs(viewer.button_table.buttons_layout[1]) do
            if button.text or button.icon == "hl.copy" then
                local box = button.dimen
                assert(box.w >= minimum and box.h >= minimum and not button.did_truncation_tweaks,
                    "Invalid Translator action target: " .. (button.text or button.icon))
            end
        end
    end

    local function openMenu(viewer, slot)
        UIManager:forceRePaint()
        local trigger = viewer.titlebar.left_button
        local box = trigger.dimen
        assert(box.w >= minimum and box.h >= minimum)
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
            x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2),
        } }))
        local menu = assert(viewer[slot or "child"])
        assert(UIManager:getTopmostVisibleWidget() == menu)
        UIManager:forceRePaint()
        return menu, trigger
    end

    local function selectWord(viewer)
        local inner = viewer.scroll_text_w.text_widget
        local position = Geom:new{
            x = inner.dimen.x + inner.line_height_px,
            y = inner.dimen.y + math.floor(inner.line_height_px / 2),
        }
        UIManager:sendEvent(Event:new("Gesture", {ges = "hold", pos = position}))
        UIManager:sendEvent(Event:new("Gesture", {ges = "hold_release", pos = position}))
        assert(viewer.selected_translation == "Fixture", "Could not select the fixture word")
        UIManager:forceRePaint()
        checkDock(viewer)
    end

    return checkDock, openMenu, selectWord
end
