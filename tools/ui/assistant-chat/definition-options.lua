local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local tap = controls.tap
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery

return function(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local action = assert(require("prompts.actions").special.quick_define)
    local translate = require("koassistant_gettext")
    local screen = Device.screen
    local rotation = screen:getRotationMode()
    local other_rotation = (rotation + 1) % 4
    local nearby = "The old navigation chart records the currents and rocks along the coast."
    local quote = "currents"
    local initial_answer = "Here, currents are flows of seawater along the coast."
    local restored_answer = "Regenerated definition from the restored option."
    local calls, complete = {}, nil
    local restore_query
    local settings = reader.koassistant.settings
    local defaults = settings:readSetting("reading_request_nearby")
    local builtin_overrides = settings:readSetting("builtin_action_overrides")
    settings:delSetting("builtin_action_overrides")
    local test_config = { features = {
        dictionary_context = nearby, dictionary_context_mode = "paragraph", auto_save_all_chats = false,
    } }

    local function done(ok, problem)
        settings:saveSetting("reading_request_nearby", defaults)
        settings:saveSetting("builtin_action_overrides", builtin_overrides)
        reader.koassistant.action_service.actions_cache = nil
        settings:flush()
        if restore_query then restore_query() end
        finish(ok, problem)
    end
    local function run(step)
        local ok, err = xpcall(step, debug.traceback)
        if not ok then done(false, err) end
    end
    local function checkBookText(owner, included, shot)
        local status = translate(included and "Sent: selected and nearby text" or "Sent: selected text only")
        local header = owner._titlebar
        local subtitle = header.subtitle_widget
        assert(subtitle.text == status .. "  ›" and not subtitle:isTruncated())
        if shot then screen:shot(output .. "/" .. shot .. "-answer.png") end
        local area = owner:getSentBookTextTouchArea()
        local minimum = require("koassistant_ui.action_grid").target()
        local start_x = header.dimen.x + header.inner_subtitle_group[1]:getSize().w
        assert(area.w >= minimum and area.h >= minimum and start_x >= area.x
            and start_x + subtitle:getSize().w <= area.x + area.w)
        local y = header.dimen.y + header.title_group[1]:getSize().h
            + header.inner_title_group:getSize().h + header.title_subtitle_v_padding
        tap(start_x + 1, y + math.floor(subtitle:getSize().h / 2))
        local sent = assert(owner._actions_menu)
        assert(sent.frame.dimen.y > header.dimen.y + header.dimen.h,
            "The source panel meets the answer header border")
        local footer = owner.button_table:getButtonById("dictionary_actions").dimen
        assert(sent.frame.dimen.y + sent.frame.dimen.h < footer.y,
            "The source panel overlaps the answer footer")
        local expected = translate("Selected text") .. "\n" .. quote
        if included then expected = expected .. "\n\n" .. translate("Nearby text") .. "\n" .. nearby end
        assert(sent.title == translate("Book text sent") and sent.text == expected
            and not sent.button_table:getButtonById("with_nearby") and not complete)
        if shot then screen:shot(output .. "/" .. shot .. "-source.png") end
        tapButton(assert(sent.button_table:getButtonById("close")))
        assert(UIManager:getTopmostVisibleWidget() == owner and not owner._actions_menu)
    end
    local function getOptions(owner)
        tapButton(assert(owner.button_table:getButtonById("dictionary_actions")))
        assert(not owner._actions_menu:getButtonById("selected_passage")
            and not owner._actions_menu:getButtonById("sent_book_text"))
        screen:shot(output .. "/ai-definition-request-menu.png")
        tapButton(assert(owner._actions_menu:getButtonById("regenerate")))
        local options = assert(owner._actions_menu)
        assert(options.title == "Regenerate" and UIManager:getTopmostVisibleWidget() == options)
        assert(not options.show_menu and not options.titlebar.left_button
            and options.frame.dimen.h < screen:getHeight() * 0.7)
        assert(options.button_table:getButtonById("selection_only")
            and options.button_table:getButtonById("with_nearby")
            and not options.button_table:getButtonById("nearby_default"))
        return options
    end
    local function response(...)
        local callback = assert(complete, "Regenerate did not submit a request")
        complete = nil
        callback(...)
        UIManager:forceRePaint()
    end
    local function assertRequest(index, expected_nearby, expected_mode)
        assert(#calls == index, "Unexpected number of requests after changing definition options")
        local request = calls[index]
        assert(request.text:find(quote, 1, true), "Regenerate lost the original selection")
        assert((request.text:find(nearby, 1, true) ~= nil) == expected_nearby,
            "Regenerate sent the wrong nearby text")
        assert(request.mode == expected_mode, "Regenerate sent the wrong context mode")
    end
    local function changeRotation(mode, step)
        UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
        UIManager:scheduleIn(0.3, function()
            run(function()
                UIManager:forceRePaint()
                step(assert(_G.ActiveChatViewer))
            end)
        end)
    end

    run(function()
        restore_query = replaceQuery(function(messages, config, callback)
            assert(not complete, "Multiple definition requests are in progress")
            calls[#calls + 1] = { text = messages[#messages].content, mode = config.features.dictionary_context_mode }
            complete = callback
            return { _streaming = true }
        end)
        Dialogs.executeDirectAction(reader, action, quote, test_config, reader.koassistant)
        assertRequest(1, true, "paragraph")
        response(true, initial_answer)
        local original = assert(_G.ActiveChatViewer)
        checkBookText(original, true, "ai-definition-sent-context")
        local options = getOptions(original)
        assert(options.text == "Nearby text used\n" .. nearby)
        screen:shot(output .. "/ai-definition-nearby.png")
        changeRotation(other_rotation, function(rotated)
            local rotated_options = assert(rotated._actions_menu)
            assert(rotated ~= original and rotated.text:find(initial_answer, 1, true)
                and not UIManager:isWidgetShown(options) and rotated_options.text == options.text,
                "Rotation lost the available definition actions or context")
            screen:shot(output .. "/ai-definition-request-options-rotated.png")
            rotated_options:onClose()
            changeRotation(rotation, function(restored)
                local after_cancel = getOptions(restored)
                assert(after_cancel.text == options.text and #calls == 1,
                    "Closing the picker changed the response or submitted a request")
                tapButton(assert(after_cancel.button_table:getButtonById("selection_only")))
                assertRequest(2, false, "none")
                assert(UIManager:isWidgetShown(restored), "Regenerate hid the current answer before completion")
                response(false, nil, "Simulated connection error", nil, nil, "Unfinished definition", false)
                local failure = UIManager:getTopmostVisibleWidget()
                assert(failure.text == "Simulated connection error\n\nUnfinished definition"
                    and _G.ActiveChatViewer == restored, "A failed regeneration lost the original or partial answer")
                tapButton(failure.button_table:getButtonById("retry"))
                assertRequest(3, false, "none")
                response(true, "Currents are flows of water, air, or electricity in a particular direction.")
                local replacement = assert(_G.ActiveChatViewer)
                assert(replacement ~= restored and replacement.text:find("Currents are flows of water, air, or electricity in a particular direction.", 1, true)
                    and not UIManager:isWidgetShown(restored), "Successful regeneration did not replace the old answer")
                checkBookText(replacement, false, "ai-definition-sent-selection")
                local available = getOptions(replacement)
                assert(available.text == "Nearby text available\n" .. nearby)
                screen:shot(output .. "/ai-definition-default-omitted.png")
                tapButton(assert(available.button_table:getButtonById("with_nearby")))
                assertRequest(4, true, "paragraph")
                response(true, restored_answer)
                local final = assert(_G.ActiveChatViewer)
                assert(final.text:find(restored_answer, 1, true))
                checkBookText(final, true)
                UIManager:close(final)

                Dialogs.executeDirectAction(reader, action, quote, { features = {
                    dictionary_context = "", dictionary_context_mode = "none", auto_save_all_chats = false,
                } }, reader.koassistant)
                assertRequest(5, false, "none")
                response(true, initial_answer)
                local without_nearby = assert(_G.ActiveChatViewer)
                tapButton(assert(without_nearby.button_table:getButtonById("dictionary_actions")))
                local menu = assert(without_nearby._actions_menu)
                local retry = assert(menu:getButtonById("regenerate"))
                assert(retry.text == "Regenerate")
                tapButton(retry)
                assertRequest(6, false, "none")
                response(true, restored_answer)
                UIManager:close(assert(_G.ActiveChatViewer))

                local manager = require("koassistant_ui.prompts_manager"):new(reader.koassistant)
                local function editNearby(prompt, expected, save, shot)
                    manager:showBuiltinSettingsEditor(prompt)
                    local editor = manager.builtin_settings_dialog
                    local toggle = assert(editor:getButtonById("include_nearby"))
                    assert(toggle.text == (expected and "☑ " or "☐ ") .. translate("Include nearby text"))
                    UIManager:forceRePaint()
                    if shot then
                        screen:shot(output .. "/" .. shot .. ".png")
                    end
                    local function tapControl(button)
                        local box = button.dimen
                        tap(box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2))
                    end
                    assert(UIManager:getTopmostVisibleWidget() == editor, "Another widget covers the action settings")
                    tapControl(toggle)
                    local updated = manager.builtin_settings_dialog
                    assert(updated:getButtonById("include_nearby").text
                        == (expected and "☐ " or "☑ ") .. translate("Include nearby text"),
                        "The action setting did not toggle")
                    local buttons = updated.buttontable.buttons_layout
                    local last = buttons[#buttons]
                    local finish_button = last[save and #last or 1]
                    assert(finish_button.text == translate(save and "Save" or "Cancel"))
                    tapControl(finish_button)
                    assert(not UIManager:isWidgetShown(updated), "The action settings editor stayed open")
                    if save then
                        local message = UIManager:getTopmostVisibleWidget()
                        assert(message.text == translate("Settings saved"), "Unexpected action settings confirmation")
                        UIManager:close(message)
                    end
                end
                settings:saveSetting("reading_request_nearby", { explain = true, definition = true })
                editNearby(action, true, false)
                assert(settings:readSetting("reading_request_nearby").definition == true)
                editNearby(require("prompts.actions").getById("explain"), true, false, "explain-settings")
                editNearby(action, true, true, "ai-definition-settings")
                local saved = settings:readSetting("reading_request_nearby")
                assert(saved.definition == false and saved.explain == true)

                editNearby(action, false, true)
                assert(settings:readSetting("reading_request_nearby").definition == true)
                editNearby(action, true, true)
                assert(settings:readSetting("reading_request_nearby").definition == false)
                Dialogs.executeDirectAction(reader, action, quote, test_config, reader.koassistant)
                assertRequest(7, false, "none")
                response(true, restored_answer)
                UIManager:close(assert(_G.ActiveChatViewer))
                done(true)
            end)
        end)
    end)
end
