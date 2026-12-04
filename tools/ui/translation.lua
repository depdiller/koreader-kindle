local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local Translator = require("ui/translator")
local time = require("ui/time")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")

local function findButton(table, label)
    for _, row in ipairs(table.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == label then return button end
        end
    end
end

return function(reader, point, output, finish)
    local Quote = require("kindle_quote_style")
    local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
    local screen = Device.screen
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local highlight = reader.highlight
    local native_query = Trapper.dismissableRunInSubprocess
    local native_copy = Device.input.setClipboardText
    local original = string.rep("An original passage with words from the source language. ", 40) .. "End of original."
    local translation = string.rep("Fixture response means example. ", 35) .. "End of translation."
    local details = "Romanization\nRomanized fixture"
    local copied, standalone, interrupted, show_details, natural_short

    local function stage(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
    end

    local function open(source)
        local menu
        if not standalone then
            highlight:onHold(nil, {pos = point})
            assert(highlight.selected_text and highlight.selected_text.text == source)
            highlight:onHoldRelease()
            menu = assert(highlight.highlight_dialog)
        end
        Trapper.dismissableRunInSubprocess = function()
            local result = { { {translation, source, nil, "Romanized fixture"} }, nil, "en" }
            if show_details then
                result[1][1][1] = "A short translated passage."
                result[6] = { { "noun", nil, { { "An alternate version" } } } }
                result[13] = { { "noun", { { "A definition" } } } }
            end
            if natural_short then
                result[1][1][4] = "Mōsugu ame ga yamu."
                result[3] = "ja"
            end
            return not interrupted, result
        end
        Translator:_showTranslation(source, true, "en", "en", not standalone)
        assert(not menu or not UIManager:isWidgetShown(menu), "Book menu remained open")
        UIManager:forceRePaint()
        return UIManager:getTopmostVisibleWidget()
    end

    local function checkDock(viewer)
        local source = viewer.original_preview or viewer.frame[1][2]
        local preview = source.dimen
        local body = viewer.textw.dimen
        local dock = viewer.button_table.dimen
        assert(body.y < preview.y, "Original appears before the translation")
        assert(not source[1][1].bold, "Original text is emphasized in bold")
        assert((viewer.button_table:getButtonById("copy_translation")
            or viewer.button_table:getButtonById("copy_selection")).icon == "hl.copy",
            "The familiar copy icon was lost")
        local more = viewer.button_table:getButtonById("translation_actions")
        local copy = viewer.button_table:getButtonById("copy_translation")
        if more and copy and more.dimen.y < copy.dimen.y + copy.dimen.h
                and copy.dimen.y < more.dimen.y + more.dimen.h then
            assert(more.dimen.y == copy.dimen.y and more.dimen.h == copy.dimen.h,
                "The Copy icon and Copy options do not share the dock height")
        end
        assert(not more or (not viewer.selected_translation and more.text == "Copy options…" and not more.did_truncation_tweaks),
            "Translator selection should expose its actions directly")
        local note = viewer.button_table:getButtonById("book_note")
        assert(not note or note.icon == "hl.note")
        local lookup = viewer.button_table:getButtonById("lookup_selection")
        assert(not lookup or lookup.icon == "hl.dict")
        if not baseline then
            assert(viewer.frame[1][#viewer.frame[1] - 1] == source and source.background == Quote.background,
                "The original should meet the translation with its shaded background")
        end
        if not baseline and more and note and not viewer.selected_translation then
            local actions = viewer.button_table.buttons
            for _, row in ipairs(actions) do
                for i = 1, #row - 1 do
                    if row[i].id == "translation_actions" and row[i + 1].id == "book_note" then
                        assert(row[i].no_vertical_sep == false,
                            "A note in the same row must have a boundary after the copy group")
                        assert(more.dimen.w - more.label_widget:getSize().w >= 2 * math.ceil(minimum / 5),
                            "Copy options has insufficient space next to the separator")
                    end
                end
            end
        end
        local card = viewer.button_table:getButtonById("view_card")
        if card and more then
            assert(card.dimen.w < dock.w / 2, "View card pushes the other actions against the dock edge")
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

    local function checkCopy(action, value)
        copied = nil
        action.callback()
        assert(copied == value, "Wrong clipboard content for " .. (action.text or action.icon))
        local notification = UIManager:getTopmostVisibleWidget()
        assert(notification.text == "Copied to clipboard.")
        UIManager:close(notification)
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

    local ok, err = xpcall(function()
        Device.input.setClipboardText = function(text) copied = text end
        interrupted = true
        UIManager:close(open("Reader"))
        assert(not highlight.highlight_dialog and not highlight.selected_text and not highlight.hold_pos,
            "Interrupted translation retained the book selection")
        interrupted, standalone = false, true

        local viewer = open(original)
        stage("translation")
        checkDock(viewer)
        assert(not viewer.button_table:getButtonById("book_note"), "Detached translation offers a book note")
        local preview = viewer.original_preview[1]
        assert(preview[2].line_with_ellipsis and preview[2].lines_per_page == 2)
        local body = viewer.scroll_text_w.text_widget
        assert(body:getAllLineCount() > body:getVisLineCount(), "Long translation lost scrollable space")
        viewer.scroll_text_w:scrollToBottom()
        assert(select(2, body:getVisibleHeightRatios()) == 1, "The end of the translation is unreachable")
        viewer.scroll_text_w:scrollToTop()
        local open_original = assert(findButton(preview[3], "Read full original…"))
        open_original.callback()
        local child = UIManager:getTopmostVisibleWidget()
        assert(child ~= viewer and child.title == "Original text" and child.text == original)
        stage("translation-original-start")
        child.scroll_text_w:scrollToBottom()
        stage("translation-original")
        child:onClose()
        assert(UIManager:getTopmostVisibleWidget() == viewer)

        checkCopy(assert(viewer.button_table:getButtonById("copy_translation")), translation)
        local function checkMore(label, value)
            local trigger = viewer.button_table:getButtonById("translation_actions")
            assert(trigger.label_widget.face.orig_size == 16 and not trigger.label_widget.bold
                and not trigger.did_truncation_tweaks)
            assert(viewer.button_table:getButtonById("copy_translation").dimen.w
                == require("kindle_action_layout").target(), "Translate Copy grew past a toolbar slot")
            trigger.callback()
            UIManager:forceRePaint()
            local menu = UIManager:getTopmostVisibleWidget()
            local popup = menu.dimen
            local button = trigger.dimen
            local gap = math.max(button.y - popup.y - popup.h, popup.y - button.y - button.h)
            local geometry = assert(io.open(output .. "/translation-more-anchor.tsv", "w"))
            geometry:write("part\tx\ty\tw\th\n")
            for name, rect in pairs({ dialog = popup, trigger = button, dock = viewer.button_table.dimen,
                    owner = viewer.frame.dimen }) do
                geometry:write(("%s\t%d\t%d\t%d\t%d\n"):format(name, rect.x, rect.y, rect.w, rect.h))
            end
            geometry:close()
            local size = require("ui/size")
            assert(gap >= 0 and gap <= size.padding.small + size.border.window + size.padding.button,
                ("Translate More opened %d px from its button"):format(gap))
            assert(popup.x < button.x + button.w and popup.x + popup.w > button.x,
                "Translate More did not align with its button")
            local frame = viewer.frame.dimen
            local clearance = require("kindle_action_layout").frameClearance()
            assert(popup.x >= frame.x + clearance and popup.x + popup.w <= frame.x + frame.w - clearance
                and popup.y >= frame.y + clearance and popup.y + popup.h <= frame.y + frame.h - clearance,
                "Translate menu crosses the result window border")
            stage("translation-more")
            assert(not findButton(menu.buttontable, "Copy translation"),
                "More repeats the primary Copy translation command")
            checkCopy(assert(findButton(menu.buttontable, label)), value)
            assert(UIManager:getTopmostVisibleWidget() == viewer)
        end
        checkMore("Copy original", original)
        checkMore("Copy original and translation", original .. "\n\n" .. translation)
        checkMore("Copy all with details", original .. "\n\n" .. translation .. "\n\n" .. details)
        assert(viewer.button_table:getButtonById("translation_actions")).callback()
        UIManager:forceRePaint()
        local outside_menu = assert(viewer.child)
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = 1, y = 1 } }))
        assert(not UIManager:isWidgetShown(outside_menu) and not viewer.child
            and UIManager:getTopmostVisibleWidget() == viewer, "Outside tap did not dismiss only Translator More")
        assert(viewer.button_table:getButtonById("translation_actions")).callback()
        local obsolete_menu = assert(viewer.child)
        viewer:reinit()
        assert(not UIManager:isWidgetShown(obsolete_menu) and not viewer.child
            and UIManager:getTopmostVisibleWidget() == viewer, "Translator kept its old More menu after relayout")
        UIManager:forceRePaint()
        selectWord(viewer)
        stage("translation-selection")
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

        standalone = false
        viewer = open("Reader")
        assert(viewer.context.selection == highlight.selected_text)
        assert(viewer.original_preview[1][3] == nil, "Short original displays an unnecessary full-view command")
        checkDock(viewer)
        stage("translation-with-note")
        local note = assert(viewer.button_table:getButtonById("book_note"), "Verified source cannot be added to a book note")
        note.callback()
        local editor
        for widget in UIManager:topdown_widgets_iter() do
            if widget._input_widget then editor = widget; break end
        end
        assert(editor and editor:getInputText() == translation, "Book note did not receive the exact translation")
        assert(#reader.annotation.annotations == 1 and reader.annotation.annotations[1].text:find("Reader", 1, true),
            "Book note is missing its source range")
        assert(editor.button_table:getButtonById("close")).callback()
        assert(#reader.annotation.annotations == 0, "Closing the editor left a temporary note")
        viewer:onClose()

        viewer = open("Reader")
        selectWord(viewer)
        local save = assert(viewer.button_table:getButtonById("save_definition"))
        local cancel = assert(viewer.button_table:getButtonById("cancel_selection"))
        local save_label, cancel_label = save.label_widget, cancel.label_widget
        assert(save_label.face.size == cancel_label.face.size and save_label.bold and not cancel_label.bold
            and not save.did_truncation_tweaks and not cancel.did_truncation_tweaks, "Translator selection toolbar typography")
        save.callback()
        assert(not viewer.selected_translation and require("vocab_notes").getDefinition("Reader") == "Fixture")
        local saved_notification = UIManager:getTopmostVisibleWidget()
        if saved_notification ~= viewer then UIManager:close(saved_notification) end
        UIManager:forceRePaint()
        checkDock(viewer)
        stage("translation-saved")
        local view_card = assert(viewer.button_table:getButtonById("view_card"), "Translate has no View card after saving")
        view_card.callback()
        local card = UIManager:getTopmostVisibleWidget()
        assert(card ~= viewer and card._kindle_dialog_owner == viewer)
        stage("translation-card")
        local outer, inner = viewer.frame.dimen, card.frame.dimen
        local inset = Size.padding.large
        assert(inner.x >= outer.x + inset and inner.x + inner.w <= outer.x + outer.w - inset
            and inner.y >= outer.y + inset and inner.y + inner.h <= outer.y + outer.h - inset,
            "The card and translation frames touch")
        local reader_position = reader.rolling.xpointer
        assert(findButton(card.button_table, "Source details")).callback()
        local source = UIManager:getTopmostVisibleWidget()
        assert(findButton(source.button_table, "View in book")).callback()
        local passage = assert(card._book_passage)
        assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(viewer))
        UIManager:forceRePaint()
        local close_page = passage.close_button.dimen
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
            x = close_page.x + math.floor(close_page.w / 2), y = close_page.y + math.floor(close_page.h / 2),
        } }))
        assert(UIManager:getTopmostVisibleWidget() == card and not UIManager:isWidgetShown(source)
            and reader.rolling.xpointer == reader_position,
            "Closing the passage did not return to the same Translate card")
        local close = card.titlebar.right_button.dimen
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
            x = close.x + math.floor(close.w / 2), y = close.y + math.floor(close.h / 2),
        } }))
        assert(UIManager:getTopmostVisibleWidget() == viewer, "Closing View card did not return to Translate")
        view_card.callback()
        UIManager:getTopmostVisibleWidget():handleEvent(Event:new("Close"))
        assert(UIManager:getTopmostVisibleWidget() == viewer, "Back from View card did not return to Translate")
        assert(#reader.annotation.annotations == 0, "Saving a definition created a book note")
        view_card.callback()
        card = UIManager:getTopmostVisibleWidget()
        card:onShowMenu()
        local menu = UIManager:getTopmostVisibleWidget()
        assert(findButton(menu.buttontable, "Delete")).callback()
        local confirmation = UIManager:getTopmostVisibleWidget()
        assert(confirmation.text == "Delete this Vocabulary card?")
        confirmation.ok_callback()
        assert(UIManager:getTopmostVisibleWidget() == viewer and not viewer.button_table:getButtonById("view_card")
            and not require("vocab_notes").hasWord("Reader"), "Translate kept View card after deletion")
        viewer:onClose()
        assert(not highlight.highlight_dialog and not highlight.selected_text)

        standalone = true
        show_details = true
        viewer = open("A short original passage.")
        local content = viewer.scroll_text_w.text_widget
        local first_heading = assert(content.text:find("Alternate translations:", 1, true))
        assert(content._ptf_char_is_bold[first_heading] and content._ptf_char_is_bold[1],
            "Supporting sections have no visible heading hierarchy")
        assert(content.text == viewer.text and not viewer.text:find(require("ui/widget/textboxwidget").PTF_HEADER, 1, true),
            "Visual formatting changed the plain translation")
        stage("translation-details")
        viewer:onClose()

        local long_translation = translation
        translation, show_details, natural_short = "The rain will stop soon.", false, true
        viewer = open("もうすぐ雨がやむ。")
        assert(viewer.frame.dimen.h < screen:getHeight() * 0.75,
            "A one-line translation fills almost the entire screen")
        local short_body = viewer.scroll_text_w.text_widget
        assert(short_body:getVisLineCount() == short_body:getAllLineCount(),
            "A compact translation must fit without extra blank lines or scrolling")
        assert(short_body.text:find("Mōsugu ame ga yamu.", 1, true))
        checkDock(viewer)
        stage("translation-short")
        viewer:onClose()
        translation, natural_short = long_translation, false
        viewer = open(original)
        viewer:showOriginal()
        local original_view = UIManager:getTopmostVisibleWidget()
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(original_view), "Closing Translator left the original viewer on screen")
        viewer = open(original)
        viewer.button_table:getButtonById("translation_actions").callback()
        local copy_menu = UIManager:getTopmostVisibleWidget()
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(copy_menu), "Closing Translator left its copy menu on screen")
        print("KINDLE_TRANSLATION_DOCK_OK")
    end, debug.traceback)
    Trapper.dismissableRunInSubprocess = native_query
    Device.input.setClipboardText = native_copy
    finish(ok, err)
end
