local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Size = require("ui/size")
local BD = require("ui/bidi")
local RenderText = require("ui/rendertext")
local TitleBar = require("ui/widget/titlebar")
local NetworkMgr = require("ui/network/manager")
local time = require("ui/time")
local SQ3 = require("lua-ljsqlite3/init")
local DataStorage = require("datastorage")
local dbg = require("dbg")

local screen = Device.screen
local notes = require("vocab_notes")
local supportsMultipleCards = notes.getCards ~= nil

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function gesture(name, point)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
end

local function tap(box)
    gesture("tap", Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) })
end

local function shot(output, name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function action(widget, label)
    for _, row in ipairs(widget.layout) do
        for _, button in ipairs(row) do
            if button.text and button.text:find(label, 1, true) == 1 then return button end
        end
    end
    error("Missing Vocabulary action: " .. label)
end

local function dismiss(text)
    local notice = top()
    assert(type(notice.text) == "string" and notice.text:find(text, 1, true), "Missing status: " .. text)
    UIManager:close(notice)
end

local function selectDefinition(popup, first, last)
    UIManager:forceRePaint()
    local textbox = popup.stw_widget.text_widget
    local function point(character)
        local x, y = textbox:_getXYForCharPos(character)
        return Geom:new{ x = textbox.dimen.x + x + 1, y = textbox.dimen.y + y + 3 }
    end
    gesture("hold", point(first))
    if last then gesture("hold_pan", point(last)) end
    gesture("hold_release", point(last or first))
    local menu = top()
    assert(menu ~= popup and menu:getButtonById("save_definition"), "No definition selection menu")
    return menu
end

local function replaceQuery(query)
    local scope = require("koassistant_dialogs").launchArtifactChat
    for index = 1, debug.getinfo(scope, "u").nups do
        local name, original = debug.getupvalue(scope, index)
        if name == "queryChatGPT" then
            debug.setupvalue(scope, index, query)
            return function() debug.setupvalue(scope, index, original) end
        end
    end
    error("Could not install the local KOAssistant request fixture")
end

return function(reader, _, output, finish)
    local geography = assert(io.open(output .. "/capture-geometry.tsv", "w"))
    geography:write("screen\tx\ty\tw\th\n")
    local headers = assert(io.open(output .. "/card-headers.tsv", "w"))
    headers:write("screen\tdpi\theader_h\ttarget_w\ttarget_h\tedge_x\tedge_y\tarrow_gap\tclose_gap\tschedule\tbody_h\tbaseline_delta\tspace_above_edit\tprevious_to_count\tcount_to_next\tnext_to_close\tmenu_to_title\n")
    local refresh = assert(io.open(output .. "/capture-refresh.tsv", "w"))
    refresh:write("stage\tmode\tx\ty\tw\th\n")
    local stage
    local prev_log = dbg.v
    dbg.v = function(self, message, update, ...)
        if stage and message == "triggering refresh" and update.region then
            local area = update.region
            refresh:write(("%s\t%s\t%d\t%d\t%d\t%d\n"):format(stage, update.mode, area.x, area.y, area.w, area.h))
        end
        return prev_log(self, message, update, ...)
    end

    -- Keep relative schedule labels stable and give successive saves distinct
    -- creation times. UI deadlines continue to use the real monotonic clock.
    local wall_time, save = os.time, notes.saveDefinition
    local now = wall_time{year = 2026, month = 12, day = 26, hour = 12}
    os.time = function(date)
        if date then return wall_time(date) end
        return now
    end
    notes.saveDefinition = function(...)
        now = now + 1
        return save(...)
    end

    local function endTest(ok, err)
        os.time, notes.saveDefinition = wall_time, save
        dbg.v = prev_log
        geography:close()
        headers:close()
        refresh:close()
        finish(ok, err)
    end

    local function waitForLookup(previous, word, callback)
        local deadline = time.now() + time.s(8)
        local function step()
            local popup = reader.dictionary.dict_window
            if popup and popup ~= previous and UIManager:isWidgetShown(popup) then
                local ok, err = xpcall(function()
                    assert(popup.lookupword == word, "Unexpected article: " .. tostring(popup.lookupword))
                    callback(popup)
                end, debug.traceback)
                if not ok then endTest(false, err) end
            elseif time.now() >= deadline then
                endTest(false, "Dictionary lookup did not open: " .. word)
            else
                UIManager:scheduleIn(0.05, step)
            end
        end
        step()
    end

    local function bookLookup(word, callback)
        UIManager:forceRePaint()
        for y = 8, math.min(450, screen:getHeight() / 2), 5 do
            for x = 8, screen:getWidth() - 8, 8 do
                local point = Geom:new{ x = x, y = y }
                local page = reader.view:screenToPageTransform(point)
                local result = page and reader.document:getWordFromPosition(page, true)
                if result and result.word == word then
                    reader.highlight:onHold(nil, { pos = point })
                    local selection = assert(reader.highlight.selected_text)
                    assert(selection.text == word)
                    local previous = reader.dictionary.dict_window
                    reader.dictionary:onLookupWord(word, true, nil, reader.highlight)
                    waitForLookup(previous, word, function(popup) callback(popup, selection) end)
                    return
                end
            end
        end
        error("Could not find fixture word " .. word)
    end

    local function followLink(popup, word, callback)
        -- Exercise the hyperlink callback installed in the native StarDict HTML viewer.
        local html = popup.text_widget.htmlbox_widget
        local box = html.dimen
        assert(html.html_link_tapped_callback)({ uri = "bword://" .. word,
            x0 = box.x, y0 = box.y, x1 = box.x + 30, y1 = box.y + 20 })
        waitForLookup(popup, word, callback)
    end

    local function add(popup)
        local button = assert(popup.button_table:getButtonById("vocabulary"))
        assert(button.text == "Add to Vocabulary")
        button.callback()
        local comparison = top()
        if comparison.comparison then comparison.button_table:getButtonById("add_new_card").callback() end
    end

    -- Reopen SQLite after the failure. A cached viewer alone cannot prove rollback.
    local function rejectWrite(dialog, operation, button)
        local path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
        local function snapshot()
            local conn = SQ3.open(path, "ro")
            local rows = {}
            for _, name in ipairs({ "vocabulary", "title" }) do
                local statement = conn:prepare("SELECT * FROM " .. name .. " ORDER BY id")
                local count = conn:rowexec("SELECT count(*) FROM pragma_table_info('" .. name .. "')")
                while true do
                    local row = statement:step()
                    if not row then break end
                    for i = 1, tonumber(count) do
                        local value = tostring(row[i])
                        rows[#rows + 1] = type(row[i]) .. #value .. ":" .. value
                    end
                end
                statement:close()
            end
            conn:close()
            return table.concat(rows)
        end
        local before, owner, id = snapshot(), dialog._kindle_dialog_owner, dialog.item.id
        local db = SQ3.open(path)
        db:execsql("CREATE TRIGGER reject_definition BEFORE " .. operation ..
            " ON vocabulary BEGIN SELECT RAISE(ABORT, 'reject_definition'); END")
        db:close()
        local ok, err = pcall(button.callback)
        db = SQ3.open(path)
        db:exec("DROP TRIGGER reject_definition")
        db:close()
        assert(ok, err)
        dismiss("Unable to save the definition.")
        assert(top() == dialog and dialog.item.id == id and dialog._kindle_dialog_owner == owner
            and UIManager:isWidgetShown(owner), "Failed save lost its comparison or parent")
        assert(snapshot() == before, "Failed save changed a card or book group")
        shot(output, "rollback-" .. operation)
    end

    local function acceptNewCard()
        local card = top()
        assert(card.comparison, "The existing word should open the save choice")
        card.button_table:getButtonById("add_new_card").callback()
    end

    local function openNewDefinition(comparison)
        comparison:onShowMenu()
        local menu = top()
        assert(menu ~= comparison)
        assert(menu:getButtonById("open_new_definition")).callback()
        assert(top() ~= comparison)
        return top()
    end

    local function onlyCard(word)
        local cards = assert(notes.getCards(word))
        assert(#cards == 1, "Expected one card for " .. word)
        return cards[1]
    end

    local function menuToTitle(header)
        local icon = header.left_button.image.dimen
        local heading = header.heading
        if BD.mirroredUILayout() then
            return icon.x - (heading.dimen.x + heading.dimen.w - heading._padding_right)
        end
        return heading.dimen.x + heading._padding_left - (icon.x + icon.w)
    end

    local function registerCard(card, name)
        local area = card.frame.dimen
        assert(area.x >= 0 and area.y >= 0 and area.x + area.w <= screen:getWidth()
            and area.y + area.h <= screen:getHeight(), "Card extends off screen")
        geography:write(("%s\t%d\t%d\t%d\t%d\n"):format(name, area.x, area.y, area.w, area.h))
        local header = card.titlebar
        local menu_to_title = menuToTitle(header)
        assert(menu_to_title == TitleBar.title_h_padding, "Card menu-to-title gap must match Dictionary")
        local menu, close = header.left_button.dimen, header.right_button.dimen
        local controls = { menu, close }
        if card.previous_card then
            controls = { menu, card.previous_card.dimen, card.next_card.dimen, close }
        end
        local dpi = Device:getDeviceScreenDPI() or screen:getDPI()
        local minimum = math.ceil(dpi * 9.6 / 25.4)
        local edge = Size.padding.default
        local right = area.x + Size.border.window + edge
        local top_edge = area.y + Size.border.window
        local bottom_edge = top_edge + header:getSize().h
        for _, box in ipairs(controls) do
            assert(box.w >= minimum and box.h >= minimum, "Card header touch target is too small")
            assert(box.x >= right and box.x + box.w <= area.x + area.w - Size.border.window - edge,
                "Card header touch targets overlap or reach the edge")
            assert(box.y - top_edge >= edge and bottom_edge - (box.y + box.h) >= edge,
                "Card header touch target overlaps the border")
            right = box.x + box.w
        end
        local schedule = card.schedule_widget
        local inline = header.labels[3] ~= nil
        local baseline_delta, space_above_edit
        if inline then
            local title = header.title_widget
            local slot = header.labels[3]
            assert(slot[1] == schedule and header.labels.align == "top")
            baseline_delta = slot.padding_top + schedule:getBaseline() - title:getBaseline()
            assert(baseline_delta == 0, "Review time and headword must share a baseline")
        else
            local dock = card.button_table.dimen
            local box = schedule.dimen
            local inset = card.text_padding + card.text_margin + Size.border.window
            space_above_edit = dock.y - (box.y + box.h)
            assert(space_above_edit == edge and schedule.alignment == "right" and schedule.alignment_strict
                and box.x + box.w == area.x + area.w - inset,
                "Review time should sit against the right text margin directly above Edit definition")
        end
        local body, dock = card.scroll_text_w.dimen, card.button_table.dimen
        assert(body.y >= bottom_edge and body.y + body.h <= dock.y, "Definition overlaps the header or dock")
        local previous_to_count, count_to_next, next_to_close
        local arrow_gap = card.next_card and controls[3].x - controls[2].x - controls[2].w or 0
        local close_gap = card.next_card and close.x - controls[3].x - controls[3].w or 0
        if card.next_card then
            assert(close_gap == 2,
                "The next arrow and Close should be separated by a touch gap")
            local page_label = header.page_label
            local page = page_label[1]
            local ink = RenderText:sizeUtf8Text(0, nil, page.face, page.text)
            local baseline = page_label.dimen.y + page_label.padding_top + page:getBaseline()
            local ink_center_y = baseline + (ink.y_bottom - ink.y_top) / 2
            local previous_icon = card.previous_card.image.dimen
            local next_icon = card.next_card.image.dimen
            local close_icon = header.right_button.image.dimen
            previous_to_count = page_label.dimen.x - previous_icon.x - previous_icon.w
            count_to_next = next_icon.x - page_label.dimen.x - page_label.dimen.w
            next_to_close = close_icon.x - next_icon.x - next_icon.w
            assert(previous_to_count >= edge - 1 and count_to_next >= edge - 1
                and math.abs(previous_to_count - count_to_next) <= 1,
                "The arrow icons and counter should have equal, compact spacing")
            if card.navigation.index == card.navigation.count or card.navigation.count < 10 then
                assert(math.max(previous_to_count, count_to_next) <= edge + 2,
                    "The full-width counter must sit close to both arrow icons")
            end
            assert(next_to_close >= edge and next_to_close <= math.ceil((close.w - close_icon.w) / 2) + close_gap,
                "The next arrow icon should stay close to Close")
            local arrows_center_y = previous_icon.y + previous_icon.h / 2
            local label_center_x = page_label.dimen.x + page_label.dimen.w / 2
            local arrows_center_x = (previous_icon.x + previous_icon.w + next_icon.x) / 2
            assert(math.abs(ink_center_y - arrows_center_y) <= 1 and math.abs(label_center_x - arrows_center_x) <= 1,
                "The page count should be centered between the arrows on both axes")
            assert(card.next_card.width == header.right_button.width,
                "The pagination arrows and Close should use the same icon scale")
        end
        headers:write(("%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%s\t%d\t%s\t%s\t%s\t%s\t%s\t%d\n"):format(
            name, dpi, header:getSize().h, close.w, close.h, menu.x - area.x - Size.border.window,
            menu.y - top_edge, arrow_gap, close_gap, inline and "inline" or "above_edit", card.scroll_text_w.dimen.h,
            baseline_delta or "", space_above_edit or "", previous_to_count or "", count_to_next or "",
            next_to_close or "", menu_to_title))
        return inline
    end

    local function assertSameFrame(card, reference)
        local frame = card.frame.dimen
        assert(frame.x == reference.x and frame.y == reference.y and frame.w == reference.w and frame.h == reference.h,
            ("Expected card at %s, got %s"):format(tostring(reference), tostring(frame)))
    end

    local function assertVerticallyCentered(card, parent)
        local frame = card.frame.dimen
        local y = parent and parent.y or 0
        local h = parent and parent.h or screen:getHeight()
        local top_edge = math.max(0, math.min(y + math.floor((h - frame.h) / 2), screen:getHeight() - frame.h))
        assert(frame.y == top_edge, "Card should open centered")
    end

    local function openCard(popup, file)
        stage = file
        UIManager:forceRePaint()
        local hit = assert(popup._vocabulary_status_hit)
        local chevron = popup._vocabulary_chevron.dimen
        assert(chevron.x >= hit.x and chevron.x + chevron.w <= hit.x + hit.w
            and chevron.y >= hit.y and chevron.y + chevron.h <= hit.y + hit.h,
            "The entire chevron should be inside the Vocabulary link")
        tap(chevron)
        local card = top()
        assert(card ~= popup and card.scroll_text_w)
        shot(output, file)
        registerCard(card, file)
        assertVerticallyCentered(card)
        stage = nil
        return card
    end

    local function openSaved(word, parent)
        assert(notes.openCard(word, reader, parent))
        return top()
    end

    local function turnCard(card, arrow, near_close)
        local button = assert(card[arrow])
        assert(button.enabled)
        UIManager:forceRePaint()
        local owner = card._kindle_dialog_owner
        local box = button.dimen
        local x = near_close and (box.x + box.w - 2) or (box.x + math.floor(box.w / 2))
        gesture("tap", Geom:new{ x = x, y = box.y + 2 })
        local next_card = top()
        assert(next_card ~= card and not UIManager:isWidgetShown(card) and next_card.scroll_text_w)
        assert(next_card._kindle_dialog_owner == owner)
        return next_card
    end

    local function findCard(card, note)
        while not card.item.note:find(note, 1, true) do
            assert(card.next_card and card.next_card.enabled, "Missing saved definition: " .. note)
            card = turnCard(card, "next_card")
        end
        return card
    end

    local function assertCaption(card, last_line, caption, word)
        local textbox = card.scroll_text_w.text_widget
        local source = assert(textbox.definition_source, "Definition source is missing")
        assert(textbox.text:sub(-#last_line - #"\n\u{00A0}") == last_line .. "\n\u{00A0}",
            "The source needs a row after the last line of the definition")
        assert(source.text:find(caption, 1, true) == 1)
        assert(source.face.size <= card.schedule_widget.face.size and source.fgcolor == card.schedule_widget.fgcolor,
            "The source should use the schedule style")
        if word then
            assert(source.text:find(word, #caption + 1, true), "Missing caption headword")
            local bold = assert(source._ptf_char_is_bold)
            assert(not bold[1] and bold[#source.charlist], "Only the source headword should be bold")
        end
    end

    local function testCrowdedHeader(seed, parent)
        local word = "Rindfleischetikettierungsüberwachungsaufgabenübertragungsgesetz"
        local unbroken = word:rep(3)
        local long = unbroken .. "\n\n" .. [[
A title for a law assigning responsibility for checking how beef is labelled. The compound names both the work to be done and the legal act that delegates it.

In a German compound, the final element usually tells you what kind of thing the whole word denotes. Here, Gesetz means law. Aufgabenübertragung means the transfer of duties or responsibilities. The earlier words tell you which duties are being transferred.

Rindfleisch is beef. Etikettierung covers the information put on a label, including information that lets someone trace a product to its origin. Überwachung is the work of checking that the rules are followed. Taken together, these elements describe the oversight of beef labelling.

A reader might see the full title in a discussion of legislation, followed by a shorter name or an abbreviation. The title by itself says little about how the checks are carried out. It identifies the area of responsibility and signals that the text concerns its assignment.

Another way to read the compound is to start at the right and ask one question at a time. What is it? A law. What does it do? It assigns duties. Which duties? Oversight. Oversight of what? The labelling of beef. The same information takes an entire phrase to express in English.

The word can be discussed as an example of compounding even when the law itself is not the subject of the text.]]
        local short = "A law assigning responsibility for monitoring beef labelling."
        local timestamp = os.time()
        for index = 1, 12 do
            assert(notes.saveDefinition{
                word = word, note = index == 1 and long or short,
                source = seed.source, book_title = seed.book_title, time = timestamp - index,
                definition_kind = "dictionary", definition_word = "Rindfleischetikettierung",
            })
        end
        local card = openSaved(word, parent)
        assert(card.title == "Details" and not card.titlebar.title_widget:isTruncated()
            and card.text:find(word, 1, true) and card.scroll_text_w.v_scroll_bar)
        local textbox = card.scroll_text_w.text_widget
        assert(textbox.text:find(unbroken, 1, true))
        assert(RenderText:sizeUtf8Text(0, nil, textbox.face, unbroken).x > textbox.width,
            "The definition fixture must force an unbroken word to wrap")
        shot(output, "header-long-word-and-definition")
        assert(not registerCard(card, "header-long-word-and-definition"))
        local schedule_y = card.schedule_widget.dimen.y
        card.scroll_text_w:scrollToBottom()
        shot(output, "header-long-word-scrolled")
        assert(card.schedule_widget.dimen.y == schedule_y and card.scroll_text_w.v_scroll_bar.high == 1,
            "Review time should stay above Edit definition while scrolling")
        local arrow_x, arrow_y = card.next_card.image.dimen.x, card.next_card.image.dimen.y
        for index = 2, 12 do
            card = turnCard(card, "next_card")
            assert(card.navigation.index == index)
            UIManager:forceRePaint()
            assert(card.next_card.image.dimen.x == arrow_x and card.next_card.image.dimen.y == arrow_y,
                "Arrow moved as the index or definition length changed")
        end
        assert(not card.next_card.enabled and card.previous_card.enabled)
        assert(not card.titlebar.title_widget:isTruncated())
        shot(output, "header-last-of-twelve")
        assert(not registerCard(card, "header-last-of-twelve"))
        local close = card.titlebar.right_button.dimen
        gesture("tap", Geom:new{ x = close.x + close.w - 2, y = close.y + 2 })
        assert(top() == parent and not UIManager:isWidgetShown(card))
        local original_font = G_reader_settings:readSetting("dict_font_size")
        G_reader_settings:saveSetting("dict_font_size", 32)
        BD.invert()
        local ok, err = pcall(function()
            local mirrored = openSaved(word, parent)
            shot(output, "header-mirrored-large-font")
            assert(menuToTitle(mirrored.titlebar) == TitleBar.title_h_padding,
                "The menu-to-title gap must mirror in RTL")
            local close_box = mirrored.titlebar.right_button.dimen
            local next_box = mirrored.next_card.dimen
            local count_box = mirrored.titlebar.page_label.dimen
            local prev_icon = mirrored.previous_card.image.dimen
            local next_icon = mirrored.next_card.image.dimen
            assert(close_box.x + close_box.w + 2 == next_box.x
                and next_icon.x + next_icon.w < count_box.x and count_box.x + count_box.w < prev_icon.x,
                "The enlarged pager should fit and mirror its controls around the counter")
            tap(count_box)
            assert(top() == mirrored)
            tap(next_icon)
            mirrored = top()
            assert(mirrored.navigation.index == 2, "Left arrow should advance when mirrored")
            UIManager:forceRePaint()
            tap(mirrored.titlebar.right_button.image.dimen)
            assert(top() == parent)
        end)
        BD.resetInvert()
        if original_font then
            G_reader_settings:saveSetting("dict_font_size", original_font)
        else
            G_reader_settings:delSetting("dict_font_size")
        end
        assert(ok, err)
        UIManager:setDirty("all", "ui")

        local sentence = "The market was already closing by the time we reached the square."
        local note = "We arrived at the square when the market was about to close."
        assert(notes.saveDefinition{
            word = sentence, note = note,
            source = seed.source, book_title = seed.book_title, time = timestamp,
        })
        card = openSaved(sentence, parent)
        assert(card.text == sentence .. "\n\n" .. note and not card.scroll_text_w.text_widget.definition_source,
            "A card without provenance should show its definition with no source row")
        shot(output, "header-long-selection")
        registerCard(card, "header-long-selection")
        card:onClose()
        assert(top() == parent)
    end

    local function showRun(popup, selected)
        shot(output, "run-dictionary")
        selectDefinition(popup, 3, 18):getButtonById("save_definition").callback()
        dismiss("Definition saved to Vocabulary.")
        local single_frame
        if supportsMultipleCards then
            local single = openCard(popup, "run-single-card")
            assert(single.navigation.count == 1 and not single.next_card and single.item.id == onlyCard("run").id)
            single_frame = single.frame.dimen:copy()
            single:onClose()
            assert(top() == popup)
        end
        if supportsMultipleCards then
            local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
            db:exec("UPDATE vocabulary SET due_time = 1, review_count = 8, streak_count = 5 WHERE word = 'run'")
            db:close()
        end
        local selection_menu = selectDefinition(popup, 23, 40)
        selection_menu:getButtonById("save_definition").callback()
        if not supportsMultipleCards then
            assert(top().title == "Compare definitions")
            shot(output, "run-second-save")
            endTest(true)
            return
        end
        local comparison = top()
        assert(comparison.comparison and comparison.navigation.count == 1)
        local comparison_width = comparison.width
        assert(comparison.text:find(comparison.item.note, 1, true)
            and comparison.new_definition_scroll.text:find(comparison.comparison.entry.note, 1, true))
        shot(output, "run-compare-one")
        registerCard(comparison, "run-compare-one")
        local comparison_frame = comparison.frame.dimen:copy()
        local saved_id = comparison.item.id
        local owner_frame = popup.dict_frame.dimen
        local expected_top = math.max(0, math.min(owner_frame.y + math.floor((owner_frame.h - comparison_frame.h) / 2),
            screen:getHeight() - comparison_frame.h))
        assert(comparison_frame.y == expected_top, "Comparison should center on the Dictionary")
        local original_note = comparison.item.note
        local proposed = comparison.comparison.entry.note
        local preview = openNewDefinition(comparison)
        assert(preview.title == "New definition" and preview.text == proposed)
        preview:onClose()
        assert(top() == comparison)
        comparison:onClose()
        assert(top() == selection_menu, "Cancel should return to the selected definition")
        assert(onlyCard("run").note == original_note, "Cancel wrote a card")
        selection_menu:getButtonById("save_definition").callback()
        acceptNewCard()
        dismiss("Definition saved to Vocabulary.")
        selection_menu = selectDefinition(popup, 23, 40)
        selection_menu:getButtonById("save_definition").callback()
        comparison = top()
        assert(comparison.comparison and comparison.navigation.count == 2)
        shot(output, "run-compare-two")
        registerCard(comparison, "run-compare-two")
        assertSameFrame(comparison, comparison_frame)
        if comparison.item.id ~= saved_id then comparison = turnCard(comparison, "next_card") end
        assert(comparison.item.id == saved_id, "Replace did not select the intended card")
        -- Use a different excerpt to verify the replacement and scheduled date by ID.
        comparison:onClose()
        UIManager:close(selection_menu)
        selectDefinition(popup, 3, 40):getButtonById("save_definition").callback()
        comparison = top()
        if comparison.item.id ~= saved_id then comparison = turnCard(comparison, "next_card") end
        local new_note = comparison.comparison.entry.note
        assert(new_note ~= original_note)
        local replace = assert(comparison.button_table:getButtonById("replace_card"))
        rejectWrite(comparison, "UPDATE", replace)
        local start = os.time()
        replace.callback()
        dismiss("Definition saved to Vocabulary.")
        local replaced = assert(notes.getCardById(saved_id))
        local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
        local row = db:prepare("SELECT review_time, review_count, streak_count FROM vocabulary WHERE id = ?")
        local reviewed = row:bind(saved_id):step()
        row:close()
        db:close()
        assert(replaced.note == new_note and notes.resolveSource(replaced, reader) == selected.pos0)
        assert(tonumber(reviewed[1]) >= start and replaced.due_time == tonumber(reviewed[1]) + 300
            and tonumber(reviewed[2]) == 0 and tonumber(reviewed[3]) == 0,
            "Replacing the definition should restart its review schedule")
        local cards = assert(notes.getCards("run"))
        assert(#cards == 2 and cards[1].id ~= cards[2].id and cards[1].note ~= cards[2].note)
        local neighbor = cards[cards[1].id == saved_id and 2 or 1]
        assert(neighbor.due_time == neighbor.create_time + 300, "Replacement changed the neighboring card")
        for _, card in ipairs(cards) do
            assert(card.note:find("Operate a business", 1, true) or card.note:find("Move quickly on foot", 1, true))
            assert(card.definition_kind == "dictionary" and card.definition_word == "run"
                and notes.resolveSource(card, reader) == selected.pos0)
        end
        popup.button_table:getButtonById("vocabulary").callback()
        comparison = top()
        assert(comparison.comparison and comparison.navigation.count == 2 and comparison._kindle_dialog_owner == popup)
        assert(comparison.width == comparison_width, "Saving the whole article and a fragment should use the same frame")
        comparison:onClose()
        assert(top() == popup)
        shot(output, "run-saved-count")
        local opened = openCard(popup, "run-opened-card")
        assert(opened._kindle_dialog_owner == popup and opened.scroll_text_w
            and opened.navigation.index == 1 and opened.navigation.count == 2)
        assert(not opened.previous_card.enabled and opened.next_card.enabled)
        assertCaption(opened, cards[1].note, "Definition source: Dictionary")
        assertSameFrame(opened, single_frame)
        local dictionary_card_id = opened.item.id
        assert(opened.titlebar.labels[3], "Short words should keep the review time in the header")
        local count = opened.titlebar.page_label.dimen
        tap(count)
        tap(opened.previous_card.image.dimen)
        assert(top() == opened, "The counter and disabled arrow must leave the current card open")
        local arrow, close = opened.next_card.dimen, opened.titlebar.right_button.dimen
        gesture("tap", Geom:new{ x = math.floor((arrow.x + arrow.w + close.x) / 2), y = arrow.y + 2 })
        assert(top() == opened, "The gap between Next and Close must not trigger either control")
        local second_card = turnCard(opened, "next_card", true)
        assert(second_card.item.id == cards[2].id and second_card.navigation.index == 2)
        assert(second_card.previous_card.enabled and not second_card.next_card.enabled)
        assertCaption(second_card, cards[2].note, "Definition source: Dictionary")
        shot(output, "run-next-card")
        registerCard(second_card, "run-next-card")
        assertSameFrame(second_card, single_frame)
        local returned_card = turnCard(second_card, "previous_card")
        assert(returned_card.item.id == cards[1].id)
        UIManager:forceRePaint()
        close = returned_card.titlebar.right_button.dimen
        gesture("tap", Geom:new{ x = close.x + 2, y = close.y + 2 })
        assert(top() == popup, "Tapping the Close edge next to an enabled arrow should return to the same definition")
        selectDefinition(popup, 3, 18):getButtonById("save_definition").callback()
        acceptNewCard()
        dismiss("Definition saved to Vocabulary.")
        local with_repeat = notes.getCards("run")
        local repeated_definition_count = 0
        for _, card in ipairs(with_repeat) do
            if card.note:find("Operate a business", 1, true) then
                repeated_definition_count = repeated_definition_count + 1
            end
        end
        assert(#with_repeat == 3 and repeated_definition_count == 2, "An intentional repeat replaced a saved card")
        assert(notes.getCardById(cards[1].id) and notes.getCardById(cards[2].id))
        testCrowdedHeader(cards[1], popup)
        popup:onClose()
        local parent = top()
        local standalone = openSaved("run")
        assert(standalone.item.id == with_repeat[1].id and not standalone._kindle_dialog_owner)
        standalone = turnCard(standalone, "next_card")
        assert(standalone.item.id == with_repeat[2].id)
        standalone:onClose()
        assert(top() == parent and not UIManager:isWidgetShown(standalone))
        local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
        local seed = with_repeat[1]
        local function saveVariant(word, timestamp)
            assert(notes.saveDefinition({ word = word, note = "A different spelling.", source = seed.source,
                book_title = seed.book_title, time = timestamp }))
        end
        local oldest = assert(with_repeat[#with_repeat].create_time)
        saveVariant("Run", oldest - 10)
        saveVariant("RUN", oldest - 20)
        local folded = assert(notes.getCards("rUn"))
        assert(#folded == 5 and folded[1].id == seed.id and folded[4].word == "Run" and folded[5].word == "RUN",
            "Case-folded lookup did not preserve the saved-card order")
        assert(#assert(notes.getCards("Run")) == 1, "A complete exact spelling should keep precedence")
        db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 7200))
        local due = db:prepare("UPDATE vocabulary SET due_time = ? WHERE id = ?")
        due:bind(0, cards[1].id):step()
        due:clearbind():reset()
        due:bind(1, cards[2].id):step()
        due:close()
        db:close()
        assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
        local review = top()
        local start_review = action(review, "Start review")
        assert(start_review.detail == "2 cards due",
            "Words must use the same clock as Review, got " .. tostring(start_review.detail))
        local list_frame
        for index, item in ipairs(review._list_items) do
            if item.id == dictionary_card_id then
                review:goToPage(math.ceil(index / review._list_items_per_page))
                local in_page = (index - 1) % review._list_items_per_page
                local row = review.main_content[2 + 2 * in_page][1][1]
                local text = row[2][1][1]
                assert(text[3].text and text[3].text:find(item.excerpt, 1, true), "Words did not render a duplicate excerpt")
                assert(text:getSize().h <= row[2].dimen.h, "The duplicate excerpt overflows its Words row")
                shot(output, "run-words")
                tap(row[2].dimen)
                local card = top()
                assert(card.item.id == item.id, "Words opened the wrong card for a duplicate")
                shot(output, "run-word-list-card")
                registerCard(card, "run-word-list-card")
                assertVerticallyCentered(card, review._vocab_frame.dimen)
                list_frame = card.frame.dimen:copy()
                card:onClose()
                assert(top() == review)
                break
            end
        end
        assert(list_frame and list_frame.w == single_frame.w and list_frame.h == single_frame.h,
            "The same card should have the same size in Dictionary and Words")
        local long_id
        for index, item in ipairs(review._list_items) do
            if item.word == "went" and item.excerpt:find("A long reference article", 1, true) then
                review:goToPage(math.ceil(index / review._list_items_per_page))
                UIManager:forceRePaint()
                local in_page = (index - 1) % review._list_items_per_page
                tap(review.main_content[2 + 2 * in_page][1][1][2].dimen)
                local card = top()
                long_id = card.item.id
                assert(long_id == item.id and card.scroll_text_w.v_scroll_bar)
                shot(output, "went-word-list-card")
                registerCard(card, "went-word-list-card")
                assertVerticallyCentered(card, review._vocab_frame.dimen)
                assert(card.frame.dimen.w == list_frame.w and card.frame.dimen.h == list_frame.h,
                    "Long definitions should scroll in the same Words preview frame")
                card:onClose()
                assert(top() == review)
                break
            end
        end
        assert(long_id, "Words did not list the long definition")
        action(review, "Start review").callback()
        assert((review._review and review._review.item or review.review_item).id == cards[1].id)
        shot(output, "run-review-front")
        action(review, "Show answer").callback()
        shot(output, "run-review-first")
        local review_source = assert(review.review_answer_widget.text_widget.definition_source)
        assert(review_source.text == "Definition source: Dictionary" and review_source.face.size < review.review_answer_widget.text_widget.face.size)
        action(review, "Remembered").callback()
        assert((review._review and review._review.item or review.review_item).id == cards[2].id)
        action(review, "Show answer").callback()
        shot(output, "run-review-second")
        local first, second = notes.getCardById(cards[1].id), notes.getCardById(cards[2].id)
        assert(first.due_time > os.time() and second.due_time == 1, "Rating one card changed the other")
        assert(notes.saveDefinition({ id = first.id, word = first.word, note = "An edited definition." }, first))
        local edited = notes.getCardById(first.id)
        assert(edited.note == "An edited definition." and edited.due_time == first.due_time
            and edited.definition_word == first.definition_word and notes.getCardById(second.id).note == second.note)
        local stale, reason = notes.saveDefinition({ id = first.id, word = first.word, note = "Stale edit." }, first)
        assert(stale == false and reason == "changed_card", "An old editor could overwrite a later edit")
        endTest(true)
    end

    local function showMarch(popup, selected)
        selectDefinition(popup, 6):getButtonById("lookup_selection").callback()
        waitForLookup(popup, "advance", function(child)
            add(child)
            local saved = onlyCard("march")
            assert(saved.definition_kind == "dictionary" and saved.definition_word == "advance"
                and notes.resolveSource(saved, reader) == selected.pos0)
            assert(not notes.hasWord("advance"))
            local card = openCard(child, "march-nested-selection-card")
            card:onClose()
            child:onClose()
            popup:onClose()
            bookLookup("run", showRun)
        end)
    end

    local function goAi(root, child, selection)
        local assistant = reader.koassistant
        assistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
        local response = "To move or travel to another place.\n\nExample: We go home together."
        local function requestAnswer()
            local complete
            local restore = replaceQuery(function(_, config, callback)
                assert(not config.features.selection_data or not config.features.selection_data.text
                    or config.features.selection_data.text == "go", "Dict AI queried the book's original word")
                complete = callback
            end)
            local ai = assert(child.button_table:getButtonById("koa_dictionary_dictionary"), "No Dict AI button")
            local defer, online = NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline
            NetworkMgr.willRerunWhenOnline = function() return false end
            NetworkMgr.runWhenOnline = function(_, run) run() end
            local ok, err = pcall(ai.callback)
            NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline = defer, online
            restore()
            assert(ok, err)
            return assert(complete, "Dict AI did not query the nested entry")
        end
        local function requestTranslation(viewer, query)
            UIManager:forceRePaint()
            local area = viewer.scroll_text_w.dimen
            viewer:showTextSelectionPopup(query, Geom:new{ x = area.x + 40, y = area.y + 20 })
            local translate = assert(viewer._text_selection_popup):getButtonById("translate_selection")
            local complete
            local restore = replaceQuery(function(messages, config, callback)
                assert(messages[#messages].content:find(query, 1, true))
                assert(not config.features.selection_data, "Translate reused the original book selection in the request")
                complete = callback
            end)
            local defer, online = NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline
            NetworkMgr.willRerunWhenOnline = function() return false end
            NetworkMgr.runWhenOnline = function(_, run) run() end
            local ok, err = pcall(translate.callback)
            NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline = defer, online
            restore()
            assert(ok, err)
            return assert(complete, "Dict AI selection did not reach Translate")
        end
        requestAnswer()(true, response)
        UIManager:forceRePaint()
        local result = top()
        assert(result.original_highlighted_text == "go" and result:isDefinitionView())
        result.button_table:getButtonById("vocab_add").callback()
        local choice = top()
        rejectWrite(choice, "INSERT", assert(choice.button_table:getButtonById("add_new_card")))
        acceptNewCard()
        if top() ~= result then UIManager:close(top()) end
        local cards = notes.getCards("went")
        local saved
        for _, item in ipairs(cards) do
            if item.definition_kind == "ai" then saved = item end
        end
        assert(saved and saved.definition_word == "go" and saved.note == response
            and notes.resolveSource(saved, reader) == selection.pos0, "Dict AI lost the original book selection")
        local ai_card = findCard(openSaved("went", result), "To move or travel to another place.")
        assert(ai_card.navigation.count == 3 and ai_card._kindle_dialog_owner == result)
        assertCaption(ai_card, "Example: We go home together.", "Definition source: Dict AI ·", "go")
        shot(output, "went-dict-ai-card")
        registerCard(ai_card, "went-dict-ai-card")
        local ai_frame = ai_card.frame.dimen:copy()
        ai_card:onClose()
        assert(top() == result)
        result:openVocabularyCards()
        local long_card = findCard(top(), "A long reference article")
        assert(long_card.scroll_text_w.v_scroll_bar)
        shot(output, "went-dict-ai-long-card")
        registerCard(long_card, "went-dict-ai-long-card")
        assert(long_card.frame.dimen.y == ai_frame.y, "Dict AI should keep its preview position")
        assert(long_card.frame.dimen.h > ai_frame.h, "Dict AI should exercise cards of different heights")
        long_card:onClose()
        assert(top() == result)
        local area = result.scroll_text_w.dimen
        local point = Geom:new{ x = area.x + 40, y = area.y + 20 }
        result:showTextSelectionPopup("To move or travel to another place.", point)
        local selection_menu = assert(result._text_selection_popup)
        selection_menu:getButtonById("save_definition").callback()
        acceptNewCard()
        dismiss("Definition saved to Vocabulary.")
        local ai_selected
        for _, item in ipairs(notes.getCards("went")) do
            if item.note == "To move or travel to another place." then ai_selected = item end
        end
        assert(ai_selected and ai_selected.definition_kind == "ai" and ai_selected.definition_word == "go"
            and notes.resolveSource(ai_selected, reader) == selection.pos0)
        result:showTextSelectionPopup("travel", point)
        local lookup = assert(result._text_selection_popup):getButtonById("lookup_selection")
        lookup.callback()
        waitForLookup(child, "travel", function(nested)
            add(nested)
            local travel
            for _, item in ipairs(notes.getCards("went")) do
                if item.definition_word == "travel" then travel = item end
            end
            assert(travel and travel.definition_kind == "dictionary" and travel.note == "To make a trip or journey."
                and notes.resolveSource(travel, reader) == selection.pos0 and not notes.hasWord("travel"))
            local latest = findCard(openSaved("went", nested), "To make a trip or journey.")
            assertCaption(latest, "To make a trip or journey.", "Definition source: Dictionary ·", "travel")
            shot(output, "went-dict-ai-to-dictionary-card")
            latest:onClose()
            assert(top() == nested)
            nested:onClose()
            local translated = "A local translated phrase."
            requestTranslation(result, "travel")(true, translated)
            local translation = top()
            assert(translation ~= result and translation.translate_view and not translation:isDefinitionView()
                and translation.original_highlighted_text == "travel" and translation:getVocabularyWord() == "went"
                and UIManager:isWidgetShown(result), "Translate lost the dictionary parent or word")
            shot(output, "went-dict-ai-to-translate")
            local text_area = translation.scroll_text_w.dimen
            translation:showTextSelectionPopup(translated, Geom:new{ x = text_area.x + 40, y = text_area.y + 20 })
            assert(translation._text_selection_popup):getButtonById("save_definition").callback()
            acceptNewCard()
            dismiss("Definition saved to Vocabulary.")
            local saved_translation
            for _, item in ipairs(notes.getCards("went")) do
                if item.note == translated then saved_translation = item end
            end
            assert(saved_translation and saved_translation.definition_kind == "ai_translation"
                and saved_translation.definition_word == "travel"
                and notes.resolveSource(saved_translation, reader) == selection.pos0 and not notes.hasWord("travel"),
                "Translation did not save the selected fragment against the original book location")
            assert(top() == translation)
            translation:onClose()
            assert(top() == result and _G.ActiveChatViewer == result, "Closing Translate lost the same Dict AI result")
            requestTranslation(result, "travel")(true, translated)
            local parent_translation = top()
            requestTranslation(parent_translation, "translated")(true, "A second translation.")
            local child_translation = top()
            assert(child_translation._vocabulary_parent == parent_translation and UIManager:isWidgetShown(parent_translation))
            parent_translation:onClose()
            assert(not UIManager:isWidgetShown(child_translation) and top() == result and _G.ActiveChatViewer == result,
                "Closing a Translate window left its descendant open or lost the Dict AI result")
            result.button_table:getButtonById("open_in_chat").callback()
            local chat = assert(_G.ActiveChatViewer)
            assert(chat ~= result and chat._vocabulary_parent == child)
            local followup = "An example of go in an AI follow-up."
            local asked
            local restore_followup = replaceQuery(function(messages, _, callback)
                asked = messages[#messages].content
                callback(true, followup)
            end)
            local ok_followup, err_followup = pcall(chat.onAskQuestion, chat, "Give another example.")
            restore_followup()
            assert(ok_followup, err_followup)
            assert(asked and asked:find("Give another example.", 1, true))
            local replied = assert(_G.ActiveChatViewer)
            assert(replied ~= chat and replied._vocabulary_parent == child)
            UIManager:forceRePaint()
            local text_area = replied.scroll_text_w.dimen
            replied:showTextSelectionPopup(followup, Geom:new{ x = text_area.x + 40, y = text_area.y + 20 })
            assert(replied._text_selection_popup):getButtonById("save_definition").callback()
            acceptNewCard()
            dismiss("Definition saved to Vocabulary.")
            local saved_followup
            for _, item in ipairs(notes.getCards("went")) do
                if item.note == followup then saved_followup = item end
            end
            assert(saved_followup and saved_followup.definition_kind == "ai" and saved_followup.definition_word == "go"
                and notes.resolveSource(saved_followup, reader) == selection.pos0, "The AI follow-up lost its book source")
            replied:onClose()
            assert(top() == child, "Closing AI follow-up did not return to the same dictionary article")
            requestAnswer()(true, response)
            local owner = assert(_G.ActiveChatViewer)
            local pending_translation = requestTranslation(owner, "travel")
            owner:onClose()
            pending_translation(true, translated)
            assert(top() == child and not _G.ActiveChatViewer, "A delayed translation reopened a closed Dict AI result")
            requestAnswer()(true, response)
            local before_resize = assert(_G.ActiveChatViewer)
            requestTranslation(before_resize, "travel")(true, translated)
            local translation_before_resize = top()
            UIManager:broadcastEvent(Event:new("ScreenResize", screen:getSize()))
            UIManager:scheduleIn(0.4, function()
                local ok, err = xpcall(function()
                    local resized = top()
                    assert(resized ~= translation_before_resize and resized.translate_view
                        and resized._vocabulary_parent == before_resize and UIManager:isWidgetShown(before_resize),
                        "Resizing Translate lost its Dict AI parent")
                    resized:onClose()
                    assert(top() == before_resize and _G.ActiveChatViewer == before_resize)
                end, debug.traceback)
                if not ok then endTest(false, err); return end
                UIManager:scheduleIn(0.4, function()
                    local settled, failure = xpcall(function()
                        local resized_parent = top()
                        assert(resized_parent ~= before_resize and resized_parent._message_history == before_resize._message_history
                            and resized_parent:isDefinitionView() and resized_parent:getVocabularyWord() == "went"
                            and _G.ActiveChatViewer == resized_parent, "Dict AI did not resize when visible again")
                        resized_parent:onClose()
                        local delayed = requestAnswer()
                        child:onClose()
                        delayed(true, response)
                        assert(top() == root and not _G.ActiveChatViewer, "A delayed AI response reopened a closed lookup")
                        root:onClose()
                        bookLookup("march", showMarch)
                    end, debug.traceback)
                    if not settled then endTest(false, failure) end
                end)
            end)
        end)
    end

    local function showWent(root, selection)
        shot(output, "went-dictionary")
        followLink(root, "go", function(child)
            assert(child.is_html and not child.highlight)
            shot(output, "went-go-dictionary")
            add(child)
            if not supportsMultipleCards then
                shot(output, "went-go-save-blocked")
                dismiss("Select text in a book to save its source.")
                assert(not notes.hasWord("went") and not notes.hasWord("go"))
                child:onClose()
                root:onClose()
                bookLookup("run", showRun)
                return
            end
            local first = onlyCard("went")
            assert(first.definition_kind == "dictionary" and first.definition_word == "go"
                and notes.resolveSource(first, reader) == selection.pos0 and not notes.hasWord("go"))
            local card = openCard(child, "went-go-card")
            assert(card.title == "went" and card.text:find("To move from one place to another.", 1, true))
            assertCaption(card, "To move from one place to another.", "Definition source: Dictionary ·", "go")
            assert(card.open_source, "The linked article lost View in book")
            local single_frame = card.frame.dimen:copy()
            card:onClose()
            followLink(child, "glossary", function(long)
                long.button_table:getButtonById("vocabulary").callback()
                local comparison = top()
                local paragraph = comparison.comparison.entry.note
                shot(output, "went-long-definition-choice")
                assert(comparison.new_definition_scroll.v_scroll_bar.enable, "Long candidate should scroll in place")
                local preview = openNewDefinition(comparison)
                assert(preview.text == paragraph and preview.scroll_text_w.v_scroll_bar)
                shot(output, "went-long-definition-preview")
                preview:onClose()
                assert(top() == comparison)
                acceptNewCard()
                local opened = openCard(long, "went-two-card-preview")
                assert(opened.navigation.count == 2)
                assertSameFrame(opened, single_frame)
                local long_card = findCard(opened, "A long reference article")
                assert(long_card.title == "went" and long_card.scroll_text_w.v_scroll_bar)
                assertCaption(long_card, "End of the reference article.", "Definition source: Dictionary ·", "glossary")
                shot(output, "went-long-card-start")
                registerCard(long_card, "went-long-card-start")
                assertSameFrame(long_card, single_frame)
                stage = "went-long-card-scroll"
                long_card.scroll_text_w:scrollToBottom()
                shot(output, "went-long-card-end")
                stage = nil
                assert(long_card.scroll_text_w.v_scroll_bar.high == 1)
                local direction = long_card.next_card.enabled and "next_card" or "previous_card"
                local reverse = direction == "next_card" and "previous_card" or "next_card"
                stage = "went-long-to-short"
                local short_card = turnCard(long_card, direction)
                assertCaption(short_card, "To move from one place to another.", "Definition source: Dictionary ·", "go")
                shot(output, "went-short-after-long")
                assertSameFrame(short_card, single_frame)
                stage = "went-short-to-long"
                local back = turnCard(short_card, reverse)
                shot(output, "went-long-after-short")
                stage = nil
                assert(back.scroll_text_w.v_scroll_bar.low == 0, "Opening a definition should start at its first line")
                back:onClose()
                assert(top() == long)
                local saved
                for _, item in ipairs(notes.getCards("went")) do
                    if item.definition_word == "glossary" then saved = item end
                end
                assert(saved and notes.resolveSource(saved, reader) == selection.pos0
                    and saved.note:find("End of the reference article.", 1, true))
                local pending = ("Travel over a distance. Leave one place and arrive somewhere else.\n"
                    .. "\u{A0}\n"):rep(55)
                    .. "End of the new definition."
                package.loaded.vocab_selection("went", pending, reader, selection, {
                    owner = long, definition_kind = "ai", definition_word = "go",
                })
                local both = findCard(top(), "A long reference article")
                shot(output, "went-two-long-definitions")
                local saved_scroll, new_scroll = both.scroll_text_w, both.new_definition_scroll
                assert(saved_scroll.text_widget.text == both.item.note
                    and new_scroll.text_widget.text == pending, "Comparison should show just the two definitions")
                assert(saved_scroll.v_scroll_bar.enable and new_scroll.v_scroll_bar.enable
                    and math.abs(saved_scroll.dimen.h - new_scroll.dimen.h) <= saved_scroll:getLineHeight(),
                    "Long definitions should share the comparison viewport")
                local frame, dock = both.frame.dimen:copy(), both.button_table.dimen
                assert(frame.h > single_frame.h and frame.y >= 0 and frame.y + frame.h <= screen:getHeight()
                    and both.button_table:getButtonById("replace_card")
                    and both.button_table:getButtonById("add_new_card"), "The comparison should expand and keep its actions")
                assert(saved_scroll.dimen.y + saved_scroll.dimen.h < new_scroll.dimen.y
                    and new_scroll.dimen.y + new_scroll.dimen.h <= dock.y, "Comparison sections should fit above the actions")
                local function scrollPoint(scroll)
                    local box = scroll.dimen
                    return Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
                end
                local function swipe(scroll, direction, position)
                    UIManager:sendEvent(Event:new("Gesture", {
                        ges = "swipe", direction = direction, distance = 40, time = time.now(),
                        pos = position or scrollPoint(scroll),
                    }))
                end
                local function ratioFor(box, line)
                    return (line - 1 + box:getVisLineCount() / 2 + 0.25) / box:getAllLineCount()
                end
                local function containsPosition(scroll, position)
                    local box = scroll.text_widget
                    local lines = box.vertical_string_list
                    local next_page = lines[box.virtual_line_num + box:getVisLineCount()]
                    return lines[box.virtual_line_num].offset <= position
                        and (not next_page or position < next_page.offset)
                end
                stage = "went-comparison-gestures"
                local lower = Geom:new{ x = new_scroll.dimen.x - 2, y = scrollPoint(new_scroll).y }
                gesture("touch", lower)
                UIManager:sendEvent(Event:new("Gesture", {
                    ges = "pan", direction = "west", distance = 30, relative = { x = -30, y = 0 },
                    pos = lower, time = time.now(),
                }))
                swipe(new_scroll, "west", lower)
                UIManager:forceRePaint()
                assert(both.frame.dimen.x == frame.x and both.frame.dimen.y == frame.y
                    and new_scroll.v_scroll_bar.low > 0 and saved_scroll.v_scroll_bar.low == 0,
                    "Paging the new definition moved the comparison or the saved definition")
                swipe(new_scroll, "east", lower)
                assert(new_scroll.v_scroll_bar.low == 0 and saved_scroll.v_scroll_bar.low == 0,
                    "Paging backwards should return to the same start across blank lines")
                swipe(new_scroll, "north")
                local new_position = new_scroll.v_scroll_bar.low
                swipe(saved_scroll, "west")
                assert(saved_scroll.v_scroll_bar.low > 0 and new_scroll.v_scroll_bar.low == new_position,
                    "Paging the saved definition moved the new definition")
                local saved_position = saved_scroll.v_scroll_bar.low
                UIManager:sendEvent(Event:new("Gesture", {
                    ges = "pan_release", from_mousewheel = true, relative = { x = 0, y = -1 },
                    pos = lower, time = time.now(),
                }))
                assert(new_scroll.v_scroll_bar.low > new_position and saved_scroll.v_scroll_bar.low == saved_position,
                    "The wheel should scroll the definition under the pointer")

                stage = "went-comparison-whitespace"
                local incoming = new_scroll.text_widget
                local bar = new_scroll.v_scroll_bar.touch_dimen
                local bar_middle = Geom:new{ x = bar.x + math.floor(bar.w / 2), y = bar.y + math.floor(bar.h / 2) }
                gesture("touch", bar_middle)
                gesture("hold_pan", bar_middle)
                UIManager:forceRePaint()
                assert(new_scroll.v_scroll_bar.low > 0.3 and new_scroll.v_scroll_bar.high < 0.7
                    and saved_scroll.v_scroll_bar.low == saved_position
                    and both.frame.dimen.x == frame.x and both.frame.dimen.y == frame.y,
                    "Dragging the scrollbar should change only the new definition")
                local blank_line
                for i, line in ipairs(incoming.vertical_string_list) do
                    if line.end_offset and line.end_offset >= line.offset
                        and incoming._xtext:getText(line.offset, line.end_offset) == "\u{A0}" then
                        blank_line = i
                        break
                    end
                end
                assert(blank_line and blank_line > 1, "The fixture should keep its non-breaking space")
                local ratio = ratioFor(incoming, blank_line)
                new_scroll:scrollToRatio(ratio, false)
                assert(incoming.virtual_line_num == blank_line + 1 and saved_scroll.v_scroll_bar.low == saved_position,
                    "Unicode whitespace should not add padding at the top of a section")
                shot(output, "went-comparison-paragraph-break")
                new_scroll:scrollToRatio(ratioFor(incoming, blank_line + 2), false)
                new_scroll:scrollToRatio(ratio, false)
                assert(incoming.virtual_line_num == blank_line + 1, "The gap should stay trimmed when scrolling back")
                new_scroll:scrollToRatio(ratioFor(incoming, blank_line - 1), false)
                assert(incoming.virtual_line_num == blank_line - 1, "The blank line should not delay backward scrolling")

                stage = "went-comparison-reflow"
                local target_line = blank_line + 1
                new_scroll:scrollToRatio(ratioFor(incoming, target_line), false)
                local new_anchor = incoming.vertical_string_list[target_line].offset
                local saved_anchor = saved_scroll.comparison_position
                local function changeTextSetting(label)
                    both:onShowMenu()
                    local menu = top()
                    for _, row in ipairs(menu.buttons) do
                        if row[1].text == label then
                            row[1].callback()
                            if top() == menu then UIManager:close(menu) end
                            return
                        end
                    end
                    error("Missing comparison text setting " .. label)
                end
                for _, label in ipairs{ "Justify", "Monospace font", "Monospace font", "Justify" } do
                    changeTextSetting(label)
                    saved_scroll, new_scroll = both.scroll_text_w, both.new_definition_scroll
                    assert(saved_scroll.comparison_position == saved_anchor
                        and new_scroll.comparison_position == new_anchor and containsPosition(new_scroll, new_anchor),
                        "Reflow should preserve the reading position in both definitions")
                end
                both:onShowMenu()
                top():getButtonById("font_size").callback()
                local editor = top()
                local original_size = editor.value
                UIManager:forceRePaint()
                stage = "went-comparison-font-resize"
                editor.value = original_size < 30 and original_size + 1 or original_size - 1
                editor.callback(editor)
                UIManager:forceRePaint()
                assert(both.scroll_text_w.comparison_position == saved_anchor
                    and both.new_definition_scroll.comparison_position == new_anchor
                    and containsPosition(both.new_definition_scroll, new_anchor),
                    "Font size should preserve the reading position in both definitions")
                editor.value = original_size
                editor.callback(editor)
                UIManager:close(editor)

                stage = "went-comparison-switch-card"
                local step = both.next_card.enabled and "next_card" or "previous_card"
                local long_saved_lines = both.new_definition_scroll.text_widget:getVisLineCount()
                local other = turnCard(both, step)
                local short_saved_lines = other.new_definition_scroll.text_widget:getVisLineCount()
                assert(not other.item.note:find("A long reference article", 1, true)
                    and other.new_definition_scroll.comparison_position == new_anchor
                    and containsPosition(other.new_definition_scroll, new_anchor),
                    "Changing the saved card should keep the same part of the new definition visible")
                both = turnCard(other, step == "next_card" and "previous_card" or "next_card")
                saved_scroll, new_scroll = both.scroll_text_w, both.new_definition_scroll
                assert(saved_scroll.v_scroll_bar.low == 0 and new_scroll.comparison_position == new_anchor
                    and containsPosition(new_scroll, new_anchor),
                    "Returning to the saved card should leave the new definition at its reading position")
                stage = nil
                new_scroll:scrollToBottom()
                saved_scroll:scrollToBottom()
                shot(output, "went-two-long-definitions-end")
                assert(new_scroll.v_scroll_bar.high == 1 and saved_scroll.v_scroll_bar.high == 1)
                local saved_heading, new_heading = both.frame[1][2].dimen, both.frame[1][5].dimen
                local saved_text, new_text = saved_scroll.text_widget, new_scroll.text_widget
                assert(saved_text.dimen.y - saved_heading.y - saved_heading.h
                    == new_text.dimen.y - new_heading.y - new_heading.h,
                    "Both headings should have the same space before the first visible line")
                for _, textbox in ipairs{ saved_text, new_text } do
                    local line = textbox.vertical_string_list[textbox.virtual_line_num]
                    assert(line.end_offset and line.end_offset >= line.offset, "A section should start with text on its last page")
                end
                both:onClose()
                assert(top() == long and #notes.getCards("went") == 2, "Cancel should leave both saved cards untouched")
                package.loaded.vocab_selection("went", "To travel.", reader, selection, {
                    owner = long, definition_kind = "ai", definition_word = "go",
                })
                local mixed = findCard(top(), "A long reference article")
                shot(output, "went-long-saved-short-new")
                assert(mixed.scroll_text_w.v_scroll_bar.enable and not mixed.new_definition_scroll.v_scroll_bar.enable
                    and mixed.scroll_text_w.dimen.h > mixed.new_definition_scroll.dimen.h,
                    "The saved definition should get the remaining space when the new one is short")
                mixed:onClose()
                assert(top() == long)

                stage = "went-comparison-fit-round-trip"
                local medium_lines = math.min(long_saved_lines + 2, short_saved_lines)
                assert(medium_lines > long_saved_lines)
                local medium = ("Travel.\n"):rep(medium_lines - 1) .. "Arrival."
                package.loaded.vocab_selection("went", medium, reader, selection, { owner = long })
                local needs_scroll = findCard(top(), "A long reference article")
                assert(needs_scroll.new_definition_scroll.v_scroll_bar.enable)
                needs_scroll.new_definition_scroll:scrollToBottom()
                local anchor = needs_scroll.new_definition_scroll.comparison_position
                local arrow = needs_scroll.next_card.enabled and "next_card" or "previous_card"
                local fits = turnCard(needs_scroll, arrow)
                assert(anchor > 1 and not fits.new_definition_scroll.v_scroll_bar.enable
                    and fits.new_definition_scroll.comparison_position == anchor)
                needs_scroll = turnCard(fits, arrow == "next_card" and "previous_card" or "next_card")
                assert(needs_scroll.new_definition_scroll.comparison_position == anchor
                    and needs_scroll.new_definition_scroll.v_scroll_bar.high == 1
                    and containsPosition(needs_scroll.new_definition_scroll, anchor),
                    "A card where the new definition fits should not reset its reading position")
                needs_scroll:onClose()
                stage = nil
                assert(top() == long)
                long:onClose()
                goAi(root, child, selection)
            end)
        end)
    end

    local ok, err = xpcall(function()
        reader.koassistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
        bookLookup("went", showWent)
    end, debug.traceback)
    if not ok then endTest(false, err) end
end
