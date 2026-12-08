-- Exercise UI-created actions and the real offline request builder in a cold second process.
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local screen = require("device").screen

local phase = assert(os.getenv("KINDLE_ACTION_EDIT_PHASE"))
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local log = assert(io.open(output .. "/" .. phase .. ".tsv", "w"))
local deadline = time.now() + time.s(30)
local original_name, edited_name = "Offline fixture action", "Renamed fixture action"
local prompt = "Explain {highlighted_text} privately."
local sample = "isolated selected words"

local function record(...)
    local fields = {}
    for i = 1, select("#", ...) do fields[i] = tostring(select(i, ...)) end
    log:write(table.concat(fields, "\t"), "\n")
    log:flush()
end

local function find(title)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title and widget.title:find(title, 1, true) == 1 then return widget end
    end
    error("Missing " .. title)
end

local function button(dialog, label, prefix)
    for _, row in ipairs((dialog.button_table or dialog.buttontable).buttons_layout) do
        for _, item in ipairs(row) do
            if (not prefix and item.text == label) or (prefix and item.text:find(label, 1, true) == 1) then
                return item
            end
        end
    end
    error(dialog.title .. ": missing " .. label)
end

local function gesture(widget, kind)
    UIManager:forceRePaint()
    local box = widget.dimen
    local x, y = box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
    assert(x >= 0 and x < screen:getWidth() and y >= 0 and y < screen:getHeight(), "Gesture target is off-screen")
    UIManager:sendEvent(Event:new("Gesture", { ges = kind, pos = Geom:new{ x = x, y = y }, time = time.now() }))
    record("input", kind, (widget.text or "menu row"):match("[^\n]+"), x, y)
end

local function tap(dialog, label, prefix)
    gesture(button(dialog, label, prefix), "tap")
end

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

local function menu_item(menu, predicate)
    for index, value in ipairs(menu.item_table) do
        if predicate(value) then
            menu:switchItemTable(menu.title, menu.item_table, index)
            for _, item in ipairs(menu.item_group) do
                if item.idx == index then return item end
            end
        end
    end
    error("Action missing from the rendered menu")
end

local function quick_edit(name)
    local menu = find("Manage Actions")
    gesture(menu_item(menu, function(item) return item.prompt and item.prompt.text == name end), "hold")
    local details = find("Action Details")
    assert(details.text:find(name, 1, true) == 1)
    tap(details, "Quick Edit")
    return find("Edit Custom Action")
end

local function notice(text)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.text == text then
            record("notice", widget.text)
            UIManager:close(widget)
            return
        end
    end
    error("Missing notice: " .. text)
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

local function capture(plugin, name)
    local f = assert(io.open(plugin.settings_file, "rb"))
    local bytes = f:read("*a")
    f:close()
    local out = assert(io.open(output .. "/" .. name .. ".lua", "wb"))
    assert(out:write(bytes))
    assert(out:close())
    local t = dofile(plugin.settings_file)
    local ids = {}
    for i, item in ipairs(t.custom_actions) do ids[i] = item.text end
    record("disk", name, table.concat(ids, ","), table.concat(t.dictionary_popup_actions, ","), table.concat(t.highlight_menu_actions, ","))
    for _, list in ipairs({"getHighlightMenuActionObjects", "getDictionaryPopupActionObjects"}) do
        for _, act in ipairs(plugin.action_service[list](plugin.action_service, true)) do
            if act.source == "ui" then record("resolved", name, list, act.id, act.text, act.prompt) end
        end
    end
end

local function write_pinned_actions(plugin)
    local service = plugin.action_service
    for _, name in ipairs({"Alpha", "Bravo", "Charlie"}) do
        service:addUserAction({text = name, context = "highlight", prompt = "Only " .. name .. " {highlighted_text}", enabled = true})
    end
    service:addToHighlightMenu("ui_2")
    service:addToDictionaryPopup("ui_2")
    service:addToInput("highlight", "ui_2")
    plugin.settings:flush()
    capture(plugin, "seed")
    plugin:showPromptsManager()
    local menu = find("Manage Actions")
    gesture(menu_item(menu, function(item) return item.prompt and item.prompt.text == "Alpha" end), "hold")
    local details = find("Action Details")
    assert(details.text:find("Alpha", 1, true) == 1)
    UIManager:forceRePaint()
    screen:shot(output .. "/delete-action.png")
    tap(details, "Delete")
    local confirm = assert(UIManager:getTopmostVisibleWidget())
    assert(confirm.text == "Delete this action?", tostring(confirm.text))
    gesture(confirm.movable[1][1][3].buttons_layout[1][2], "tap")
    notice("Action deleted successfully")
    capture(plugin, "deleted")
    UIManager:close(find("Manage Actions"))
end

local function read_pinned_action(reader, plugin)
    capture(plugin, "cold")
    local sample = "Harbour"
    reader.dictionary:showDict(sample, {{ dict = "Fixture", word = sample, definition = "A port." }})
    local dictionary = assert(reader.dictionary.dict_window)
    UIManager:forceRePaint()
    local more = dictionary.button_table:getButtonById("koa_dictionary_more")
    local popup = dictionary.button_table
    if more then
        gesture(more, "tap")
        popup = assert(dictionary._assistant_actions_menu)
    end
    UIManager:forceRePaint()
    screen:shot(output .. "/assistant-settings.png")
    local target
    for i = 1,3 do
        local b = popup:getButtonById("koa_dictionary_ui_" .. i)
        if b then record("target","ui_" .. i,b.text); target=b end
    end
    assert(target)
    local manager = require("ui/network/manager")
    local direct = require("koassistant_dialogs")
    local old_online, old_direct = manager.runWhenOnline, direct.executeDirectAction
    local actual
    manager.runWhenOnline = function(_, fn) fn() end
    direct.executeDirectAction = function(r, action, text, config, owner)
        assert(reader == r and text == sample and owner == plugin)
        record("dispatch", action.id,action.text,action.prompt,text)
        actual = action
    end
    local ok, err = pcall(gesture,target,"tap")
    manager.runWhenOnline, direct.executeDirectAction = old_online, old_direct
    assert(ok, err)
    assert(actual)
    record("oracle",actual.text == "Bravo" and "PASS" or "WRONG_PINNED_ACTION")
    if UIManager:isWidgetShown(dictionary) then UIManager:close(dictionary) end
end

local function verify()
    local reader = ReaderUI.instance
    if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
        assert(time.now() < deadline, "Reader did not become visible")
        UIManager:scheduleIn(0.05, verify)
        return
    end
    local ok, err = xpcall(function()
        for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
        local plugin = assert(reader.koassistant)
        local pinned = os.getenv("KINDLE_ACTION_EDIT_SCENARIO") == "pinned"
        if phase == "write" then
            if pinned then write_pinned_actions(plugin) else write_action(plugin) end
        else
            if pinned then read_pinned_action(reader, plugin) else read_action(reader, plugin) end
        end
        log:close()
        reader:onClose(false)
    end, debug.traceback)
    if not ok then
        print(err)
    elseif phase == "write" then
        print("ACTION_EDIT_WRITE_OK")
    else
        print("KINDLE_UI_TEST_OK")
    end
    UIManager:quit(ok and 0 or 1)
end

UIManager:tickAfterNext(verify)
