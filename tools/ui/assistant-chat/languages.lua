return function(session)
    local UIManager = session.UIManager
    local tap = session.tap
    local tapButton = session.tapButton
    local output = session.output
    local Viewer = session.Viewer
    local screen = session.screen
    local swipeUp = session.swipeUp
    local check = session.check
    local checkMenu = session.checkMenu
    local checkAttached = session.checkAttached

    local configured = require("koassistant_languages").getAllIds()
    local last = configured[#configured]
    local many_languages = Viewer:new{
        title = "Chat", text = "An answer with many configured languages.",
        configuration = { features = { response_language = last } },
        _plugin = { getCombinedLanguages = function() return configured end },
    }
    UIManager:show(many_languages)
    UIManager:forceRePaint()
    local many_globe = many_languages._titlebar.left_button
    tapButton(many_globe)
    local picker = assert(many_languages._actions_menu)
    screen:shot(output .. "/chat-language-many.png")
    checkMenu("language-menu-many", picker, many_globe, true)
    local checked = picker:getButtonById("language_" .. last)
    assert(checked.text == "✓  " .. last and not picker.cropping_widget)
    check("configured-language-selected", checked)
    local browse = picker:getButtonById("more_languages")
    check("more-languages", browse)
    tapButton(browse)
    local all_languages = assert(many_languages._actions_menu)
    local crop = assert(all_languages.cropping_widget)
    assert(not all_languages.item_table and UIManager:isWidgetShown(picker))
    checkAttached("language-menu-all", all_languages, browse, picker)
    screen:shot(output .. "/chat-language-all.png")
    tap(screen:getWidth() - 1, 0)
    assert(many_languages._actions_menu == picker and not UIManager:isWidgetShown(all_languages))
    tapButton(browse)
    all_languages = assert(many_languages._actions_menu)
    crop = assert(all_languages.cropping_widget)
    local viewport = crop.dimen
    local other = configured[#configured - 1]
    local target = all_languages:getButtonById("language_" .. other)
    for _ = 1, #configured do
        if target.dimen.y >= viewport.y and target.dimen.y + target.dimen.h <= viewport.y + viewport.h then break end
        local before_y = crop:getScrolledOffset().y
        swipeUp(viewport)
        assert(crop:getScrolledOffset().y > before_y, "Last configured language is out of swipe reach")
    end
    assert(target.dimen.y >= viewport.y and target.dimen.y + target.dimen.h <= viewport.y + viewport.h)
    screen:shot(output .. "/chat-language-all-swiped.png")
    tapButton(target)
    assert(not UIManager:isWidgetShown(all_languages) and not UIManager:isWidgetShown(picker))
    local confirmation = UIManager:getTopmostVisibleWidget()
    assert(confirmation.ok_text == "Use")
    confirmation.ok_callback()
    UIManager:close(confirmation)
    assert(many_languages.configuration.features.response_language == other)
    UIManager:close(many_languages)
end
