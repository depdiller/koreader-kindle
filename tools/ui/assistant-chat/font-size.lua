local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery

return function(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local SpinWidget = require("ui/widget/spinwidget")
    local screen = Device.screen
    local original_rotation = screen:getRotationMode()
    local restore_query
    local function run(step)
        local ok, err = xpcall(step, debug.traceback)
        if not ok then
            if restore_query then restore_query() end
            finish(false, err)
        end
    end
    local function openFontSize(viewer)
        if viewer._language_control then
            tapButton(assert(viewer.button_table:getButtonById("chat_actions")))
            tapButton(assert(viewer._actions_menu:getButtonById("view_settings")))
        else
            tapButton(viewer._titlebar.left_button)
        end
        local settings = assert(viewer._actions_menu)
        tapButton(assert(settings:getButtonById("font_size")))
        local spin = assert(viewer._actions_menu)
        assert(getmetatable(spin) == SpinWidget and not UIManager:isWidgetShown(settings)
            and UIManager:getTopmostVisibleWidget() == spin, "Font Size is not owned by its answer")
        return spin
    end
    local function checkViewer()
        UIManager:forceRePaint()
        local owner = assert(_G.ActiveChatViewer)
        assert(owner.title == "Chat")
        local saves = 0
        owner.settings_callback = function(path, value)
            assert(path == "features.markdown_font_size" and value == 21)
            saves = saves + 1
        end
        local spin = openFontSize(owner)
        spin:onSpinButtonPressed{ 1, false }
        assert(spin.value_widget:getValue() == 21 and owner.markdown_font_size == 20 and saves == 0)
        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
        UIManager:scheduleIn(0.3, function()
            run(function()
                UIManager:forceRePaint()
                local current = assert(_G.ActiveChatViewer)
                local resized = assert(current._actions_menu)
                assert(current ~= owner and resized ~= spin and not UIManager:isWidgetShown(spin)
                    and resized.screen_width == screen:getWidth() and resized.screen_height == screen:getHeight()
                    and resized.value_widget:getValue() == 21 and current.markdown_font_size == 20,
                    "Font Size did not preserve the unconfirmed value on its recreated owner")
                screen:shot(output .. "/chat-font-size-rotated.png")
                local content = current.scroll_text_w
                local set = resized.layout[#resized.layout][2]
                assert(set.text == resized.ok_text and set.enabled)
                tapButton(set)
                assert(current.markdown_font_size == 21 and current.scroll_text_w ~= content
                    and owner.markdown_font_size == 20 and saves == 1 and not UIManager:isWidgetShown(resized),
                    "Set did not update only the visible answer")
                local top = UIManager:getTopmostVisibleWidget()
                if top ~= current then UIManager:close(top) end
                local cancelling = openFontSize(current)
                cancelling:onSpinButtonPressed{ 1, false }
                UIManager:forceRePaint()
                local cancel = cancelling.layout[#cancelling.layout][1]
                tapButton(cancel)
                assert(saves == 1 and current.markdown_font_size == 21 and not UIManager:isWidgetShown(cancelling),
                    "Closing Font Size applied an unconfirmed value")
                local closing = openFontSize(current)
                UIManager:close(current)
                assert(not UIManager:isWidgetShown(closing) and not current._actions_menu,
                    "Font Size outlived its answer")
                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                restore_query = replaceQuery(function(_, _, callback)
                    callback(true, "Artifact answer for the titlebar settings.")
                end)
                Dialogs.launchArtifactChat("Question", "Fixture artifact", "Fixture", reader,
                    { features = { auto_save_all_chats = false } }, reader.koassistant)
                restore_query()
                restore_query = nil
                UIManager:forceRePaint()
                local artifact = assert(_G.ActiveChatViewer)
                assert(not artifact._language_control)
                local artifact_spin = openFontSize(artifact)
                UIManager:close(artifact)
                assert(not UIManager:isWidgetShown(artifact_spin), "Artifact left its size picker open")
                finish(true)
            end)
        end)
    end
    run(function()
        restore_query = replaceQuery(function(_, _, callback)
            callback(true, ("A **readable** answer for the font editor.\n\n"):rep(15))
        end)
        local composer = Dialogs.showChatGPTDialog(reader, "Selected sentence", { features = {
            _focused_composer = true, auto_save_all_chats = false, markdown_font_size = 20, render_markdown = true,
        } }, nil, reader.koassistant)
        composer:setInputText("Question", true)
        composer.button_table:getButtonById("send").callback()
        UIManager:scheduleIn(0.3, function()
            restore_query()
            restore_query = nil
            run(checkViewer)
        end)
    end)
end
