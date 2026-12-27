local controls = ...
local Device = controls.Device
local UIManager = controls.UIManager

return function(Viewer, output)
    for _, spec in ipairs{
        { "Failed to get response", false },
        { "Stopped · partial answer", "Part of the answer.", true },
        { "Failed · partial answer", "Part of the answer." },
    } do
        local chat = Viewer:new{
            title = "Chat", text = "Previous response.", onAskQuestion = function() end,
        }
        UIManager:show(chat)
        chat:showReplyFailure("Test provider failed", spec[2], spec[3])
        local failure = UIManager:getTopmostVisibleWidget()
        assert(failure.title:find(spec[1], 1, true))
        if spec[2] then
            local expected = spec[3] and spec[2] or "Test provider failed\n\n" .. spec[2]
            assert(failure.text == expected, "Partial answer did not preserve the request status")
            assert(not failure.show_menu and not failure.titlebar.left_button,
                "Partial answer exposed the generic viewer menu")
            failure.button_table:getButtonById("copy_partial").callback()
            assert(Device.input.getClipboardText() == spec[2], "Copy partial included the request failure")
        end
        UIManager:forceRePaint()
        local screenshot = spec[3] and "partial-stopped" or spec[2] and "partial-failed" or "error"
        Device.screen:shot(output .. "/chat-reply-" .. screenshot .. ".png")
        UIManager:close(chat)
        assert(not UIManager:isWidgetShown(failure), "Closed Chat left " .. spec[1] .. " open")
    end
end
