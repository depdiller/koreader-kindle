local Button = require("ui/widget/button")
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
local expected_icons = { "hl.search", "hl.lighten", "hl.note", "hl.copy", "hl.translate", "hl.dict" }
local expected_labels = { "Quick Define", "Explain", "Ask AI… →" }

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

local function selectionSideMargin()
    return math.ceil(screen:getWidth() * 0.03)
end

local function checkBounds(box, label)
    assert(box.y >= 0 and box.w > 0 and box.h > 0 and box.y + box.h <= screen:getHeight(),
        label .. " is off screen: " .. tostring(box))
    local margin = selectionSideMargin()
    local right = screen:getWidth() - box.x - box.w
    assert(box.x >= margin and right >= margin,
        string.format("%s needs at least %d px on both sides (left %d, right %d)", label, margin, box.x, right))
end

local function checkNextTo(box, trigger, label)
    local dx = math.max(box.x - trigger.x - trigger.w, trigger.x - box.x - box.w, 0)
    local dy = math.max(box.y - trigger.y - trigger.h, trigger.y - box.y - box.h, 0)
    local gap = Size.padding.small + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    gap = gap + require("kindle_action_layout").frameClearance()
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
    checkBounds(box, filename)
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
    local root = parent:getContentSize()
    local separation = math.max(root.x - box.x - box.w, box.x - root.x - root.w,
        root.y - box.y - box.h, box.y - root.y - root.h)
    assert(separation >= require("kindle_action_layout").frameClearance(), name .. " merges with the main panel")
    return submenu
end

local function checkTightAnchor()
    local layout = require("kindle_action_layout")
    local padding = Size.padding.small
    local allowance = Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    local box = { w = 54, h = 47 }
    local clearance = layout.frameClearance()
    local parent = { x = 0, y = box.h + padding + math.max(10, clearance), w = 94, h = allowance + 45 }
    local trigger = { x = 18, y = parent.y + allowance + 1, w = 22, h = 25 }
    local viewport = { x = 0, y = 0, w = parent.w, h = parent.y + parent.h + padding + 3 }
    local position, overlap, attached = layout.anchor(box, trigger, { parents = { parent }, viewport = viewport })
    assert(attached and overlap == 0 and position.y + box.h < parent.y,
        "Popup lost its trigger when the normal gap above the parent was too wide")
    position, overlap, attached = layout.anchor(box, trigger, {
        parents = { parent }, viewport = viewport, frames = { parent },
    })
    assert(attached and overlap == 0 and position.y + box.h <= parent.y - clearance,
        ("A tight anchor must leave a %d px gap between frames (got %d, overlap %d)")
            :format(clearance, parent.y - position.y - box.h, overlap))
end

local function checkAnchoredBackdrop()
    local Blitbuffer = require("ffi/blitbuffer")
    local ButtonDialog = require("ui/widget/buttondialog")
    local Widget = require("ui/widget/widget")
    local layout = require("kindle_action_layout")
    local frame = Geom:new{ x = 20, y = 20, w = 100, h = 75 }
    local parent = Widget:new{
        paintTo = function(_, bb)
            bb:fill(Blitbuffer.COLOR_BLACK)
        end,
    }
    local menu = ButtonDialog:new{ buttons = { { { text = "Dismiss" } } }, width = frame.w + 10 }
    layout.attach(menu, frame, { frames = { frame }, viewport = frame })
    assert(menu.covers_fullscreen, "An impossible anchor must use a separate surface")
    UIManager:show(parent)
    UIManager:forceRePaint()
    local function corner()
        return screen.bb:getPixel(0, 0):getColor8().a
    end
    local before = corner()
    repaint("anchor-backdrop-open", function() UIManager:show(menu) end)
    assert(corner() ~= before and UIManager:isWidgetShown(parent), "The menu did not cover existing frames")
    repaint("anchor-backdrop-close", function() tap(1, 1) end)
    assert(not UIManager:isWidgetShown(menu) and corner() == before, "Closing the menu did not restore its owner")
    UIManager:close(parent)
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
        local margin = selectionSideMargin()
        if name == "left" then
            assert(main.x == margin, "Selection near the left should use the left margin")
        elseif name == "right" then
            assert(w - main.x - main.w == margin, "Selection near the right should use the right margin")
        end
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
        repaint(name .. "-dismiss", function() tapButton(ai) end, true)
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

