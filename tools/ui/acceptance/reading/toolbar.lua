local UI = require("ui/uimanager")
local Geom = require("ui/geometry")
local Bidi = require("ui/bidi")
local dbg = require("dbg")
local gettext = require("gettext")

return function(controls)
    local top, gesture, edge, tap = controls.top, controls.gesture, controls.edge, controls.tap
    local trace, toolbar, selectWord = controls.trace, controls.toolbar, controls.selectWord

    local function dropdown(panel)
        local child = tap(assert(panel:getButtonById("highlight_ai")), true)
        assert(child == panel.highlight_submenu and child ~= panel and UI:isWidgetShown(panel))
        return child
    end

    local function actions(h, point, probe)
        local original = h._highlight_buttons
        local old_flash = G_reader_settings:readSetting("avoid_flashing_ui")
        local function setLocale(lang, catalog)
            local mirrored = Bidi.mirroredUILayout()
            Bidi.setup(lang)
            gettext.changeLang(catalog or lang)
            -- Switching direction in a live reader also moves its footer.
            if mirrored ~= Bidi.mirroredUILayout() then
                UI:setDirty(h.ui, "ui")
                UI:forceRePaint()
            end
        end
        local verbose = dbg.v
        local updates = {}
        function dbg:v(message, update, ...)
            if message == "triggering refresh" then
                local r = update.region
                updates[#updates+1] = table.concat({update.mode, r.x, r.y, r.w, r.h}, ",")
            end
            return verbose(self, message, update, ...)
        end
        local function refresh(quiet)
            assert(#updates > 0, "Missing refresh")
            local value = table.concat(updates, "|")
            if quiet then assert(not value:find("flash") and not value:find("full"), value) end
            updates = {}
            return value
        end
        local function custom(count, text, size)
            local factories, called = {}, {}
            for id, factory in pairs(original) do
                if id ~= "koassistant_dialog" and not id:match("^90_%d+_koassistant_") then
                    factories[id] = factory
                end
            end
            for i = 1, count do
                local id = string.format("90_%03d_koassistant_reading", i)
                factories[id] = function()
                    return { id = id, text = i == 1 and text or ("Action " .. i), font_size = size,
                        callback = function() called[#called + 1] = i end }
                end
            end
            h._highlight_buttons = factories
            updates = {}
            return called
        end
        local ok, err = xpcall(function()
            for _, quiet in ipairs({false, true}) do
                G_reader_settings:saveSetting("avoid_flashing_ui", quiet)
                updates = {}
                local panel = selectWord(h, point)
                local row = toolbar(panel)
                assert(row[7].icon == "hl.ai")
                local open = refresh(quiet)
                probe("reader.selection/book-action-row", quiet and "quiet-toolbar" or "default-toolbar", trace(panel) .. open)
                local child = dropdown(panel)
                local labels = {}
                for _, line in ipairs(child.buttons) do
                    for _, spec in ipairs(line) do labels[#labels+1] = spec.text end
                end
                assert(table.concat(labels, "|"):find("Quick Define|Explain|Ask AI…", 1, true))
                local name = quiet and "quiet" or "default"
                probe("reader.selection/dropdown-placement-and-close", name .. "-dropdown", trace(child) .. refresh(quiet))
                assert(tap(row[1]) == panel and not UI:isWidgetShown(child))
                probe("reader.selection/no-flash-variants", name .. "-return", refresh(true))
                h:onClose()
                top()
                assert(not h.selected_text and not UI:isWidgetShown(panel))
                probe("reader.selection/no-flash-variants", name .. "-closed", refresh(true))
            end
            local panel = selectWord(h, point)
            for i, button in ipairs(toolbar(panel)) do
                local pos = edge(button, i % 2 == 0)
                gesture("hold", pos)
                local notice = top()
                assert(notice.toast and notice.text and notice.text ~= "" and h.highlight_dialog == panel,
                    "No hold label " .. i)
                probe("reader.selection/book-action-row", "hold-" .. i, button.icon .. ":" .. notice.text)
                gesture("hold_release", pos)
                if UI:isWidgetShown(notice) then UI:close(notice) end
                assert(top() == panel)
            end
            h:onClose()
            top()
            for _, count in ipairs({0, 1, 2, 3, 4, 5, 28}) do
                local called = custom(count)
                panel = selectWord(h, point)
                toolbar(panel)
                assert((panel:getButtonById("highlight_ai") ~= nil) == (count > 1))
                probe("reader.selection/book-action-row", "composition-" .. count, trace(panel) .. refresh(true))
                if count > 1 then
                    local child = dropdown(panel)
                    local seen, page = 0, 0
                    while true do
                        page = page + 1
                        local next_button, last
                        for i, row in ipairs(child.buttons) do
                            for j, spec in ipairs(row) do
                                local button = child.buttontable.buttons_layout[i][j]
                                if spec.icon == "chevron.right" then next_button = button
                                elseif not spec.icon then
                                    seen = seen + 1
                                    assert(spec.text == "Action " .. seen and seen <= count)
                                    last = button
                                end
                            end
                        end
                        probe("reader.selection/dropdown-placement-and-close", "actions-" .. count .. "-page-" .. page,
                            trace(child) .. refresh(true))
                        if not next_button or not next_button.enabled then
                            assert(seen == count)
                            tap(last, true)
                            break
                        end
                        child = tap(next_button, true)
                        assert(child == panel.highlight_submenu and page < count)
                    end
                elseif count == 1 then
                    tap(assert(panel:getButtonById("90_001_koassistant_reading")))
                else
                    h:onClose()
                end
                assert(#called == math.min(count, 1) and (count == 0 or called[1] == count))
                assert(not h.highlight_dialog and not h.selected_text)
            end
            local samples = {
                en = "Explain how the narrator’s account changes after the last conversation. ",
                de = "Handlungszusammenhangsverständniszusatzinformationenübersicht ",
                ru = "Сравнить поступки героев и объяснить причины их решений. ",
                zh = "詳しく比較して重要な場面を説明関係図",
                ar = "حلل هذا الحوار الطويل وقارن نبرة الشخصيات مع الفصول السابقة واحدة بعد الأخرى ",
            }
            for _, lang in ipairs({"en", "de", "ru", "zh", "ar"}) do
                setLocale(lang, lang == "zh" and "zh_CN")
                for _, size in ipairs({18, 24}) do
                    local tag = lang .. "-" .. size
                    local label = samples[lang]:rep(35) .. "END"
                    local called = custom(2, label, size)
                    panel = selectWord(h, point)
                    probe("reader.selection/book-action-row", "localized-" .. tag, trace(panel) .. refresh(true))
                    local child = dropdown(panel)
                    local first = assert(child:getButtonById("90_001_koassistant_reading"))
                    local drawn = first.label_widget
                    assert(drawn.text == label and drawn.face.orig_size == size and drawn.line_with_ellipsis)
                    assert(drawn:getSize().h <= first.dimen.h and (lang ~= "ar" or drawn.alignment == "right"))
                    probe("reader.selection/overflow-full-action-name", "ellipsis-" .. tag,
                        tag .. ":" .. drawn:getAllLineCount() .. ":" .. drawn:getVisLineCount() .. ":" .. refresh(true))
                    local viewer = tap(first)
                    assert(viewer.text == label and #called == 0)
                    local inner = viewer.scroll_text_w.text_widget
                    assert(inner:getAllLineCount() > inner:getVisLineCount())
                    probe("reader.selection/overflow-full-action-name", "full-" .. tag, tostring(inner:getAllLineCount()))
                    local bar = viewer.scroll_text_w.v_scroll_bar.ges_events.TapScroll[1].range()
                    gesture("tap", Geom:new{x=bar.x + math.floor(bar.w/2), y=bar.y + bar.h - 1})
                    top()
                    local start, ending = inner:getVisibleHeightRatios()
                    assert(start > 0 and ending == 1)
                    probe("reader.selection/overflow-full-action-name", "end-" .. tag, tostring(start))
                    assert(tap(viewer.button_table:getButtonById("close_full_action")) == child and #called == 0)
                    viewer = tap(first, true)
                    tap(viewer.button_table:getButtonById("run_full_action"), true)
                    assert(#called == 1 and called[1] == 1 and not h.highlight_dialog)
                end
            end
        end, debug.traceback)
        dbg.v = verbose
        h._highlight_buttons = original
        setLocale("en", "C")
        if old_flash == nil then G_reader_settings:delSetting("avoid_flashing_ui")
        else G_reader_settings:saveSetting("avoid_flashing_ui", old_flash) end
        assert(ok, err)
    end

    return actions
end
