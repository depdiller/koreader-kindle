local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local tapButton = controls.tapButton
local screen = controls.screen
local top = controls.top
local bounds = controls.bounds
local layout = controls.layout
local named = controls.named
local closeTo = controls.closeTo

return function(reader, probe, finish, streams)
    local plugin = reader.koassistant
    local Dialogs = require("koassistant_dialogs")
    local draft = "Where does the water go?"
    local passage = "The current flows east."
    local config = {features = {
        _focused_composer = true, _compose_nearby_text = "A passage about water.",
        _compose_include_nearby = true,
    }}
    local input = Dialogs.showChatGPTDialog(reader, passage, { features = {} }, nil, plugin)
    input:setInputText(draft, true)
    input:onCloseKeyboard()
    top()
    tapButton(input.title_bar.left_button)
    local menu = assert(input._assistant_submenu)
    probe("assistant.composer/dialog-utilities-pickers-and-presets", "utilities", layout(menu))
    tapButton(named(menu, "Show More Actions…"))
    local expanded = assert(plugin.current_input_dialog)
    assert(expanded ~= input and expanded:getInputText() == draft)
    probe("assistant.composer/dialog-utilities-pickers-and-presets", "expanded", expanded:getInputText())
    UIManager:close(expanded)
    for i, port in ipairs{1234, 8080, 1337, 8000, 5001, 8080} do
        plugin:showLocalProviderPresets()
        local picker = top()
        if i == 1 then
            probe("assistant.composer/dialog-utilities-pickers-and-presets", "presets", layout(picker))
        end
        local button = picker.buttontable.buttons_layout[i][1]
        local name = button.text:match("^(.-)  %(")
        tapButton(button)
        local form
        for widget in UIManager:topdown_widgets_iter() do
            if widget.title == "Add: " .. name then form = widget break end
        end
        assert(form and form:getFields()[2] == "http://localhost:" .. port .. "/v1/chat/completions")
        probe("assistant.composer/dialog-utilities-pickers-and-presets", "provider-" .. i, form:getFields()[2])
        UIManager:close(form)
    end
    closeTo(reader)
    local rotation = screen:getRotationMode()
    local keyboard = G_reader_settings:readSetting("keyboard_layout")
    local dpad = Device.hasDPad
    local Button = require("ui/widget/button")
    local fontSize = Button.text_font_size
    local function run(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then
            Button.text_font_size = fontSize
            Device.hasDPad = dpad
            G_reader_settings:saveSetting("keyboard_layout", keyboard)
            finish(false, err)
        end
    end
    local function measure(dialog)
        top()
        assert(dialog:getInputText() == draft and dialog:isKeyboardVisible())
        return bounds(dialog.dialog_frame.dimen) .. "|" .. dialog._input_widget:getKeyboardDimen().h
    end
    run(function()
        local edit = Dialogs.showChatGPTDialog(reader, passage, config, nil, plugin)
        edit:setInputText(draft, true)
        local layouts = {}
        for lang in pairs(edit._input_widget.keyboard.lang_to_keyboard_layout) do
            layouts[#layouts + 1] = lang
        end
        table.sort(layouts)
        assert(#layouts > 3)
        for _, lang in ipairs(layouts) do
            edit._input_widget.keyboard:setKeyboardLayout(lang)
            local kb = edit._input_widget.keyboard
            assert(kb:getKeyboardLayout() == lang and #kb.layout > 0)
            probe("assistant.composer/ask-reply-compose-rotate-and-restore",
                "keyboard-" .. lang:lower():gsub("_", "-"), measure(edit))
        end
        edit._input_widget.keyboard:setKeyboardLayout("en")
        UIManager:close(edit)
        Device.hasDPad = function() return true end
        Button.text_font_size = fontSize + 2
        local pad = Dialogs.showChatGPTDialog(reader, passage, config, nil, plugin)
        pad:setInputText(draft, true)
        assert(Device:hasDPad() and pad._input_widget.key_events)
        probe("assistant.composer/ask-reply-compose-rotate-and-restore", "dpad-large-labels", measure(pad))
        UIManager:close(pad)
        Button.text_font_size = fontSize
        Device.hasDPad = dpad
        G_reader_settings:saveSetting("keyboard_layout", keyboard)
        local ask = Dialogs.showChatGPTDialog(reader, passage, config, nil, plugin)
        ask:setInputText(draft, true)
        ask._input_widget:moveCursorToCharPos(9)
        probe("assistant.composer/ask-reply-compose-rotate-and-restore", "ask", measure(ask))
        UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
        UIManager:scheduleIn(0.3, function()
            run(function()
                local rotated = assert(plugin.current_input_dialog)
                assert(rotated ~= ask and rotated._input_widget.charpos == 9)
                probe("assistant.composer/ask-reply-compose-rotate-and-restore", "rotated", measure(rotated))
                UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
                UIManager:scheduleIn(0.3, function()
                    run(function()
                        local restored = assert(plugin.current_input_dialog)
                        assert(restored ~= rotated and restored._input_widget.charpos == 9)
                        probe("assistant.composer/ask-reply-compose-rotate-and-restore", "restored", measure(restored))
                        UIManager:close(restored)
                        streams(reader, probe, finish)
                    end)
                end)
            end)
        end)
    end)
end