local function checkReselection()
    local highlight = reader.highlight
    local old = select_word()
    repaint("new-selection-from-menu-start")
    local w, h = screen:getWidth(), screen:getHeight()
    local outside = old:getContentSize()
    local candidate
    for _, band in ipairs({
        { math.floor(h * 0.65), h - 40, math.floor(w * 0.75), w - 12 },
        { math.floor(h * 0.65), h - 40, 12, math.floor(w * 0.25) },
        { 12, math.floor(h * 0.25), math.floor(w * 0.75), w - 12 },
    }) do
        for y = band[1], band[2], 8 do
            for x = band[3], band[4], 8 do
                local probe = Geom:new{ x = x, y = y }
                if probe:notIntersectWith(outside) then
                    local page = reader.view:screenToPageTransform(probe)
                    local word = page and reader.document:getWordFromPosition(page, true)
                    local b = word and word.sbox
                    if b and word.word ~= "Reader" and x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then
                        candidate = probe
                        break
                    end
                end
            end
            if candidate then break end
        end
        if candidate then break end
    end
    assert(candidate, "Fixture has no off-center word outside the selection menu")
    repaint("new-selection-from-menu", function()
        gesture("hold", candidate)
        gesture("hold_release", candidate)
    end)
    local replacement = assert(highlight.highlight_dialog)
    local selection = assert(highlight.selected_text)
    assert(replacement ~= old and not UIManager:isWidgetShown(old) and selection.text ~= "Reader",
        "Holding an off-center word left the old selection open")
    local box = measureSelection(selection, replacement, "highlight-reselection")
    assert(coveredSelection(box, selection.sboxes) == 0, "The replacement menu hides the new word")
    checkActionHit(replacement.buttons[1][1], replacement.buttontable.buttons_layout[1][1])
    UIManager:close(replacement)
    checkClear()
end

