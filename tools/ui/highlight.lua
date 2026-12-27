local Device = require("device")
local dbg = require("dbg")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local cycles = assert(tonumber(os.getenv("KINDLE_TEST_CYCLES")))
local screen = Device.screen
local menu = assert(os.getenv("KINDLE_TEST_MENU"))
local expected_icons = { "hl.search", "hl.lighten", "hl.note", "hl.copy", "hl.translate", "hl.dict" }
local expected_labels = { "Quick Define", "Explain", "Ask AI… →" }

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/highlight/"
local bindControls = dofile(directory .. "controls.lua")
local checkReselection = dofile(directory .. "reselection.lua")
local run_cycle = dofile(directory .. "cycle.lua")
local checkCascade = dofile(directory .. "cascade.lua")

local cycle = 0
local reader, point, metrics, refresh_log
local refresh_phase, refresh_count, started_at, flashing_update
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
        if update.mode == "flashui" or update.mode == "flashpartial" or update.mode == "full" then
            flashing_update = update.mode
        end
    end
    return original_verbose_log(self, message, update, ...)
end

local function repaint(phase, action, no_flash)
    refresh_phase, refresh_count, flashing_update = phase, 0, nil
    if action then action() end
    UIManager:forceRePaint()
    refresh_phase = nil
    assert(refresh_count > 0, "No screen refresh when " .. phase)
    assert(not no_flash or not flashing_update, "Flashing " .. phase .. ": " .. tostring(flashing_update))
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

local function waitForReader(ready, deadline)
    -- Cold AppImage startup can overlap a first-run cache notification on a busy runner.
    deadline = deadline or (time.now() + time.s(os.getenv("KINDLE_ACCEPT_GROUP") and 45 or 10))
    reader = require("apps/reader/readerui").instance
    local top = UIManager:getTopmostVisibleWidget()
    if reader and top == reader then
        ready()
    elseif time.now() < deadline then
        UIManager:scheduleIn(0.1, function() waitForReader(ready, deadline) end)
    else
        finish(false, "Test book did not become visible: " .. tostring(top and (top.text or top.name)))
    end
end

local controls
local function step()
    local ok, err = xpcall(function()
        if cycle == 0 then
            local status = require("userpatch").execution_status
            assert(status["2-highlight-compact.lua"], "Compact highlight patch failed to load")
            for name, loaded in pairs(status) do
                assert(loaded, "Patch failed to load: " .. name)
            end
            UIManager:forceRePaint()
            controls = bindControls(reader, nil, output, repaint)
            point = controls.point
            metrics = assert(io.open(output .. "/memory.tsv", "w"))
            metrics:write("cycle\topen_render_ms\trss_kib\tlua_kib\n")
            refresh_log = assert(io.open(output .. "/refresh.tsv", "w"))
            started_at = time.now()
            refresh_log:write("cycle\telapsed_ms\tphase\tmode\tx\ty\tw\th\tdither\n")
        end
        cycle = cycle + 1
        if controls.reader ~= reader then
            controls = bindControls(reader, point, output, repaint)
        end
        if cycle == 1 and menu == "defaults" then
            checkReselection(controls)
        end
        run_cycle(controls, cycle, menu, metrics, expected_icons, expected_labels)
    end, debug.traceback)
    if ok and cycle < cycles then
        -- Fresh profiles can still display a timed startup notice between cycles.
        UIManager:tickAfterNext(function() waitForReader(step) end)
        return
    end
    local vocabulary_scenario = os.getenv("KINDLE_VOCABULARY_SCENARIO")
    local scenario = vocabulary_scenario or os.getenv("KINDLE_ASSISTANT_STREAM_SCENARIO")
        or os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO")
        or os.getenv("KINDLE_LIFECYCLE_SCENARIO")
        or os.getenv("KINDLE_NOTES_SCENARIO") or os.getenv("KINDLE_LIBRARY_SCENARIO")
        or os.getenv("KINDLE_TRANSLATION_SCENARIO") or os.getenv("KINDLE_XRAY_SCENARIO")
        or os.getenv("KINDLE_PDF_SELECTION_SCENARIO") or os.getenv("KINDLE_EPUB_SELECTION_SCENARIO")
    local selection_results = os.getenv("KINDLE_SELECTION_RESULTS_SCENARIO")
    if ok and selection_results then
        local verify = dofile(selection_results)
        verify(reader, point, output, function(passed, error)
            if passed and scenario then
                dofile(scenario)(reader, point, output, finish)
            else
                finish(passed, error)
            end
        end, repaint)
    elseif ok and scenario then
        local start = dofile(scenario)
        start(reader, point, output, finish)
    elseif ok and menu == "defaults" then
        ok, err = xpcall(function()
            checkCascade(controls, expected_labels, finish)
        end, debug.traceback)
        if not ok then finish(ok, err) end
    else
        finish(ok, err)
    end
end

UIManager:nextTick(function()
    waitForReader(function()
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
    end)
end)
