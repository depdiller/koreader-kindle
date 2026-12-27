return function(session, assistant, passage)
    local UIManager = session.UIManager
    local tap = session.tap
    local tapButton = session.tapButton
    local reader = session.reader
    local output = session.output
    local screen = session.screen
    local checkTitleMenu = session.checkTitleMenu

    local Dialogs = require("koassistant_dialogs")
    local compose_config = {
        features = {
            _focused_composer = true,
            _compose_nearby_text = "Neighbouring text.",
        },
    }
    local compose = Dialogs.showChatGPTDialog(reader, passage, compose_config, nil, assistant)
    UIManager:forceRePaint()
    assert(compose.title == "Ask AI…" and compose:isKeyboardVisible())
    assert(compose:getInputText() == "")
    local compose_send = compose.button_table:getButtonById("send")
    assert(compose_send.text_font_bold and not compose.button_table:getButtonById("attached_passage").text_font_bold)
    screen:shot(output .. "/chat-composer-empty.png")
    tapButton(compose_send)
    local empty_question_notice = UIManager:getTopmostVisibleWidget()
    assert(empty_question_notice.text == "Type a question first."
        and UIManager:isWidgetShown(compose) and compose:isKeyboardVisible())
    screen:shot(output .. "/chat-composer-empty-send.png")
    UIManager:close(empty_question_notice)
    compose:setInputText("Draft kept on return.", true)
    tapButton(compose.button_table:getButtonById("attached_passage"))
    local options = UIManager:getTopmostVisibleWidget()
    assert(options.text:find("Last selected words.", 1, true))
    tapButton(options.button_table:getButtonById("nearby_text"))
    tapButton(options.button_table:getButtonById("apply"))
    assert(compose_config.features._compose_include_nearby == true)
    assert(compose:isKeyboardVisible() and compose:getInputText() == "Draft kept on return.")
    UIManager:close(compose)

    local input_actions = Dialogs.showChatGPTDialog(reader, passage, { features = {} }, nil, assistant)
    UIManager:forceRePaint()
    local keyboard_visible = input_actions:isKeyboardVisible()
    local input_gear = assert(input_actions.title_bar.left_button)
    tapButton(input_gear)
    local menu = assert(input_actions._assistant_submenu)
    local keyboard_height = keyboard_visible and input_actions._input_widget:getKeyboardDimen().h or 0
    checkTitleMenu("input-gear", menu, input_actions.title_bar, screen:getHeight() - keyboard_height)
    screen:shot(output .. "/input-gear.png")
    tap(screen:getWidth() - 1, 0)
    assert(UIManager:isWidgetShown(input_actions) and not input_actions._assistant_submenu
        and input_actions:isKeyboardVisible() == keyboard_visible, "Outside tap changed the composer")
    tapButton(input_gear)
    menu = assert(input_actions._assistant_submenu)
    UIManager:close(input_actions)
    assert(not UIManager:isWidgetShown(menu), "Composer close left its gear menu showing")

end
