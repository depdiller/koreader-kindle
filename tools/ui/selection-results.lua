local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/selection-results/"
local checkDictionary = dofile(directory .. "dictionary.lua")
local checkLookups = dofile(directory .. "lookup-results.lua")
local checkAssistant = dofile(directory .. "assistant-actions.lua")
local checkDictionaryAI = dofile(directory .. "dictionary-ai.lua")

local function replaceQuery(query)
    local scope = require("koassistant_dialogs").launchArtifactChat
    for index = 1, debug.getinfo(scope, "u").nups do
        local name, original = debug.getupvalue(scope, index)
        if name == "queryChatGPT" then
            debug.setupvalue(scope, index, query)
            return function() debug.setupvalue(scope, index, original) end
        end
    end
    error("Could not install the local KOAssistant request fixture")
end

return function(reader, point, output, finish, repaint)
    local screen = Device.screen
    local highlight, dictionary, assistant = reader.highlight, reader.dictionary, reader.koassistant
    local original_lookup, original_stardict = dictionary.startSdcv, dictionary.stardictLookup
    local original_translate = Trapper.dismissableRunInSubprocess
    local original_defer, original_online = NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline
    local original_bypass = rawget(assistant, "executeHighlightBypassAction")
    local original_features = assistant.settings:readSetting("features")
    local original_dictionary_actions = assistant.settings:readSetting("dictionary_popup_actions")
    local default_action = G_reader_settings:readSetting("default_highlight_action")
    local pendingRequest, composer_for_failure

    local function top()
        return UIManager:getTopmostVisibleWidget()
    end

    local function gesture(name, pos)
        UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
    end

    local function tap(button)
        local box = button.dimen
        gesture("tap", Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + 2 })
    end

    local function selectWord()
        gesture("hold", point)
        assert(highlight.selected_text and highlight.selected_text.text == "Reader")
        gesture("hold_release", point)
        UIManager:forceRePaint()
        return highlight.highlight_dialog
    end

    local function pressIcon(icon)
        local menu = assert(selectWord())
        for _, row in ipairs(menu.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.icon == icon then
                    tap(button)
                    UIManager:forceRePaint()
                    return
                end
            end
        end
        error("Missing selection action " .. icon)
    end

    local function pressAI(label)
        local menu = assert(selectWord())
        tap(assert(menu:getButtonById("highlight_ai")))
        UIManager:forceRePaint()
        for _, row in ipairs(top().buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == label then
                    tap(button)
                    UIManager:forceRePaint()
                    return
                end
            end
        end
        error("Missing AI selection action " .. label)
    end

    local function assertCleared(label)
        assert(top() == reader and not highlight.highlight_dialog, label .. " left a popup open")
        assert(not highlight.hold_pos and not highlight.selected_text and not highlight.clear_id,
            label .. " left the book selection active")
        assert(not next(reader.view.highlight.temp), label .. " left temporary highlight rectangles")
    end

    local function closeResult(label, close)
        repaint("result-" .. label, close)
        assertCleared(label)
        screen:shot(output .. "/result-" .. label .. ".png")
    end

    local function closeMessage(text)
        local message = top()
        assert(message ~= reader and message.text and message.text:find(text, 1, true), "Missing status: " .. text)
        UIManager:close(message)
    end

    if os.getenv("KINDLE_STACKED_LOOKUPS") == "1" then
        local ok, err = xpcall(function()
            local scenario = assert(os.getenv("KINDLE_SELECTION_RESULTS_SCENARIO"))
            local helper = dofile((scenario:gsub("selection%-results%.lua$", "lookup-results.lua")))
            helper(reader, output, finish, pressIcon, pressAI, replaceQuery)
        end, debug.traceback)
        if not ok then finish(false, err) end
        return
    end

    local session = {
        reader = reader,
        point = point,
        output = output,
        screen = screen,
        highlight = highlight,
        dictionary = dictionary,
        assistant = assistant,
        top = top,
        gesture = gesture,
        tap = tap,
        selectWord = selectWord,
        pressIcon = pressIcon,
        pressAI = pressAI,
        assertCleared = assertCleared,
        closeResult = closeResult,
        closeMessage = closeMessage,
        replaceQuery = replaceQuery,
    }

    local ok, err = xpcall(function()
        checkLookups(session, original_stardict, original_defer, default_action, checkDictionary)

        pressAI("Ask AI… →")
        local composer = assert(assistant.current_input_dialog, "Missing Ask AI composer")
        closeResult("ai-ask", function() composer:onCloseDialog() end)
        pendingRequest = checkAssistant(session)

        local bypass_features = {}
        for key, value in pairs(original_features or {}) do bypass_features[key] = value end
        bypass_features.highlight_bypass_enabled = true
        bypass_features.highlight_bypass_action = "explain"
        assistant.settings:saveSetting("features", bypass_features)
        assistant:syncHighlightBypass()
        local dispatch_error = "Fixture AI dispatch error"
        assistant.executeHighlightBypassAction = function(_, action, text, selection)
            assert(action.id == "explain" and text == "Reader" and selection.pos0 and selection.pos1
                and not highlight.selected_text, "Bypass did not preserve the source after closing the selection")
            error(dispatch_error, 0)
        end
        local dispatched, failure = pcall(selectWord)
        assert(not dispatched and failure == dispatch_error, "Missing AI dispatch failure")
        closeResult("ai-bypass-failed", function() end)
        gesture("tap", point)
        assertCleared("Tap after failed AI bypass")
        assistant.settings:saveSetting("features", original_features)
        assistant:syncHighlightBypass()

        pressAI("Ask AI… →")
        composer_for_failure = assert(assistant.current_input_dialog, "Missing Ask AI composer")
        composer_for_failure:setInputText("What does this mean?", true)
        composer_for_failure.button_table:getButtonById("send").callback()
    end, debug.traceback)

    local function done(passed, failure)
        G_reader_settings:saveSetting("default_highlight_action", default_action)
        dictionary.startSdcv, dictionary.stardictLookup = original_lookup, original_stardict
        Trapper.dismissableRunInSubprocess = original_translate
        NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline = original_defer, original_online
        if session.restore_query then session.restore_query() end
        assistant.settings:saveSetting("dictionary_popup_actions", original_dictionary_actions)
        assistant.executeHighlightBypassAction = original_bypass
        assistant.settings:saveSetting("features", original_features)
        assistant:syncHighlightBypass()
        finish(passed, failure)
    end
    if not ok then
        done(ok, err)
        return
    end
    -- The composer dispatches Send on the UI loop.
    UIManager:scheduleIn(0.2, function()
        done(xpcall(function()
            local complete = pendingRequest()
            assert(complete, "Ask AI did not send the request")(false, nil, "Fixture chat provider error")
            closeResult("ai-ask-failed", function()
                closeMessage("Fixture chat provider error")
                composer_for_failure:onCloseDialog()
            end)
            gesture("tap", point)
            assertCleared("Tap after failed Ask AI")

            if os.getenv("KINDLE_DESIGN_BASELINE") == "1" then return end
            checkDictionaryAI(session)
        end, debug.traceback))
    end)
end
