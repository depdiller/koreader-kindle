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
    local selected = highlight.selected_text and highlight.selected_text.text
    assert(selected == "Reader", "Expected Reader, selected " .. tostring(selected))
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
    local gap = Size.padding.small + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    local cx, cy = trigger.x + trigger.w / 2, trigger.y + trigger.h / 2
    local aligned_x = box.x <= cx and cx <= box.x + box.w
    local aligned_y = box.y <= cy and cy <= box.y + box.h
    assert((aligned_x and dy <= gap) or (aligned_y and dx <= gap),
        string.format("%s did not open next to its trigger: %s vs %s (gap %d)", label, box, trigger, gap))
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

local function checkSubmenu(parent, selection, name)
    local submenu = UIManager:getTopmostVisibleWidget()
    assert(submenu and submenu ~= parent, name .. " did not open")
    assert(reader.highlight.highlight_dialog == parent and UIManager:isWidgetShown(parent)
        and reader.highlight.selected_text == selection, name .. " replaced the panel or cleared the selection")
    local box = submenu:getContentSize()
    checkBounds(box, name)
    assert(box:notIntersectWith(parent:getContentSize()), name .. " covers the main panel")
    return submenu
end

local function checkTightAnchor()
    local layout = require("kindle_action_layout")
    local padding = Size.padding.small
    local allowance = Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    local box = { w = 54, h = 47 }
    local parent = { x = 0, y = box.h + padding + 10, w = 94, h = allowance + 45 }
    local trigger = { x = 18, y = parent.y + allowance + 1, w = 22, h = 25 }
    local viewport = { x = 0, y = 0, w = parent.w, h = parent.y + parent.h + padding + 3 }
    local position, overlap, attached = layout.anchor(box, trigger, { parents = { parent }, viewport = viewport })
    assert(attached and overlap == 0 and position.y + box.h < parent.y,
        "Popup lost its trigger when the normal gap above the parent was too wide")
end

local function checkAnchorEdges(highlight)
    local w, h = screen:getWidth(), screen:getHeight()
    local x_left, x_right = 7, w - 61
    local y_top, y_mid, y_bottom = 10, math.floor(h * 0.5), h - 38
    local function edge(x, y)
        return Geom:new{ x = x, y = y, w = 54, h = 27 }
    end
    local cases = {
        { "top-left", { edge(x_left, y_top) } },
        { "top-right", { edge(x_right, y_top) } },
        { "left", { edge(x_left, y_mid) } },
        { "right", { edge(x_right, y_mid) } },
        { "bottom-left", { edge(x_left, y_bottom) } },
        { "bottom-right", { edge(x_right, y_bottom) } },
        { "tall-left", { Geom:new{ x = 10, y = 10, w = 65, h = h - 20 } } },
        { "split", { Geom:new{ x = 0, y = 0, w = w, h = 30 },
            Geom:new{ x = 0, y = h - 15, w = w, h = 15 } } },
    }
    for _, spec in ipairs(cases) do
        local name, rects = spec[1], spec[2]
        local selection = { text = "Reader", sboxes = rects }
        highlight.selected_text = selection
        -- Paint the same screen-space rectangles used by the anchor in the e-reader view.
        reader.view.highlight.temp[highlight.hold_pos and highlight.hold_pos.page or 1] = rects
        repaint(name .. "-panel", function() highlight:onShowHighlightMenu() end)
        local panel = assert(highlight.highlight_dialog)
        local main = panel:getContentSize():copy()
        checkBounds(main, name .. " panel")
        local ai = panel:getButtonById("highlight_ai").dimen:copy()
        repaint(name .. "-ai", function() tapButton(ai) end)
        local popup = checkSubmenu(panel, selection, name .. " submenu")
        local box = measureSelection(selection, popup, "highlight-edge-" .. name, ai)
        checkNextTo(box, ai, name .. " submenu")
        assert(coveredSelection(box, rects) == 0, name .. " popup covers the selected text")
        local current = panel:getContentSize()
        assert(main.x == current.x and main.y == current.y, name .. " main panel moved")
        if #rects == 1 then
            assert(coveredSelection(main, rects) == 0, name .. " panel covers the selected text")
        end
        repaint(name .. "-dismiss", function() tapButton(ai) end)
        assert(UIManager:getTopmostVisibleWidget() == panel and highlight.selected_text == selection)
        UIManager:close(panel)
    end
    reader.view.highlight.temp = {}
    repaint("edges-cleanup")
