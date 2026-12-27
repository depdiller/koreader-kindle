local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager

return function(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local assistant = reader.koassistant
    local screen = Device.screen
    local original_rotation = screen:getRotationMode()
    local original_width = screen:getWidth()
    local passage = "A passage attached while writing."
    local draft = "Draft with an in-progress edit."
    local configuration = { features = {
        _focused_composer = true,
        _compose_nearby_text = "Nearby evidence.",
        _compose_include_nearby = true,
    } }

    local function run(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then finish(false, err) end
    end

    run(function()
        local compose = Dialogs.showChatGPTDialog(reader, passage, configuration, nil, assistant)
        compose:setInputText(draft, true)
        compose._input_widget:moveCursorToCharPos(9)
        assert(compose:isKeyboardVisible())
        local old_show, replacements = UIManager.show, 0
        UIManager.show = function(self, widget, ...)
            if widget.title == "Ask AI…" then
                replacements = replacements + 1
                assert(replacements == 1, "Rotation repeatedly opened new composers during event dispatch")
            end
            return old_show(self, widget, ...)
        end
        local rotated, err = xpcall(function()
            UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
        end, debug.traceback)
        UIManager.show = old_show
        assert(rotated, err)
        assert(screen:getWidth() ~= original_width, "Open composer prevented screen rotation")
        UIManager:scheduleIn(0.3, function()
            run(function()
                local resized = assert(assistant.current_input_dialog, "Composer disappeared during rotation")
                assert(resized ~= compose and UIManager:isWidgetShown(resized), "Composer did not reflow")
                assert(resized.screen_width == screen:getWidth() and resized.screen_height == screen:getHeight())
                assert(resized:getInputText() == draft and resized._input_widget.charpos == 9)
                assert(resized:isKeyboardVisible() and configuration.features._compose_include_nearby)
                screen:shot(output .. "/chat-composer-rotated.png")
                resized.button_table:getButtonById("attached_passage").callback()
                local options = UIManager:getTopmostVisibleWidget()
                options.button_table:getButtonById("nearby_text").callback()
                assert(not resized:isKeyboardVisible() and configuration.features._compose_include_nearby)
                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                UIManager:scheduleIn(0.3, function()
                    run(function()
                        local restored = assert(assistant.current_input_dialog)
                        local rotated_options = UIManager:getTopmostVisibleWidget()
                        assert(rotated_options.title == options.title and rotated_options ~= options,
                            "Request options became detached from the rotated composer")
                        assert(not UIManager:isWidgetShown(options), "Old request options remained on screen")
                        assert(configuration.features._compose_include_nearby
                            and rotated_options.button_table:getButtonById("nearby_text").text == "Nearby text: excluded",
                            "Rotation lost an unconfirmed option")
                        rotated_options.button_table:getButtonById("apply").callback()
                        assert(not configuration.features._compose_include_nearby and restored:isKeyboardVisible())
                        assert(restored:getInputText() == draft and restored._input_widget.charpos == 9)
                        restored.button_table:getButtonById("attached_passage").callback()
                        local closing_options = UIManager:getTopmostVisibleWidget()
                        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
                        UIManager:close(restored)
                        UIManager:scheduleIn(0.3, function()
                            run(function()
                                assert(not assistant.current_input_dialog, "Pending rotation resurrected a closed composer")
                                assert(not UIManager:isWidgetShown(closing_options), "Closed composer left request options open")
                                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                                finish(true)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end
