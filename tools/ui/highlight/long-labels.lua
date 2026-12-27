local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local screen = Device.screen

return function(controls)
    local output, repaint, tap, tapButton = controls.output, controls.repaint, controls.tap, controls.tapButton
    local select_word, checkBounds, checkNextTo = controls.select_word, controls.checkBounds, controls.checkNextTo
    local checkClear, checkTargets, checkSubmenu = controls.checkClear, controls.checkTargets, controls.checkSubmenu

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

    local highlight = controls.reader.highlight
    checkLongActionLabels(highlight)
    checkScrollingSelectionPanel(highlight)
end
