local Device = require("device")
local DataStorage = require("datastorage")
local Size = require("ui/size")
local Event = require("ui/event")
local dbg = require("dbg")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local cycles = assert(tonumber(os.getenv("KINDLE_TEST_CYCLES")))
local screen = Device.screen
local menu = assert(os.getenv("KINDLE_TEST_MENU"))
local expected_icons = { "hl.dict", "hl.translate", "hl.lighten", "hl.note", "hl.search", "hl.copy" }
local expected_labels = { "AI Definition", "Explain", "Ask AI… →" }

local cycle = 0
local reader, point, metrics, refresh_log
local refresh_phase, refresh_count, started_at
local original_verbose_log = dbg.v

-- UIManager emits this just before submitting a merged update to the framebuffer.
function dbg:v(message, update, ...)
    if refresh_phase and message == "triggering refresh" then
        local r = update.region
        assert(r.x >= 0 and r.y >= 0 and r.w > 0 and r.h > 0
            and r.x + r.w <= screen:getWidth() and r.y + r.h <= screen:getHeight(),
            "Invalid screen refresh region: " .. tostring(r))
        if G_reader_settings:isTrue("avoid_flashing_ui") then
            assert(update.mode ~= "flashui" and update.mode ~= "flashpartial",
                "Flashing UI update while avoid_flashing_ui is enabled")
        end
        refresh_count = refresh_count + 1
        refresh_log:write(string.format("%d\t%.3f\t%s\t%s\t%d\t%d\t%d\t%d\t%s\n",
            cycle, time.to_ms(time.now() - started_at), refresh_phase, update.mode, r.x, r.y, r.w, r.h, tostring(update.dither == true)))
        refresh_log:flush()
    end
    return original_verbose_log(self, message, update, ...)
end

local function repaint(phase, action)
    refresh_phase, refresh_count = phase, 0
    if action then action() end
    UIManager:forceRePaint()
    refresh_phase = nil
    assert(refresh_count > 0, "No screen refresh when " .. phase)
end

local function find_word(label, top, bottom, optional)
    for y = top or 8, bottom or math.min(300, screen:getHeight() / 3), 8 do
        for x = 8, math.min(300, screen:getWidth() / 2), 8 do
            local position = Geom:new{ x = x, y = y }
            local page = reader.view:screenToPageTransform(position)
            local word = page and reader.document:getWordFromPosition(page, true)
            if word and word.word == label then return position end
        end
    end
    if not optional then error("Could not locate fixture word " .. label) end
end

local function gesture(name, pos)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
end

local function tap(x, y)
    gesture("tap", Geom:new{ x = x, y = y })
end

local function tapButton(box)
    tap(box.x + math.floor(box.w / 2), box.y + 2)
end

local function select_word()
    gesture("hold", point)
    local highlight = reader.highlight
    assert(highlight.selected_text and highlight.selected_text.text == "Reader", "Wrong word selected")
    gesture("hold_release", point)
    return assert(highlight.highlight_dialog, "Highlight dialog did not open")
end

local function checkBounds(box, label)
    assert(box.x >= 0 and box.y >= 0 and box.w > 0 and box.h > 0
        and box.x + box.w <= screen:getWidth() and box.y + box.h <= screen:getHeight(),
        label .. " is off screen: " .. tostring(box))
end

local function checkNextTo(box, trigger, label)
    local dx = math.max(box.x - trigger.x - trigger.w, trigger.x - box.x - box.w, 0)
    local dy = math.max(box.y - trigger.y - trigger.h, trigger.y - box.y - box.h, 0)
    local gap = Size.padding.small
    assert((dx == 0 and dy <= gap) or (dy == 0 and dx <= gap), label .. " did not open next to its trigger")
end

local function coveredSelection(box, lines)
    local area = 0
    for _, line in ipairs(lines) do
        local w = math.min(line.x + line.w, box.x + box.w) - math.max(line.x, box.x)
        local h = math.min(line.y + line.h, box.y + box.h) - math.max(line.y, box.y)
        area = area + math.max(0, w) * math.max(0, h)
    end
    return area
