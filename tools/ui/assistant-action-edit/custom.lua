local controls = ...
local Event = controls.Event
local Geom = controls.Geom
local UIManager = controls.UIManager
local time = controls.time
local screen = controls.screen
local output = controls.output
local record = controls.record
local find = controls.find
local button = controls.button
local gesture = controls.gesture
local tap = controls.tap
local menu_item = controls.menu_item
local notice = controls.notice

local original_name, edited_name = "Offline fixture action", "Renamed fixture action"
local prompt = "Explain {highlighted_text} privately."
local sample = "isolated selected words"

-- The tall highlight form can extend below the landscape screen. Move its actual dialog.
local function reveal_view(dialog)
    UIManager:forceRePaint()
    local box = button(dialog, "View: Standard").dimen
    local center = box.y + math.floor(box.h / 2)
    if center < screen:getHeight() then return end
    local frame = dialog.movable.dimen
    local x = frame.x + math.floor(frame.w / 2)
    local y = screen:getHeight() - 34
    local distance = center - y + 34
    assert(y > distance and y >= frame.y and y < frame.y + frame.h)
    UIManager:sendEvent(Event:new("Gesture", { ges = "swipe", direction = "north", distance = distance,
        pos = Geom:new{ x = x, y = y }, time = time.now() }))
    record("reveal", "swipe", x, y, distance)
end

local function quick_edit(name)
    local menu = find("Manage Actions")
    gesture(menu_item(menu, function(item) return item.prompt and item.prompt.text == name end), "hold")
    local details = find("Action Details")
    assert(details.text:find(name, 1, true) == 1)
    tap(details, "Quick Edit")
    return find("Edit Custom Action")
end

local function snapshot(plugin, label, expected_name)
    local input = assert(io.open(plugin.settings_file, "rb"))
    local bytes = input:read("*a")
    input:close()
    local file = assert(io.open(output .. "/" .. label .. ".lua", "wb"))
    assert(file:write(bytes))
    assert(file:close())
    local settings = assert(dofile(plugin.settings_file))
    local actions = assert(settings.custom_actions)
    assert(#actions == 1 and actions[1].text == expected_name)
    local action = actions[1]
    assert(action.context == "highlight" and action.prompt == prompt and settings.features.enable_web_search == true)
    record("saved", label, action.text, action.enable_web_search, action.dictionary_view)
end

local function advance(edit)
    local behavior = find(edit and "Edit Action - AI Behavior" or "Step 2/3: AI Behavior")
    tap(behavior, "● Use global setting", true)
    local body = find(edit and "Edit Action - Action Prompt" or "Step 3/4: Action Prompt")
    if edit then
        assert(body:getInputText() == prompt)
    else
        body:setInputText(prompt)
    end
    body:onCloseKeyboard()
    tap(body, "Next →")
    return find(edit and "Edit Action - Advanced" or "Step 4/4: Advanced Settings")
end

local function write_action(plugin)
    plugin:onKOAssistantAISettings()
    local quick_settings = find("Quick Settings")
    gesture(quick_settings.buttontable:getButtonById("web_search"), "tap")
    local updated = find("Quick Settings")
    assert(updated ~= quick_settings and updated.buttontable:getButtonById("web_search").text:find("Web Search: ON", 1, true))
    assert(plugin.settings:readSetting("features").enable_web_search == true)
    UIManager:close(updated)
    plugin:showPromptsManager()
    local menu = find("Manage Actions")
    gesture(menu_item(menu, function(item) return item.text == "+ Add Action" end), "tap")
    local name = find("Step 1/3: Name & Context")
    name:setInputText(original_name)
    tap(name, "Context: Not set")
    tap(find("Select Context"), "○ Highlight")
    name = find("Step 1/3: Name & Context")
    name:onCloseKeyboard()
    reveal_view(name)
    tap(name, "View: Standard")
    tap(find("View Mode"), "○ Dictionary")
    name = find("Step 1/3: Name & Context")
    assert(name:getInputText() == original_name)
    name:onCloseKeyboard()
    tap(name, "Next →")
    local advanced = advance(false)
    tap(advanced, "Web Search: Global")
    tap(find("Web Search"), "○ Never use web search", true)
    advanced = find("Step 4/4: Advanced Settings")
    button(advanced, "Web Search: Never")
    tap(advanced, "Create")
    notice("Action added successfully")
    snapshot(plugin, "created", original_name)

    local quick = quick_edit(original_name)
    button(quick, "Web: Never")
    button(quick, "View: Dictionary")
    tap(quick, "Full Editor")
    name = find("Edit Action - Name")
    assert(name:getInputText() == original_name)
    button(name, "View: Dictionary")
    name:setInputText(edited_name)
    name:onCloseKeyboard()
    tap(name, "Next →")
    advanced = advance(true)
    record("rename-web", button(advanced, "Web Search:", true).text)
    tap(advanced, "Save")
    notice("Action updated successfully")
    snapshot(plugin, "renamed", edited_name)
end

local function read_action(reader, plugin)
    snapshot(plugin, "cold", edited_name)
    plugin:showPromptsManager()
    local quick = quick_edit(edited_name)
    record("cold-fields", button(quick, "Web:", true).text, button(quick, "View:", true).text)
    UIManager:forceRePaint()
    screen:shot(output .. "/assistant-settings.png")
    UIManager:close(quick)
    UIManager:close(find("Manage Actions"))
    local action = assert(plugin.action_service:getAction("highlight", "ui_1"))
    assert(action.text == edited_name and action.source == "ui" and action.prompt == prompt)
    record("loaded", action.enable_web_search, action.dictionary_view)

    local features = plugin.settings:readSetting("features")
    -- Only a sentinel for dispatcher validation. The provider transport never runs.
    features.api_keys = { anthropic = "fixture-offline" }
    local provider = require("koassistant_api.anthropic")
    local original, calls = provider.query, 0
    provider.query = function(handler, history, config)
        assert(config.provider == "anthropic" and config.api_key == "fixture-offline")
        assert(config.features.enable_web_search == true and config.features.loading_action_name == edited_name)
        local body = handler:buildRequestBody(history, config).body
        local web = false
        for _, tool in ipairs(body.tools or {}) do
            if tool.name == "web_search" then web = true end
        end
        assert(body.messages[#body.messages].content:find(sample, 1, true))
        local request = assert(io.open(output .. "/request.json", "w"))
        assert(request:write(require("json").encode(body), "\n"))
        assert(request:close())
        calls = calls + 1
        record("request", config.enable_web_search, config.features.dictionary_view, web)
        return "offline-response"
    end
    local ok, err = pcall(function()
        local result = require("koassistant_dialogs").executeActionForResult
        result(action, sample, reader, { provider = "anthropic", features = { enable_web_search = true,
            enable_streaming = false } }, plugin, nil, function(answer, info)
            assert(answer == "offline-response", info)
            record("response", answer)
        end)
    end)
    provider.query = original
    assert(ok, err)
    assert(calls == 1)
end

return write_action, read_action
