local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

return function(session)
    local reader, output, baseline, minimum = session.reader, session.output, session.baseline, session.minimum
    local rare_baseline, original, open = session.rare_baseline, session.original, session.open
    local stage, checkDock, findButton = session.stage, session.checkDock, session.findButton
    local openMenu = session.openMenu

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
    return viewer
end
