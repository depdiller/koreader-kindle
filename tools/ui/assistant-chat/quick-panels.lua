return function(session, assistant)
    local Device = session.Device
    local UIManager = session.UIManager
    local tap = session.tap
    local tapButton = session.tapButton
    local output = session.output
    local screen = session.screen
    local swipeUp = session.swipeUp
    local geometry = session.geometry
    local check = session.check
    local checkTitleMenu = session.checkTitleMenu
    local checkAttached = session.checkAttached

    local panel_height = math.ceil(8.5 * (Device.display_dpi or screen:getDPI()) / 25.4)
    for _, spec in ipairs{
        { "Quick Settings", "quick-settings", assistant.onKOAssistantAISettings },
        { "Quick Actions", "quick-actions", assistant.onKOAssistantQuickActions },
    } do
        spec[3](assistant)
        UIManager:forceRePaint()
        local dialog = UIManager:getTopmostVisibleWidget()
        local box = dialog.movable.dimen
        local scrollbar = dialog.cropping_widget and dialog.cropping_widget:getScrollbarWidth() or 0
        local max_width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.9) + scrollbar
        assert(dialog.title == spec[1] and box.w <= max_width, "Unexpected size or title for " .. spec[1])
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight())
        local found_pair = false
        local found_bypass_pair = false
        local viewport = dialog.cropping_widget and dialog.cropping_widget.dimen or box
        for _, row in ipairs(dialog.buttontable.buttons_layout) do
            local first = row[1].dimen
            found_pair = found_pair or #row == 2
            found_bypass_pair = found_bypass_pair or (#row == 2
                and row[1].text == "Skip highlight menu: OFF" and row[2].text == "AI word lookup: OFF")
            for _, button in ipairs(row) do
                assert(button.align == "center" and not button.did_truncation_tweaks,
                    "Unexpected button style: " .. button.text)
                if first.y >= viewport.y and first.y + first.h <= viewport.y + viewport.h then
                    check(spec[2] .. "-" .. button.text, button, panel_height)
                end
            end
        end
        assert(found_pair, "No two-column rows in " .. spec[1])
        assert(spec[2] ~= "quick-settings" or found_bypass_pair, "Quick Settings bypass labels do not share a row")
        geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", spec[2], box.x, box.y, box.w, box.h))
        screen:shot(output .. "/" .. spec[2] .. ".png")
        if spec[2] == "quick-settings" then
            local ai_lookup = assert(dialog.buttontable:getButtonById("dictionary_language"))
            assert(ai_lookup.text:match("^AI lookup: "), "Quick Settings did not identify the AI lookup language")
            local provider = assert(dialog.buttontable:getButtonById("provider"))
            tapButton(provider)
            local choices = assert(dialog._assistant_submenu)
            checkAttached("quick-settings-provider", choices, provider, dialog)
            for _, row in ipairs(choices.buttons) do
                for _, option in ipairs(row) do assert(option.text ~= "Close" and option.text ~= "Back") end
            end
            screen:shot(output .. "/quick-settings-provider.png")
            tap(screen:getWidth() - 1, 0)
            assert(UIManager:isWidgetShown(dialog) and not dialog._assistant_submenu)
        end
        if dialog.cropping_widget then
            local crop = dialog.cropping_widget
            local original_y = crop:getScrolledOffset().y
            swipeUp(viewport)
            assert(crop:getScrolledOffset().y > original_y, "Swipe did not scroll " .. spec[1])
            screen:shot(output .. "/" .. spec[2] .. "-swiped.png")
        end
        local gear = assert(dialog.title_bar.left_button)
        tapButton(gear)
        local child = assert(dialog._assistant_submenu)
        assert(UIManager:isWidgetShown(dialog))
        checkTitleMenu(spec[2] .. "-gear", child, dialog.title_bar, screen:getHeight())
        screen:shot(output .. "/" .. spec[2] .. "-gear.png")
        UIManager:close(dialog)
        assert(not UIManager:isWidgetShown(dialog) and not UIManager:isWidgetShown(child))
    end
end