end

local function checkClear()
    local highlight = reader.highlight
    assert(not highlight.highlight_dialog and not highlight.selected_text and not highlight.hold_pos,
        "Closing the selection menu left the selection active")
end

local function checkTargets(dialog, geometry)
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    for row, specs in ipairs(dialog.buttons) do
        for index, spec in ipairs(specs) do
            local action = spec.icon or spec.text
            local button = dialog.buttontable.buttons_layout[row][index]
            local b = button.dimen
            if geometry then geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", action, b.x, b.y, b.w, b.h)) end
            assert(b.w >= minimum and b.h >= minimum, "Touch target too small: " .. action)
            assert(not button.did_truncation_tweaks, "Reduced or wrapped label: " .. action)
        end
    end
end

local function checkActionHit(spec, button)
    local callback = spec.callback
    local called = 0
    spec.callback = function() called = called + 1 end
    local box = button.dimen
    tap(box.x + 2, box.y + 2)
    tap(box.x + box.w - 3, box.y + box.h - 3)
    spec.callback = callback
    assert(called == 2, "Tap near a corner of the action did not hit: " .. (spec.icon or spec.text))
end

local function measureSelection(selection, dialog, filename, trigger)
    local box = dialog:getContentSize()
    local bounds = Geom.boundingBox(selection.sboxes)
    checkBounds(box, "Highlight menu")
    screen:shot(output .. "/" .. filename .. ".png")
    local report = assert(io.open(output .. "/" .. filename .. "-anchor.tsv", "w"))
    report:write("part\tx\ty\tw\th\n")
    for _, entry in ipairs({ {"selection", bounds}, {"dialog", box} }) do
        local r = entry[2]
        report:write(string.format("%s\t%d\t%d\t%d\t%d\n", entry[1], r.x, r.y, r.w, r.h))
    end
    if trigger then
        report:write(string.format("trigger\t%d\t%d\t%d\t%d\n", trigger.x, trigger.y, trigger.w, trigger.h))
    end
    report:close()
    return box, bounds
end

local function checkAnchorEdges(highlight, dialog)
    local w, h = screen:getWidth(), screen:getHeight()
    local saved = highlight.selected_text
    local function place(rects, trigger)
        highlight.selected_text = { sboxes = rects }
        local anchor = highlight:_getHighlightAnchor(dialog, nil, trigger)
        local box = dialog:getContentSize():copy()
        box.x, box.y = anchor.x, anchor.y
        checkBounds(box, "Edge selection menu")
        return box
    end

    local bottom_right = Geom:new{ x = w - 45, y = h - 40, w = 30, h = 25 }
    local above = place({ bottom_right })
    checkNextTo(above, bottom_right, "Bottom-right selection menu")
    assert(above.y + above.h <= bottom_right.y, "Bottom edge selection menu did not open above")

    local tall_left = Geom:new{ x = 10, y = 10, w = 65, h = h - 20 }
    local side = place({ tall_left })
    checkNextTo(side, tall_left, "Tall selection menu")
    assert(side.x >= tall_left.x + tall_left.w, "Tall selection menu did not use the empty side")

    local top = Geom:new{ x = 0, y = 0, w = w, h = 30 }
    local bottom = Geom:new{ x = 0, y = h - 15, w = w, h = 15 }
    local edge = place({ top, bottom })
    assert(edge.y + edge.h == h - Size.padding.small, "Fallback covered more selected text than necessary")

    local trigger = Geom:new{ x = math.floor(w * 0.5), y = math.floor(h * 0.4), w = 20, h = 20 }
    local submenu = place({ top, bottom }, trigger)
    checkNextTo(submenu, trigger, "Submenu between far-apart selected rows")
    assert(coveredSelection(submenu, { top, bottom }) == 0, "Submenu covered a selected row despite free space")
    highlight.selected_text = saved
end