end

local function checkRightWord(highlight)
    local w, h = screen:getWidth(), screen:getHeight()
    local position
    for x = w - 12, math.floor(w * 0.88), -4 do
        for y = math.floor(h * 0.45), math.floor(h * 0.55), 4 do
            local probe = Geom:new{ x = x, y = y }
            local page = reader.view:screenToPageTransform(probe)
            local word = page and reader.document:getWordFromPosition(page, true)
            local bounds = word and word.sbox
            if bounds and bounds.x <= x and bounds.x + bounds.w >= x
                and bounds.y <= y and bounds.y + bounds.h >= y then
                position = probe
                break
            end
        end
        if position then break end
    end
    assert(position, "Could not locate a real word near the right screen edge")
    gesture("hold", position)
    local selection = assert(highlight.selected_text)
    assert(selection.pos0 and selection.pos1 and selection.sboxes[1].x + selection.sboxes[1].w >= w * 0.88)
    gesture("hold_release", position)
    local panel = assert(highlight.highlight_dialog)
    repaint("right-word-panel")
    local ai = panel:getButtonById("highlight_ai").dimen:copy()
    repaint("right-word-ai", function() tapButton(ai) end)
    local popup = checkSubmenu(panel, selection, "Right-edge word submenu")
    local box = measureSelection(selection, popup, "highlight-right-word", ai)
    checkNextTo(box, ai, "Right-edge word submenu")
    assert(coveredSelection(box, selection.sboxes) == 0, "Submenu covers the selected word")
    local grid = popup.buttontable.buttons_layout
    if #grid == 2 and #grid[1] == 2 and #grid[2] == 2 then
        for column = 1, 2 do
            assert(grid[1][column].dimen.x == grid[2][column].dimen.x
                and grid[1][column].dimen.w == grid[2][column].dimen.w,
                "Adaptive AI menu does not share column boundaries")
        end
    end
    checkTargets(popup)
    UIManager:close(panel)
    checkClear()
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
    local submenu = checkSubmenu(dialog, selection, "Long selection AI submenu")
    local menu_box = measureSelection(selection, submenu, "highlight-long-ai", trigger)
    local edge = menu_box:copy()
    local margin = Size.padding.small
    edge.x = trigger.x + trigger.w / 2 > screen:getWidth() / 2 and screen:getWidth() - edge.w - margin or margin
    local shared = math.min(edge.x + edge.w, trigger.x + trigger.w) - math.max(edge.x, trigger.x)
    if edge:notIntersectWith(box) and shared >= math.ceil(math.min(edge.w, trigger.w) / 2) then
        assert(coveredSelection(menu_box, selection.sboxes) <= coveredSelection(edge, selection.sboxes),
            "AI submenu unnecessarily covers more of the long selection")
    end
    repaint("long-ai-dismiss", function() tapButton(trigger) end)
    local returned = assert(highlight.highlight_dialog)
    assert(returned == dialog and UIManager:getTopmostVisibleWidget() == dialog
        and highlight.selected_text == selection, "Dismissing AI discarded the long selection")
    UIManager:close(returned)
    checkClear()
    repaint("long-close")
    return box, bounds
end

