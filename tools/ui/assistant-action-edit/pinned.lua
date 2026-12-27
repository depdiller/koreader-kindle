local controls = ...
local UIManager = controls.UIManager
local screen = controls.screen
local output = controls.output
local record = controls.record
local find = controls.find
local gesture = controls.gesture
local tap = controls.tap
local menu_item = controls.menu_item
local notice = controls.notice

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

return write_pinned_actions, read_pinned_action
