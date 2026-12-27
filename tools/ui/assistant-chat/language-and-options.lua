return function(session)
    local UIManager = session.UIManager
    local tap = session.tap
    local tapButton = session.tapButton
    local output = session.output
    local Viewer = session.Viewer
    local screen = session.screen
    local checkAttached = session.checkAttached

    local mid_languages = require("koassistant_languages").getAllIds()
    local mid_viewer = Viewer:new{
        title = "Chat", text = "An answer with seven configured languages.",
        original_highlighted_text = ("A complete attached passage. "):rep(30),
        configuration = { features = {} },
        _plugin = {
            getCombinedLanguages = function()
                return { unpack(mid_languages, 1, 7) }
            end,
        },
    }
    UIManager:show(mid_viewer)
    UIManager:forceRePaint()
    local mid_globe = mid_viewer._titlebar.left_button
    tapButton(mid_globe)
    local mid_picker = assert(mid_viewer._actions_menu)
    local mid_more = assert(mid_picker:getButtonById("more_languages"))
    checkAttached("language-menu-mid-picker", mid_picker, mid_globe, nil, mid_viewer.frame.dimen)
    tapButton(mid_more)
    local mid_choices = assert(mid_viewer._actions_menu)
    screen:shot(output .. "/chat-language-mid.png")
    checkAttached("language-menu-mid", mid_choices, mid_more, mid_picker, mid_viewer.frame.dimen)
    assert(mid_choices:getContentSize():notIntersectWith(mid_picker:getContentSize()),
        "More languages covers the first language menu")
    assert(not mid_choices.cropping_widget and not mid_choices:getButtonById("language_auto"))
    tap(screen:getWidth() - 1, 0)
    tap(screen:getWidth() - 1, 0)
    tapButton(mid_viewer.button_table:getButtonById("chat_actions"))
    tapButton(mid_viewer._actions_menu:getButtonById("request_options"))
    local request_options = UIManager:getTopmostVisibleWidget()
    assert(request_options.title == "Request options")
    UIManager:close(mid_viewer)
    assert(not UIManager:isWidgetShown(request_options), "Closed Chat left Request options open")
end