local function checkLongSubmenu(highlight)
    local called
    local action_count = 24
    local function key(i) return string.format("90_%03d_koassistant_ui_fixture", 100 + i) end
    for i = 1, action_count do
        local id = key(i)
        highlight._highlight_buttons[id] = function()
            return { id = id, text = "Test action " .. i, callback = function()
                called = id
                highlight:onClose()
            end }
        end
    end

    local panel = select_word()
    repaint("many-actions-panel")
    local selection = highlight.selected_text
    repaint("many-actions-ai", function() tapButton(panel:getButtonById("highlight_ai").dimen) end)
    local ai = checkSubmenu(panel, selection, "AI with many extra actions")
    local trigger = ai:getButtonById("highlight_more_ai").dimen
    repaint("many-actions-more", function() tapButton(trigger) end)
    local function page()
        local dialog = checkSubmenu(panel, selection, "Paginated More AI")
        assert(UIManager:isWidgetShown(ai) and dialog:getContentSize():notIntersectWith(ai:getContentSize()))
        checkNextTo(dialog:getContentSize(), trigger, "More AI page")
        checkTargets(dialog)
        local arrows = dialog.buttontable.buttons_layout[#dialog.buttons]
        assert(arrows[1].text == "‹" and arrows[2].text == "›", "Long list did not paginate")
        return dialog, arrows[1], arrows[2]
    end
    local first, previous, following = page()
    local first_label = first.buttons[1][1].text
    assert(not previous.enabled and following.enabled, "First page has incorrect navigation")
    repaint("many-actions-next", function() tapButton(following.dimen) end)
    local second
    second, previous = page()
    assert(second.buttons[1][1].text ~= first_label and previous.enabled)
    repaint("many-actions-previous", function() tapButton(previous.dimen) end)
    first = page()
    assert(first.buttons[1][1].text == first_label, "Previous did not recover the first page")

    local seen = {}
    for _ = 1, action_count + 10 do
        local current, _, next_page = page()
        for i = 1, #current.buttons - 1 do
            local id = current.buttons[i][1].id
            if id then seen[id] = true end
        end
        if not next_page.enabled then
            local last = assert(current:getButtonById(key(action_count)), "Last action is missing")
            repaint("many-actions-final", function() tapButton(last.dimen) end)
            assert(called == key(action_count), "Selecting a paginated action ran the wrong callback")
            checkClear()
            break
        end
        repaint("many-actions-next", function() tapButton(next_page.dimen) end)
    end
    for i = 1, action_count do
        local id = key(i)
        assert(seen[id], "Skipped paginated action " .. id)
        highlight._highlight_buttons[id] = nil
    end
end

local function checkLongActionLabels(highlight)
    local Bidi = require("ui/bidi")
    local called
    local targets = assert(io.open(output .. "/long-actions.tsv", "w"))
    targets:write("id\tfont\tvisible_lines\tfull_lines\tx\ty\tw\th\n")
    local stock = {}
    for id, factory in pairs(highlight._highlight_buttons) do
        if id:match("^90_%d+_koassistant_") and not id:match("_quick_define$") and not id:match("_explain$") then
            stock[id] = factory
            highlight._highlight_buttons[id] = nil
        end
    end
    local long_prefix = "Contrast this scene with the chapters before and after the conversation. " ..
        "Use the narrator’s account of the last meeting to build "
    local function open(labels, rtl)
        if rtl then Bidi.setup("ar") end
        for i, label in ipairs(labels) do
            local id = "90_10" .. i .. "_koassistant_long_label"
            highlight._highlight_buttons[id] = function()
                return { id = id, text = label, callback = function()
                    called = id
                    highlight:onClose()
                end }
            end
        end
        called = nil
        local panel = select_word()
        repaint("long-labels-panel")
        local selection = highlight.selected_text
        repaint("long-labels-ai", function() tapButton(panel:getButtonById("highlight_ai").dimen) end)
        local ai = checkSubmenu(panel, selection, "AI for long labels")
        local trigger = ai:getButtonById("highlight_more_ai").dimen
        repaint("long-labels-more", function() tapButton(trigger) end)
        local actions = checkSubmenu(panel, selection, "More AI with long labels")
        checkBounds(actions:getContentSize(), "More AI with long labels")
        checkNextTo(actions:getContentSize(), trigger, "More AI with long labels")
        return actions
    end
    local function cleanup(labels)
        for i in ipairs(labels) do highlight._highlight_buttons["90_10" .. i .. "_koassistant_long_label"] = nil end
        Bidi.setup("en")
        checkClear()
    end
    local function checkLabel(actions, label, index, overflow)
        local id = "90_10" .. index .. "_koassistant_long_label"
        local button = assert(actions:getButtonById(id), "Action missing from page: " .. id)
        local drawn = button.label_widget
        local hit = button.ges_events.TapSelectButton[1].range
        local visible = drawn.getVisLineCount and drawn:getVisLineCount() or 1
        local full = drawn.getAllLineCount and drawn:getAllLineCount() or 1
        targets:write(string.format("%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n",
            id, drawn.face.orig_size, math.min(visible, full), full, hit.x, hit.y, hit.w, hit.h))
        targets:flush()
        assert(full > 1, "The action name did not wrap")
        assert(overflow or visible >= full, "A distinctive part of the name is offscreen")
        assert(drawn.face.orig_size == 18, "The action name was rendered at a smaller font")
        assert(drawn.text == label, "The displayed label lost part of the action name")
        assert((drawn.line_with_ellipsis ~= nil) == (overflow == true), "Unexpected ellipsis in a long action")
        assert(drawn:getSize().h <= button.dimen.h, "Wrapped label extends past its touch target")
        checkTargets(actions)
        return button, id
    end

    local labels = { long_prefix .. "a timeline.", long_prefix .. "a map." }
    for i, label in ipairs(labels) do
        local actions = open(labels)
        screen:shot(output .. "/long-actions-en.png")
        local button, id = checkLabel(actions, label, i)
        local peer = assert(actions:getButtonById("90_10" .. (3 - i) .. "_koassistant_long_label"))
        assert(not button.dimen:intersectWith(peer.dimen), "Long action targets overlap")
        repaint("long-label-selected", function()
            tap(button.dimen.x + button.dimen.w - 3, button.dimen.y + button.dimen.h - 3)
        end)
        assert(called == id, "Tapping a wrapped action ran a different action")
        cleanup(labels)
    end
    for _, sample in ipairs{
        { label = ("詳しく比較して重要な場面を説明"):rep(3) .. "関係図", name = "cjk" },
        { label = "Handlungszusammenhangsverständniszusatzinformationenübersicht" ..
            "Figurenentwicklungsschlüsselentscheidungsvergleich", name = "de" },
        { label = "حلل هذا الحوار الطويل وقارن نبرة الشخصيات مع الفصول السابقة واحدة بعد الأخرى " ..
            "ثم اقترح عنوانا جديدا لهذا المقطع", name = "rtl", rtl = true },
    } do
        labels = { sample.label }
        local actions = open(labels, sample.rtl)
        local button, id = checkLabel(actions, sample.label, 1)
        if sample.rtl then assert(button.label_widget.alignment == "right", "RTL label is not right aligned") end
        screen:shot(output .. "/long-actions-" .. sample.name .. ".png")
        repaint("long-label-selected-" .. sample.name, function() tapButton(button.dimen) end)
        assert(called == id)
        cleanup(labels)
    end

    labels = { ("A custom instruction for this book. "):rep(40) .. "Distinct final clause." }
    local actions = open(labels)
    local button, id = checkLabel(actions, labels[1], 1, true)
    repaint("long-label-full", function() tapButton(button.dimen) end)
    local viewer = UIManager:getTopmostVisibleWidget()
    assert(viewer ~= actions and viewer.text == labels[1] and not called, "The full title was not shown before running")
    local inner = viewer.scroll_text_w.text_widget
    assert(inner:getAllLineCount() > inner:getVisLineCount(), "The full action title cannot be scrolled")
    screen:shot(output .. "/long-actions-full.png")
    local scrollbar = assert(viewer.scroll_text_w.v_scroll_bar.ges_events.TapScroll[1].range())
    repaint("long-label-scroll", function()
        tap(scrollbar.x + math.floor(scrollbar.w / 2), scrollbar.y + scrollbar.h - 1)
    end)
    local _, ending = inner:getVisibleHeightRatios()
    local lines = inner.vertical_string_list
    local suffix
    if inner._xtext then
        suffix = inner._xtext:getText(lines[#lines - 1].offset, lines[#lines].end_offset)
    else
        suffix = inner:_getLineText(lines[#lines - 1]) .. " " .. inner:_getLineText(lines[#lines])
    end
    assert(ending == 1 and suffix:find("Distinct final clause.", 1, true),
        "The suffix did not become visible after scrolling")
    screen:shot(output .. "/long-actions-full-end.png")
    local cancel = assert(viewer.button_table:getButtonById("close_full_action"))
    repaint("long-label-close", function() tapButton(cancel.dimen) end)
    assert(UIManager:getTopmostVisibleWidget() == actions and not called, "Closing the name should leave More AI open")
    repaint("long-label-full-again", function() tapButton(button.dimen) end)
    viewer = UIManager:getTopmostVisibleWidget()
    local run = assert(viewer.button_table:getButtonById("run_full_action"))
    repaint("long-label-full-run", function() tapButton(run.dimen) end)
    assert(called == id and not UIManager:isWidgetShown(viewer), "Run did not execute the displayed action")
    cleanup(labels)
    for id, factory in pairs(stock) do highlight._highlight_buttons[id] = factory end
    targets:close()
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

    if menu == "defaults" then
        local root = select_word()
        repaint("repeat-menu")
        local trigger = root:getButtonById("highlight_ai").dimen
        repaint("repeat-ai", function() tapButton(trigger) end)
        local child = checkSubmenu(root, highlight.selected_text, "Repeated AI submenu")
        local more = child:getButtonById("highlight_more_ai").dimen
        repaint("repeat-more-ai", function() tapButton(more) end)
        local extra = checkSubmenu(root, highlight.selected_text, "Repeated More AI submenu")
        repaint("repeat-close-root", function() UIManager:close(root) end)
        assert(not UIManager:isWidgetShown(child) and not UIManager:isWidgetShown(extra)
            and not root.highlight_submenu, "Closing the main panel left nested menus")
        checkClear()
    end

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
        local submenu = checkSubmenu(shown, selection, "AI submenu")
        local menu_box = submenu:getContentSize()
        checkBounds(menu_box, "AI menu")
        assert(menu_box.w < shown:getContentSize().w, "AI submenu is wider than the main bar")
        checkNextTo(menu_box, ai_box, "AI submenu")
        assert(menu_box:notIntersectWith(Geom.boundingBox(selection.sboxes)), "AI submenu covers selected text")
        screen:shot(output .. "/highlight-ai.png")
        checkTargets(submenu)
        assert(#submenu.buttons == #expected_labels + (menu == "defaults" and 1 or 0),
            "AI submenu includes a redundant navigation row")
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
            local extras = checkSubmenu(shown, selection, "More AI submenu")
            assert(UIManager:isWidgetShown(submenu)
                and extras:getContentSize():notIntersectWith(submenu:getContentSize()),
                "More AI covers or replaces its parent")
            checkNextTo(extras:getContentSize(), more_box, "More AI submenu")
            checkActionHit(extras.buttons[1][1], extras.buttontable.buttons_layout[1][1])
            repaint("more-ai-dismiss", function() tapButton(more_box) end)
            assert(UIManager:getTopmostVisibleWidget() == submenu and not UIManager:isWidgetShown(extras))
        end
        repaint("ai-dismiss", function() tapButton(ai_box) end)
        local returned = assert(highlight.highlight_dialog)
        assert(returned == shown and UIManager:getTopmostVisibleWidget() == shown and highlight.selected_text == selection,
            "Returning from the submenu discarded the selected word")
        if menu == "defaults" then
            local more = assert(returned.buttontable:getButtonById("highlight_more"))
            local more_box = more.dimen
            repaint("more-menu", function() tapButton(more_box) end)
            local tools = checkSubmenu(returned, selection, "More submenu")
            checkNextTo(tools:getContentSize(), more_box, "More submenu")
            checkActionHit(tools.buttons[1][1], tools.buttontable.buttons_layout[1][1])
            repaint("more-dismiss", function() tap(point.x, point.y) end)
            returned = assert(highlight.highlight_dialog)
            assert(returned == shown and UIManager:getTopmostVisibleWidget() == shown and highlight.selected_text == selection,
                "Dismissing More discarded the selected word")
        end
        repaint("ai-reopen", function() tapButton(ai_box) end)
        local pending = checkSubmenu(shown, selection, "Reopened AI submenu")
        UIManager:close(shown)
        assert(not UIManager:isWidgetShown(pending), "Closing the main panel stranded the AI submenu")
        checkClear()
        repaint("direct-close")
        checkTightAnchor()
        checkAnchorEdges(highlight)
        if menu == "defaults" then
            checkRightWord(highlight)
            checkLongSubmenu(highlight)
            checkLongActionLabels(highlight)
        end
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

local function checkOutsideCascade()
    local highlight = reader.highlight
    local root = select_word()
    repaint("cascade-open")
    repaint("cascade-ai", function() tapButton(root:getButtonById("highlight_ai").dimen) end)
    local ai = assert(UIManager:getTopmostVisibleWidget())
    repaint("cascade-more-ai", function() tapButton(ai:getButtonById("highlight_more_ai").dimen) end)
    local more = assert(UIManager:getTopmostVisibleWidget())
    local menu_bounds = { root:getContentSize(), ai:getContentSize(), more:getContentSize() }
    local outside
    for _, corner in ipairs({
        { x = 8, y = 8 },
        { x = screen:getWidth() - 9, y = 8 },
        { x = 8, y = screen:getHeight() - 9 },
        { x = screen:getWidth() - 9, y = screen:getHeight() - 9 },
    }) do
        local probe = Geom:new{ x = corner.x, y = corner.y, w = 1, h = 1 }
        local overlaps = false
        for _, bounds in ipairs(menu_bounds) do
            overlaps = overlaps or bounds:intersectWith(probe)
        end
        if not overlaps then
            outside = corner
            break
        end
    end
    assert(outside, "No common outside tap for the three menus")
    local selection = highlight.selected_text
    for i, current in ipairs({ more, ai, root }) do
        repaint("cascade-outside-" .. i, function() tap(outside.x, outside.y) end)
        assert(not UIManager:isWidgetShown(current), "Outside tap did not dismiss its menu level")
        if i < 3 then
            assert(UIManager:getTopmostVisibleWidget() == (i == 1 and ai or root)
                and highlight.selected_text == selection, "Outside tap skipped a surviving level")
        else
            checkClear()
        end
        screen:shot(output .. "/cascade-outside-" .. i .. ".png")
    end
end

local function checkRotatedCascade()
    local original_rotation, original_width = screen:getRotationMode(), screen:getWidth()
    local root = select_word()
    UIManager:forceRePaint()
    tapButton(root:getButtonById("highlight_ai").dimen)
    UIManager:forceRePaint()
    local ai = assert(UIManager:getTopmostVisibleWidget())
    tapButton(ai:getButtonById("highlight_more_ai").dimen)
    UIManager:forceRePaint()
    local more = assert(UIManager:getTopmostVisibleWidget())
    assert(more ~= ai and ai ~= root)
    UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
    UIManager:tickAfterNext(function()
        local ok, err = xpcall(function()
            assert(screen:getWidth() ~= original_width, "Selection cascade prevented viewport rotation")
            assert(not UIManager:isWidgetShown(root) and not UIManager:isWidgetShown(ai)
                and not UIManager:isWidgetShown(more), "Viewport change left a stale selection menu")
            checkClear()
            UIManager:forceRePaint()
            screen:shot(output .. "/highlight-after-live-rotation.png")
        end, debug.traceback)
        finish(ok, err)
    end)
end

local function waitForReader(ready, deadline)
    deadline = deadline or (time.now() + time.s(10))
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
        -- Fresh profiles can still display a timed startup notice between cycles.
        UIManager:tickAfterNext(function() waitForReader(step) end)
        return
    end
    local vocabulary_scenario = os.getenv("KINDLE_VOCABULARY_SCENARIO")
    local scenario = vocabulary_scenario or os.getenv("KINDLE_ASSISTANT_STREAM_SCENARIO")
        or os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO")
        or os.getenv("KINDLE_NOTES_SCENARIO") or os.getenv("KINDLE_LIBRARY_SCENARIO")
        or os.getenv("KINDLE_TRANSLATION_SCENARIO") or os.getenv("KINDLE_XRAY_SCENARIO")
        or os.getenv("KINDLE_PDF_SELECTION_SCENARIO") or os.getenv("KINDLE_EPUB_SELECTION_SCENARIO")
    if ok and scenario then
        local start = dofile(scenario)
        start(reader, point, output, finish)
    elseif ok and menu == "defaults" then
        ok, err = xpcall(function()
            checkOutsideCascade()
            checkRotatedCascade()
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
