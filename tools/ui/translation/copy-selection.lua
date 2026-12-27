local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

return function(session, viewer)
    local output, minimum, original = session.output, session.minimum, session.original
    local translation, details, stage = session.translation, session.details, session.stage
    local findButton, checkCopy, openMenu = session.findButton, session.checkCopy, session.openMenu
    local selectWord = session.selectWord

    checkCopy(assert(viewer.button_table:getButtonById("copy_translation")), translation)
    local function checkMore(label, value)
        local menu, trigger = openMenu(viewer)
        local popup = menu.dimen
        local button = trigger.dimen
        local glyph, header = trigger.image.dimen, viewer.titlebar.dimen
        local geometry = assert(io.open(output .. "/translation-more-anchor.tsv", "w"))
        geometry:write("part\tx\ty\tw\th\n")
        for name, rect in pairs({ dialog = popup, trigger = button, glyph = glyph, header = header,
                dock = viewer.button_table.dimen,
                owner = viewer.frame.dimen }) do
            geometry:write(("%s\t%d\t%d\t%d\t%d\n"):format(name, rect.x, rect.y, rect.w, rect.h))
        end
        geometry:close()
        assert(popup.x == glyph.x and popup.y == glyph.y + glyph.h,
            "The Translate menu is detached from the title-bar icon")
        assert(popup.x >= 0 and popup.x + popup.w <= Device.screen:getWidth()
            and popup.y + popup.h <= Device.screen:getHeight(), "Translate menu overflows the screen")
        stage("translation-more")
        for _, row in ipairs(menu.buttontable.buttons_layout) do
            assert(#row == 1 and row[1].dimen.h >= minimum and not row[1].did_truncation_tweaks,
                "Translate commands should be readable in one column")
        end
        assert(not findButton(menu.buttontable, "Copy translation"),
            "More repeats the primary Copy translation command")
        checkCopy(assert(findButton(menu.buttontable, label)), value)
        assert(UIManager:getTopmostVisibleWidget() == viewer)
    end
    checkMore("Copy original", original)
    checkMore("Copy original and translation", original .. "\n\n" .. translation)
    checkMore("Copy all with details", original .. "\n\n" .. translation .. "\n\n" .. details)
    local outside_menu = openMenu(viewer)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = 1, y = 1 } }))
    assert(not UIManager:isWidgetShown(outside_menu) and not viewer.child
        and UIManager:getTopmostVisibleWidget() == viewer, "Outside tap did not dismiss only Translator More")
    local obsolete_menu = openMenu(viewer)
    viewer:reinit()
    assert(not UIManager:isWidgetShown(obsolete_menu) and not viewer.child
        and UIManager:getTopmostVisibleWidget() == viewer, "Translator kept its old More menu after relayout")
    UIManager:forceRePaint()
    selectWord(viewer)
    stage("translation-selection")
    local selection_menu = openMenu(viewer)
    assert(selection_menu:onClose() and viewer.selected_translation == "Fixture",
        "Opening the title menu discarded the translation selection")
    assert(not viewer.button_table:getButtonById("save_definition"), "Long source was offered as a headword")
    local function scrollSelection(gesture, direction)
        local scroll = viewer.scroll_text_w
        local inner = scroll.text_widget
        local first_visible = inner:getVisibleHeightRatios()
        local point = Geom:new{
            x = inner.dimen.x + math.floor(inner.dimen.w * 0.75),
            y = inner.dimen.y + math.floor(inner.line_height_px / 2),
        }
        UIManager:sendEvent(Event:new("Gesture", { ges = gesture, direction = direction, pos = point }))
        assert(inner:getVisibleHeightRatios() > first_visible, "Translation did not scroll after " .. gesture)
        assert(not viewer.selected_translation and not inner.highlight_rects
            and viewer.button_table:getButtonById("copy_translation")
            and not viewer.button_table:getButtonById("copy_selection"),
            "Translation kept actions for hidden selected text after " .. gesture)
        scroll:scrollToTop()
        selectWord(viewer)
    end
    scrollSelection("tap")
    scrollSelection("swipe", "north")
    checkCopy(assert(viewer.button_table:getButtonById("copy_selection")), "Fixture")
    assert(not viewer.selected_translation and viewer.button_table:getButtonById("copy_translation"))
    viewer:onClose()
end
