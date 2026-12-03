local Device = require("device")
local Event = require("ui/event")
local dbg = require("dbg")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local cycles = assert(tonumber(os.getenv("KINDLE_TEST_CYCLES")))
local screen = Device.screen
local menu = assert(os.getenv("KINDLE_TEST_MENU"))
local expected_labels = { "AI Definition", "Explain", "→ Ask AI…" }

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

local function repaint(phase)
    refresh_phase, refresh_count = phase, 0
    UIManager:forceRePaint()
    refresh_phase = nil
    assert(refresh_count > 0, "No screen refresh when " .. phase)
end

local function find_word()
    for y = 8, math.min(300, screen:getHeight() / 3), 8 do
        for x = 8, math.min(300, screen:getWidth() / 2), 8 do
            local position = Geom:new{ x = x, y = y }
            local page = reader.view:screenToPageTransform(position)
            local word = page and reader.document:getWordFromPosition(page, true)
            if word and word.word == "Reader" then
                return position
            end
        end
    end
    error("Could not locate the fixture word on the rendered page")
end

local function tap(x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap",
        pos = Geom:new{ x = x, y = y },
        time = time.now(),
    }))
end

local function checkActionHit(spec, button)
    local callback = spec.callback
    local called = 0
    spec.callback = function() called = called + 1 end
    local box = button.dimen
    tap(box.x + math.floor(box.w / 2), box.y + 2)
    spec.callback = callback
    assert(called == 1, "Tap near top of action did not hit: " .. (spec.icon or spec.text))
end

local function run_cycle()
    local highlight = reader.highlight
    local started = time.now()
    highlight:onHold(nil, { pos = point })
    assert(highlight.selected_text and highlight.selected_text.text == "Reader", "Wrong word selected")
    highlight:onHoldRelease()
    local dialog = assert(highlight.highlight_dialog, "Highlight dialog did not open")
    local top = UIManager:getTopmostVisibleWidget()
    assert(top == dialog, "Another widget covers the highlight dialog: " .. tostring(top and (top.text or top.name)))
    repaint("open")
    local render_ms = time.to_ms(time.now() - started)
    local box = dialog:getContentSize()
    assert(box.x >= 0 and box.y >= 0 and box.w > 0 and box.h > 0
        and box.x + box.w <= screen:getWidth() and box.y + box.h <= screen:getHeight(),
        "Highlight dialog extends off the screen: " .. tostring(box))
    local book_actions = assert(dialog.buttons[1], "Book actions row missing")
    local rendered = dialog.buttontable.buttons_layout[1]
    assert(book_actions[1].text == "Dictionary" or book_actions[1].text == "Book actions…",
        "Dictionary is missing from the first row")
    local ai_actions = assert(dialog.buttons[2], "AI actions row missing")
    assert(#dialog.buttons == 2, "Book and AI actions should use two rows")
    if #ai_actions == 1 then
        assert(ai_actions[1].text == "AI actions…")
    else
        local expected_count = #expected_labels + (menu == "defaults" and 1 or 0)
        assert(#ai_actions == expected_count)
        for index, label in ipairs(expected_labels) do
            assert(ai_actions[index].text == label, "Unexpected AI action: " .. tostring(ai_actions[index].text))
        end
        if menu == "defaults" then assert(ai_actions[expected_count].text == "More AI…") end
    end
    if cycle == 1 then
        for _, selection in ipairs(highlight.selected_text.sboxes or {}) do
            assert(box:notIntersectWith(selection), "Highlight menu covers the selected word")
        end
        screen:shot(output .. "/highlight.png")
        local geometry = assert(io.open(output .. "/geometry.tsv", "w"))
        geometry:write("word_x\tword_y\tdialog_x\tdialog_y\tdialog_w\tdialog_h\n")
        geometry:write(string.format("%d\t%d\t%d\t%d\t%d\t%d\n", point.x, point.y, box.x, box.y, box.w, box.h))
        geometry:close()
        local buttons_geometry = assert(io.open(output .. "/highlight-buttons.tsv", "w"))
        buttons_geometry:write("action\tx\ty\tw\th\n")
        local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
        for row, specs in ipairs(dialog.buttons) do
            for index, spec in ipairs(specs) do
                local action = spec.icon or spec.text
                local button = dialog.buttontable.buttons_layout[row][index]
                local b = button.dimen
                buttons_geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", action, b.x, b.y, b.w, b.h))
                assert(b.w >= minimum and b.h >= minimum, "Touch target too small: " .. action)
                assert(not button.did_truncation_tweaks, "Reduced or wrapped label: " .. action)
            end
        end
        buttons_geometry:close()
        checkActionHit(dialog.buttons[1][1], rendered[1])
        checkActionHit(dialog.buttons[2][1], dialog.buttontable.buttons_layout[2][1])
    end
    tap(point.x, point.y)
    repaint("close")
    assert(not UIManager:isWidgetShown(dialog) and not highlight._popup_visible
        and not highlight.selected_text, "Highlight dialog or selection survived dismissal")

    if cycle == 1 then
        highlight:onHold(nil, { pos = point })
        highlight:onHoldRelease()
        local reopened = assert(highlight.highlight_dialog)
        local menu_action
        for _, spec in ipairs(reopened.buttons[1]) do
            if spec.text == "More…" or spec.text == "Book actions…" then menu_action = spec end
        end
        local selection = highlight.selected_text
        assert(menu_action, "Expected a submenu for the remaining book actions").callback()
        local submenu = assert(highlight.highlight_dialog)
        assert(submenu ~= reopened and highlight.selected_text == selection)
        submenu.buttons[#submenu.buttons][1].callback()
        local shown = assert(highlight.highlight_dialog)
        assert(shown ~= submenu and highlight.selected_text == selection,
            "Returning from the submenu discarded the selected word")
        UIManager:close(shown)
        assert(not highlight.highlight_dialog and not highlight.selected_text and not highlight.hold_pos,
            "Closing the selection menu directly left the selection active")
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
            point = find_word()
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
