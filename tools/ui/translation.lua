local Blitbuffer = require("ffi/blitbuffer")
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
    local rare_baseline = os.getenv("KINDLE_RARE_MENU_BASELINE") == "1"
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

    local function checkCopy(action, value)
        copied = nil
        action.callback()
        assert(copied == value, "Wrong clipboard content for " .. (action.text or action.icon))
        local notification = UIManager:getTopmostVisibleWidget()
        assert(notification.text == "Copied to clipboard.")
        UIManager:close(notification)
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

    local ok, err = xpcall(function()
        Device.input.setClipboardText = function(text) copied = text end
        interrupted = true
        UIManager:close(open("Reader"))
        assert(not highlight.highlight_dialog and not highlight.selected_text and not highlight.hold_pos,
            "Interrupted translation retained the book selection")
        interrupted, standalone = false, true
        if not baseline then
            local refresh = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
            refresh.checkWindow(function() open(original) end, UIManager:getTopmostVisibleWidget(),
                output .. "/translation-overlay-refresh")
        end

        local viewer = open(original)
        stage("translation")
        checkDock(viewer)
        assert(not viewer.button_table:getButtonById("book_note"), "Detached translation offers a book note")
        local preview = viewer.original_preview[1]
        if not baseline then
            local words, arrow = preview[1], preview[2]
            local heading, quote = words[1], words[3]
            assert(viewer.original_truncated and heading.text == "Original text"
                and heading.fgcolor ~= quote.fgcolor
                and quote.line_with_ellipsis and quote.lines_per_page == 1 and not words[4],
                "The long original should use a single preview line and no extra action row")
            local panel = viewer.original_preview.dimen
            local arrow_height = arrow[1]:getSize().h
            assert(math.abs(2 * arrow.dimen.y + arrow_height - (2 * panel.y + panel.h)) <= 1,
                "The arrow should be centered over the whole source panel")
            assert(quote.dimen.x + quote.dimen.w <= arrow.dimen.x,
                "The original preview should leave room for the arrow")
            assert(panel.h >= minimum and panel.h < viewer.textw.dimen.h,
                "The compact source needs a full tap target and space for the translation")
        end
        local body = viewer.scroll_text_w.text_widget
        assert(body:getAllLineCount() > body:getVisLineCount(), "Long translation lost scrollable space")
        viewer.scroll_text_w:scrollToBottom()
        assert(select(2, body:getVisibleHeightRatios()) == 1, "The end of the translation is unreachable")
        viewer.scroll_text_w:scrollToTop()
        if not baseline then
            local panel = viewer.original_preview.dimen
            for _, edge in ipairs({ "left", "right" }) do
                local button = viewer.titlebar[edge .. "_button"].image.dimen
                UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
                    x = button.x + math.floor(button.w / 2), y = panel.y + 2,
                } }))
                local opened = UIManager:getTopmostVisibleWidget()
                if edge == "left" then stage("translation-original-edge-tap") end
                if not rare_baseline then
                    assert(opened ~= viewer and opened.title == "Original text" and opened.text == original,
                        "The " .. edge .. " edge of the source opened a title action")
                elseif not UIManager:isWidgetShown(viewer) then
                    viewer = open(original)
                end
                if opened ~= viewer and UIManager:isWidgetShown(opened) and opened ~= reader then
                    UIManager:close(opened)
                end
            end
            if not rare_baseline then
                local was_disabled = UIManager._input_gestures_disabled
                UIManager:setIgnoreTouchInput(true)
                local sent, err = pcall(UIManager.sendEvent, UIManager, Event:new("Gesture", {
                    ges = "tap", time = time.now(), pos = Geom:new{
                        x = panel.x + math.floor(panel.w / 2), y = panel.y + 2,
                    },
                }))
                UIManager:setIgnoreTouchInput(was_disabled)
                assert(sent, err)
                assert(UIManager:getTopmostVisibleWidget() == viewer, "Original preview ignored touch lock")

                local native_touch = Device.isTouchDevice
                Device.isTouchDevice = function() return false end
                local ok, rows = pcall(viewer.makeDockRows, viewer)
                Device.isTouchDevice = native_touch
                assert(ok, rows)
                assert(rows[1][1].id == "read_full_original", "A non-touch viewer needs a focusable full-original action")
                rows[1][1].callback()
                local opened = UIManager:getTopmostVisibleWidget()
                assert(opened.title == "Original text" and opened.text == original)
                UIManager:close(opened)
            end
        end
        local box = baseline and assert(findButton(preview[4], "Read full original…")).dimen
            or viewer.original_preview.dimen
        UIManager:forceRePaint()
        local TextBoxWidget = require("ui/widget/textboxwidget")
        local dbg = require("dbg")
        local render, log = TextBoxWidget._renderText, dbg.v
        local renders, updates = 0, {}
        TextBoxWidget._renderText = function(widget, ...)
            if widget.dialog and widget.dialog.title == "Original text" then renders = renders + 1 end
            return render(widget, ...)
        end
        local function recordRefresh(self, message, update, ...)
            if message == "triggering refresh" then updates[#updates + 1] = update end
            return log(self, message, update, ...)
        end
        dbg.v = recordRefresh
        local refresh_count = UIManager.refresh_count
        -- A regional partial refresh would be promoted at this point in the page-refresh cycle.
        UIManager.refresh_count = math.max(0, UIManager.FULL_REFRESH_COUNT - 2)
        local started = time.now()
        local opened, failure = pcall(function()
            UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{
                x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2),
            } }))
            UIManager:forceRePaint()
        end)
        local elapsed = time.to_ms(time.now() - started)
        TextBoxWidget._renderText, dbg.v, UIManager.refresh_count = render, log, refresh_count
        assert(opened, failure)
        local child = UIManager:getTopmostVisibleWidget()
        assert(child ~= viewer and child.title == "Original text" and child.text == original)
        stage("translation-original-start")
        local metrics = assert(io.open(output .. "/translation-original-open.tsv", "w"))
        metrics:write("renders\telapsed_ms\tmode\tx\ty\tw\th\n")
        for _, update in ipairs(updates) do
            local region = update.region
            metrics:write(string.format("%d\t%.3f\t%s\t%d\t%d\t%d\t%d\n",
                renders, elapsed, update.mode, region.x, region.y, region.w, region.h))
        end
        metrics:close()
        if not baseline then
            assert(renders == 1 and #updates == 1 and updates[1].mode == "ui"
                and updates[1].region == child.frame.dimen,
                "Original Text should render its first page once and refresh only the viewer without flashing")
        end
        if baseline then
            child:onShowMenu()
            stage("translation-original-menu")
            UIManager:getTopmostVisibleWidget():onClose()
            child.scroll_text_w:scrollToBottom()
        else
            dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO")).check(child, child.scroll_text_w)
            local find = assert(child.button_table:getButtonById("find"))
            local top = assert(child.button_table:getButtonById("top"))
            local bottom = assert(child.button_table:getButtonById("bottom"))
            local close = assert(findButton(child.button_table, "Close"))
            local footer = child.button_table.buttons
            assert(#footer == 1 and #footer[1] == 4)
            assert(find.dimen.x < top.dimen.x and top.dimen.x < bottom.dimen.x and bottom.dimen.x < close.dimen.x)
            assert(not top.enabled and bottom.enabled)
            find.callback()
            local search = require("kindle_dialog_ownership").lastChild(child)
            assert(search and search:isKeyboardVisible())
            search:setInputText("from the source")
            assert(findButton(search.button_table, "Find first")).callback()
            assert(child._find_next and child.button_table:getButtonById("find").text == "Find next")
            UIManager:close(UIManager:getTopmostVisibleWidget())
            child.button_table:getButtonById("find").callback()
            assert(child._find_next, "The original viewer lost its next match")
            local notification = UIManager:getTopmostVisibleWidget()
            UIManager:close(notification)
            local menu, trigger = openMenu(child, "text_menu")
            local icon = trigger.image.dimen
            assert(menu.dimen.x == icon.x and menu.dimen.y == icon.y + icon.h,
                "The full original menu is detached from the title-bar icon")
            assert(#menu.buttons == 3 and menu:getButtonById("font_size"))
            stage("translation-original-menu")
            menu:onClose()
            -- Search rebuilds the viewer and its button widgets.
            top = assert(child.button_table:getButtonById("top"))
            bottom = assert(child.button_table:getButtonById("bottom"))
            bottom.callback()
            assert(select(2, child.scroll_text_w.text_widget:getVisibleHeightRatios()) == 1)
            assert(top.enabled and not bottom.enabled)
            top.callback()
            assert(child.scroll_text_w.text_widget:getVisibleHeightRatios() == 0)
            assert(not top.enabled and bottom.enabled)
            bottom.callback()
        end
        stage("translation-original")
        if baseline then
            child:onClose()
        else
            updates = {}
            dbg.v = recordRefresh
            local closed, failure = pcall(function()
                assert(findButton(child.button_table, "Close")).callback()
                UIManager:forceRePaint()
            end)
            dbg.v = log
            assert(closed, failure)
            assert(#updates == 1 and updates[1].mode == "ui" and updates[1].region == child.frame.dimen,
                "Closing Original Text should refresh only the exposed region without flashing")
            stage("translation-original-return")
        end
        assert(UIManager:getTopmostVisibleWidget() == viewer)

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

        standalone = false
        viewer = open("Reader")
        assert(viewer.context.selection == highlight.selected_text)
        assert(viewer.original_preview[1][4] == nil, "Short original displays an unnecessary full-view command")
        checkDock(viewer)
        stage("translation-with-note")
        local note = assert(openMenu(viewer):getButtonById("book_note"), "Verified source cannot be added to a book note")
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
        checkDock(viewer)
        stage("translation-selection-definition")
        local table_widget = viewer.button_table
        for row_index, buttons in ipairs(table_widget.buttons_layout) do
            local row = table_widget.container[3 + 4 * (row_index - 1)]
            assert(#buttons > 1 and #row == 2 * #buttons - 1, "Missing Translator selection action row")
            for i = 2, #row, 2 do
                assert(row[i].background == Blitbuffer.COLOR_GRAY and row[i].dimen.w == table_widget.sep_width,
                    "Translator selection actions need visible dividers")
            end
        end
        local dictionary = reader.dictionary
        local native_lookup = rawget(dictionary, "onLookupWord")
        local lookup_word, lookup_context
        dictionary.onLookupWord = function(_, word, _, _, _, _, _, context)
            lookup_word, lookup_context = word, context
            return true
        end
        local lookup = assert(viewer.button_table:getButtonById("lookup_selection"))
        local ok, err = pcall(lookup.callback)
        dictionary.onLookupWord = native_lookup
        assert(ok, err)
        assert(lookup_word == "Fixture" and lookup_context and lookup_context.parent == viewer
            and lookup_context.entry.word == "Reader"
            and require("vocab_notes").resolveSource(lookup_context.entry, reader) == viewer.context.selection.pos0,
            "Translate did not pass the source word and selection to Dictionary")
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
        local function viewCard()
            local menu = openMenu(viewer)
            stage("translation-saved-menu")
            assert(menu:getButtonById("view_card"), "Translate has no View card after saving").callback()
        end
        viewCard()
        local card = UIManager:getTopmostVisibleWidget()
        assert(card ~= viewer and card._kindle_dialog_owner == viewer)
        assert(card.item.definition_kind == "translate"
            and card.scroll_text_w.text_widget.definition_source.text == "Definition source: Translate")
        stage("translation-card")
        local outer, inner = viewer.frame.dimen, card.frame.dimen
        local inset = Size.padding.large
        assert(inner.x >= outer.x + inset and inner.x + inner.w <= outer.x + outer.w - inset
            and inner.y >= outer.y + inset and inner.y + inner.h <= outer.y + outer.h - inset,
            "The card and translation frames touch")
        local reader_position = reader.rolling.xpointer
        local quote = assert(card.source_quote)[1].dimen
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
            x = quote.x + math.floor(quote.w / 2), y = quote.y + math.floor(quote.h / 2),
        } }))
        local passage = assert(card._book_passage)
        assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(viewer))
        UIManager:forceRePaint()
        local close_page = passage.close_button.dimen
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
            x = close_page.x + math.floor(close_page.w / 2), y = close_page.y + math.floor(close_page.h / 2),
        } }))
        assert(UIManager:getTopmostVisibleWidget() == card and not UIManager:isWidgetShown(passage)
            and reader.rolling.xpointer == reader_position,
            "Closing the passage did not return to the same Translate card")
        local close = card.titlebar.right_button.dimen
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
            x = close.x + math.floor(close.w / 2), y = close.y + math.floor(close.h / 2),
        } }))
        assert(UIManager:getTopmostVisibleWidget() == viewer, "Closing View card did not return to Translate")
        viewCard()
        UIManager:getTopmostVisibleWidget():handleEvent(Event:new("Close"))
        assert(UIManager:getTopmostVisibleWidget() == viewer, "Back from View card did not return to Translate")
        assert(#reader.annotation.annotations == 0, "Saving a definition created a book note")
        viewCard()
        card = UIManager:getTopmostVisibleWidget()
        card:onShowMenu()
        local menu = UIManager:getTopmostVisibleWidget()
        assert(findButton(menu.buttontable, "Delete")).callback()
        local confirmation = UIManager:getTopmostVisibleWidget()
        assert(confirmation.text == "Delete this Vocabulary card?")
        confirmation.ok_callback()
        assert(UIManager:getTopmostVisibleWidget() == viewer and not require("vocab_notes").hasWord("Reader"))
        local after_delete = openMenu(viewer)
        assert(not after_delete:getButtonById("view_card"), "Translate kept View card after deletion")
        assert(after_delete:onClose())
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
        assert(findButton(openMenu(viewer).buttontable, "Text settings…")).callback()
        local text_settings = UIManager:getTopmostVisibleWidget()
        assert(text_settings ~= viewer and findButton(text_settings.buttontable, "Justify"))
        stage("translation-text-settings")
        if baseline then
            text_settings:onClose()
            viewer:onClose()
        else
            local icon = viewer.titlebar.left_button.image.dimen
            assert(viewer.child == text_settings and text_settings:getContentSize().y == icon.y + icon.h,
                "Text settings should attach to the bottom of their icon")
            findButton(text_settings.buttontable, "Monospace font").callback()
            assert(viewer.monospace_font and not UIManager:isWidgetShown(text_settings))
            assert(findButton(openMenu(viewer).buttontable, "Text settings…")).callback()
            text_settings = assert(viewer.child)
            findButton(text_settings.buttontable, "Monospace font").callback()
            assert(not viewer.monospace_font)
            assert(findButton(openMenu(viewer).buttontable, "Text settings…")).callback()
            text_settings = assert(viewer.child)
            UIManager:close(viewer)
            assert(not UIManager:isWidgetShown(text_settings), "Text settings remain after closing Translate")
        end
        translation, natural_short = long_translation, false
        viewer = open(original)
        if not baseline then
            local source_height = viewer.original_preview.dimen.h
            viewer.text_font_size = 34
            viewer:reinit()
            UIManager:forceRePaint()
            checkDock(viewer)
            assert(viewer.original_preview.dimen.h == source_height
                and viewer.scroll_text_w.text_widget:getVisLineCount() >= 3,
                "Increasing the translation size made the source crowd out the answer")
            stage("translation-large-font")
        end
        viewer:showOriginal()
        local original_view = UIManager:getTopmostVisibleWidget()
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(original_view), "Closing Translator left the original viewer on screen")
        viewer = open(original)
        local copy_menu = openMenu(viewer)
        UIManager:close(viewer)
        assert(not UIManager:isWidgetShown(copy_menu), "Closing Translator left its copy menu on screen")
        print("KINDLE_TRANSLATION_DOCK_OK")
    end, debug.traceback)
    Trapper.dismissableRunInSubprocess = native_query
    Device.input.setClipboardText = native_copy
    finish(ok, err)
end