local function checkDictionaryBypass()
    local assistant = assert(reader.koassistant)
    local settings = assistant.settings
    local before = settings:readSetting("features")
    local features = require("util").tableDeepCopy(before or {})
    features.dictionary_bypass_enabled = true
    features.dictionary_bypass_action = "quick_define"
    settings:saveSetting("features", features)
    assistant:syncDictionaryBypass()
    local network = require("ui/network/manager")
    local run = network.runWhenOnline
    local dictionary = reader.dictionary
    local lookup = dictionary.stardictLookup
    local attempts, lookups = 0, {}
    network.runWhenOnline = function() attempts = attempts + 1 end
    dictionary.stardictLookup = function(_, word) lookups[#lookups + 1] = word end
    local ok, err = pcall(function()
        local panel = select_word()
        repaint("dictionary-bypass-panel")
        local button = assert(panel:getButtonById("lookup_book_selection"))
        repaint("dictionary-explicit-lookup", function() tapButton(button.dimen) end)
        assert(attempts == 0 and lookups[1] == "Reader" and not UIManager:isWidgetShown(panel),
            "Dictionary opened AI instead of the local lookup")
        reader.highlight:clear()

        reader:handleEvent(Event:new("LookupWord", "nested"))
        assert(attempts == 0 and lookups[2] == "nested", "A lookup outside the book opened AI")

        gesture("hold", point)
        reader.highlight:lookupDictWord()
        assert(attempts == 1 and #lookups == 2, "The book word gesture did not use the configured AI action")
        checkClear()
        assert(not next(reader.view.highlight.temp), "Dictionary bypass left painted highlights")
    end)
    dictionary.stardictLookup = lookup
    network.runWhenOnline = run
    settings:saveSetting("features", before)
    assistant:syncDictionaryBypass()
    assert(ok, err)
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
    if menu == "four-actions" then
        assert(coveredSelection(menu_box, selection.sboxes) == 0,
            "The three short AI actions fit without covering the long selection")
    end
    local edge = menu_box:copy()
    local margin = selectionSideMargin()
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
    local trigger = panel:getButtonById("highlight_ai").dimen
    local function page()
        local dialog = checkSubmenu(panel, selection, "Paginated AI")
        checkNextTo(dialog:getContentSize(), trigger, "AI page")
        checkTargets(dialog)
        local arrows = dialog.buttontable.buttons_layout[#dialog.buttons]
        assert(arrows[1].icon == "chevron.left" and arrows[2].icon == "chevron.right", "Long list did not paginate")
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
        if id == "koassistant_dialog" or id:match("^90_%d+_koassistant_") then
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
        if #labels == 1 then
            highlight._highlight_buttons["90_999_koassistant_label_spacer"] = function()
                return { text = "Other AI action", callback = function() end }
            end
        end
        called = nil
        local panel = select_word()
        repaint("long-labels-panel")
        local selection = highlight.selected_text
        local trigger = panel:getButtonById("highlight_ai").dimen
        repaint("long-labels-ai", function() tapButton(trigger) end)
        local actions = checkSubmenu(panel, selection, "AI with long labels")
        checkBounds(actions:getContentSize(), "AI with long labels")
        checkNextTo(actions:getContentSize(), trigger, "AI with long labels")
        return actions
    end
    local function cleanup(labels)
        for i in ipairs(labels) do highlight._highlight_buttons["90_10" .. i .. "_koassistant_long_label"] = nil end
        highlight._highlight_buttons["90_999_koassistant_label_spacer"] = nil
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
    checkBounds(viewer:getContentSize(), "Full action name")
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
    assert(UIManager:getTopmostVisibleWidget() == actions and not called, "Closing the name should leave the action list open")
    repaint("long-label-full-again", function() tapButton(button.dimen) end)
    viewer = UIManager:getTopmostVisibleWidget()
    local run = assert(viewer.button_table:getButtonById("run_full_action"))
    repaint("long-label-full-run", function() tapButton(run.dimen) end)
    assert(called == id and not UIManager:isWidgetShown(viewer), "Run did not execute the displayed action")
    cleanup(labels)
    for id, factory in pairs(stock) do highlight._highlight_buttons[id] = factory end
    targets:close()
end

local function checkScrollingSelectionPanel(highlight)
    local wide_id = "07_test_scroll_name"
    highlight:addToHighlightDialog(wide_id, function()
        return { id = wide_id, text = ("A long name for a plugin action. "):rep(30), callback = function() end }
    end)
    local ids, called = {}, nil
    for i = 1, 60 do
        local id = string.format("zz_test_scroll_%03d", i)
        ids[i] = id
        highlight:addToHighlightDialog(id, function()
            return { id = id, text = "Plugin action " .. i, callback = function()
                called = id
                highlight:onClose()
            end }
        end)
    end
    highlight.selected_text = {
        text = "Reader",
        sboxes = { Geom:new{ x = screen:getWidth() - 61, y = 10, w = 54, h = 27 } },
    }
    repaint("scrolling-panel", function() highlight:onShowHighlightMenu() end)
    local panel = assert(highlight.highlight_dialog)
    local crop = assert(panel.cropping_widget, "The selection panel should scroll")
    checkBounds(panel:getContentSize(), "Scrolling selection panel")

    repaint("scrolling-panel-end", function() crop:scrollToRatio(nil, 1) end)
    local last = assert(panel:getButtonById(ids[#ids]))
    repaint("scrolling-panel-tap", function() tapButton(last.dimen) end)
    assert(called == ids[#ids], "The last plugin action did not run after scrolling")
    checkClear()

    highlight._highlight_buttons[wide_id] = nil
    for _, id in ipairs(ids) do highlight._highlight_buttons[id] = nil end
end

local function checkSavedHighlight()
    local highlight = reader.highlight
    local dialog = select_word()
    local original_selection = highlight.selected_text
    local index = assert(highlight:saveHighlightFormatted(false))
    repaint("saved-highlight", function() UIManager:close(dialog) end)
    repaint("saved-highlight-editor", function() highlight:showHighlightDialog(index) end)
    local editor = UIManager:getTopmostVisibleWidget()
    assert(editor.name == "edit_highlight_dialog", "Saved highlight did not open its editor")
    local more = editor.buttontable.buttons_layout[1][6]
    assert(more.text == "…")
    repaint("saved-highlight-actions", function() tapButton(more.dimen) end)
    local actions = assert(highlight.highlight_dialog)
    local selection = highlight.selected_text
    local ai = assert(actions:getButtonById("highlight_ai"))
    local extend = assert(actions:getButtonById("extend_book_selection"))
    local geometry = assert(io.open(output .. "/saved-highlight-buttons.tsv", "w"))
    geometry:write("action\tx\ty\tw\th\n")
    checkTargets(actions, geometry)
    geometry:close()
    checkBounds(actions:getContentSize(), "Saved highlight actions")
    screen:shot(output .. "/saved-highlight.png")

    assert(ai.dimen.y == extend.dimen.y and math.abs(ai.dimen.w - extend.dimen.w) <= 1,
        "Extend and AI have unequal touch areas")
    local first, second = unpack(actions.buttons[#actions.buttons])
    assert(first.id == "extend_book_selection" and second.id == "highlight_ai" and not first.no_vertical_sep,
        "The text commands need a visible divider")
    local icons = actions.buttontable.buttons_layout[1]
    assert(#icons == #expected_icons and icons[1].dimen.x == extend.dimen.x
        and icons[#icons].dimen.x + icons[#icons].dimen.w == ai.dimen.x + ai.dimen.w,
        "The icon and label rows do not span the same width")
    for index, icon in ipairs(expected_icons) do
        assert(icons[index].icon == icon, "Saved highlight actions are out of order")
    end

    repaint("saved-highlight-ai", function() tapButton(ai.dimen) end)
    local child = checkSubmenu(actions, selection, "Saved highlight AI submenu")
    local child_box = measureSelection(original_selection, child, "saved-highlight-ai", ai.dimen)
    checkNextTo(child_box, ai.dimen, "Saved highlight AI submenu")
    local parent_box = actions:getContentSize()
    local margin = Size.padding.small + require("kindle_action_layout").frameClearance()
    if parent_box.y + parent_box.h + child_box.h + margin <= screen:getHeight() then
        assert(child_box.y >= parent_box.y + parent_box.h, "The AI submenu should open below with space")
    end
    repaint("saved-highlight-ai-close", function() tapButton(extend.dimen) end)
    assert(not UIManager:isWidgetShown(child) and UIManager:getTopmostVisibleWidget() == actions)
    repaint("saved-highlight-extend", function() tapButton(extend.dimen) end)
    assert(highlight.select_mode and highlight.highlight_idx == index and not UIManager:isWidgetShown(actions))
    repaint("saved-highlight-delete", function()
        highlight.select_mode = false
        highlight:deleteHighlight(index)
    end)
    checkClear()
end

local function run_cycle()
    local highlight = reader.highlight
    if cycle == 1 then
        UIManager:forceRePaint()
        screen:shot(output .. "/highlight-reader-before.png")
    end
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
        local gap = math.max(box.y - selection_bounds.y - selection_bounds.h,
            selection_bounds.y - box.y - box.h)
        assert(gap >= 0 and gap <= Size.padding.small,
            ("Highlight menu is detached from the selected word: %d px"):format(gap))
    end
    tap(point.x, point.y)
    repaint("close")
    assert(not UIManager:isWidgetShown(dialog) and not highlight._popup_visible)
    checkClear()
    if cycle == 1 then
        screen:shot(output .. "/highlight-reader-after.png")
    end

    if menu == "defaults" then
        local root = select_word()
        repaint("repeat-menu")
        local trigger = root:getButtonById("highlight_ai").dimen
        repaint("repeat-ai", function() tapButton(trigger) end)
        local child = checkSubmenu(root, highlight.selected_text, "Repeated AI submenu")
        repaint("repeat-close-root", function() UIManager:close(root) end)
        assert(not UIManager:isWidgetShown(child)
            and not root.highlight_submenu, "Closing the main panel left the AI menu")
        checkClear()
    end

    if cycle == 1 then
        local long_box, long_bounds = checkLongSelection()
        local icons = {}
        for _, row in ipairs(dialog.buttons) do
            for _, action in ipairs(row) do
                if action.icon and action.id ~= "highlight_ai" then icons[#icons + 1] = action.icon end
            end
        end
        assert(table.concat(icons, ",") == table.concat(expected_icons, ","), "Book actions are out of order")
        if math.max(long_bounds.y, screen:getHeight() - long_bounds.y - long_bounds.h)
                >= long_box.h + 2 * Size.padding.small then
            assert(long_box:notIntersectWith(long_bounds), "Menu obscures the long selection despite available space")
        end

        local shown = select_word()
        repaint("commands")
        local buttons_geometry = assert(io.open(output .. "/highlight-buttons.tsv", "w"))
        buttons_geometry:write("action\tx\ty\tw\th\n")
        checkTargets(shown, buttons_geometry)
        buttons_geometry:close()
        for i, row in ipairs(shown.buttons) do
            for j, spec in ipairs(row) do
                if spec.icon and spec.icon:match("^hl%.") then
                    local button = shown.buttontable.buttons_layout[i][j]
                    local icon = button.label_widget:getSize()
                    assert(icon.w == Button.icon_width and icon.h == Button.icon_height,
                        "Book action differs from the native icon size: " .. spec.icon)
                    if row[j + 1] and (row[j + 1].icon or row[j + 1].id == "highlight_ai") then
                        assert(spec.no_vertical_sep, "A compact toolbar control has a visible divider")
                    end
                end
            end
        end
        local grid = shown.buttontable.buttons_layout
        local first_icon_row = 1
        while not grid[first_icon_row][1].icon do first_icon_row = first_icon_row + 1 end
        local first = grid[first_icon_row][1].dimen
        for row, buttons in ipairs(grid) do
            for index, button in ipairs(buttons) do
                if button.icon then
                    local cell = button.dimen
                    assert(math.abs(cell.w - first.w) <= 1 and cell.h == first.h
                        and cell.x == grid[first_icon_row][index].dimen.x, "Selection icons do not share the same grid")
                    assert(button.label_widget.file == DataStorage:getDataDir() .. "/icons/" .. button.icon .. ".svg",
                        "Missing custom icon file " .. button.icon)
                    checkActionHit(shown.buttons[row][index], button)
                end
            end
        end
        local selection = highlight.selected_text
        local ai = assert(shown.buttontable:getButtonById("highlight_ai"))
        local ai_box = ai.dimen
        assert(ai.icon == "hl.ai" and ai_box.w <= shown:getContentSize().w,
            "The AI trigger should use the toolbar stroke and fit its icon slot")
        if menu == "defaults" then
            assert(type(highlight._highlight_buttons["12_generate_qr_code"]) == "function",
                "The full profile should load QR Clipboard to exercise the selection toolbar")
        end
        assert(#grid == 1 and #grid[1] == #expected_icons + 1 and ai_box.y == first.y
            and ai_box.h == first.h and ai_box.w == first.w,
            "The toolbar should show only the six book actions and AI in one row")
        assert(grid[1][#grid[1] - 1].icon == "hl.dict" and grid[1][#grid[1]] == ai,
            "Dictionary should sit immediately left of AI")
        repaint("ai-menu", function() tapButton(ai_box) end)
        local submenu = checkSubmenu(shown, selection, "AI submenu")
        local menu_box = submenu:getContentSize()
        checkBounds(menu_box, "AI menu")
        assert(menu_box.w < shown:getContentSize().w, "AI submenu is wider than the main bar")
        checkNextTo(menu_box, ai_box, "AI submenu")
        assert(menu_box:notIntersectWith(Geom.boundingBox(selection.sboxes)), "AI submenu covers selected text")
        screen:shot(output .. "/highlight-ai.png")
        checkTargets(submenu)
        local next_label = 1
        for row, actions in ipairs(submenu.buttons) do
            for column, spec in ipairs(actions) do
                if expected_labels[next_label] and spec.text == expected_labels[next_label] then
                    checkActionHit(spec, submenu.buttontable.buttons_layout[row][column])
                    next_label = next_label + 1
                end
            end
        end
        assert(next_label > 1, "The AI menu omitted or reordered the standard actions")
        assert(not submenu:getButtonById("highlight_more_ai") and not shown:getButtonById("highlight_more")
            and not shown:getButtonById("extend_book_selection"), "Obsolete menus or Select survived")
        repaint("ai-dismiss", function() tapButton(ai_box) end)
        assert(highlight.highlight_dialog == shown and UIManager:getTopmostVisibleWidget() == shown
            and highlight.selected_text == selection, "Tap on the parent should return to selection actions")
        repaint("ai-reopen", function() tapButton(ai_box) end)
        local pending = checkSubmenu(shown, selection, "Reopened AI submenu")
        UIManager:close(shown)
        assert(not UIManager:isWidgetShown(pending), "Closing the main panel stranded the AI submenu")
        checkClear()
        repaint("direct-close")
        checkSavedHighlight()
        checkTightAnchor()
        checkAnchoredBackdrop()
        checkAnchorEdges(highlight)
        if menu == "defaults" then
            checkRightWord(highlight)
            checkLongSubmenu(highlight)
            checkLongActionLabels(highlight)
            checkScrollingSelectionPanel(highlight)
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
    local menu_bounds = { root:getContentSize(), ai:getContentSize() }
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
    assert(outside, "No common outside tap for the selection and AI panels")
    repaint("cascade-outside", function() tap(outside.x, outside.y) end, true)
    assert(not UIManager:isWidgetShown(ai) and not UIManager:isWidgetShown(root),
        "An outside tap left the selection actions visible")
    checkClear()
    screen:shot(output .. "/cascade-outside.png")
end

local function checkToolbarDispatch()
    local highlight = reader.highlight
    local expected = {
        { "hl.search", "onHighlightSearch" },
        { "hl.lighten", "saveHighlightFormatted", true },
        { "hl.note", "addNote" },
        { "hl.copy", "clipboard" },
        { "hl.translate", "translate" },
        { "hl.dict", "lookupDict" },
    }
    local calls, restore = {}, {}
    local function replace(object, key, callback)
        local original = rawget(object, key)
        object[key] = callback
        restore[#restore + 1] = function() object[key] = original end
    end
    for _, action in ipairs(expected) do
        local command = action[2]
        if command ~= "clipboard" then
            replace(highlight, command, function(self, parameter)
                assert(self == highlight)
                calls[#calls + 1] = {command, self.selected_text.text, parameter}
            end)
        end
    end
    replace(Device, "hasClipboard", function() return true end)
    replace(Device.input, "setClipboardText", function(text)
        calls[#calls + 1] = {"clipboard", text}
    end)
    local log = assert(io.open(output .. "/highlight-dispatch.tsv", "w"))
    log:write("action\tcommand\tpayload\tparameter\n")
    local ok, err = xpcall(function()
        for i, action in ipairs(expected) do
            local dialog = select_word()
            UIManager:forceRePaint()
            local button = assert(dialog.buttontable.buttons_layout[1][i])
            assert(button.icon == action[1])
            tapButton(button.dimen)
            local received = assert(calls[i], "Toolbar did not invoke " .. action[2])
            assert(#calls == i and received[1] == action[2] and received[2] == "Reader" and received[3] == action[3],
                "Toolbar dispatched the wrong selection or parameters for " .. action[1])
            log:write(table.concat({action[1], received[1], received[2], tostring(received[3])}, "\t") .. "\n")
            if UIManager:isWidgetShown(dialog) then UIManager:close(dialog) end
            highlight:clear()
            checkClear()
        end
        local dialog = select_word()
        UIManager:forceRePaint()
        local trigger = dialog:getButtonById("highlight_ai").dimen
        local selection = highlight.selected_text
        tapButton(trigger)
        local child = checkSubmenu(dialog, selection, "Toolbar AI dispatch")
        assert(child.buttons[1][1].text == expected_labels[1])
        log:write("hl.ai\tmenu\t" .. selection.text .. "\tnil\n")
        UIManager:close(dialog)
        checkClear()
    end, debug.traceback)
    log:close()
    for _, reset in ipairs(restore) do reset() end
    assert(ok, err)
end

local function checkRotatedCascade()
    local original_rotation, original_width = screen:getRotationMode(), screen:getWidth()
    local root = select_word()
    UIManager:forceRePaint()
    tapButton(root:getButtonById("highlight_ai").dimen)
    UIManager:forceRePaint()
    local ai = assert(UIManager:getTopmostVisibleWidget())
    UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
    UIManager:tickAfterNext(function()
        local ok, err = xpcall(function()
            assert(screen:getWidth() ~= original_width, "Selection cascade prevented viewport rotation")
            assert(not UIManager:isWidgetShown(root) and not UIManager:isWidgetShown(ai), "Viewport change left a stale selection menu")
            checkClear()
            UIManager:forceRePaint()
            screen:shot(output .. "/highlight-after-live-rotation.png")
        end, debug.traceback)
        finish(ok, err)
    end)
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
        if cycle == 1 and menu == "defaults" then
            checkDictionaryBypass()
            checkReselection()
        end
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
            checkOutsideCascade()
            checkToolbarDispatch()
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