local function checkLongSelection()
    local highlight = reader.highlight
    local start = find_word("Anchorage", 16, screen:getHeight() - 60)
    local height = screen:getHeight()
    local finish = find_word("Harbour", start.y + 8, height - 60, true)
        or find_word("The", math.max(start.y + 8, math.floor(height * 0.65)), height - 60)
    gesture("hold", start)
    gesture("hold_pan", finish)
    local selection = assert(highlight.selected_text)
    assert(#selection.sboxes >= 5 and selection.text:find("Anchorage", 1, true)
        and selection.sboxes[#selection.sboxes].y > start.y + height / 3,
        "Fixture did not drag through the long passage")
    gesture("hold_release", finish)
    local dialog = assert(highlight.highlight_dialog)
    repaint("long-selection")
    local box, bounds = measureSelection(selection, dialog, "highlight-long")

    local trigger = assert(dialog.buttontable:getButtonById("highlight_ai")).dimen
    repaint("long-ai", function() tapButton(trigger) end)
    local submenu = assert(highlight.highlight_dialog)
    assert(submenu ~= dialog and highlight.selected_text == selection)
    local menu_box = measureSelection(selection, submenu, "highlight-long-ai", trigger)
    local edge = menu_box:copy()
    local margin = Size.padding.small
    edge.x = trigger.x + trigger.w / 2 > screen:getWidth() / 2 and screen:getWidth() - edge.w - margin or margin
    local shared = math.min(edge.x + edge.w, trigger.x + trigger.w) - math.max(edge.x, trigger.x)
    if shared >= math.ceil(math.min(edge.w, trigger.w) / 2) then
        assert(coveredSelection(menu_box, selection.sboxes) <= coveredSelection(edge, selection.sboxes),
            "AI submenu unnecessarily covers more of the long selection")
    end
    local back = submenu.buttontable.buttons_layout[#submenu.buttons][1]
    repaint("long-ai-back", function() tapButton(back.dimen) end)
    local returned = assert(highlight.highlight_dialog)
    assert(returned ~= submenu and highlight.selected_text == selection, "Back discarded the long selection")
    UIManager:close(returned)
    checkClear()
    repaint("long-close")
    return box, bounds
end

local function run_cycle()
    local highlight = reader.highlight
    local started = time.now()
    local dialog = select_word()
    assert(UIManager:getTopmostVisibleWidget() == dialog, "Another widget covers the highlight menu")
    repaint("open")
    local render_ms = time.to_ms(time.now() - started)
    local box = dialog:getContentSize()
    checkBounds(box, "Highlight menu")
    if cycle == 1 then
        local selection_bounds
        box, selection_bounds = measureSelection(highlight.selected_text, dialog, "highlight")
        local geometry = assert(io.open(output .. "/geometry.tsv", "w"))
        geometry:write("word_x\tword_y\tdialog_x\tdialog_y\tdialog_w\tdialog_h\n")
        geometry:write(string.format("%d\t%d\t%d\t%d\t%d\t%d\n", point.x, point.y, box.x, box.y, box.w, box.h))
        geometry:close()
        assert(box:notIntersectWith(selection_bounds), "Highlight menu covers the selected word")
    end
    tap(point.x, point.y)
    repaint("close")
    assert(not UIManager:isWidgetShown(dialog) and not highlight._popup_visible)
    checkClear()

    if cycle == 1 then
        local long_box, long_bounds = checkLongSelection()
        local icons = {}
        for _, row in ipairs(dialog.buttons) do
            for _, action in ipairs(row) do
                if action.icon then icons[#icons + 1] = action.icon end
            end
        end
        assert(table.concat(icons, ",") == table.concat(expected_icons, ","), "Book actions are out of order")
        assert(long_box:notIntersectWith(long_bounds), "Menu obscures the long selection despite available space")
        assert(long_box.y >= long_bounds.y + long_bounds.h or long_box.y + long_box.h <= long_bounds.y,
            "The long selection menu is not beside the selected rows")

        local shown = select_word()
        repaint("commands")
        local buttons_geometry = assert(io.open(output .. "/highlight-buttons.tsv", "w"))
        buttons_geometry:write("action\tx\ty\tw\th\n")
        checkTargets(shown, buttons_geometry)
        checkAnchorEdges(highlight, shown)
        buttons_geometry:close()
        local grid = shown.buttontable.buttons_layout
        local first = grid[1][1].dimen
        for row, buttons in ipairs(grid) do
            for index, button in ipairs(buttons) do
                local cell = button.dimen
                assert(cell.w == first.w and cell.h == first.h and cell.x == grid[1][index].dimen.x,
                    "Selection buttons do not share the same grid")
                if button.icon then
                    assert(button.label_widget.file == DataStorage:getDataDir() .. "/icons/" .. button.icon .. ".svg",
                        "Missing custom icon file " .. button.icon)
                    checkActionHit(shown.buttons[row][index], button)
                end
            end
        end
        local selection = highlight.selected_text
        local ai = assert(shown.buttontable:getButtonById("highlight_ai"))
        local ai_box = ai.dimen
        assert(ai.text == "AI…" and ai_box.w < shown:getContentSize().w / 3, "AI trigger occupies the main bar")
        repaint("ai-menu", function() tapButton(ai_box) end)
        local submenu = assert(highlight.highlight_dialog)
        assert(submenu ~= shown and highlight.selected_text == selection)
        local menu_box = submenu:getContentSize()
        checkBounds(menu_box, "AI menu")
        assert(menu_box.w < shown:getContentSize().w, "AI submenu is wider than the main bar")
        checkNextTo(menu_box, ai_box, "AI submenu")
        assert(menu_box:notIntersectWith(Geom.boundingBox(selection.sboxes)), "AI submenu covers selected text")
        screen:shot(output .. "/highlight-ai.png")
        checkTargets(submenu)
        assert(submenu.buttons[#submenu.buttons][1].align == "left", "Back is misaligned with the AI actions")
        for index, label in ipairs(expected_labels) do
            local spec = submenu.buttons[index][1]
            assert(spec.text == label, "Unexpected AI action: " .. tostring(spec.text))
            checkActionHit(spec, submenu.buttontable.buttons_layout[index][1])
        end
        if menu == "defaults" then
            local more = assert(submenu.buttontable:getButtonById("highlight_more_ai"))
            assert(more.text == "More AI…")
            local more_box = more.dimen
            repaint("more-ai-menu", function() tapButton(more_box) end)
            local extras = assert(highlight.highlight_dialog)
            assert(extras ~= submenu and highlight.selected_text == selection)
            checkNextTo(extras:getContentSize(), more_box, "More AI submenu")
            checkActionHit(extras.buttons[1][1], extras.buttontable.buttons_layout[1][1])
            local back = extras.buttontable.buttons_layout[#extras.buttons][1]
            repaint("more-ai-back", function() tapButton(back.dimen) end)
            submenu = assert(highlight.highlight_dialog)
            assert(submenu ~= extras and submenu.buttons[1][1].text == expected_labels[1])
        end
        local back = submenu.buttontable.buttons_layout[#submenu.buttons][1]
        repaint("ai-back", function() tapButton(back.dimen) end)
        local returned = assert(highlight.highlight_dialog)
        assert(returned ~= submenu and highlight.selected_text == selection,
            "Returning from the submenu discarded the selected word")
        if menu == "defaults" then
            local more = assert(returned.buttontable:getButtonById("highlight_more"))
            local more_box = more.dimen
            repaint("more-menu", function() tapButton(more_box) end)
            local tools = assert(highlight.highlight_dialog)
            assert(tools ~= returned and highlight.selected_text == selection)
            checkNextTo(tools:getContentSize(), more_box, "More submenu")
            checkActionHit(tools.buttons[1][1], tools.buttontable.buttons_layout[1][1])
            repaint("more-dismiss", function() tap(point.x, point.y) end)
            returned = assert(highlight.highlight_dialog)
            assert(returned ~= tools and highlight.selected_text == selection,
                "Dismissing More discarded the selected word")
        end
        UIManager:close(returned)
        checkClear()
        repaint("direct-close")
    end

    local proc = assert(io.open("/proc/self/status", "r"))
    local rss = assert(proc:read("*a"):match("VmRSS:%s+(%d+)"), "VmRSS unavailable")
    proc:close()
    metrics:write(string.format("%d\t%.3f\t%s\t%.2f\n", cycle, render_ms, rss, collectgarbage("count")))
    metrics:flush()
end

local function finish(ok, err)
    dbg.v = original_verbose_log
    if metrics then metrics:close() end
    if refresh_log then refresh_log:close() end
    if ok then
        print("KINDLE_UI_TEST_OK")
        UIManager:quit(0)
    else
        io.stderr:write(err .. "\n")
        UIManager:quit(1)
    end
end

local function step()
    local ok, err = xpcall(function()
        if cycle == 0 then
            local status = require("userpatch").execution_status
            assert(status["2-highlight-compact.lua"], "Compact highlight patch failed to load")
            for name, loaded in pairs(status) do
                assert(loaded, "Patch failed to load: " .. name)
            end
            UIManager:forceRePaint()
            point = find_word("Reader")
            metrics = assert(io.open(output .. "/memory.tsv", "w"))
            metrics:write("cycle\topen_render_ms\trss_kib\tlua_kib\n")
            refresh_log = assert(io.open(output .. "/refresh.tsv", "w"))
            started_at = time.now()
            refresh_log:write("cycle\telapsed_ms\tphase\tmode\tx\ty\tw\th\tdither\n")
        end
        cycle = cycle + 1
        run_cycle()
    end, debug.traceback)
    if ok and cycle < cycles then
        UIManager:tickAfterNext(step)
        return
    end
    local vocabulary_scenario = os.getenv("KINDLE_VOCABULARY_SCENARIO")
    local scenario = vocabulary_scenario or os.getenv("KINDLE_ASSISTANT_STREAM_SCENARIO")
        or os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO")
        or os.getenv("KINDLE_NOTES_SCENARIO") or os.getenv("KINDLE_LIBRARY_SCENARIO")
        or os.getenv("KINDLE_TRANSLATION_SCENARIO")
    if ok and scenario then
        local start = dofile(scenario)
        start(reader, point, output, finish)
    else
        finish(ok, err)
    end
end

local startup_deadline = time.now() + time.s(10)
local function start_when_ready()
    reader = require("apps/reader/readerui").instance
    local top = UIManager:getTopmostVisibleWidget()
    if reader and top == reader then
        if os.getenv("KINDLE_LEGACY_RUSSIAN_UI") then
            local ok, err = pcall(function()
                assert(G_reader_settings:readSetting("language") == "C", "KOReader did not return to English")
                assert(require("gettext")("Close") == "Close")
                assert(G_reader_settings:readSetting("keyboard_layout") == "ru", "Previous keyboard layout was lost")
                local layouts = G_reader_settings:readSetting("keyboard_layouts")
                assert(layouts[1] == "en" and layouts[2] == "ru")
                local features = reader.koassistant.settings:readSetting("features")
                assert(features.ui_language == "en" and features.kindle_english_ui_migrated)
                assert(features.ui_language_auto == nil and require("koassistant_gettext")("Stop") == "Stop")
                assert(reader.koassistant:getEffectivePrimaryLanguage() == "Russian",
                    "Changing the interface also changed the fallback language for input and answers")
                assert(reader.koassistant:getLanguageDisplay("Russian") == "Russian")
            end)
            if not ok then
                finish(ok, err)
                return
            end
        end
        step()
    elseif time.now() < startup_deadline then
        -- A fresh profile displays a timed book-cache notice after opening the book.
        UIManager:scheduleIn(0.1, start_when_ready)
    else
        io.stderr:write("Test book did not become visible: " .. tostring(top and (top.text or top.name)) .. "\n")
        UIManager:quit(1)
    end
end

UIManager:nextTick(start_when_ready)
