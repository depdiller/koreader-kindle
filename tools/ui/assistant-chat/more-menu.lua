return function(session, toolbar, history)
    local dbg = session.dbg
    local UIManager = session.UIManager
    local tap = session.tap
    local tapButton = session.tapButton
    local output = session.output
    local screen = session.screen
    local actions = session.actions
    local viewer = session.viewer
    local check = session.check
    local checkAttached = session.checkAttached
    local showMore = session.showMore
    local checkPositionAfterRecreation = session.checkPositionAfterRecreation

    local refresh = assert(io.open(output .. "/more-refresh.tsv", "w"))
    refresh:write("phase\tmode\tx\ty\tw\th\n")
    local function traceRefresh(phase, action)
        local original = dbg.v
        local count = 0
        function dbg:v(message, update, ...)
            if message == "triggering refresh" then
                local box = update.region
                assert(box.w < screen:getWidth() and box.h < screen:getHeight(),
                    "Opening or dismissing More requested a full-screen refresh")
                refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n",
                    phase, update.mode, box.x, box.y, box.w, box.h))
                count = count + 1
            end
            return original(self, message, update, ...)
        end
        local success, result = pcall(action)
        dbg.v = original
        assert(success, result)
        assert(count > 0, "No refresh for More " .. phase)
        return result
    end

    local more = traceRefresh("open", showMore)
    screen:shot(output .. "/chat-more.png")
    local labels = {
        { { "view_settings", "View settings…" }, { "request_options", "Request options…" } },
        { { "tag_chat", "Tags" }, { "pin_star", "Pin / Star" } },
        { { "export_chat", "Export" }, { "toggle_markdown", "View as plain text" } },
        { { "toggle_web_search", "Web Search · ON" }, { "toggle_highlight", "Hide Quote" } },
        { { "top", "Top" }, { "bottom", "Bottom" } },
    }
    for _, row in ipairs(labels) do
        for _, spec in ipairs(row) do
            local button = assert(more:getButtonById(spec[1]))
            assert(button.text == spec[2] and button.align == "center")
            check(spec[1], button)
        end
    end
    local menu_box = more.movable.dimen
    assert(menu_box.y + menu_box.h <= toolbar:getButtonById("chat_actions").dimen.y,
        "More covers its trigger")
    traceRefresh("close", function()
        tap(viewer.frame.dimen.x + 1, viewer.frame.dimen.y + 1)
    end)
    refresh:close()
    screen:shot(output .. "/chat-more-dismissed.png")
    assert(not viewer._actions_menu and UIManager:isWidgetShown(viewer))
    more = showMore()
    tapButton(more:getButtonById("toggle_web_search"))
    assert(viewer.session_web_search_override == false and viewer:captureState().session_web_search_override == false)
    more = showMore()
    local web_off = more:getButtonById("toggle_web_search")
    assert(web_off.text == "Web Search · OFF")
    check("web-off", web_off)
    local pin_star = more:getButtonById("pin_star")
    tapButton(pin_star)
    local pin_menu = assert(viewer._actions_menu)
    screen:shot(output .. "/chat-pin-menu.png")
    assert(pin_menu ~= more and UIManager:isWidgetShown(more), "Pin menu replaced the More panel")
    local parent_box = more:getContentSize()
    local pin_box = pin_menu:getContentSize()
    assert(pin_box.x + pin_box.w <= parent_box.x or pin_box.y + pin_box.h <= parent_box.y
        or parent_box.x + parent_box.w <= pin_box.x or parent_box.y + parent_box.h <= pin_box.y,
        "The short Pin menu hides the More panel")
    checkAttached("pin-menu", pin_menu, pin_star, more, viewer.frame.dimen)
    tap(viewer.frame.dimen.x + 1, viewer.frame.dimen.y + 1)
    assert(viewer._actions_menu == more and UIManager:isWidgetShown(more)
        and not UIManager:isWidgetShown(pin_menu), "An outside tap did not dismiss exactly one menu")
    tapButton(pin_star)
    pin_menu = assert(viewer._actions_menu)
    assert(pin_menu:getButtonById("pin").text == "Pin as Artifact")
    check("pin", pin_menu:getButtonById("pin"))
    check("star", pin_menu:getButtonById("star"))
    tapButton(pin_menu:getButtonById("pin"))
    local pinned = actions.pinned
    assert(pinned and not viewer._actions_menu)

    viewer.original_history = history
    viewer.configuration.features.export_content = "ask"
    more = showMore()
    local export = more:getButtonById("export_chat")
    tapButton(export)
    local export_menu = assert(viewer._actions_menu)
    assert(export_menu.title == "Export Content")
    checkAttached("export-menu", export_menu, export, more, viewer.frame.dimen)
    screen:shot(output .. "/chat-export-menu.png")
    tap(viewer.frame.dimen.x + 1, viewer.frame.dimen.y + 1)
    assert(viewer._actions_menu == more and not UIManager:isWidgetShown(export_menu))
    viewer.original_history = nil
    local view_settings = more:getButtonById("view_settings")
    tapButton(view_settings)
    local settings_menu = assert(viewer._actions_menu)
    assert(settings_menu.title == "View settings")
    checkAttached("view-settings-menu", settings_menu, view_settings, more, viewer.frame.dimen)
    screen:shot(output .. "/chat-view-settings-menu.png")
    UIManager:close(settings_menu)
    assert(viewer._actions_menu == more)
    tapButton(more:getButtonById("toggle_highlight"))
    assert(viewer.hide_highlighted_text == true)
    UIManager:close(UIManager:getTopmostVisibleWidget())
    more = showMore()
    assert(more:getButtonById("toggle_highlight").text == "Show Quote")
    tapButton(more:getButtonById("bottom"))
    checkPositionAfterRecreation()
    more = showMore()
    tapButton(more:getButtonById("top"))
    assert(viewer.scroll_text_w.v_scroll_bar.low == 0)
    more = showMore()
    local markdown = viewer.render_markdown
    tapButton(more:getButtonById("toggle_markdown"))
    assert(viewer.render_markdown ~= markdown)
    more = showMore()
    tapButton(more:getButtonById("bottom"))
    checkPositionAfterRecreation()

end
