return function(session)
    local UIManager = session.UIManager
    local tapButton = session.tapButton
    local output = session.output
    local Viewer = session.Viewer
    local screen = session.screen
    local checkMenu = session.checkMenu

    local BD = require("ui/bidi")
    local locale = require("gettext").current_lang
    BD.setup("ar")
    local mixed = ("مختصر مفيد — Mixed English, русский и مصدر 20٪.\n\n"):rep(15)
    local mirrored = Viewer:new{
        title = "Chat", text = mixed,
        configuration = { features = { response_language = "Arabic", render_markdown = true } },
        _plugin = {
            getCombinedLanguages = function() return { "English", "Arabic", "Russian" } end,
        },
    }
    UIManager:show(mirrored)
    UIManager:forceRePaint()
    screen:shot(output .. "/chat-mixed-rtl.png")
    local rtl_globe = mirrored._titlebar.left_button
    assert(rtl_globe.dimen.x > screen:getWidth() / 2)
    tapButton(rtl_globe)
    local rtl_menu = assert(mirrored._actions_menu)
    screen:shot(output .. "/chat-language-rtl.png")
    checkMenu("language-rtl", rtl_menu, rtl_globe, true)
    assert(rtl_menu:getButtonById("language_Arabic").text == "✓  Arabic")
    UIManager:close(mirrored)
    assert(not UIManager:isWidgetShown(rtl_menu))
    BD.setup(locale)
    UIManager:forceRePaint()
end
