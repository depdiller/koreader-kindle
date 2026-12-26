-- Live Reader acceptance, shared by the release and the candidate.
local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local Bidi = require("ui/bidi")
local time = require("ui/time")
local dbg = require("dbg")
local gettext = require("gettext")
local Layout = require("kindle_action_layout")

local function top()
    UI:forceRePaint()
    return UI:getTopmostVisibleWidget()
end

local function gesture(name, pos)
    UI:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
end

local function edge(button, right)
    local box = assert(button.dimen)
    return Geom:new{ x = box.x + (right and box.w - 3 or 2), y = box.y + math.floor(box.h / 2) }
end

local function tap(button, right)
    gesture("tap", edge(button, right))
    return top()
end

local function trace(dialog)
    local result, line = {}, 0
    for i, row in ipairs(dialog.buttons) do
        if #row > 0 then line = line + 1 end
        for j, spec in ipairs(row) do
            local button = dialog.buttontable.buttons_layout[line][j]
            local box = button.dimen
            assert(box.w > 0 and box.h > 0 and box.x >= 0 and box.y >= 0
                and box.x + box.w <= Screen:getWidth() and box.y + box.h <= Screen:getHeight(),
                "Offscreen action " .. tostring(spec.text or spec.icon) .. " " .. tostring(box))
            result[#result+1] = table.concat({i, j, spec.icon or spec.text, tostring(button.enabled),
                tostring(spec.no_vertical_sep == true), box.x, box.y, box.w, box.h}, ":")
        end
    end
    assert(#result > 0)
    return table.concat(result, "|")
end

local icons = { "hl.search", "hl.lighten", "hl.note", "hl.copy", "hl.translate", "hl.dict" }
local function toolbar(panel)
    local row = panel.buttontable.buttons_layout[1]
    for i, name in ipairs(icons) do
        assert(row[i].icon == name and row[i].dimen.w >= Layout.target() - 1, name)
    end
    return row
end

local function selectWord(h, point)
    gesture("hold", point)
    assert(h.selected_text and h.selected_text.text == "Reader", "Word missing")
    gesture("hold_release", point)
    local panel = assert(h.highlight_dialog)
    assert(top() == panel)
    return panel
end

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
local function editor(h, index)
    h:showHighlightDialog(index)
    local dialog = top()
    assert(dialog.name == "edit_highlight_dialog")
    return dialog, dialog.buttontable.buttons_layout[1]
end

local function styles(reader, index, mode, probe)
    local h, item = reader.highlight, reader.annotation.annotations[index]
    for n, style in ipairs({"invert", "strikeout", "underscore", "lighten"}) do
        local _, row = editor(h, index)
        local picker = tap(row[2])
        local option = picker.buttontable.buttons_layout[5-n][1]
        assert(option.text and option.enabled)
        probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-choose-" .. style, trace(picker))
        tap(option, true)
        assert(item.drawer == style and not UI:isWidgetShown(picker), style)
        local dialog, controls = editor(h, index)
        assert((controls[3].enabled ~= false) == (style ~= "invert"))
        assert(#controls == 6 and controls[6].text == "…")
        probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-style-" .. style,
            item.drawer .. ":" .. trace(dialog))
        local more = tap(controls[6], true)
        assert(more == h.highlight_dialog and more:getButtonById("extend_book_selection").enabled)
        toolbar(more)
        assert(not more:getButtonById("save_book_highlight").enabled)
        probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-more-" .. style, trace(more))
        h:onClose()
        top()
    end
    local _, row = editor(h, index)
    local palette = tap(row[3])
    local group = palette.widget_frame[1]
    local table_widget = group[2][1][1]
    local apply = group[3][1].buttons_layout[1][2]
    local colors = {"red", "orange", "yellow", "green", "olive", "cyan", "blue", "purple", "gray"}
    assert(#table_widget.radio_buttons_layout == #colors)
    for i, color in ipairs(colors) do
        local choice = table_widget.radio_buttons_layout[i][1]
        assert(choice.provider == color)
        tap(choice, i % 2 == 0)
        assert(table_widget.checked_button == choice, color)
        tap(apply)
        assert(item.color == color and top() == palette, color)
        probe("reader.saved-highlight/saved-highlight-menu-and-style", mode .. "-color-" .. color,
            item.drawer .. ":" .. item.color .. ":" .. palette.row)
    end
    palette:onClose()
    top()
end

local function overlap(reader, source, probe)
    local h, list = reader.highlight, reader.annotation.annotations
    assert(#list == 0)
    local indices = {}
    for i = 1, 24 do
        local selection = require("util").tableDeepCopy(source)
        selection.text = string.format("Reader %02d — shared passage", i)
        if i % 2 == 0 then selection.note = "Annotation number " .. i end
        h.selected_text = selection
        assert(h:saveHighlightFormatted(false, "lighten"))
        indices[i] = i
    end
    h:clear()
    top()
    assert(#list == #indices)
    for i, item in ipairs(list) do
        h:showChooseHighlightDialog(indices)
        local chooser = top()
        local crop = assert(chooser.cropping_widget, "Mixed list should scroll")
        crop:scrollToRatio(nil, (i - 0.5) / #list)
        top()
        local button = chooser.buttontable.buttons_layout[i][1]
        local kind = item.note and "note" or "highlight"
        local expected = reader.bookmark.display_prefix[kind] .. item.text
        assert(button.text == expected and button.enabled, expected)
        local box, frame = button.dimen, chooser:getContentSize()
        assert(box.y >= frame.y and box.y + box.h <= frame.y + frame.h, "Clipped row " .. i)
        probe("reader.saved-highlight/overlap-chooser", "mixed-row-" .. i,
            table.concat({button.text, box.x, box.y, box.w, box.h}, ":"))
        local result = tap(button, i % 4 < 2)
        assert(not UI:isWidgetShown(chooser))
        if item.note then
            assert(result.annotation_item == item and result.text == item.note)
            probe("reader.saved-highlight/overlap-chooser", "mixed-note-" .. i, result.text)
            result:onClose()
        else
            assert(result.name == "edit_highlight_dialog")
            local menu = tap(result.buttontable.buttons_layout[1][6])
            assert(h.selected_text.text == item.text and h.highlight_dialog == menu)
            probe("reader.saved-highlight/overlap-chooser", "mixed-highlight-" .. i,
                h.selected_text.text .. ":" .. trace(menu))
            h:onClose()
        end
        top()
    end
    for i = #list, 1, -1 do h:deleteHighlight(i) end
    assert(#list == 0)
end

return function(reader, point, probe, finish)
    local h = reader.highlight
    actions(h, point, probe)
    local panel = selectWord(h, point)
    local source = h.selected_text
    local index = assert(h:saveHighlightFormatted(false))
    UI:close(panel)
    top()
    styles(reader, index, "book-page", probe)
    reader:handleEvent(Event:new("SetViewMode", "scroll"))
    top()
    assert(reader.view.view_mode == "scroll")
    styles(reader, index, "book-scroll", probe)
    h:deleteHighlight(index)
    overlap(reader, source, probe)

    local ReaderUI = require("apps/reader/readerui")
    reader:onClose()
    ReaderUI:doShowReader(assert(os.getenv("KINDLE_ACCEPT_PDF")))
    top()
    local pdf = assert(ReaderUI.instance)
    assert(pdf.paging and pdf.document.is_pdf)
    pdf.view:onSetScrollMode(false)
    top()
    local box = pdf.document:getTextBoxes(1)[1][1]
    local rect = pdf.view:pageToScreenTransform(1, Geom:new{
        x=box.x0, y=box.y0, w=box.x1-box.x0, h=box.y1-box.y0,
    })
    local pos = Geom:new{x=math.floor(rect.x+rect.w/2), y=math.floor(rect.y+rect.h/2)}
    gesture("hold", pos)
    assert(pdf.highlight.selected_text.text == "Anchorage")
    gesture("hold_release", pos)
    local root = assert(pdf.highlight.highlight_dialog)
    top()
    index = assert(pdf.highlight:saveHighlightFormatted(false))
    UI:close(root)
    top()
    styles(pdf, index, "pdf-page", probe)
    pdf.view:onSetScrollMode(true)
    top()
    assert(pdf.view.page_scroll)
    styles(pdf, index, "pdf-scroll", probe)
    pdf.highlight:deleteHighlight(index)
    finish(true)
end
